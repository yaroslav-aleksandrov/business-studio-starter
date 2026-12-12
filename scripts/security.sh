#!/usr/bin/env bash
# Stage 2: security baseline for a dedicated Ubuntu 24.04 VPS.
set -Eeuo pipefail
export LC_ALL=C
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
mode=${1:---check}
[[ $# -le 1 ]] || die 'Ожидается один аргумент.'
case "$mode" in --check|--apply-key-verified) ;; *) die 'Допустимы --check и --apply-key-verified.' ;; esac
[[ $EUID -eq 0 ]] || die 'Запустите от root.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
command -v ufw >/dev/null || die 'UFW отсутствует; требуется подготовка системных пакетов.'
command -v unattended-upgrade >/dev/null || die 'unattended-upgrades отсутствует.'
[[ -n ${SSH_CONNECTION:-} ]] || die 'Этот этап предназначен для действующей SSH-сессии root.'
read -r remote_ip remote_port local_ip local_port <<< "$SSH_CONNECTION"
[[ $local_port == 22 ]] || die 'Нестандартный порт SSH: автоматическая настройка остановлена.'
[[ -s /root/.ssh/authorized_keys ]] || die 'Не найден стандартный authorized_keys root; требуется отдельная проверка.'
sshd=/usr/sbin/sshd
"$sshd" -t
context="user=root,host=$remote_ip,addr=$remote_ip,laddr=$local_ip,lport=$local_port"
effective() { "$sshd" -T -C "$context"; }
check_ports() {
  local ports
  ports=$("$sshd" -T | awk '$1=="port"{print $2}')
  [[ $ports == 22 ]] || die 'В конфигурации SSH не только порт 22.'
}
check_ports
printf '=== SSH ===\n'
effective | grep -E '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|authenticationmethods) '
printf '=== UFW ===\n'
ufw status verbose
printf '=== Automatic updates ===\n'
apt-config dump | grep -E 'APT::Periodic|Unattended-Upgrade::Automatic-Reboot' || true
printf '=== Developer ===\n'
id developer 2>/dev/null || printf '%s\n' 'Пользователь пока отсутствует.'
if [[ $mode == --check ]]; then
  printf '%s\n' 'Диагностика завершена. Для применения нужен подтверждённый новый SSH-вход root по ключу и доступ к консоли провайдера.'
  exit 0
fi

# Explicit apply flag acknowledges the independent key login and recovery console.
# Do not replace an unknown existing account or configuration.
state=/var/lib/business-studio
[[ ! -L $state ]] || die 'Неожиданная ссылка в каталоге состояния.'
install -d -o root -g root -m 700 "$state"
marker="$state/developer-created"
if id developer >/dev/null 2>&1; then
  [[ -f $marker && ! -L $marker ]] || die 'developer уже существует и не создан установщиком.'
else
  [[ ! -e /home/developer && ! -L /home/developer ]] || die 'Домашний каталог уже существует.'
  useradd --create-home --user-group --shell /bin/bash developer
  passwd -l developer >/dev/null
  touch "$marker"
