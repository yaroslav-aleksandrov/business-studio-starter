#!/usr/bin/env bash
# Install native Codex instructions; update only an exact known previous release.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
[[ -f /var/lib/business-studio/developer-created && $(id -u developer) != 0 && $(id -Gn developer) == developer ]] || die 'Сначала настройте developer.'
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
[[ -s $base/methodology/AGENTS.md ]] || die 'Отсутствует исходный регламент.'
# Do not inherit the root-only repository working directory in the developer process.
cd /
runuser -u developer -- env -i HOME=/home/developer PATH=/usr/bin:/bin LANG=C.UTF-8 bash -euc '
  umask 077
  dir="$HOME/.codex"
  [[ ! -L "$dir" ]] || { echo "Неожиданная ссылка .codex." >&2; exit 1; }
  mkdir -p -- "$dir"
  [[ -O "$dir" && -d "$dir" ]] || { echo "Неверный владелец .codex." >&2; exit 1; }
  target="$dir/AGENTS.md"
  override="$dir/AGENTS.override.md"
  [[ ! -e "$override" && ! -L "$override" ]] || { echo "Найден AGENTS.override.md; требуется согласование." >&2; exit 1; }
  [[ ! -L "$target" ]] || { echo "Неожиданная ссылка AGENTS.md." >&2; exit 1; }
  tmp=$(mktemp "$dir/.business-studio-agents.XXXXXXXX")
  trap '\''rm -f -- "$tmp"'\'' EXIT
  cat > "$tmp"
  [[ -s "$tmp" ]]
  if [[ -e "$target" ]]; then
    [[ -f "$target" && -O "$target" ]] || { echo "Некорректный AGENTS.md." >&2; exit 1; }
    if cmp -s -- "$tmp" "$target"; then
      echo "Business Studio: общие инструкции уже установлены."
    else
      current_hash=$(git hash-object --no-filters -- "$target") || { echo "Не удалось вычислить контрольную сумму AGENTS.md; обновление остановлено." >&2; exit 1; }
      if [[ "$current_hash" != 2495891d57034df3c548577cd9cf7631c58f9ced ]]; then
        echo "Существующий AGENTS.md отличается от известных редакций; не перезаписан." >&2
        exit 1
      fi
      backup=$(mktemp "$dir/AGENTS.md.v0.1.XXXXXXXX.bak")
      cp -- "$target" "$backup"
      [[ $(git hash-object --no-filters -- "$backup") == 2495891d57034df3c548577cd9cf7631c58f9ced ]] && cmp -s -- "$backup" "$target" && [[ ! -L "$target" ]] || { echo "AGENTS.md изменился во время проверки; обновление остановлено." >&2; exit 1; }
      mv -T -- "$tmp" "$target"
      echo "Business Studio: инструкции обновлены до v0.2. Резервная копия: $backup"
    fi
  else
    ln -T -- "$tmp" "$target"
    echo "Business Studio: общие инструкции Codex установлены."
  fi
' < "$base/methodology/AGENTS.md"
printf '%s\n' 'Проверьте применение в новой сессии HAPI. Службы не перезапускались.'
