#!/usr/bin/env bash
# Ubuntu 24.04: upstream-documented AppArmor profile for Codex/bubblewrap.
set -Eeuo pipefail
export LC_ALL=C
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
home=/home/developer
[[ -x /usr/bin/bwrap && -x $home/.local/bin/codex ]] || die 'Сначала установите runtime.'
systemctl is-active --quiet apparmor || die 'AppArmor не активен.'
[[ $(sysctl -n kernel.apparmor_restrict_unprivileged_userns) == 1 ]] || die 'Глобальное ограничение user namespaces не включено; требуется отдельная диагностика.'
export DEBIAN_FRONTEND=noninteractive
apt-get -o DPkg::Lock::Timeout=300 -o APT::Update::Error-Mode=any update
apt-get -o DPkg::Lock::Timeout=300 -y --no-remove install apparmor-profiles apparmor-utils
src=/usr/share/apparmor/extra-profiles/bwrap-userns-restrict
dst=/etc/apparmor.d/bwrap-userns-restrict
[[ -f $src && ! -L $src ]] || die 'Штатный профиль Ubuntu не найден.'
[[ ! -L $dst ]] || die 'Неожиданная ссылка профиля.'
[[ ! -e /etc/apparmor.d/disable/bwrap-userns-restrict && ! -L /etc/apparmor.d/disable/bwrap-userns-restrict ]] || die 'Профиль явно отключён администратором.'
if [[ -e $dst ]]; then
  cmp -s "$src" "$dst" || die 'Существующий профиль отличается от штатного. Не перезаписываем.'
else
  # Conservative conflict guard, not a complete AppArmor policy analyzer.
  if aa-status | grep -Ei '(^|[[:space:]/])bwrap([[:space:]/_-]|$)|bubblewrap'; then
    die 'Обнаружен загруженный профиль bubblewrap; требуется отдельная проверка.'
  fi
  if grep -rIlE '/(usr/)?bin/bwrap([^[:alnum:]_-]|$)' /etc/apparmor.d; then
    die 'Найдены упоминания bwrap в существующих профилях; проверьте конфликт вручную.'
  fi
  apparmor_parser -Q -T "$src"
  install -o root -g root -m 0644 "$src" "$dst"
fi
apparmor_parser -r -T "$dst"
systemctl is-active --quiet apparmor
[[ $(sysctl -n kernel.apparmor_restrict_unprivileged_userns) == 1 ]] || die 'Глобальное ограничение изменилось.'
printf '\n=== Sandbox smoke test (developer) ===\n'
cd "$home/projects"
runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer LANG=C.UTF-8 PATH="/opt/business-node/24.24.0/bin:$home/.local/bin:/usr/bin:/bin" \
  "$home/.local/bin/codex" sandbox --permission-profile :workspace -- /usr/bin/python3 -c 'print("Codex sandbox: Python OK")'
printf '%s\n' 'Штатный профиль загружен, глобальное ограничение сохранено. Проверка запуска Python завершена. HAPI и токены не изменялись.'
