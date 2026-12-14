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
printf '%s\n' 'Business Studio — установка на новый VPS Ubuntu 24.04. Не используйте рабочий сервер.'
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
read -rp 'Это ваш новый сервер (или продолжение этой установки), есть доступ к аварийной консоли? 1 — да, 0 — нет: ' reply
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
common=(-F none -p 22 -o StrictHostKeyChecking=ask -o ForwardAgent=no -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
keyopts=(-i "$key" -o IdentitiesOnly=yes -o PreferredAuthentications=publickey -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no)
keyssh() { ssh "${common[@]}" "${keyopts[@]}" "$@"; }
connected=0
if [[ $new == 0 ]]; then
  printf '%s\n' 'Проверяем существующий ключ. Если ранее установили пароль для ключа, введите его при запросе.'
  if keyssh -T "root@$ip" 'id -u | grep -qx 0'; then connected=1; fi
fi
if [[ $connected == 0 ]]; then
  printf '%s\n' 'Если SSH сообщает о смене ключа сервера, остановитесь. Не обходите предупреждение.'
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
remote='bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEFTQ0lJLW9ubHkgYm9vdHN0cmFwLCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzLgojIFVzaW5nIGEgc2NyaXB0IGZpbGUgZGVzY3JpcHRvciBwcmVzZXJ2ZXMgdGhlIGludGVyYWN0aXZlIFNTSCBpbnB1dC4Kc2V0IC1FZXVvIHBpcGVmYWlsCnVtYXNrIDA3NwpleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlCltbICRFVUlEID09IDAgJiYgLXQgMCAmJiAtdCAxIF1dIHx8IHsgZWNobyAnSW50ZXJhY3RpdmUgcm9vdCBTU0ggcmVxdWlyZWQuJzsgZXhpdCAxOyB9CltbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sgXV0KZXhlYyA3Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC5sb2NrCmZsb2NrIC13IDEyMCA3CmNkIC9yb290Ci4gL2V0Yy9vcy1yZWxlYXNlCltbICRJRCA9PSB1YnVudHUgJiYgJFZFUlNJT05fSUQgPT0gMjQuMDQgJiYgJCh1bmFtZSAtbSkgPT0geDg2XzY0IF1dIHx8CiAgeyBlY2hvICdSZXF1aXJlZDogVWJ1bnR1IDI0LjA0IExUUyB4ODYtNjQuJzsgZXhpdCAxOyB9CltbICQocHMgLXAgMSAtbyBjb21tPSkgPT0gc3lzdGVtZCBdXSB8fCB7IGVjaG8gJ3N5c3RlbWQgaXMgcmVxdWlyZWQuJzsgZXhpdCAxOyB9CmlmIFtbICEgLWUgL3Zhci9saWIvYnVzaW5lc3Mtc3R1ZGlvL2luc3RhbGwtcHJvZ3Jlc3MgXV07IHRoZW4KICBhdmFpbGFibGU9JChkZiAtUGsgLyB8IGF3ayAnTlI9PTIge3ByaW50ICQ0fScpCiAgW1sgJGF2YWlsYWJsZSA9fiBeWzAtOV0rJCAmJiAkYXZhaWxhYmxlIC1nZSA1MjQyODgwIF1dIHx8CiAgICB7IGVjaG8gJ0F0IGxlYXN0IDUgR2lCIGZyZWUgZGlzayBzcGFjZSBpcyByZXF1aXJlZC4nOyBleGl0IDE7IH0KICBwcmludGYgJ1NlcnZlcjogVWJ1bnR1IDI0LjA0IHg4Ni02NDsgQ1BVczogJXM7IGF2YWlsYWJsZSBkaXNrOiAlcyBLaUJcbicgIiQobnByb2MpIiAiJGF2YWlsYWJsZSIKICBpZiBbWyAtciAvcHJvYy9tZW1pbmZvIF1dOyB0aGVuIGF3ayAnL15NZW1Ub3RhbDovIHtwcmludCAiUkFNOiAiIGludCgkMi8xMDI0KSAiIE1pQiJ9JyAvcHJvYy9tZW1pbmZvOyBmaQpmaQppZiBbWyAtZSBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciB8fCAtTCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBdXTsgdGhlbgogIFtbICEgLUwgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgJiYgLWQgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgJiYgLU8gYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgXV0gJiYKICAgIFtbICQoZ2l0IC1DIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIHN5bWJvbGljLXJlZiAtLXNob3J0IEhFQUQpID09IHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiAmJgogICAgICAgJChnaXQgLUMgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgY29uZmlnIC0tZ2V0IHJlbW90ZS5vcmlnaW4udXJsKSA9PSBodHRwczovL2dpdGh1Yi5jb20veWFyb3NsYXYtYWxla3NhbmRyb3YvYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIuZ2l0IF1dIHx8CiAgICB7IGVjaG8gJ0V4aXN0aW5nIGluc3RhbGxlciBpcyBub3QgYW4gUkMyIGNoZWNrb3V0LiBObyBhdXRvbWF0aWMgbWlncmF0aW9uLic7IGV4aXQgMTsgfQpmaQojIFRoZSBmaXJzdCBBUFQgdHJhbnNhY3Rpb24gYWxzbyBzdXJ2aXZlcyBsb3NzIG9mIGl0cyBTU0ggY2xpZW50LgpkZXBzX3VuaXQ9YnVzaW5lc3Mtc3R1ZGlvLXJjMi1ib290c3RyYXAtZGVwcy5zZXJ2aWNlCmRlcHNfYnVzeSgpIHsKICBjYXNlICIkKHN5c3RlbWN0bCBzaG93ICIkZGVwc191bml0IiAtcCBBY3RpdmVTdGF0ZSAtLXZhbHVlIDI+L2Rldi9udWxsIHx8IHRydWUpIiBpbgogICAgYWN0aXZlfGFjdGl2YXRpbmd8ZGVhY3RpdmF0aW5nfHJlbG9hZGluZykgcmV0dXJuIDAgOzsKICAgICopIHJldHVybiAxIDs7CiAgZXNhYwp9CmRlcHNfcmVhZHkoKSB7CiAgbG9jYWwgcGFja2FnZQogIGZvciBwYWNrYWdlIGluIGdpdCB0bXV4OyBkbwogICAgY29tbWFuZCAtdiAiJHBhY2thZ2UiID4vZGV2L251bGwgfHwgcmV0dXJuIDEKICAgIFtbICQoZHBrZy1xdWVyeSAtVyAtZj0nJHtkYjpTdGF0dXMtU3RhdHVzfScgIiRwYWNrYWdlIiAyPi9kZXYvbnVsbCB8fCB0cnVlKSA9PSBpbnN0YWxsZWQgXV0gfHwgcmV0dXJuIDEKICBkb25lCn0KaWYgZGVwc19idXN5OyB0aGVuCiAgZWNobyAnRXhpc3RpbmcgcHJlcmVxdWlzaXRlIGluc3RhbGxhdGlvbiBpcyBzdGlsbCBydW5uaW5nOyByZWNvbm5lY3RpbmcuLi4nCiAgZm9yICgoaT0wO2k8MzAwO2krKykpOyBkbwogICAgZGVwc19idXN5IHx8IGJyZWFrCiAgICBzbGVlcCAyCiAgZG9uZQogIGlmIGRlcHNfYnVzeTsgdGhlbiBleGl0IDc4OyBmaQpmaQppZiAhIGRlcHNfcmVhZHk7IHRoZW4KICBlY2hvICdQcmVwYXJpbmcgdGhlIHBlcnNpc3RlbnQgaW5zdGFsbGF0aW9uIHNlc3Npb24uLi4nCiAgIyBzeXN0ZW1kIG93bnMgdGhlIEFQVCBwcm9jZXNzLCBldmVuIGlmIHRoZSBTU0ggY2xpZW50IG9yIHRoaXMgd2FpdGVyIGRpZXMuCiAgIyBUaGUgYm9vdHN0cmFwIGZsb2NrIGlzIG5vdCBpbmhlcml0ZWQgYnkgdGhlIHRyYW5zaWVudCBzZXJ2aWNlIG9yIHdhaXRlci4KICBzeXN0ZW1kLXJ1biAtLXF1aWV0IC0td2FpdCAtLWNvbGxlY3QgLS11bml0PSIkZGVwc191bml0IiAtLXByb3BlcnR5PVR5cGU9ZXhlYyBcCiAgICAtLXByb3BlcnR5PUtpbGxNb2RlPWNvbnRyb2wtZ3JvdXAgXAogICAgL2Jpbi9iYXNoIC1ldWMgJ2V4cG9ydCBERUJJQU5fRlJPTlRFTkQ9bm9uaW50ZXJhY3RpdmU7IGFwdC1nZXQgLW8gRFBrZzo6TG9jazo6VGltZW91dD0zMDAgLW8gQVBUOjpVcGRhdGU6OkVycm9yLU1vZGU9YW55IC1vIEFjcXVpcmU6OlJldHJpZXM9MiB1cGRhdGUgPC9kZXYvbnVsbDsgYXB0LWdldCAtbyBEUGtnOjpMb2NrOjpUaW1lb3V0PTMwMCAteSAtLW5vLXJlbW92ZSBpbnN0YWxsIGdpdCB0bXV4IDwvZGV2L251bGwnIDc+Ji0gfHwKICAgICAgeyBlY2hvICdQcmVyZXF1aXNpdGUgaW5zdGFsbGF0aW9uIGZhaWxlZDsgcmVwZWF0IHRoZSBzYW1lIGxhdW5jaGVyIGFmdGVyIGNoZWNraW5nIGNvbm5lY3Rpdml0eS4nOyBleGl0IDE7IH0KICBkZXBzX3JlYWR5IHx8IHsgZWNobyAnR2l0IG9yIHRtdXggbm90IGNvbmZpZ3VyZWQuJzsgZXhpdCAxOyB9CmZpCmlmIFtbICEgLWUgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgJiYgISAtTCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBdXTsgdGhlbgogIHRtcD0kKG1rdGVtcCAtZCAvcm9vdC8uc3R1ZGlvLWJvb3RzdHJhcC5YWFhYWFhYWCkKICB0cmFwICdybSAtcmYgLS0gIiR0bXAiJyBFWElUCiAgdGltZW91dCAxODBzIGdpdCBjbG9uZSAtLWJyYW5jaCByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzIgLS1zaW5nbGUtYnJhbmNoIGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgIiR0bXAvcmVwbyIKICBtdiAtVCAiJHRtcC9yZXBvIiBidXNpbmVzcy1zdHVkaW8tc3RhcnRlcgogIHJtZGlyICIkdG1wIgogIHRyYXAgLSBFWElUCmZpCmNkIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyCltbIC16ICQoZ2l0IHN0YXR1cyAtLXBvcmNlbGFpbikgJiYgJChjYXQgaW5zdGFsbGVyLXByb3RvY29sKSA9PSByYzItMSBdXSB8fAogIHsgZWNobyAnSW5zdGFsbGVyIGNoZWNrb3V0IGNoYW5nZWQgb3IgaW5jb21wYXRpYmxlLic7IGV4aXQgMTsgfQpleGVjIDc+Ji0KZXhwb3J0IEJVU0lORVNTX1NUVURJT19CUk9XU0VSX0hBTkRPRkY9MQojIFRoZSBsb2NhbCBjbGllbnQgc3VwcGxpZXMgb25seSB2YWxpZGF0ZWQgQVNDSUkgaG9zdG5hbWUgYW5kIGFuIGV4cGxpY2l0IG1vZGUuCmV4cG9ydCBCVVNJTkVTU19TVFVESU9fUkVRVUVTVEVEX0hPU1Q9IiR7MTotfSIgQlVTSU5FU1NfU1RVRElPX1NFU1NJT05fTU9ERT0iJHsyOi1pbnN0YWxsfSIKY2FzZSAiJEJVU0lORVNTX1NUVURJT19TRVNTSU9OX01PREUiIGluIGluc3RhbGx8Y2hhbmdlKSA7OyAqKSBleGl0IDEgOzsgZXNhYwpleGVjIGJhc2ggc2V0dXAuc2ggLS1pbnN0YWxsLXNlc3Npb24K | base64 -d)'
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
common=(-F none -p 22 -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
report() {
  local rc=$1 file="$HOME/business-studio-diagnostic.txt" tmp
  tmp=$(mktemp "$HOME/.studio-diagnostic.XXXXXXXX")
  { printf 'client_exit=%s\n' "$rc"; keyssh -o BatchMode=yes -T "root@$ip" 'cd /root/business-studio-starter && bash setup.sh --install-report' 2>/dev/null | awk '/^(Business Studio RC2 diagnostic|commit=([0-9a-f]{40}|unknown)|stage=(system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|not-started-or-unknown)|worker_exit=([0-9]{1,3}|unknown)|session_service=(active|activating|deactivating|inactive|failed|unknown)|last_error_stage=(preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|unknown)|last_error_code=([0-9]{1,3}|unknown)|(git|tmux|node|docker|gh|caddy|codex|hapi|AGENTS[.]md)=(present|not-in-system-path|not-found))$/' || printf 'server_report=unavailable\n'; } > "$tmp"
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
      actual=$(keyssh -o BatchMode=yes -T "root@$ip" 'cd /root/business-studio-starter && bash setup.sh --address-info' 2>/dev/null) || actual=""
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
