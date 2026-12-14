#!/usr/bin/env bash
# Test distribution layout without installing system services.
set -euo pipefail
cd "$(dirname "$(realpath "$0")")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME=$tmp HAPI_HOME=$tmp/.hapi CODEX_HOME=$tmp/.codex
mkdir "$CODEX_HOME"
cp files/package*.json "$tmp/"
(cd "$tmp" && npm ci --no-fund --no-audit --ignore-scripts)
"$tmp/node_modules/.bin/hapi" --version | grep -F '0.37.3'
"$tmp/node_modules/.bin/codex" --version | grep -F '0.177.3'
sed "s|/home/developer/.local/lib|$tmp|" units/hapi-runner.service > "$tmp/hapi-runner.service"
sed "s|/home/developer/.local/bin|$tmp/node_modules/.bin|" units/hapi-hub.service > "$tmp/hapi-hub.service"
sed 's/@UID@/1234/g' units/business-studio-caddy.service.in > "$tmp/business-studio-caddy.service"
systemd-analyze verify "$tmp"/*.service units/business-guard.service
grep -Fq 'hapi-linux-x64/bin/hapi runner start-sync' units/hapi-runner.service
bash scripts/local-test.sh "$@"
