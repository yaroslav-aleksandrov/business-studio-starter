#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
trap 'echo "Ошибка на строке $LINENO. Повторный запуск возможен после диагностики." >&2' ERR
[[ $EUID == 0 ]] || { echo 'Запустите от root'; exit 1; }
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || { echo 'Нужна Ubuntu 24.04 x86-64'; exit 1; }
# Alpha: install base only; no public listener until proxy stage is validated.
[[ ! -e /etc/systemd/system/business-studio.service ]] || { echo 'Сервис уже существует; остановка во избежание перезаписи'; exit 1; }
if id developer >/dev/null 2>&1; then
 [[ -f /root/business-studio-base.marker ]] || { echo 'Пользователь developer уже существует'; exit 1; }
else
 useradd -m -s /bin/bash developer
 touch /root/business-studio-base.marker
fi
chmod 700 /home/developer
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl git build-essential python3 xz-utils openssl
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
curl -fsSLO https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt
node=$(awk '$2 ~ /^node-v22\..*-linux-x64\.tar\.xz$/ {print $2; exit}' SHASUMS256.txt)
[[ -n $node ]]
curl -fsSLO "https://nodejs.org/dist/latest-v22.x/$node"
grep -F "  $node" SHASUMS256.txt | sha256sum -c -
install -d -m 755 /opt/business-node
tar -xJf "$node" --strip-components=1 -C /opt/business-node
cd /
export PATH=/opt/business-node/bin:$PATH
runuser -u developer -- env HOME=/home/developer mkdir -p /home/developer/.local /home/developer/projects /home/developer/.codex
runuser -u developer -- env HOME=/home/developer PATH="$PATH" npm install --prefix /home/developer/.local @openai/codex @cloudcli-ai/cloudcli
runuser -u developer -- env HOME=/home/developer PATH="/home/developer/.local/node_modules/.bin:$PATH" codex --version
runuser -u developer -- env HOME=/home/developer PATH="/home/developer/.local/node_modules/.bin:$PATH" cloudcli --help
echo 'Базовые компоненты установлены. Веб-сервис не запущен. HTTPS и авторизация — следующий этап.'
