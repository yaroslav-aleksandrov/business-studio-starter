#!/usr/bin/env bash
# Clean dedicated VPS only: official Docker CE, one unprivileged daemon.
set -Eeuo pipefail
umask 077
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer без дополнительных групп.'
cd /
uid=$(id -u developer)
home=/home/developer
state=/var/lib/business-studio
marker="$state/rootless-install"
runtime="/run/user/$uid"
as_dev() {
  runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer LANG=C.UTF-8 PATH="/opt/business-node/24.24.0/bin:$home/.local/bin:/usr/bin:/bin" XDG_RUNTIME_DIR="$runtime" DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" "$@"
}
usctl() { as_dev systemctl --user --no-pager "$@"; }
[[ $(stat -fc %T /sys/fs/cgroup) == cgroup2fs ]] || die 'Требуется cgroup v2.'
systemctl is-active --quiet apparmor || die 'AppArmor не активен.'
[[ $(sysctl -n kernel.apparmor_restrict_unprivileged_userns) == 1 ]] || die 'Не ослабляйте глобальное ограничение AppArmor.'
for unit in docker.service docker.socket containerd.service; do
  if systemctl is-active --quiet "$unit"; then die "Обнаружена активная системная служба $unit; миграция запрещена."; fi
done
[[ ! -S /var/run/docker.sock ]] || die 'Обнаружен rootful Docker socket.'
if [[ ! -f $marker ]]; then
  [[ ! -e $marker && ! -L $marker ]] || die 'Неожиданная контрольная точка.'
  if command -v docker >/dev/null || command -v dockerd >/dev/null || [[ -e /var/lib/docker || -e /etc/docker || -e $home/.local/share/docker || -e $home/.docker ]]; then
    die 'Обнаружена ранее установленная среда Docker; не изменяем её.'
  fi
  printf '%s\n' 'rootless-29.10.2' > "$marker"
fi
[[ ! -L $marker && $(cat "$marker") == rootless-29.10.2 ]] || die 'Неизвестная версия этапа.'
# Mask BEFORE package installation, so maintainer scripts cannot start a root daemon.
systemctl mask docker.service docker.socket containerd.service
apt=(apt-get -o DPkg::Lock::Timeout=300)
"${apt[@]}" -y --no-remove install ca-certificates curl gnupg uidmap dbus-user-session slirp4netns fuse-overlayfs
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -m 700 "$tmp/gnupg"
curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 https://download.docker.com/linux/ubuntu/gpg -o "$tmp/docker.asc"
fingerprint=$(gpg --homedir "$tmp/gnupg" --batch --show-keys --with-colons "$tmp/docker.asc" | awk -F: '$1=="pub"{p=1;next} $1=="fpr" && p{print $10;p=0}')
[[ $fingerprint == 9DC858229FC7DD38854AE2D88D81803C0EBFCD88 ]] || die 'Неверный fingerprint Docker APT.'
install -d -o root -g root -m 755 /etc/apt/keyrings
printf '%s\n' 'deb [arch=amd64 signed-by=/etc/apt/keyrings/business-studio-docker.asc] https://download.docker.com/linux/ubuntu noble stable' > "$tmp/docker.list"
for pair in "docker.asc:/etc/apt/keyrings/business-studio-docker.asc" "docker.list:/etc/apt/sources.list.d/business-studio-docker.list"; do
  src="$tmp/${pair%%:*}"; dst="${pair#*:}"
  [[ ! -L $dst ]] || die "Unexpected symlink: $dst"
  if [[ -e $dst ]]; then cmp -s "$src" "$dst" || die "APT configuration differs: $dst"; else install -o root -g root -m 644 "$src" "$dst"; fi
done
"${apt[@]}" -o APT::Update::Error-Mode=any update
# Read all rows: exiting awk early can SIGPIPE apt-cache under pipefail.
version=$(apt-cache madison docker-ce | awk -F'|' '{gsub(/^[ \t]+|[ \t]+$/, "", $2); if (!found && $2 ~ /(^|:)29[.]10[.]2-/ && $3 ~ /download[.]docker[.]com/) {print $2; found=1}}') || die 'Не удалось прочитать список версий Docker из APT.'
[[ -n $version ]] || die 'Проверенная версия Docker 29.10.2 не найдена; не устанавливаем произвольную версию.'
for package in docker-ce-cli docker-ce-rootless-extras; do
  apt-cache madison "$package" | awk -F'|' -v v="$version" '{gsub(/^[ \t]+|[ \t]+$/, "", $2); if ($2==v && $3 ~ /download[.]docker[.]com/) found=1} END{exit !found}' || die "Нет согласованной версии $package."
