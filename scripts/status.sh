#!/usr/bin/env bash
# Read-only final acceptance checks, no secrets or raw configs.
set -Eeuo pipefail
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root.'
cd /
uid=$(id -u developer)
[[ $uid != 0 && $(id -Gn developer) == developer ]] || die 'Неожиданные права developer.'
as_dev() { runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/opt/business-node/24.24.0/bin:/home/developer/.local/bin:/usr/bin:/bin XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" LANG=C.UTF-8 "$@"; }
[[ $(loginctl show-user developer -p Linger --value) == yes ]] || die 'Linger выключен.'
for unit in docker.service hapi-hub.service hapi-runner.service; do
  as_dev systemctl --user is-active --quiet "$unit"
  as_dev systemctl --user is-enabled --quiet "$unit"
  printf 'PASS %s\n' "$unit"
done
for unit in docker.service docker.socket containerd.service caddy.service; do
  [[ $(systemctl is-enabled "$unit" 2>/dev/null || true) == masked ]] || die "$unit не замаскирована."
  if systemctl is-active --quiet "$unit"; then die "$unit активна."; fi
done
[[ ! -S /var/run/docker.sock ]] || die 'Rootful socket обнаружен.'
[[ $(as_dev docker context show) == rootless ]]
as_dev docker info --format '{{json .SecurityOptions}}' | grep -q rootless
as_dev docker compose version
systemctl is-active --quiet business-studio-caddy.service
systemctl is-enabled --quiet business-studio-caddy.service
[[ $(systemctl show business-studio-caddy.service -p User --value) == developer ]]
[[ $(stat -c '%a:%U:%G' /run/business-studio-caddy/admin.sock) == 600:developer:developer ]]
[[ -z $(ss -H -ltn 'sport = :2019') ]]
[[ $(ss -H -ltn 'sport = :3006' | awk '{print $4}') == 127.0.0.1:3006 ]]
ufw status | grep -qx 'Status: active'
systemctl is-active --quiet apparmor
[[ $(sysctl -n kernel.apparmor_restrict_unprivileged_userns) == 1 ]]
host=$(cat /var/lib/business-studio/https-origin)
curl --noproxy '*' -fsS --max-time 10 "https://$host/health" >/dev/null
[[ $(curl --noproxy '*' -sS --max-time 10 -o /dev/null -w '%{http_code}' "https://$host/api/machines") == 401 ]]
printf '%s\n' 'PASS infrastructure / trusted HTTPS / anonymous API denied.'
printf '%s\n' 'Открытые TCP/UDP listeners и firewall для ручной сверки:'
ss -H -lntu
ufw status verbose
printf '%s\n' 'Проверка снаружи, новый проект через HAPI и фактическое ACME renewal не заменяются этой диагностикой.'
