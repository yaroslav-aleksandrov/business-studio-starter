#!/usr/bin/env bash
set -Eeuo pipefail
umask 022
cd "$(dirname "$(realpath "$0")")"
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
source scripts/common.sh
domain=${1:-}
[[ $# == 1 ]] || die "Укажите только домен"
valid_domain "$domain" || die 'Пример запуска от root — bash setup.sh studio.example.org'
[[ $EUID == 0 ]] || die 'Нужна консоль root на чистом VPS'
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 && -d /run/systemd/system && -f /sys/fs/cgroup/cgroup.controllers ]] || die 'Нужна Ubuntu 24.04 x86-64 с systemd и cgroup v2'
exec 9>/run/business-studio-install.lock
flock -n 9 || die 'Установка уже выполняется'
fingerprint=$(sha256sum setup.sh files/* units/* scripts/*.{py,sh} | sha256sum | cut -d' ' -f1)
if [[ -f $state/install ]]; then
    [[ $(cat "$state/install") == "$domain $fingerprint" ]] || die 'Домен или комплект изменился. См. инструкцию обновления.'
    if [[ -f $state/complete ]]; then exec bash scripts/check.sh; fi
else
    ! id developer &>/dev/null || die 'Уже есть developer. Требуется чистый VPS.'
    for file in "$home" "$state" /etc/caddy /etc/docker /etc/apt/sources.list.d/docker.* /etc/apt/keyrings/docker.asc /usr/local/bin/studio-gh /usr/local/bin/studio-github /etc/systemd/system/business-{guard,studio-caddy}.service /opt/business-node /etc/profile.d/business-studio.sh; do
        [[ ! -e $file && ! -L $file ]] || die "Обнаружена существующая конфигурация $file"
    done
    for package in docker.io docker-ce docker-ce-cli containerd containerd.io podman-docker caddy; do
        if dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null | grep -qx installed; then die "Уже установлен $package"; fi
    done
    command -v ss >/dev/null || die "Требуется iproute2"
    listeners=$(ss -H -lntu '( sport = :80 or sport = :443 or sport = :3006 )')
    [[ -z $listeners ]] || die 'Порты 80, 443 или 3006 заняты'
    awk '/MemTotal/ {exit ($2 < 1900000)}' /proc/meminfo || die 'Нужно от 2 ГБ памяти'
    [[ $(df -Pk / | awk 'END {print $4}') -ge 8388608 ]] || die 'Нужно 8 ГБ свободного места'
    getent ahosts "$domain" >/dev/null || die 'Сначала настройте DNS'
    if command -v nft >/dev/null && nft list table inet studio_guard >/dev/null 2>&1; then die 'Обнаружена чужая таблица studio_guard'; fi
    install -d -m700 "$state"
    printf '%s %s\n' "$domain" "$fingerprint" > "$state/install"
fi
trap 'echo "Установка остановлена на строке $LINENO. См. docs/operations.md" >&2' ERR
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export DEBIAN_FRONTEND=noninteractive
# Preserve the actual SSH listener(s) including socket activation and the current connection.
SSH_CONNECTION=${SSH_CONNECTION:-}
sshports=$({ ss -H -lntp | awk '/"sshd"/ {sub(/^.*:/,"",$4); print $4}'; (/usr/sbin/sshd -T || true) | awk '$1=="port"{print $2}'; echo "${SSH_CONNECTION##* }"; } | awk '/^[0-9]+$/ && $1>0 && $1<65536 {print $1}' | sort -un | paste -sd, -)
[[ -n $sshports ]] || die 'Невозможно определить SSH-порт'
apt-get update
apt-get install -y ca-certificates curl git gh build-essential python3 python3-venv xz-utils openssl nftables dbus-user-session uidmap slirp4netns fuse-overlayfs apparmor iptables
sed "s/@SSH@/$sshports/g" files/firewall.nft > "$tmp/firewall.nft"
nft -c -f "$tmp/firewall.nft"
install -m600 "$tmp/firewall.nft" "$state/firewall.nft"
install -m644 units/business-guard.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now business-guard
if ! id developer &>/dev/null; then useradd -m -U -s /bin/bash developer; fi
runtime
[[ $(id -Gn developer) == developer ]] || die 'Проверьте группы developer'
for f in /etc/subuid /etc/subgid; do
    awk -F: '$1=="developer" && $3>=65536 {ok=1} END{exit !ok}' "$f" || die "Проверьте $f"
done
dev chmod 700 "$home"
install -d -m755 /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$tmp/docker.asc"
echo "1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570  $tmp/docker.asc" | sha256sum -c -
install -m644 "$tmp/docker.asc" /etc/apt/keyrings/docker.asc
echo 'deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable' > /etc/apt/sources.list.d/docker.list
systemctl mask docker.service docker.socket containerd.service caddy.service
apt-get update
version='5:29.10.2-1~ubuntu.24.04~noble'
apt-get install -y caddy docker-ce="$version" docker-ce-cli="$version" docker-ce-rootless-extras="$version" \
    containerd.io=2.4.3-1~ubuntu.24.04~noble docker-buildx-plugin=0.39.1-1~ubuntu.24.04~noble docker-compose-plugin=5.8.1-1~ubuntu.24.04~noble
[[ ! -S /var/run/docker.sock ]] || die 'Обнаружен системный Docker'
if [[ ! -f $node/.complete ]]; then
    curl -fsSL https://nodejs.org/dist/v24.24.0/node-v24.24.0-linux-x64.tar.xz -o "$tmp/node.tar.xz"
    echo "e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17  $tmp/node.tar.xz" | sha256sum -c -
    install -d -m755 "$node"
    tar -xJf "$tmp/node.tar.xz" --no-same-owner --strip-components=1 -C "$node"
    touch "$node/.complete"
fi
# Expand only at login.
# shellcheck disable=SC2016
echo 'if [ "$(id -un)" = developer ]; then export PATH="/opt/business-node/24.24.0/bin:$HOME/.local/bin:$PATH"; fi' > /etc/profile.d/business-studio.sh
install -m755 files/studio-gh /usr/local/bin/
install -m755 scripts/github.sh /usr/local/bin/studio-github
install -d -m755 "/etc/systemd/system/user@$uid.service.d"
printf '[Service]\nDelegate=cpu cpuset io memory pids\n' > "/etc/systemd/system/user@$uid.service.d/business-studio.conf"
systemctl daemon-reload
loginctl enable-linger developer
systemctl start "user@$uid.service"
# The kit contains public files only. Run npm, Git and rootless setup unprivileged.
mkdir "$tmp/kit"
mkdir "$tmp/kit"/{scripts,units,files}
cp scripts/{settings.py,skill.sh,user.sh} "$tmp/kit/scripts/"
cp units/hapi-*.service "$tmp/kit/units/"
cp files/{AGENTS.md,package.json,package-lock.json,autopilot.patch,autopilot.LICENSE} "$tmp/kit/files/"
chmod -R a+rX "$tmp/kit"
sed "s/@UID@/$uid/g" files/Caddyfile.in > "$tmp/kit/Caddyfile"
printf '%s {\n\treverse_proxy 127.0.0.1:3006\n}\n' "$domain" > "$tmp/kit/studio.caddy"
chmod 711 "$tmp"
dev bash "$tmp/kit/scripts/user.sh" "$tmp/kit" "$domain"
sed "s/@UID@/$uid/g" units/business-studio-caddy.service.in > /etc/systemd/system/business-studio-caddy.service
systemctl daemon-reload
systemctl enable --now business-studio-caddy
touch "$state/complete"
bash scripts/check.sh
