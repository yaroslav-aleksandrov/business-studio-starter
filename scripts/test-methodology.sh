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
# Every released rules blob, including both v0.6 editions.
# CI checks out only HEAD. Fetch the ancestry of that exact commit for migration tests.
if [[ $(git -C "$base" rev-parse --is-shallow-repository) == true ]]; then
  git -C "$base" fetch --no-tags --unshallow origin "$(git -C "$base" rev-parse HEAD)"
fi
for revision in 8d256ee 4e14cc1 3962f4d 7956d87 e8a4437 9752683; do
  git -C "$base" show "$revision:methodology/AGENTS.md" > "$work/previous"
  (
    export HOME="$work/$revision"
    mkdir -p "$HOME/.codex"
    cp "$work/previous" "$HOME/.codex/AGENTS.md"
    rules
    rules
    cmp "$HOME/.codex/AGENTS.md" "$base/methodology/AGENTS.md"
    cmp "$work/previous" "$HOME/.codex/AGENTS.md".*.bak
  )
done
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
ui() { bash -euc "$(declare -f skill_hash verify_ui_skill install_ui_skill); install_ui_skill"; }
ui_dir=$HOME/.agents/skills/ui-ux-pro-max
mkdir "$HOME/bin"
export PATH="$HOME/bin:$PATH"
cat > "$HOME/bin/curl" <<'STUB'
#!/bin/bash
cp "$UI_ARCHIVE" source.tar.gz
STUB
chmod +x "$HOME/bin/curl"
export UI_ARCHIVE=/dev/null
reject ui
[[ ! -e $ui_dir ]]
if [[ -n ${3:-} ]]; then export UI_ARCHIVE=$3; else mv "$HOME/bin/curl" "$HOME/curl"; fi
ui
if [[ -e $HOME/curl ]]; then mv "$HOME/curl" "$HOME/bin/curl"; fi
export UI_ARCHIVE=/dev/null
ui
verify_ui_skill "$ui_dir"
python3 "$ui_dir/scripts/search.py" 'personal finance dashboard' --design-system > "$HOME/design"
grep -qi 'RECOMMENDED DESIGN SYSTEM' "$HOME/design"
ui
for file in LICENSE SKILL.md scripts/search.py; do
  cp "$ui_dir/$file" "$HOME/original"
  echo custom >> "$ui_dir/$file"
  reject ui
  tail -1 "$ui_dir/$file" | grep -qx custom
  mv "$HOME/original" "$ui_dir/$file"
done
mv "$ui_dir" "$HOME/saved"
ln -s "$HOME/saved" "$ui_dir"
reject ui
[[ -L $ui_dir ]]
verify_ui_skill "$HOME/saved"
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
