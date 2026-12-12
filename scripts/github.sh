#!/usr/bin/env bash
# Install official GitHub CLI; no login, credential changes or repository writes.
set -Eeuo pipefail
export LC_ALL=C
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
version=2.107.0
key=/etc/apt/keyrings/githubcli-archive-keyring.gpg
source=/etc/apt/sources.list.d/github-cli.list
fingerprint=7F38BBB59D064DBCB3D84D725612B36462313325
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export DEBIAN_FRONTEND=noninteractive
apt=(apt-get -o DPkg::Lock::Timeout=300)
"${apt[@]}" -y --no-remove install ca-certificates curl gnupg
install -d -o root -g root -m 755 /etc/apt/keyrings
mkdir -m 700 "$tmp/gnupg"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 --max-time 120 \
  https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "$tmp/key.gpg"
gpg --homedir "$tmp/gnupg" --batch --import "$tmp/key.gpg"
# Export only the current, independently documented primary signing key.
gpg --homedir "$tmp/gnupg" --batch --export "$fingerprint" > "$tmp/current.gpg"
[[ -s $tmp/current.gpg ]] || die 'Новый ключ GitHub CLI не найден.'
actual=$(gpg --homedir "$tmp/gnupg" --batch --show-keys --with-colons "$tmp/current.gpg" | awk -F: '$1=="pub"{p=1;next} $1=="fpr" && p{print $10;p=0}')
[[ $actual == "$fingerprint" ]] || die 'Fingerprint ключа GitHub CLI не совпадает.'
printf '%s\n' 'deb [arch=amd64 signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main' > "$tmp/source"
for pair in "current.gpg:$key" "source:$source"; do
  src="$tmp/${pair%%:*}"; dst="${pair#*:}"
  [[ ! -L $dst ]] || die "Unexpected symlink: $dst"
  if [[ -e $dst ]]; then
    cmp -s "$src" "$dst" || die "Существующая конфигурация отличается: $dst. Не перезаписываем."
  else
    install -o root -g root -m 644 "$src" "$dst"
  fi
done
"${apt[@]}" -o APT::Update::Error-Mode=any update
# Require the release from the signed official repository, not Ubuntu's old gh.
apt-cache madison gh | awk -F'|' -v v="$version" '$2 ~ "^[[:space:]]*" v "[[:space:]]*$" && $3 ~ /https:\/\/cli.github.com\/packages/ {found=1} END{exit !found}' || die 'Выбранная версия отсутствует в официальном APT-репозитории.'
installed=$(dpkg-query -W -f='${Version}' gh 2>/dev/null || true)
[[ -z $installed || $installed == "$version" ]] || die 'Уже установлена другая версия gh; обновление отдельно.'
"${apt[@]}" -y --no-remove install "gh=$version"
[[ $(dpkg-query -W -f='${Version}' gh) == "$version" ]] || die 'Версия пакета gh не совпадает.'
cd /
runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 /usr/bin/gh --version
printf '%s\n' 'GitHub CLI установлен. Авторизация и создание приватных репозиториев не выполнялись.'
