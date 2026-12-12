#!/usr/bin/env bash
# Configure the Git commit author once, without changing existing identities.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 && -t 0 && -t 1 ]] || die 'Запустите от root в интерактивном терминале.'
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
cd /
exec runuser --pty -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer PATH=/usr/bin:/bin LANG=C.UTF-8 TERM="${TERM:-dumb}" /bin/bash --noprofile --norc -c '
set -Eeuo pipefail
umask 077
if git config --global --get user.name >/dev/null || git config --global --get user.email >/dev/null; then
  echo "Уже есть глобальная настройка автора. Не перезаписываем."
  git var GIT_AUTHOR_IDENT
  git var GIT_COMMITTER_IDENT
  exit
fi
printf "Имя автора Git [Business Studio]: "
IFS= read -r name
name=${name:-Business Studio}
[[ $name != *"<"* && $name != *">"* && ! $name =~ [[:cntrl:]] ]] || { echo "Некорректное имя." >&2; exit 1; }
printf "Скопируйте ваш GitHub noreply email из https://github.com/settings/emails: "
IFS= read -r email
[[ $email =~ ^([0-9]+\+)?[[:alnum:]-]+@users\.noreply\.github\.com$ ]] || { echo "Нужен адрес GitHub noreply." >&2; exit 1; }
git config --global user.name "$name"
git config --global user.email "$email"
git var GIT_AUTHOR_IDENT
git var GIT_COMMITTER_IDENT
echo "Глобальная идентификация Git настроена. Существующие коммиты и настройки проектов не изменены."
'
