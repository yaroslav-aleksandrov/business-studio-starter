#!/usr/bin/env bash
# Stage 4: local HAPI Hub and Runner, supervised by developer's user manager.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
home=/home/developer
uid=$(id -u developer)
runtime_path="/opt/business-node/24.24.0/bin:$home/.local/bin:/usr/bin:/bin"
[[ -d $home/projects && -x $home/.local/bin/hapi && -x $home/.local/bin/codex ]] || die 'Сначала установите среду.'
as_dev() {
  runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer SHELL=/bin/bash LANG=C.UTF-8 PATH="$runtime_path" "$@"
}
usctl() {
  as_dev env XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" systemctl --user --no-pager "$@"
}
cd /
as_dev codex login status
[[ $(as_dev hapi --version) == *0.37.3* ]] || die 'Неожиданная версия HAPI.'
# KillMode=process must track the actual Runner, not its Node launcher.
runner_bin=/home/developer/.local/lib/node_modules/@twsxtd/hapi/node_modules/@twsxtd/hapi-linux-x64/bin/hapi
as_dev test -x "$runner_bin" || die "Отсутствует бинарный файл HAPI Runner 0.37.3."
# Persist a strong token before first startup, so it need not be auto-generated
# and printed by the hub. Never overwrite an existing settings.json.
as_dev python3 - <<'PY'
import os, json, pathlib, secrets, stat
os.umask(0o077)
d = pathlib.Path.home() / ".hapi"
d.mkdir(mode=0o700, exist_ok=True)
if d.is_symlink() or not d.is_dir() or d.stat().st_uid != os.getuid():
    raise SystemExit("Unexpected HAPI data directory")
d.chmod(0o700)
p = d / "settings.json"
if not p.exists() and not p.is_symlink():
    with p.open("x", encoding="utf-8") as f:
        json.dump({
            "cliApiToken": secrets.token_urlsafe(32),
            "peerSpawnDefaults": {"agent": "codex", "permissionMode": "autoReview"},
            "sessionSummaryContract": True,
            "sessionSummaryInChat": False,
            "translateInputByDefault": False,
        }, f)
        f.write("\n")
if p.is_symlink() or not p.is_file() or p.stat().st_uid != os.getuid():
    raise SystemExit("Unexpected HAPI settings file")
p.chmod(0o600)
t = json.loads(p.read_text())["cliApiToken"]
if not isinstance(t, str) or len(t) < 43 or ":" in t or any(c.isspace() for c in t):
    raise SystemExit("Existing HAPI access token needs review; not overwritten")
print("HAPI access token: configured (not displayed)")
PY

# Use administrator-owned user unit files; enable only in developer's user manager.
# Existing different unit files are never silently overwritten.
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cat > "$tmp/hapi-hub.service" <<'UNIT'
[Unit]
Description=HAPI Hub (Business Studio)
After=network.target

[Service]
Type=simple
WorkingDirectory=/home/developer
Environment=PATH=/opt/business-node/24.24.0/bin:/home/developer/.local/bin:/usr/bin:/bin
Environment=HAPI_HOME=/home/developer/.hapi
Environment=HAPI_ANDROID_PUSH=off
Environment=HAPI_IOS_PUSH=off
UMask=0077
ExecStart=/home/developer/.local/bin/hapi hub --no-relay --host 127.0.0.1 --port 3006
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
cat > "$tmp/hapi-runner.service" <<UNIT
[Unit]
Description=HAPI Runner (Business Studio)
Wants=hapi-hub.service
After=network.target hapi-hub.service

[Service]
Type=simple
WorkingDirectory=/home/developer/projects
Environment=PATH=/opt/business-node/24.24.0/bin:/home/developer/.local/bin:/usr/bin:/bin
Environment=HAPI_HOME=/home/developer/.hapi
Environment=HAPI_API_URL=http://127.0.0.1:3006
Environment=HAPI_RUNNER_SUPERVISED=1
UMask=0077
KillMode=process
ExecStart=$runner_bin runner start-sync --workspace-root /home/developer/projects
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
install -d -o root -g root -m 755 /etc/systemd/user
for unit in hapi-hub.service hapi-runner.service; do
  target="/etc/systemd/user/$unit"
  [[ ! -L $target ]] || die "Unexpected unit symlink: $target"
  if [[ -e $target ]]; then
    cmp -s "$tmp/$unit" "$target" || die "Existing unit differs: $target"
  else
    install -o root -g root -m 644 "$tmp/$unit" "$target"
  fi
