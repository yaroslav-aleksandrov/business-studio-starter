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
remote='set -eu; umask 077; id -u | grep -qx 0; test ! -L /run/lock/business-studio-rc2-bootstrap.lock; exec 7>/run/lock/business-studio-rc2-bootstrap.lock; flock -w 120 7; if test -e /root/business-studio-starter || test -L /root/business-studio-starter; then test ! -L /root/business-studio-starter && test -d /root/business-studio-starter && test -O /root/business-studio-starter && test "$(git -C /root/business-studio-starter symbolic-ref --short HEAD)" = release/rootless-installer-rc2 || { echo "Existing installation is not RC2; stop."; exit 1; }; fi; if ! command -v git >/dev/null || ! command -v tmux >/dev/null; then apt-get -o DPkg::Lock::Timeout=300 update && apt-get -o DPkg::Lock::Timeout=300 install -y git tmux; fi; cd /root; if test ! -e business-studio-starter && test ! -L business-studio-starter; then tmp=$(mktemp -d /root/.studio-bootstrap.XXXXXXXX); trap '\''rm -rf -- "$tmp"'\'' EXIT; timeout 180s git clone --branch release/rootless-installer-rc2 --single-branch https://github.com/yaroslav-aleksandrov/business-studio-starter.git "$tmp/repo"; mv -T "$tmp/repo" business-studio-starter; rmdir "$tmp"; trap - EXIT; fi; test -d business-studio-starter && test ! -L business-studio-starter && test -O business-studio-starter; cd business-studio-starter; test "$(git config --get remote.origin.url)" = https://github.com/yaroslav-aleksandrov/business-studio-starter.git; if test "$(git symbolic-ref --short HEAD)" != release/rootless-installer-rc2; then echo '\''This VPS uses another installer branch (e.g. RC1); automatic migration is not enabled.'\''; exit 1; fi; exec 7>&-; exec bash setup.sh --install-session'
reboot_seen=0
verify_seen=0
retry_count=0
# After first verified connection do not accept new host keys.
common=(-F none -p 22 -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
report() {
  local rc=$1 file="$HOME/business-studio-diagnostic.txt" tmp
  tmp=$(mktemp "$HOME/.studio-diagnostic.XXXXXXXX")
  { printf 'client_exit=%s\n' "$rc"; keyssh -o BatchMode=yes -T "root@$ip" 'cd /root/business-studio-starter && bash setup.sh --install-report' 2>/dev/null || printf 'server_report=unavailable\n'; } > "$tmp"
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
