#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$(realpath "$0")")/.."
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
source scripts/common.sh
[[ $EUID == 0 ]] || die 'Требуется root'
runtime
read -r domain _ < "$state/install"
valid_domain "$domain" || die 'Некорректный адрес студии'
systemctl is-active --quiet business-guard
systemctl is-active --quiet business-studio-caddy
systemctl is-enabled business-guard business-studio-caddy
nft list chain inet studio_guard input | grep 'policy drop' >/dev/null
[[ $(loginctl show-user developer -p Linger --value) == yes && ! -S /var/run/docker.sock ]]
dev systemctl --user is-enabled hapi-hub hapi-runner docker
for unit in hapi-hub hapi-runner docker; do dev systemctl --user is-active "$unit"; done
dev node --version
dev git --version
dev python3 --version
dev gh --version
dev codex --version
dev hapi --version
dev caddy version
dev docker compose version
dev docker context show | grep -qx rootless
dev docker info --format '{{json .SecurityOptions}}' | grep -q rootless
[[ $(dev docker info --format '{{.CgroupDriver}}') == systemd ]]
dev test -S "$run/docker.sock"
for item in cpu memory pids; do grep -qw "$item" "/sys/fs/cgroup/user.slice/user-$uid.slice/user@$uid.service/cgroup.controllers"; done
dev test -S "$run/business-studio-caddy.sock"
cmp files/AGENTS.md "$home/.codex/AGENTS.md"
echo "c2eb3a02457d93d3a3ddec08a7a0c77e8ceba65a277ae25e229bdd14f1173e29  $home/.agents/skills/autopilot/SKILL.md" | sha256sum --check --status
dev python3 -c 'from pathlib import Path
import json
s=Path.home()/".hapi/settings.json"
assert not s.stat().st_mode & 0o077 and json.loads(s.read_text())["cliApiToken"]'
curl -fsS --max-time 5 http://127.0.0.1:3006/health -o /dev/null
[[ $(ss -H -ltn 'sport = :3006' | awk '{print $4}') == 127.0.0.1:3006 ]]
snapshot() {
    dev systemctl --user show hapi-hub hapi-runner -p NRestarts -p MainPID
}
before=$(snapshot)
sleep 12
[[ $before == "$(snapshot)" ]] || die 'HAPI перезапускается'
pid=$(dev systemctl --user show hapi-runner -p MainPID --value)
[[ $pid -gt 1 && $(readlink "/proc/$pid/exe") == "$home/.local/lib/node_modules/@twsxtd/hapi-linux-x64/bin/hapi" ]]
dev python3 -c 'import json,sys,socket,pathlib
state=json.loads((pathlib.Path.home()/".hapi/runner.state.json").read_text())
assert state["pid"]==int(sys.argv[1])
socket.create_connection(("127.0.0.1",state["httpPort"]),3).close()' "$pid"
curl -fsS --retry 12 --retry-all-errors --retry-delay 5 --max-time 8 \
    --resolve "$domain:443:127.0.0.1" "https://$domain/health" -o /dev/null
echo "Службы проверены. Откройте https://$domain и выполните вход по README.md."
