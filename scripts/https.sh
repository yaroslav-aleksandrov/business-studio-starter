#!/usr/bin/env bash
# Public HTTPS: dedicated clean VPS, non-root Caddy with developer-owned routes.
set -Eeuo pipefail
export LC_ALL=C
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -t 0 ]] || die 'Для выбора IP нужен интерактивный терминал.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
ufw status | grep -qx 'Status: active' || die 'Сначала включите UFW.'
home=/home/developer
uid=$(id -u developer)
as_dev() {
  runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 "$@"
}
usctl() {
  as_dev env XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" systemctl --user --no-pager "$@"
}
cd /
usctl is-active --quiet hapi-hub.service && usctl is-active --quiet hapi-runner.service || die 'Сначала запустите локальный HAPI.'
[[ $(ss -H -ltn 'sport = :3006' | awk '{print $4}') == 127.0.0.1:3006 ]] || die 'Hub должен слушать только 127.0.0.1:3006.'
state=/var/lib/business-studio
marker="$state/https-origin"
[[ ! -L $marker ]] || die 'Unexpected HTTPS marker.'
if [[ -f $marker ]]; then
  ip=$(cat "$marker")
else
  if [[ ${BUSINESS_STUDIO_MANAGED:-0} == 1 ]]; then
    read -r remote_address remote_port ip local_port <<< "$SSH_CONNECTION"
    [[ -n $ip && $local_port == 22 ]] || die 'Не удалось определить IPv4 сервера.'
    printf 'Адрес Business Studio: https://%s\n' "$ip"
  else
    read -rp 'Публичный IPv4 или готовый DNS-адрес Studio (например, studio.example.org): ' ip
  fi
fi
python3 - "$ip" <<'PY'
import ipaddress, json, subprocess, sys, re, socket
host = sys.argv[1]
try:
    ip = ipaddress.IPv4Address(host)
except ValueError:
    if len(host)>253 or "." not in host or not all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", x) for x in host.split(".")):
        raise SystemExit("Некорректное DNS-имя; используйте lowercase ASCII/Punycode")
    addresses = json.loads(subprocess.check_output(["ip","-j","address","show"]))
    local = {a["local"] for link in addresses for a in link.get("addr_info",[]) if ipaddress.ip_address(a["local"]).is_global}
    try:
        resolved = {a[4][0] for a in socket.getaddrinfo(host,443,type=socket.SOCK_STREAM)}
    except socket.gaierror:
        raise SystemExit("DNS ещё не настроен")
    if not resolved or not resolved <= local or not any(":" not in x for x in resolved):
        raise SystemExit("DNS должен указывать только на публичные адреса этого VPS, включая IPv4")
    raise SystemExit(0)
if not ip.is_global or ip.is_multicast or ip.is_reserved:
    raise SystemExit("Нужен публичный unicast IPv4")
addresses = json.loads(subprocess.check_output(["ip", "-j", "-4", "address", "show"]))
if not any(a.get("local") == str(ip) for link in addresses for a in link.get("addr_info", [])):
    raise SystemExit("IPv4 не назначен интерфейсу сервера; NAT-сценарий требует отдельной процедуры")
PY
origin="https://$ip"
config="$home/.config/business-studio/caddy/Caddyfile"
socket=/run/business-studio-caddy/admin.sock
version=2.11.9
if [[ -f $marker ]]; then
  [[ $(cat "$marker") == "$ip" ]] || die 'Уже выбран другой адрес; миграция выполняется отдельно.'
else
  [[ ! -e $marker && ! -L $marker ]] || die 'Неожиданный файл состояния.'
  if command -v caddy >/dev/null || [[ -e $config || -e /etc/caddy/Caddyfile ]] || dpkg-query -W -f='${db:Status-Abbrev}' caddy 2>/dev/null | grep -q '^ii'; then
    die 'Обнаружена существующая установка Caddy; не перезаписываем.'
  fi
  [[ -z $(ss -H -ltn '( sport = :80 or sport = :443 )') ]] || die 'Порты 80/443 уже заняты.'
  printf '%s\n' "$ip" > "$marker"
fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export DEBIAN_FRONTEND=noninteractive
apt=(apt-get -o DPkg::Lock::Timeout=300)
systemctl mask caddy.service
if systemctl is-active --quiet caddy.service; then die 'Обнаружена активная штатная служба Caddy.'; fi
if ! command -v caddy >/dev/null; then
  "${apt[@]}" -y --no-remove install ca-certificates curl gnupg
  key=/usr/share/keyrings/caddy-stable-archive-keyring.gpg
  source=/etc/apt/sources.list.d/caddy-stable.list
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 \
    https://dl.cloudsmith.io/public/caddy/stable/gpg.key -o "$tmp/key.asc"
  mkdir -m 700 "$tmp/gnupg"
  fingerprint=$(gpg --homedir "$tmp/gnupg" --batch --show-keys --with-colons "$tmp/key.asc" | awk -F: '$1=="pub"{p=1;next} $1=="fpr" && p{print $10;p=0}')
  [[ $fingerprint == 65760C51EDEA2017CEA2CA15155B6D79CA56EA34 ]] || die 'Неверный fingerprint ключа Caddy.'
  gpg --homedir "$tmp/gnupg" --batch --dearmor -o "$tmp/key.gpg" "$tmp/key.asc"
  printf '%s\n' 'deb [signed-by=/usr/share/keyrings/caddy-stable-archive-keyring.gpg] https://dl.cloudsmith.io/public/caddy/stable/deb/debian any-version main' > "$tmp/source"
  for f in "$key" "$source"; do
    [[ ! -L $f ]] || die "Unexpected symlink: $f"
  done
  for pair in "key.gpg:$key" "source:$source"; do
    src="$tmp/${pair%%:*}"; dst="${pair#*:}"
    if [[ -e $dst ]]; then
      cmp -s "$src" "$dst" || die "Existing APT configuration differs: $dst"
    else
      install -o root -g root -m 644 "$src" "$dst"
    fi
  done
  "${apt[@]}" -o APT::Update::Error-Mode=any update
  apt-cache madison caddy | awk -F'|' -v v="$version" '$2 ~ "^[[:space:]]*" v "[[:space:]]*$" && $3 ~ /dl.cloudsmith.io/ {found=1} END{exit !found}' || die 'Выбранная версия Caddy не найдена в официальном репозитории.'
  "${apt[@]}" -y --no-remove install "caddy=$version"
fi
[[ $(caddy version) == "v$version "* ]] || die 'Неожиданная версия Caddy; обновление отдельно.'
# Config and imports belong to the same trusted developer as all its apps.
as_dev mkdir -p -m 700 "$home/.config/business-studio/caddy/sites"
as_dev test ! -L "$config" || die 'Unexpected Caddyfile symlink.'
if ! as_dev test -e "$config"; then
  cat > "$tmp/Caddyfile" <<EOF
# Business Studio: keep Studio route; add application routes in sites/*.caddy.
{
    admin unix//run/business-studio-caddy/admin.sock|0600
    default_sni $ip
    skip_install_trust
}
$ip {
EOF
  if [[ $ip =~ ^[0-9.]+$ ]]; then
    cat >> "$tmp/Caddyfile" <<'EOF'
    tls {
        issuer acme https://acme-v02.api.letsencrypt.org/directory {
            profile shortlived
            disable_tlsalpn_challenge
        }
    }
EOF
  else
    cat >> "$tmp/Caddyfile" <<'EOF'
    tls {
        issuer acme https://acme-v02.api.letsencrypt.org/directory
    }
