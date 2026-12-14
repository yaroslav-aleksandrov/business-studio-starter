#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$HOME"
kit=$1
domain=$2
mkdir -p projects .local/{bin,lib} .config/{systemd/user,business-studio} .codex .hapi
put() {
    if [[ -e $2 ]]; then cmp "$1" "$2" || exit 1; else install -m600 "$1" "$2"; fi
}
put "$kit/files/AGENTS.md" .codex/AGENTS.md
put "$kit/files/package.json" .local/lib/package.json
put "$kit/files/package-lock.json" .local/lib/package-lock.json
if [[ ! -f .local/lib/.studio-installed ]]; then
    (cd .local/lib && npm ci --no-fund --no-audit --ignore-scripts)
    touch .local/lib/.studio-installed
fi
for tool in hapi codex; do
    dest=".local/bin/$tool"
    src="../lib/node_modules/.bin/$tool"
    [[ $(readlink "$dest" || true) == "$src" ]] || ln -s "$src" "$dest"
done
test -x .local/lib/node_modules/@twsxtd/hapi-linux-x64/bin/hapi
bash "$kit/scripts/skill.sh" "$kit/files"
python3 "$kit/scripts/settings.py" "$domain"
c=.config/business-studio-caddy
mkdir -p "$c"/{routes,config,data}
put "$kit/Caddyfile" "$c/Caddyfile"
put "$kit/studio.caddy" "$c/routes/studio.caddy"
caddy validate --config "$c/Caddyfile" --adapter caddyfile
for unit in hapi-hub hapi-runner; do
    put "$kit/units/$unit.service" ".config/systemd/user/$unit.service"
done
if [[ ! -f .config/systemd/user/docker.service ]]; then
    dockerd-rootless-setuptool.sh install
fi
systemctl --user daemon-reload
systemctl --user enable --now docker hapi-hub
curl -fsS --retry 20 --retry-connrefused --retry-delay 1 --max-time 3 http://127.0.0.1:3006/health -o /dev/null
systemctl --user enable --now hapi-runner
if ! git config --global --get user.name >/dev/null; then git config --global user.name 'Business Studio'; fi
if ! git config --global --get user.email >/dev/null; then git config --global user.email studio@localhost; fi
