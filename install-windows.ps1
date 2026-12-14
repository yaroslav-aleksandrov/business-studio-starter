# Windows PowerShell 5.1+; run as the owner in a normal interactive window.
$ErrorActionPreference = 'Stop'
if (Test-Path variable:PSNativeCommandUseErrorActionPreference) { $PSNativeCommandUseErrorActionPreference = $false }
function Stop-Install([string]$Message) { Write-Host $Message -ForegroundColor Red; exit 1 }
$ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
$keygen = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
if (!$ssh -or !$keygen) { Stop-Install 'Не найден OpenSSH Client. Откройте справку по SSH и установите стандартный клиент Windows.' }
$sshExe = $ssh.Source
$keygenExe = $keygen.Source
Write-Host 'Business Studio — установка на новый VPS Ubuntu 24.04. Не используйте рабочий сервер.'
$ip = (Read-Host 'IP-адрес вашего VPS').Trim()
if ($ip -notmatch '^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$') { Stop-Install 'Введите IPv4 без https://.' }
foreach ($part in $ip.Split('.')) { if ([int]$part -gt 255) { Stop-Install 'Некорректный IPv4.' } }
if ((Read-Host 'Это ваш новый сервер (или продолжение этой установки), есть доступ к аварийной консоли? 1 — да, 0 — нет') -ne '1') { Stop-Install 'Установка остановлена.' }
$sshDir = Join-Path $HOME '.ssh'
New-Item -ItemType Directory -Force $sshDir | Out-Null
if ((Get-Item -LiteralPath $sshDir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Install 'Нестандартный каталог SSH; используйте ручную инструкцию.' }
$key = Join-Path $sshDir "business-studio-$ip-ed25519"
$pubPath = "$key.pub"
$new = $false
if (!(Test-Path -LiteralPath $key) -and !(Test-Path -LiteralPath $pubPath)) {
    Write-Host 'Создаём ключ для этого сервера. При Enter passphrase можно дважды нажать Enter: дополнительный пароль не обязателен. Если хотите защитить ключ отдельным паролем, введите его и повторите.'
    & $keygenExe -t ed25519 -a 64 -f $key -C business-studio
    if ($LASTEXITCODE -ne 0) { Stop-Install 'Не удалось создать ключ.' }
    $new = $true
}
foreach ($file in @($key,$pubPath)) {
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { Stop-Install 'Ключ неполный; не перезаписываем.' }
    if ((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Install 'Нестандартный файл ключа; остановка.' }
}
$parts = (Get-Content -LiteralPath $pubPath -Raw).Trim() -split '\s+'
if ($parts.Count -lt 2 -or $parts[0] -ne 'ssh-ed25519' -or $parts[1] -notmatch '^[A-Za-z0-9+/=]+$') { Stop-Install 'Некорректный публичный ключ.' }
$pub = 'ssh-ed25519 ' + $parts[1] + ' business-studio'
$common = @('-F','none','-p','22','-o','StrictHostKeyChecking=ask','-o','ForwardAgent=no','-o','ControlMaster=no','-o','ControlPath=none','-o','ConnectTimeout=10','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=4')
$keyopts = @('-i',$key,'-o','IdentitiesOnly=yes','-o','PreferredAuthentications=publickey','-o','PasswordAuthentication=no','-o','KbdInteractiveAuthentication=no')
$target = "root@$ip"
$connected = $false
if (!$new) {
    Write-Host 'Проверяем существующий ключ. Если ранее установили пароль для ключа, введите его при запросе.'
    & $sshExe @common @keyopts -T $target 'id -u | grep -qx 0'
    $connected = ($LASTEXITCODE -eq 0)
}
if (!$connected) {
    Write-Host 'Если SSH сообщает о смене ключа сервера, остановитесь. Не обходите предупреждение.'
    Write-Host 'Публичный ключ (его можно передать только вашему провайдеру):'
    Write-Host $pub
    try { Set-Clipboard -Value $pub; Write-Host 'Ключ скопирован.' } catch { Write-Host 'Скопируйте строку ключа вручную.' }
    Write-Host '1 — добавлю этот ключ в панели провайдера для root.'
    Write-Host '2 — у меня есть первоначальный пароль root от провайдера; установить ключ автоматически.'
    Write-Host '0 — остановить.'
    $reply = Read-Host 'Ваш вариант'
    if ($reply -eq '1') { $null = Read-Host 'Добавили ключ на этот VPS? Нажмите Enter' }
    elseif ($reply -eq '2') {
        Write-Host 'При первом входе сверьте отпечаток сервера по консоли провайдера; подтвердите только свой сервер. Затем введите начальный пароль root.'
        $remote = "set -eu; umask 077; id -u | grep -qx 0; test ! -L /root/.ssh; test ! -L /root/.ssh/authorized_keys; install -d -m 700 /root/.ssh; touch /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys; chown root:root /root/.ssh /root/.ssh/authorized_keys; grep -Fxq '$pub' /root/.ssh/authorized_keys || printf '%s\n' '$pub' >> /root/.ssh/authorized_keys"
        & $sshExe @common -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive -tt $target $remote
        if ($LASTEXITCODE -ne 0) { Stop-Install 'Не удалось установить ключ. Используйте панель или справку.' }
    } else { Stop-Install 'Установка остановлена.' }
    Write-Host 'Проверяем вход только по ключу. Сверьте ключ сервера, если это первое подключение.'
    & $sshExe @common @keyopts -T $target 'id -u | grep -qx 0'
    if ($LASTEXITCODE -ne 0) { Stop-Install 'Вход по ключу не подтверждён. Установка защиты не начата.' }
}
function Test-SshPort {
    $tcp = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $tcp.ConnectAsync($ip,22)
        return ($task.Wait(2000) -and $tcp.Connected)
    } catch { return $false }
    finally { $tcp.Dispose() }
}
$remote = 'bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEFTQ0lJLW9ubHkgYm9vdHN0cmFwLCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzLgojIFVzaW5nIGEgc2NyaXB0IGZpbGUgZGVzY3JpcHRvciBwcmVzZXJ2ZXMgdGhlIGludGVyYWN0aXZlIFNTSCBpbnB1dC4Kc2V0IC1FZXVvIHBpcGVmYWlsCnVtYXNrIDA3NwpleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlCltbICRFVUlEID09IDAgJiYgLXQgMCAmJiAtdCAxIF1dIHx8IHsgZWNobyAnSW50ZXJhY3RpdmUgcm9vdCBTU0ggcmVxdWlyZWQuJzsgZXhpdCAxOyB9CltbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sgXV0KZXhlYyA3Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC5sb2NrCmZsb2NrIC13IDEyMCA3CmNkIC9yb290CmlmIFtbIC1lIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIHx8IC1MIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIF1dOyB0aGVuCiAgW1sgISAtTCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciAmJiAtZCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciAmJiAtTyBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBdXSAmJgogICAgW1sgJChnaXQgLUMgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgc3ltYm9saWMtcmVmIC0tc2hvcnQgSEVBRCkgPT0gcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyICYmCiAgICAgICAkKGdpdCAtQyBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBjb25maWcgLS1nZXQgcmVtb3RlLm9yaWdpbi51cmwpID09IGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgXV0gfHwKICAgIHsgZWNobyAnRXhpc3RpbmcgaW5zdGFsbGVyIGlzIG5vdCBhbiBSQzIgY2hlY2tvdXQuIE5vIGF1dG9tYXRpYyBtaWdyYXRpb24uJzsgZXhpdCAxOyB9CmZpCiMgVGhlIGZpcnN0IEFQVCB0cmFuc2FjdGlvbiBhbHNvIHN1cnZpdmVzIGxvc3Mgb2YgaXRzIFNTSCBjbGllbnQuCmRlcHNfdW5pdD1idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC1kZXBzLnNlcnZpY2UKZGVwc19idXN5KCkgewogIGNhc2UgIiQoc3lzdGVtY3RsIHNob3cgIiRkZXBzX3VuaXQiIC1wIEFjdGl2ZVN0YXRlIC0tdmFsdWUgMj4vZGV2L251bGwgfHwgdHJ1ZSkiIGluCiAgICBhY3RpdmV8YWN0aXZhdGluZ3xkZWFjdGl2YXRpbmd8cmVsb2FkaW5nKSByZXR1cm4gMCA7OwogICAgKikgcmV0dXJuIDEgOzsKICBlc2FjCn0KZGVwc19yZWFkeSgpIHsKICBsb2NhbCBwYWNrYWdlCiAgZm9yIHBhY2thZ2UgaW4gZ2l0IHRtdXg7IGRvCiAgICBjb21tYW5kIC12ICIkcGFja2FnZSIgPi9kZXYvbnVsbCB8fCByZXR1cm4gMQogICAgW1sgJChkcGtnLXF1ZXJ5IC1XIC1mPScke2RiOlN0YXR1cy1TdGF0dXN9JyAiJHBhY2thZ2UiIDI+L2Rldi9udWxsIHx8IHRydWUpID09IGluc3RhbGxlZCBdXSB8fCByZXR1cm4gMQogIGRvbmUKfQppZiBkZXBzX2J1c3k7IHRoZW4KICBlY2hvICdFeGlzdGluZyBwcmVyZXF1aXNpdGUgaW5zdGFsbGF0aW9uIGlzIHN0aWxsIHJ1bm5pbmc7IHJlY29ubmVjdGluZy4uLicKICBmb3IgKChpPTA7aTwzMDA7aSsrKSk7IGRvCiAgICBkZXBzX2J1c3kgfHwgYnJlYWsKICAgIHNsZWVwIDIKICBkb25lCiAgaWYgZGVwc19idXN5OyB0aGVuIGV4aXQgNzg7IGZpCmZpCmlmICEgZGVwc19yZWFkeTsgdGhlbgogIGVjaG8gJ1ByZXBhcmluZyB0aGUgcGVyc2lzdGVudCBpbnN0YWxsYXRpb24gc2Vzc2lvbi4uLicKICAjIHN5c3RlbWQgb3ducyB0aGUgQVBUIHByb2Nlc3MsIGV2ZW4gaWYgdGhlIFNTSCBjbGllbnQgb3IgdGhpcyB3YWl0ZXIgZGllcy4KICAjIFRoZSBib290c3RyYXAgZmxvY2sgaXMgbm90IGluaGVyaXRlZCBieSB0aGUgdHJhbnNpZW50IHNlcnZpY2Ugb3Igd2FpdGVyLgogIHN5c3RlbWQtcnVuIC0tcXVpZXQgLS13YWl0IC0tY29sbGVjdCAtLXVuaXQ9IiRkZXBzX3VuaXQiIC0tcHJvcGVydHk9VHlwZT1leGVjIFwKICAgIC0tcHJvcGVydHk9S2lsbE1vZGU9Y29udHJvbC1ncm91cCBcCiAgICAvYmluL2Jhc2ggLWV1YyAnZXhwb3J0IERFQklBTl9GUk9OVEVORD1ub25pbnRlcmFjdGl2ZTsgYXB0LWdldCAtbyBEUGtnOjpMb2NrOjpUaW1lb3V0PTMwMCAtbyBBUFQ6OlVwZGF0ZTo6RXJyb3ItTW9kZT1hbnkgLW8gQWNxdWlyZTo6UmV0cmllcz0yIHVwZGF0ZSA8L2Rldi9udWxsOyBhcHQtZ2V0IC1vIERQa2c6OkxvY2s6OlRpbWVvdXQ9MzAwIC15IC0tbm8tcmVtb3ZlIGluc3RhbGwgZ2l0IHRtdXggPC9kZXYvbnVsbCcgNz4mLSB8fAogICAgICB7IGVjaG8gJ1ByZXJlcXVpc2l0ZSBpbnN0YWxsYXRpb24gZmFpbGVkOyByZXBlYXQgdGhlIHNhbWUgbGF1bmNoZXIgYWZ0ZXIgY2hlY2tpbmcgY29ubmVjdGl2aXR5Lic7IGV4aXQgMTsgfQogIGRlcHNfcmVhZHkgfHwgeyBlY2hvICdHaXQgb3IgdG11eCBub3QgY29uZmlndXJlZC4nOyBleGl0IDE7IH0KZmkKaWYgW1sgISAtZSBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciAmJiAhIC1MIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIF1dOyB0aGVuCiAgdG1wPSQobWt0ZW1wIC1kIC9yb290Ly5zdHVkaW8tYm9vdHN0cmFwLlhYWFhYWFhYKQogIHRyYXAgJ3JtIC1yZiAtLSAiJHRtcCInIEVYSVQKICB0aW1lb3V0IDE4MHMgZ2l0IGNsb25lIC0tYnJhbmNoIHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiAtLXNpbmdsZS1icmFuY2ggaHR0cHM6Ly9naXRodWIuY29tL3lhcm9zbGF2LWFsZWtzYW5kcm92L2J1c2luZXNzLXN0dWRpby1zdGFydGVyLmdpdCAiJHRtcC9yZXBvIgogIG12IC1UICIkdG1wL3JlcG8iIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyCiAgcm1kaXIgIiR0bXAiCiAgdHJhcCAtIEVYSVQKZmkKY2QgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIKW1sgLXogJChnaXQgc3RhdHVzIC0tcG9yY2VsYWluKSAmJiAkKGNhdCBpbnN0YWxsZXItcHJvdG9jb2wpID09IHJjMi0xIF1dIHx8CiAgeyBlY2hvICdJbnN0YWxsZXIgY2hlY2tvdXQgY2hhbmdlZCBvciBpbmNvbXBhdGlibGUuJzsgZXhpdCAxOyB9CmV4ZWMgNz4mLQpleGVjIGJhc2ggc2V0dXAuc2ggLS1pbnN0YWxsLXNlc3Npb24K | base64 -d)'
$rebootSeen = $false
$verifySeen = $false
$retryCount = 0
$common = @('-F','none','-p','22','-o','StrictHostKeyChecking=yes','-o','ForwardAgent=no','-o','ControlMaster=no','-o','ControlPath=none','-o','ConnectTimeout=10','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=4')
function Save-Diagnostic([int]$Code) {
    $file = Join-Path $HOME 'business-studio-diagnostic.txt'
    $lines = @("client_exit=$Code")
    try {
        $raw = & $sshExe @common @keyopts -o BatchMode=yes -T $target 'cd /root/business-studio-starter && bash setup.sh --install-report' 2>$null
        $result = $LASTEXITCODE
        $lines += @($raw | Where-Object { $_ -cmatch '^(Business Studio RC2 diagnostic|commit=([0-9a-f]{40}|unknown)|stage=(system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|not-started-or-unknown)|worker_exit=([0-9]{1,3}|unknown)|session_service=(active|activating|deactivating|inactive|failed|unknown)|last_error_stage=(preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|unknown)|last_error_code=([0-9]{1,3}|unknown)|(git|tmux|node|docker|gh|caddy|codex|hapi|AGENTS[.]md)=(present|not-in-system-path|not-found))$' })
        if ($result -ne 0) { $lines += 'server_report=unavailable' }
    } catch { $lines += 'server_report=unavailable' }
    Set-Content -LiteralPath $file -Value $lines -Encoding UTF8
    Write-Host "Диагностика: $file"
}
while ($true) {
    & $sshExe @common @keyopts -tt $target $remote
    $rc = $LASTEXITCODE
    if ($rc -eq 0) { Write-Host 'Установочные этапы завершены.'; exit 0 }
    elseif ($rc -eq 75) {
        if ($rebootSeen) { Stop-Install 'Сервер повторно запросил перезагрузку. Проверьте консоль; затем повторите запуск.' }
        $rebootSeen = $true
        Write-Host 'Сервер перезагружается. Подключение будет восстановлено автоматически.'
        Start-Sleep -Seconds 25
        $ready = $false
        for ($i=0; $i -lt 60; $i++) {
            if (Test-SshPort) { $ready=$true; break }
            Start-Sleep -Seconds 3
        }
        if (!$ready) { Save-Diagnostic 75; Stop-Install 'Сервер не ответил. Проверьте панель; повторите эту программу.' }
    }
    elseif ($rc -eq 76) {
        if ($verifySeen) { Stop-Install 'Повторный запрос проверки подключения; остановка.' }
        $verifySeen = $true
        Write-Host 'Создаём новое защищённое подключение.'
    }
    elseif ($rc -eq 77) { Write-Host 'Сессия сохранена. Запустите эту же программу для продолжения.'; exit 0 }
    elseif ($rc -eq 78 -or $rc -eq 255) {
        if ($retryCount -ge 3) { Save-Diagnostic $rc; Stop-Install 'Связь не восстановилась. Повторите ту же команду позже. Не переустанавливайте сервер.' }
        $delay = @(5,15,30)[$retryCount]
        $retryCount++
        Write-Host "Восстановление соединения: попытка $retryCount из 3 через $delay секунд."
        Start-Sleep -Seconds $delay
    }
    else { Save-Diagnostic $rc; Stop-Install "Установка остановилась (код $rc). Не переустанавливайте VPS; передайте диагностический файл и повторите эту программу." }
}
