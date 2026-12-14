#!/usr/bin/env bash
# Run in Terminal on the owner's Mac. No local admin access required.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ -t 0 && -t 1 ]] || die 'Запустите в обычном приложении Терминал.'
for cmd in ssh ssh-keygen nc; do command -v "$cmd" >/dev/null || die "Не найдена стандартная команда $cmd."; done
printf '%s\n' 'Business Studio — установка на новый VPS Ubuntu 24.04. Не используйте рабочий сервер.'
read -rp 'IP-адрес вашего VPS: ' ip
[[ $ip =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || die 'Введите IPv4, например 203.0.113.10, без https://.'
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
  printf '%s\n' 'Создаём ключ для этого сервера. При Enter passphrase можно дважды нажать Enter: дополнительный пароль не обязателен. Если хотите защитить ключ отдельным паролем, введите его и повторите.'
  ssh-keygen -t ed25519 -a 64 -f "$key" -C business-studio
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
remote='bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEFTQ0lJLW9ubHkgYm9vdHN0cmFwLCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzLgojIFVzaW5nIGEgc2NyaXB0IGZpbGUgZGVzY3JpcHRvciBwcmVzZXJ2ZXMgdGhlIGludGVyYWN0aXZlIFNTSCBpbnB1dC4Kc2V0IC1FZXVvIHBpcGVmYWlsCnVtYXNrIDA3NwpleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlCltbICRFVUlEID09IDAgJiYgLXQgMCAmJiAtdCAxIF1dIHx8IHsgZWNobyAnSW50ZXJhY3RpdmUgcm9vdCBTU0ggcmVxdWlyZWQuJzsgZXhpdCAxOyB9CltbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sgXV0KZXhlYyA3Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC5sb2NrCmZsb2NrIC13IDEyMCA3CmNkIC9yb290CmlmIFtbIC1lIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIHx8IC1MIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIF1dOyB0aGVuCiAgW1sgISAtTCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciAmJiAtZCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciAmJiAtTyBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBdXSAmJgogICAgW1sgJChnaXQgLUMgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgc3ltYm9saWMtcmVmIC0tc2hvcnQgSEVBRCkgPT0gcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyICYmCiAgICAgICAkKGdpdCAtQyBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBjb25maWcgLS1nZXQgcmVtb3RlLm9yaWdpbi51cmwpID09IGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgXV0gfHwKICAgIHsgZWNobyAnRXhpc3RpbmcgaW5zdGFsbGVyIGlzIG5vdCBhbiBSQzIgY2hlY2tvdXQuIE5vIGF1dG9tYXRpYyBtaWdyYXRpb24uJzsgZXhpdCAxOyB9CmZpCiMgVGhlIGZpcnN0IEFQVCB0cmFuc2FjdGlvbiBhbHNvIHN1cnZpdmVzIGxvc3Mgb2YgaXRzIFNTSCBjbGllbnQuCmRlcHNfdW5pdD1idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC1kZXBzLnNlcnZpY2UKZGVwc19idXN5KCkgewogIGNhc2UgIiQoc3lzdGVtY3RsIHNob3cgIiRkZXBzX3VuaXQiIC1wIEFjdGl2ZVN0YXRlIC0tdmFsdWUgMj4vZGV2L251bGwgfHwgdHJ1ZSkiIGluCiAgICBhY3RpdmV8YWN0aXZhdGluZ3xkZWFjdGl2YXRpbmd8cmVsb2FkaW5nKSByZXR1cm4gMCA7OwogICAgKikgcmV0dXJuIDEgOzsKICBlc2FjCn0KZGVwc19yZWFkeSgpIHsKICBsb2NhbCBwYWNrYWdlCiAgZm9yIHBhY2thZ2UgaW4gZ2l0IHRtdXg7IGRvCiAgICBjb21tYW5kIC12ICIkcGFja2FnZSIgPi9kZXYvbnVsbCB8fCByZXR1cm4gMQogICAgW1sgJChkcGtnLXF1ZXJ5IC1XIC1mPScke2RiOlN0YXR1cy1TdGF0dXN9JyAiJHBhY2thZ2UiIDI+L2Rldi9udWxsIHx8IHRydWUpID09IGluc3RhbGxlZCBdXSB8fCByZXR1cm4gMQogIGRvbmUKfQppZiBkZXBzX2J1c3k7IHRoZW4KICBlY2hvICdFeGlzdGluZyBwcmVyZXF1aXNpdGUgaW5zdGFsbGF0aW9uIGlzIHN0aWxsIHJ1bm5pbmc7IHJlY29ubmVjdGluZy4uLicKICBmb3IgKChpPTA7aTwzMDA7aSsrKSk7IGRvCiAgICBkZXBzX2J1c3kgfHwgYnJlYWsKICAgIHNsZWVwIDIKICBkb25lCiAgaWYgZGVwc19idXN5OyB0aGVuIGV4aXQgNzg7IGZpCmZpCmlmICEgZGVwc19yZWFkeTsgdGhlbgogIGVjaG8gJ1ByZXBhcmluZyB0aGUgcGVyc2lzdGVudCBpbnN0YWxsYXRpb24gc2Vzc2lvbi4uLicKICAjIHN5c3RlbWQgb3ducyB0aGUgQVBUIHByb2Nlc3MsIGV2ZW4gaWYgdGhlIFNTSCBjbGllbnQgb3IgdGhpcyB3YWl0ZXIgZGllcy4KICAjIFRoZSBib290c3RyYXAgZmxvY2sgaXMgbm90IGluaGVyaXRlZCBieSB0aGUgdHJhbnNpZW50IHNlcnZpY2Ugb3Igd2FpdGVyLgogIHN5c3RlbWQtcnVuIC0tcXVpZXQgLS13YWl0IC0tY29sbGVjdCAtLXVuaXQ9IiRkZXBzX3VuaXQiIC0tcHJvcGVydHk9VHlwZT1leGVjIFwKICAgIC0tcHJvcGVydHk9S2lsbE1vZGU9Y29udHJvbC1ncm91cCBcCiAgICAvYmluL2Jhc2ggLWV1YyAnZXhwb3J0IERFQklBTl9GUk9OVEVORD1ub25pbnRlcmFjdGl2ZTsgYXB0LWdldCAtbyBEUGtnOjpMb2NrOjpUaW1lb3V0PTMwMCAtbyBBUFQ6OlVwZGF0ZTo6RXJyb3ItTW9kZT1hbnkgLW8gQWNxdWlyZTo6UmV0cmllcz0yIHVwZGF0ZSA8L2Rldi9udWxsOyBhcHQtZ2V0IC1vIERQa2c6OkxvY2s6OlRpbWVvdXQ9MzAwIC15IC0tbm8tcmVtb3ZlIGluc3RhbGwgZ2l0IHRtdXggPC9kZXYvbnVsbCcgNz4mLSB8fAogICAgICB7IGVjaG8gJ1ByZXJlcXVpc2l0ZSBpbnN0YWxsYXRpb24gZmFpbGVkOyByZXBlYXQgdGhlIHNhbWUgbGF1bmNoZXIgYWZ0ZXIgY2hlY2tpbmcgY29ubmVjdGl2aXR5Lic7IGV4aXQgMTsgfQogIGRlcHNfcmVhZHkgfHwgeyBlY2hvICdHaXQgb3IgdG11eCBub3QgY29uZmlndXJlZC4nOyBleGl0IDE7IH0KZmkKaWYgW1sgISAtZSBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciAmJiAhIC1MIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIF1dOyB0aGVuCiAgdG1wPSQobWt0ZW1wIC1kIC9yb290Ly5zdHVkaW8tYm9vdHN0cmFwLlhYWFhYWFhYKQogIHRyYXAgJ3JtIC1yZiAtLSAiJHRtcCInIEVYSVQKICB0aW1lb3V0IDE4MHMgZ2l0IGNsb25lIC0tYnJhbmNoIHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiAtLXNpbmdsZS1icmFuY2ggaHR0cHM6Ly9naXRodWIuY29tL3lhcm9zbGF2LWFsZWtzYW5kcm92L2J1c2luZXNzLXN0dWRpby1zdGFydGVyLmdpdCAiJHRtcC9yZXBvIgogIG12IC1UICIkdG1wL3JlcG8iIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyCiAgcm1kaXIgIiR0bXAiCiAgdHJhcCAtIEVYSVQKZmkKY2QgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIKW1sgLXogJChnaXQgc3RhdHVzIC0tcG9yY2VsYWluKSAmJiAkKGNhdCBpbnN0YWxsZXItcHJvdG9jb2wpID09IHJjMi0xIF1dIHx8CiAgeyBlY2hvICdJbnN0YWxsZXIgY2hlY2tvdXQgY2hhbmdlZCBvciBpbmNvbXBhdGlibGUuJzsgZXhpdCAxOyB9CmV4ZWMgNz4mLQpleGVjIGJhc2ggc2V0dXAuc2ggLS1pbnN0YWxsLXNlc3Npb24K | base64 -d)'
reboot_seen=0
verify_seen=0
retry_count=0
# After first verified connection do not accept new host keys.
common=(-F none -p 22 -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
report() {
  local rc=$1 file="$HOME/business-studio-diagnostic.txt" tmp
  tmp=$(mktemp "$HOME/.studio-diagnostic.XXXXXXXX")
  { printf 'client_exit=%s\n' "$rc"; keyssh -o BatchMode=yes -T "root@$ip" 'cd /root/business-studio-starter && bash setup.sh --install-report' 2>/dev/null | awk '/^(Business Studio RC2 diagnostic|commit=([0-9a-f]{40}|unknown)|stage=(system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|not-started-or-unknown)|worker_exit=([0-9]{1,3}|unknown)|session_service=(active|activating|deactivating|inactive|failed|unknown)|last_error_stage=(preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|unknown)|last_error_code=([0-9]{1,3}|unknown)|(git|tmux|node|docker|gh|caddy|codex|hapi|AGENTS[.]md)=(present|not-in-system-path|not-found))$/' || printf 'server_report=unavailable\n'; } > "$tmp"
  mv -f "$tmp" "$file"
  printf 'Диагностика: %s\n' "$file"
}
while true; do
  rc=0
  keyssh -tt "root@$ip" "$remote" || rc=$?
  case "$rc" in
    0) echo 'Установочные этапы завершены.'; exit 0 ;;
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
