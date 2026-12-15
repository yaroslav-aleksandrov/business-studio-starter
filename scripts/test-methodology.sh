#!/usr/bin/env bash
# No root, service changes, personal settings or live credentials.
set -euo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$base/scripts/methodology.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd /
export HOME=$work GIT_CONFIG_NOSYSTEM=1
rules() { bash -euc "$(declare -f install_rules); install_rules" < "$base/methodology/AGENTS.md"; }
skill() { bash -euc "$(declare -f skill_hash install_skill); install_skill" < "$1"; }
reject() { if "$@" >/dev/null 2>&1; then echo "Unexpected success: $1" >&2; exit 1; fi; }
target=$HOME/.codex/AGENTS.md
rules
rules
cmp "$target" "$base/methodology/AGENTS.md"
[[ $(stat -c %a "$target") == 600 ]]
if [[ -n ${2:-} ]]; then
    # Optional historical AGENTS.md from a previous release.
    cp "$2" "$target"
    rules
    cmp "$target" "$base/methodology/AGENTS.md"
    cmp "$2" "$target".*.bak
    rules
    backups=("$target".*.bak)
    [[ ${#backups[@]} == 1 ]]
    cmp "$2" "${backups[0]}"
fi
printf 'custom\n' > "$target"
reject rules
grep -qx custom "$target"
cp "$base/methodology/AGENTS.md" "$target"
touch "$HOME/.codex/AGENTS.override.md"
reject rules
# An optional local mirror permits offline tests of the exact pinned commit.
if [[ -n ${1:-} ]]; then git config --global "url.$1.insteadOf" https://github.com/nick-vels/skills.git; fi
patch=$base/methodology/autopilot.patch
reject skill /dev/null
[[ ! -e $HOME/.agents/skills/autopilot ]]
skill "$patch"
export GIT_ALLOW_PROTOCOL=''
skill "$patch"
dir=$HOME/.agents/skills/autopilot
(cd "$dir" && git apply --reverse --check "$patch")
license() { bash -euc "$(declare -f install_license); install_license" < "$base/methodology/autopilot.LICENSE"; }
license
license
cmp "$HOME/.agents/autopilot.LICENSE" "$base/methodology/autopilot.LICENSE"
[[ $(stat -c %a "$HOME/.agents/autopilot.LICENSE") == 600 ]]
printf 'custom\n' > "$HOME/.agents/autopilot.LICENSE"
reject license
grep -qx custom "$HOME/.agents/autopilot.LICENSE"
printf 'custom\n' >> "$dir/SKILL.md"
reject skill "$patch"
tail -1 "$dir/SKILL.md" | grep -qx custom
echo 'PASS isolated methodology installation, repeat and conflict checks'
