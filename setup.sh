#!/usr/bin/env bash
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
[[ $# -le 1 ]] || { echo 'Допустим один аргумент.' >&2; exit 1; }
if [[ $base == /root/business-studio-maintenance-rc2 ]]; then
  case "${1:-}" in
    --install-session|--install-report|--address-info|--help|-h) ;;
    *) echo 'Каталог обслуживания RC1: первоначальная установка и обновление компонентов запрещены.' >&2; exit 1 ;;
  esac
fi
case "${1:---system-check}" in
  --install) exec bash "$base/scripts/install.sh" ;;
  --install-managed) exec bash "$base/scripts/install.sh" --managed ;;
  --install-session) exec bash "$base/scripts/install-session.sh" --attach ;;
  --install-report) exec bash "$base/scripts/install-report.sh" ;;
  --address-info) exec bash "$base/scripts/address-info.sh" ;;
  --login-info) exec bash "$base/scripts/login-info.sh" ;;
  --rootless-apply) exec bash "$base/scripts/rootless.sh" ;;
  --status) exec bash "$base/scripts/status.sh" ;;
  --system-check) exec bash "$base/scripts/system.sh" --check ;;
  --system-apply) exec bash "$base/scripts/system.sh" --apply ;;
  --security-check) exec bash "$base/scripts/security.sh" --check ;;
  --security-apply-key-verified) exec bash "$base/scripts/security.sh" --apply-key-verified ;;
  --runtime-apply) exec bash "$base/scripts/runtime.sh" ;;
  --methodology-apply) exec bash "$base/scripts/methodology.sh" ;;
  --codex-login) exec bash "$base/scripts/codex-auth.sh" --login ;;
  --codex-status) exec bash "$base/scripts/codex-auth.sh" --status ;;
  --hapi-local-apply) exec bash "$base/scripts/hapi-services.sh" ;;
  --https-apply) exec bash "$base/scripts/https.sh" ;;
  --sandbox-apply) exec bash "$base/scripts/sandbox.sh" ;;
  --github-apply) exec bash "$base/scripts/github.sh" ;;
  --github-login) exec bash "$base/scripts/github-auth.sh" --login ;;
  --github-rotate) exec bash "$base/scripts/github-auth.sh" --rotate ;;
  --github-status) exec bash "$base/scripts/github-auth.sh" --status ;;
  --github-connect) exec bash "$base/scripts/github-connect.sh" ;;
  --github-verify-write) exec bash "$base/scripts/github-verify-write.sh" ;;
  --git-identity) exec bash "$base/scripts/git-identity.sh" ;;
  --hapi-defaults-check) exec bash "$base/scripts/hapi-defaults.sh" --check ;;
  --hapi-defaults-apply) exec bash "$base/scripts/hapi-defaults.sh" --apply ;;
  -h|--help)
    printf '%s\n' 'Business Studio RC2 (кандидат, не принят на чистом VPS)' '  --rootless-apply  Установка непривилегированного Docker на новом VPS' '  --status  Диагностика инфраструктуры без вывода секретов' '  --install-session  Подключение к независимой сессии установки RC2' '  --install-report  Безопасная диагностика установки' '  --address-info  Текущий адрес Studio без пароля' '  --install-managed  Внутренний режим установки (коды 75/76)' '  --login-info  Показать адрес и пароль Studio только в личном терминале' '  --install  Единая первоначальная установка с контрольными точками (только новый VPS)' '  --system-check  Диагностика без изменений (по умолчанию)' '  --system-apply  Обновление Ubuntu без автоматической перезагрузки' '  --security-check  Диагностика SSH, UFW и пользователя' '  --security-apply-key-verified  Защита после подтверждения независимого SSH-входа по ключу и наличия консоли провайдера' '  --runtime-apply  Установка фиксированных версий Node.js, Codex и HAPI и проверка песочницы' '  --sandbox-apply  Настройка штатного профиля AppArmor и проверка песочницы без переустановки CLI' '  --methodology-apply  Установка AGENTS.md v0.7, UI/UX Pro Max v2.15.0 и Autopilot 2.2.3 с патчем активации' '  --codex-login  Вход владельца через штатный device code Codex' '  --codex-status  Проверка статуса входа developer' '  --hapi-local-apply  Настройка локальных служб HAPI Hub и Runner' '  --hapi-defaults-check  Проверка профиля настроек Business Studio' '  --hapi-defaults-apply  Явное применение профиля через штатный API HAPI' '  --https-apply  Публичный HTTPS по IPv4 или готовому DNS-имени, Caddy без root (до рабочих задач)' '  --github-apply  Установка официального GitHub CLI без авторизации' '  --github-login  Скрытый ввод fine-grained PAT и проверка аккаунта' '  --github-status  Проверка сохранённого PAT без вывода секрета' '  --github-rotate  Проверка и атомарная замена fine-grained PAT' '  --github-connect  Подключение штатного Git credential helper и GitHub CLI к сохранённому PAT' '  --github-verify-write  Проверка создания приватного репозитория и двух push (только с согласием владельца)' '  --git-identity  Однократная настройка имени автора и GitHub noreply email'
    ;;
  *) echo 'Неизвестный режим. Используйте --help.' >&2; exit 1 ;;
esac
