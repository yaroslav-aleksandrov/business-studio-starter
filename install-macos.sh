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
    '') ssh-keygen -t ed25519 -a 64 -f "$key" -C business-studio -N '' ;;
    1) ssh-keygen -t ed25519 -a 64 -f "$key" -C business-studio ;;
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
probe=$(LC_ALL=C ssh "${common_base[@]}" "${host_opts[@]}" -o StrictHostKeyChecking=yes -o BatchMode=yes -o PreferredAuthentications=none -o PubkeyAuthentication=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o GSSAPIAuthentication=no -o HostbasedAuthentication=no -o UpdateHostKeys=no -T "root@$ip" exit 2>&1) || true
if [[ $probe == *'REVOKED HOST KEY DETECTED'* ]]; then
  die 'Ключ сервера отозван. Не продолжайте подключение; обратитесь к провайдеру.'
elif [[ $probe == *'REMOTE HOST IDENTIFICATION HAS CHANGED'* ]]; then
  recover_host_key || exit 1
  use_host_pin
fi
common=("${common_base[@]}" "${host_opts[@]}" -o "StrictHostKeyChecking=$host_policy")
keyopts=(-i "$key" -o IdentitiesOnly=yes -o PreferredAuthentications=publickey -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no)
keyssh() { ssh "${common[@]}" "${keyopts[@]}" "$@"; }
connected=0
if [[ $new == 0 ]]; then
  printf '%s\n' 'Проверяем существующий ключ. Если ранее установили пароль для ключа, введите его при запросе.'
  if keyssh -T "root@$ip" 'id -u | grep -qx 0'; then connected=1; fi
fi
if [[ $connected == 0 ]]; then
  printf '%s\n' 'Если SSH сообщает о смене ключа сервера, остановитесь и запустите установщик заново для проверки отпечатка.'
  printf '%s\n' 'Публичный ключ (его можно передать только вашему провайдеру):' "$pub"
  if command -v pbcopy >/dev/null && printf '%s\n' "$pub" | pbcopy; then echo 'Ключ скопирован.'; fi
  printf '%s\n' '1 — добавлю этот ключ в панели провайдера для root.' '2 — у меня есть первоначальный пароль root от провайдера; установить ключ автоматически.' '0 — остановить.'
  read -rp 'Ваш вариант: ' reply
  case "$reply" in
    1) read -rp 'Добавили ключ на этот VPS? Нажмите Enter.' unused ;;
    2)
      printf '%s\n' 'В первом подключении сверьте отпечаток сервера по консоли провайдера; подтвердите только свой сервер. Затем введите начальный пароль root.'
      remote="set -eu; umask 077; id -u | grep -qx 0; test ! -L /root/.ssh; test ! -L /root/.ssh/authorized_keys; install -d -m 700 /root/.ssh; touch /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys; chown root:root /root/.ssh /root/.ssh/authorized_keys; grep -Fxq '$pub' /root/.ssh/authorized_keys || printf '%s\n' '$pub' >> /root/.ssh/authorized_keys"
      ssh "${common[@]}" -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive -tt "root@$ip" "$remote" || die 'Не удалось установить ключ. Используйте панель или справку.'
      ;;
    *) die 'Установка остановлена.' ;;
  esac
  printf '%s\n' 'Проверяем вход только по ключу. Сверьте ключ сервера, если это первое подключение.'
  keyssh -T "root@$ip" 'id -u | grep -qx 0' || die 'Вход по ключу не подтверждён. Установка защиты не начата.'
