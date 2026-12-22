#!/usr/bin/env bash
# Shared tmux mechanics. Caller supplies a private socket and result path.
session_exists() { tmux -S "$sock" has-session -t '=install' 2>/dev/null; }
write_result() {
  local rc=$1 temp
  [[ $rc =~ ^[0-9]{1,3}$ ]] && (( rc <= 255 )) || return 1
  temp=$(mktemp "$run/.result.XXXXXXXX")
  printf '%s\n' "$rc" > "$temp"
  mv -T -- "$temp" "$run/result"
}
read_result() {
  local rc
  [[ -f $run/result && ! -L $run/result ]] || return 1
  rc=$(cat "$run/result")
  [[ $rc =~ ^[0-9]{1,3}$ ]] && (( rc <= 255 )) || return 1
  printf '%s\n' "$rc"
}
supervise_session() {
  # No shell startup files, tmux plugins, transcript files or pipe-pane logs.
  # The worker is an explicitly selected command in a dedicated root session.
  tmux -S "$sock" -f /dev/null new-session -d -s install -x 100 -y 30 "$1" ||
    { write_result 1; return 1; }
  while session_exists; do sleep 0.3; done
  if ! read_result >/dev/null; then write_result 1; fi
}

# Only call with launch + installer lock held and no active session/service.
update_checkout() {
  local ref=$1 next current
  [[ -z $(git status --porcelain) && $(cat installer-protocol) == rc2-1 ]] || return 2
  if ! timeout 60s git fetch --quiet --no-tags origin "$ref"; then
    echo 'GitHub пока недоступен. Используем уже сохранённую версию установщика.'
    return 0
  fi
  next=$(git rev-parse FETCH_HEAD) || return 2
  current=$(git rev-parse HEAD) || return 2
  [[ $next != "$current" ]] || return 0
  [[ $(git show "$next:installer-protocol" 2>/dev/null || true) == rc2-1 ]] &&
    git merge-base --is-ancestor HEAD "$next" || return 2
  git -c core.hooksPath=/dev/null merge --quiet --ff-only "$next" || return 2
  echo 'Совместимые исправления установщика получены.'
}

# Do not disappear into tmux's alternate screen before the owner can read
# the final address/password or failure. Planned handoffs must stay automatic.
run_worker() {
  local rc=0 unused
  "$@" || rc=$?
  case "$rc" in
    75|76|79|80) ;;
    0) printf '\nСохраните адрес и пароль (если показан). Нажмите Enter для завершения.\n'; IFS= read -r unused || true ;;
    *) printf '\nПрочитайте сообщение об ошибке. Нажмите Enter, чтобы закрыть этап и получить диагностический отчёт.\n'; IFS= read -r unused || true ;;
  esac
  write_result "$rc"
  return "$rc"
}
