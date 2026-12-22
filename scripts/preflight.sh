#!/usr/bin/env bash
# Informational network and sizing checks, no credentials or external callbacks.
set -Eeuo pipefail
compact=${BUSINESS_STUDIO_MANAGED:-0}
if [[ $compact != 1 ]]; then printf '\n=== Предварительная проверка VPS ===\n'; fi
ram=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
cpu=$(nproc)
disk=$(df -Pk / | awk 'NR==2 {print $4}')
if [[ $compact != 1 ]]; then printf 'Оперативная память: %s МиБ; CPU: %s; свободно: %s ГиБ\n' "$((ram/1024))" "$cpu" "$((disk/1048576))"; fi
if ((ram < 7*1024*1024 || cpu < 2 || disk < 40*1024*1024)); then
  printf '%s\n' 'Рекомендуем 2–4 ядра, 8 ГБ RAM и диск 60 ГБ. На меньшем сервере возможны ограничения; это предупреждение, не запрет.'
fi
if ! command -v curl >/dev/null; then
  echo 'curl пока не установлен; проверка сети продолжится на этапах установки.'
  exit 0
fi
unreachable=()
probe() {
  local name=$1 url=$2 status
  # TLS validation is mandatory; 401/403/405 are reachability only.
  if status=$(curl --noproxy '*' -sS --proto '=https' --connect-timeout 4 --max-time 8 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null) && [[ $status =~ ^[1-5][0-9]{2}$ ]]; then
    if [[ $compact != 1 ]]; then printf '%s: HTTPS доступен (HTTP %s)\n' "$name" "$status"; fi
  else
    unreachable+=("$name")
    if [[ $compact != 1 ]]; then printf '%s: предупреждение — HTTPS не подтверждён; проверим на соответствующем этапе.\n' "$name"; fi
  fi
}
probe GitHub https://github.com/
probe 'GitHub API' https://api.github.com/
probe 'OpenAI auth' https://auth.openai.com/codex/device
probe Node.js https://nodejs.org/
probe npm https://registry.npmjs.org/
probe Docker https://download.docker.com/linux/ubuntu/gpg
probe 'GitHub CLI' https://cli.github.com/packages/githubcli-archive-keyring.gpg
probe Caddy https://dl.cloudsmith.io/public/caddy/stable/gpg.key
probe ACME https://acme-v02.api.letsencrypt.org/directory
if [[ $compact == 1 ]]; then
  if (( ${#unreachable[@]} > 0 )); then
    printf 'Предупреждение: связь с некоторыми сервисами пока не подтверждена (%s). Повторим проверку во время установки.\n' "${unreachable[*]}"
  fi
else
  printf '%s\n' 'Доступность HTTPS не подтверждает полномочия аккаунтов, внешнюю доступность 80/443 или выдачу сертификата. Эти проверки выполняются позже.'
fi
