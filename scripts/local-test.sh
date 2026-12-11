#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID == 0 ]]
id developer >/dev/null
unit=/etc/systemd/system/business-studio.service
[[ ! -e "$unit" ]] || { echo 'Service already exists; inspect before replacing'; exit 1; }
[[ -z $(ss -Hlt 'sport = :3001') ]] || { echo 'Port 3001 occupied'; exit 1; }
# Enforce loopback at the network layer before starting the backend.
command -v nft >/dev/null || { apt-get update; apt-get install -y nftables; }
if ! nft list table inet studio_guard >/dev/null 2>&1; then
 nft -f - <<'NFT'
table inet studio_guard {
 chain input {
  type filter hook input priority -150; policy accept;
  iifname != "lo" tcp dport 3001 drop
 }
}
NFT
else
 echo 'Existing studio_guard table; inspect manually'; exit 1
fi
cat > "$unit" <<'UNIT'
[Unit]
Description=Business Studio local test
After=network.target
[Service]
User=developer
Group=developer
WorkingDirectory=/home/developer/projects
Environment=HOME=/home/developer
Environment=HOST=127.0.0.1
Environment=SERVER_PORT=3001
Environment=PATH=/home/developer/.local/node_modules/.bin:/opt/business-node/bin:/usr/bin:/bin
ExecStart=/home/developer/.local/node_modules/.bin/cloudcli start
Restart=no
NoNewPrivileges=true
UMask=0077
UNIT
chmod 644 "$unit"
systemctl daemon-reload
systemctl start business-studio
for i in $(seq 1 30); do
 if curl -fsS --max-time 2 http://127.0.0.1:3001/ >/dev/null; then
  ss -lntp 'sport = :3001'
  echo 'Local test ready. Use SSH tunnel. Service not enabled at boot.'
  exit 0
 fi
 sleep 1
done
systemctl stop business-studio
echo 'Backend failed readiness check; inspect journalctl -u business-studio' >&2
exit 1
