#!/usr/bin/env bash
# Run as developer. The optional local mirror is only for offline tests.
set -euo pipefail
umask 077
files=$1
src=${2:-https://github.com/nick-vels/skills.git}
rev=5ed4b7989bd9c4ba803b0f3e6d69064ffc0826bb
target=$HOME/.agents/skills/autopilot
mkdir -p "$HOME/.agents/skills"
tmp=$(mktemp -d "$HOME/.agents/.install.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
git init -q "$tmp/repo"
git -C "$tmp/repo" fetch -q --depth=1 "$src" "$rev"
[[ $(git -C "$tmp/repo" rev-parse "$rev:skills/autopilot") == a3d95b0f416446610720f649f9542ef2088a216a ]]
git -C "$tmp/repo" show "$rev:LICENSE" | cmp - "$files/autopilot.LICENSE"
mkdir "$tmp/skill"
git -C "$tmp/repo" archive "$rev:skills/autopilot" | tar -x --exclude='*/__pycache__' -C "$tmp/skill"
(cd "$tmp/skill" && git apply --check "$files/autopilot.patch" && git apply "$files/autopilot.patch")
echo "c2eb3a02457d93d3a3ddec08a7a0c77e8ceba65a277ae25e229bdd14f1173e29  $tmp/skill/SKILL.md" | sha256sum --check --status
if [[ -e $target ]]; then
    diff -qr --exclude=__pycache__ "$tmp/skill" "$target"
else
    mv -T "$tmp/skill" "$target"
fi
install -m600 "$files/autopilot.LICENSE" "$HOME/.agents/autopilot.LICENSE"
