# Evaluate the actual launcher's recovery functions in an isolated directory.
# Real ssh-keygen, synthetic host keys, fake network commands. No live SSH.
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../install-windows.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count -gt 0) { throw 'Launcher parse failed' }
$functions = @('Get-HostPinItem','Use-HostPin','Recover-HostKey','Get-HostKeyProbe')
foreach ($name in $functions) {
    $node = $ast.Find({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $name}, $true)
    if (!$node) { throw "Missing function $name" }
    . ([scriptblock]::Create($node.Extent.Text))
}
function Stop-Install([string]$Message) { throw "STOP: $Message" }
function Read-Host([string]$Prompt) { return $script:answer }
# Only ssh-keyscan is mocked; all fingerprint computation uses native OpenSSH.
function Get-Command([string]$Name, $ErrorAction) {
    if ($Name -eq 'ssh-keyscan.exe') { return @{ Source = $script:scanMock } }
    Microsoft.PowerShell.Core\Get-Command $Name -ErrorAction $ErrorAction
}
$keygenExe = (Microsoft.PowerShell.Core\Get-Command ssh-keygen.exe -ErrorAction Stop).Source
$root = Join-Path $env:RUNNER_TEMP ('studio-hostkey-' + [guid]::NewGuid().ToString('N'))
$sshDir = Join-Path $root '.ssh'
New-Item -ItemType Directory -Path $sshDir -Force | Out-Null
$ip = '203.0.113.10'
$hostPin = Join-Path $sshDir "business-studio-$ip-hostkey"
$known = Join-Path $sshDir 'known_hosts'
$knownOriginal = 'unrelated fixture, must not be changed'
Set-Content -LiteralPath $known -Value $knownOriginal -Encoding ASCII
$scanMock = Join-Path $root 'scan.ps1'
$sshExe = Join-Path $root 'ssh.ps1'
$env:STUDIO_TEST_SCAN_FILE = Join-Path $root 'scan.txt'
$env:STUDIO_TEST_SCAN_LOG = Join-Path $root 'scan.log'
@'
Add-Content -LiteralPath $env:STUDIO_TEST_SCAN_LOG -Value 'scan'
Get-Content -LiteralPath $env:STUDIO_TEST_SCAN_FILE
exit 0
'@ | Set-Content -LiteralPath $scanMock -Encoding ASCII
@'
$joined = $args -join ' '
foreach ($option in @('StrictHostKeyChecking=yes','BatchMode=yes','PreferredAuthentications=none','PubkeyAuthentication=no','PasswordAuthentication=no','KbdInteractiveAuthentication=no','HostbasedAuthentication=no','GSSAPIAuthentication=no')) {
    if (!$joined.Contains($option)) { throw "Probe omitted $option" }
}
Write-Output 'WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!'
exit 255
'@ | Set-Content -LiteralPath $sshExe -Encoding ASCII
function Assert-Stopped {
    $stopped = $false
    try { Recover-HostKey } catch { if ($_.Exception.Message.StartsWith('STOP:')) { $stopped = $true } else { throw } }
    if (!$stopped) { throw 'Recovery unexpectedly succeeded' }
}
try {
    $old = Join-Path $root 'old'
    $new = Join-Path $root 'new'
    foreach ($file in @($old,$new)) {
        & $keygenExe -q -t ed25519 -N '""' -f $file
        if ($LASTEXITCODE -ne 0) { throw 'Synthetic native key creation failed' }
    }
    $oldFingerprint = ((& $keygenExe -E sha256 -lf "$old.pub") -split '\s+')[1]
    $newFingerprint = ((& $keygenExe -E sha256 -lf "$new.pub") -split '\s+')[1]
    $newParts = (Get-Content -LiteralPath "$new.pub" -Raw).Trim() -split '\s+'
    $oldParts = (Get-Content -LiteralPath "$old.pub" -Raw).Trim() -split '\s+'
    $newRow = "$ip ssh-ed25519 $($newParts[1])"
    $oldRow = "$ip ssh-ed25519 $($oldParts[1])"
    Set-Content -LiteralPath $env:STUDIO_TEST_SCAN_FILE -Value $newRow -Encoding ASCII
    $commonBase = @('-F','none','-p','22')
    $hostOpts = @('-o','UpdateHostKeys=no')
    $target = "root@$ip"
    if ((Get-HostKeyProbe) -notmatch 'REMOTE HOST IDENTIFICATION HAS CHANGED') { throw 'Probe failed to recognize host change' }
    $script:answer = ''
    Assert-Stopped
    if ((Test-Path -LiteralPath $hostPin) -or (Test-Path -LiteralPath $env:STUDIO_TEST_SCAN_LOG)) { throw 'Cancelled verification performed a scan or saved key' }
    $script:answer = $oldFingerprint
    Assert-Stopped
    if (Test-Path -LiteralPath $hostPin) { throw 'Mismatched fingerprint saved a key' }
    $script:answer = $newFingerprint
    Set-Content -LiteralPath $env:STUDIO_TEST_SCAN_FILE -Value @($newRow,$oldRow) -Encoding ASCII
    Assert-Stopped
    if (Test-Path -LiteralPath $hostPin) { throw 'Ambiguous scan saved a key' }
    Set-Content -LiteralPath $env:STUDIO_TEST_SCAN_FILE -Value $newRow -Encoding ASCII
    Recover-HostKey
    if ((Get-Content -LiteralPath $hostPin -Raw).Trim() -cne $newRow) { throw 'Verified key not saved' }
    Use-HostPin
    if ($hostPolicy -ne 'yes' -or $hostOpts -notcontains "UserKnownHostsFile=~/.ssh/business-studio-$ip-hostkey" -or $hostOpts -notcontains 'HostKeyAlgorithms=ssh-ed25519' -or $hostOpts -notcontains 'GlobalKnownHostsFile=none') { throw 'Pin not enforced' }
    Set-Content -LiteralPath $hostPin -Value $oldRow -Encoding ASCII
    $script:answer = $oldFingerprint
    Assert-Stopped
    if ((Get-Content -LiteralPath $hostPin -Raw).Trim() -cne $oldRow) { throw 'Mismatch modified established pin' }
    $script:answer = $newFingerprint
    Recover-HostKey
    if ((Get-Content -LiteralPath $hostPin -Raw).Trim() -cne $newRow) { throw 'Verified replacement failed' }
    if ((Get-Content -LiteralPath $known -Raw).Trim() -cne $knownOriginal) { throw 'Global known_hosts was modified' }
    Write-Host 'PASS Windows host-key change: native fingerprint verification, cancellation, mismatch, ambiguous scan, verified pin and replacement'
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:STUDIO_TEST_SCAN_FILE,Env:STUDIO_TEST_SCAN_LOG -ErrorAction SilentlyContinue
}
