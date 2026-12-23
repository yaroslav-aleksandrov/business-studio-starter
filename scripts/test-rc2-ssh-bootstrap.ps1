# Exercise the actual launcher connection block with synthetic native command results.
# No network, private keys, real credentials or clipboard writes.
$ErrorActionPreference = 'Stop'
$path = Join-Path $PSScriptRoot '../install-windows.ps1'
$source = Get-Content -LiteralPath $path -Raw -Encoding UTF8
$start = $source.IndexOf('function Confirm-TrustedHost {')
$end = $source.IndexOf('function Test-SshPort {')
if ($start -lt 0 -or $end -le $start) { throw 'Cannot find connection block' }
$connection = [scriptblock]::Create($source.Substring($start, $end - $start))
function Stop-Install([string]$Message) { throw "STOP: $Message" }
function Write-Host([string]$Message) { $script:messages.Add($Message) }
function Read-Host([string]$Prompt) {
    $script:prompts.Add($Prompt)
    if (!$script:answers.Count) { throw "Unexpected prompt: $Prompt" }
    return $script:answers.Dequeue()
}
function Set-Clipboard([string]$Value) { $script:copied = $Value }
function Get-HostKeyProbe {
    $script:calls.Add('probe')
    return $script:probeResult
}
function Invoke-FakeSsh {
    $joined = $args -join ' '
    if ($joined.Contains('PreferredAuthentications=password,keyboard-interactive')) {
        foreach ($option in @('PubkeyAuthentication=no','NumberOfPasswordPrompts=1','authorized_keys')) {
            if (!$joined.Contains($option)) { throw "Password path omitted $option" }
        }
        if (($script:calls.Contains('probe') -or $script:calls.Contains('password')) -and !$joined.Contains('StrictHostKeyChecking=yes')) { throw 'Password retry without strict host check' }
        $script:calls.Add('password')
        if (!$script:passwordCodes.Count) { throw 'Unexpected password attempt' }
        $global:LASTEXITCODE = $script:passwordCodes.Dequeue()
    } elseif ($joined.Contains('id -u | grep')) {
        foreach ($option in @('PreferredAuthentications=publickey','PasswordAuthentication=no','KbdInteractiveAuthentication=no')) {
            if (!$joined.Contains($option)) { throw "Key-only path omitted $option" }
        }
        if ($script:calls.Contains('password') -and !$joined.Contains('StrictHostKeyChecking=yes')) { throw 'Key test after password without strict host check' }
        $script:calls.Add('key')
        if (!$script:keyCodes.Count) { throw 'Unexpected key test' }
        $global:LASTEXITCODE = $script:keyCodes.Dequeue()
    } else { throw "Unexpected SSH invocation: $joined" }
}
function Scenario {
    param(
        [string]$Name, [bool]$Existing=$false, [int[]]$Password=@(), [int[]]$Key=@(),
        [string[]]$Answers=@(), [string[]]$Expected=@(), [bool]$Fail=$false, [bool]$ExpectManual=$false,
        [bool]$Change=$false, [string]$Probe='Permission denied (publickey,password).'
    )
    $script:answers = New-Object 'System.Collections.Generic.Queue[string]'
    foreach ($answer in $Answers) { $script:answers.Enqueue($answer) }
    $script:passwordCodes = New-Object 'System.Collections.Generic.Queue[int]'
    foreach ($code in $Password) { $script:passwordCodes.Enqueue($code) }
    $script:keyCodes = New-Object 'System.Collections.Generic.Queue[int]'
    foreach ($code in $Key) { $script:keyCodes.Enqueue($code) }
    $script:calls = New-Object 'System.Collections.Generic.List[string]'
    $script:messages = New-Object 'System.Collections.Generic.List[string]'
    $script:prompts = New-Object 'System.Collections.Generic.List[string]'
    $script:copied = ''
    $script:probeResult = $Probe
    $new = !$Existing
    $ChangeAddress = $Change
    $sshExe = 'Invoke-FakeSsh'
    $target = 'root@203.0.113.10'
    $pub = 'ssh-ed25519 AAAA business-studio'
    $commonBase = @('-F','none')
    $hostOpts = @('-o','UpdateHostKeys=no')
    $script:common = $commonBase + $hostOpts + @('-o','StrictHostKeyChecking=ask')
    $keyopts = @('-o','PreferredAuthentications=publickey','-o','PasswordAuthentication=no','-o','KbdInteractiveAuthentication=no')
    $stopped = $false
    try { . $connection } catch {
        if (!$_.Exception.Message.StartsWith('STOP:')) { throw }
        $stopped = $true
    }
    if ($stopped -ne $Fail -or (!$Fail -and !$connected)) { throw "$Name incorrect outcome" }
    if (($script:calls -join ',') -cne ($Expected -join ',')) { throw "$Name incorrect sequence: $($script:calls -join ',')" }
    if ($script:answers.Count -or $script:passwordCodes.Count -or $script:keyCodes.Count) { throw "$Name unused fixture inputs" }
    if (($script:copied -eq $pub) -ne $ExpectManual -or $script:messages.Contains($pub) -ne $ExpectManual) { throw "$Name public key visibility incorrect" }
    Microsoft.PowerShell.Utility\Write-Host "PASS $Name"
}
Scenario -Name 'fresh automatic password without selection' -Password 0 -Key 0 -Expected @('password','key')
Scenario -Name 'resume working key without password' -Existing $true -Key 0 -Expected @('key')
Scenario -Name 'existing key fails, password succeeds' -Existing $true -Password 0 -Key @(255,0) -Expected @('key','probe','password','key')
Scenario -Name 'existing key fails, host verification fails' -Existing $true -Key 255 -Probe 'Host key verification failed.' -Expected @('key','probe') -Fail $true
Scenario -Name 'wrong password explicit retry' -Password @(255,0) -Key 0 -Answers @('') -Expected @('password','probe','password','key')
Scenario -Name 'no password manual fallback' -Password 255 -Key 0 -Answers @('1','') -Expected @('password','probe','key') -ExpectManual $true
Scenario -Name 'key check failure manual fallback' -Password 0 -Key @(255,0) -Answers @('1','') -Expected @('password','key','probe','key') -ExpectManual $true
Scenario -Name 'manual verification failure stops' -Password 255 -Key 255 -Answers @('1','') -Expected @('password','probe','key') -Fail $true -ExpectManual $true
Scenario -Name 'cancel after failure' -Password 255 -Answers @('0') -Expected @('password','probe') -Fail $true
foreach ($bad in @('Host key verification failed.','REMOTE HOST IDENTIFICATION HAS CHANGED!','REVOKED HOST KEY DETECTED!','Connection timed out')) {
    Scenario -Name "unsafe host: $bad" -Password 255 -Probe $bad -Expected @('password','probe') -Fail $true
}
Scenario -Name 'maintenance manual choice preserved' -Change $true -Key 0 -Answers @('1','') -Expected @('key') -ExpectManual $true
