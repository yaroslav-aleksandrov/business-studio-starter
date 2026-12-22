#!/usr/bin/env bash
# Allowlisted metadata only. Never read credentials, argv, environment or terminal history.
set +x
set -Eeuo pipefail
[[ $EUID == 0 && $# == 0 ]] || exit 1
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
state=/var/lib/business-studio
stage=$(cat "$state/install-progress" 2>/dev/null || true)
case "$stage" in system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete) ;; *) stage=not-started-or-unknown ;; esac
sha=$(git -C "$base" rev-parse HEAD 2>/dev/null || true)
[[ $sha =~ ^[0-9a-f]{40}$ ]] || sha=unknown
rc=$(cat /run/business-studio-rc2/result 2>/dev/null || true)
[[ $rc =~ ^[0-9]{1,3}$ ]] || rc=unknown
error_stage=unknown
error_code=unknown
error_step=unknown
if [[ -f $state/install-last-error ]] && read -r es ec cmd extra < "$state/install-last-error" 2>/dev/null; then
  case "$es" in preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete)
    if [[ $ec =~ ^[0-9]{1,3}$ && -z $extra ]]; then
      error_stage=$es; error_code=$ec
      case "$cmd" in
        preflight|system-check|system-apply|security-check|security-apply-key-verified|runtime-apply|rootless-apply|github-apply|codex-status|codex-login|github-login|github-status|github-connect|git-identity|methodology-apply|hapi-local-apply|hapi-defaults-check|https-apply|status|login-info) error_step=$cmd ;;
      esac
    fi ;;
  esac
fi
status=$(systemctl show business-studio-rc2-session.service -p ActiveState --value 2>/dev/null || true)
case "$status" in active|activating|deactivating|inactive|failed) ;; *) status=unknown ;; esac
printf 'Business Studio RC2 diagnostic\ncommit=%s\nstage=%s\nworker_exit=%s\nsession_service=%s\n' "$sha" "$stage" "$rc" "$status"
printf 'last_error_stage=%s\nlast_error_code=%s\nlast_error_step=%s\n' "$error_stage" "$error_code" "$error_step"
for command in git tmux node docker gh caddy; do
  if command -v "$command" >/dev/null; then printf '%s=present\n' "$command"; else printf '%s=not-in-system-path\n' "$command"; fi
done
for path in /opt/business-node/24.24.0/bin/node /home/developer/.local/bin/codex /home/developer/.local/bin/hapi /home/developer/.codex/AGENTS.md; do
  if [[ -e $path ]]; then printf '%s=present\n' "${path##*/}"; else printf '%s=not-found\n' "${path##*/}"; fi
done
