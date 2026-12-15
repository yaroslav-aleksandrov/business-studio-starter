#!/usr/bin/env bash
# Transactional address change, launched inside the independent RC2 service.
set +x
set -Eeuo pipefail
umask 077
export LC_ALL=C.UTF-8
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 && -t 0 && -t 1 ]] || die 'Требуется личный терминал root.'
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
state=/var/lib/business-studio
marker=$state/https-origin
journal=$state/address-change-pending
[[ $(cat "$state/install-progress") == complete && -f $marker && ! -L $marker && ! -L $journal ]] || die 'Требуется завершённая стандартная установка RC1 или RC2.'
exec 9>/run/lock/business-studio-install.lock
flock -w 25 9 || die 'Другой установщик работает.'
read -r remote_address remote_port local_ip local_port <<< "$SSH_CONNECTION"
[[ $local_port == 22 ]] || die 'Требуется SSH.'
uid=$(id -u developer)
[[ $uid != 0 && $(id -Gn developer) == developer ]] || die 'Неожиданный пользователь.'
as_dev() { runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 "$@" 9>&-; }
usctl() { as_dev env XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" systemctl --user --no-pager "$@"; }
# Check compatibility of live components before touching routes/settings.
if [[ ! -f $journal ]]; then
[[ $(caddy version) == "v2.11.9 "* ]] || die 'Неожиданная версия Caddy; смена адреса не выполняется.'
[[ $(as_dev /opt/business-node/24.24.0/bin/node --version) == v24.24.0 ]] ||
  die 'Неожиданная версия Node.js; смена адреса не выполняется.'
[[ $(as_dev env PATH=/opt/business-node/24.24.0/bin:/home/developer/.local/bin:/usr/bin:/bin hapi --version) == *0.37.3* ]] ||
  die 'Неожиданная версия HAPI; смена адреса не выполняется.'
[[ $(systemctl show business-studio-caddy.service -p User --value) == developer &&
   $(stat -c '%a:%U:%G' /run/business-studio-caddy/admin.sock 2>/dev/null) == 600:developer:developer &&
   -z $(ss -H -ltn 'sport = :2019') &&
   $(ss -H -ltn 'sport = :3006' | awk '{print $4}') == 127.0.0.1:3006 ]] ||
  die 'Конфигурация служб отличается от штатной; смена адреса не выполняется.'
fi
config=/home/developer/.config/business-studio/caddy/Caddyfile
caddy_reload() {
  as_dev caddy validate --config "$config" --adapter caddyfile >/dev/null 2>&1 &&
  as_dev caddy reload --config "$config" --adapter caddyfile --address unix//run/business-studio-caddy/admin.sock >/dev/null 2>&1
}
edit() { as_dev python3 - "$old" "$new" "$1" < "$base/address-config.py"; }
check_host() { timeout 20s python3 "$base/validate-host.py" "$1" "$local_ip"; }
https_check() { as_dev python3 - "$1" "$local_ip" "$2" < "$base/verify-address.py"; }
write_state() {
  local target=$1 value=$2 temp
  temp=$(mktemp "$state/.address.XXXXXXXX")
  printf '%s\n' "$value" > "$temp"
  sync -f "$temp"
  mv -T -- "$temp" "$target"
  sync -f "$state"
}
rollback() {
  echo 'Восстанавливаем прежнюю конфигурацию Studio...'
  # Do not discard recovery information until every restore operation succeeds.
  local failed=0
  if edit rollback; then
    caddy_reload || failed=1
  else
    failed=1
  fi
  if usctl stop hapi-runner.service hapi-hub.service; then
    edit settings-old || failed=1
  else
    failed=1
  fi
  usctl start hapi-hub.service hapi-runner.service || failed=1
  [[ $failed == 0 ]] || return 1
  write_state "$marker" "$old" || return 1
  rm -f -- "$journal" || return 1
  echo "Прежняя конфигурация восстановлена: https://$old"
  if ! https_check "$old" auth; then echo 'Прежний адрес пока не подтвердил HTTPS/API; проверьте DNS и службы.'; fi
}
# Recover an unfinished transaction (e.g. power loss), before accepting a new one.
if [[ -f $journal ]]; then
  read -r old new extra < "$journal"
  [[ -z ${extra:-} && -n $old && -n $new ]] || die 'Некорректный журнал; требуется диагностика.'
  python3 -B - "$base" "$old" "$new" <<'PY'
import importlib.util,sys
spec=importlib.util.spec_from_file_location("hosts",sys.argv[1]+"/validate-host.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
if not all(m.valid_host(x) for x in sys.argv[2:]): raise SystemExit("Invalid journal")
PY
  rollback || die 'Откат не завершён; повторите режим смены адреса после устранения ошибки.'
  exit 0
fi
old=$(cat "$marker")
echo "Текущий адрес: https://$old"
read -rp 'Новый домен или публичный IPv4 этого VPS (Enter — отменить): ' new
new=${new,,}
[[ -n $new && $new != "$old" ]] || { echo 'Адрес не изменён.'; exit 0; }
check_host "$new"
[[ $(systemctl show business-studio-caddy.service -p User --value) == developer ]] &&
systemctl is-active --quiet business-studio-caddy.service &&
usctl is-active --quiet hapi-hub.service && usctl is-active --quiet hapi-runner.service || die 'Сначала восстановите штатные службы.'
# The old DNS can already be stale; only the syntax is needed for rollback.
python3 -B - "$base" "$old" <<'PY'
import importlib.util,sys
spec=importlib.util.spec_from_file_location("hosts",sys.argv[1]+"/validate-host.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
if not m.valid_host(sys.argv[2]): raise SystemExit("Invalid current host")
PY
edit check
printf 'Новый адрес: https://%s\n' "$new"
printf '%s\n' 'Завершите активные задачи ИИ и закройте Studio. Hub и Runner будут кратковременно перезапущены; проекты, история и пароль не меняются. Маршруты приложений не изменяются. После перехода потребуется войти в браузере заново.'
read -rp 'Все задачи завершены? 1 — сменить адрес, иначе отмена: ' reply
[[ $reply == 1 ]] || { echo 'Отменено.'; exit 0; }
write_state "$journal" "$old $new"
# Trap ordinary failures and signals. A hard kill or reboot is recovered on next launch.
on_exit() {
  rc=$?
  trap - EXIT INT TERM
  if [[ -f $journal ]]; then
    if ! rollback; then
      echo 'Автоматический откат не завершён. Журнал сохранён; повторите режим смены адреса.' >&2
      exit 1
    fi
  fi
  exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Stage both routes, preserving old Studio until the new certificate is ready.
edit stage
caddy_reload || die 'Не удалось применить временный маршрут Caddy.'
echo 'Получаем доверенный сертификат нового адреса; старый маршрут пока сохранён.'
ready=0
for ((i=0;i<60;i++)); do
  if https_check "$new" health >/dev/null 2>&1; then ready=1; break; fi
  sleep 2
done
[[ $ready == 1 ]] || die 'Не получен доверенный HTTPS для нового адреса.'
check_host "$new"
usctl stop hapi-runner.service hapi-hub.service
edit settings-new
usctl start hapi-hub.service hapi-runner.service
ready=0
for ((i=0;i<30;i++)); do
  if https_check "$new" auth >/dev/null 2>&1; then ready=1; break; fi
  sleep 2
done
[[ $ready == 1 ]] || die 'Не подтверждены авторизация и Runner на новом адресе.'
edit final
caddy_reload || die 'Не удалось применить окончательный маршрут.'
check_host "$new"
https_check "$new" auth
write_state "$marker" "$new"
rm -f -- "$journal"
trap - EXIT INT TERM
printf 'Адрес Studio изменён: https://%s\nПароль прежний. Откройте новый адрес и войдите.\n' "$new"
