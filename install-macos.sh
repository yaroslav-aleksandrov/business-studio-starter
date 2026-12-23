#!/usr/bin/env bash
# Run in Terminal on the owner's Mac. No local admin access required.
set -Eeuo pipefail
umask 077
mode=install
case "${1:-}" in '') ;; --change-address) mode=change ;; *) echo 'Неизвестный параметр.'; exit 1 ;; esac
[[ $# -le 1 ]] || exit 1
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ -t 0 && -t 1 ]] || die 'Запустите в обычном приложении Терминал.'
for cmd in ssh ssh-keygen nc; do command -v "$cmd" >/dev/null || die "Не найдена стандартная команда $cmd."; done
if [[ $mode == change ]]; then
  printf '%s\n' 'Business Studio — смена адреса завершённой RC1 или RC2. Не переустанавливаем платформу.'
else
  printf '%s\n' 'Business Studio — установка на новый VPS Ubuntu 24.04. Не используйте рабочий сервер.'
fi
server_file="$HOME/business-studio-server.txt"
last_ip=""
if [[ -f $server_file && ! -L $server_file ]]; then
  IFS= read -r last_ip < "$server_file" || true
  [[ $last_ip =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || last_ip=""
fi
if [[ -n $last_ip ]]; then
  read -rp "IP или домен VPS [$last_ip]: " ip
  ip=${ip:-$last_ip}
else
  read -rp 'IP или домен вашего VPS: ' ip
fi
requested=$(printf '%s' "$ip" | tr '[:upper:]' '[:lower:]')
valid_ipv4() {
  [[ $1 =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || return 1
  local a b c d part
  IFS=. read -r a b c d <<< "$1"
  for part in "$a" "$b" "$c" "$d"; do (( part <= 255 )) || return 1; done
}
valid_domain() {
  [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$ && ${#1} -le 253 && ! $1 =~ ^[0-9.]+$ ]] || return 1
  local label
  local -a labels
  IFS=. read -ra labels <<< "$1"
  [[ $1 != *. ]] || return 1
  for label in "${labels[@]}"; do [[ $label =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || return 1; done
}
resolve_one() {
  local host=$1 result
  command -v dig >/dev/null || return 1
  result=$(dig +time=3 +tries=1 +short "$host" A | awk '/^[0-9]+(\.[0-9]+){3}$/' | sort -u)
  valid_ipv4 "$result" || return 1
  printf '%s\n' "$result"
}
if valid_ipv4 "$requested"; then
  ip=$requested
elif valid_domain "$requested"; then
  ip=$(resolve_one "$requested") || die 'DNS должен иметь одну запись A. Настройте её или запустите установку по IP.'
  printf 'DNS %s → %s. Проверьте, что это IP вашего VPS.\n' "$requested" "$ip"
else
  die 'Введите IPv4 или доменное имя без https://, порта и пути.'
fi
IFS=. read -r a b c d <<< "$ip"
for part in "$a" "$b" "$c" "$d"; do (( part <= 255 )) || die 'Некорректный IPv4.'; done
if [[ $mode == change ]]; then
  read -rp 'Это ваш сервер с завершённой RC1/RC2, есть доступ к аварийной консоли? 1 — да, 0 — нет: ' reply
else
  read -rp 'Это ваш новый сервер (или продолжение этой установки), есть доступ к аварийной консоли? 1 — да, 0 — нет: ' reply
fi
[[ $reply == 1 ]] || die 'Установка остановлена.'
[[ ! -L $HOME/.ssh ]] || die 'Нестандартный каталог SSH; используйте ручную инструкцию.'
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
key="$HOME/.ssh/business-studio-$ip-ed25519"
new=0
if [[ ! -e $key && ! -L $key && ! -e $key.pub && ! -L $key.pub ]]; then
  printf '%s\n' 'На личном защищённом компьютере дополнительный пароль ключа необязателен. При риске чужого доступа защитите ключ парольной фразой.'
  read -rp 'Enter — без дополнительного пароля; 1 — защитить ключ: ' protect
  case "$protect" in
    '') ssh-keygen -q -t ed25519 -a 64 -f "$key" -C business-studio -N '' ;;
    1) ssh-keygen -q -t ed25519 -a 64 -f "$key" -C business-studio ;;
    *) die 'Выбор не распознан. Ключ не создан.' ;;
  esac
  new=1
fi
[[ -f $key && ! -L $key && -f $key.pub && ! -L $key.pub ]] || die 'Ключ неполный или нестандартный; не перезаписываем.'
chmod 600 "$key"
read -r kind body rest < "$key.pub"
[[ $kind == ssh-ed25519 && $body =~ ^[A-Za-z0-9+/=]+$ ]] || die 'Некорректный публичный ключ.'
pub="ssh-ed25519 $body business-studio"
common_base=(-F none -p 22 -o ForwardAgent=no -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
# A confirmed replacement is pinned separately for this installer/IP. Do not
# delete the user's existing known_hosts entries or trust a keyscan by itself.
host_pin="$HOME/.ssh/business-studio-$ip-hostkey"
host_opts=(-o UpdateHostKeys=no)
host_policy=ask
use_host_pin() {
  [[ -f $host_pin && ! -L $host_pin && -O $host_pin ]] || die 'Нестандартный файл ключа сервера; остановка.'
  host_opts=(-o "UserKnownHostsFile=~/.ssh/business-studio-$ip-hostkey" -o GlobalKnownHostsFile=none -o HostKeyAlgorithms=ssh-ed25519 -o UpdateHostKeys=no)
  host_policy=yes
}
if [[ -e $host_pin || -L $host_pin ]]; then use_host_pin; fi
recover_host_key() (
  # No secrets are sent to the unverified host. The owner must obtain the
  # expected fingerprint independently, from the authenticated VPS console.
  printf '%s\n' 'Ключ SSH-сервера изменился. Такое бывает после переустановки Ubuntu.' \
    'Если вы не переустанавливали сервер и не согласовывали замену ключа, остановитесь и обратитесь к провайдеру.' \
    "Если замена ожидаема, откройте аварийную консоль VPS $ip в панели провайдера и выполните:" \
    "ssh-keygen -E sha256 -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print \$2}'"
  read -rp 'Вставьте полученный в консоли отпечаток SHA256 (Enter — остановить): ' expected
  [[ $expected =~ ^SHA256:[A-Za-z0-9+/]{43}$ ]] || die 'Проверка не подтверждена. Ключ сервера не изменён.'
  command -v ssh-keyscan >/dev/null || die 'Не найден ssh-keyscan; используйте справку SSH.'
  local scanned keyline fingerprint tmp
  scanned=$(ssh-keyscan -T 5 -p 22 -t ed25519 "$ip" 2>/dev/null) || die 'Не удалось получить ключ сервера; проверьте доступность VPS.'
  # Accept exactly one key for this exact address and algorithm.
  [[ $scanned != *$'\n'* && $scanned == "$ip ssh-ed25519 "* ]] || die 'Не удалось однозначно определить ключ сервера.'
  keyline=${scanned#"$ip ssh-ed25519 "}
  [[ $keyline =~ ^[A-Za-z0-9+/=]+$ ]] || die 'Некорректный ключ сервера.'
  tmp=$(mktemp "$HOME/.ssh/.studio-hostkey.XXXXXXXX") || die 'Не удалось создать временный файл ключа.'
  trap 'rm -f -- "$tmp"' EXIT
  printf '%s ssh-ed25519 %s\n' "$ip" "$keyline" > "$tmp" || die 'Не удалось записать временный файл ключа.'
  fingerprint=$(ssh-keygen -E sha256 -lf "$tmp" | awk 'NR==1 {print $2}') || die 'Не удалось вычислить отпечаток ключа.'
  [[ $fingerprint == "$expected" ]] || die 'Отпечаток не совпал. Подключение остановлено; проверьте адрес и консоль провайдера. Старый ключ сохранён.'
  [[ ! -L $host_pin && ( ! -e $host_pin || ( -f $host_pin && -O $host_pin ) ) ]] || die 'Нестандартный файл ключа сервера; остановка.'
  mv -f -- "$tmp" "$host_pin" || die 'Не удалось сохранить проверенный ключ.'
  printf '%s\n' 'Отпечаток совпал. Новый проверенный ключ сохранён для Business Studio; продолжаем установку.'
)
# A non-authenticating probe distinguishes host-key rejection from an ordinary
# authentication failure. Never prompt for credentials during this probe.
host_key_probe() {
  LC_ALL=C ssh "${common_base[@]}" "${host_opts[@]}" -o StrictHostKeyChecking=yes -o BatchMode=yes -o PreferredAuthentications=none -o PubkeyAuthentication=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o GSSAPIAuthentication=no -o HostbasedAuthentication=no -o UpdateHostKeys=no -T "root@$ip" exit 2>&1
}
probe=$(host_key_probe) || true
if [[ $probe == *'REVOKED HOST KEY DETECTED'* ]]; then
  die 'Ключ сервера отозван. Не продолжайте подключение; обратитесь к провайдеру.'
elif [[ $probe == *'REMOTE HOST IDENTIFICATION HAS CHANGED'* ]]; then
  recover_host_key || exit 1
  use_host_pin
fi
common=("${common_base[@]}" "${host_opts[@]}" -o "StrictHostKeyChecking=$host_policy")
keyopts=(-i "$key" -o IdentitiesOnly=yes -o PreferredAuthentications=publickey -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no)
keyssh() { ssh "${common[@]}" "${keyopts[@]}" "$@"; }
# After a failed credential attempt, require a new strict, credential-free
# probe before trying another credential.
confirm_trusted_host() {
  local probe
  probe=$(host_key_probe) || true
  if [[ $probe == *'REMOTE HOST IDENTIFICATION HAS CHANGED'* || $probe == *'REVOKED HOST KEY DETECTED'* || $probe == *'Host key verification failed'* || $probe != *'Permission denied'* ]]; then
    die 'Не удалось подтвердить безопасное подключение. Проверьте адрес, доступность и отпечаток сервера; затем повторите запуск. Установка защиты не начата.'
  fi
  common=("${common_base[@]}" "${host_opts[@]}" -o StrictHostKeyChecking=yes)
}
connected=0
if [[ $new == 0 ]]; then
  printf '%s\n' 'Проверяем существующий ключ. Если ранее установили пароль для ключа, введите его при запросе.'
  if keyssh -T "root@$ip" 'id -u | grep -qx 0'; then connected=1; fi
  if [[ $connected == 0 && $mode != change ]]; then confirm_trusted_host; fi
fi
# Keep the explicit maintenance choice; new installs try the password first.
manual=0
if [[ $mode == change && $connected == 0 ]]; then
  read -rp '1 — добавить ключ вручную; 2 — подключиться по паролю root; 0 — остановить: ' reply
  case "$reply" in
    1) manual=1 ;;
    2) ;;
    *) die 'Операция остановлена.' ;;
  esac
fi
while [[ $connected == 0 ]]; do
  if [[ $manual == 0 ]]; then
    printf '%s\n' 'Подключаемся к серверу. При первом входе сверьте отпечаток по аварийной консоли провайдера и подтвердите только свой сервер.' \
      'Введите первоначальный пароль root от провайдера (символы не отображаются). Если пароля нет, нажмите Enter при запросе пароля.'
    remote="set -eu; umask 077; id -u | grep -qx 0; test ! -L /root/.ssh; test ! -L /root/.ssh/authorized_keys; install -d -m 700 /root/.ssh; touch /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys; chown root:root /root/.ssh /root/.ssh/authorized_keys; grep -Fxq '$pub' /root/.ssh/authorized_keys || printf '\n%s\n' '$pub' >> /root/.ssh/authorized_keys"
    if ssh "${common[@]}" -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive -o NumberOfPasswordPrompts=1 -tt "root@$ip" "$remote"; then
      common=("${common_base[@]}" "${host_opts[@]}" -o StrictHostKeyChecking=yes)
      if keyssh -T "root@$ip" 'id -u | grep -qx 0'; then connected=1; break; fi
    fi
    # Only fall back on a reachable, already trusted host. No credentials
    # are offered by this strict probe.
    confirm_trusted_host
    printf '%s\n' 'Не удалось подключиться автоматически.'
    read -rp 'Enter — повторить ввод пароля; 1 — добавить ключ вручную; 0 — остановить: ' reply || die 'Установка остановлена.'
    case "$reply" in
      '') continue ;;
      1) manual=1 ;;
      *) die 'Установка остановлена.' ;;
    esac
  fi
  printf '%s\n' 'Публичный ключ для панели провайдера:' "$pub"
  if command -v pbcopy >/dev/null && printf '%s\n' "$pub" | pbcopy; then echo 'Ключ скопирован.'; fi
  read -rp 'Добавьте ключ для root именно на этот VPS, затем нажмите Enter: ' unused
  keyssh -T "root@$ip" 'id -u | grep -qx 0' || die 'Вход по ключу не подтверждён. Установка защиты не начата.'
  connected=1
done
remote='bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEJvb3RzdHJhcCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzIChVVEYtOCkuCiMgVXNpbmcgYSBzY3JpcHQgZmlsZSBkZXNjcmlwdG9yIHByZXNlcnZlcyB0aGUgaW50ZXJhY3RpdmUgU1NIIGlucHV0LgpzZXQgLUVldW8gcGlwZWZhaWwKdW1hc2sgMDc3CmV4cG9ydCBERUJJQU5fRlJPTlRFTkQ9bm9uaW50ZXJhY3RpdmUKW1sgJEVVSUQgPT0gMCAmJiAtdCAwICYmIC10IDEgXV0gfHwgeyBlY2hvICdJbnRlcmFjdGl2ZSByb290IFNTSCByZXF1aXJlZC4nOyBleGl0IDE7IH0KW1sgISAtTCAvcnVuL2xvY2svYnVzaW5lc3Mtc3R1ZGlvLXJjMi1ib290c3RyYXAubG9jayBdXQpleGVjIDc+L3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sKZmxvY2sgLXcgMTIwIDcKY2QgL3Jvb3QKbW9kZT0kezI6LWluc3RhbGx9CmNhc2UgIiRtb2RlIiBpbiBpbnN0YWxsfGNoYW5nZSkgOzsgKikgZXhpdCAxIDs7IGVzYWMKIyBPbmx5IGFsbG93IHRoZSBrbm93biBjbGVhbiBvcmlnaW5hbCBjaGVja291dCBhbmQgYSBwcml2YXRlIGNvbXBsZXRlZCBtYXJrZXIuCmNvbXBsZXRlZF9pbnN0YWxsKCkgewogIGxvY2FsIHN0YXRlPSQxCiAgW1sgLWQgJHN0YXRlICYmICEgLUwgJHN0YXRlICYmICQoc3RhdCAtYyAnJXU6JWEnICIkc3RhdGUiKSA9PSAwOjcwMCAmJgogICAgIC1mICRzdGF0ZS9pbnN0YWxsLXByb2dyZXNzICYmICEgLUwgJHN0YXRlL2luc3RhbGwtcHJvZ3Jlc3MgJiYKICAgICAkKHN0YXQgLWMgJyV1OiVhJyAiJHN0YXRlL2luc3RhbGwtcHJvZ3Jlc3MiKSA9PSAwOjYwMCAmJgogICAgICQoY2F0ICIkc3RhdGUvaW5zdGFsbC1wcm9ncmVzcyIpID09IGNvbXBsZXRlICYmCiAgICAgLWYgJHN0YXRlL2h0dHBzLW9yaWdpbiAmJiAhIC1MICRzdGF0ZS9odHRwcy1vcmlnaW4gJiYKICAgICAkKHN0YXQgLWMgJyV1OiVhJyAiJHN0YXRlL2h0dHBzLW9yaWdpbiIpID09IDA6NjAwIF1dCn0KY2hlY2tlZF9icmFuY2goKSB7CiAgbG9jYWwgcGF0aD0kMQogIFtbIC1kICRwYXRoICYmICEgLUwgJHBhdGggJiYgLU8gJHBhdGggJiYgLWQgJHBhdGgvLmdpdCAmJiAhIC1MICRwYXRoLy5naXQgXV0gfHwgcmV0dXJuIDEKICBbWyAkKGdpdCAtQyAiJHBhdGgiIGNvbmZpZyAtLWdldCByZW1vdGUub3JpZ2luLnVybCkgPT0gaHR0cHM6Ly9naXRodWIuY29tL3lhcm9zbGF2LWFsZWtzYW5kcm92L2J1c2luZXNzLXN0dWRpby1zdGFydGVyLmdpdCAmJgogICAgIC16ICQoZ2l0IC1DICIkcGF0aCIgc3RhdHVzIC0tcG9yY2VsYWluKSBdXSB8fCByZXR1cm4gMQogIGdpdCAtQyAiJHBhdGgiIHN5bWJvbGljLXJlZiAtLXNob3J0IEhFQUQKfQpjaG9vc2VfY2hlY2tvdXQoKSB7CiAgbG9jYWwgcm9vdD0kMSBzdGF0ZT0kMiBtb2RlPSQzIHByaW1hcnk9IiQxL2J1c2luZXNzLXN0dWRpby1zdGFydGVyIiBjdXJyZW50CiAgaWYgW1sgJG1vZGUgPT0gY2hhbmdlIF1dOyB0aGVuCiAgICBjb21wbGV0ZWRfaW5zdGFsbCAiJHN0YXRlIiB8fCB7IGVjaG8gJ0FkZHJlc3MgY2hhbmdlIHJlcXVpcmVzIGEgY29tcGxldGVkIHN0YW5kYXJkIFJDMSBvciBSQzIgaW5zdGFsbGF0aW9uLicgPiYyOyByZXR1cm4gMTsgfQogIGZpCiAgaWYgW1sgISAtZSAkcHJpbWFyeSAmJiAhIC1MICRwcmltYXJ5IF1dOyB0aGVuCiAgICBbWyAkbW9kZSA9PSBpbnN0YWxsIF1dIHx8IHJldHVybiAxCiAgICBwcmludGYgJyVzXG4nICIkcHJpbWFyeSIKICAgIHJldHVybgogIGZpCiAgY3VycmVudD0kKGNoZWNrZWRfYnJhbmNoICIkcHJpbWFyeSIpIHx8IHsgZWNobyAnT3JpZ2luYWwgaW5zdGFsbGVyIGNoZWNrb3V0IGlzIG5vdCBjbGVhbiBvciB0cnVzdGVkLicgPiYyOyByZXR1cm4gMTsgfQogIGNhc2UgIiRjdXJyZW50OiRtb2RlIiBpbgogICAgcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyOmluc3RhbGx8cmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyOmNoYW5nZSkKICAgICAgcHJpbnRmICclc1xuJyAiJHByaW1hcnkiIDs7CiAgICByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzE6Y2hhbmdlKQogICAgICBwcmludGYgJyVzXG4nICIkcm9vdC9idXNpbmVzcy1zdHVkaW8tbWFpbnRlbmFuY2UtcmMyIiA7OwogICAgKikgZWNobyAnRXhpc3RpbmcgaW5zdGFsbGVyIGlzIG5vdCBjb21wYXRpYmxlIHdpdGggdGhpcyBtb2RlLiBObyBhdXRvbWF0aWMgcmVpbnN0YWxsYXRpb24uJyA+JjI7IHJldHVybiAxIDs7CiAgZXNhYwp9CmNoZWNrb3V0PSQoY2hvb3NlX2NoZWNrb3V0IC9yb290IC92YXIvbGliL2J1c2luZXNzLXN0dWRpbyAiJG1vZGUiKSB8fCBleGl0IDEKaWYgW1sgJGNoZWNrb3V0ID09IC9yb290L2J1c2luZXNzLXN0dWRpby1tYWludGVuYW5jZS1yYzIgXV07IHRoZW4KICBlY2hvICdDb21wbGV0ZWQgUkMxOiB1c2luZyBhIHNlcGFyYXRlIFJDMiBtYWludGVuYW5jZSBjaGVja291dC4nCmZpCmlmIFtbIC1lICRjaGVja291dCB8fCAtTCAkY2hlY2tvdXQgXV07IHRoZW4KICBbWyAkKGNoZWNrZWRfYnJhbmNoICIkY2hlY2tvdXQiKSA9PSByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzIgXV0gfHwKICAgIHsgZWNobyAnTWFpbnRlbmFuY2UgY2hlY2tvdXQgaXMgbm90IGNsZWFuIG9yIHRydXN0ZWQuJzsgZXhpdCAxOyB9CmZpCmlmIFtbICRtb2RlID09IGNoYW5nZSBdXTsgdGhlbgogIFtbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1pbnN0YWxsLmxvY2sgXV0KICBpZiAhIGZsb2NrIC1uIC9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrIHRydWU7IHRoZW4KICAgIGlmICEgdG11eCAtUyAvcnVuL2J1c2luZXNzLXN0dWRpby1yYzIvdG11eC5zb2NrIGhhcy1zZXNzaW9uIC10ICc9aW5zdGFsbCcgMj4vZGV2L251bGw7IHRoZW4KICAgICAgZWNobyAnQW5vdGhlciBpbnN0YWxsZXIgaXMgYWN0aXZlLiBGaW5pc2ggaXQgYmVmb3JlIGFkZHJlc3MgY2hhbmdlLicKICAgICAgZXhpdCAxCiAgICBmaQogIGZpCmZpCi4gL2V0Yy9vcy1yZWxlYXNlCltbICRJRCA9PSB1YnVudHUgJiYgJFZFUlNJT05fSUQgPT0gMjQuMDQgJiYgJCh1bmFtZSAtbSkgPT0geDg2XzY0IF1dIHx8CiAgeyBlY2hvICdSZXF1aXJlZDogVWJ1bnR1IDI0LjA0IExUUyB4ODYtNjQuJzsgZXhpdCAxOyB9CltbICQocHMgLXAgMSAtbyBjb21tPSkgPT0gc3lzdGVtZCBdXSB8fCB7IGVjaG8gJ3N5c3RlbWQgaXMgcmVxdWlyZWQuJzsgZXhpdCAxOyB9CmlmIFtbICEgLWUgL3Zhci9saWIvYnVzaW5lc3Mtc3R1ZGlvL2luc3RhbGwtcHJvZ3Jlc3MgXV07IHRoZW4KICBhdmFpbGFibGU9JChkZiAtUGsgLyB8IGF3ayAnTlI9PTIge3ByaW50ICQ0fScpCiAgW1sgJGF2YWlsYWJsZSA9fiBeWzAtOV0rJCAmJiAkYXZhaWxhYmxlIC1nZSA1MjQyODgwIF1dIHx8CiAgICB7IGVjaG8gJ0F0IGxlYXN0IDUgR2lCIGZyZWUgZGlzayBzcGFjZSBpcyByZXF1aXJlZC4nOyBleGl0IDE7IH0KICBwcmludGYgJyVzXG4nICfQn9GA0L7QstC10YDQutCwIFVidW50dSDQuCDRgdCy0L7QsdC+0LTQvdC+0LPQviDQvNC10YHRgtCwINC/0YDQvtC50LTQtdC90LAuJwpmaQojIFRoZSBmaXJzdCBBUFQgdHJhbnNhY3Rpb24gYWxzbyBzdXJ2aXZlcyBsb3NzIG9mIGl0cyBTU0ggY2xpZW50LgpkZXBzX3VuaXQ9YnVzaW5lc3Mtc3R1ZGlvLXJjMi1ib290c3RyYXAtZGVwcy5zZXJ2aWNlCmRlcHNfYnVzeSgpIHsKICBjYXNlICIkKHN5c3RlbWN0bCBzaG93ICIkZGVwc191bml0IiAtcCBBY3RpdmVTdGF0ZSAtLXZhbHVlIDI+L2Rldi9udWxsIHx8IHRydWUpIiBpbgogICAgYWN0aXZlfGFjdGl2YXRpbmd8ZGVhY3RpdmF0aW5nfHJlbG9hZGluZykgcmV0dXJuIDAgOzsKICAgICopIHJldHVybiAxIDs7CiAgZXNhYwp9CmRlcHNfcmVhZHkoKSB7CiAgbG9jYWwgcGFja2FnZQogIGZvciBwYWNrYWdlIGluIGdpdCB0bXV4IHB5dGhvbjM7IGRvCiAgICBjb21tYW5kIC12ICIkcGFja2FnZSIgPi9kZXYvbnVsbCB8fCByZXR1cm4gMQogICAgW1sgJChkcGtnLXF1ZXJ5IC1XIC1mPScke2RiOlN0YXR1cy1TdGF0dXN9JyAiJHBhY2thZ2UiIDI+L2Rldi9udWxsIHx8IHRydWUpID09IGluc3RhbGxlZCBdXSB8fCByZXR1cm4gMQogIGRvbmUKfQppZiBkZXBzX2J1c3k7IHRoZW4KICBlY2hvICfQn9C+0LTQs9C+0YLQvtCy0LrQsCDRgdC10YDQstC10YDQsCDQtdGJ0ZEg0LLRi9C/0L7Qu9C90Y/QtdGC0YHRjy4g0J/QvtC00L7QttC00LjRgtC1LicKICBmb3IgKChpPTA7aTwzMDA7aSsrKSk7IGRvCiAgICBkZXBzX2J1c3kgfHwgYnJlYWsKICAgIHNsZWVwIDIKICBkb25lCiAgaWYgZGVwc19idXN5OyB0aGVuIGV4aXQgNzg7IGZpCmZpCmlmICEgZGVwc19yZWFkeTsgdGhlbgogIGVjaG8gJ9Cf0L7QtNCz0L7RgtCw0LLQu9C40LLQsNC10Lwg0YHQtdGA0LLQtdGALiDQrdGC0L4g0LzQvtC20LXRgiDQt9Cw0L3Rj9GC0Ywg0L3QtdGB0LrQvtC70YzQutC+INC80LjQvdGD0YIuJwogICMgc3lzdGVtZCBvd25zIHRoZSBBUFQgcHJvY2VzcywgZXZlbiBpZiB0aGUgU1NIIGNsaWVudCBvciB0aGlzIHdhaXRlciBkaWVzLgogICMgVGhlIGJvb3RzdHJhcCBmbG9jayBpcyBub3QgaW5oZXJpdGVkIGJ5IHRoZSB0cmFuc2llbnQgc2VydmljZSBvciB3YWl0ZXIuCiAgc3lzdGVtZC1ydW4gLS1xdWlldCAtLXdhaXQgLS1jb2xsZWN0IC0tdW5pdD0iJGRlcHNfdW5pdCIgLS1wcm9wZXJ0eT1UeXBlPWV4ZWMgXAogICAgLS1wcm9wZXJ0eT1LaWxsTW9kZT1jb250cm9sLWdyb3VwIFwKICAgIC9iaW4vYmFzaCAtZXVjICdleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlOyBhcHQtZ2V0IC1vIERQa2c6OkxvY2s6OlRpbWVvdXQ9MzAwIC1vIEFQVDo6VXBkYXRlOjpFcnJvci1Nb2RlPWFueSAtbyBBY3F1aXJlOjpSZXRyaWVzPTIgdXBkYXRlIDwvZGV2L251bGw7IGlmIFtbICQxID09IGNoYW5nZSBdXTsgdGhlbiBwbGFuPSQoYXB0LWdldCAtcyAtLW5vLXJlbW92ZSAtLW5vLXVwZ3JhZGUgaW5zdGFsbCBnaXQgdG11eCBweXRob24zIDwvZGV2L251bGwpOyBpZiBncmVwIC1FcSAiXkluc3QgW14gXSsgXFt8XlJlbXYgIiA8PDwgIiRwbGFuIjsgdGhlbiBlY2hvICJQcmVyZXF1aXNpdGVzIHdvdWxkIHVwZGF0ZSBleGlzdGluZyBwYWNrYWdlczsgbWFpbnRlbmFuY2Ugc3RvcHBlZC4iOyBleGl0IDE7IGZpOyBmaTsgYXB0LWdldCAtbyBEUGtnOjpMb2NrOjpUaW1lb3V0PTMwMCAteSAtLW5vLXJlbW92ZSAtLW5vLXVwZ3JhZGUgaW5zdGFsbCBnaXQgdG11eCBweXRob24zIDwvZGV2L251bGwnIGJhc2ggIiRtb2RlIiA3PiYtID4vZGV2L251bGwgMj4mMSB8fAogICAgICB7IGVjaG8gJ1ByZXJlcXVpc2l0ZSBpbnN0YWxsYXRpb24gZmFpbGVkOyByZXBlYXQgdGhlIHNhbWUgbGF1bmNoZXIgYWZ0ZXIgY2hlY2tpbmcgY29ubmVjdGl2aXR5Lic7IGV4aXQgMTsgfQogIGRlcHNfcmVhZHkgfHwgeyBlY2hvICdHaXQgb3IgdG11eCBub3QgY29uZmlndXJlZC4nOyBleGl0IDE7IH0KZmkKaWYgW1sgISAtZSAkY2hlY2tvdXQgJiYgISAtTCAkY2hlY2tvdXQgXV07IHRoZW4KICBbWyAhIC1lIC92YXIvbGliL2J1c2luZXNzLXN0dWRpby9hZGRyZXNzLWNoYW5nZS1wZW5kaW5nIF1dIHx8CiAgICB7IGVjaG8gJ1BlbmRpbmcgYWRkcmVzcyB0cmFuc2FjdGlvbjsgb3JpZ2luYWwgbWFpbnRlbmFuY2UgY2hlY2tvdXQgaXMgbWlzc2luZy4gRG8gbm90IG92ZXJ3cml0ZSBpdC4nOyBleGl0IDE7IH0KICB0bXA9JChta3RlbXAgLWQgL3Jvb3QvLnN0dWRpby1ib290c3RyYXAuWFhYWFhYWFgpCiAgdHJhcCAncm0gLXJmIC0tICIkdG1wIicgRVhJVAogIGVjaG8gJ9Ch0LrQsNGH0LjQstCw0LXQvCDRg9GB0YLQsNC90L7QstGJ0LjQuiBCdXNpbmVzcyBTdHVkaW8uJwogIHRpbWVvdXQgMTgwcyBnaXQgY2xvbmUgLS1xdWlldCAtLWJyYW5jaCByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzIgLS1zaW5nbGUtYnJhbmNoIGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgIiR0bXAvcmVwbyIKICBtdiAtVCAiJHRtcC9yZXBvIiAiJGNoZWNrb3V0IgogIHJtZGlyICIkdG1wIgogIHRyYXAgLSBFWElUCmZpCmNkICIkY2hlY2tvdXQiCltbIC16ICQoZ2l0IHN0YXR1cyAtLXBvcmNlbGFpbikgJiYgJChjYXQgaW5zdGFsbGVyLXByb3RvY29sKSA9PSByYzItMSBdXSB8fAogIHsgZWNobyAnSW5zdGFsbGVyIGNoZWNrb3V0IGNoYW5nZWQgb3IgaW5jb21wYXRpYmxlLic7IGV4aXQgMTsgfQojIEV4cGxpY2l0IG1haW50ZW5hbmNlIG1heSBmZXRjaCBvbmx5IGNvbXBhdGlibGUgaW5zdGFsbGVyIGNvZGUgb24gYSBjb21wbGV0ZWQKIyBSQzIsIGV2ZW4gaWYgaXRzIG9sZCBpbnN0YWxsLXNlc3Npb24uc2ggZG9lcyBub3Qga25vdyB0aGUgbmV3IG1vZGUuCmlmIFtbICRtb2RlID09IGNoYW5nZSAmJiAhIC1lIC92YXIvbGliL2J1c2luZXNzLXN0dWRpby9hZGRyZXNzLWNoYW5nZS1wZW5kaW5nIF1dOyB0aGVuCiAgcnVuPS9ydW4vYnVzaW5lc3Mtc3R1ZGlvLXJjMgogIFtbICEgLUwgJHJ1biBdXQogIGluc3RhbGwgLWQgLW8gcm9vdCAtZyByb290IC1tIDcwMCAiJHJ1biIKICBbWyAhIC1MICRydW4vbGF1bmNoLmxvY2sgJiYgISAtTCAvcnVuL2xvY2svYnVzaW5lc3Mtc3R1ZGlvLWluc3RhbGwubG9jayBdXQogIGV4ZWMgOD4iJHJ1bi9sYXVuY2gubG9jayIKICBmbG9jayAtdyAzMCA4CiAgc2VydmljZT0kKHN5c3RlbWN0bCBzaG93IGJ1c2luZXNzLXN0dWRpby1yYzItc2Vzc2lvbi5zZXJ2aWNlIC1wIEFjdGl2ZVN0YXRlIC0tdmFsdWUgMj4vZGV2L251bGwgfHwgdHJ1ZSkKICBjYXNlICIkc2VydmljZSIgaW4KICAgIGFjdGl2ZXxhY3RpdmF0aW5nfGRlYWN0aXZhdGluZ3xyZWxvYWRpbmcpIDs7CiAgICAqKQogICAgICBpZiAhIHRtdXggLVMgIiRydW4vdG11eC5zb2NrIiBoYXMtc2Vzc2lvbiAtdCAnPWluc3RhbGwnIDI+L2Rldi9udWxsOyB0aGVuCiAgICAgICAgZXhlYyA5Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrCiAgICAgICAgZmxvY2sgLW4gOSB8fCB7IGVjaG8gJ0Fub3RoZXIgaW5zdGFsbGVyIGlzIGFjdGl2ZS4nOyBleGl0IDE7IH0KICAgICAgICBzb3VyY2Ugc2NyaXB0cy9zZXNzaW9uLWNvbW1vbi5zaAogICAgICAgIHVwZGF0ZV9jaGVja291dCByZWZzL2hlYWRzL3JlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiB8fCB7IGVjaG8gJ0luY29tcGF0aWJsZSBpbnN0YWxsZXIgdXBkYXRlLic7IGV4aXQgMTsgfQogICAgICAgIFtbIC1mIHNjcmlwdHMvY2hhbmdlLWFkZHJlc3Muc2ggXV0gfHwgeyBlY2hvICdBZGRyZXNzIGNoYW5nZSBjb2RlIG5vdCBhdmFpbGFibGU7IHJldHJ5IHdoZW4gR2l0SHViIGlzIHJlYWNoYWJsZS4nOyBleGl0IDE7IH0KICAgICAgICBleGVjIDk+Ji0KICAgICAgZmkKICAgICAgOzsKICBlc2FjCiAgZXhlYyA4PiYtCmZpCmV4ZWMgNz4mLQpleHBvcnQgQlVTSU5FU1NfU1RVRElPX0JST1dTRVJfSEFORE9GRj0xCiMgVGhlIGxvY2FsIGNsaWVudCBzdXBwbGllcyBvbmx5IHZhbGlkYXRlZCBBU0NJSSBob3N0bmFtZSBhbmQgYW4gZXhwbGljaXQgbW9kZS4KZXhwb3J0IEJVU0lORVNTX1NUVURJT19SRVFVRVNURURfSE9TVD0iJHsxOi19IiBCVVNJTkVTU19TVFVESU9fU0VTU0lPTl9NT0RFPSIkezI6LWluc3RhbGx9IgpjYXNlICIkQlVTSU5FU1NfU1RVRElPX1NFU1NJT05fTU9ERSIgaW4gaW5zdGFsbHxjaGFuZ2UpIDs7ICopIGV4aXQgMSA7OyBlc2FjCmV4ZWMgYmFzaCBzZXR1cC5zaCAtLWluc3RhbGwtc2Vzc2lvbgo= | base64 -d)'
remote="$remote $requested $mode"
# Store only the last verified IP, not credentials.
if [[ ! -L $server_file && ( ! -e $server_file || -f $server_file ) ]]; then
  if tmp=$(mktemp "$HOME/.studio-server.XXXXXXXX"); then
    if ! { printf '%s\n' "$ip" > "$tmp" && mv -f "$tmp" "$server_file"; }; then
      rm -f -- "$tmp"
      echo 'Не удалось сохранить IP; продолжим без сохранения.'
    fi
  fi
fi
open_local() {
  local url=$1
  if command -v open >/dev/null && open "$url" >/dev/null 2>&1; then return 0; fi
  printf 'Откройте вручную: %s\n' "$url"
}
reboot_seen=0
verify_seen=0
browser_codex=0
browser_github=0
retry_count=0
# After first verified connection do not accept new host keys.
common=("${common_base[@]}" "${host_opts[@]}" -o StrictHostKeyChecking=yes)
report() {
  local rc=$1 file="$HOME/business-studio-diagnostic.txt" tmp
  tmp=$(mktemp "$HOME/.studio-diagnostic.XXXXXXXX")
  { printf 'client_exit=%s\n' "$rc"; keyssh -o BatchMode=yes -T "root@$ip" 'if test -f /root/business-studio-starter/scripts/install-report.sh; then cd /root/business-studio-starter; else cd /root/business-studio-maintenance-rc2 || exit 1; fi; bash setup.sh --install-report' 2>/dev/null | awk '/^(Business Studio RC2 diagnostic|commit=([0-9a-f]{40}|unknown)|stage=(system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|not-started-or-unknown)|worker_exit=([0-9]{1,3}|unknown)|session_service=(active|activating|deactivating|inactive|failed|unknown)|last_error_stage=(preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|unknown)|last_error_code=([0-9]{1,3}|unknown)|last_error_step=(preflight|system-check|system-apply|security-check|security-apply-key-verified|runtime-apply|rootless-apply|github-apply|codex-status|codex-login|github-login|github-status|github-connect|git-identity|methodology-apply|hapi-local-apply|hapi-defaults-check|https-apply|status|login-info|unknown)|last_error_reason=(github_repo_update_failed|github_cli_version_unavailable|github_cli_existing_version_unconfirmed|github_cli_install_failed|github_cli_package_mismatch|github_cli_signing_key_invalid|github_cli_signing_key_download_failed|github_cli_dependencies_failed|unknown)|(git|tmux|node|docker|gh|caddy|codex|hapi|AGENTS[.]md)=(present|not-in-system-path|not-found))$/' || printf 'server_report=unavailable\n'; } > "$tmp"
  mv -f "$tmp" "$file"
  printf 'Диагностика: %s\n' "$file"
  open_local "$file"
}
while true; do
  rc=0
  keyssh -tt "root@$ip" "$remote" || rc=$?
  case "$rc" in
    0)
      echo 'Операция завершена.'
      actual=$(keyssh -o BatchMode=yes -T "root@$ip" 'if test -f /root/business-studio-starter/scripts/address-info.sh; then cd /root/business-studio-starter; else cd /root/business-studio-maintenance-rc2 || exit 1; fi; bash setup.sh --address-info' 2>/dev/null) || actual=""
      if [[ $actual == "$ip" ]] || { valid_domain "$actual" && [[ $(resolve_one "$actual") == "$ip" ]]; }; then
        open_local "https://$actual"
      else
        echo 'Откройте подтверждённый адрес Studio, показанный в терминале.'
      fi
      exit 0 ;;
    79) if (( browser_codex )); then die 'Повторный запрос открытия ChatGPT. Повторите запуск.'; fi; browser_codex=1; open_local 'https://auth.openai.com/codex/device' ;;
    80) if (( browser_github )); then die 'Повторный запрос открытия GitHub. Повторите запуск.'; fi; browser_github=1; open_local 'https://github.com/settings/personal-access-tokens/new?name=Business%20Studio&expires_in=none&contents=write&repository_creation=write' ;;
    75)
      [[ $reboot_seen == 0 ]] || die 'Сервер повторно запросил перезагрузку. Проверьте консоль; затем повторите запуск.'
      reboot_seen=1
      echo 'Сервер перезагружается. Подключение будет восстановлено автоматически.'
      sleep 25
      ready=0
      for ((i=0;i<60;i++)); do
        if nc -z -G 3 "$ip" 22 >/dev/null 2>&1; then ready=1; break; fi
        sleep 3
      done
      [[ $ready == 1 ]] || { report 75; die 'Сервер не ответил. Проверьте панель; повторите эту программу.'; }
      ;;
    76)
      [[ $verify_seen == 0 ]] || die 'Повторный запрос проверки подключения; остановка.'
      verify_seen=1
      echo 'Создаём новое защищённое подключение.'
      ;;
    77) echo 'Сессия сохранена. Запустите эту же программу для продолжения.'; exit 0 ;;
    78|255)
      if (( retry_count >= 3 )); then report "$rc"; die 'Связь не восстановилась. Повторите ту же команду позже. Не переустанавливайте сервер.'; fi
      delays=(5 15 30)
      delay=${delays[$retry_count]}
      retry_count=$((retry_count+1))
      printf 'Восстановление соединения: попытка %s из 3 через %s секунд.\n' "$retry_count" "$delay"
      sleep "$delay"
      ;;
    *) report "$rc"; die "Установка остановилась. Не переустанавливайте VPS; передайте диагностический файл для проверки и повторите запуск после устранения причины." ;;
  esac
done