done
"${apt[@]}" -y --no-remove install "docker-ce=$version" "docker-ce-cli=$version" "docker-ce-rootless-extras=$version" containerd.io docker-buildx-plugin docker-compose-plugin
for unit in docker.service docker.socket containerd.service; do
  [[ $(systemctl is-enabled "$unit" 2>/dev/null || true) == masked ]] || die "$unit не замаскирована."
  if systemctl is-active --quiet "$unit"; then die "$unit неожиданно активна."; fi
done
[[ ! -S /var/run/docker.sock && $(id -Gn developer) == developer ]] || die 'Нарушена граница rootful Docker.'
for file in /etc/subuid /etc/subgid; do
  awk -F: '$1=="developer" && $3>=65536 {ok=1} END{exit !ok}' "$file" || die "Не выделен диапазон subordinate IDs: $file"
done
loginctl enable-linger developer
systemctl start "user@$uid.service"
if ! as_dev test -f "$home/.config/systemd/user/docker.service"; then
  as_dev dockerd-rootless-setuptool.sh install
fi
usctl daemon-reload
usctl enable --now docker.service
for ((i=0;i<30;i++)); do
  if as_dev docker --host "unix://$runtime/docker.sock" info >/dev/null 2>&1; then break; fi
  sleep 1
done
[[ -S $runtime/docker.sock && $(stat -c %u "$runtime/docker.sock") == "$uid" ]] || die 'Rootless socket не готов.'
if ! as_dev docker context inspect rootless >/dev/null 2>&1; then
  as_dev docker context create rootless --docker "host=unix://$runtime/docker.sock"
fi
[[ $(as_dev docker context inspect rootless --format '{{.Endpoints.docker.Host}}') == "unix://$runtime/docker.sock" ]] || die 'Неверный rootless context.'
as_dev docker context use rootless
[[ $(as_dev docker info --format '{{.ServerVersion}}') == 29.10.2 ]] || die 'Не совпадает версия daemon.'
as_dev docker info --format '{{json .SecurityOptions}}' | grep -q rootless || die 'Daemon не rootless.'
as_dev docker compose version
as_dev docker buildx version
usctl is-enabled docker.service
usctl is-active docker.service
[[ $(sysctl -n kernel.apparmor_restrict_unprivileged_userns) == 1 ]] || die 'AppArmor ослаблен.'
# Configure the already accepted Codex native auto-review; never replace other settings.
as_dev python3 - <<'PY'
import os, pathlib, tempfile, tomllib
p = pathlib.Path.home()/".codex/config.toml"
p.parent.mkdir(mode=0o700, exist_ok=True)
if p.is_symlink() or (p.exists() and not p.is_file()):
    raise SystemExit("Unexpected Codex config")
old = p.read_text() if p.exists() else ""
data = tomllib.loads(old)
expected = {"sandbox_mode":"workspace-write", "approval_policy":"on-request", "approvals_reviewer":"auto_review"}
for key, value in expected.items():
    if key in data and data[key] != value:
        raise SystemExit("Existing Codex config differs: "+key)
prefix = "".join(f'{key} = "{value}"\n' for key,value in expected.items() if key not in data)
if prefix:
    new = prefix + old
    tomllib.loads(new)
    fd, name = tempfile.mkstemp(prefix=".config.",dir=p.parent)
    try:
        with os.fdopen(fd,"w") as f:
            f.write(new)
            f.flush()
            os.fsync(f.fileno())
        os.replace(name,p)
    finally:
        if os.path.exists(name): os.unlink(name)
print("Codex: workspace-write / on-request / auto_review")
PY
printf '%s\n' 'Rootless Docker и Compose готовы; rootful services замаскированы. Реальный запуск контейнера через HAPI проверяется при приёмке.'
