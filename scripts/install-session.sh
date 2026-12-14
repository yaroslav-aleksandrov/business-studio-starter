#!/usr/bin/env bash
# RC2 persistent interactive installer. Do not use for upgrades of running applications.
set +x
set -Eeuo pipefail
umask 077
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 ]] || die 'Требуется root.'
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
[[ $base == /root/business-studio-starter ]] || die 'Неожиданный каталог установщика.'
run=/run/business-studio-rc2
sock=$run/tmux.sock
state=/var/lib/business-studio
unit=business-studio-rc2-session.service
lock=/run/lock/business-studio-install.lock
[[ ! -L $run ]] || die 'Неверный каталог сессии.'
install -d -o root -g root -m 700 "$run"
[[ $(stat -c '%u:%a' "$run") == 0:700 ]] || die 'Неверные права каталога сессии.'
source "$base/scripts/session-common.sh"

case "${1:---attach}" in
  --worker)
    # This process is in the independent systemd service, not in the SSH login scope.
    rc=0
    bash "$base/setup.sh" --install-managed || rc=$?
    write_result "$rc"
    exit "$rc"
    ;;
  --supervise)
    [[ $# == 2 ]] || die 'Не передан контекст SSH.'
    export SSH_CONNECTION=$2 HOME=/root TERM=xterm-256color
    supervise_session "exec /bin/bash $base/scripts/install-session.sh --worker"
    exit
    ;;
  --attach) [[ $# -le 1 && -t 0 && -t 1 ]] || die 'Нужен интерактивный терминал.' ;;
  *) die 'Неизвестный режим сессии.' ;;
esac
[[ -n ${SSH_CONNECTION:-} && ${SSH_CONNECTION##* } == 22 ]] || die 'Требуется SSH на порту 22.'
[[ $SSH_CONNECTION =~ ^[0-9a-fA-F.:]+\ [0-9]+\ [0-9a-fA-F.:]+\ 22$ ]] || die 'Некорректный контекст SSH.'
[[ ! -L $run/launch.lock && ! -L $lock ]] || die 'Неожиданная ссылка блокировки.'
exec 8>"$run/launch.lock"
flock -w 30 8 || die 'Другой клиент готовит установку. Повторите запуск.'
service_busy() {
  case "$(systemctl show "$unit" -p ActiveState --value 2>/dev/null || true)" in
    active|activating|deactivating|reloading) return 0 ;;
    *) return 1 ;;
  esac
}
# Wait for an existing service to create its session or finish teardown.
for ((i=0;i<60;i++)); do
  if session_exists || ! service_busy; then break; fi
  sleep 0.25
done
if ! session_exists; then
  if service_busy; then
    echo 'Предыдущий этап ещё завершается. Подключение будет повторено.'
    exit 78
  fi
  # The previous worker's cgroup has stopped. Never kill arbitrary lock holders.
  exec 9>"$lock"
  if ! flock -n 9; then
    echo 'Обнаружен другой установщик вне сессии RC2. Не изменяем его и не снимаем блокировку принудительно.'
    echo 'Если это прежний RC1, завершите его отдельно; не переустанавливайте VPS.'
    exit 1
  fi
  cd "$base"
  [[ $(git config --get remote.origin.url) == https://github.com/yaroslav-aleksandrov/business-studio-starter.git &&
     $(git symbolic-ref --short HEAD) == release/rootless-installer-rc2 &&
     -z $(git status --porcelain) ]] || die 'Локальные файлы установщика изменены или это другая ветка.'
  [[ $(cat installer-protocol) == rc2-1 ]] || die 'Неизвестный протокол установки.'
  # Only an idle installer may receive forward-compatible fixes.
  # Never update an installed system or replace code while its worker is alive.
  if [[ $(cat "$state/install-progress" 2>/dev/null || true) != complete ]]; then
    if timeout 60s git fetch --quiet --no-tags origin refs/heads/release/rootless-installer-rc2; then
      next=$(git rev-parse FETCH_HEAD)
      if [[ $next != "$(git rev-parse HEAD)" ]]; then
        [[ $(git show "$next:installer-protocol" 2>/dev/null || true) == rc2-1 ]] &&
          git merge-base --is-ancestor HEAD "$next" ||
          die 'Обнаружена несовместимая версия установщика; автоматическое обновление отменено.'
        git -c core.hooksPath=/dev/null merge --ff-only "$next" ||
          die 'Не удалось безопасно применить исправление.'
        echo 'Совместимые исправления установщика получены.'
      fi
    else
      echo 'GitHub пока недоступен. Используем уже сохранённую версию установщика.'
    fi
  fi
  printf 'Версия установщика: %s\n' "$(git rev-parse HEAD)"
  rm -f -- "$run/result"
  # systemd starts a separate cgroup. Neither logout nor a killed SSH client
  # owns this cgroup. The service cleans up its own remaining children on exit.
  systemd-run --quiet --collect --unit="$unit" --property=Type=exec \
    --property=KillMode=control-group --property=TimeoutStopSec=15s \
    /bin/bash "$base/scripts/install-session.sh" --supervise "$SSH_CONNECTION" 8>&- 9>&- ||
      die 'Не удалось запустить независимую сессию.'
  # Release the installer lock; the worker acquires it with bounded waiting.
  exec 9>&-
fi
# Keep launch lock through session creation; do not hold it during user interaction.
for ((i=0;i<60;i++)); do
  if session_exists || [[ -f $run/result ]]; then break; fi
  sleep 0.25
done
exec 8>&-
if session_exists; then
  echo 'Подключение к сохранённой сессии Business Studio.'
  # -d detaches an earlier client, but leaves the worker and its terminal alive.
  tmux -S "$sock" attach-session -d -t '=install' || true
fi
# A detached client is not a successful installation. A new launcher reattaches.
if session_exists; then
  echo 'Установка остаётся на сервере. Повторите ту же команду для подключения.'
  exit 77
fi
for ((i=0;i<20;i++)); do
  if rc=$(read_result); then exit "$rc"; fi
  sleep 0.25
done
if service_busy; then exit 78; fi
die 'Сессия завершилась без результата. Повторный запуск продолжит по контрольной точке.'
