#!/usr/bin/env bash
# Read-only address, no secret. Caller uses verified SSH.
set -Eeuo pipefail
[[ $EUID == 0 && $# == 0 ]] || exit 1
state=/var/lib/business-studio
[[ $(cat "$state/install-progress" 2>/dev/null) == complete && -f $state/https-origin && ! -L $state/https-origin ]] || exit 1
[[ ! -e $state/address-change-pending ]] || exit 1
host=$(cat "$state/https-origin")
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
timeout 20s python3 "$base/validate-host.py" "$host"
printf '%s\n' "$host"
