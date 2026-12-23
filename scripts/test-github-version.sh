#!/usr/bin/env bash
# Synthetic apt-cache madison data, real Debian version comparisons, no downloads.
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$base/github-version.sh"
official='https://cli.github.com/packages stable/main amd64 Packages'
ubuntu='http://archive.ubuntu.com/ubuntu noble/universe amd64 Packages'
min=2.108.0
select_version() { github_select_version "$min" "$1"; }
fixture=$(printf 'gh | 2.109.0 | %s\ngh | 2.108.0 | %s\ngh | 2.110.0 | %s\ngh | 2.9.99 | %s\ngh | 3.0.0 | %s\ngh | 2.999.0 | %s\ngh | 2.111.0-rc1 | %s\ngh | 2.45.0 | %s\n' "$official" "$official" "$official" "$official" "$official" "$ubuntu" "$official" "$ubuntu")
[[ $(select_version '' <<< "$fixture") == 2.110.0 ]]
[[ $(select_version '2.108.0' <<< "$fixture") == 2.108.0 ]]
# Exact old pin 2.107.0 absent: latest secure stable version still works.
[[ $(select_version '' <<< "gh | 2.108.0 | $official") == 2.108.0 ]]
# Do not choose the Ubuntu fallback, outdated stable, new major, or prerelease.
for data in "gh | 2.107.0 | $official" "gh | 2.45.0 | $ubuntu" "gh | 3.0.0 | $official" "gh | 2.108.1-rc1 | $official" "gh | 2.999.0 | https://cli.github.com/packages.attacker.invalid stable/main amd64 Packages"; do
  rc=0; select_version '' <<< "$data" >/dev/null || rc=$?
  [[ $rc == 1 ]]
done
# Existing version is not automatically upgraded or replaced.
rc=0; select_version 2.107.0 <<< "$fixture" >/dev/null || rc=$?
[[ $rc == 2 ]]
rc=0; select_version 2.112.0 <<< "$fixture" >/dev/null || rc=$?
[[ $rc == 2 ]]
# Ambiguous source for same version is rejected.
rc=0; select_version '' <<< "$(printf 'gh | 2.108.0 | %s\ngh | 2.108.0 | %s\n' "$official" "$ubuntu")" >/dev/null || rc=$?
[[ $rc == 1 ]]
[[ $(select_version '' <<< "$fixture"$'\n'"gh | 2.110.0 | $ubuntu") == 2.109.0 ]]
echo 'PASS GitHub CLI signed-source selection, security minimum, numeric order, no downgrade/major/prerelease/unofficial/ambiguous source or automatic existing upgrade'
