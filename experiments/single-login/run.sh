#!/usr/bin/env bash
# Run only in a disposable local environment, never on a production host.
set -Eeuo pipefail
umask 077
here=$(cd -- "$(dirname -- "$0")" && pwd)
[[ $# -eq 1 ]] || { echo 'Usage: bash run.sh /absolute/path/to/isolated/npm/prefix' >&2; exit 2; }
prefix=$(cd -- "$1" && pwd)
cli="$prefix/node_modules/.bin/cloudcli"
export STUDIO_DIST="$prefix/node_modules/@cloudcli-ai/cloudcli/dist"
[[ -x $cli && -r $STUDIO_DIST/index.html ]] || { echo 'Install the pinned CloudCLI package in an isolated npm prefix first.' >&2; exit 2; }
node -e 'if (require(process.argv[1]).version !== "1.37.13") process.exit(1)' "$prefix/node_modules/@cloudcli-ai/cloudcli/package.json"
caddy_bin=$(command -v "${CADDY_BIN:-caddy}")
python3 - <<'PY'
import socket
for port in (4101, 4102, 3444):
    with socket.socket() as test:
        try:
            test.bind(("127.0.0.1", port))
        except OSError as err:
            raise SystemExit(f"Loopback test port {port} unavailable: {err}")
PY
tmp=$(mktemp -d)
pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  rm -rf -- "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp/test-home" "$tmp/project"
export XDG_DATA_HOME="$tmp/testdata" XDG_CONFIG_HOME="$tmp/testconf" npm_config_cache="$tmp/cache"
cd "$tmp/project"
HOME="$tmp/test-home" HOST=127.0.0.1 SERVER_PORT=4101 DATABASE_PATH="$tmp/cloudcli-test.db" "$cli" start >"$tmp/backend.log" 2>&1 & pids+=("$!")
for i in {1..125}; do if curl -sf --max-time 1 http://127.0.0.1:4101/api/auth/status >/dev/null; then break; fi; sleep .2; done
curl -fsS --max-time 3 http://127.0.0.1:4101/api/auth/status >/dev/null || { echo 'Isolated CloudCLI did not start.' >&2; exit 1; }
node "$here/gate.mjs" >"$tmp/gate.log" 2>&1 & pids+=("$!")
"$caddy_bin" run --config "$here/Caddyfile" --adapter caddyfile >"$tmp/caddy.log" 2>&1 & pids+=("$!")
cert="$XDG_DATA_HOME/caddy/pki/authorities/local/root.crt"
for i in {1..50}; do
  if [[ -r $cert ]] && curl --cacert "$cert" -sf --max-time 1 https://127.0.0.1:3444/api/auth/status >/dev/null; then break; fi
  sleep .2
done
python3 "$here/check.py"
