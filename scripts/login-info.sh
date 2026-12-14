#!/usr/bin/env bash
# Owner-operated; never use in logs or CI.
set +x
set -Eeuo pipefail
umask 077
[[ $EUID == 0 && $# == 0 && -t 0 && -t 1 ]] || { echo 'Нужен личный интерактивный терминал root.' >&2; exit 1; }
state=/var/lib/business-studio
[[ -f $state/install-progress && $(cat "$state/install-progress") == complete ]] || { echo 'Сначала завершите установку.' >&2; exit 1; }
[[ -f $state/https-origin && ! -L $state/https-origin ]] || exit 1
host=$(cat "$state/https-origin")
[[ $host =~ ^[a-z0-9.-]+$ ]] || exit 1
printf '\nBusiness Studio: https://%s\n' "$host"
printf '%s\n' 'Пароль для входа будет показан только по вашему запросу. Не записывайте экран и не пересылайте пароль.'
read -rp 'Показать пароль сейчас? 1 — да, 0 — позже: ' reply
case "$reply" in
  1)
    cd /
    runuser -u developer -- env -i HOME=/home/developer PATH=/usr/bin:/bin python3 - <<'PY'
import json, os, pathlib
p = pathlib.Path.home()/".hapi/settings.json"
if p.is_symlink() or not p.is_file() or p.stat().st_uid != os.getuid() or p.stat().st_mode & 0o077:
    raise SystemExit("Некорректные права файла HAPI")
token = json.loads(p.read_text()).get("cliApiToken")
if not isinstance(token,str) or len(token)<43 or any(c.isspace() for c in token):
    raise SystemExit("Не удалось получить пароль HAPI")
print("Пароль Business Studio:",token)
PY
    printf '%s\n' 'Сохраните пароль в своём менеджере паролей, откройте адрес в браузере и войдите.'
    ;;
  0) printf '%s\n' 'Повторный запуск локальной программы снова предложит показать пароль.' ;;
  *) printf '%s\n' 'Пароль не показан. Повторите запуск при необходимости.' ;;
esac
