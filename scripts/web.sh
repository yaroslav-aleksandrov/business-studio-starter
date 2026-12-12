#!/usr/bin/env bash
# Deploy the HTTPS front end to the Business Studio VPS after local onboarding.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die 'Run as root.'
[[ $# -eq 1 ]] || die 'Usage: bash scripts/web.sh PUBLIC_IPV4'
ip="$1"
python3 - "$ip" <<'PY' || exit 1
import ipaddress,sys
ip=ipaddress.IPv4Address(sys.argv[1])
if not ip.is_global or str(ip) != sys.argv[1]:
    raise SystemExit('Expected a public IPv4 address.')
PY
ip -4 -o addr show | awk -v ip="$ip" '{split($4,x,"/"); if(x[1]==ip) f=1} END{exit !f}' ||
  die 'The requested public IP is not assigned to this server.'
cfg=/etc/business-studio-web
lib=/opt/business-studio-web
sys=/etc/systemd/system
src=$(cd -- "$(dirname -- "$0")" && pwd)
node=/opt/business-node/bin/node
tmp=$(mktemp -d)
changed=0
cleanup() {
  result=$?
  trap - EXIT
  if [[ $result -ne 0 && $changed -eq 1 ]]; then
    systemctl disable --now studio-caddy.service studio-auth.service studio-firewall.service >/dev/null 2>&1 || true
    nft delete table inet business_studio_web >/dev/null 2>&1 || true
    rm -f -- "$sys"/studio-{caddy,auth,firewall}.service
    rm -f -- "$cfg"/{origin,studio-auth.json,firewall.nft} "$lib"/{gateway.mjs,Caddyfile,caddy}
    rmdir -- "$cfg" "$lib" 2>/dev/null || true
    systemctl daemon-reload || true
    printf '%s\n' 'Web front end rolled back; the SSH tunnel and existing CloudCLI service were left alone.' >&2
  fi
  rm -f -- "$tmp"/{caddy.tar.gz,caddy,studio-auth.json}
  rmdir -- "$tmp" || true
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
for f in "$cfg" "$lib" "$sys/studio-caddy.service" "$sys/studio-auth.service" "$sys/studio-firewall.service"; do
  [[ ! -e $f && ! -L $f ]] || die "Already exists: $f (inspect before deployment)."
done
[[ -x $node ]] || die 'Expected Business Studio Node runtime is missing.'
[[ -r $src/web/Caddyfile && -r $src/web/gateway.mjs ]] || die 'Missing scripts/web files.'
command -v nft >/dev/null || die 'Run the local-test setup first; nft is missing.'
! nft list table inet business_studio_web >/dev/null 2>&1 || die 'An existing Studio web firewall was found.'
systemctl is-active --quiet business-studio || die 'Local CloudCLI is not running.'
for p in 80 443 3002; do
  [[ -z $(ss -Hlt "sport = :$p") ]] || die "Port $p already in use."
done
ss -Hlt 'sport = :22' | grep -q . || die 'SSH is not listening on port 22.'
[[ $(ss -Hlt 'sport = :3001' | awk '{print $4}') == '127.0.0.1:3001' ]] ||
  die 'CloudCLI must listen only on 127.0.0.1:3001.'
if command -v ufw >/dev/null && LC_ALL=C ufw status | grep -Fqx 'Status: active'; then
  die 'UFW is active; inspect its rules first.'
fi
curl -fsS --max-time 5 http://127.0.0.1:3001/api/auth/status |
  "$node" -e 'const d=JSON.parse(require("fs").readFileSync(0)); if(d.needsSetup!==false)process.exit(1)' ||
  die 'Create the first CloudCLI account through the tunnel before deploying HTTPS.'
case $(uname -m) in
  x86_64) arch=amd64; hash=f032f8805e4df2ce5e1a8a624495c91e9ff763d8ff3ceddadd4784a07c472f40 ;;
  aarch64) arch=arm64; hash=6781a68e090fecda8c563b5a3b00115e18d7134084099ae804a017622471bed1 ;;
  *) die 'Unsupported CPU architecture.' ;;
esac
curl -fsSL --retry 2 --max-time 90 --proto '=https' --proto-redir '=https' \
  "https://github.com/caddyserver/caddy/releases/download/v2.11.8/caddy_2.11.8_linux_$arch.tar.gz" -o "$tmp/caddy.tar.gz"
