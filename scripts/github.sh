#!/usr/bin/env bash
# Run only in the owner's private interactive terminal.
set +x
set -euo pipefail
umask 077
[[ $(id -un) == developer && -t 0 ]] || exit 1
dir="$HOME/.config/business-studio"
mkdir -p "$dir"
file="$dir/github-token"
[[ ! -e $file && ! -L $file ]] || { echo 'Доступ уже настроен. Перезапись отменена.'; exit 1; }
read -rs -p 'Введите персональный токен GitHub с минимальными правами: ' value
echo
[[ $value =~ ^github_pat_[[:alnum:]_]+$ ]] || exit 1
tmp=$(mktemp "$dir/.token-XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
printf '%s\n' "$value" > "$tmp"
unset value
ln "$tmp" "$file"
/usr/local/bin/studio-gh api user --jq .login
if ! git config --global --get credential.https://github.com.helper >/dev/null; then
    git config --global credential.https://github.com.helper '!/usr/local/bin/studio-gh auth git-credential'
fi
