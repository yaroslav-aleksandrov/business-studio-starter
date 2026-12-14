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
$common = @('-F','none','-p','22','-o','StrictHostKeyChecking=ask','-o','ForwardAgent=no','-o','ControlMaster=no','-o','ControlPath=none','-o','ConnectTimeout=10','-o','ServerAliveInterval=30','-o','ServerAliveCountMax=3')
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
$remote = 'set -eu; umask 077; id -u | grep -qx 0; if ! command -v git >/dev/null; then apt-get update && apt-get install -y git; fi; cd /root; if test ! -e business-studio-starter && test ! -L business-studio-starter; then git clone --branch release/rootless-installer-rc1 --single-branch https://github.com/yaroslav-aleksandrov/business-studio-starter.git; fi; test -d business-studio-starter && test ! -L business-studio-starter && test -O business-studio-starter; cd business-studio-starter; git config --get remote.origin.url | grep -Fxq https://github.com/yaroslav-aleksandrov/business-studio-starter.git; git symbolic-ref --short HEAD | grep -Fxq release/rootless-installer-rc1; if git status --porcelain | grep -q .; then echo ''Installer directory has local changes; stop.''; exit 1; fi; git rev-parse HEAD; exec bash setup.sh --install-managed'
$rebootSeen = $false
$verifySeen = $false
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
        if (!$ready) { Stop-Install 'Сервер не ответил. Проверьте панель; повторите эту программу.' }
    }
    elseif ($rc -eq 76) {
        if ($verifySeen) { Stop-Install 'Повторный запрос проверки подключения; остановка.' }
        $verifySeen = $true
        Write-Host 'Создаём новое защищённое подключение.'
    }
    else { Stop-Install "Установка остановилась (код $rc). Не переустанавливайте VPS; сохраните текст ошибки без секретов, исправьте причину и повторите эту программу." }
}
