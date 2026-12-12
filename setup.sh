#!/usr/bin/env bash
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
[[ $# -le 1 ]] || { echo 'Допустим один аргумент.' >&2; exit 1; }
case "${1:---system-check}" in
  --system-check) exec bash "$base/scripts/system.sh" --check ;;
  --system-apply) exec bash "$base/scripts/system.sh" --apply ;;
  --security-check) exec bash "$base/scripts/security.sh" --check ;;
  --security-apply-key-verified) exec bash "$base/scripts/security.sh" --apply-key-verified ;;
  -h|--help)
    printf '%s\n' 'Business Studio / HAPI (разработка, не готово к эксплуатации)' '  --system-check  Диагностика без изменений (по умолчанию)' '  --system-apply  Обновление Ubuntu без автоматической перезагрузки' '  --security-check  Диагностика SSH, UFW и пользователя' '  --security-apply-key-verified  Защита после подтверждения независимого SSH-входа по ключу и наличия консоли провайдера' 'Установка HAPI и последующие этапы пока не реализованы.'
    ;;
  *) echo 'Неизвестный режим. Используйте --help.' >&2; exit 1 ;;
esac
