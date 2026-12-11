#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
[[ $EUID == 0 && -f /root/business-studio-base.marker ]]
id developer >/dev/null
read -rp 'Публичный IPv4 из кабинета FirstVDS: ' ip
python3 - "$ip" <<'PY'
import ipaddress,sys
a=ipaddress.IPv4Address(sys.argv[1])
assert a.is_global
PY
[[ ! -e /etc/systemd/system/business-studio.service && ! -e /etc/caddy/Caddyfile ]] || { echo 'Конфигурация уже существует; требуется диагностика'; exit 1; }
[[ -z $(ss -Hlt '( sport = :80 or sport = :443 or sport = :3001 )') ]] || { echo 'Порты заняты'; exit 1; }
apt-get install -y debian-keyring debian-archive-keyring apt-transport-https gnupg
curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
chmod 644 /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt -o /etc/apt/sources.list.d/caddy-stable.list
chmod 644 /etc/apt/sources.list.d/caddy-stable.list
apt-get update
apt-get install -y caddy
systemctl stop caddy
v=$(caddy version | awk '{print $1}' | sed 's/^v//')
dpkg --compare-versions "$v" ge 2.11.0
password=$(openssl rand -hex 16)
hash=$(printf '%s' "$password" | caddy hash-password)
printf 'studio\n%s\n' "$password" > /root/business-studio-login.txt
unset password
cat > /etc/caddy/Caddyfile <<EOF
{
    default_sni $ip
}
https://$ip {
    tls {
        issuer acme https://acme-v02.api.letsencrypt.org/directory {
            profile shortlived
        }
    }
    basic_auth {
        studio $hash
    }
    reverse_proxy 127.0.0.1:3001 {
        header_up -Authorization
    }
}
EOF
# Preserve CloudCLI bearer authorization: only remove Basic credentials.
sed -i '/header_up -Authorization/d' /etc/caddy/Caddyfile
# Use a separate authenticated gateway session in a later revision if bearer auth conflicts.
chown root:caddy /etc/caddy/Caddyfile
chmod 640 /etc/caddy/Caddyfile
caddy validate --config /etc/caddy/Caddyfile
cat > /etc/systemd/system/business-studio.service <<'EOF'
[Unit]
Description=Business Studio CloudCLI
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
Restart=on-failure
NoNewPrivileges=true
UMask=0077
[Install]
WantedBy=multi-user.target
EOF
chmod 644 /etc/systemd/system/business-studio.service
# Do not start backend until an independent network isolation rule is in place.
echo 'Конфигурация подготовлена. Сервисы пока не запущены: требуется проверка изоляции и совместимости авторизации.'
