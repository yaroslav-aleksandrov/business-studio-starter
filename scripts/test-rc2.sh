#!/usr/bin/env bash
# No network or personal account. Run under a disposable CI user.
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$base/scripts/session-common.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export GIT_CONFIG_NOSYSTEM=1 HOME="$tmp/home"
mkdir "$HOME"
git config --global user.name 'RC2 synthetic test'
git config --global user.email 'test@example.invalid'
git init -q --bare --initial-branch=main "$tmp/origin"
git clone -q "$tmp/origin" "$tmp/writer"
cd "$tmp/writer"
printf 'rc2-1\n' > installer-protocol
git add . && git commit -qm initial && git push -qu origin main
git clone -q "$tmp/origin" "$tmp/reader"
printf 'fix\n' > fix
git add fix && git commit -qm fix && git push -q
cd "$tmp/reader"
update_checkout refs/heads/main
[[ $(cat fix) == fix ]]
good=$(git rev-parse HEAD)
cd "$tmp/writer"
printf 'incompatible\n' > installer-protocol
git commit -qam incompatible && git push -q
cd "$tmp/reader"
if update_checkout refs/heads/main; then echo 'FAIL incompatible update'; exit 1; fi
[[ $(git rev-parse HEAD) == "$good" ]]
printf 'local\n' > fix
if update_checkout refs/heads/main; then echo 'FAIL dirty update'; exit 1; fi
[[ $(cat fix) == local ]]
echo 'PASS compatible fast-forward; incompatible and dirty checkout rejected'

# Execute the real Docker lookup line with a long synthetic APT list.
apt-cache() {
  printf ' docker-ce | 5:29.10.2-1~ubuntu.24.04~noble | https://download.docker.com/linux/ubuntu noble/stable amd64 Packages\n'
  for ((i=0;i<20000;i++)); do
    printf ' docker-ce | 5:28.0.%s-1~ubuntu.24.04~noble | https://download.docker.com/linux/ubuntu noble/stable amd64 Packages\n' "$i"
  done
}
die() { echo "$*" >&2; exit 1; }
line=$(grep '^version=$(apt-cache madison docker-ce ' "$base/scripts/rootless.sh")
eval "$line"
[[ $version == 5:29.10.2-1~ubuntu.24.04~noble ]]
echo 'PASS Docker version lookup with large APT list'

python3 - "$base" <<'PY'
import base64, pathlib, re, sys
base = pathlib.Path(sys.argv[1])
for file in ("install-macos.sh", "install-windows.ps1"):
    data = (base / file).read_text(encoding="utf-8-sig")
    value = re.search(r"bash <\(printf %s ([A-Za-z0-9+/=]+) \| base64 -d\)", data)
    assert value and base64.b64decode(value[1]) == (base / "scripts/bootstrap-remote.sh").read_bytes(), file
print("PASS both embedded bootstraps match the audited source")
PY
