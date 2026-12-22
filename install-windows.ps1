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
$connected = $false
if (!$new) {
    Write-Host 'Проверяем существующий ключ. Если ранее установили пароль для ключа, введите его при запросе.'
    & $sshExe @common @keyopts -T $target 'id -u | grep -qx 0'
    $connected = ($LASTEXITCODE -eq 0)
}
if (!$connected) {
    Write-Host 'Если SSH сообщает о смене ключа сервера, остановитесь и запустите установщик заново для проверки отпечатка.'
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
$remote = 'bash <(printf %s IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEFTQ0lJLW9ubHkgYm9vdHN0cmFwLCBlbWJlZGRlZCB2ZXJiYXRpbSBhcyBCYXNlNjQgaW4gYm90aCBjbGllbnQgbGF1bmNoZXJzLgojIFVzaW5nIGEgc2NyaXB0IGZpbGUgZGVzY3JpcHRvciBwcmVzZXJ2ZXMgdGhlIGludGVyYWN0aXZlIFNTSCBpbnB1dC4Kc2V0IC1FZXVvIHBpcGVmYWlsCnVtYXNrIDA3NwpleHBvcnQgREVCSUFOX0ZST05URU5EPW5vbmludGVyYWN0aXZlCltbICRFVUlEID09IDAgJiYgLXQgMCAmJiAtdCAxIF1dIHx8IHsgZWNobyAnSW50ZXJhY3RpdmUgcm9vdCBTU0ggcmVxdWlyZWQuJzsgZXhpdCAxOyB9CltbICEgLUwgL3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLmxvY2sgXV0KZXhlYyA3Pi9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8tcmMyLWJvb3RzdHJhcC5sb2NrCmZsb2NrIC13IDEyMCA3CmNkIC9yb290Cm1vZGU9JHsyOi1pbnN0YWxsfQpjYXNlICIkbW9kZSIgaW4gaW5zdGFsbHxjaGFuZ2UpIDs7ICopIGV4aXQgMSA7OyBlc2FjCiMgT25seSBhbGxvdyB0aGUga25vd24gY2xlYW4gb3JpZ2luYWwgY2hlY2tvdXQgYW5kIGEgcHJpdmF0ZSBjb21wbGV0ZWQgbWFya2VyLgpjb21wbGV0ZWRfaW5zdGFsbCgpIHsKICBsb2NhbCBzdGF0ZT0kMQogIFtbIC1kICRzdGF0ZSAmJiAhIC1MICRzdGF0ZSAmJiAkKHN0YXQgLWMgJyV1OiVhJyAiJHN0YXRlIikgPT0gMDo3MDAgJiYKICAgICAtZiAkc3RhdGUvaW5zdGFsbC1wcm9ncmVzcyAmJiAhIC1MICRzdGF0ZS9pbnN0YWxsLXByb2dyZXNzICYmCiAgICAgJChzdGF0IC1jICcldTolYScgIiRzdGF0ZS9pbnN0YWxsLXByb2dyZXNzIikgPT0gMDo2MDAgJiYKICAgICAkKGNhdCAiJHN0YXRlL2luc3RhbGwtcHJvZ3Jlc3MiKSA9PSBjb21wbGV0ZSAmJgogICAgIC1mICRzdGF0ZS9odHRwcy1vcmlnaW4gJiYgISAtTCAkc3RhdGUvaHR0cHMtb3JpZ2luICYmCiAgICAgJChzdGF0IC1jICcldTolYScgIiRzdGF0ZS9odHRwcy1vcmlnaW4iKSA9PSAwOjYwMCBdXQp9CmNoZWNrZWRfYnJhbmNoKCkgewogIGxvY2FsIHBhdGg9JDEKICBbWyAtZCAkcGF0aCAmJiAhIC1MICRwYXRoICYmIC1PICRwYXRoICYmIC1kICRwYXRoLy5naXQgJiYgISAtTCAkcGF0aC8uZ2l0IF1dIHx8IHJldHVybiAxCiAgW1sgJChnaXQgLUMgIiRwYXRoIiBjb25maWcgLS1nZXQgcmVtb3RlLm9yaWdpbi51cmwpID09IGh0dHBzOi8vZ2l0aHViLmNvbS95YXJvc2xhdi1hbGVrc2FuZHJvdi9idXNpbmVzcy1zdHVkaW8tc3RhcnRlci5naXQgJiYKICAgICAteiAkKGdpdCAtQyAiJHBhdGgiIHN0YXR1cyAtLXBvcmNlbGFpbikgXV0gfHwgcmV0dXJuIDEKICBnaXQgLUMgIiRwYXRoIiBzeW1ib2xpYy1yZWYgLS1zaG9ydCBIRUFECn0KY2hvb3NlX2NoZWNrb3V0KCkgewogIGxvY2FsIHJvb3Q9JDEgc3RhdGU9JDIgbW9kZT0kMyBwcmltYXJ5PSIkMS9idXNpbmVzcy1zdHVkaW8tc3RhcnRlciIgY3VycmVudAogIGlmIFtbICRtb2RlID09IGNoYW5nZSBdXTsgdGhlbgogICAgY29tcGxldGVkX2luc3RhbGwgIiRzdGF0ZSIgfHwgeyBlY2hvICdBZGRyZXNzIGNoYW5nZSByZXF1aXJlcyBhIGNvbXBsZXRlZCBzdGFuZGFyZCBSQzEgb3IgUkMyIGluc3RhbGxhdGlvbi4nID4mMjsgcmV0dXJuIDE7IH0KICBmaQogIGlmIFtbICEgLWUgJHByaW1hcnkgJiYgISAtTCAkcHJpbWFyeSBdXTsgdGhlbgogICAgW1sgJG1vZGUgPT0gaW5zdGFsbCBdXSB8fCByZXR1cm4gMQogICAgcHJpbnRmICclc1xuJyAiJHByaW1hcnkiCiAgICByZXR1cm4KICBmaQogIGN1cnJlbnQ9JChjaGVja2VkX2JyYW5jaCAiJHByaW1hcnkiKSB8fCB7IGVjaG8gJ09yaWdpbmFsIGluc3RhbGxlciBjaGVja291dCBpcyBub3QgY2xlYW4gb3IgdHJ1c3RlZC4nID4mMjsgcmV0dXJuIDE7IH0KICBjYXNlICIkY3VycmVudDokbW9kZSIgaW4KICAgIHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMjppbnN0YWxsfHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMjpjaGFuZ2UpCiAgICAgIHByaW50ZiAnJXNcbicgIiRwcmltYXJ5IiA7OwogICAgcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMxOmNoYW5nZSkKICAgICAgcHJpbnRmICclc1xuJyAiJHJvb3QvYnVzaW5lc3Mtc3R1ZGlvLW1haW50ZW5hbmNlLXJjMiIgOzsKICAgICopIGVjaG8gJ0V4aXN0aW5nIGluc3RhbGxlciBpcyBub3QgY29tcGF0aWJsZSB3aXRoIHRoaXMgbW9kZS4gTm8gYXV0b21hdGljIHJlaW5zdGFsbGF0aW9uLicgPiYyOyByZXR1cm4gMSA7OwogIGVzYWMKfQpjaGVja291dD0kKGNob29zZV9jaGVja291dCAvcm9vdCAvdmFyL2xpYi9idXNpbmVzcy1zdHVkaW8gIiRtb2RlIikgfHwgZXhpdCAxCmlmIFtbICRjaGVja291dCA9PSAvcm9vdC9idXNpbmVzcy1zdHVkaW8tbWFpbnRlbmFuY2UtcmMyIF1dOyB0aGVuCiAgZWNobyAnQ29tcGxldGVkIFJDMTogdXNpbmcgYSBzZXBhcmF0ZSBSQzIgbWFpbnRlbmFuY2UgY2hlY2tvdXQuJwpmaQppZiBbWyAtZSAkY2hlY2tvdXQgfHwgLUwgJGNoZWNrb3V0IF1dOyB0aGVuCiAgW1sgJChjaGVja2VkX2JyYW5jaCAiJGNoZWNrb3V0IikgPT0gcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyIF1dIHx8CiAgICB7IGVjaG8gJ01haW50ZW5hbmNlIGNoZWNrb3V0IGlzIG5vdCBjbGVhbiBvciB0cnVzdGVkLic7IGV4aXQgMTsgfQpmaQppZiBbWyAkbW9kZSA9PSBjaGFuZ2UgXV07IHRoZW4KICBbWyAhIC1MIC9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrIF1dCiAgaWYgISBmbG9jayAtbiAvcnVuL2xvY2svYnVzaW5lc3Mtc3R1ZGlvLWluc3RhbGwubG9jayB0cnVlOyB0aGVuCiAgICBpZiAhIHRtdXggLVMgL3J1bi9idXNpbmVzcy1zdHVkaW8tcmMyL3RtdXguc29jayBoYXMtc2Vzc2lvbiAtdCAnPWluc3RhbGwnIDI+L2Rldi9udWxsOyB0aGVuCiAgICAgIGVjaG8gJ0Fub3RoZXIgaW5zdGFsbGVyIGlzIGFjdGl2ZS4gRmluaXNoIGl0IGJlZm9yZSBhZGRyZXNzIGNoYW5nZS4nCiAgICAgIGV4aXQgMQogICAgZmkKICBmaQpmaQouIC9ldGMvb3MtcmVsZWFzZQpbWyAkSUQgPT0gdWJ1bnR1ICYmICRWRVJTSU9OX0lEID09IDI0LjA0ICYmICQodW5hbWUgLW0pID09IHg4Nl82NCBdXSB8fAogIHsgZWNobyAnUmVxdWlyZWQ6IFVidW50dSAyNC4wNCBMVFMgeDg2LTY0Lic7IGV4aXQgMTsgfQpbWyAkKHBzIC1wIDEgLW8gY29tbT0pID09IHN5c3RlbWQgXV0gfHwgeyBlY2hvICdzeXN0ZW1kIGlzIHJlcXVpcmVkLic7IGV4aXQgMTsgfQppZiBbWyAhIC1lIC92YXIvbGliL2J1c2luZXNzLXN0dWRpby9pbnN0YWxsLXByb2dyZXNzIF1dOyB0aGVuCiAgYXZhaWxhYmxlPSQoZGYgLVBrIC8gfCBhd2sgJ05SPT0yIHtwcmludCAkNH0nKQogIFtbICRhdmFpbGFibGUgPX4gXlswLTldKyQgJiYgJGF2YWlsYWJsZSAtZ2UgNTI0Mjg4MCBdXSB8fAogICAgeyBlY2hvICdBdCBsZWFzdCA1IEdpQiBmcmVlIGRpc2sgc3BhY2UgaXMgcmVxdWlyZWQuJzsgZXhpdCAxOyB9CiAgcHJpbnRmICdTZXJ2ZXI6IFVidW50dSAyNC4wNCB4ODYtNjQ7IENQVXM6ICVzOyBhdmFpbGFibGUgZGlzazogJXMgS2lCXG4nICIkKG5wcm9jKSIgIiRhdmFpbGFibGUiCiAgaWYgW1sgLXIgL3Byb2MvbWVtaW5mbyBdXTsgdGhlbiBhd2sgJy9eTWVtVG90YWw6LyB7cHJpbnQgIlJBTTogIiBpbnQoJDIvMTAyNCkgIiBNaUIifScgL3Byb2MvbWVtaW5mbzsgZmkKZmkKIyBUaGUgZmlyc3QgQVBUIHRyYW5zYWN0aW9uIGFsc28gc3Vydml2ZXMgbG9zcyBvZiBpdHMgU1NIIGNsaWVudC4KZGVwc191bml0PWJ1c2luZXNzLXN0dWRpby1yYzItYm9vdHN0cmFwLWRlcHMuc2VydmljZQpkZXBzX2J1c3koKSB7CiAgY2FzZSAiJChzeXN0ZW1jdGwgc2hvdyAiJGRlcHNfdW5pdCIgLXAgQWN0aXZlU3RhdGUgLS12YWx1ZSAyPi9kZXYvbnVsbCB8fCB0cnVlKSIgaW4KICAgIGFjdGl2ZXxhY3RpdmF0aW5nfGRlYWN0aXZhdGluZ3xyZWxvYWRpbmcpIHJldHVybiAwIDs7CiAgICAqKSByZXR1cm4gMSA7OwogIGVzYWMKfQpkZXBzX3JlYWR5KCkgewogIGxvY2FsIHBhY2thZ2UKICBmb3IgcGFja2FnZSBpbiBnaXQgdG11eCBweXRob24zOyBkbwogICAgY29tbWFuZCAtdiAiJHBhY2thZ2UiID4vZGV2L251bGwgfHwgcmV0dXJuIDEKICAgIFtbICQoZHBrZy1xdWVyeSAtVyAtZj0nJHtkYjpTdGF0dXMtU3RhdHVzfScgIiRwYWNrYWdlIiAyPi9kZXYvbnVsbCB8fCB0cnVlKSA9PSBpbnN0YWxsZWQgXV0gfHwgcmV0dXJuIDEKICBkb25lCn0KaWYgZGVwc19idXN5OyB0aGVuCiAgZWNobyAnRXhpc3RpbmcgcHJlcmVxdWlzaXRlIGluc3RhbGxhdGlvbiBpcyBzdGlsbCBydW5uaW5nOyByZWNvbm5lY3RpbmcuLi4nCiAgZm9yICgoaT0wO2k8MzAwO2krKykpOyBkbwogICAgZGVwc19idXN5IHx8IGJyZWFrCiAgICBzbGVlcCAyCiAgZG9uZQogIGlmIGRlcHNfYnVzeTsgdGhlbiBleGl0IDc4OyBmaQpmaQppZiAhIGRlcHNfcmVhZHk7IHRoZW4KICBlY2hvICdQcmVwYXJpbmcgdGhlIHBlcnNpc3RlbnQgaW5zdGFsbGF0aW9uIHNlc3Npb24uLi4nCiAgIyBzeXN0ZW1kIG93bnMgdGhlIEFQVCBwcm9jZXNzLCBldmVuIGlmIHRoZSBTU0ggY2xpZW50IG9yIHRoaXMgd2FpdGVyIGRpZXMuCiAgIyBUaGUgYm9vdHN0cmFwIGZsb2NrIGlzIG5vdCBpbmhlcml0ZWQgYnkgdGhlIHRyYW5zaWVudCBzZXJ2aWNlIG9yIHdhaXRlci4KICBzeXN0ZW1kLXJ1biAtLXF1aWV0IC0td2FpdCAtLWNvbGxlY3QgLS11bml0PSIkZGVwc191bml0IiAtLXByb3BlcnR5PVR5cGU9ZXhlYyBcCiAgICAtLXByb3BlcnR5PUtpbGxNb2RlPWNvbnRyb2wtZ3JvdXAgXAogICAgL2Jpbi9iYXNoIC1ldWMgJ2V4cG9ydCBERUJJQU5fRlJPTlRFTkQ9bm9uaW50ZXJhY3RpdmU7IGFwdC1nZXQgLW8gRFBrZzo6TG9jazo6VGltZW91dD0zMDAgLW8gQVBUOjpVcGRhdGU6OkVycm9yLU1vZGU9YW55IC1vIEFjcXVpcmU6OlJldHJpZXM9MiB1cGRhdGUgPC9kZXYvbnVsbDsgaWYgW1sgJDEgPT0gY2hhbmdlIF1dOyB0aGVuIHBsYW49JChhcHQtZ2V0IC1zIC0tbm8tcmVtb3ZlIC0tbm8tdXBncmFkZSBpbnN0YWxsIGdpdCB0bXV4IHB5dGhvbjMgPC9kZXYvbnVsbCk7IGlmIGdyZXAgLUVxICJeSW5zdCBbXiBdKyBcW3xeUmVtdiAiIDw8PCAiJHBsYW4iOyB0aGVuIGVjaG8gIlByZXJlcXVpc2l0ZXMgd291bGQgdXBkYXRlIGV4aXN0aW5nIHBhY2thZ2VzOyBtYWludGVuYW5jZSBzdG9wcGVkLiI7IGV4aXQgMTsgZmk7IGZpOyBhcHQtZ2V0IC1vIERQa2c6OkxvY2s6OlRpbWVvdXQ9MzAwIC15IC0tbm8tcmVtb3ZlIC0tbm8tdXBncmFkZSBpbnN0YWxsIGdpdCB0bXV4IHB5dGhvbjMgPC9kZXYvbnVsbCcgYmFzaCAiJG1vZGUiIDc+Ji0gfHwKICAgICAgeyBlY2hvICdQcmVyZXF1aXNpdGUgaW5zdGFsbGF0aW9uIGZhaWxlZDsgcmVwZWF0IHRoZSBzYW1lIGxhdW5jaGVyIGFmdGVyIGNoZWNraW5nIGNvbm5lY3Rpdml0eS4nOyBleGl0IDE7IH0KICBkZXBzX3JlYWR5IHx8IHsgZWNobyAnR2l0IG9yIHRtdXggbm90IGNvbmZpZ3VyZWQuJzsgZXhpdCAxOyB9CmZpCmlmIFtbICEgLWUgJGNoZWNrb3V0ICYmICEgLUwgJGNoZWNrb3V0IF1dOyB0aGVuCiAgW1sgISAtZSAvdmFyL2xpYi9idXNpbmVzcy1zdHVkaW8vYWRkcmVzcy1jaGFuZ2UtcGVuZGluZyBdXSB8fAogICAgeyBlY2hvICdQZW5kaW5nIGFkZHJlc3MgdHJhbnNhY3Rpb247IG9yaWdpbmFsIG1haW50ZW5hbmNlIGNoZWNrb3V0IGlzIG1pc3NpbmcuIERvIG5vdCBvdmVyd3JpdGUgaXQuJzsgZXhpdCAxOyB9CiAgdG1wPSQobWt0ZW1wIC1kIC9yb290Ly5zdHVkaW8tYm9vdHN0cmFwLlhYWFhYWFhYKQogIHRyYXAgJ3JtIC1yZiAtLSAiJHRtcCInIEVYSVQKICB0aW1lb3V0IDE4MHMgZ2l0IGNsb25lIC0tYnJhbmNoIHJlbGVhc2Uvcm9vdGxlc3MtaW5zdGFsbGVyLXJjMiAtLXNpbmdsZS1icmFuY2ggaHR0cHM6Ly9naXRodWIuY29tL3lhcm9zbGF2LWFsZWtzYW5kcm92L2J1c2luZXNzLXN0dWRpby1zdGFydGVyLmdpdCAiJHRtcC9yZXBvIgogIG12IC1UICIkdG1wL3JlcG8iICIkY2hlY2tvdXQiCiAgcm1kaXIgIiR0bXAiCiAgdHJhcCAtIEVYSVQKZmkKY2QgIiRjaGVja291dCIKW1sgLXogJChnaXQgc3RhdHVzIC0tcG9yY2VsYWluKSAmJiAkKGNhdCBpbnN0YWxsZXItcHJvdG9jb2wpID09IHJjMi0xIF1dIHx8CiAgeyBlY2hvICdJbnN0YWxsZXIgY2hlY2tvdXQgY2hhbmdlZCBvciBpbmNvbXBhdGlibGUuJzsgZXhpdCAxOyB9CiMgRXhwbGljaXQgbWFpbnRlbmFuY2UgbWF5IGZldGNoIG9ubHkgY29tcGF0aWJsZSBpbnN0YWxsZXIgY29kZSBvbiBhIGNvbXBsZXRlZAojIFJDMiwgZXZlbiBpZiBpdHMgb2xkIGluc3RhbGwtc2Vzc2lvbi5zaCBkb2VzIG5vdCBrbm93IHRoZSBuZXcgbW9kZS4KaWYgW1sgJG1vZGUgPT0gY2hhbmdlICYmICEgLWUgL3Zhci9saWIvYnVzaW5lc3Mtc3R1ZGlvL2FkZHJlc3MtY2hhbmdlLXBlbmRpbmcgXV07IHRoZW4KICBydW49L3J1bi9idXNpbmVzcy1zdHVkaW8tcmMyCiAgW1sgISAtTCAkcnVuIF1dCiAgaW5zdGFsbCAtZCAtbyByb290IC1nIHJvb3QgLW0gNzAwICIkcnVuIgogIFtbICEgLUwgJHJ1bi9sYXVuY2gubG9jayAmJiAhIC1MIC9ydW4vbG9jay9idXNpbmVzcy1zdHVkaW8taW5zdGFsbC5sb2NrIF1dCiAgZXhlYyA4PiIkcnVuL2xhdW5jaC5sb2NrIgogIGZsb2NrIC13IDMwIDgKICBzZXJ2aWNlPSQoc3lzdGVtY3RsIHNob3cgYnVzaW5lc3Mtc3R1ZGlvLXJjMi1zZXNzaW9uLnNlcnZpY2UgLXAgQWN0aXZlU3RhdGUgLS12YWx1ZSAyPi9kZXYvbnVsbCB8fCB0cnVlKQogIGNhc2UgIiRzZXJ2aWNlIiBpbgogICAgYWN0aXZlfGFjdGl2YXRpbmd8ZGVhY3RpdmF0aW5nfHJlbG9hZGluZykgOzsKICAgICopCiAgICAgIGlmICEgdG11eCAtUyAiJHJ1bi90bXV4LnNvY2siIGhhcy1zZXNzaW9uIC10ICc9aW5zdGFsbCcgMj4vZGV2L251bGw7IHRoZW4KICAgICAgICBleGVjIDk+L3J1bi9sb2NrL2J1c2luZXNzLXN0dWRpby1pbnN0YWxsLmxvY2sKICAgICAgICBmbG9jayAtbiA5IHx8IHsgZWNobyAnQW5vdGhlciBpbnN0YWxsZXIgaXMgYWN0aXZlLic7IGV4aXQgMTsgfQogICAgICAgIHNvdXJjZSBzY3JpcHRzL3Nlc3Npb24tY29tbW9uLnNoCiAgICAgICAgdXBkYXRlX2NoZWNrb3V0IHJlZnMvaGVhZHMvcmVsZWFzZS9yb290bGVzcy1pbnN0YWxsZXItcmMyIHx8IHsgZWNobyAnSW5jb21wYXRpYmxlIGluc3RhbGxlciB1cGRhdGUuJzsgZXhpdCAxOyB9CiAgICAgICAgW1sgLWYgc2NyaXB0cy9jaGFuZ2UtYWRkcmVzcy5zaCBdXSB8fCB7IGVjaG8gJ0FkZHJlc3MgY2hhbmdlIGNvZGUgbm90IGF2YWlsYWJsZTsgcmV0cnkgd2hlbiBHaXRIdWIgaXMgcmVhY2hhYmxlLic7IGV4aXQgMTsgfQogICAgICAgIGV4ZWMgOT4mLQogICAgICBmaQogICAgICA7OwogIGVzYWMKICBleGVjIDg+Ji0KZmkKZXhlYyA3PiYtCmV4cG9ydCBCVVNJTkVTU19TVFVESU9fQlJPV1NFUl9IQU5ET0ZGPTEKIyBUaGUgbG9jYWwgY2xpZW50IHN1cHBsaWVzIG9ubHkgdmFsaWRhdGVkIEFTQ0lJIGhvc3RuYW1lIGFuZCBhbiBleHBsaWNpdCBtb2RlLgpleHBvcnQgQlVTSU5FU1NfU1RVRElPX1JFUVVFU1RFRF9IT1NUPSIkezE6LX0iIEJVU0lORVNTX1NUVURJT19TRVNTSU9OX01PREU9IiR7MjotaW5zdGFsbH0iCmNhc2UgIiRCVVNJTkVTU19TVFVESU9fU0VTU0lPTl9NT0RFIiBpbiBpbnN0YWxsfGNoYW5nZSkgOzsgKikgZXhpdCAxIDs7IGVzYWMKZXhlYyBiYXNoIHNldHVwLnNoIC0taW5zdGFsbC1zZXNzaW9uCg== | base64 -d)'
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
    else { Save-Diagnostic $rc; Stop-Install "Установка остановилась (код $rc). Не переустанавливайте VPS; передайте диагностический файл и повторите эту программу." }
}
