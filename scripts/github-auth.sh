#!/usr/bin/env bash
# Owner-operated fine-grained PAT setup; no repository operations.
set +x
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 1 ]] || die 'Запустите от root с --login, --status или --rotate.'
case "$1" in
  --login|--rotate) [[ -t 0 && -t 1 ]] || die 'Нужен интерактивный SSH-терминал.' ;;
  --status) ;;
  *) die 'Неизвестный режим.' ;;
esac
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
[[ -x /usr/bin/gh ]] || die 'Сначала установите GitHub CLI.'
cd /
args=()
[[ $1 == --status ]] || args=(--pty)
# The handoff marker records an attempted browser launch, not a guarantee
# that the page is visible. On request, show the same fixed URL again.
browser_attempted=0
if [[ $1 == --login && ${BUSINESS_STUDIO_MANAGED:-0} == 1 &&
      ${BUSINESS_STUDIO_BROWSER_HANDOFF:-0} == 1 &&
      -f /var/lib/business-studio/install-browser-github ]]; then
  browser_attempted=1
fi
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
  [[ $token =~ ^github_pat_[[:alnum:]_]+$ ]] || die "Нужен секретный ключ GitHub, начинающийся с github_pat_. Это не пароль от аккаунта. Проверьте форму создания ключа."
  login=$(GH_TOKEN="$token" GH_PROMPT_DISABLED=1 /usr/bin/gh api --hostname github.com user --jq .login 2>/dev/null) || die "GitHub не подтвердил авторизацию. Токен не выводится."
  [[ $login =~ ^[[:alnum:]-]+$ ]] || die "Не удалось определить имя аккаунта."
}
case "$1" in
  --login)
    [[ -t 0 ]] || die "Нужен интерактивный терминал."
    [[ ! -e $file && ! -L $file ]] || die "Файл токена уже существует. Не перезаписываем; используйте --github-status или --github-rotate."
    form_url="https://github.com/settings/personal-access-tokens/new?name=Business%20Studio&expires_in=none&contents=write&repository_creation=write"
    printf "%s\n" \
      "GitHub — облачное хранилище для копий кода ваших приложений." \
      "Создадим специальный ключ, чтобы Business Studio могла сохранять код без пароля от GitHub." \
      ""
    if [[ ${2:-0} == 1 ]]; then
      printf "%s\n" "1. В браузере должна открыться форма создания нового ключа GitHub. Войдите в свой аккаунт, если потребуется."
    else
      printf "%s\n" "1. Откройте форму создания ключа в браузере и войдите в GitHub, если потребуется:" "$form_url"
    fi
    printf "%s\n" \
      "2. Часть полей формы уже заполнена. Проверьте:" \
      "   Token name — Business Studio (название ключа)." \
      "   Description — можно оставить пустым." \
      "   Resource owner — ваш личный аккаунт GitHub." \
      "   Expiration — срок действия: предложен No expiration (без срока, если разрешено)." \
      "     Ограниченный срок безопаснее; после его окончания обновите ключ." \
      "   Repository access — All repositories (все проекты), только если согласны" \
      "     дать доступ ко всем существующим и будущим проектам этого аккаунта." \
      "     Если есть важные сторонние проекты, см. ограниченный доступ в инструкции." \
      "   Permissions (разрешения) → Repositories:" \
      "     Contents — Read and write (сохранение и чтение кода)." \
      "     Metadata — Read-only (обычно добавляется автоматически)." \
      "     Repository creation — Read and write (создание проектов), если доступно." \
      "     Если право создания не подставилось, добавьте его через Add permissions." \
      "     Если такого права нет, создавайте проекты сами. Другие права не добавляйте." \
      "3. Нажмите Generate token (создать ключ) внизу страницы." \
      "4. GitHub покажет секретный ключ — длинную строку, начинающуюся с github_pat_." \
      "   Скопируйте и сохраните его в менеджере паролей. Не передавайте никому." \
      "5. Вернитесь в это окно, вставьте ключ и нажмите Enter." \
      "   Символы не отображаются — это нормально." \
      ""
    while true; do
      printf "Вставьте ключ GitHub (1 — показать ссылку на форму, 0 — остановить): "
      IFS= read -rs token
      printf "\n"
      case "$token" in
        1) printf "%s\n" "Откройте в браузере:" "$form_url" ;;
        0) die "Подключение отменено; ключ не сохранён." ;;
        "") printf "%s\n" "Ключ не введён. Вставьте его или введите 1, чтобы увидеть ссылку." ;;
        *) break ;;
      esac
    done
    check_login
    printf "GitHub подтвердил ключ. Найден аккаунт: %s\nЭто ваш аккаунт? Enter — подтвердить, 0 — отменить: " "$login"
    IFS= read -r answer
    [[ -z $answer || $answer == 1 ]] || die "Подключение отменено; токен не сохранён."
    [[ ! -L $HOME/.config && ! -L $dir ]] || die "Неожиданная символическая ссылка."
    mkdir -p -m 700 "$dir"
    [[ $(stat -c "%u:%a" "$dir") == "$(id -u):700" ]] || die "Некорректные права каталога."
    # noclobber prevents overwriting an existing token.
    (set -o noclobber; printf "%s\n" "$token" > "$file")
    check_file
    ;;
  --rotate)
    check_file
    [[ -t 0 ]] || die "Нужен интерактивный терминал."
    # Serialise rotations; the credential file itself is replaced atomically.
    exec 9>"$dir/.github-rotate.lock"
    flock -n 9 || die "Другая замена токена уже выполняется."
    IFS= read -r old_token < "$file"
    old_login=$(GH_TOKEN="$old_token" GH_PROMPT_DISABLED=1 /usr/bin/gh api --hostname github.com user --jq .login 2>/dev/null) || old_login=""
    printf "Имя личного аккаунта GitHub: "
    IFS= read -r expected
    [[ $expected =~ ^[[:alnum:]-]+$ ]] || die "Некорректное имя аккаунта."
    if [[ -n $old_login && ${old_login,,} != "${expected,,}" ]]; then
      die "Имя не совпадает с текущим аккаунтом."
    fi
    printf "Имя существующего приватного репозитория для проверки (Enter, если проектов ещё нет): "
    IFS= read -r repo
    [[ -z $repo || ( $repo =~ ^[[:alnum:]_.-]+$ && $repo != . && $repo != .. ) ]] || die "Некорректное имя репозитория."
    printf "Вставьте НОВЫЙ fine-grained PAT (ввод скрыт) и нажмите Enter: "
    IFS= read -rs token
    printf "\n"
    [[ $token != "$old_token" ]] || die "Введён прежний токен. Ничего не изменено."
    check_login
    [[ ${login,,} == "${expected,,}" ]] || die "Новый токен принадлежит другому аккаунту; не сохранён."
    if [[ -n $repo ]]; then
      info=$(GH_TOKEN="$token" GH_PROMPT_DISABLED=1 /usr/bin/gh api --hostname github.com "repos/$expected/$repo" --jq "[.private,.permissions.push] | @tsv" 2>/dev/null) || die "Новый токен не подтвердил доступ к проекту; не сохранён."
      [[ $info == "$(printf "true\ttrue")" ]] || die "Не подтверждены приватность и доступ push; не сохранён."
      GH_TOKEN="$token" GH_PROMPT_DISABLED=1 /usr/bin/gh api --hostname github.com "repos/$expected/$repo/commits?per_page=1" --jq ".[0].sha" >/dev/null 2>&1 || die "Нет доступа к истории проекта; не сохранён."
    fi
    tmp=$(mktemp "$dir/.github-token.XXXXXXXX")
    trap "rm -f -- \"\$tmp\"" EXIT
    printf "%s\n" "$token" > "$tmp"
    [[ $(stat -c "%u:%a" "$tmp") == "$(id -u):600" ]] || die "Некорректные права временного файла."
    mv -T -- "$tmp" "$file"
    trap - EXIT
    unset old_token
    check_file
    echo "Новый токен установлен. Старый токен на GitHub пока не отозван."
    ;;
  --status)
    check_file
    IFS= read -r token < "$file"
    check_login
    ;;
esac
unset token
if [[ $1 == --login ]]; then
  printf "%s\n" "Ключ проверен и сохранён на сервере. Продолжаем подключение GitHub."
else
  printf "GitHub account: %s\n" "$login"
  printf "%s\n" "Fine-grained PAT: authenticated; файл вне проекта, права 600. Репозитории не изменялись."
fi
' bash "$1" "$browser_attempted"
