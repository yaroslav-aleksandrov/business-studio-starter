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
if [[ -e business-studio-starter || -L business-studio-starter ]]; then
  [[ ! -L business-studio-starter && -d business-studio-starter && -O business-studio-starter ]] &&
    [[ $(git -C business-studio-starter symbolic-ref --short HEAD) == release/rootless-installer-rc2 &&
       $(git -C business-studio-starter config --get remote.origin.url) == https://github.com/yaroslav-aleksandrov/business-studio-starter.git ]] ||
    { echo 'Existing installer is not an RC2 checkout. No automatic migration.'; exit 1; }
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
  for package in git tmux; do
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
  systemd-run --quiet --wait --collect --unit="$deps_unit" --property=Type=exec \
    --property=KillMode=control-group \
    /bin/bash -euc 'export DEBIAN_FRONTEND=noninteractive; apt-get -o DPkg::Lock::Timeout=300 -o APT::Update::Error-Mode=any -o Acquire::Retries=2 update </dev/null; apt-get -o DPkg::Lock::Timeout=300 -y --no-remove install git tmux </dev/null' 7>&- ||
      { echo 'Prerequisite installation failed; repeat the same launcher after checking connectivity.'; exit 1; }
  deps_ready || { echo 'Git or tmux not configured.'; exit 1; }
fi
if [[ ! -e business-studio-starter && ! -L business-studio-starter ]]; then
  tmp=$(mktemp -d /root/.studio-bootstrap.XXXXXXXX)
  trap 'rm -rf -- "$tmp"' EXIT
  timeout 180s git clone --branch release/rootless-installer-rc2 --single-branch https://github.com/yaroslav-aleksandrov/business-studio-starter.git "$tmp/repo"
  mv -T "$tmp/repo" business-studio-starter
  rmdir "$tmp"
  trap - EXIT
fi
cd business-studio-starter
[[ -z $(git status --porcelain) && $(cat installer-protocol) == rc2-1 ]] ||
  { echo 'Installer checkout changed or incompatible.'; exit 1; }
exec 7>&-
export BUSINESS_STUDIO_BROWSER_HANDOFF=1
# The local client supplies only validated ASCII hostname and an explicit mode.
export BUSINESS_STUDIO_REQUESTED_HOST="${1:-}" BUSINESS_STUDIO_SESSION_MODE="${2:-install}"
case "$BUSINESS_STUDIO_SESSION_MODE" in install|change) ;; *) exit 1 ;; esac
exec bash setup.sh --install-session
