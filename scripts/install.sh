#!/usr/bin/env bash
# Guided, resumable initial installation on a dedicated clean VPS.
# Never use this to upgrade or adopt an already configured server.
set -Eeuo pipefail
umask 077
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# -le 1 && -t 0 && -t 1 ]] || die 'Запустите от root в интерактивном SSH-терминале.'
case "${1:---manual}" in
  --manual) export BUSINESS_STUDIO_MANAGED=0 ;;
  --managed) export BUSINESS_STUDIO_MANAGED=1 ;;
  *) die 'Неизвестный режим установки.' ;;
esac
managed=$BUSINESS_STUDIO_MANAGED
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ -n ${SSH_CONNECTION:-} && ${SSH_CONNECTION##* } == 22 ]] || die 'Ожидается SSH-сеанс root на порту 22.'
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$base/scripts/install-ui.sh"
state=/var/lib/business-studio
progress="$state/install-progress"
bootfile="$state/install-before-reboot"
security_connection="$state/install-security-connection"
[[ ! -L $state ]] || die 'Неожиданная ссылка каталога состояния.'
install -d -o root -g root -m 700 "$state"
[[ $(stat -c '%u:%a' "$state") == 0:700 ]] || die 'Неверные права каталога состояния.'
exec 9>/run/lock/business-studio-install.lock
if [[ -n ${TMUX:-} && $managed == 1 ]]; then
  flock -w 25 9 || die 'Другой единый установщик уже запущен.'
else
  flock -n 9 || die 'Другой единый установщик уже запущен.'
fi
# Persist stage, numeric exit status and the fixed operation identifier; never shell commands or output.
record_error() {
  local rc=$1 temp
  temp=$(mktemp "$state/.error.XXXXXXXX") || return 0
  printf '%s %s %s\n' "${stage:-preparation}" "$rc" "${last_step:-unknown}" > "$temp"
  mv -T -- "$temp" "$state/install-last-error"
}
rm -f -- "$state/install-last-error"
install_failed() {
  local rc=$1
  record_error "$rc" || true
  if [[ $managed == 1 ]]; then
    printf '\nНе удалось завершить этап «%s». Прогресс сохранён. Передайте диагностический файл службе поддержки или повторите запуск после устранения причины.\n' "${label:-Подготовка сервера}" >&2
  else
    printf '\nУстановка остановлена. Этап: %s; код ошибки: %s. Контрольная точка сохранена. Устраните причину ошибки перед повторным запуском --install.\n' "${stage:-подготовка}" "$rc" >&2
  fi
  exit 1
}
trap 'install_failed "$?"' ERR

confirm() {
  local reply
  while true; do
    printf '%s\n1 — продолжить, 0 — остановить: ' "$1"
    IFS=$' \t\r' read -r reply || die 'Ввод завершён. Продолжение: bash setup.sh --install.'
    case "${reply^^}" in
      1|YES) return 0 ;;
      0|NO) die 'Остановлено владельцем. Продолжение: bash setup.sh --install.' ;;
      *) printf '%s\n' 'Ответ не распознан. Введите цифру 1 или 0.' >&2 ;;
    esac
  done
}
save() {
  local file=$1 value=$2 temp
  temp=$(mktemp "$state/.install.XXXXXXXX")
  printf '%s\n' "$value" > "$temp"
  mv -T -- "$temp" "$file"
}
step() { run_install_step "$managed" "$base" "$1"; }
advance() { save "$progress" "$1"; }
browser_handoff() {
  local marker="$state/install-browser-$1" code=$2
  [[ $managed == 1 && ${BUSINESS_STUDIO_BROWSER_HANDOFF:-0} == 1 ]] || return 0
  [[ ! -L $marker ]] || die 'Неожиданная ссылка состояния браузера.'
  if [[ ! -e $marker ]]; then
    save "$marker" opened-once
    exit "$code"
  fi
}
as_dev() {
  runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer LANG=C.UTF-8 PATH=/opt/business-node/24.24.0/bin:/home/developer/.local/bin:/usr/bin:/bin "$@"
}
for file in "$progress" "$bootfile" "$security_connection"; do
  [[ ! -L $file ]] || die 'Неожиданная ссылка файла состояния.'
  if [[ -e $file ]]; then
    [[ -f $file && $(stat -c '%u:%a' "$file") == 0:600 ]] || die 'Некорректный файл состояния.'
  fi
done
if [[ ! -e $progress ]]; then
  # Do not silently adopt our existing manually installed pilot or other services.
  if id developer >/dev/null 2>&1 || [[ -e /home/developer || -e $state/developer-created || -e /opt/business-node || -e /etc/caddy/Caddyfile ]] || command -v caddy >/dev/null || command -v docker >/dev/null || command -v dockerd >/dev/null || [[ -n $(ss -H -ltn '( sport = :80 or sport = :443 )') ]]; then
    die 'Обнаружена существующая среда. --install только для нового выделенного VPS; используйте отдельные этапы для обслуживания.'
  fi
  if [[ $managed == 1 ]]; then echo "Проверяем сервер перед установкой."; fi
  step --system-check
  last_step=preflight
  bash "$base/scripts/preflight.sh" 9>&-
  if [[ $managed == 0 ]]; then
    confirm 'Это новый выделенный VPS, нужные данные сохранены, этап 0 (независимый SSH-вход root только по ключу) пройден и аварийная консоль провайдера доступна?'
  else
    printf '%s\n' 'Подключение проверено. Начинаем установку.'
  fi
  advance system
