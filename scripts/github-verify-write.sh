#!/usr/bin/env bash
# Explicitly requested live GitHub check. Never runs as part of --install or CI.
set +x
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }

# Executed as developer, using the existing Studio credential helper only.
verify_write() (
  set +x
  set -Eeuo pipefail
  umask 077
  local owner=$1 name=$2 work origin expected meta actual head remote_head
  gh_api() { timeout 60s /usr/local/bin/studio-gh api --hostname github.com "$@"; }
  git_work() { timeout 120s /usr/bin/git -C "$work" -c core.hooksPath=/dev/null "$@"; }
  owner_check() {
    actual=$(gh_api user --jq .login 2>/dev/null) || die 'FAIL: не удалось подтвердить аккаунт GitHub.'
    [[ $actual == "$owner" ]] || die 'FAIL: аккаунт GitHub изменился; остановка.'
  }
  repo_check() {
    meta=$(gh_api "repos/$owner/$name" --jq '[.owner.login,.name,.private,.visibility] | @tsv' 2>/dev/null) ||
      die 'FAIL: GitHub не подтвердил доступ к созданному репозиторию.'
    [[ $meta == "$expected" ]] || die 'FAIL: владелец, имя или приватность не совпали; отправка запрещена.'
  }
  push_check() {
    owner_check
    repo_check
    [[ $(git_work remote get-url origin 2>/dev/null) == "$origin" &&
       $(git_work remote get-url --push origin 2>/dev/null) == "$origin" ]] ||
      die 'FAIL: неожиданный адрес origin; отправка запрещена.'
    git_work push origin HEAD:refs/heads/main >/dev/null 2>&1 ||
      die 'FAIL: GitHub не принял push. Проверьте Contents — Read and write, область токена и связь.'
    head=$(git_work rev-parse HEAD 2>/dev/null) || die 'FAIL: не удалось определить локальный коммит.'
    [[ $head =~ ^[0-9a-f]{40}$ ]] || die 'FAIL: неожиданный SHA локального коммита.'
    remote_head=$(git_work ls-remote --exit-code origin refs/heads/main 2>/dev/null) ||
      die 'FAIL: не удалось прочитать удалённый коммит.'
    [[ $remote_head == "$(printf '%s\trefs/heads/main' "$head")" ]] ||
      die 'FAIL: локальный и удалённый коммиты не совпадают.'
    repo_check
  }
  [[ $(id -un) == developer && $HOME == /home/developer ]] || die 'Проверка требует пользователя developer.'
  [[ $owner =~ ^[A-Za-z0-9-]+$ && $name =~ ^business-studio-check-[0-9]{8}-[0-9a-f]{8}$ ]] || die 'Некорректное имя проверки.'
  owner_check
  expected=$(printf '%s\t%s\ttrue\tprivate' "$owner" "$name")
  origin="https://github.com/$owner/$name.git"
  # Check the real configured helper; do not read or print its returned credential.
  [[ $(git config --global --get-all credential.https://github.com.helper 2>/dev/null) == \
      "$(printf '\n%s' '!/usr/local/bin/studio-gh auth git-credential')" ]] ||
    die 'FAIL: сначала настройте штатный Git credential helper.'
  git var GIT_AUTHOR_IDENT >/dev/null 2>&1 && git var GIT_COMMITTER_IDENT >/dev/null 2>&1 ||
    die 'FAIL: сначала настройте автора Git.'
  work=$(mktemp -d "$HOME/.studio-github-check.XXXXXXXX")
  trap 'rm -rf -- "$work"' EXIT
  mkdir "$work/empty-template"
  git_work init --initial-branch=main --template="$work/empty-template" >/dev/null 2>&1 ||
    die 'FAIL: не удалось подготовить локальный Git.'
  rmdir "$work/empty-template"
  printf '%s\n' '# Business Studio GitHub check' 'Synthetic test only. No business data or credentials.' > "$work/README.md"
  git_work add -- README.md >/dev/null 2>&1
  git_work commit -m 'Initial synthetic acceptance check' >/dev/null 2>&1 ||
    die 'FAIL: не удалось создать локальный коммит.'
  git_work remote add origin "$origin"
  owner_check
  printf '%s\n' 'Проверка 1/3: создание нового приватного репозитория...'
  # POST once only. No automatic retry on an ambiguous network error.
  meta=$(gh_api --method POST /user/repos -f name="$name" -F private=true -F auto_init=false \
    --jq '[.owner.login,.name,.private,.visibility] | @tsv' 2>/dev/null) ||
    die 'FAIL: создание не подтверждено. Проверьте Repository creation — Read and write, доступ ко всем нужным репозиториям и связь. Перед повтором проверьте указанный URL: репозиторий мог быть создан.'
  [[ $meta == "$expected" ]] || die 'FAIL: ответ создания не подтверждает ожидаемого владельца и приватность; отправка запрещена.'
  repo_check
  printf '%s\n' 'PASS: новый приватный репозиторий подтверждён.'
  printf '%s\n' 'Проверка 2/3: первый push и сверка коммита...'
  push_check
  printf '%s\n' 'PASS: первый коммит сохранён.'
  printf '%s\n' 'Проверка 3/3: повторное сохранение изменения...'
  printf '%s\n' 'Second synthetic commit: update confirmed.' >> "$work/README.md"
  git_work add -- README.md >/dev/null 2>&1
  git_work commit -m 'Verify repeated synchronization' >/dev/null 2>&1 ||
    die 'FAIL: не удалось создать второй локальный коммит.'
  push_check
  printf 'PASS: GitHub — создание приватного репозитория, два push и совпадение SHA.\nhttps://github.com/%s/%s\n' "$owner" "$name"
)

# Allow sourcing for isolated tests; no account or repository operations on source.
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then return 0; fi
[[ $EUID == 0 && $# == 0 && -t 0 && -t 1 ]] || die 'Запустите из личного интерактивного SSH-сеанса root.'
[[ -f /var/lib/business-studio/developer-created && $(id -u developer) != 0 && $(id -Gn developer) == developer ]] || die 'Сначала установите Business Studio.'
[[ -x /usr/local/bin/studio-gh && -x /usr/bin/git ]] || die 'Сначала подключите GitHub.'
cd /
dev=(runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 GIT_TERMINAL_PROMPT=0)
owner=$("${dev[@]}" timeout 60s /usr/local/bin/studio-gh api --hostname github.com user --jq .login 2>/dev/null) ||
  die 'Не удалось подтвердить аккаунт GitHub. Проверьте авторизацию.'
[[ $owner =~ ^[A-Za-z0-9-]+$ ]] || die 'Не удалось определить владельца.'
name="business-studio-check-$(date -u +%Y%m%d)-$(cut -c1-8 /proc/sys/kernel/random/uuid)"
printf 'Будет создан отдельный ПРИВАТНЫЙ репозиторий с двумя синтетическими коммитами:\nhttps://github.com/%s/%s\n' "$owner" "$name"
printf '%s\n' 'Существующие проекты не меняются. Тестовый репозиторий останется в аккаунте; автоматического удаления нет. При обрыве связи сначала проверьте указанный адрес.'
read -rp 'Создать и проверить? 1 — да, любой другой ответ — нет: ' reply
[[ $reply == 1 ]] || { echo 'Отменено. Репозитории не создавались.'; exit 0; }
"${dev[@]}" bash --noprofile --norc -euc "$(declare -f die verify_write); verify_write \"\$1\" \"\$2\"" bash "$owner" "$name"
