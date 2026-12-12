#!/usr/bin/env bash
# Rotate only the external Studio password. Existing outer sessions are invalidated.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 && -t 0 ]] || die 'Run as root with an interactive terminal.'
etc=/etc/business-studio-web
lib=/opt/business-studio-web
node=/opt/business-node/bin/node
cred="$etc/studio-auth.json"
[[ -f $cred && -r $etc/origin && -x $node ]] || die 'Studio web setup was not found.'
systemctl is-active --quiet studio-auth.service || die 'Studio gateway is not running.'
command -v flock >/dev/null || die 'flock is required.'
exec 9>/run/studio-password-change.lock
flock -n 9 || die 'Another password change is already running.'
# shellcheck source=/dev/null
source "$etc/origin"
IFS= read -rs -p 'NEW Studio access password (20+ characters): ' pw
printf '\n'
IFS= read -rs -p 'Repeat NEW Studio access password: ' confirmation
printf '\n'
[[ $pw == "$confirmation" ]] || die 'Passwords differ. No changes were made.'
unset confirmation
tmp=$(mktemp -d "$etc/.rotate.XXXXXXXX")
changed=0
cleanup() {
  result=$?
  trap - EXIT
  if [[ $changed == 1 ]]; then
    mv -fT -- "$tmp/old" "$cred"
    systemctl restart studio-auth.service || true
    printf '%s\n' 'New password did not pass the local verification; old gateway credential restored.' >&2
  fi
  rm -f -- "$tmp"/{old,new}
  rmdir -- "$tmp" || true
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf '%s' "$pw" | "$node" "$lib/gateway.mjs" --init > "$tmp/new" ||
  die 'Use a password of 20 to 256 bytes. No changes were made.'
cp -p -- "$cred" "$tmp/old"
mv -fT -- "$tmp/new" "$cred"
changed=1
systemctl restart studio-auth.service
check=http://127.0.0.1:3002/__studio/check
ready=0
for _ in {1..15}; do
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 2 --noproxy '*' "$check" 2>/dev/null) || code=000
  if [[ $code == 303 ]]; then ready=1; break; fi
  sleep .3
done
[[ $ready == 1 ]] || die 'Studio gateway readiness check failed.'
code=$(printf '%s' "$pw" | curl -sS -o /dev/null -w '%{http_code}' --max-time 8 --noproxy '*' \
  -H "Origin: $STUDIO_ORIGIN" -H 'X-Real-IP: 127.0.0.1' --data-urlencode 'password@-' \
  http://127.0.0.1:3002/__studio/login)
unset pw
[[ $code == 303 ]] || die 'New password did not pass verification.'
changed=0
printf '%s\n' 'Studio password changed and verified. CloudCLI and SSH credentials are unchanged.'