done
loginctl enable-linger developer
systemctl start "user@$uid.service"
usctl daemon-reload
for unit in hapi-hub.service hapi-runner.service; do
  expected="/etc/systemd/user/$unit"
  actual=$(usctl show --no-pager -p FragmentPath --value "$unit")
  load_state=$(usctl show --no-pager -p LoadState --value "$unit")
  printf 'Unit %s: %s (%s)\n' "$unit" "${actual:-<empty>}" "$load_state"
  # XDG and systemd search paths can refer to the same file via directory aliases.
  # Accept only the very same file, never a competing unit with identical text.
  [[ $load_state == loaded && -n $actual && $actual -ef $expected ]] ||
    die "Unexpected effective unit: $unit; expected same file as $expected"
  dropins=$(usctl show --no-pager -p DropInPaths --value "$unit")
  [[ -z $dropins ]] || die "Unexpected unit drop-ins: $unit ($dropins)"
done
if ! usctl is-active --quiet hapi-hub.service; then
  [[ -z $(ss -H -ltn 'sport = :3006') ]] || die 'Порт 3006 уже занят.'
fi
usctl enable --now hapi-hub.service
ready=0
for ((i=0;i<30;i++)); do
  if curl --noproxy '*' -fsS --max-time 2 http://127.0.0.1:3006/health >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
[[ $ready == 1 ]] || die 'Hub не ответил на /health. Проверить локальный журнал без публикации секретов.'
listeners=$(ss -H -ltn 'sport = :3006' | awk '{print $4}')
[[ $listeners == 127.0.0.1:3006 ]] || die 'Hub не ограничен ожидаемым loopback-адресом.'
usctl enable --now hapi-runner.service
# Check the documented local auth/API paths. Token and JWT never appear in output,
# command arguments or environment; no external request is made.
as_dev python3 - <<'PY'
import json, pathlib, time, urllib.request, urllib.error
base = "http://127.0.0.1:3006"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
def request(path, data=None, jwt=None):
    headers = {"Content-Type": "application/json"}
    if jwt:
        headers["Authorization"] = "Bearer " + jwt
    req = urllib.request.Request(base + path, data=data, headers=headers)
    with opener.open(req, timeout=3) as r:
        return json.load(r)
try:
    request("/api/machines")
except urllib.error.HTTPError as e:
    if e.code != 401:
        raise SystemExit("Unexpected unauthenticated API status")
else:
    raise SystemExit("Unauthenticated machine API is accessible")
print("Unauthenticated /api/machines: denied (401)")
token = json.loads((pathlib.Path.home()/".hapi/settings.json").read_text())["cliApiToken"]
try:
    jwt = request("/api/auth", json.dumps({"accessToken": token}).encode())["token"]
except Exception:
    raise SystemExit("Local HAPI authentication failed") from None
print("Local HAPI authentication: OK")
for _ in range(45):
    try:
        machines = request("/api/machines", jwt=jwt)["machines"]
        if machines:
            print("Online machines:", len(machines))
            break
    except Exception:
        pass
    time.sleep(1)
else:
    raise SystemExit("Runner did not register as an online machine")
PY
printf '\n=== Services ===\n'
for unit in hapi-hub.service hapi-runner.service; do
  printf '%s: ' "$unit"; usctl is-active "$unit"
  printf '%s autostart: ' "$unit"; usctl is-enabled "$unit"
done
pid=$(usctl show hapi-runner.service -p MainPID --value)
[[ $pid =~ ^[1-9][0-9]*$ && /proc/$pid/exe -ef $runner_bin ]] || die "systemd не отслеживает бинарный процесс Runner."
loginctl show-user developer -p Linger
printf '=== Listener ===\n'
ss -H -ltn 'sport = :3006'
printf '%s\n' 'HAPI локально готов. HTTPS ещё не настроен. Публичные порты не открывались.'
