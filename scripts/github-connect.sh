#!/usr/bin/env bash
# Connect the existing fine-grained PAT to native gh and Git credential helper.
set +x
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
[[ -x /usr/bin/gh && -x /usr/bin/git ]] || die 'Сначала установите GitHub CLI и Git.'
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
bash "$base/github-auth.sh" --status
tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT
cat > "$tmp" <<'WRAPPER'
#!/usr/bin/env bash
set +x
set -Eeuo pipefail
umask 077
[[ $(id -un) == developer && $HOME == /home/developer ]] || { echo 'studio-gh: only developer' >&2; exit 1; }
file="$HOME/.config/business-studio/github-token"
[[ -f $file && ! -L $file && $(stat -c '%u:%a' "$file") == "$(id -u):600" ]] || { echo 'studio-gh: token missing or invalid permissions' >&2; exit 1; }
IFS= read -r GH_TOKEN < "$file"
[[ $GH_TOKEN =~ ^github_pat_[[:alnum:]_]+$ ]] || { echo 'studio-gh: invalid token format' >&2; exit 1; }
unset GH_DEBUG GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
export GH_TOKEN GH_HOST=github.com GH_PROMPT_DISABLED=1
exec /usr/bin/gh "$@"
WRAPPER
dst=/usr/local/bin/studio-gh
[[ ! -L $dst ]] || die 'Неожиданная ссылка studio-gh.'
if [[ -e $dst ]]; then
  [[ -f $dst && $(stat -c '%u:%a' "$dst") == 0:755 ]] && cmp -s "$tmp" "$dst" || die 'Существующий studio-gh отличается. Не перезаписываем.'
else
  bash -n "$tmp"
  install -o root -g root -m 755 "$tmp" "$dst"
fi
cd /
runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 GIT_TERMINAL_PROMPT=0 /bin/bash --noprofile --norc -s <<'USER_SETUP'
set -Eeuo pipefail
umask 077
key=credential.https://github.com.helper
helper='!/usr/local/bin/studio-gh auth git-credential'
expected=$(printf '\n%s' "$helper")
if current=$(git config --global --get-all "$key"); then
  [[ $current == "$expected" ]] || { echo 'Существующий Git helper для GitHub отличается; не меняем.' >&2; exit 1; }
else
  [[ $? == 1 ]] || exit 1
  git config --global --add "$key" ''
  git config --global --add "$key" "$helper"
fi
/usr/local/bin/studio-gh api --hostname github.com user --jq '"GitHub account: " + .login'
# Check credential resolution internally; never print git credential fill output.
python3 - <<'PY'
import os
import pathlib
import subprocess
token = (pathlib.Path.home() / ".config/business-studio/github-token").read_text().strip()
p = subprocess.run(
    ["/usr/bin/git", "credential", "fill"],
    input="protocol=https\nhost=github.com\n\n",
    text=True, capture_output=True, timeout=30,
)
if p.returncode != 0 or ("password=" + token) not in p.stdout.splitlines():
    raise SystemExit("Git credential helper: FAILED (credentials not printed)")
print("Git credential helper: OK")
PY
USER_SETUP
printf '%s\n' 'Интеграция GitHub CLI и Git настроена. Репозитории не создавались; HAPI не перезапускался.'
