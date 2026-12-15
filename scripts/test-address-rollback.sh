#!/usr/bin/env bash
# Execute the actual rollback routine with isolated synthetic operations.
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source <(sed -n '/^rollback() {$/,/^}$/p' "$base/change-address.sh")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
old=old.example.org
new=new.example.org
marker=$tmp/https-origin
journal=$tmp/pending
log=$tmp/log
printf '%s\n' "$new" > "$marker"
printf '%s %s\n' "$old" "$new" > "$journal"
edit() { echo "edit $1" >> "$log"; }
caddy_reload() { echo reload >> "$log"; [[ $fail_caddy == 0 ]]; }
usctl() { echo "service $*" >> "$log"; }
write_state() { printf '%s\n' "$2" > "$1"; }
https_check() { echo verify >> "$log"; }
fail_caddy=1
if rollback; then echo 'FAIL unexpected rollback success'; exit 1; fi
[[ -f $journal && $(cat "$marker") == "$new" ]]
grep -Fxq 'edit settings-old' "$log"
grep -Fxq 'service start hapi-hub.service hapi-runner.service' "$log"
fail_caddy=0
rollback
[[ ! -e $journal && $(cat "$marker") == "$old" ]]
echo 'PASS actual rollback routine attempts independent recovery and retains journal on failure'
