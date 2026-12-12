#!/usr/bin/env bash
# Owner-operated fine-grained PAT setup; no repository operations.
set +x
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 1 ]] || die 'Запустите от root с --login или --status.'
case "$1" in
  --login) [[ -t 0 && -t 1 ]] || die 'Нужен интерактивный SSH-терминал.' ;;
  --status) ;;
  *) die 'Неизвестный режим.' ;;
esac
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
[[ -x /usr/bin/gh ]] || die 'Сначала установите GitHub CLI.'
cd /
args=()
[[ $1 != --login ]] || args=(--pty)
exec runuser "${args[@]}" -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 TERM="${TERM:-dumb}" /bin/bash --noprofile --norc -c '
set +x
set -Eeuo pipefail
umask 077
die() { printf "%s\n" "$*" >&2; exit 1; }
dir="$HOME/.config/business-studio"
file="$dir/github-token"
check_file() {
  [[ -d $dir && ! -L $dir && $(stat -c "%u:%a" "$dir") == "$(id -u):700" ]] || die "Некорректные права каталога токена."
  [[ -f $file && ! -L $file && $(stat -c "%u:%a" "$file") == "$(id -u):600" ]] || die "Токен отсутствует или права файла некорректны."
}
check_login() {
  [[ $token =~ ^github_pat_[[:alnum:]_]+$ ]] || die "Ожидается fine-grained PAT."
  login=$(GH_TOKEN="$token" GH_PROMPT_DISABLED=1 /usr/bin/gh api --hostname github.com user --jq .login 2>/dev/null) || die "GitHub не подтвердил авторизацию. Токен не выводится."
  [[ $login =~ ^[[:alnum:]-]+$ ]] || die "Не удалось определить имя аккаунта."
}
case "$1" in
  --login)
    [[ -t 0 ]] || die "Нужен интерактивный терминал."
    [[ ! -e $file && ! -L $file ]] || die "Файл токена уже существует. Не перезаписываем; используйте --github-status."
    printf "Имя личного аккаунта GitHub: "
    IFS= read -r expected
    [[ $expected =~ ^[[:alnum:]-]+$ ]] || die "Некорректное имя аккаунта."
    printf "Вставьте fine-grained PAT (ввод скрыт) и нажмите Enter: "
    IFS= read -rs token
    printf "\n"
    check_login
    [[ ${login,,} == "${expected,,}" ]] || die "Токен принадлежит другому аккаунту; не сохранён."
    [[ ! -L $HOME/.config && ! -L $dir ]] || die "Неожиданная символическая ссылка."
    mkdir -p -m 700 "$dir"
    [[ $(stat -c "%u:%a" "$dir") == "$(id -u):700" ]] || die "Некорректные права каталога."
    # noclobber prevents overwriting an existing token.
    (set -o noclobber; printf "%s\n" "$token" > "$file")
    check_file
    ;;
  --status)
    check_file
    IFS= read -r token < "$file"
    check_login
    ;;
esac
unset token
printf "GitHub account: %s\n" "$login"
printf "%s\n" "Fine-grained PAT: authenticated; файл вне проекта, права 600. Репозитории не изменялись."
' bash "$1"