printf '%s  %s\n' "$hash" "$tmp/caddy.tar.gz" | sha256sum -c
tar -xzf "$tmp/caddy.tar.gz" -C "$tmp" caddy
STUDIO_HOST="$ip" "$tmp/caddy" validate --config "$src/web/Caddyfile" --adapter caddyfile
"$node" --check "$src/web/gateway.mjs"
[[ -t 0 ]] || die 'An interactive console is required for the Studio access password.'
IFS= read -rs -p 'New Studio access password (20+ characters, separate from CloudCLI): ' pass
printf '\n'
IFS= read -rs -p 'Repeat Studio access password: ' confirmation
printf '\n'
[[ $pass == "$confirmation" ]] || die 'Passwords differ.'
printf '%s' "$pass" | "$node" "$src/web/gateway.mjs" --init > "$tmp/studio-auth.json" ||
  die 'Use a password of 20 to 256 bytes.'
unset pass confirmation

changed=1
install -d -m 755 "$lib" "$cfg"
install -m 644 "$src/web/gateway.mjs" "$src/web/Caddyfile" "$lib"
install -m 755 "$tmp/caddy" "$lib/caddy"
install -m 600 "$tmp/studio-auth.json" "$cfg/studio-auth.json"
printf 'STUDIO_HOST=%s\nSTUDIO_ORIGIN=https://%s\n' "$ip" "$ip" > "$cfg/origin"
cat > "$cfg/firewall.nft" <<'NFT'
table inet business_studio_web {
  chain input {
    type filter hook input priority -100; policy accept;
    iifname "lo" accept
    ct state established,related accept
    ip protocol icmp accept
    meta l4proto ipv6-icmp accept
    ip protocol udp udp sport 67 udp dport 68 accept
    ip6 nexthdr udp udp sport 547 udp dport 546 accept
    tcp dport {22,80,443} accept
    counter drop
  }
}
NFT
nft -c -f "$cfg/firewall.nft"
cat > "$sys/studio-firewall.service" <<'UNIT'
[Unit]
Description=Business Studio ingress firewall
Before=studio-caddy.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f /etc/business-studio-web/firewall.nft
ExecStop=-/usr/sbin/nft delete table inet business_studio_web

[Install]
WantedBy=multi-user.target
UNIT
cat > "$sys/studio-auth.service" <<'UNIT'
[Unit]
Description=Business Studio session gate

[Service]
ExecStart=/opt/business-node/bin/node /opt/business-studio-web/gateway.mjs
EnvironmentFile=/etc/business-studio-web/origin
LoadCredential=studio-auth.json:/etc/business-studio-web/studio-auth.json
DynamicUser=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
Restart=on-failure
UMask=0077

[Install]
WantedBy=multi-user.target
UNIT
cat > "$sys/studio-caddy.service" <<'UNIT'
[Unit]
Description=Business Studio public HTTPS
Requires=studio-firewall.service studio-auth.service business-studio.service
Wants=network-online.target
After=network-online.target studio-firewall.service studio-auth.service business-studio.service

[Service]
ExecStart=/opt/business-studio-web/caddy run --config /opt/business-studio-web/Caddyfile --adapter caddyfile
EnvironmentFile=/etc/business-studio-web/origin
Environment=XDG_DATA_HOME=/var/lib/studio-caddy
Environment=XDG_CONFIG_HOME=/var/lib/studio-caddy
StateDirectory=studio-caddy
DynamicUser=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=yes
Restart=on-failure
UMask=0077

[Install]
WantedBy=multi-user.target
UNIT
chmod 644 "$sys"/studio-{caddy,auth,firewall}.service
systemctl daemon-reload
systemctl start studio-firewall.service studio-auth.service
local_auth=0
for _ in $(seq 1 10); do
  if [[ $(curl -sS -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:3002/__studio/check) == 303 ]]; then
    local_auth=1; break
  fi
  sleep 1
done
[[ $local_auth == 1 ]] || die 'Session gate did not start or did not deny anonymous access.'
systemctl start studio-caddy.service
# Do not leave a public listener running if certificate validation or access control fails.
# IP-literal clients usually omit SNI. Use the actual IP, not a loopback
# address override, so Caddy can select the certificate by socket address.
verified=0
for _ in $(seq 1 30); do
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 --noproxy '*' \
    "https://$ip/" 2>/dev/null) || code=000
  if [[ $code == 303 ]]; then
    verified=1; break
  fi
  sleep 2
done
if [[ $verified != 1 ]]; then
  curl -sS -o /dev/null -w 'Verification status: %{http_code}\n' --max-time 5 --noproxy '*' "https://$ip/" >&2 || true
  die 'Trusted HTTPS or anonymous-access verification failed.'
fi
systemctl enable studio-firewall.service studio-auth.service studio-caddy.service
printf 'Verified locally with public trust and anonymous access blocked: https://%s/\n' "$ip"
printf '%s\n' 'Check from an external browser before relying on this address. Keep the SSH tunnel as a fallback.'
