#!/usr/bin/env bash
# Phase 1: update the provider's Ubuntu image without changing network or SSH policy.
set -Eeuo pipefail
umask 077
trap 'printf "Ошибка системного этапа (строка %s). Не удаляйте lock-файлы APT; устраните причину и повторите запуск.\n" "$LINENO" >&2' ERR
die() { printf '%s\n' "$*" >&2; exit 1; }

mode=${1:---check}
[[ $# -le 1 ]] || die 'Использование: bash scripts/system.sh --check|--apply'
case "$mode" in
  --check|--apply) ;;
  *) die 'Использование: bash scripts/system.sh --check|--apply' ;;
esac
[[ $EUID -eq 0 ]] || die 'Системный этап выполняется от root.'
[[ -r /etc/os-release ]] || die 'Не удалось определить ОС.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Поддерживается Ubuntu 24.04 LTS x86-64.'
command -v apt-get >/dev/null || die 'APT недоступен.'
command -v dpkg >/dev/null || die 'dpkg недоступен.'
avail_kib=$(df -Pk / | awk 'NR==2 {print $4}')
[[ $avail_kib =~ ^[0-9]+$ && $avail_kib -ge 5242880 ]] || die 'Нужно не менее 5 ГиБ свободного места на /.'
printf 'ОС: %s\nЯдро: %s\n' "$PRETTY_NAME" "$(uname -r)"
df -h /
free -h
printf '\nСлужбы с ошибками (информационно):\n'
systemctl --failed --no-pager
if systemctl is-active --quiet systemd-networkd && systemctl is-failed --quiet networking; then
  if [[ ${BUSINESS_STUDIO_MANAGED:-0} == 1 ]]; then
    printf '%s\n' 'Предупреждение: обнаружена ошибка сетевой службы. Перед перезагрузкой убедитесь, что аварийная консоль провайдера доступна.' >&2
  else
    printf '%s\n' 'ВНИМАНИЕ: networkd активен, networking.service в ошибке. Конфигурация сети не изменяется. Проверьте доступ к консоли провайдера перед обновлением и перезагрузкой.' >&2
  fi
fi
printf '\nПакеты с hold:\n'
apt-mark showhold
if [[ $mode == --check ]]; then
  printf '\nПроверка без изменений завершена. Для обновления: bash setup.sh --system-apply\n'
  exit 0
fi

# APT/dpkg own locking; never kill competing package managers or delete their locks.
# Keep existing provider configuration when dpkg asks about changed conffiles.
export DEBIAN_FRONTEND=noninteractive
apt=(apt-get -o DPkg::Lock::Timeout=300)
"${apt[@]}" -o APT::Update::Error-Mode=any update
dpkg --audit
audit=$(dpkg --audit)
[[ -z $audit ]] || die 'dpkg обнаружил незавершённые операции; нужна диагностика.'
"${apt[@]}" -s --no-remove dist-upgrade
"${apt[@]}" -y --no-remove -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold dist-upgrade
"${apt[@]}" check
printf '\nСостояние после обновления:\n'
cat /etc/os-release
printf 'Запущенное ядро: %s\n' "$(uname -r)"
dpkg-query -W -f='${Package} ${Version}\n' linux-image-generic 2>/dev/null || true
apt list --upgradable 2>/dev/null
systemctl --failed --no-pager
if [[ -f /run/reboot-required ]]; then
  printf '\nТребуется плановая перезагрузка. Скрипт НЕ перезагружает VPS.\n'
else
  printf '\nМаркер reboot-required отсутствует. Сверьте запущенное и установленное ядра.\n'
fi
printf '%s\n' 'Системный этап завершён. SSH, Netplan, ifupdown, swap, firewall, сторонние компоненты и политики автоматических обновлений намеренно не изменялись.'