EOF
  fi
  cat >> "$tmp/Caddyfile" <<'EOF'
    reverse_proxy 127.0.0.1:3006
}
import sites/*.caddy
EOF
  as_dev sh -c 'umask 077; set -C; cat > "$1"' sh "$config" < "$tmp/Caddyfile"
fi
as_dev caddy validate --config "$config" --adapter caddyfile
# Fixed administrator-owned service; all config parsing happens as developer.
cat > "$tmp/business-studio-caddy.service" <<'UNIT'
[Unit]
Description=Business Studio Caddy (unprivileged)
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
User=developer
Group=developer
WorkingDirectory=/home/developer
Environment=HOME=/home/developer
Environment=XDG_DATA_HOME=/home/developer/.local/share
Environment=XDG_CONFIG_HOME=/home/developer/.config
RuntimeDirectory=business-studio-caddy
RuntimeDirectoryMode=0700
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
UMask=0077
ExecStart=/usr/bin/caddy run --config /home/developer/.config/business-studio/caddy/Caddyfile --adapter caddyfile
ExecReload=/usr/bin/caddy reload --config /home/developer/.config/business-studio/caddy/Caddyfile --adapter caddyfile --address unix//run/business-studio-caddy/admin.sock
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
unit=/etc/systemd/system/business-studio-caddy.service
[[ ! -L $unit ]] || die 'Unexpected unit symlink.'
if [[ -e $unit ]]; then
  cmp -s "$tmp/business-studio-caddy.service" "$unit" || die 'Existing service differs.'
else
  install -o root -g root -m 644 "$tmp/business-studio-caddy.service" "$unit"
fi
systemctl daemon-reload

# publicUrl and corsOrigins are native HAPI settings. Do not copy or print secrets.
# On first setup only, restart the local services before exposing the new origin.
settings() {
  as_dev python3 - "$origin" "$1" <<'PY'
import json, os, pathlib, sys, tempfile
origin, action = sys.argv[1:]
p = pathlib.Path.home()/".hapi/settings.json"
if p.is_symlink() or not p.is_file() or p.stat().st_uid != os.getuid():
    raise SystemExit("Unexpected HAPI settings")
d = json.loads(p.read_text())
if not d.get("cliApiToken"):
    raise SystemExit("HAPI token absent")
local = ("http://localhost:3006", "http://127.0.0.1:3006")
if d.get("publicUrl") not in (None, origin, *local):
    raise SystemExit("Existing publicUrl differs; migration requires a separate procedure")
cors = d.get("corsOrigins")
if cors not in (None, [], [origin], [local[0]], [local[1]]):
    raise SystemExit("Custom CORS policy; not overwritten")
if d.get("publicUrl") == origin and cors == [origin]:
    print("unchanged")
    raise SystemExit(0)
if action == "check":
    print("change")
    raise SystemExit(0)
d["publicUrl"] = origin
d["corsOrigins"] = [origin]
fd, name = tempfile.mkstemp(prefix=".settings.", dir=p.parent)
try:
    with os.fdopen(fd, "w") as f:
        json.dump(d, f, indent=2)
        f.write("\n")
        f.flush()
        os.fsync(f.fileno())
    os.replace(name, p)
finally:
    if os.path.exists(name):
        os.unlink(name)
print("updated")
PY
}
change=$(settings check)
if [[ $change == change ]]; then
  usctl stop hapi-runner.service hapi-hub.service
  if ! settings apply; then
    usctl start hapi-hub.service hapi-runner.service
    die 'Не удалось настроить publicUrl.'
  fi
  usctl start hapi-hub.service hapi-runner.service
fi
ready=0
for ((i=0;i<30;i++)); do
  if curl --noproxy '*' -fsS --max-time 2 http://127.0.0.1:3006/health >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
[[ $ready == 1 ]] || die 'Hub не готов.'
[[ $(ss -H -ltn 'sport = :3006' | awk '{print $4}') == 127.0.0.1:3006 ]] || die 'Неверный адрес Hub.'
ufw allow 80/tcp
ufw allow 443/tcp
systemctl enable --now business-studio-caddy.service
# Verify the permissioned admin endpoint, including the packaged reload command.
check_caddy_admin() {
  [[ -S $socket && ! -L $socket ]] || die 'Административный Unix-сокет отсутствует.'
  [[ $(stat -c '%a:%U:%G' "$socket") == 600:developer:developer ]] || die 'Неверные права административного сокета.'
  [[ $(stat -c '%a:%U:%G' "$(dirname "$socket")") == 700:developer:developer ]] || die 'Неверные права каталога сокета.'
  [[ -z $(ss -H -ltn 'sport = :2019') ]] || die 'TCP Admin API доступен.'
  [[ $(as_dev curl --noproxy '*' --unix-socket "$socket" --max-time 5 -fsS -o /dev/null -w '%{http_code}' http://localhost/config/) == 200 ]] || die 'Admin API недоступен developer.'
  [[ $(systemctl show business-studio-caddy.service -p User --value) == developer ]] || die 'Caddy запущен с неожиданным пользователем.'
}
check_caddy_admin
as_dev caddy reload --config "$config" --adapter caddyfile --address unix//run/business-studio-caddy/admin.sock
check_caddy_admin
printf '%s\n' 'Caddy: non-root, защищённый Unix Admin API, reload от developer проверен.'
printf 'Caddy: %s\n' "$(caddy version)"
# Certificate issuance happens asynchronously inside Caddy, not in this chat.
# Bound readiness checks; never use curl -k or send secrets over HTTP.
ready=0
for ((i=0;i<60;i++)); do
  if curl --noproxy '*' -fsS --max-time 3 "$origin/health" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 2
done
[[ $ready == 1 ]] || die 'Публично доверенный TLS пока не готов. Caddy оставлен запущенным для ACME; повторите этап после диагностики. Не игнорируйте ошибки сертификата.'
as_dev python3 - "$ip" <<'PY'
import http.client, json, pathlib, ssl, sys
ip = sys.argv[1]
def req(method, path, body=None, headers=None):
    c = http.client.HTTPSConnection(ip, timeout=5, context=ssl.create_default_context())
    try:
        c.request(method, path, body, headers or {})
        r = c.getresponse()
        return r.status, r.read()
    finally:
        c.close()
ctx=ssl.create_default_context()
c=http.client.HTTPSConnection(ip, timeout=5, context=ctx)
c.connect()
cert=c.sock.getpeercert()
issuer=dict(x for group in cert["issuer"] for x in group)
c.close()
if issuer.get("organizationName") != "Let's Encrypt":
    raise SystemExit("Unexpected certificate issuer")
print("TLS issuer: Let's Encrypt")
print("TLS expires:", cert["notAfter"])
c=http.client.HTTPConnection(ip, timeout=5)
c.request("GET", "/")
r=c.getresponse()
if r.status not in (301,302,307,308) or r.getheader("Location") != "https://"+ip+"/":
    raise SystemExit("HTTP redirect check failed")
c.close()
print("HTTP -> HTTPS: OK")
status,_=req("GET","/api/machines")
if status!=401:
    raise SystemExit("Unauthenticated HTTPS API not denied")
print("Unauthenticated HTTPS API: denied (401)")
token=json.loads((pathlib.Path.home()/".hapi/settings.json").read_text())["cliApiToken"]
status,data=req("POST","/api/auth",json.dumps({"accessToken":token}),{"Content-Type":"application/json","Origin":"https://"+ip})
if status!=200:
    raise SystemExit("HTTPS authentication failed: HTTP "+str(status))
jwt=json.loads(data)["token"]
status,data=req("GET","/api/machines",headers={"Authorization":"Bearer "+jwt,"Origin":"https://"+ip})
if status!=200 or not json.loads(data)["machines"]:
    raise SystemExit("Runner unavailable through HTTPS")
print("HTTPS authentication and machine API: OK")
PY
systemctl is-active business-studio-caddy.service
systemctl is-enabled business-studio-caddy.service
ufw status verbose
printf 'Business Studio: %s\n' "$origin"
printf '%s\n' 'Сертификат и API проверены с VPS. Новая комбинация компонентов требует чистой приёмки.'
