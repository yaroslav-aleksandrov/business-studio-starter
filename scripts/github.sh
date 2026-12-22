#!/usr/bin/env bash
# Install official GitHub CLI; no login, credential changes or repository writes.
set -Eeuo pipefail
export LC_ALL=C
umask 077
die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
# 2.108.0 fixes vulnerabilities disclosed in the 16 Dec 2026 upstream release.
# Stable APT keeps moving, so a fixed historical package cannot be assumed present.
minimum=2.108.0
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$base/github-version.sh"
key=/etc/apt/keyrings/githubcli-archive-keyring.gpg
source=/etc/apt/sources.list.d/github-cli.list
fingerprint=7F38BBB59D064DBCB3D84D725612B36462313325
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export DEBIAN_FRONTEND=noninteractive
apt=(apt-get -o DPkg::Lock::Timeout=300)
"${apt[@]}" -y --no-remove install ca-certificates curl gnupg || die 'Не удалось подготовить пакеты для GitHub CLI.' 28
install -d -o root -g root -m 755 /etc/apt/keyrings
mkdir -m 700 "$tmp/gnupg"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 --max-time 120 \
  https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "$tmp/key.gpg" || die 'Не удалось скачать ключ подписи GitHub CLI.' 27
gpg --homedir "$tmp/gnupg" --batch --import "$tmp/key.gpg" || die 'Не удалось прочитать ключ подписи GitHub CLI.' 26
# Export only the current, independently documented primary signing key.
gpg --homedir "$tmp/gnupg" --batch --export "$fingerprint" > "$tmp/current.gpg"
[[ -s $tmp/current.gpg ]] || die 'Новый ключ GitHub CLI не найден.' 26
actual=$(gpg --homedir "$tmp/gnupg" --batch --show-keys --with-colons "$tmp/current.gpg" | awk -F: '$1=="pub"{p=1;next} $1=="fpr" && p{print $10;p=0}')
[[ $actual == "$fingerprint" ]] || die 'Fingerprint ключа GitHub CLI не совпадает.' 26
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
"${apt[@]}" -o APT::Update::Error-Mode=any update || die 'Не удалось обновить сведения о пакетах GitHub CLI.' 21
# No automatic downgrade, major upgrade, unsigned fallback or Ubuntu community gh.
installed=$(dpkg-query -W -f='${Version}' gh 2>/dev/null || true)
selection_rc=0
version=$(apt-cache madison gh | github_select_version "$minimum" "$installed") || selection_rc=$?
case "$selection_rc" in
  0) ;;
  2) die 'Установленная версия GitHub CLI не подтверждена или устарела; автоматическое обновление не выполняется.' 23 ;;
  *) die "В подписанном репозитории GitHub нет однозначной версии 2.x не ниже $minimum. Повторите запуск позже." 22 ;;
esac
printf 'GitHub CLI: выбрана версия %s из официального APT.\n' "$version"
"${apt[@]}" -y --no-remove install "gh=$version" || die 'Не удалось установить выбранную версию GitHub CLI.' 24
[[ $(dpkg-query -W -f='${Status}' gh) == 'install ok installed' &&
   $(dpkg-query -W -f='${Version}' gh) == "$version" ]] || die 'Версия или состояние пакета gh не совпадает.' 25
cd /
runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 /usr/bin/gh --version
printf '%s\n' 'GitHub CLI установлен. Авторизация и создание приватных репозиториев не выполнялись.'
