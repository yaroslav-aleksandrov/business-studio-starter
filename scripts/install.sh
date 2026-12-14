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
state=/var/lib/business-studio
progress="$state/install-progress"
bootfile="$state/install-before-reboot"
security_connection="$state/install-security-connection"
[[ ! -L $state ]] || die 'Неожиданная ссылка каталога состояния.'
install -d -o root -g root -m 700 "$state"
[[ $(stat -c '%u:%a' "$state") == 0:700 ]] || die 'Неверные права каталога состояния.'
exec 9>/run/lock/business-studio-install.lock
flock -n 9 || die 'Другой единый установщик уже запущен.'
trap 'rc=$?; printf "\nУстановка остановлена. Этап: %s; код ошибки: %s. Контрольная точка сохранена. Устраните причину ошибки перед повторным запуском --install.\n" "${stage:-подготовка}" "$rc" >&2; exit 1' ERR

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
step() { bash "$base/setup.sh" "$1"; }
advance() { save "$progress" "$1"; }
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
  step --system-check
  if [[ $managed == 0 ]]; then
    confirm 'Это новый выделенный VPS, нужные данные сохранены, этап 0 (независимый SSH-вход root только по ключу) пройден и аварийная консоль провайдера доступна?'
  else
    printf '%s\n' 'Локальная программа уже получила ваше подтверждение и проверила вход по ключу.'
  fi
  advance system
fi

while true; do
  stage=$(cat "$progress")
  printf '\n=== Business Studio: %s ===\n' "$stage"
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
            systemd-run --unit=business-studio-install-reboot --on-active=10s --timer-property=AccuracySec=1s /usr/bin/systemctl reboot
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
        step --codex-login
        step --codex-status
      fi
      advance github-login
      ;;
    github-login)
      if [[ ! -e /home/developer/.config/business-studio/github-token && ! -L /home/developer/.config/business-studio/github-token ]]; then
        printf '%s\n' 'Создайте fine-grained PAT по docs/git-projects.md. Не вставляйте секреты в чат или команды.'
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
      printf '%s\n' 'Установочные этапы завершены. Повторный --install не переустанавливает систему.'
      printf '%s\n' 'Установщик RC1: завершение этапов не означает приёмку. См. docs/install-guide.md и docs/release-rc1.md.'
      if [[ $managed == 1 ]]; then step --login-info; fi
      exit 0
      ;;
    *) die 'Неизвестная контрольная точка. Не редактируйте её наугад.' ;;
  esac
done
