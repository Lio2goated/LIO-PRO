<#
  Builds genuine v1 backup fixtures by running the ORIGINAL v1 apply code (the version shipped before the
  2026-12-06 remediation, commit d8cd118) against a simulated registry, power plans and network adapters.
  The JSON is written by v1's own Read-Backup / Set-Reg / Save-Backup functions, so it has exactly the structure
  real customer backups have. PowerShell 7 writes UTF-8 without a BOM; a BOM copy is also made because
  Windows PowerShell 5.1 (what customers ran) writes one.
    pwsh -NoProfile -File make-genuine-fixtures.ps1 [-Original <path to the original LioTweaks-v1.ps1>]   (Linux/macOS only)
  Real-Windows fixtures are captured separately with capture-on-windows.ps1 (Windows Sandbox).
#>
param([string]$Original, [switch]$AssumeWindows)
# Linux/macOS only, refused before anything else: it runs the original v1 apply code with only some Windows commands
# replaced, so on Windows anything not replaced would reach the real PC. (-AssumeWindows only lets the refusal be tested.)
if ($AssumeWindows -or [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    [Console]::Error.WriteLine('REFUSED: make-genuine-fixtures.ps1 must not run on Windows - it runs original v1 apply code. Use capture-on-windows.ps1 in Windows Sandbox for real-Windows fixtures. Nothing was read or changed.')
    exit 3
}
$ErrorActionPreference = 'Stop'
$out = Join-Path $PSScriptRoot 'genuine'
if (-not $Original) {
    $Original = Join-Path ([IO.Path]::GetTempPath()) 'LioTweaks-v1-d8cd118.ps1'
    $txt = git -C $PSScriptRoot show d8cd118:packs-src/scripts/LioTweaks-v1.ps1
    Set-Content -LiteralPath $Original -Value ($txt -join "`n")
}
$src = Get-Content -LiteralPath $Original -Raw
$cut = $src.IndexOf("#  MAIN"); if ($cut -lt 0) { throw 'MAIN marker not found in the original script' }
$functionsOnly = $src.Substring(0, $src.LastIndexOf("# =====", $cut))

function New-Scenario($Name, $Values, $Plans, $Active, $Adapters, [int]$Runs = 1, $Packs = @('fps', 'input', 'network')) {
    $global:FakeReg = @{}; foreach ($k in $Values.Keys) { $global:FakeReg[$k] = $Values[$k] }
    $global:FakePlans = [ordered]@{}; foreach ($k in $Plans.Keys) { $global:FakePlans[$k] = $Plans[$k] }; $global:FakeActive = $Active
    $global:FakeAdapters = $Adapters; $global:FakeUsb = @{}
    $dir = Join-Path $out $Name; New-Item -ItemType Directory $dir -Force | Out-Null
    $env:LOCALAPPDATA = Join-Path ([IO.Path]::GetTempPath()) ("v1gen-" + [guid]::NewGuid()); New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
    . ([scriptblock]::Create($functionsOnly))
    foreach ($run in 1..$Runs) {
        foreach ($p in $Packs) {
            $B = Read-Backup $p
            switch ($p) { 'fps' { Invoke-FpsApply $B } 'input' { Invoke-InputApply $B } 'network' { Invoke-NetworkApply $B } }
            Save-Backup $p $B
        }
    }
    foreach ($p in $Packs) {
        $f = Join-Path $env:LOCALAPPDATA "LioTweaks/backup-$p.json"
        Copy-Item -LiteralPath $f (Join-Path $dir "backup-$p.json") -Force
        $bytes = [IO.File]::ReadAllBytes($f); [IO.File]::WriteAllBytes((Join-Path $dir "backup-$p.bom.json"), [byte[]](0xEF, 0xBB, 0xBF) + $bytes)
    }
    $state = [ordered]@{ plans = $global:FakePlans; active = $global:FakeActive; adapters = $Adapters; registryAfterApply = $global:FakeReg }
    $state | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $dir 'pc-after-apply.json')
    Remove-Item -LiteralPath $env:LOCALAPPDATA -Recurse -Force
}

