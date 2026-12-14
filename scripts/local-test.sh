#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$(realpath "$0")")/.."
for file in setup.sh scripts/*.sh files/studio-gh; do bash -n "$file"; done
source scripts/common.sh
valid_domain studio.example.org
for d in 'a;id' 'bad/domain' 'a..test' localhost '127.0.0.1' '-evil.test'; do
    if valid_domain "$d"; then die "bad domain accepted"; fi
done
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME=$tmp XDG_CONFIG_HOME=$tmp/config XDG_DATA_HOME=$tmp/data
python3 scripts/settings.py studio.example.org
cp "$tmp/.hapi/settings.json" "$tmp/before"
python3 scripts/settings.py studio.example.org
if python3 scripts/settings.py other.example.org 2>/dev/null; then exit 1; fi
cmp "$tmp/before" "$tmp/.hapi/settings.json"
[[ $(stat -c %a "$tmp/before") == 600 ]]
for _ in 1 2; do bash scripts/skill.sh "$PWD/files" "${1:-https://github.com/nick-vels/skills.git}"; done
sed "s|/home/developer/.config/business-studio-caddy|$tmp|g;s/@UID@/1234/g" files/Caddyfile.in > "$tmp/Caddyfile"
mkdir "$tmp/routes"
printf 'studio.example.org {\n\treverse_proxy 127.0.0.1:3006\n}\n' > "$tmp/routes/studio.caddy"
caddy validate --config "$tmp/Caddyfile" --adapter caddyfile
echo 'Локальные проверки пройдены'