fi

previous_label=""
while true; do
  last_step=unknown
  stage=$(cat "$progress")
  case "$stage" in
    system|reboot) label='1/8 — Обновление системы';;
    security|ssh-verify) label='2/8 — Защита сервера';;
    runtime) label='3/8 — Установка ИИ-разработчика';;
    rootless|github-install) label='4/8 — Среда приложений';;
    codex-login) label='5/8 — Вход в ChatGPT';;
    github-login|github-connect|git-identity) label='6/8 — Подключение GitHub';;
    methodology) label='7/8 — Правила и навыки ИИ';;
    hapi|defaults|https|acceptance) label='8/8 — Запуск и проверка Studio';;
    complete) label='Готово';;
    *) label='Неизвестный этап';;
  esac
  if [[ $managed == 0 ]]; then
    printf '\n=== Business Studio: %s (%s) ===\n' "$label" "$stage"
  elif [[ $label != "$previous_label" ]]; then
    printf '\n%s\n' "$label"
  fi
  previous_label=$label
  case "$stage" in
    system)
      step --system-apply
      save "$bootfile" "$(cat /proc/sys/kernel/random/boot_id)"
      advance reboot
      ;;
    reboot)
      [[ -s $bootfile ]] || die 'Отсутствует контрольная точка загрузки.'
      if [[ $(cat "$bootfile") == "$(cat /proc/sys/kernel/random/boot_id)" ]]; then
        if [[ $managed == 1 ]]; then
          # Exit code 75 means reboot scheduled; the local launcher reconnects.
          if ! systemctl is-active --quiet business-studio-install-reboot.timer; then
            systemd-run --quiet --unit=business-studio-install-reboot --on-active=10s --timer-property=AccuracySec=1s /usr/bin/systemctl reboot
          fi
          printf '%s\n' 'Системный этап завершён. Сервер перезагрузится; программа на вашем компьютере продолжит установку.'
          exit 75
        fi
        printf '%s\n' 'Системный этап завершён. Выполните reboot самостоятельно, подключитесь заново и повторите bash setup.sh --install.'
        exit 0
      fi
      [[ ! -e /run/reboot-required ]] || die 'Система снова требует перезагрузки; проверьте состояние.'
      step --system-check
      advance security
      ;;
    security)
      step --security-check
      # Independent key-only login and recovery console are prerequisites confirmed at bootstrap.
      step --security-apply-key-verified
      save "$security_connection" "$SSH_CONNECTION"
      advance ssh-verify
      if [[ $managed == 1 ]]; then
        printf '%s\n' 'Защита настроена. Проверяем новое подключение по ключу.'
        exit 76
      fi
      ;;
    ssh-verify)
      if [[ $managed == 1 ]]; then
        [[ -s $security_connection && $(cat "$security_connection") != "$SSH_CONNECTION" ]] || die 'Нужно новое независимое SSH-подключение; для старой установки используйте ручной режим.'
        # sshd effective policy was checked in security.sh; the launcher uses publickey only.
        printf '%s\n' 'Новое независимое подключение выполнено.'
      else
        confirm 'Не закрывая текущий сеанс, откройте второй терминал на компьютере и выполните ssh business-studio. Новое подключение успешно?'
      fi
      advance runtime
      ;;
    runtime)
      step --runtime-apply
      advance rootless
      ;;
    rootless)
      step --rootless-apply
      advance github-install
      ;;
    github-install)
      step --github-apply
      advance codex-login
      ;;
    codex-login)
      if ! step --codex-status; then
        browser_handoff codex 79
        step --codex-login
        step --codex-status
      fi
      advance github-login
      ;;
    github-login)
      if [[ ! -e /home/developer/.config/business-studio/github-token && ! -L /home/developer/.config/business-studio/github-token ]]; then
        browser_handoff github 80
        step --github-login
      fi
      step --github-status
      advance github-connect
      ;;
    github-connect)
      step --github-connect
      advance git-identity
      ;;
    git-identity)
      step --git-identity
      advance methodology
      ;;
    methodology)
      step --methodology-apply
      advance hapi
      ;;
    hapi)
      step --hapi-local-apply
      advance defaults
      ;;
    defaults)
      step --hapi-defaults-check
      advance https
      ;;
    https)
      step --https-apply
      advance acceptance
      ;;
    acceptance)
      step --status
      advance complete
      ;;
    complete)
      if [[ $managed == 1 ]]; then
        printf '%s\n' 'Установка завершена. Сохраните адрес и пароль для входа.'
        step --login-info
      else
        printf '%s\n' 'Установочные этапы завершены. Повторный --install не переустанавливает систему.'
        printf '%s\n' 'Установщик RC2: завершение этапов не означает полную приёмку. См. docs/release-rc2.md.'
      fi
      printf '\n%s\n%s\n' 'Что дальше? Первые 15 минут в Business Studio — создайте свою первую программу:' \
        'https://github.com/yaroslav-aleksandrov/business-studio-starter/blob/release/rootless-installer-rc2/docs/first-steps.md'
      exit 0
      ;;
    *) die 'Неизвестная контрольная точка. Не редактируйте её наугад.' ;;
  esac
done
