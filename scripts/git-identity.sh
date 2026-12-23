#!/usr/bin/env bash
# Configure the Git commit author once, without changing existing identities.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 && -t 0 && -t 1 ]] || die 'Запустите от root в интерактивном терминале.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
cd /
exec runuser --pty -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 BUSINESS_STUDIO_MANAGED="${BUSINESS_STUDIO_MANAGED:-0}" TERM="${TERM:-dumb}" /bin/bash --noprofile --norc -c '
set -Eeuo pipefail
umask 077
if git config --global --get user.name >/dev/null || git config --global --get user.email >/dev/null; then
  if [[ $BUSINESS_STUDIO_MANAGED == 1 ]]; then
    git var GIT_AUTHOR_IDENT >/dev/null
    git var GIT_COMMITTER_IDENT >/dev/null
    echo "Автор кода уже настроен."
  else
    echo "Уже есть глобальная настройка автора. Не перезаписываем."
    git var GIT_AUTHOR_IDENT
    git var GIT_COMMITTER_IDENT
  fi
  exit
fi
name=""
email=""
if [[ $BUSINESS_STUDIO_MANAGED == 1 ]]; then
  # Only public account metadata; no extra Emails permission.
  if info=$(/usr/local/bin/studio-gh api --hostname github.com user --jq "[.id,.login,.created_at] | @tsv" 2>/dev/null); then
    IFS="$(printf "\t")" read -r github_id login created <<< "$info"
    if [[ $github_id =~ ^[0-9]+$ && $login =~ ^[[:alnum:]-]+$ ]]; then
      name=$login
      if [[ $created =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T && $created > "2017-07-18T23:59:59Z" ]]; then
        email="$github_id+$login@users.noreply.github.com"
        # The owner has already confirmed this account at GitHub login.
      fi
    fi
  fi
fi
if [[ -z $name ]]; then
  printf "%s\n" "Укажите имя, под которым будут сохраняться изменения кода в GitHub. Настоящее имя необязательно."
  printf "Имя автора (Enter — Business Studio): "
  IFS= read -r name
  name=${name:-Business Studio}
fi
[[ $name != *"<"* && $name != *">"* && ! $name =~ [[:cntrl:]] ]] || { echo "Некорректное имя." >&2; exit 1; }
if [[ -z $email ]]; then
  printf "%s\n" \
    "Осталось настроить адрес автора изменений кода." \
    "Чтобы не публиковать вашу личную почту, используем специальный адрес GitHub." \
    "1. Откройте в браузере: https://github.com/settings/emails" \
    "2. Найдите раздел Keep my email addresses private (скрывать личную почту)." \
    "   Если специального адреса не видно, включите эту настройку, если согласны." \
    "3. Скопируйте свой адрес, заканчивающийся на @users.noreply.github.com." \
    "   Он выглядит примерно так: 12345678+username@users.noreply.github.com" \
    "   или username@users.noreply.github.com. Не вводите обычный email или пример." \
    "4. Вернитесь сюда, вставьте свой адрес и нажмите Enter."
  while true; do
    printf "Ваш специальный адрес GitHub (0 — остановить): "
    IFS= read -r email || { echo "Ввод завершён. Адрес не сохранён." >&2; exit 1; }
    [[ $email != 0 ]] || { echo "Настройка автора остановлена. Адрес не сохранён." >&2; exit 1; }
    if [[ $email =~ ^([0-9]+\+)?[[:alnum:]-]+@users\.noreply\.github\.com$ ]]; then break; fi
    printf "%s\n" "Нужен ваш специальный адрес с окончанием @users.noreply.github.com. Проверьте и попробуйте ещё раз." >&2
  done
fi
[[ $email =~ ^([0-9]+\+)?[[:alnum:]-]+@users\.noreply\.github\.com$ ]] || { echo "Нужен специальный адрес GitHub." >&2; exit 1; }
git config --global user.name "$name"
git config --global user.email "$email"
if [[ $BUSINESS_STUDIO_MANAGED == 1 ]]; then
  git var GIT_AUTHOR_IDENT >/dev/null
  git var GIT_COMMITTER_IDENT >/dev/null
  echo "Автор кода настроен."
else
  git var GIT_AUTHOR_IDENT
  git var GIT_COMMITTER_IDENT
  echo "Глобальная идентификация Git настроена. Существующие коммиты и настройки проектов не изменены."
fi
'
