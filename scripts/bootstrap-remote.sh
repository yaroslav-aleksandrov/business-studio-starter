#!/usr/bin/env bash
# ASCII-only bootstrap, embedded verbatim as Base64 in both client launchers.
# Using a script file descriptor preserves the interactive SSH input.
set -Eeuo pipefail
umask 077
export DEBIAN_FRONTEND=noninteractive
[[ $EUID == 0 && -t 0 && -t 1 ]] || { echo 'Interactive root SSH required.'; exit 1; }
[[ ! -L /run/lock/business-studio-rc2-bootstrap.lock ]]
exec 7>/run/lock/business-studio-rc2-bootstrap.lock
flock -w 120 7
cd /root
mode=${2:-install}
case "$mode" in install|change) ;; *) exit 1 ;; esac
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
checkout=$(choose_checkout /root /var/lib/business-studio "$mode") || exit 1
if [[ $checkout == /root/business-studio-maintenance-rc2 ]]; then
  echo 'Completed RC1: using a separate RC2 maintenance checkout.'
fi
if [[ -e $checkout || -L $checkout ]]; then
  [[ $(checked_branch "$checkout") == release/rootless-installer-rc2 ]] ||
    { echo 'Maintenance checkout is not clean or trusted.'; exit 1; }
fi
if [[ $mode == change ]]; then
  [[ ! -L /run/lock/business-studio-install.lock ]]
  if ! flock -n /run/lock/business-studio-install.lock true; then
    if ! tmux -S /run/business-studio-rc2/tmux.sock has-session -t '=install' 2>/dev/null; then
      echo 'Another installer is active. Finish it before address change.'
      exit 1
    fi
  fi
fi
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] ||
  { echo 'Required: Ubuntu 24.04 LTS x86-64.'; exit 1; }
[[ $(ps -p 1 -o comm=) == systemd ]] || { echo 'systemd is required.'; exit 1; }
if [[ ! -e /var/lib/business-studio/install-progress ]]; then
  available=$(df -Pk / | awk 'NR==2 {print $4}')
  [[ $available =~ ^[0-9]+$ && $available -ge 5242880 ]] ||
    { echo 'At least 5 GiB free disk space is required.'; exit 1; }
  printf 'Server: Ubuntu 24.04 x86-64; CPUs: %s; available disk: %s KiB\n' "$(nproc)" "$available"
  if [[ -r /proc/meminfo ]]; then awk '/^MemTotal:/ {print "RAM: " int($2/1024) " MiB"}' /proc/meminfo; fi
fi
# The first APT transaction also survives loss of its SSH client.
deps_unit=business-studio-rc2-bootstrap-deps.service
deps_busy() {
  case "$(systemctl show "$deps_unit" -p ActiveState --value 2>/dev/null || true)" in
    active|activating|deactivating|reloading) return 0 ;;
    *) return 1 ;;
  esac
}
deps_ready() {
  local package
  for package in git tmux python3; do
    command -v "$package" >/dev/null || return 1
    [[ $(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true) == installed ]] || return 1
  done
}
if deps_busy; then
  echo 'Existing prerequisite installation is still running; reconnecting...'
  for ((i=0;i<300;i++)); do
    deps_busy || break
    sleep 2
  done
  if deps_busy; then exit 78; fi
fi
if ! deps_ready; then
  echo 'Preparing the persistent installation session...'
  # systemd owns the APT process, even if the SSH client or this waiter dies.
  # The bootstrap flock is not inherited by the transient service or waiter.
  if [[ $mode == change ]]; then
    # Refuse a plan that updates/removes existing packages.
    plan=$(apt-get -s --no-remove --no-upgrade install git tmux python3 </dev/null)
    if grep -Eq '^Inst [^ ]+ \[|^Remv ' <<< "$plan"; then
      echo 'Prerequisite installation would update existing packages; maintenance stopped.'
      exit 1
    fi
  fi
  systemd-run --quiet --wait --collect --unit="$deps_unit" --property=Type=exec \
    --property=KillMode=control-group \
    /bin/bash -euc 'export DEBIAN_FRONTEND=noninteractive; apt-get -o DPkg::Lock::Timeout=300 -o APT::Update::Error-Mode=any -o Acquire::Retries=2 update </dev/null; apt-get -o DPkg::Lock::Timeout=300 -y --no-remove --no-upgrade install git tmux python3 </dev/null' 7>&- ||
      { echo 'Prerequisite installation failed; repeat the same launcher after checking connectivity.'; exit 1; }
  deps_ready || { echo 'Git or tmux not configured.'; exit 1; }
fi
if [[ ! -e $checkout && ! -L $checkout ]]; then
  [[ ! -e /var/lib/business-studio/address-change-pending ]] ||
    { echo 'Pending address transaction; original maintenance checkout is missing. Do not overwrite it.'; exit 1; }
  tmp=$(mktemp -d /root/.studio-bootstrap.XXXXXXXX)
  trap 'rm -rf -- "$tmp"' EXIT
  timeout 180s git clone --branch release/rootless-installer-rc2 --single-branch https://github.com/yaroslav-aleksandrov/business-studio-starter.git "$tmp/repo"
  mv -T "$tmp/repo" "$checkout"
  rmdir "$tmp"
  trap - EXIT
fi
cd "$checkout"
[[ -z $(git status --porcelain) && $(cat installer-protocol) == rc2-1 ]] ||
  { echo 'Installer checkout changed or incompatible.'; exit 1; }
# Explicit maintenance may fetch only compatible installer code on a completed
# RC2, even if its old install-session.sh does not know the new mode.
if [[ $mode == change && ! -e /var/lib/business-studio/address-change-pending ]]; then
  run=/run/business-studio-rc2
  [[ ! -L $run ]]
  install -d -o root -g root -m 700 "$run"
  [[ ! -L $run/launch.lock && ! -L /run/lock/business-studio-install.lock ]]
  exec 8>"$run/launch.lock"
  flock -w 30 8
  service=$(systemctl show business-studio-rc2-session.service -p ActiveState --value 2>/dev/null || true)
  case "$service" in
    active|activating|deactivating|reloading) ;;
    *)
      if ! tmux -S "$run/tmux.sock" has-session -t '=install' 2>/dev/null; then
        exec 9>/run/lock/business-studio-install.lock
        flock -n 9 || { echo 'Another installer is active.'; exit 1; }
        source scripts/session-common.sh
        update_checkout refs/heads/release/rootless-installer-rc2 || { echo 'Incompatible installer update.'; exit 1; }
        [[ -f scripts/change-address.sh ]] || { echo 'Address change code not available; retry when GitHub is reachable.'; exit 1; }
        exec 9>&-
      fi
      ;;
  esac
  exec 8>&-
fi
exec 7>&-
export BUSINESS_STUDIO_BROWSER_HANDOFF=1
# The local client supplies only validated ASCII hostname and an explicit mode.
export BUSINESS_STUDIO_REQUESTED_HOST="${1:-}" BUSINESS_STUDIO_SESSION_MODE="${2:-install}"
case "$BUSINESS_STUDIO_SESSION_MODE" in install|change) ;; *) exit 1 ;; esac
exec bash setup.sh --install-session