# ---- simulated Windows used by the original apply code ----
function Test-Path { param([Parameter(Position = 0)]$Path, $LiteralPath, $PathType) $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    if ($p -like 'HK*:*') { return [bool]($global:FakeReg.Keys | Where-Object { $_.StartsWith("$p|") }) -or $true }
    if ($PathType) { Microsoft.PowerShell.Management\Test-Path -LiteralPath $p -PathType $PathType } else { Microsoft.PowerShell.Management\Test-Path -LiteralPath $p } }
function Get-Item { param([Parameter(Position = 0)]$Path, $LiteralPath, [switch]$Force) $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    if ($p -notlike 'HK*:*') { return Microsoft.PowerShell.Management\Get-Item -LiteralPath $p -Force }
    $o = [pscustomobject]@{ P = $p }
    $o | Add-Member ScriptMethod GetValueNames { @($global:FakeReg.Keys | Where-Object { $_.StartsWith("$($this.P)|") } | ForEach-Object { $_.Split('|')[1] }) }
    $o | Add-Member ScriptMethod GetValueKind { param($n) $global:FakeReg["$($this.P)|$n"].Kind }
    $o | Add-Member ScriptMethod GetValue { param($n) $global:FakeReg["$($this.P)|$n"].Value }
    return $o }
function New-Item { param([Parameter(Position = 0)]$Path, $ItemType, [switch]$Force) if ($Path -like 'HK*:*') { return } Microsoft.PowerShell.Management\New-Item -Path $Path -ItemType $ItemType -Force:$Force }
function New-ItemProperty { param($Path, $Name, $PropertyType, $Value, [switch]$Force)
    $v = $Value; if ($PropertyType -eq 'DWord') { $v = [int32]([int64]$Value -band 0xFFFFFFFF -bor 0); if ([int64]$Value -gt [int32]::MaxValue) { $v = [int32]([int64]$Value - 4294967296) } }
    $global:FakeReg["$Path|$Name"] = @{ Kind = $PropertyType; Value = $v } }
function Get-ItemProperty { param($Path, $Name, $ErrorAction) $k = "$Path|$Name"; $hit = $global:FakeAdapters | Where-Object { $Path -like "*$($_.InterfaceGuid)" }
    if ($Name -eq 'NameServer' -and $hit) { return [pscustomobject]@{ NameServer = $hit.Static } }
    if ($global:FakeReg.ContainsKey($k)) { return [pscustomobject]@{ $Name = $global:FakeReg[$k].Value } }; throw 'not found' }
function powercfg { $a = @($args)
    switch -regex ($a[0]) {
        '^/getactivescheme$' { return "Power Scheme GUID: $global:FakeActive  ($($global:FakePlans[$global:FakeActive]))" }
        '^/list$' { return ($global:FakePlans.Keys | ForEach-Object { "Power Scheme GUID: $_  ($($global:FakePlans[$_]))" }) }
        '^-duplicatescheme$' { $g = [guid]::NewGuid().ToString(); $global:FakePlans[$g] = 'Ultimate Performance'; return "Power Scheme GUID: $g  (Ultimate Performance)" }
        '^/changename$' { $global:FakePlans[$a[1]] = $a[2]; return }
        '^/setactive$' { $global:FakeActive = $a[1]; return }
        '^/query$' { $u = $global:FakeUsb[$a[1]]; if (-not $u) { $u = @(1, 1) }; return "    Current AC Power Setting Index: 0x{0:x8}`n    Current DC Power Setting Index: 0x{1:x8}" -f $u[0], $u[1] }
        '^/set(ac|dc)valueindex$' { if (-not $global:FakeUsb[$a[1]]) { $global:FakeUsb[$a[1]] = @(1, 1) }; $i = if ($a[0] -eq '/setacvalueindex') { 0 } else { 1 }; $global:FakeUsb[$a[1]][$i] = [int]$a[4]; return }
    } }
