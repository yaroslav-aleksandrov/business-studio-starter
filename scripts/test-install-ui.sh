#!/usr/bin/env bash
# Exercise real output routing with a synthetic installer. No server/credentials.
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$base/scripts/install-ui.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export TMPDIR="$tmp"
cat > "$tmp/setup.sh" <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$1" in
  --codex-login|--github-login|--git-identity|--login-info)
    printf 'synthetic prompt> '
    IFS= read -r answer
    [[ $answer == fixture ]]
    printf 'synthetic response\n'
    ;;
  *)
    printf 'TECHNICAL_STDOUT\n'
    printf 'TECHNICAL_STDERR\n' >&2
    ;;
esac
exit "${MOCK_RC:-0}"
MOCK
for step in system-apply security-check security-apply-key-verified runtime-apply rootless-apply github-apply github-connect methodology-apply hapi-local-apply hapi-defaults-check https-apply status codex-status; do
  run_install_step 1 "$tmp" "--$step" > "$tmp/out" 2> "$tmp/err"
  [[ $last_step == "$step" ]]
  if grep -q TECHNICAL "$tmp/out"; then echo "FAIL technical stdout at $step"; exit 1; fi
  [[ ! -s $tmp/err ]]
done
for step in system-check github-status; do
  run_install_step 1 "$tmp" "--$step" > "$tmp/out" 2> "$tmp/err"
  [[ ! -s $tmp/out ]]
  grep -qx TECHNICAL_STDERR "$tmp/err"
done
for step in codex-login github-login git-identity login-info; do
  run_install_step 1 "$tmp" "--$step" <<<fixture > "$tmp/out" 2> "$tmp/err"
  grep -q 'synthetic prompt> synthetic response' "$tmp/out"
done
rc=0
MOCK_RC=37 run_install_step 1 "$tmp" --status > "$tmp/out" 2> "$tmp/err" || rc=$?
[[ $rc == 37 && $last_step == status && ! -s $tmp/err ]]
if grep -q TECHNICAL "$tmp/out"; then echo "FAIL technical stdout on error"; exit 1; fi
rc=0
MOCK_RC=22 run_install_step 1 "$tmp" --github-apply > "$tmp/out" 2> "$tmp/err" || rc=$?
[[ $rc == 22 && $last_step == github-apply ]]
grep -qx TECHNICAL_STDOUT "$tmp/err"
grep -qx TECHNICAL_STDERR "$tmp/err"
[[ -z $(find "$tmp" -name 'business-studio-step.*' -print) ]]
run_install_step 0 "$tmp" --security-check > "$tmp/out" 2> "$tmp/err"
grep -qx TECHNICAL_STDOUT "$tmp/out"
grep -qx TECHNICAL_STDERR "$tmp/err"
echo 'PASS compact automated stages, warning passthrough, interactive prompts, original exit code, manual diagnostic output'
