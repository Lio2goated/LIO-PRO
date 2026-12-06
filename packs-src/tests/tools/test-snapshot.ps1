# Runs Save-VoidSnapshot against stand-in Windows readers (any OS). Checks the 2026-12-06 fixes are in the output.
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("voidsnap-" + [guid]::NewGuid()); New-Item -ItemType Directory $root | Out-Null
$fails = 0; $passes = 0
function Check($c, $m) { if ($c) { $script:passes++; "PASS  $m" } else { $script:fails++; "FAIL  $m" } }
$sid = 'S-1-5-21-555-1001'
$U = "Registry::HKEY_USERS\$sid"; $M = 'Registry::HKEY_LOCAL_MACHINE'
$cls = "$M\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}"
$global:Fake = @{
    "$U\Control Panel\Keyboard" = @{ KeyboardDelay = @('String', '1') }
    "$U\Software\Microsoft\GameBar" = @{}
    "$M\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" = @{ NetworkThrottlingIndex = @('DWord', -1) }
    "$M\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore" = @{ SystemRestorePointCreationFrequency = @('DWord', 1440) }
    "$M\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" = @{ ProfileImagePath = @('ExpandString', (Join-Path $root 'Users\gamer')) }
    "$cls\0007" = @{ NetCfgInstanceId = @('String', '{AAAA0000-1111-2222-3333-444455556666}'); PnPCapabilities = @('DWord', 24) }
    "$M\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\{AAAA0000-1111-2222-3333-444455556666}" = @{ NameServer = @('String', '192.168.1.10,8.8.8.8') }
}
function New-FakeKey($p) {
    $o = [pscustomobject]@{ P = $p; PSPath = $p; PSChildName = ($p -split '\\')[-1] }
    $o | Add-Member ScriptMethod GetValueNames { @($global:Fake[$this.P].Keys) }
    $o | Add-Member ScriptMethod GetValueKind { param($n) $global:Fake[$this.P][$n][0] }
    $o | Add-Member ScriptMethod GetValue { param($n, $d, $opt) $global:Fake[$this.P][$n][1] }
    return $o
}
function Test-Path { param([Parameter(Position = 0)]$Path, $LiteralPath) $p = if ($LiteralPath) { $LiteralPath } else { $Path }; if ("$p" -like 'Registry::*') { return $global:Fake.ContainsKey($p) }; Microsoft.PowerShell.Management\Test-Path -LiteralPath $p }
function Get-Item { param([Parameter(Position = 0)]$Path, $LiteralPath) $p = if ($LiteralPath) { $LiteralPath } else { $Path }; if ("$p" -like 'Registry::*') { return (New-FakeKey $p) }; Microsoft.PowerShell.Management\Get-Item -LiteralPath $p }
function Get-ChildItem { param([Parameter(Position = 0)]$Path, $LiteralPath) $p = if ($LiteralPath) { $LiteralPath } else { $Path }; if ("$p" -like 'Registry::*') { return @($global:Fake.Keys | Where-Object { $_ -like "$p\*" } | ForEach-Object { New-FakeKey $_ }) }; Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath $p }
function Get-ItemProperty { param($LiteralPath) $o = [ordered]@{}; foreach ($n in $global:Fake[$LiteralPath].Keys) { $o[$n] = $global:Fake[$LiteralPath][$n][1] }; [pscustomobject]$o }
function Get-CimInstance { param($ClassName, $Filter, $Namespace, $ErrorAction) switch ($ClassName) { 'Win32_Process' { [pscustomobject]@{ Name = 'explorer.exe' } } 'Win32_VideoController' { [pscustomobject]@{ Name = 'GPU'; CurrentHorizontalResolution = 2560; CurrentVerticalResolution = 1440; CurrentRefreshRate = 144 } } default { } } }
function Invoke-CimMethod { param($InputObject, $MethodName) [pscustomobject]@{ Sid = $sid } }
function powercfg { $a = @($args); switch ($a[0]) { '/getactivescheme' { 'Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced)' } '/list' { 'Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced) *'; 'Power Scheme GUID: 11111111-2222-3333-4444-555555555555  (Mein Plan)' } '/query' { "    Aktueller Index: 0x00000001`n    Aktueller Index: 0x00000000" } } }
function Get-NetAdapter { param([switch]$Physical, $ErrorAction) [pscustomobject]@{ Name = 'Ethernet'; Status = 'Up'; ifIndex = 7; InterfaceGuid = '{AAAA0000-1111-2222-3333-444455556666}' } }
function Get-DnsClientServerAddress { param($InterfaceIndex, $AddressFamily, $ErrorAction) [pscustomobject]@{ ServerAddresses = @('1.1.1.1', '1.0.0.1') } }
function Add-Type { throw 'no native calls in this test' }
$desk = Join-Path $root 'Desktop'; New-Item -ItemType Directory $desk | Out-Null
. (Join-Path $PSScriptRoot 'Save-VoidSnapshot.ps1')
Save-VoidSnapshot 't' -Folder $desk | Out-Null
$t = Get-Content (Join-Path $desk 'void-snapshot-t.txt')
Check ($t[0] -match [regex]::Escape($sid)) 'reads the desktop account (HKEY_USERS\<SID of explorer.exe owner>), not HKCU'
Check ($t -contains 'USER\Control Panel\Keyboard\KeyboardDelay = String 1') 'shows the value type and value'
Check ($t -contains 'USER\Control Panel\Keyboard\KeyboardSpeed = (not set)') "a missing value in an existing folder is '(not set)'"
Check ($t -contains 'USER\Control Panel\Mouse\MouseSpeed = (no folder)') "a missing folder is '(no folder)'"
Check (@($t | Where-Object { $_ -match 'NetworkThrottlingIndex = DWord 0xffffffff' }).Count -eq 1) 'DWord shown as unsigned hex (0xffffffff)'
Check (@($t | Where-Object { $_ -match 'SystemRestorePointCreationFrequency = DWord 0x000005a0 \(1440\)' }).Count -eq 1) 'records the restore-point frequency value'
Check (@($t | Where-Object { $_ -match '^USB selective suspend 381b4222.*AC 1 / DC 0$' }).Count -eq 1 -and @($t | Where-Object { $_ -match '^USB selective suspend 11111111' }).Count -eq 1) 'USB values as numbers for every plan, on a non-English Windows'
Check (@($t | Where-Object { $_ -match '^Power mode' }).Count -ge 1) 'power mode line present (unreadable here is labelled, not hidden)'
Check ($t -contains 'Network adapter Ethernet [Up] PnPCapabilities = DWord 0x00000018 (24)') 'reads PnPCapabilities from the adapter driver key'
Check ($t -contains 'Network adapter Ethernet saved static DNS (NameServer) = String 192.168.1.10,8.8.8.8') 'records the saved static DNS'
Check ($t -contains 'Network adapter Ethernet DNS in use = 1.1.1.1, 1.0.0.1') 'records the DNS in use'
Check ($t -contains 'Graphics GPU: 2560 x 1440 at 144 Hz') 'records the display mode'
$e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Save-VoidSnapshot.ps1'), [ref]$null, [ref]$e)
Check (@($e).Count -eq 0) 'parses with 0 errors'
if (Get-Command Invoke-ScriptAnalyzer -ErrorAction SilentlyContinue) {
    $f = @(Invoke-ScriptAnalyzer (Join-Path $PSScriptRoot 'Save-VoidSnapshot.ps1') -Settings @{ Rules = @{ PSUseCompatibleSyntax = @{ Enable = $true; TargetVersions = @('5.1') } } } -IncludeRule PSUseCompatibleSyntax)
    Check ($f.Count -eq 0) "Windows PowerShell 5.1 syntax: $($f.Count) findings"
}
Remove-Item $root -Recurse -Force
"$passes passed, $fails failed"
if ($fails) { exit 1 }
