#!/usr/bin/env bash
# Select only stable 2.x versions from the signed official APT source.
# Exclude an ambiguous version if another repository offers the same version.
github_official_versions() {
  awk -F'|' '
    NF >= 3 {
      v=$2; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      src=$3; sub(/^[[:space:]]+/, "", src)
      if (v !~ /^2\.[0-9]+\.[0-9]+$/) next
      if (src ~ /^https:\/\/cli\.github\.com\/packages\/?[[:space:]]+stable\/main([[:space:]]|$)/) official[v]=1
      else other[v]=1
    }
    END {for (v in official) if (!other[v]) print v}
  '
}
github_select_version() {
  local minimum=$1 installed=$2 versions candidate highest=''
  versions=$(github_official_versions) || return 1
  if [[ -n $installed ]]; then
    # Never replace a preexisting package as a side effect of the installer.
    [[ $installed =~ ^2\.[0-9]+\.[0-9]+$ ]] &&
      dpkg --compare-versions "$installed" ge "$minimum" &&
      grep -Fxq -- "$installed" <<< "$versions" || return 2
    printf '%s\n' "$installed"
    return
  fi
  while IFS= read -r candidate; do
    [[ -n $candidate ]] || continue
    dpkg --compare-versions "$candidate" ge "$minimum" || continue
    if [[ -z $highest ]] || dpkg --compare-versions "$candidate" gt "$highest"; then
      highest=$candidate
    fi
  done <<< "$versions"
  [[ -n $highest ]] || return 1
  printf '%s\n' "$highest"
}
