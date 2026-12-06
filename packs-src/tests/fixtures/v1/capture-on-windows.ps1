<#
  Captures GENUINE version 1 backups on real Windows, for test-v1-restore.ps1.
  Run ONLY inside Windows Sandbox (or a throwaway virtual machine with -ThrowawayMachine): it runs the original version 1
  Apply, which really changes Windows settings. Windows Sandbox discards everything when it is closed. It refuses to
  start anywhere else, and needs the whole repository copy (it loads packs-src\tests\lib\IsolationGuard.ps1).

  Steps (inside Windows Sandbox, PowerShell as administrator):
    1. Copy the repository and the ORIGINAL apply-capable script into the sandbox. The original is in git:
         git show a3d0c98:packs-src/scripts/LioTweaks-v1.ps1 > LioTweaks-v1-original.ps1
       (a3d0c98 is the last version 1 that could still Apply; it writes the same backup format as every v1.)
    2. powershell -ExecutionPolicy Bypass -File capture-on-windows.ps1 -Original .\LioTweaks-v1-original.ps1
    3. Copy the folder it prints (windows-<build>-<time>) out of the sandbox into
         packs-src/tests/fixtures/v1/windows/
       test-v1-restore.ps1 picks up every backup-*.json in there automatically, together with the
       pc-after-apply.json this script writes next to them.
  If Windows shows a security warning, stop and record it. Do not bypass it.
#>
param([Parameter(Mandatory = $true)][string]$Original, [switch]$ThrowawayMachine, [string]$ConfirmPhrase)
# Refuse unless isolated, before anything is read or changed: this runs the ORIGINAL version 1 Apply, which really
# changes Windows. Windows Sandbox (decided by the process token, not by USERNAME) after typing SANDBOX, or a disposable
# virtual machine started with -ThrowawayMachine after typing THIS-PC-IS-DISPOSABLE. Nothing else.
. (Join-Path (Split-Path -Parent $PSScriptRoot) '../lib/IsolationGuard.ps1')
if (-not (Test-VoidIsWindows)) { [Console]::Error.WriteLine('REFUSED: capture-on-windows.ps1 only runs on Windows (Windows Sandbox or a disposable virtual machine). Nothing was changed.'); exit 2 }
$guard = Confirm-VoidIsolated -Purpose 'capture-on-windows.ps1' -Identity ([Security.Principal.WindowsIdentity]::GetCurrent()) -ThrowawayMachine:$ThrowawayMachine -ConfirmPhrase $ConfirmPhrase -Ask {
    param($want) Read-Host "This runs the original Lio Tweaks v1 Apply and CHANGES Windows settings. Type $want to continue"
}
if (-not $guard.Allowed) { [Console]::Error.WriteLine("REFUSED: $($guard.Reason). Nothing was changed."); exit 2 }
$ErrorActionPreference = 'Stop'
$build = (Get-CimInstance Win32_OperatingSystem).BuildNumber
$out = Join-Path $PWD ("windows-$build-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory $out | Out-Null
$v1dir = Join-Path $env:LOCALAPPDATA 'LioTweaks'
Remove-Item $v1dir -Recurse -Force -ErrorAction SilentlyContinue

foreach ($p in 'fps', 'input', 'network') {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Original -Pack $p -Mode Apply | Out-Host
    $f = Join-Path $v1dir "backup-$p.json"
    if (Test-Path $f) { Copy-Item $f (Join-Path $out "backup-$p.json") } else { Write-Host "No backup was written for $p" -ForegroundColor Yellow }
}

# The state the backups must be restored FROM, in the form test-v1-restore.ps1 reads (registry values as v1 changed them,
# power plans, active plan, network adapters with their saved static DNS)
$keys = @(
    'HKCU:\Software\Microsoft\GameBar|AutoGameModeEnabled', 'HKCU:\Software\Microsoft\GameBar|AllowAutoGameMode', 'HKCU:\System\GameConfigStore|GameDVR_Enabled',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR|AppCaptureEnabled', 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers|HwSchMode',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize|EnableTransparency', 'HKCU:\Control Panel\Mouse|MouseSpeed', 'HKCU:\Control Panel\Mouse|MouseThreshold1',
    'HKCU:\Control Panel\Mouse|MouseThreshold2', 'HKCU:\Control Panel\Keyboard|KeyboardDelay', 'HKCU:\Control Panel\Keyboard|KeyboardSpeed',
    'HKCU:\Control Panel\Accessibility\StickyKeys|Flags', 'HKCU:\Control Panel\Accessibility\Keyboard Response|Flags', 'HKCU:\Control Panel\Accessibility\ToggleKeys|Flags',
    'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile|NetworkThrottlingIndex', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization|DODownloadMode')
$reg = [ordered]@{}
foreach ($k in $keys) {
    $path, $name = $k -split '\|', 2
    if (-not (Test-Path $path)) { continue }
    $item = Get-Item $path
    if ($item.GetValueNames() -contains $name) { $reg[$k] = [ordered]@{ Kind = $item.GetValueKind($name).ToString(); Value = $item.GetValue($name) } }
}
$plans = [ordered]@{}
foreach ($l in (powercfg /list)) { if ($l -match '([0-9a-fA-F-]{36})\s+\((.*)\)') { $plans[$Matches[1].ToLower()] = $Matches[2] } }
$active = if ((powercfg /getactivescheme) -join ' ' -match '([0-9a-fA-F-]{36})') { $Matches[1].ToLower() }
$adapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object {
    $ns = ''; try { $ns = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($_.InterfaceGuid)" -Name NameServer -ErrorAction Stop).NameServer } catch { }
    [ordered]@{ Name = $_.Name; Index = $_.ifIndex; InterfaceGuid = $_.InterfaceGuid; Static = $ns } })
[ordered]@{ plans = $plans; active = $active; adapters = $adapters; registryAfterApply = $reg; capturedOn = "Windows build $build, PowerShell $($PSVersionTable.PSVersion)" } |
    ConvertTo-Json -Depth 6 | Set-Content (Join-Path $out 'pc-after-apply.json') -Encoding UTF8
Write-Host ''
Write-Host "Genuine backups captured in: $out" -ForegroundColor Green
Get-ChildItem $out | ForEach-Object { '{0}  {1}' -f (Get-FileHash $_.FullName).Hash, $_.Name }
