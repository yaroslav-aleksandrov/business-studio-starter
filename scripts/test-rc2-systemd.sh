#!/usr/bin/env bash
# Run only in isolated CI with systemd. No real installation, account, or network.
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
[[ $EUID == 0 && $(ps -p 1 -o comm=) == systemd ]] || { echo 'Requires isolated root/systemd CI'; exit 1; }
work=$(mktemp -d)
unit="studio-rc2-test-$(cat /proc/sys/kernel/random/uuid).service"
sock=$work/tmux.sock
cleanup() {
  systemctl stop "$unit" 2>/dev/null || true
  rm -rf -- "$work"
}
trap cleanup EXIT
cat > "$work/worker" <<'WORKER'
set -euo pipefail
source "$1"
run=$2
exec 9>"$run/lock"
flock -n 9
printf '%s\n' "$$" > "$run/pid"
sleep 300 9>&- &
printf '%s\n' "$!" > "$run/child"
IFS= read -rs answer
[[ $answer == synthetic ]]
write_result 76
WORKER
systemd-run --quiet --collect --unit="$unit" --property=Type=exec \
  --property=KillMode=control-group --property=TimeoutStopSec=15s \
  /bin/bash -c 'set -euo pipefail; source "$1"; run=$2; sock="$run/tmux.sock"; supervise_session "exec bash $run/worker $1 $run"' bash "$base/scripts/session-common.sh" "$work"
for ((i=0;i<100;i++)); do
  [[ -s $work/child ]] && break
  sleep 0.1
done
[[ -s $work/child ]]
pid=$(cat "$work/pid")
child=$(cat "$work/child")
systemctl is-active --quiet "$unit"
grep -Fq "$unit" "/proc/$pid/cgroup"
grep -Fq "$unit" "/proc/$child/cgroup"
! flock -n "$work/lock" true
# Stop the worker pane as a simulated unexpected process death; service must
# terminate its own children and allow the installer lock to be reacquired.
kill -TERM "$pid"
for ((i=0;i<100;i++)); do
  if ! systemctl is-active --quiet "$unit" && flock -n "$work/lock" true; then break; fi
  sleep 0.2
done
! systemctl is-active --quiet "$unit"
flock -n "$work/lock" true
# A zombie may await PID 1; it is no longer executing or holding descriptors.
if [[ -r /proc/$child/stat ]]; then
  [[ $(awk '{print $3}' "/proc/$child/stat") == Z ]]
fi
[[ $(cat "$work/result") == 1 ]]
echo 'PASS transient systemd service owns tmux worker, cleans failed worker and releases lock'
