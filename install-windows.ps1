# Windows PowerShell 5.1+; run as the owner in a normal interactive window.
param([switch]$ChangeAddress)
$ErrorActionPreference = 'Stop'
$mode = if ($ChangeAddress) { 'change' } else { 'install' }
if (Test-Path variable:PSNativeCommandUseErrorActionPreference) { $PSNativeCommandUseErrorActionPreference = $false }
function Stop-Install([string]$Message) { Write-Host $Message -ForegroundColor Red; exit 1 }
$ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
$keygen = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
if (!$ssh -or !$keygen) { Stop-Install 'Не найден OpenSSH Client. Откройте справку по SSH и установите стандартный клиент Windows.' }
$sshExe = $ssh.Source
$keygenExe = $keygen.Source
Write-Host 'Business Studio — установка на новый VPS Ubuntu 24.04. Не используйте рабочий сервер.'
$serverFile = Join-Path $HOME 'business-studio-server.txt'
$lastIp = ''
if (Test-Path -LiteralPath $serverFile -PathType Leaf) {
    if (!((Get-Item -LiteralPath $serverFile -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $lastIp = (Get-Content -LiteralPath $serverFile -Raw).Trim()
        if ($lastIp -notmatch '^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$') { $lastIp = '' }
    }
}
if ($lastIp) {
    $ip = (Read-Host "IP или домен VPS [$lastIp]").Trim()
    if (!$ip) { $ip = $lastIp }
} else { $ip = (Read-Host 'IP или домен вашего VPS').Trim() }
function Test-IPv4([string]$Value) {
    if ($Value -notmatch '^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$') { return $false }
    foreach ($part in $Value.Split('.')) { if ([int]$part -gt 255) { return $false } }
    return $true
}
function Test-Domain([string]$Value) {
    return ($Value.Length -le 253 -and $Value -cmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' -and $Value -notmatch '^[0-9.]+$')
}
function Resolve-One([string]$Value) {
    try {
        $addresses = @(Resolve-DnsName -Name $Value -Type A -DnsOnly -ErrorAction Stop | Where-Object { $_.Type -eq 'A' } | Select-Object -ExpandProperty IPAddress -Unique)
        if ($addresses.Count -eq 1 -and (Test-IPv4 $addresses[0])) { return [string]$addresses[0] }
    } catch {}
    return ''
}
$requested = $ip.ToLowerInvariant()
if (Test-IPv4 $requested) { $ip = $requested }
elseif (Test-Domain $requested) {
    $ip = Resolve-One $requested
    if (!$ip) { Stop-Install 'DNS должен иметь одну запись A. Настройте её или запустите установку по IP.' }
    Write-Host "DNS $requested -> $ip. Проверьте, что это IP вашего VPS."
} else { Stop-Install 'Введите IPv4 или доменное имя без https://, порта и пути.' }
if ((Read-Host 'Это ваш новый сервер (или продолжение этой установки), есть доступ к аварийной консоли? 1 — да, 0 — нет') -ne '1') { Stop-Install 'Установка остановлена.' }
$sshDir = Join-Path $HOME '.ssh'
New-Item -ItemType Directory -Force $sshDir | Out-Null
if ((Get-Item -LiteralPath $sshDir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Install 'Нестандартный каталог SSH; используйте ручную инструкцию.' }
$key = Join-Path $sshDir "business-studio-$ip-ed25519"
$pubPath = "$key.pub"
$new = $false
if (!(Test-Path -LiteralPath $key) -and !(Test-Path -LiteralPath $pubPath)) {
    Write-Host 'На личном защищённом компьютере дополнительный пароль ключа необязателен. При риске чужого доступа защитите ключ парольной фразой.'
    $protect = Read-Host 'Enter — без дополнительного пароля; 1 — защитить ключ'
    if ($protect -eq '1') { & $keygenExe -t ed25519 -a 64 -f $key -C business-studio }
    elseif (!$protect) {
        # Windows PowerShell 5.1 legacy native argument marshalling needs explicit quotes.
        if ($PSVersionTable.PSVersion.Major -lt 7 -or !(Test-Path variable:PSNativeCommandArgumentPassing) -or $PSNativeCommandArgumentPassing -eq 'Legacy') {
            & $keygenExe -t ed25519 -a 64 -f $key -C business-studio -N '""'
        } else { & $keygenExe -t ed25519 -a 64 -f $key -C business-studio -N '' }
    } else { Stop-Install 'Выбор не распознан. Ключ не создан.' }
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
$remote = 'bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEFTQ0lJLW9ubHkgYm9vdHN0cmFwLCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzLgojIFVzaW5nIGEgc2NyaXB0IGZpbGUgZGVzY3JpcHRvciBwcmVzZXJ2ZXMgdGhlIGludGVyYWN0aXZlIFNTSCBpbnB1dC4Kc2V0IC1FZXVvIHBpcGVmYWlsCnVtYXNrIDA3NwpleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlCltbICRFVUlEID09IDAgJiYgLXQgMCAmJiAtdCAxIF1dIHx8IHsgZWNobyAnSW50ZXJhY3RpdmUgcm9vdCBTU0ggcmVxdWlyZWQuJzsgZXhpdCAxOyB9CltbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sgXV0KZXhlYyA3Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC5sb2NrCmZsb2NrIC13IDEyMCA3CmNkIC9yb290Ci4gL2V0Yy9vcy1yZWxlYXNlCltbICRJRCA9PSB1YnVudHUgJiYgJFZFUlNJT05fSUQgPT0gMjQuMDQgJiYgJCh1bmFtZSAtbSkgPT0geDg2XzY0IF1dIHx8CiAgeyBlY2hvICdSZXF1aXJlZDogVWJ1bnR1IDI0LjA0IExUUyB4ODYtNjQuJzsgZXhpdCAxOyB9CltbICQocHMgLXAgMSAtbyBjb21tPSkgPT0gc3lzdGVtZCBdXSB8fCB7IGVjaG8gJ3N5c3RlbWQgaXMgcmVxdWlyZWQuJzsgZXhpdCAxOyB9CmlmIFtbICEgLWUgL3Zhci9saWIvYnVzaW5lc3Mtc3R1ZGlvL2luc3RhbGwtcHJvZ3Jlc3MgXV07IHRoZW4KICBhdmFpbGFibGU9JChkZiAtUGsgLyB8IGF3ayAnTlI9PTIge3ByaW50ICQ0fScpCiAgW1sgJGF2YWlsYWJsZSA9fiBeWzAtOV0rJCAmJiAkYXZhaWxhYmxlIC1nZSA1MjQyODgwIF1dIHx8CiAgICB7IGVjaG8gJ0F0IGxlYXN0IDUgR2lCIGZyZWUgZGlzayBzcGFjZSBpcyByZXF1aXJlZC4nOyBleGl0IDE7IH0KICBwcmludGYgJ1NlcnZlcjogVWJ1bnR1IDI0LjA0IHg4Ni02NDsgQ1BVczogJXM7IGF2YWlsYWJsZSBkaXNrOiAlcyBLaUJcbicgIiQobnByb2MpIiAiJGF2YWlsYWJsZSIKICBpZiBbWyAtciAvcHJvYy9tZW1pbmZvIF1dOyB0aGVuIGF3ayAnL15NZW1Ub3RhbDovIHtwcmludCAiUkFNOiAiIGludCgkMi8xMDI0KSAiIE1pQiJ9JyAvcHJvYy9tZW1pbmZvOyBmaQpmaQppZiBbWyAtZSBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciB8fCAtTCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBdXTsgdGhlbgogIFtbICEgLUwgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgJiYgLWQgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgJiYgLU8gYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgXV0gJiYKICAgIFtbICQoZ2l0IC1DIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyIHN5bWJvbGljLXJlZiAtLXNob3J0IEhFQUQpID09IHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiAmJgogICAgICAgJChnaXQgLUMgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgY29uZmlnIC0tZ2V0IHJlbW90ZS5vcmlnaW4udXJsKSA9PSBodHRwczovL2dpdGh1Yi5jb20veWFyb3NsYXYtYWxla3NhbmRyb3YvYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIuZ2l0IF1dIHx8CiAgICB7IGVjaG8gJ0V4aXN0aW5nIGluc3RhbGxlciBpcyBub3QgYW4gUkMyIGNoZWNrb3V0LiBObyBhdXRvbWF0aWMgbWlncmF0aW9uLic7IGV4aXQgMTsgfQpmaQojIFRoZSBmaXJzdCBBUFQgdHJhbnNhY3Rpb24gYWxzbyBzdXJ2aXZlcyBsb3NzIG9mIGl0cyBTU0ggY2xpZW50LgpkZXBzX3VuaXQ9YnVzaW5lc3Mtc3R1ZGlvLXJjMi1ib290c3RyYXAtZGVwcy5zZXJ2aWNlCmRlcHNfYnVzeSgpIHsKICBjYXNlICIkKHN5c3RlbWN0bCBzaG93ICIkZGVwc191bml0IiAtcCBBY3RpdmVTdGF0ZSAtLXZhbHVlIDI+L2Rldi9udWxsIHx8IHRydWUpIiBpbgogICAgYWN0aXZlfGFjdGl2YXRpbmd8ZGVhY3RpdmF0aW5nfHJlbG9hZGluZykgcmV0dXJuIDAgOzsKICAgICopIHJldHVybiAxIDs7CiAgZXNhYwp9CmRlcHNfcmVhZHkoKSB7CiAgbG9jYWwgcGFja2FnZQogIGZvciBwYWNrYWdlIGluIGdpdCB0bXV4OyBkbwogICAgY29tbWFuZCAtdiAiJHBhY2thZ2UiID4vZGV2L251bGwgfHwgcmV0dXJuIDEKICAgIFtbICQoZHBrZy1xdWVyeSAtVyAtZj0nJHtkYjpTdGF0dXMtU3RhdHVzfScgIiRwYWNrYWdlIiAyPi9kZXYvbnVsbCB8fCB0cnVlKSA9PSBpbnN0YWxsZWQgXV0gfHwgcmV0dXJuIDEKICBkb25lCn0KaWYgZGVwc19idXN5OyB0aGVuCiAgZWNobyAnRXhpc3RpbmcgcHJlcmVxdWlzaXRlIGluc3RhbGxhdGlvbiBpcyBzdGlsbCBydW5uaW5nOyByZWNvbm5lY3RpbmcuLi4nCiAgZm9yICgoaT0wO2k8MzAwO2krKykpOyBkbwogICAgZGVwc19idXN5IHx8IGJyZWFrCiAgICBzbGVlcCAyCiAgZG9uZQogIGlmIGRlcHNfYnVzeTsgdGhlbiBleGl0IDc4OyBmaQpmaQppZiAhIGRlcHNfcmVhZHk7IHRoZW4KICBlY2hvICdQcmVwYXJpbmcgdGhlIHBlcnNpc3RlbnQgaW5zdGFsbGF0aW9uIHNlc3Npb24uLi4nCiAgIyBzeXN0ZW1kIG93bnMgdGhlIEFQVCBwcm9jZXNzLCBldmVuIGlmIHRoZSBTU0ggY2xpZW50IG9yIHRoaXMgd2FpdGVyIGRpZXMuCiAgIyBUaGUgYm9vdHN0cmFwIGZsb2NrIGlzIG5vdCBpbmhlcml0ZWQgYnkgdGhlIHRyYW5zaWVudCBzZXJ2aWNlIG9yIHdhaXRlci4KICBzeXN0ZW1kLXJ1biAtLXF1aWV0IC0td2FpdCAtLWNvbGxlY3QgLS11bml0PSIkZGVwc191bml0IiAtLXByb3BlcnR5PVR5cGU9ZXhlYyBcCiAgICAtLXByb3BlcnR5PUtpbGxNb2RlPWNvbnRyb2wtZ3JvdXAgXAogICAgL2Jpbi9iYXNoIC1ldWMgJ2V4cG9ydCBERUJJQU5fRlJPTlRFTkQ9bm9uaW50ZXJhY3RpdmU7IGFwdC1nZXQgLW8gRFBrZzo6TG9jazo6VGltZW91dD0zMDAgLW8gQVBUOjpVcGRhdGU6OkVycm9yLU1vZGU9YW55IC1vIEFjcXVpcmU6OlJldHJpZXM9MiB1cGRhdGUgPC9kZXYvbnVsbDsgYXB0LWdldCAtbyBEUGtnOjpMb2NrOjpUaW1lb3V0PTMwMCAteSAtLW5vLXJlbW92ZSBpbnN0YWxsIGdpdCB0bXV4IDwvZGV2L251bGwnIDc+Ji0gfHwKICAgICAgeyBlY2hvICdQcmVyZXF1aXNpdGUgaW5zdGFsbGF0aW9uIGZhaWxlZDsgcmVwZWF0IHRoZSBzYW1lIGxhdW5jaGVyIGFmdGVyIGNoZWNraW5nIGNvbm5lY3Rpdml0eS4nOyBleGl0IDE7IH0KICBkZXBzX3JlYWR5IHx8IHsgZWNobyAnR2l0IG9yIHRtdXggbm90IGNvbmZpZ3VyZWQuJzsgZXhpdCAxOyB9CmZpCmlmIFtbICEgLWUgYnVzaW5lc3Mtc3R1ZGlvLXN0YXJ0ZXIgJiYgISAtTCBidXNpbmVzcy1zdHVkaW8tc3RhcnRlciBdXTsgdGhlbgogIHRtcD0kKG1rdGVtcCAtZCAvcm9vdC8uc3R1ZGlvLWJvb3RzdHJhcC5YWFhYWFhYWCkKICB0cmFwICdybSAtcmYgLS0gIiR0bXAiJyBFWElUCiAgdGltZW91dCAxODBzIGdpdCBjbG9uZSAtLWJyYW5jaCByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzIgLS1zaW5nbGUtYnJhbmNoIGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgIiR0bXAvcmVwbyIKICBtdiAtVCAiJHRtcC9yZXBvIiBidXNpbmVzcy1zdHVkaW8tc3RhcnRlcgogIHJtZGlyICIkdG1wIgogIHRyYXAgLSBFWElUCmZpCmNkIGJ1c2luZXNzLXN0dWRpby1zdGFydGVyCltbIC16ICQoZ2l0IHN0YXR1cyAtLXBvcmNlbGFpbikgJiYgJChjYXQgaW5zdGFsbGVyLXByb3RvY29sKSA9PSByYzItMSBdXSB8fAogIHsgZWNobyAnSW5zdGFsbGVyIGNoZWNrb3V0IGNoYW5nZWQgb3IgaW5jb21wYXRpYmxlLic7IGV4aXQgMTsgfQpleGVjIDc+Ji0KZXhwb3J0IEJVU0lORVNTX1NUVURJT19CUk9XU0VSX0hBTkRPRkY9MQojIFRoZSBsb2NhbCBjbGllbnQgc3VwcGxpZXMgb25seSB2YWxpZGF0ZWQgQVNDSUkgaG9zdG5hbWUgYW5kIGFuIGV4cGxpY2l0IG1vZGUuCmV4cG9ydCBCVVNJTkVTU19TVFVESU9fUkVRVUVTVEVEX0hPU1Q9IiR7MTotfSIgQlVTSU5FU1NfU1RVRElPX1NFU1NJT05fTU9ERT0iJHsyOi1pbnN0YWxsfSIKY2FzZSAiJEJVU0lORVNTX1NUVURJT19TRVNTSU9OX01PREUiIGluIGluc3RhbGx8Y2hhbmdlKSA7OyAqKSBleGl0IDEgOzsgZXNhYwpleGVjIGJhc2ggc2V0dXAuc2ggLS1pbnN0YWxsLXNlc3Npb24K | base64 -d)'
$remote = "$remote $requested $mode"
# Remember only the verified IP. Never store a password or token here.
if (!(Test-Path -LiteralPath $serverFile) -or ((Test-Path -LiteralPath $serverFile -PathType Leaf) -and !((Get-Item -LiteralPath $serverFile -Force).Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    try { Set-Content -LiteralPath $serverFile -Value $ip -Encoding ASCII } catch { Write-Host 'Не удалось сохранить IP; продолжим без сохранения.' }
}
function Open-Local([string]$Address) {
    try { Start-Process -FilePath $Address -ErrorAction Stop } catch { Write-Host "Откройте вручную: $Address" }
}
$rebootSeen = $false
$verifySeen = $false
$browserCodex = $false
$browserGithub = $false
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
    Open-Local $file
}
while ($true) {
    & $sshExe @common @keyopts -tt $target $remote
    $rc = $LASTEXITCODE
    if ($rc -eq 0) {
        Write-Host 'Операция завершена.'
        $actual = ''
        try {
            $value = @(& $sshExe @common @keyopts -o BatchMode=yes -T $target 'cd /root/business-studio-starter && bash setup.sh --address-info' 2>$null)
            if ($LASTEXITCODE -eq 0 -and $value.Count -eq 1) { $actual = [string]$value[0] }
        } catch {}
        if ($actual -eq $ip -or ((Test-Domain $actual) -and (Resolve-One $actual) -eq $ip)) { Open-Local "https://$actual" }
        else { Write-Host 'Откройте подтверждённый адрес Studio, показанный в терминале.' }
        exit 0
    }
    elseif ($rc -eq 79) {
        if ($browserCodex) { Stop-Install 'Повторный запрос открытия ChatGPT. Повторите запуск.' }
        $browserCodex = $true
        Open-Local 'https://auth.openai.com/codex/device'
    }
    elseif ($rc -eq 80) {
        if ($browserGithub) { Stop-Install 'Повторный запрос открытия GitHub. Повторите запуск.' }
        $browserGithub = $true
        Open-Local 'https://github.com/settings/personal-access-tokens/new?name=Business%20Studio&expires_in=none&contents=write&repository_creation=write'
    }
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