fi
[[ $(getent passwd developer | cut -d: -f6,7) == /home/developer:/bin/bash ]] || die 'Неожиданный домашний каталог или оболочка developer.'
[[ $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Неожиданные группы или UID developer.'
[[ -d /home/developer && ! -L /home/developer && $(stat -c %u /home/developer) == "$(id -u developer)" ]] || die 'Неожиданный владелец домашнего каталога.'
if command -v sudo >/dev/null; then
  # Listing another user's privileges may return 0 even for an explicit denial.
  # Accept only an unambiguous denial, not an arbitrary nonzero exit.
  visudo -c >/dev/null || die 'Ошибка проверки sudoers.'
  sudo_rc=0
  sudo_check=$(sudo -n -l -U developer 2>&1) || sudo_rc=$?
  printf 'sudo list (exit=%s):\n%s\n' "$sudo_rc" "$sudo_check"
  if [[ $sudo_rc != 0 && $sudo_rc != 1 ]] || ! grep -Eq '^User developer is not allowed to run sudo on [^[:space:]]+\.?
fi
chmod 700 /home/developer
runuser -u developer -- mkdir -p -m 700 /home/developer/projects
[[ -d /home/developer/projects && ! -L /home/developer/projects && $(stat -c %u /home/developer/projects) == "$(id -u developer)" ]] || die 'Неверный рабочий каталог developer.'
runuser -u developer -- test -w /home/developer/projects

# Never reset existing firewall rules. Open the confirmed SSH port before enabling.
# Intended for a clean, dedicated VPS, not for migration of a custom firewall.
ufw allow 22/tcp
ufw default deny incoming
ufw default allow outgoing
if ! ufw status | grep -qx 'Status: active'; then
  ufw --force enable
fi
ufw status verbose

# Write only our own drop-in. First-match semantics and Match rules may override it;
# verify the effective policy before reload, and remove our new file on failure.
dir=/etc/ssh/sshd_config.d
ssh_file="$dir/00-business-studio.conf"
apt_file=/etc/apt/apt.conf.d/99-business-studio
[[ -d $dir && ! -L $dir ]] || die 'Неожиданный каталог SSH.'
tmp=$(mktemp -d)
new_ssh=0
ssh_verified=0
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ $new_ssh == 1 && $ssh_verified == 0 ]]; then
    rm -f -- "$ssh_file"
    if "$sshd" -t && systemctl is-active --quiet ssh.service; then
      systemctl reload ssh.service || true
    fi
    printf '%s\n' 'Новый SSH drop-in удалён после ошибки; прочие этапы не откатываются автоматически.' >&2
  fi
  rm -rf -- "$tmp"
  exit "$rc"
}
trap cleanup EXIT
cat > "$tmp/ssh" <<'EOF'
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
AuthenticationMethods publickey
EOF
cat > "$tmp/apt" <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Automatic-Reboot "false";
EOF
for f in "$ssh_file" "$apt_file"; do
  [[ ! -L $f ]] || die 'Неожиданная символическая ссылка конфигурации.'
done
if [[ -e $ssh_file ]]; then
  cmp -s "$tmp/ssh" "$ssh_file" || die 'SSH drop-in уже существует с другим содержимым.'
else
  new_ssh=1
  install -o root -g root -m 644 "$tmp/ssh" "$ssh_file"
fi
"$sshd" -t
for cfg in "$("$sshd" -T)" "$(effective)"; do
  for setting in 'pubkeyauthentication yes' 'passwordauthentication no' 'kbdinteractiveauthentication no' 'authenticationmethods publickey'; do
    grep -qx "$setting" <<< "$cfg" || die "Не действует политика SSH: $setting"
  done
  grep -Eq '^permitrootlogin (without-password|prohibit-password)$' <<< "$cfg" || die 'Не действует политика root SSH.'
done
if systemctl is-active --quiet ssh.service; then
  systemctl reload ssh.service
elif ! systemctl is-active --quiet ssh.socket; then
  die 'Не обнаружена активная служба или сокет SSH.'
fi
ssh_verified=1
printf '%s\n' 'SSH: конфигурация проверена и применена. Не закрывайте текущий сеанс до успешного нового входа.'
if [[ -e $apt_file ]]; then
  cmp -s "$tmp/apt" "$apt_file" || die 'Файл политики APT существует с другим содержимым.'
else
  install -o root -g root -m 644 "$tmp/apt" "$apt_file"
fi
systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
apt-config dump | grep -E 'APT::Periodic|Unattended-Upgrade::Automatic-Reboot'
[[ $(apt-config shell REBOOT Unattended-Upgrade::Automatic-Reboot) == "REBOOT='false'" ]] || die 'Политика автоматической перезагрузки переопределена.'
printf '=== Final check ===\n'
effective | grep -E '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|authenticationmethods) '
ufw status verbose
id developer
stat -c '%U:%G %a %n' /home/developer /home/developer/projects
printf '%s\n' 'Этап применён. Проверьте новый независимый вход по ключу. HAPI и другие прикладные компоненты ещё не установлены.'
 <<< "$sudo_check" || [[ $sudo_check == ** ]]; then
    die 'Отсутствие разрешений sudo не подтверждено; проверьте вывод выше. Политика sudo не изменяется.'
  fi\n'* ]]; then
    die 'Отсутствие разрешений sudo не подтверждено; проверьте вывод выше. Политика sudo не изменяется.'
  fi