function Get-NetAdapter { param([switch]$Physical, $ErrorAction) $global:FakeAdapters | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Status = 'Up'; ifIndex = $_.Index; InterfaceGuid = $_.InterfaceGuid } } }
function Set-DnsClientServerAddress { param($InterfaceIndex, $ServerAddresses, [switch]$ResetServerAddresses) }
function ipconfig { }
function Test-Connection { param($TargetName, $Count, $ErrorAction) 1..2 | ForEach-Object { [pscustomobject]@{ Latency = 20; ResponseTime = 20 } } }
function Start-Sleep { }
function Get-CimInstance { param($ClassName, $ErrorAction) }
function Write-Host { }

$fresh = @{
    'HKCU:\System\GameConfigStore|GameDVR_Enabled' = @{ Kind = 'DWord'; Value = 1 }
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR|AppCaptureEnabled' = @{ Kind = 'DWord'; Value = 1 }
    'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers|HwSchMode' = @{ Kind = 'DWord'; Value = 1 }
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize|EnableTransparency' = @{ Kind = 'DWord'; Value = 1 }
    'HKCU:\Control Panel\Mouse|MouseSpeed' = @{ Kind = 'String'; Value = '1' }
    'HKCU:\Control Panel\Mouse|MouseThreshold1' = @{ Kind = 'String'; Value = '6' }
    'HKCU:\Control Panel\Mouse|MouseThreshold2' = @{ Kind = 'String'; Value = '10' }
    'HKCU:\Control Panel\Keyboard|KeyboardDelay' = @{ Kind = 'String'; Value = '1' }
    'HKCU:\Control Panel\Keyboard|KeyboardSpeed' = @{ Kind = 'String'; Value = '31' }
    'HKCU:\Control Panel\Accessibility\StickyKeys|Flags' = @{ Kind = 'String'; Value = '510' }
    'HKCU:\Control Panel\Accessibility\Keyboard Response|Flags' = @{ Kind = 'String'; Value = '126' }
    'HKCU:\Control Panel\Accessibility\ToggleKeys|Flags' = @{ Kind = 'String'; Value = '62' }
    'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile|NetworkThrottlingIndex' = @{ Kind = 'DWord'; Value = 10 }
}
$plans = [ordered]@{ '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Balanced'; '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'High performance' }
$dhcp = @(@{ Name = 'Ethernet'; Index = 7; InterfaceGuid = '{4F1A2B3C-1111-2222-3333-444455556666}'; Static = '' })
$static = @(@{ Name = 'Ethernet'; Index = 7; InterfaceGuid = '{4F1A2B3C-1111-2222-3333-444455556666}'; Static = '192.168.1.10,8.8.8.8' }, @{ Name = 'Wi-Fi'; Index = 12; InterfaceGuid = '{9A8B7C6D-AAAA-BBBB-CCCC-DDDDEEEEFFFF}'; Static = '' })
$tuned = @{}; foreach ($k in $fresh.Keys) { $tuned[$k] = $fresh[$k] }
$tuned['HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile|NetworkThrottlingIndex'] = @{ Kind = 'DWord'; Value = -1 }
$tuned['HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization|DODownloadMode'] = @{ Kind = 'DWord'; Value = 1 }
$tuned['HKCU:\Software\Microsoft\GameBar|AutoGameModeEnabled'] = @{ Kind = 'DWord'; Value = 0 }

New-Scenario 'fresh-pc' $fresh $plans '381b4222-f694-41f0-9685-ff5bb260df2e' $dhcp
New-Scenario 'static-dns-two-adapters' $fresh $plans '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' $static
New-Scenario 'already-tuned-pc' $tuned $plans '381b4222-f694-41f0-9685-ff5bb260df2e' $dhcp
New-Scenario 'applied-twice' $fresh $plans '381b4222-f694-41f0-9685-ff5bb260df2e' $dhcp -Runs 2
New-Scenario 'no-adapters' $fresh $plans '381b4222-f694-41f0-9685-ff5bb260df2e' @() -Packs @('network')
"Genuine fixtures written to $out"
Get-ChildItem $out -Recurse -File | ForEach-Object { '{0}  {1}' -f (Get-FileHash $_.FullName).Hash.Substring(0, 16), $_.FullName.Substring($out.Length + 1) }
