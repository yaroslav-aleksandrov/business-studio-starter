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

# Run only the actual completion branch with a fake login-info operation.
# No installation, server state or secrets are needed to check the final URL.
complete_case=$(sed -n '/^    complete)$/,/^      ;;$/p' "$base/scripts/install.sh")
[[ -n $complete_case ]]
first_steps_url='https://github.com/yaroslav-aleksandrov/business-studio-starter/blob/release/rootless-installer-rc2/docs/first-steps.md'
for managed in 0 1; do
  bash -e -c 'managed=$1; step() { [[ $1 == --login-info ]]; }; eval "case complete in $2 esac"' _ "$managed" "$complete_case" > "$tmp/out"
  [[ $(grep -Fxc "$first_steps_url" "$tmp/out") == 1 ]]
done
rc=0
bash -e -c 'managed=1; step() { return 37; }; eval "case complete in $1 esac"' _ "$complete_case" > "$tmp/out" || rc=$?
[[ $rc == 37 ]]
if grep -Fq "$first_steps_url" "$tmp/out"; then echo 'FAIL onboarding link on installation error'; exit 1; fi
[[ -f "$base/docs/first-steps.md" ]]
for file in README.md docs/quick-start.md docs/first-app.md; do
  grep -Fq 'first-steps.md)' "$base/$file"
done
for file in studio-start-session.webp studio-new-session.webp; do
  [[ -s "$base/docs/images/$file" ]]
  grep -Fq "images/$file)" "$base/docs/first-steps.md"
done
echo 'PASS completion link in both modes, no link after login-info failure, onboarding document and illustrations linked'