fi
chmod 700 /home/developer
runuser -u developer -- mkdir -p -m 700 /home/developer/projects
[[ -d /home/developer/projects && ! -L /home/developer/projects && $(stat -c %u /home/developer/projects) == "$(id -u developer)" ]] || die 'Неверный рабочий каталог developer.'
runuser -u developer -- test -w /home/developer/projects

# Never reset existing firewall rules. Open the confirmed SSH port before enabling.
# Intended for a clean, dedicated VPS, not for migration of a custom firewall.
ufw allow 22/tcp
ufw default deny incoming
ufw default allow outgoing
if ! ufw status | grep -qx 'Status: active'; then
  ufw --force enable
fi
ufw status verbose

# Write only our own drop-in. First-match semantics and Match rules may override it;
# verify the effective policy before reload, and remove our new file on failure.
dir=/etc/ssh/sshd_config.d
ssh_file="$dir/00-business-studio.conf"
apt_file=/etc/apt/apt.conf.d/99-business-studio
[[ -d $dir && ! -L $dir ]] || die 'Неожиданный каталог SSH.'
tmp=$(mktemp -d)
new_ssh=0
ssh_verified=0
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ $new_ssh == 1 && $ssh_verified == 0 ]]; then
    rm -f -- "$ssh_file"
    if "$sshd" -t && systemctl is-active --quiet ssh.service; then
      systemctl reload ssh.service || true
    fi
    printf '%s\n' 'Новый SSH drop-in удалён после ошибки; прочие этапы не откатываются автоматически.' >&2
  fi
  rm -rf -- "$tmp"
  exit "$rc"
}
trap cleanup EXIT
cat > "$tmp/ssh" <<'EOF'
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
AuthenticationMethods publickey
EOF
cat > "$tmp/apt" <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Automatic-Reboot "false";
EOF
for f in "$ssh_file" "$apt_file"; do
  [[ ! -L $f ]] || die 'Неожиданная символическая ссылка конфигурации.'
done
if [[ -e $ssh_file ]]; then
  cmp -s "$tmp/ssh" "$ssh_file" || die 'SSH drop-in уже существует с другим содержимым.'
else
  new_ssh=1
  install -o root -g root -m 644 "$tmp/ssh" "$ssh_file"
fi
"$sshd" -t
for cfg in "$("$sshd" -T)" "$(effective)"; do
  for setting in 'pubkeyauthentication yes' 'passwordauthentication no' 'kbdinteractiveauthentication no' 'authenticationmethods publickey'; do
    grep -qx "$setting" <<< "$cfg" || die "Не действует политика SSH: $setting"
  done
  grep -Eq '^permitrootlogin (without-password|prohibit-password)$' <<< "$cfg" || die 'Не действует политика root SSH.'
done
if systemctl is-active --quiet ssh.service; then
  systemctl reload ssh.service
elif ! systemctl is-active --quiet ssh.socket; then
  die 'Не обнаружена активная служба или сокет SSH.'
fi
ssh_verified=1
printf '%s\n' 'SSH: конфигурация проверена и применена. Не закрывайте текущий сеанс до успешного нового входа.'
if [[ -e $apt_file ]]; then
  cmp -s "$tmp/apt" "$apt_file" || die 'Файл политики APT существует с другим содержимым.'
else
  install -o root -g root -m 644 "$tmp/apt" "$apt_file"
fi
systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
apt-config dump | grep -E 'APT::Periodic|Unattended-Upgrade::Automatic-Reboot'
[[ $(apt-config shell REBOOT Unattended-Upgrade::Automatic-Reboot) == "REBOOT='false'" ]] || die 'Политика автоматической перезагрузки переопределена.'
printf '=== Final check ===\n'
effective | grep -E '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|authenticationmethods) '
ufw status verbose
id developer
stat -c '%U:%G %a %n' /home/developer /home/developer/projects
printf '%s\n' 'Этап применён. Проверьте новый независимый вход по ключу. HAPI и другие прикладные компоненты ещё не установлены.'
