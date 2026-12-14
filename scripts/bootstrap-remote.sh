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
if [[ -e business-studio-starter || -L business-studio-starter ]]; then
  [[ ! -L business-studio-starter && -d business-studio-starter && -O business-studio-starter ]] &&
    [[ $(git -C business-studio-starter symbolic-ref --short HEAD) == release/rootless-installer-rc2 &&
       $(git -C business-studio-starter config --get remote.origin.url) == https://github.com/yaroslav-aleksandrov/business-studio-starter.git ]] ||
    { echo 'Existing installer is not an RC2 checkout. No automatic migration.'; exit 1; }
fi
if ! command -v git >/dev/null || ! command -v tmux >/dev/null; then
  echo 'Preparing the persistent installation session...'
  apt-get -o DPkg::Lock::Timeout=300 -o APT::Update::Error-Mode=any update </dev/null
  apt-get -o DPkg::Lock::Timeout=300 install -y --no-remove git tmux </dev/null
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
exec bash setup.sh --install-session
