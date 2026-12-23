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
if ($ChangeAddress) { Write-Host 'Business Studio — смена адреса завершённой RC1 или RC2. Не переустанавливаем платформу.' }
else { Write-Host 'Business Studio — установка на новый VPS Ubuntu 24.04. Не используйте рабочий сервер.' }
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
$confirmText = if ($ChangeAddress) { 'Это ваш сервер с завершённой RC1/RC2, есть доступ к аварийной консоли? 1 — да, 0 — нет' } else { 'Это ваш новый сервер (или продолжение этой установки), есть доступ к аварийной консоли? 1 — да, 0 — нет' }
if ((Read-Host $confirmText) -ne '1') { Stop-Install 'Операция остановлена.' }
$sshDir = Join-Path $HOME '.ssh'
New-Item -ItemType Directory -Force $sshDir | Out-Null
if ((Get-Item -LiteralPath $sshDir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Install 'Нестандартный каталог SSH; используйте ручную инструкцию.' }
$key = Join-Path $sshDir "business-studio-$ip-ed25519"
$pubPath = "$key.pub"
$new = $false
if (!(Test-Path -LiteralPath $key) -and !(Test-Path -LiteralPath $pubPath)) {
    Write-Host 'На личном защищённом компьютере дополнительный пароль ключа необязателен. При риске чужого доступа защитите ключ парольной фразой.'
    $protect = Read-Host 'Enter — без дополнительного пароля; 1 — защитить ключ'
    if ($protect -eq '1') { & $keygenExe -q -t ed25519 -a 64 -f $key -C business-studio }
    elseif (!$protect) {
        # Windows PowerShell 5.1 legacy native argument marshalling needs explicit quotes.
        if ($PSVersionTable.PSVersion.Major -lt 7 -or !(Test-Path variable:PSNativeCommandArgumentPassing) -or $PSNativeCommandArgumentPassing -eq 'Legacy') {
            & $keygenExe -q -t ed25519 -a 64 -f $key -C business-studio -N '""'
        } else { & $keygenExe -q -t ed25519 -a 64 -f $key -C business-studio -N '' }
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
$commonBase = @('-F','none','-p','22','-o','ForwardAgent=no','-o','ControlMaster=no','-o','ControlPath=none','-o','ConnectTimeout=10','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=4')
# Pin a verified replacement only for this installer/IP. Preserve the user's
# ordinary known_hosts file, including entries for unrelated connections.
$hostPin = Join-Path $sshDir "business-studio-$ip-hostkey"
$hostOpts = @('-o','UpdateHostKeys=no')
$hostPolicy = 'ask'
function Get-HostPinItem {
    $item = Get-Item -LiteralPath $hostPin -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) { Stop-Install 'Нестандартный файл ключа сервера; остановка.' }
    return $item
}
function Use-HostPin {
    if (!(Get-HostPinItem)) { Stop-Install 'Файл проверенного ключа сервера не найден; остановка.' }
    # The SSH client expands ~ itself, so paths with spaces work in PS 5.1 too.
    $script:hostOpts = @('-o',"UserKnownHostsFile=~/.ssh/business-studio-$ip-hostkey",'-o','GlobalKnownHostsFile=none','-o','HostKeyAlgorithms=ssh-ed25519','-o','UpdateHostKeys=no')
    $script:hostPolicy = 'yes'
}
function Recover-HostKey {
    $ErrorActionPreference = 'Continue' # Native stderr is expected during keyscan.
    Write-Host 'Ключ SSH-сервера изменился. Такое бывает после переустановки Ubuntu.'
    Write-Host 'Если вы не переустанавливали сервер и не согласовывали замену ключа, остановитесь и обратитесь к провайдеру.'
    Write-Host "Если замена ожидаема, откройте аварийную консоль VPS $ip в панели провайдера и выполните:"
    Write-Host "ssh-keygen -E sha256 -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print `$2}'"
    $expected = (Read-Host 'Вставьте полученный в консоли отпечаток SHA256 (Enter — остановить)').Trim()
    if ($expected -cnotmatch '^SHA256:[A-Za-z0-9+/]{43}$') { Stop-Install 'Проверка не подтверждена. Ключ сервера не изменён.' }
    $scan = Get-Command ssh-keyscan.exe -ErrorAction SilentlyContinue
    if (!$scan) { Stop-Install 'Не найден ssh-keyscan; используйте справку SSH.' }
    $rows = @(& $scan.Source -T 5 -p 22 -t ed25519 $ip 2>$null)
    if ($LASTEXITCODE -ne 0 -or $rows.Count -ne 1 -or $rows[0] -cnotmatch ('^' + [regex]::Escape($ip) + ' ssh-ed25519 [A-Za-z0-9+/=]+$')) { Stop-Install 'Не удалось однозначно определить ключ сервера; проверьте доступность VPS.' }
    $tmp = Join-Path $sshDir ('.studio-hostkey-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType File -Path $tmp -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath $tmp -Value $rows[0] -Encoding ASCII -ErrorAction Stop
        $info = @(& $keygenExe -E sha256 -lf $tmp 2>$null)
        if ($LASTEXITCODE -ne 0 -or $info.Count -ne 1) { Stop-Install 'Не удалось вычислить отпечаток ключа.' }
        $fingerprint = ($info[0] -split '\s+')[1]
        if ($fingerprint -cne $expected) { Stop-Install 'Отпечаток не совпал. Подключение остановлено; проверьте адрес и консоль провайдера. Старый ключ сохранён.' }
        if (Get-HostPinItem) { [IO.File]::Replace($tmp,$hostPin,($tmp + '.previous')) }
        else { [IO.File]::Move($tmp,$hostPin) }
    } catch { Stop-Install 'Не удалось сохранить проверенный ключ сервера; остановка.' }
    finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    Write-Host 'Отпечаток совпал. Новый проверенный ключ сохранён для Business Studio; продолжаем установку.'
}
function Get-HostKeyProbe {
    $ErrorActionPreference = 'Continue'
    # No password, private key, agent identity, or other credential is offered.
    $output = @(& $sshExe @commonBase @hostOpts -o StrictHostKeyChecking=yes -o BatchMode=yes -o PreferredAuthentications=none -o PubkeyAuthentication=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o GSSAPIAuthentication=no -o HostbasedAuthentication=no -o UpdateHostKeys=no -T $target exit 2>&1)
    return ($output -join "`n")
}
$keyopts = @('-i',$key,'-o','IdentitiesOnly=yes','-o','PreferredAuthentications=publickey','-o','PasswordAuthentication=no','-o','KbdInteractiveAuthentication=no')
$target = "root@$ip"
if (Get-HostPinItem) { Use-HostPin }
$probe = Get-HostKeyProbe
if ($probe -cmatch 'REVOKED HOST KEY DETECTED') { Stop-Install 'Ключ сервера отозван. Не продолжайте подключение; обратитесь к провайдеру.' }
elseif ($probe -cmatch 'REMOTE HOST IDENTIFICATION HAS CHANGED') { Recover-HostKey; Use-HostPin }
$common = $commonBase + $hostOpts + @('-o',"StrictHostKeyChecking=$hostPolicy")
# After any failed credential attempt, require a fresh strict probe before
# retrying with any other credential. No prompts or credentials in the probe.
function Confirm-TrustedHost {
    $probe = Get-HostKeyProbe
    if ($probe -cmatch 'REMOTE HOST IDENTIFICATION HAS CHANGED|REVOKED HOST KEY DETECTED|Host key verification failed' -or $probe -cnotmatch 'Permission denied') {
        Stop-Install 'Не удалось подтвердить безопасное подключение. Проверьте адрес, доступность и отпечаток сервера; затем повторите запуск. Установка защиты не начата.'
    }
    $script:common = $commonBase + $hostOpts + @('-o','StrictHostKeyChecking=yes')
}
$connected = $false
if (!$new) {
    Write-Host 'Проверяем существующий ключ. Если ранее установили пароль для ключа, введите его при запросе.'
    & $sshExe @common @keyopts -T $target 'id -u | grep -qx 0'
    $connected = ($LASTEXITCODE -eq 0)
    if (!$connected -and !$ChangeAddress) { Confirm-TrustedHost }
}
# New installs go straight to the initial password. Keep the explicit
# choice for maintenance, where password login is normally disabled.
$manual = $false
if ($ChangeAddress -and !$connected) {
    $reply = Read-Host '1 — добавить ключ вручную; 2 — подключиться по паролю root; 0 — остановить'
    if ($reply -eq '1') { $manual = $true }
    elseif ($reply -ne '2') { Stop-Install 'Операция остановлена.' }
}
while (!$connected) {
    if (!$manual) {
        Write-Host 'Подключаемся к серверу. При первом входе сверьте отпечаток по аварийной консоли провайдера и подтвердите только свой сервер.'
        Write-Host 'Введите первоначальный пароль root от провайдера (символы не отображаются). Если пароля нет, нажмите Enter при запросе пароля.'
        $remote = "set -eu; umask 077; id -u | grep -qx 0; test ! -L /root/.ssh; test ! -L /root/.ssh/authorized_keys; install -d -m 700 /root/.ssh; touch /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys; chown root:root /root/.ssh /root/.ssh/authorized_keys; grep -Fxq '$pub' /root/.ssh/authorized_keys || printf '\n%s\n' '$pub' >> /root/.ssh/authorized_keys"
        & $sshExe @common -o PubkeyAuthentication=no -o 'PreferredAuthentications=password,keyboard-interactive' -o NumberOfPasswordPrompts=1 -tt $target $remote
        if ($LASTEXITCODE -eq 0) {
            # Successful authentication must have verified the host key.
            $common = $commonBase + $hostOpts + @('-o','StrictHostKeyChecking=yes')
            & $sshExe @common @keyopts -T $target 'id -u | grep -qx 0'
            $connected = ($LASTEXITCODE -eq 0)
        }
        if ($connected) { break }
        # Fallback is allowed only on a reachable, already trusted host.
        Confirm-TrustedHost
        Write-Host 'Не удалось подключиться автоматически.'
        $reply = Read-Host 'Enter — повторить ввод пароля; 1 — добавить ключ вручную; 0 — остановить'
        if (!$reply) { continue }
        if ($reply -ne '1') { Stop-Install 'Установка остановлена.' }
        $manual = $true
    }
    Write-Host 'Публичный ключ для панели провайдера:'
    Write-Host $pub
    try { Set-Clipboard -Value $pub; Write-Host 'Ключ скопирован.' } catch { Write-Host 'Скопируйте строку ключа вручную.' }
    $null = Read-Host 'Добавьте ключ для root именно на этот VPS, затем нажмите Enter'
    & $sshExe @common @keyopts -T $target 'id -u | grep -qx 0'
    if ($LASTEXITCODE -ne 0) { Stop-Install 'Вход по ключу не подтверждён. Установка защиты не начата.' }
    $connected = $true
}
function Test-SshPort {
    $tcp = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $tcp.ConnectAsync($ip,22)
        return ($task.Wait(2000) -and $tcp.Connected)
    } catch { return $false }
    finally { $tcp.Dispose() }
}
$remote = 'bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEJvb3RzdHJhcCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzIChVVEYtOCkuCiMgVXNpbmcgYSBzY3JpcHQgZmlsZSBkZXNjcmlwdG9yIHByZXNlcnZlcyB0aGUgaW50ZXJhY3RpdmUgU1NIIGlucHV0LgpzZXQgLUVldW8gcGlwZWZhaWwKdW1hc2sgMDc3CmV4cG9ydCBERUJJQU5fRlJPTlRFTkQ9bm9uaW50ZXJhY3RpdmUKW1sgJEVVSUQgPT0gMCAmJiAtdCAwICYmIC10IDEgXV0gfHwgeyBlY2hvICdJbnRlcmFjdGl2ZSByb290IFNTSCByZXF1aXJlZC4nOyBleGl0IDE7IH0KW1sgISAtTCAvcnVuL2xvY2svYnVzaW5lc3Mtc3R1ZGlvLXJjMi1ib290c3RyYXAubG9jayBdXQpleGVjIDc+L3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sKZmxvY2sgLXcgMTIwIDcKY2QgL3Jvb3QKbW9kZT0kezI6LWluc3RhbGx9CmNhc2UgIiRtb2RlIiBpbiBpbnN0YWxsfGNoYW5nZSkgOzsgKikgZXhpdCAxIDs7IGVzYWMKIyBPbmx5IGFsbG93IHRoZSBrbm93biBjbGVhbiBvcmlnaW5hbCBjaGVja291dCBhbmQgYSBwcml2YXRlIGNvbXBsZXRlZCBtYXJrZXIuCmNvbXBsZXRlZF9pbnN0YWxsKCkgewogIGxvY2FsIHN0YXRlPSQxCiAgW1sgLWQgJHN0YXRlICYmICEgLUwgJHN0YXRlICYmICQoc3RhdCAtYyAnJXU6JWEnICIkc3RhdGUiKSA9PSAwOjcwMCAmJgogICAgIC1mICRzdGF0ZS9pbnN0YWxsLXByb2dyZXNzICYmICEgLUwgJHN0YXRlL2luc3RhbGwtcHJvZ3Jlc3MgJiYKICAgICAkKHN0YXQgLWMgJyV1OiVhJyAiJHN0YXRlL2luc3RhbGwtcHJvZ3Jlc3MiKSA9PSAwOjYwMCAmJgogICAgICQoY2F0ICIkc3RhdGUvaW5zdGFsbC1wcm9ncmVzcyIpID09IGNvbXBsZXRlICYmCiAgICAgLWYgJHN0YXRlL2h0dHBzLW9yaWdpbiAmJiAhIC1MICRzdGF0ZS9odHRwcy1vcmlnaW4gJiYKICAgICAkKHN0YXQgLWMgJyV1OiVhJyAiJHN0YXRlL2h0dHBzLW9yaWdpbiIpID09IDA6NjAwIF1dCn0KY2hlY2tlZF9icmFuY2goKSB7CiAgbG9jYWwgcGF0aD0kMQogIFtbIC1kICRwYXRoICYmICEgLUwgJHBhdGggJiYgLU8gJHBhdGggJiYgLWQgJHBhdGgvLmdpdCAmJiAhIC1MICRwYXRoLy5naXQgXV0gfHwgcmV0dXJuIDEKICBbWyAkKGdpdCAtQyAiJHBhdGgiIGNvbmZpZyAtLWdldCByZW1vdGUub3JpZ2luLnVybCkgPT0gaHR0cHM6Ly9naXRodWIuY29tL3lhcm9zbGF2LWFsZWtzYW5kcm92L2J1c2luZXNzLXN0dWRpby1zdGFydGVyLmdpdCAmJgogICAgIC16ICQoZ2l0IC1DICIkcGF0aCIgc3RhdHVzIC0tcG9yY2VsYWluKSBdXSB8fCByZXR1cm4gMQogIGdpdCAtQyAiJHBhdGgiIHN5bWJvbGljLXJlZiAtLXNob3J0IEhFQUQKfQpjaG9vc2VfY2hlY2tvdXQoKSB7CiAgbG9jYWwgcm9vdD0kMSBzdGF0ZT0kMiBtb2RlPSQzIHByaW1hcnk9IiQxL2J1c2luZXNzLXN0dWRpby1zdGFydGVyIiBjdXJyZW50CiAgaWYgW1sgJG1vZGUgPT0gY2hhbmdlIF1dOyB0aGVuCiAgICBjb21wbGV0ZWRfaW5zdGFsbCAiJHN0YXRlIiB8fCB7IGVjaG8gJ0FkZHJlc3MgY2hhbmdlIHJlcXVpcmVzIGEgY29tcGxldGVkIHN0YW5kYXJkIFJDMSBvciBSQzIgaW5zdGFsbGF0aW9uLicgPiYyOyByZXR1cm4gMTsgfQogIGZpCiAgaWYgW1sgISAtZSAkcHJpbWFyeSAmJiAhIC1MICRwcmltYXJ5IF1dOyB0aGVuCiAgICBbWyAkbW9kZSA9PSBpbnN0YWxsIF1dIHx8IHJldHVybiAxCiAgICBwcmludGYgJyVzXG4nICIkcHJpbWFyeSIKICAgIHJldHVybgogIGZpCiAgY3VycmVudD0kKGNoZWNrZWRfYnJhbmNoICIkcHJpbWFyeSIpIHx8IHsgZWNobyAnT3JpZ2luYWwgaW5zdGFsbGVyIGNoZWNrb3V0IGlzIG5vdCBjbGVhbiBvciB0cnVzdGVkLicgPiYyOyByZXR1cm4gMTsgfQogIGNhc2UgIiRjdXJyZW50OiRtb2RlIiBpbgogICAgcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyOmluc3RhbGx8cmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyOmNoYW5nZSkKICAgICAgcHJpbnRmICclc1xuJyAiJHByaW1hcnkiIDs7CiAgICByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzE6Y2hhbmdlKQogICAgICBwcmludGYgJyVzXG4nICIkcm9vdC9idXNpbmVzcy1zdHVkaW8tbWFpbnRlbmFuY2UtcmMyIiA7OwogICAgKikgZWNobyAnRXhpc3RpbmcgaW5zdGFsbGVyIGlzIG5vdCBjb21wYXRpYmxlIHdpdGggdGhpcyBtb2RlLiBObyBhdXRvbWF0aWMgcmVpbnN0YWxsYXRpb24uJyA+JjI7IHJldHVybiAxIDs7CiAgZXNhYwp9CmNoZWNrb3V0PSQoY2hvb3NlX2NoZWNrb3V0IC9yb290IC92YXIvbGliL2J1c2luZXNzLXN0dWRpbyAiJG1vZGUiKSB8fCBleGl0IDEKaWYgW1sgJGNoZWNrb3V0ID09IC9yb290L2J1c2luZXNzLXN0dWRpby1tYWludGVuYW5jZS1yYzIgXV07IHRoZW4KICBlY2hvICdDb21wbGV0ZWQgUkMxOiB1c2luZyBhIHNlcGFyYXRlIFJDMiBtYWludGVuYW5jZSBjaGVja291dC4nCmZpCmlmIFtbIC1lICRjaGVja291dCB8fCAtTCAkY2hlY2tvdXQgXV07IHRoZW4KICBbWyAkKGNoZWNrZWRfYnJhbmNoICIkY2hlY2tvdXQiKSA9PSByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzIgXV0gfHwKICAgIHsgZWNobyAnTWFpbnRlbmFuY2UgY2hlY2tvdXQgaXMgbm90IGNsZWFuIG9yIHRydXN0ZWQuJzsgZXhpdCAxOyB9CmZpCmlmIFtbICRtb2RlID09IGNoYW5nZSBdXTsgdGhlbgogIFtbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1pbnN0YWxsLmxvY2sgXV0KICBpZiAhIGZsb2NrIC1uIC9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrIHRydWU7IHRoZW4KICAgIGlmICEgdG11eCAtUyAvcnVuL2J1c2luZXNzLXN0dWRpby1yYzIvdG11eC5zb2NrIGhhcy1zZXNzaW9uIC10ICc9aW5zdGFsbCcgMj4vZGV2L251bGw7IHRoZW4KICAgICAgZWNobyAnQW5vdGhlciBpbnN0YWxsZXIgaXMgYWN0aXZlLiBGaW5pc2ggaXQgYmVmb3JlIGFkZHJlc3MgY2hhbmdlLicKICAgICAgZXhpdCAxCiAgICBmaQogIGZpCmZpCi4gL2V0Yy9vcy1yZWxlYXNlCltbICRJRCA9PSB1YnVudHUgJiYgJFZFUlNJT05fSUQgPT0gMjQuMDQgJiYgJCh1bmFtZSAtbSkgPT0geDg2XzY0IF1dIHx8CiAgeyBlY2hvICdSZXF1aXJlZDogVWJ1bnR1IDI0LjA0IExUUyB4ODYtNjQuJzsgZXhpdCAxOyB9CltbICQocHMgLXAgMSAtbyBjb21tPSkgPT0gc3lzdGVtZCBdXSB8fCB7IGVjaG8gJ3N5c3RlbWQgaXMgcmVxdWlyZWQuJzsgZXhpdCAxOyB9CmlmIFtbICEgLWUgL3Zhci9saWIvYnVzaW5lc3Mtc3R1ZGlvL2luc3RhbGwtcHJvZ3Jlc3MgXV07IHRoZW4KICBhdmFpbGFibGU9JChkZiAtUGsgLyB8IGF3ayAnTlI9PTIge3ByaW50ICQ0fScpCiAgW1sgJGF2YWlsYWJsZSA9fiBeWzAtOV0rJCAmJiAkYXZhaWxhYmxlIC1nZSA1MjQyODgwIF1dIHx8CiAgICB7IGVjaG8gJ0F0IGxlYXN0IDUgR2lCIGZyZWUgZGlzayBzcGFjZSBpcyByZXF1aXJlZC4nOyBleGl0IDE7IH0KICBwcmludGYgJyVzXG4nICfQn9GA0L7QstC10YDQutCwIFVidW50dSDQuCDRgdCy0L7QsdC+0LTQvdC+0LPQviDQvNC10YHRgtCwINC/0YDQvtC50LTQtdC90LAuJwpmaQojIFRoZSBmaXJzdCBBUFQgdHJhbnNhY3Rpb24gYWxzbyBzdXJ2aXZlcyBsb3NzIG9mIGl0cyBTU0ggY2xpZW50LgpkZXBzX3VuaXQ9YnVzaW5lc3Mtc3R1ZGlvLXJjMi1ib290c3RyYXAtZGVwcy5zZXJ2aWNlCmRlcHNfYnVzeSgpIHsKICBjYXNlICIkKHN5c3RlbWN0bCBzaG93ICIkZGVwc191bml0IiAtcCBBY3RpdmVTdGF0ZSAtLXZhbHVlIDI+L2Rldi9udWxsIHx8IHRydWUpIiBpbgogICAgYWN0aXZlfGFjdGl2YXRpbmd8ZGVhY3RpdmF0aW5nfHJlbG9hZGluZykgcmV0dXJuIDAgOzsKICAgICopIHJldHVybiAxIDs7CiAgZXNhYwp9CmRlcHNfcmVhZHkoKSB7CiAgbG9jYWwgcGFja2FnZQogIGZvciBwYWNrYWdlIGluIGdpdCB0bXV4IHB5dGhvbjM7IGRvCiAgICBjb21tYW5kIC12ICIkcGFja2FnZSIgPi9kZXYvbnVsbCB8fCByZXR1cm4gMQogICAgW1sgJChkcGtnLXF1ZXJ5IC1XIC1mPScke2RiOlN0YXR1cy1TdGF0dXN9JyAiJHBhY2thZ2UiIDI+L2Rldi9udWxsIHx8IHRydWUpID09IGluc3RhbGxlZCBdXSB8fCByZXR1cm4gMQogIGRvbmUKfQppZiBkZXBzX2J1c3k7IHRoZW4KICBlY2hvICfQn9C+0LTQs9C+0YLQvtCy0LrQsCDRgdC10YDQstC10YDQsCDQtdGJ0ZEg0LLRi9C/0L7Qu9C90Y/QtdGC0YHRjy4g0J/QvtC00L7QttC00LjRgtC1LicKICBmb3IgKChpPTA7aTwzMDA7aSsrKSk7IGRvCiAgICBkZXBzX2J1c3kgfHwgYnJlYWsKICAgIHNsZWVwIDIKICBkb25lCiAgaWYgZGVwc19idXN5OyB0aGVuIGV4aXQgNzg7IGZpCmZpCmlmICEgZGVwc19yZWFkeTsgdGhlbgogIGVjaG8gJ9Cf0L7QtNCz0L7RgtCw0LLQu9C40LLQsNC10Lwg0YHQtdGA0LLQtdGALiDQrdGC0L4g0LzQvtC20LXRgiDQt9Cw0L3Rj9GC0Ywg0L3QtdGB0LrQvtC70YzQutC+INC80LjQvdGD0YIuJwogICMgc3lzdGVtZCBvd25zIHRoZSBBUFQgcHJvY2VzcywgZXZlbiBpZiB0aGUgU1NIIGNsaWVudCBvciB0aGlzIHdhaXRlciBkaWVzLgogICMgVGhlIGJvb3RzdHJhcCBmbG9jayBpcyBub3QgaW5oZXJpdGVkIGJ5IHRoZSB0cmFuc2llbnQgc2VydmljZSBvciB3YWl0ZXIuCiAgc3lzdGVtZC1ydW4gLS1xdWlldCAtLXdhaXQgLS1jb2xsZWN0IC0tdW5pdD0iJGRlcHNfdW5pdCIgLS1wcm9wZXJ0eT1UeXBlPWV4ZWMgXAogICAgLS1wcm9wZXJ0eT1LaWxsTW9kZT1jb250cm9sLWdyb3VwIFwKICAgIC9iaW4vYmFzaCAtZXVjICdleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlOyBhcHQtZ2V0IC1vIERQa2c6OkxvY2s6OlRpbWVvdXQ9MzAwIC1vIEFQVDo6VXBkYXRlOjpFcnJvci1Nb2RlPWFueSAtbyBBY3F1aXJlOjpSZXRyaWVzPTIgdXBkYXRlIDwvZGV2L251bGw7IGlmIFtbICQxID09IGNoYW5nZSBdXTsgdGhlbiBwbGFuPSQoYXB0LWdldCAtcyAtLW5vLXJlbW92ZSAtLW5vLXVwZ3JhZGUgaW5zdGFsbCBnaXQgdG11eCBweXRob24zIDwvZGV2L251bGwpOyBpZiBncmVwIC1FcSAiXkluc3QgW14gXSsgXFt8XlJlbXYgIiA8PDwgIiRwbGFuIjsgdGhlbiBlY2hvICJQcmVyZXF1aXNpdGVzIHdvdWxkIHVwZGF0ZSBleGlzdGluZyBwYWNrYWdlczsgbWFpbnRlbmFuY2Ugc3RvcHBlZC4iOyBleGl0IDE7IGZpOyBmaTsgYXB0LWdldCAtbyBEUGtnOjpMb2NrOjpUaW1lb3V0PTMwMCAteSAtLW5vLXJlbW92ZSAtLW5vLXVwZ3JhZGUgaW5zdGFsbCBnaXQgdG11eCBweXRob24zIDwvZGV2L251bGwnIGJhc2ggIiRtb2RlIiA3PiYtID4vZGV2L251bGwgMj4mMSB8fAogICAgICB7IGVjaG8gJ1ByZXJlcXVpc2l0ZSBpbnN0YWxsYXRpb24gZmFpbGVkOyByZXBlYXQgdGhlIHNhbWUgbGF1bmNoZXIgYWZ0ZXIgY2hlY2tpbmcgY29ubmVjdGl2aXR5Lic7IGV4aXQgMTsgfQogIGRlcHNfcmVhZHkgfHwgeyBlY2hvICdHaXQgb3IgdG11eCBub3QgY29uZmlndXJlZC4nOyBleGl0IDE7IH0KZmkKaWYgW1sgISAtZSAkY2hlY2tvdXQgJiYgISAtTCAkY2hlY2tvdXQgXV07IHRoZW4KICBbWyAhIC1lIC92YXIvbGliL2J1c2luZXNzLXN0dWRpby9hZGRyZXNzLWNoYW5nZS1wZW5kaW5nIF1dIHx8CiAgICB7IGVjaG8gJ1BlbmRpbmcgYWRkcmVzcyB0cmFuc2FjdGlvbjsgb3JpZ2luYWwgbWFpbnRlbmFuY2UgY2hlY2tvdXQgaXMgbWlzc2luZy4gRG8gbm90IG92ZXJ3cml0ZSBpdC4nOyBleGl0IDE7IH0KICB0bXA9JChta3RlbXAgLWQgL3Jvb3QvLnN0dWRpby1ib290c3RyYXAuWFhYWFhYWFgpCiAgdHJhcCAncm0gLXJmIC0tICIkdG1wIicgRVhJVAogIGVjaG8gJ9Ch0LrQsNGH0LjQstCw0LXQvCDRg9GB0YLQsNC90L7QstGJ0LjQuiBCdXNpbmVzcyBTdHVkaW8uJwogIHRpbWVvdXQgMTgwcyBnaXQgY2xvbmUgLS1xdWlldCAtLWJyYW5jaCByZWxlYXNlL3Jvb3RsZXNzLWluc3RhbGxlci1yYzIgLS1zaW5nbGUtYnJhbmNoIGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgIiR0bXAvcmVwbyIKICBtdiAtVCAiJHRtcC9yZXBvIiAiJGNoZWNrb3V0IgogIHJtZGlyICIkdG1wIgogIHRyYXAgLSBFWElUCmZpCmNkICIkY2hlY2tvdXQiCltbIC16ICQoZ2l0IHN0YXR1cyAtLXBvcmNlbGFpbikgJiYgJChjYXQgaW5zdGFsbGVyLXByb3RvY29sKSA9PSByYzItMSBdXSB8fAogIHsgZWNobyAnSW5zdGFsbGVyIGNoZWNrb3V0IGNoYW5nZWQgb3IgaW5jb21wYXRpYmxlLic7IGV4aXQgMTsgfQojIEV4cGxpY2l0IG1haW50ZW5hbmNlIG1heSBmZXRjaCBvbmx5IGNvbXBhdGlibGUgaW5zdGFsbGVyIGNvZGUgb24gYSBjb21wbGV0ZWQKIyBSQzIsIGV2ZW4gaWYgaXRzIG9sZCBpbnN0YWxsLXNlc3Npb24uc2ggZG9lcyBub3Qga25vdyB0aGUgbmV3IG1vZGUuCmlmIFtbICRtb2RlID09IGNoYW5nZSAmJiAhIC1lIC92YXIvbGliL2J1c2luZXNzLXN0dWRpby9hZGRyZXNzLWNoYW5nZS1wZW5kaW5nIF1dOyB0aGVuCiAgcnVuPS9ydW4vYnVzaW5lc3Mtc3R1ZGlvLXJjMgogIFtbICEgLUwgJHJ1biBdXQogIGluc3RhbGwgLWQgLW8gcm9vdCAtZyByb290IC1tIDcwMCAiJHJ1biIKICBbWyAhIC1MICRydW4vbGF1bmNoLmxvY2sgJiYgISAtTCAvcnVuL2xvY2svYnVzaW5lc3Mtc3R1ZGlvLWluc3RhbGwubG9jayBdXQogIGV4ZWMgOD4iJHJ1bi9sYXVuY2gubG9jayIKICBmbG9jayAtdyAzMCA4CiAgc2VydmljZT0kKHN5c3RlbWN0bCBzaG93IGJ1c2luZXNzLXN0dWRpby1yYzItc2Vzc2lvbi5zZXJ2aWNlIC1wIEFjdGl2ZVN0YXRlIC0tdmFsdWUgMj4vZGV2L251bGwgfHwgdHJ1ZSkKICBjYXNlICIkc2VydmljZSIgaW4KICAgIGFjdGl2ZXxhY3RpdmF0aW5nfGRlYWN0aXZhdGluZ3xyZWxvYWRpbmcpIDs7CiAgICAqKQogICAgICBpZiAhIHRtdXggLVMgIiRydW4vdG11eC5zb2NrIiBoYXMtc2Vzc2lvbiAtdCAnPWluc3RhbGwnIDI+L2Rldi9udWxsOyB0aGVuCiAgICAgICAgZXhlYyA5Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrCiAgICAgICAgZmxvY2sgLW4gOSB8fCB7IGVjaG8gJ0Fub3RoZXIgaW5zdGFsbGVyIGlzIGFjdGl2ZS4nOyBleGl0IDE7IH0KICAgICAgICBzb3VyY2Ugc2NyaXB0cy9zZXNzaW9uLWNvbW1vbi5zaAogICAgICAgIHVwZGF0ZV9jaGVja291dCByZWZzL2hlYWRzL3JlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiB8fCB7IGVjaG8gJ0luY29tcGF0aWJsZSBpbnN0YWxsZXIgdXBkYXRlLic7IGV4aXQgMTsgfQogICAgICAgIFtbIC1mIHNjcmlwdHMvY2hhbmdlLWFkZHJlc3Muc2ggXV0gfHwgeyBlY2hvICdBZGRyZXNzIGNoYW5nZSBjb2RlIG5vdCBhdmFpbGFibGU7IHJldHJ5IHdoZW4gR2l0SHViIGlzIHJlYWNoYWJsZS4nOyBleGl0IDE7IH0KICAgICAgICBleGVjIDk+Ji0KICAgICAgZmkKICAgICAgOzsKICBlc2FjCiAgZXhlYyA4PiYtCmZpCmV4ZWMgNz4mLQpleHBvcnQgQlVTSU5FU1NfU1RVRElPX0JST1dTRVJfSEFORE9GRj0xCiMgVGhlIGxvY2FsIGNsaWVudCBzdXBwbGllcyBvbmx5IHZhbGlkYXRlZCBBU0NJSSBob3N0bmFtZSBhbmQgYW4gZXhwbGljaXQgbW9kZS4KZXhwb3J0IEJVU0lORVNTX1NUVURJT19SRVFVRVNURURfSE9TVD0iJHsxOi19IiBCVVNJTkVTU19TVFVESU9fU0VTU0lPTl9NT0RFPSIkezI6LWluc3RhbGx9IgpjYXNlICIkQlVTSU5FU1NfU1RVRElPX1NFU1NJT05fTU9ERSIgaW4gaW5zdGFsbHxjaGFuZ2UpIDs7ICopIGV4aXQgMSA7OyBlc2FjCmV4ZWMgYmFzaCBzZXR1cC5zaCAtLWluc3RhbGwtc2Vzc2lvbgo= | base64 -d)'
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
$common = $commonBase + $hostOpts + @('-o','StrictHostKeyChecking=yes')
function Save-Diagnostic([int]$Code) {
    $file = Join-Path $HOME 'business-studio-diagnostic.txt'
    $lines = @("client_exit=$Code")
    try {
        $raw = & $sshExe @common @keyopts -o BatchMode=yes -T $target 'if test -f /root/business-studio-starter/scripts/install-report.sh; then cd /root/business-studio-starter; else cd /root/business-studio-maintenance-rc2 || exit 1; fi; bash setup.sh --install-report' 2>$null
        $result = $LASTEXITCODE
        $lines += @($raw | Where-Object { $_ -cmatch '^(Business Studio RC2 diagnostic|commit=([0-9a-f]{40}|unknown)|stage=(system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|not-started-or-unknown)|worker_exit=([0-9]{1,3}|unknown)|session_service=(active|activating|deactivating|inactive|failed|unknown)|last_error_stage=(preparation|system|reboot|security|ssh-verify|runtime|rootless|github-install|codex-login|github-login|github-connect|git-identity|methodology|hapi|defaults|https|acceptance|complete|unknown)|last_error_code=([0-9]{1,3}|unknown)|last_error_step=(preflight|system-check|system-apply|security-check|security-apply-key-verified|runtime-apply|rootless-apply|github-apply|codex-status|codex-login|github-login|github-status|github-connect|git-identity|methodology-apply|hapi-local-apply|hapi-defaults-check|https-apply|status|login-info|unknown)|last_error_reason=(github_repo_update_failed|github_cli_version_unavailable|github_cli_existing_version_unconfirmed|github_cli_install_failed|github_cli_package_mismatch|github_cli_signing_key_invalid|github_cli_signing_key_download_failed|github_cli_dependencies_failed|unknown)|(git|tmux|node|docker|gh|caddy|codex|hapi|AGENTS[.]md)=(present|not-in-system-path|not-found))$' })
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
            $value = @(& $sshExe @common @keyopts -o BatchMode=yes -T $target 'if test -f /root/business-studio-starter/scripts/address-info.sh; then cd /root/business-studio-starter; else cd /root/business-studio-maintenance-rc2 || exit 1; fi; bash setup.sh --address-info' 2>$null)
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
    else { Save-Diagnostic $rc; Stop-Install "Установка остановилась. Не переустанавливайте VPS; передайте диагностический файл для проверки и повторите запуск после устранения причины." }
}
