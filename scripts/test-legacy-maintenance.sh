#!/usr/bin/env bash
# Synthetic root-owned install markers and Git repos; no network or production paths.
set -Eeuo pipefail
umask 077
[[ $EUID == 0 ]]
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$base/scripts/maintenance-guard.sh"
# Verify the embedded bootstrap's guard is byte-for-byte identical.
cmp <(sed -n '/^completed_install() {$/,/^checkout=/p' "$base/scripts/bootstrap-remote.sh" | head -n -1) \
    <(sed -n '/^completed_install() {$/,/^check_legacy_install() {$/p' "$base/scripts/maintenance-guard.sh" | head -n -1)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
state=$tmp/state
primary=$tmp/business-studio-starter
secondary=$tmp/business-studio-maintenance-rc2
mkdir -m 700 "$state"
printf 'complete\n' > "$state/install-progress"
printf '8.8.8.8\n' > "$state/https-origin"
[[ $(choose_checkout "$tmp" "$state" install) == "$primary" ]]
if choose_checkout "$tmp" "$state" change; then exit 1; fi
git init -q --initial-branch=release/rootless-installer-rc1 "$primary"
git -C "$primary" -c user.name=Test -c user.email=test@example.invalid commit --allow-empty -qm initial
git -C "$primary" remote add origin https://github.com/yaroslav-aleksandrov/business-studio-starter.git
sha=$(git -C "$primary" rev-parse HEAD)
[[ $(choose_checkout "$tmp" "$state" change) == "$secondary" ]]
if choose_checkout "$tmp" "$state" install; then exit 1; fi
printf 'https\n' > "$state/install-progress"
if choose_checkout "$tmp" "$state" change; then exit 1; fi
printf 'complete\n' > "$state/install-progress"
chmod 644 "$state/install-progress"
if choose_checkout "$tmp" "$state" change; then exit 1; fi
chmod 600 "$state/install-progress"
touch "$primary/dirty"
if choose_checkout "$tmp" "$state" change; then exit 1; fi
rm "$primary/dirty"
git -C "$primary" remote set-url origin https://example.invalid/repo
if choose_checkout "$tmp" "$state" change; then exit 1; fi
git -C "$primary" remote set-url origin https://github.com/yaroslav-aleksandrov/business-studio-starter.git
[[ $(git -C "$primary" rev-parse HEAD) == "$sha" ]]
[[ $(checked_branch "$primary") == release/rootless-installer-rc1 ]]
git -C "$primary" branch -m release/rootless-installer-rc2
[[ $(choose_checkout "$tmp" "$state" change) == "$primary" ]]
[[ $(choose_checkout "$tmp" "$state" install) == "$primary" ]]
echo 'PASS separate RC1 maintenance path; incomplete, dirty, untrusted and insecure state rejected'
