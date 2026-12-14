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
