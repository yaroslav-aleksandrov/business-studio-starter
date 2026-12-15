#!/usr/bin/env bash
# Guard for separate RC2 tools checkout; never modify RC1.
# Only allow the known clean original checkout and a private completed marker.
completed_install() {
  local state=$1
  [[ -d $state && ! -L $state && $(stat -c '%u:%a' "$state") == 0:700 &&
     -f $state/install-progress && ! -L $state/install-progress &&
     $(stat -c '%u:%a' "$state/install-progress") == 0:600 &&
     $(cat "$state/install-progress") == complete &&
     -f $state/https-origin && ! -L $state/https-origin &&
     $(stat -c '%u:%a' "$state/https-origin") == 0:600 ]]
}
checked_branch() {
  local path=$1
  [[ -d $path && ! -L $path && -O $path && -d $path/.git && ! -L $path/.git ]] || return 1
  [[ $(git -C "$path" config --get remote.origin.url) == https://github.com/yaroslav-aleksandrov/business-studio-starter.git &&
     -z $(git -C "$path" status --porcelain) ]] || return 1
  git -C "$path" symbolic-ref --short HEAD
}
choose_checkout() {
  local root=$1 state=$2 mode=$3 primary="$1/business-studio-starter" current
  if [[ $mode == change ]]; then
    completed_install "$state" || { echo 'Address change requires a completed standard RC1 or RC2 installation.' >&2; return 1; }
  fi
  if [[ ! -e $primary && ! -L $primary ]]; then
    [[ $mode == install ]] || return 1
    printf '%s\n' "$primary"
    return
  fi
  current=$(checked_branch "$primary") || { echo 'Original installer checkout is not clean or trusted.' >&2; return 1; }
  case "$current:$mode" in
    release/rootless-installer-rc2:install|release/rootless-installer-rc2:change)
      printf '%s\n' "$primary" ;;
    release/rootless-installer-rc1:change)
      printf '%s\n' "$root/business-studio-maintenance-rc2" ;;
    *) echo 'Existing installer is not compatible with this mode. No automatic reinstallation.' >&2; return 1 ;;
  esac
}
check_legacy_install() {
  completed_install /var/lib/business-studio &&
    [[ $(checked_branch /root/business-studio-starter) == release/rootless-installer-rc1 ]]
}