fi
remote='bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEFTQ0lJLW9ubHkgYm9vdHN0cmFwLCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzLgojIFVzaW5nIGEgc2NyaXB0IGZpbGUgZGVzY3JpcHRvciBwcmVzZXJ2ZXMgdGhlIGludGVyYWN0aXZlIFNTSCBpbnB1dC4Kc2V0IC1FZXVvIHBpcGVmYWlsCnVtYXNrIDA3NwpleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlCltbICRFVUlEID09IDAgJiYgLXQgMCAmJiAtdCAxIF1dIHx8IHsgZWNobyAnSW50ZXJhY3RpdmUgcm9vdCBTU0ggcmVxdWlyZWQuJzsgZXhpdCAxOyB9CltbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sgXV0KZXhlYyA3Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC5sb2NrCmZsb2NrIC13IDEyMCA3CmNkIC9yb290Cm1vZGU9JHsyOi1pbnN0YWxsfQpjYXNlICIkbW9kZSIgaW4gaW5zdGFsbHxjaGFuZ2UpIDs7ICopIGV4aXQgMSA7OyBlc2FjCiMgT25seSBhbGxvdyB0aGUga25vd24gY2xlYW4gb3JpZ2luYWwgY2hlY2tvdXQgYW5kIGEgcHJpdmF0ZSBjb21wbGV0ZWQgbWFya2VyLgpjb21wbGV0ZWRfaW5zdGFsbCgpIHsKICBsb2NhbCBzdGF0ZT0kMQogIFtbIC1kICRzdGF0ZSAmJiAhIC1MICRzdGF0ZSAmJiAkKHN0YXQgLWMgJyV1OiVhJyAiJHN0YXRlIikgPT0gMDo3MDAgJiYKICAgICAtZiAkc3RhdGUvaW5zdGFsbC1wcm9ncmVzcyAmJiAhIC1MICRzdGF0ZS9pbnN0YWxsLXByb2dyZXNzICYmCiAgICAgJChzdGF0IC1jICcldTolYScgIiRzdGF0ZS9pbnN0YWxsLXByb2dyZXNzIikgPT0gMDo2MDAgJiYKICAgICAkKGNhdCAiJHN0YXRlL2luc3RhbGwtcHJvZ3Jlc3MiKSA9PSBjb21wbGV0ZSAmJgogICAgIC1mICRzdGF0ZS9odHRwcy1vcmlnaW4gJiYgISAtTCAkc3RhdGUvaHR0cHMtb3JpZ2luICYmCiAgICAgJChzdGF0IC1jICcldTolYScgIiRzdGF0ZS9odHRwcy1vcmlnaW4iKSA9PSAwOjYwMCBdXQp9CmNoZWNrZWRfYnJhbmNoKCkgewogIGxvY2FsIHBhdGg9JDEKICBbWyAtZCAkcGF0aCAmJiAhIC1MICRwYXRoICYmIC1PICRwYXRoICYmIC1kICRwYXRoLy5naXQgJiYgISAtTCAkcGF0aC8uZ2l0IF1dIHx8IHJldHVybiAxCiAgW1sgJChnaXQgLUMgIiRwYXRoIiBjb25maWcgLS1nZXQgcmVtb3RlLm9yaWdpbi51cmwpID09IGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgJiYKICAgICAteiAkKGdpdCAtQyAiJHBhdGgiIHN0YXR1cyAtLXBvcmNlbGFpbikgXV0gfHwgcmV0dXJuIDEKICBnaXQgLUMgIiRwYXRoIiBzeW1ib2xpYy1yZWYgLS1zaG9ydCBIRUFECn0KY2hvb3NlX2NoZWNrb3V0KCkgewogIGxvY2FsIHJvb3Q9JDEgc3RhdGU9JDIgbW9kZT0kMyBwcmltYXJ5PSIkMS9idXNpbmVzcy1zdHVkaW8tc3RhcnRlciIgY3VycmVudAogIGlmIFtbICRtb2RlID09IGNoYW5nZSBdXTsgdGhlbgogICAgY29tcGxldGVkX2luc3RhbGwgIiRzdGF0ZSIgfHwgeyBlY2hvICdBZGRyZXNzIGNoYW5nZSByZXF1aXJlcyBhIGNvbXBsZXRlZCBzdGFuZGFyZCBSQzEgb3IgUkMyIGluc3RhbGxhdGlvbi4nID4mMjsgcmV0dXJuIDE7IH0KICBmaQogIGlmIFtbICEgLWUgJHByaW1hcnkgJiYgISAtTCAkcHJpbWFyeSBdXTsgdGhlbgogICAgW1sgJG1vZGUgPT0gaW5zdGFsbCBdXSB8fCByZXR1cm4gMQogICAgcHJpbnRmICclc1xuJyAiJHByaW1hcnkiCiAgICByZXR1cm4KICBmaQogIGN1cnJlbnQ9JChjaGVja2VkX2JyYW5jaCAiJHByaW1hcnkiKSB8fCB7IGVjaG8gJ09yaWdpbmFsIGluc3RhbGxlciBjaGVja291dCBpcyBub3QgY2xlYW4gb3IgdHJ1c3RlZC4nID4mMjsgcmV0dXJuIDE7IH0KICBjYXNlICIkY3VycmVudDokbW9kZSIgaW4KICAgIHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMjppbnN0YWxsfHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMjpjaGFuZ2UpCiAgICAgIHByaW50ZiAnJXNcbicgIiRwcmltYXJ5IiA7OwogICAgcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMxOmNoYW5nZSkKICAgICAgcHJpbnRmICclc1xuJyAiJHJvb3QvYnVzaW5lc3Mtc3R1ZGlvLW1haW50ZW5hbmNlLXJjMiIgOzsKICAgICopIGVjaG8gJ0V4aXN0aW5nIGluc3RhbGxlciBpcyBub3QgY29tcGF0aWJsZSB3aXRoIHRoaXMgbW9kZS4gTm8gYXV0b21hdGljIHJlaW5zdGFsbGF0aW9uLicgPiYyOyByZXR1cm4gMSA7OwogIGVzYWMKfQpjaGVja291dD0kKGNob29zZV9jaGVja291dCAvcm9vdCAvdmFyL2xpYi9idXNpbmVzcy1zdHVkaW8gIiRtb2RlIikgfHwgZXhpdCAxCmlmIFtbICRjaGVja291dCA9PSAvcm9vdC9idXNpbmVzcy1zdHVkaW8tbWFpbnRlbmFuY2UtcmMyIF1dOyB0aGVuCiAgZWNobyAnQ29tcGxldGVkIFJDMTogdXNpbmcgYSBzZXBhcmF0ZSBSQzIgbWFpbnRlbmFuY2UgY2hlY2tvdXQuJwpmaQppZiBbWyAtZSAkY2hlY2tvdXQgfHwgLUwgJGNoZWNrb3V0IF1dOyB0aGVuCiAgW1sgJChjaGVja2VkX2JyYW5jaCAiJGNoZWNrb3V0IikgPT0gcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyIF1dIHx8CiAgICB7IGVjaG8gJ01haW50ZW5hbmNlIGNoZWNrb3V0IGlzIG5vdCBjbGVhbiBvciB0cnVzdGVkLic7IGV4aXQgMTsgfQpmaQppZiBbWyAkbW9kZSA9PSBjaGFuZ2UgXV07IHRoZW4KICBbWyAhIC1MIC9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrIF1dCiAgaWYgISBmbG9jayAtbiAvcnVuL2xvY2svYnVzaW5lc3Mtc3R1ZGlvLWluc3RhbGwubG9jayB0cnVlOyB0aGVuCiAgICBpZiAhIHRtdXggLVMgL3J1bi9idXNpbmVzcy1zdHVkaW8tcmMyL3RtdXguc29jayBoYXMtc2Vzc2lvbiAtdCAnPWluc3RhbGwnIDI+L2Rldi9udWxsOyB0aGVuCiAgICAgIGVjaG8gJ0Fub3RoZXIgaW5zdGFsbGVyIGlzIGFjdGl2ZS4gRmluaXNoIGl0IGJlZm9yZSBhZGRyZXNzIGNoYW5nZS4nCiAgICAgIGV4aXQgMQogICAgZmkKICBmaQpmaQouIC9ldGMvb3MtcmVsZWFzZQpbWyAkSUQgPT0gdWJ1bnR1ICYmICRWRVJTSU9OX0lEID09IDI0LjA0ICYmICQodW5hbWUgLW0pID09IHg4Nl82NCBdXSB8fAogIHsgZWNobyAnUmVxdWlyZWQ6IFVidW50dSAyNC4wNCBMVFMgeDg2LTY0Lic7IGV4aXQgMTsgfQpbWyAkKHBzIC1wIDEgLW8gY29tbT0pID09IHN5c3RlbWQgXV0gfHwgeyBlY2hvICdzeXN0ZW1kIGlzIHJlcXVpcmVkLic7IGV4aXQgMTsgfQppZiBbWyAhIC1lIC92YXIvbGliL2J1c2luZXNzLXN0dWRpby9pbnN0YWxsLXByb2dyZXNzIF1dOyB0aGVuCiAgYXZhaWxhYmxlPSQoZGYgLVBrIC8gfCBhd2sgJ05SPT0yIHtwcmludCAkNH0nKQogIFtbICRhdmFpbGFibGUgPX4gXlswLTldKyQgJiYgJGF2YWlsYWJsZSAtZ2UgNTI0Mjg4MCBdXSB8fAogICAgeyBlY2hvICdBdCBsZWFzdCA1IEdpQiBmcmVlIGRpc2sgc3BhY2UgaXMgcmVxdWlyZWQuJzsgZXhpdCAxOyB9CiAgcHJpbnRmICdTZXJ2ZXI6IFVidW50dSAyNC4wNCB4ODYtNjQ7IENQVXM6ICVzOyBhdmFpbGFibGUgZGlzazogJXMgS2lCXG4nICIkKG5wcm9jKSIgIiRhdmFpbGFibGUiCiAgaWYgW1sgLXIgL3Byb2MvbWVtaW5mbyBdXTsgdGhlbiBhd2sgJy9eTWVtVG90YWw6LyB7cHJpbnQgIlJBTTogIiBpbnQoJDIvMTAyNCkgIiBNaUIifScgL3Byb2MvbWVtaW5mbzsgZmkKZmkKIyBUaGUgZmlyc3QgQVBUIHRyYW5zYWN0aW9uIGFsc28gc3Vydml2ZXMgbG9zcyBvZiBpdHMgU1NIIGNsaWVudC4KZGVwc191bml0PWJ1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLWRlcHMuc2VydmljZQpkZXBzX2J1c3koKSB7CiAgY2FzZSAiJChzeXN0ZW1jdGwgc2hvdyAiJGRlcHNfdW5pdCIgLXAgQWN0aXZlU3RhdGUgLS12YWx1ZSAyPi9kZXYvbnVsbCB8fCB0cnVlKSIgaW4KICAgIGFjdGl2ZXxhY3RpdmF0aW5nfGRlYWN0aXZhdGluZ3xyZWxvYWRpbmcpIHJldHVybiAwIDs7CiAgICAqKSByZXR1cm4gMSA7OwogIGVzYWMKfQpkZXBzX3JlYWR5KCkgewogIGxvY2FsIHBhY2thZ2UKICBmb3IgcGFja2FnZSBpbiBnaXQgdG11eCBweXRob24zOyBkbwogICAgY29tbWFuZCAtdiAiJHBhY2thZ2UiID4vZGV2L251bGwgfHwgcmV0dXJuIDEKICAgIFtbICQoZHBrZy1xdWVyeSAtVyAtZj0nJHtkYjpTdGF0dXMtU3RhdHVzfScgIiRwYWNrYWdlIiAyPi9kZXYvbnVsbCB8fCB0cnVlKSA9PSBpbnN0YWxsZWQgXV0gfHwgcmV0dXJuIDEKICBkb25lCn0KaWYgZGVwc19idXN5OyB0aGVuCiAgZWNobyAnRXhpc3RpbmcgcHJlcmVxdWlzaXRlIGluc3RhbGxhdGlvbiBpcyBzdGlsbCBydW5uaW5nOyByZWNvbm5lY3RpbmcuLi4nCiAgZm9yICgoaT0wO2k8MzAwO2krKykpOyBkbwogICAgZGVwc19idXN5IHx8IGJyZWFrCiAgICBzbGVlcCAyCiAgZG9uZQogIGlmIGRlcHNfYnVzeTsgdGhlbiBleGl0IDc4OyBmaQpmaQppZiAhIGRlcHNfcmVhZHk7IHRoZW4KICBlY2hvICdQcmVwYXJpbmcgdGhlIHBlcnNpc3RlbnQgaW5zdGFsbGF0aW9uIHNlc3Npb24uLi4nCiAgIyBzeXN0ZW1kIG93bnMgdGhlIEFQVCBwcm9jZXNzLCBldmVuIGlmIHRoZSBTU0ggY2xpZW50IG9yIHRoaXMgd2FpdGVyIGRpZXMuCiAgIyBUaGUgYm9vdHN0cmFwIGZsb2NrIGlzIG5vdCBpbmhlcml0ZWQgYnkgdGhlIHRyYW5zaWVudCBzZXJ2aWNlIG9yIHdhaXRlci4KICBzeXN0ZW1kLXJ1biAtLXF1aWV0IC0td2FpdCAtLWNvbGxlY3QgLS11bml0PSIkZGVwc191bml0IiAtLXByb3BlcnR5PVR5cGU9ZXhlYyBcCiAgICAtLXByb3BlcnR5PUtpbGxNb2RlPWNvbnRyb2wtZ3JvdXAgXAogICAgL2Jpbi9iYXNoIC1ldWMgJ2V4cG9ydCBERUJJQU5fRlJPTlRFTkQ9bm9uaW50ZXJhY3RpdmU7IGFwdC1nZXQgLW8gRFBrZzo6TG9jazo6VGltZW91dD0zMDAgLW8gQVBUOjpVcGRhdGU6OkVycm9yLU1vZGU9YW55IC1vIEFjcXVpcmU6OlJldHJpZXM9MiB1cGRhdGUgPC9kZXYvbnVsbDsgaWYgW1sgJDEgPT0gY2hhbmdlIF1dOyB0aGVuIHBsYW49JChhcHQtZ2V0IC1zIC0tbm8tcmVtb3ZlIC0tbm8tdXBncmFkZSBpbnN0YWxsIGdpdCB0bXV4IHB5dGhvbjMgPC9kZXYvbnVsbCk7IGlmIGdyZXAgLUVxICJeSW5zdCBbXiBdKyBcW3xeUmVtdiAiIDw8PCAiJHBsYW4iOyB0aGVuIGVjaG8gIlByZXJlcXVpc2l0ZXMgd291bGQgdXBkYXRlIGV4aXN0aW5nIHBhY2thZ2VzOyBtYWludGVuYW5jZSBzdG9wcGVkLiI7IGV4aXQgMTsgZmk7IGZpOyBhcHQtZ2V0IC1vIERQa2c6OkxvY2s6OlRpbWVvdXQ9MzAwIC15IC0tbm8tcmVtb3ZlIC0tbm8tdXBncmFkZSBpbnN0YWxsIGdpdCB0bXV4IHB5dGhvbjMgPC9kZXYvbnVsbCcgYmFzaCAiJG1vZGUiIDc+Ji0gfHwKICAgICAgeyBlY2hvICdQcmVyZXF1aXNpdGUgaW5zdGFsbGF0aW9uIGZhaWxlZDsgcmVwZWF0IHRoZSBzYW1lIGxhdW5jaGVyIGFmdGVyIGNoZWNraW5nIGNvbm5lY3Rpdml0eS4nOyBleGl0IDE7IH0KICBkZXBzX3JlYWR5IHx8IHsgZWNobyAnR2l0IG9yIHRtdXggbm90IGNvbmZpZ3VyZWQuJzsgZXhpdCAxOyB9CmZpCmlmIFtbICEgLWUgJGNoZWNrb3V0ICYmICEgLUwgJGNoZWNrb3V0IF1dOyB0aGVuCiAgW1sgISAtZSAvdmFyL2xpYi9idXNpbmVzcy1zdHVkaW8vYWRkcmVzcy1jaGFuZ2UtcGVuZGluZyBdXSB8fAogICAgeyBlY2hvICdQZW5kaW5nIGFkZHJlc3MgdHJhbnNhY3Rpb247IG9yaWdpbmFsIG1haW50ZW5hbmNlIGNoZWNrb3V0IGlzIG1pc3NpbmcuIERvIG5vdCBvdmVyd3JpdGUgaXQuJzsgZXhpdCAxOyB9CiAgdG1wPSQobWt0ZW1wIC1kIC9yb290Ly5zdHVkaW8tYm9vdHN0cmFwLlhYWFhYWFhYKQogIHRyYXAgJ3JtIC1yZiAtLSAiJHRtcCInIEVYSVQKICB0aW1lb3V0IDE4MHMgZ2l0IGNsb25lIC0tYnJhbmNoIHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiAtLXNpbmdsZS1icmFuY2ggaHR0cHM6Ly9naXRodWIuY29tL3lhcm9zbGF2LWFsZWtzYW5kcm92L2J1c2luZXNzLXN0dWRpby1zdGFydGVyLmdpdCAiJHRtcC9yZXBvIgogIG12IC1UICIkdG1wL3JlcG8iICIkY2hlY2tvdXQiCiAgcm1kaXIgIiR0bXAiCiAgdHJhcCAtIEVYSVQKZmkKY2QgIiRjaGVja291dCIKW1sgLXogJChnaXQgc3RhdHVzIC0tcG9yY2VsYWluKSAmJiAkKGNhdCBpbnN0YWxsZXItcHJvdG9jb2wpID09IHJjMi0xIF1dIHx8CiAgeyBlY2hvICdJbnN0YWxsZXIgY2hlY2tvdXQgY2hhbmdlZCBvciBpbmNvbXBhdGlibGUuJzsgZXhpdCAxOyB9CiMgRXhwbGljaXQgbWFpbnRlbmFuY2UgbWF5IGZldGNoIG9ubHkgY29tcGF0aWJsZSBpbnN0YWxsZXIgY29kZSBvbiBhIGNvbXBsZXRlZAojIFJDMiwgZXZlbiBpZiBpdHMgb2xkIGluc3RhbGwtc2Vzc2lvbi5zaCBkb2VzIG5vdCBrbm93IHRoZSBuZXcgbW9kZS4KaWYgW1sgJG1vZGUgPT0gY2hhbmdlICYmICEgLWUgL3Zhci9saWIvYnVzaW5lc3Mtc3R1ZGlvL2FkZHJlc3MtY2hhbmdlLXBlbmRpbmcgXV07IHRoZW4KICBydW49L3J1bi9idXNpbmVzcy1zdHVkaW8tcmMyCiAgW1sgISAtTCAkcnVuIF1dCiAgaW5zdGFsbCAtZCAtbyByb290IC1nIHJvb3QgLW0gNzAwICIkcnVuIgogIFtbICEgLUwgJHJ1bi9sYXVuY2gubG9jayAmJiAhIC1MIC9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrIF1dCiAgZXhlYyA4PiIkcnVuL2xhdW5jaC5sb2NrIgogIGZsb2NrIC13IDMwIDgKICBzZXJ2aWNlPSQoc3lzdGVtY3RsIHNob3cgYnVzaW5lc3Mtc3R1ZGlvLXJjMi1zZXNzaW9uLnNlcnZpY2UgLXAgQWN0aXZlU3RhdGUgLS12YWx1ZSAyPi9kZXYvbnVsbCB8fCB0cnVlKQogIGNhc2UgIiRzZXJ2aWNlIiBpbgogICAgYWN0aXZlfGFjdGl2YXRpbmd8ZGVhY3RpdmF0aW5nfHJlbG9hZGluZykgOzsKICAgICopCiAgICAgIGlmICEgdG11eCAtUyAiJHJ1bi90bXV4LnNvY2siIGhhcy1zZXNzaW9uIC10ICc9aW5zdGFsbCcgMj4vZGV2L251bGw7IHRoZW4KICAgICAgICBleGVjIDk+L3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1pbnN0YWxsLmxvY2sKICAgICAgICBmbG9jayAtbiA5IHx8IHsgZWNobyAnQW5vdGhlciBpbnN0YWxsZXIgaXMgYWN0aXZlLic7IGV4aXQgMTsgfQogICAgICAgIHNvdXJjZSBzY3JpcHRzL3Nlc3Npb24tY29tbW9uLnNoCiAgICAgICAgdXBkYXRlX2NoZWNrb3V0IHJlZnMvaGVhZHMvcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyIHx8IHsgZWNobyAnSW5jb21wYXRpYmxlIGluc3RhbGxlciB1cGRhdGUuJzsgZXhpdCAxOyB9CiAgICAgICAgW1sgLWYgc2NyaXB0cy9jaGFuZ2UtYWRkcmVzcy5zaCBdXSB8fCB7IGVjaG8gJ0FkZHJlc3MgY2hhbmdlIGNvZGUgbm90IGF2YWlsYWJsZTsgcmV0cnkgd2hlbiBHaXRIdWIgaXMgcmVhY2hhYmxlLic7IGV4aXQgMTsgfQogICAgICAgIGV4ZWMgOT4mLQogICAgICBmaQogICAgICA7OwogIGVzYWMKICBleGVjIDg+Ji0KZmkKZXhlYyA3PiYtCmV4cG9ydCBCVVNJTkVTU19TVFVESU9fQlJPV1NFUl9IQU5ET0ZGPTEKIyBUaGUgbG9jYWwgY2xpZW50IHN1cHBsaWVzIG9ubHkgdmFsaWRhdGVkIEFTQ0lJIGhvc3RuYW1lIGFuZCBhbiBleHBsaWNpdCBtb2RlLgpleHBvcnQgQlVTSU5FU1NfU1RVRElPX1JFUVVFU1RFRF9IT1NUPSIkezE6LX0iIEJVU0lORVNTX1NUVURJT19TRVNTSU9OX01PREU9IiR7MjotaW5zdGFsbH0iCmNhc2UgIiRCVVNJTkVTU19TVFVESU9fU0VTU0lPTl9NT0RFIiBpbiBpbnN0YWxsfGNoYW5nZSkgOzsgKikgZXhpdCAxIDs7IGVzYWMKZXhlYyBiYXNoIHNldHVwLnNoIC0taW5zdGFsbC1zZXNzaW9uCg== | base64 -d)'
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
  { printf 'client_exit=%s\n' "$rc"; keyssh -o BatchMode=yes -T "root@$ip" 'if test -f /root/business-studio-starter/scripts/install-report.sh; then cd /root/business-studio-starter; else cd /root/business-studio-maintenance-rc2 || exit 1; fi; bash setup.sh --install-report' 2>/dev/null | awk '/^(Business Studio RC2 diagnostic|commit=([0-9a-f]{40}|unknown)|stage=(system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|not-started-or-unknown)|worker_exit=([0-9]{1,3}|unknown)|session_service=(active|activating|deactivating|inactive|failed|unknown)|last_error_stage=(preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|unknown)|last_error_code=([0-9]{1,3}|unknown)|(git|tmux|node|docker|gh|caddy|codex|hapi|AGENTS[.]md)=(present|not-in-system-path|not-found))$/' || printf 'server_report=unavailable\n'; } > "$tmp"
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
    *) report "$rc"; die "Установка остановилась (код $rc). Не переустанавливайте VPS; передайте диагностический файл и повторите эту программу." ;;
  esac
done
