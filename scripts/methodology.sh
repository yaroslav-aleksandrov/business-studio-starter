#!/usr/bin/env bash
# Install native Codex instructions; update only an exact known previous release.
set -Eeuo pipefail
umask 077
install_rules() {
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
  trap 'rm -f -- "$tmp"' EXIT
  cat > "$tmp"
  [[ -s "$tmp" ]]
  if [[ -e "$target" ]]; then
    [[ -f "$target" && -O "$target" ]] || { echo "Некорректный AGENTS.md." >&2; exit 1; }
    if cmp -s -- "$tmp" "$target"; then
      echo "Business Studio: общие инструкции уже установлены."
    else
      current_hash=$(git hash-object --no-filters -- "$target") || { echo "Не удалось вычислить контрольную сумму AGENTS.md; обновление остановлено." >&2; exit 1; }
      case "$current_hash" in
        2495891d57034df3c548577cd9cf7631c58f9ced) previous=v0.1 ;;
        01cba92e3a03a4696fad9d378e392bb5916c79e8|09713665eff54351d7b088de4a7611ce5404c67e) previous=v0.2 ;;
        4d7a6338820182897b73006ed5f62950e0b71b32) previous=v0.5 ;;
        ce2941c77b34b678f059c427a7f15c257f716955) previous=v0.6 ;;
        *)
        echo "Существующий AGENTS.md отличается от известных редакций; не перезаписан." >&2
        exit 1 ;;
      esac
      backup=$(mktemp "$dir/AGENTS.md.$previous.XXXXXXXX.bak")
      cp -- "$target" "$backup"
      if [[ -L $target || $(git hash-object --no-filters -- "$backup") != "$current_hash" ]] || ! cmp -s -- "$backup" "$target"; then
        echo "AGENTS.md изменился во время проверки; обновление остановлено." >&2
        exit 1
      fi
      mv -T -- "$tmp" "$target"
      echo "Business Studio: инструкции обновлены до v0.6. Резервная копия: $backup"
    fi
  else
    ln -T -- "$tmp" "$target"
    echo "Business Studio: общие инструкции Codex установлены."
  fi
}

# Runs as developer. A clean repeat verifies the tree without network access.
skill_hash() (
  set -eo pipefail
  cd "$1"
  [[ -z $(find . ! -type f ! -type d -print -quit) ]] || exit 1
  find . -name __pycache__ -prune -o -type f -print0 | LC_ALL=C sort -z |
    xargs -0 -r sha256sum | sha256sum | cut -d' ' -f1
)

install_skill() (
  set -euo pipefail
  umask 077
  rev=5ed4b7989bd9c4ba803b0f3e6d69064ffc0826bb
  expected=f9ffa608917ca91cc6d74cd984dfe6892386938dd175f33f490be109c822b3c5
  parent="$HOME/.agents/skills"
  target="$parent/autopilot"
  for dir in "$HOME/.agents" "$parent"; do
    [[ ! -L $dir ]] || exit 1
    mkdir -p -- "$dir"
    [[ -d $dir && -O $dir ]] || exit 1
  done
  if [[ -e $target || -L $target ]]; then
    [[ ! -L $target && -d $target && -O $target && $(skill_hash "$target") == "$expected" ]] ||
      { echo "Неизвестный Autopilot. Существующий навык не изменён." >&2; exit 1; }
    echo "Autopilot 2.2.3 с патчем уже установлен."
    exit 0
  fi
  tmp=$(mktemp -d "$HOME/.agents/.studio-skill.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  cat > "$tmp/activation.patch"
  git init -q "$tmp/repo"
  GIT_TERMINAL_PROMPT=0 git -C "$tmp/repo" fetch -q --depth=1 https://github.com/nick-vels/skills.git "$rev"
  [[ $(git -C "$tmp/repo" rev-parse "$rev:skills/autopilot") == a3d95b0f416446610720f649f9542ef2088a216a ]]
  [[ $(git -C "$tmp/repo" rev-parse "$rev:LICENSE") == 458ef26fd8944d6b4c0bb19ea374e5eb858f12ac ]]
  mkdir "$tmp/skill"
  git -C "$tmp/repo" archive "$rev:skills/autopilot" | tar -x --exclude='*/__pycache__' -C "$tmp/skill"
  (cd "$tmp/skill" && git apply --check "$tmp/activation.patch" && git apply "$tmp/activation.patch")
  [[ $(skill_hash "$tmp/skill") == "$expected" ]] || { echo "Ошибка проверки патча Autopilot." >&2; exit 1; }
  mv -nT -- "$tmp/skill" "$target"
  [[ ! -e $tmp/skill ]]
  echo "Autopilot 2.2.3 установлен, патч активации проверен."
)

# Preserve the upstream copyright and license in the installed distribution.
install_license() (
  set -euo pipefail
  umask 077
  dir="$HOME/.agents"
  [[ -d $dir && ! -L $dir && -O $dir ]]
  target="$dir/autopilot.LICENSE"
  tmp=$(mktemp "$dir/.autopilot-license.XXXXXXXX")
  trap 'rm -f -- "$tmp"' EXIT
  cat > "$tmp"
  [[ $(git hash-object --no-filters -- "$tmp") == 458ef26fd8944d6b4c0bb19ea374e5eb858f12ac ]]
  if [[ -e $target || -L $target ]]; then
    [[ -f $target && ! -L $target && -O $target ]] && cmp -s -- "$tmp" "$target" ||
      { echo "Неизвестный файл лицензии Autopilot; не изменён." >&2; exit 1; }
  else
    ln -T -- "$tmp" "$target"
  fi
  echo "Autopilot: лицензия MIT сохранена."
)

# Source only the unprivileged functions in the isolated regression test.
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then return 0; fi
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 0 ]] || die 'Запустите от root без аргументов.'
[[ -f /var/lib/business-studio/developer-created && $(id -u developer) != 0 && $(id -Gn developer) == developer ]] || die 'Сначала настройте developer.'
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
[[ -s $base/methodology/AGENTS.md && -s $base/methodology/autopilot.patch && -s $base/methodology/autopilot.LICENSE ]] || die 'Неполный комплект методологии.'
cd /
dev=(runuser -u developer -- env -i HOME=/home/developer PATH=/usr/bin:/bin LANG=C.UTF-8 bash -euc)
"${dev[@]}" "$(declare -f install_rules); install_rules" < "$base/methodology/AGENTS.md"
"${dev[@]}" "$(declare -f skill_hash install_skill); install_skill" < "$base/methodology/autopilot.patch"
"${dev[@]}" "$(declare -f install_license); install_license" < "$base/methodology/autopilot.LICENSE"
printf '%s\n' 'Проверьте применение в новой сессии HAPI. Службы не перезапускались.'
