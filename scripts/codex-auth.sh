#!/usr/bin/env bash
# Owner-operated Codex login; do not capture device codes or credentials.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die 'Запустите от root.'
[[ $# == 1 ]] || die 'Ожидается --login или --status.'
case "$1" in
  --login) [[ -t 0 && -t 1 ]] || die 'Для входа нужен интерактивный терминал.'; args=(login --device-auth) ;;
  --status) args=(login status) ;;
  *) die 'Ожидается --login или --status.' ;;
esac
home=/home/developer
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
[[ -x $home/.local/bin/codex && -x /opt/business-node/24.24.0/bin/node ]] || die 'Сначала установите среду выполнения.'
if [[ $1 == --login ]]; then
  printf '%s\n' 'Перед входом проверьте на https://chatgpt.com: меню профиля → Настройки → Безопасность и вход → разрешение входа по коду устройства для Codex (Device code sign-in). Включите при необходимости.' 'Вход подтверждайте только кодом, полученным в этом терминале. Не передавайте код другим людям или в чат.'
fi
cd "$home/projects"
exec runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer SHELL=/bin/bash TERM="${TERM:-dumb}" LANG=C.UTF-8 PATH="/opt/business-node/24.24.0/bin:$home/.local/bin:/usr/bin:/bin" "$home/.local/bin/codex" "${args[@]}"
