<#
  LIO TWEAKS TEST KIT - READ ONLY. This script never changes any setting.
  It records the settings Lio Tweaks touches, using Windows' own tools (not Lio Tweaks' code),
  so a tester can check the app independently.

  Run in PowerShell from the PLAYER's Windows account (right-click Start > Terminal (Admin) for
  restore points):
    powershell -ExecutionPolicy Bypass -File LioTestKit.ps1 -Snapshot before
    powershell -ExecutionPolicy Bypass -File LioTestKit.ps1 -Snapshot after-optimize
    powershell -ExecutionPolicy Bypass -File LioTestKit.ps1 -Compare before after-optimize
    powershell -ExecutionPolicy Bypass -File LioTestKit.ps1 -Show after-optimize
  Files are saved in Desktop\LioTestKit.
#>
param([string]$Snapshot, [string[]]$Compare, [string]$Show)
$ErrorActionPreference = 'Continue'
$dir = Join-Path ([Environment]::GetFolderPath('Desktop')) 'LioTestKit'
if (-not (Test-Path $dir)) { New-Item -ItemType Directory $dir | Out-Null }

function Get-Val($path, $name) {
    try {
        $k = Get-Item -LiteralPath $path -ErrorAction Stop
        if ($k.GetValueNames() -notcontains $name) { return '(not set)' }
        return [string]$k.GetValue($name, $null, 'DoNotExpandEnvironmentNames')
    } catch { return '(key missing)' }
}
function Native($exe, $a) { try { return (& $exe @a 2>&1 | ForEach-Object { [string]$_ }) } catch { return @("error: $($_.Exception.Message)") } }

function New-Snapshot {
    $s = [ordered]@{}
    $s['_taken'] = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $s['_account'] = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $os = Get-CimInstance Win32_OperatingSystem
    $s['_windows'] = "$($os.Caption) build $($os.BuildNumber)"

    # --- Registry values Lio Tweaks may change (read straight from the registry) ---
    $reg = @(
        @('HKCU:\System\GameConfigStore', 'GameDVR_Enabled'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'AppCaptureEnabled'),
        @('HKCU:\Software\Microsoft\GameBar', 'AutoGameModeEnabled'),
        @('HKCU:\Software\Microsoft\GameBar', 'AllowAutoGameMode'),
        @('HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers', 'HwSchMode'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'EnableTransparency'),
        @('HKCU:\Control Panel\Desktop\WindowMetrics', 'MinAnimate'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced', 'TaskbarAnimations'),
        @('HKCU:\Control Panel\Desktop', 'MenuShowDelay'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SubscribedContent-338389Enabled'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SystemPaneSuggestionsEnabled'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SoftLandingEnabled'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement', 'ScoobeSystemSettingEnabled'),
        @('HKCU:\Control Panel\Mouse', 'MouseSpeed'), @('HKCU:\Control Panel\Mouse', 'MouseThreshold1'), @('HKCU:\Control Panel\Mouse', 'MouseThreshold2'),
        @('HKCU:\Control Panel\Keyboard', 'KeyboardDelay'), @('HKCU:\Control Panel\Keyboard', 'KeyboardSpeed'),
        @('HKCU:\Control Panel\Accessibility\StickyKeys', 'Flags'),
        @('HKCU:\Control Panel\Accessibility\Keyboard Response', 'Flags'),
        @('HKCU:\Control Panel\Accessibility\ToggleKeys', 'Flags'),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization', 'DODownloadMode'),
        @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile', 'NetworkThrottlingIndex'),
        @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore', 'SystemRestorePointCreationFrequency')
    )
    foreach ($r in $reg) { $s["registry: $($r[0])\$($r[1])"] = Get-Val $r[0] $r[1] }
    $gp = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    if (Test-Path $gp) { $k = Get-Item $gp; foreach ($n in $k.GetValueNames()) { $s["graphics preference: $n"] = [string]$k.GetValue($n) } }
    else { $s['graphics preference: (none)'] = '(key missing)' }

    # --- Displays ---
    foreach ($v in @(Get-CimInstance Win32_VideoController)) {
        $s["display: $($v.Name)"] = "$($v.CurrentHorizontalResolution)x$($v.CurrentVerticalResolution) @ $($v.CurrentRefreshRate)Hz (driver $($v.DriverVersion), $(if ($v.DriverDate) { $v.DriverDate.ToString('yyyy-MM-dd') }))"
    }

    # --- Power ---
    $s['power: active plan'] = ((Native 'powercfg.exe' @('/getactivescheme')) -join ' ').Trim()
    $s['power: all plans'] = ((Native 'powercfg.exe' @('/list')) | Where-Object { $_ -match 'GUID' } | ForEach-Object { $_.Trim() }) -join ' | '
    $q = (Native 'powercfg.exe' @('/query', 'scheme_current', '2a737441-1930-4402-8d77-b2bebba308a3', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226')) -join "`n"
    $hex = @([regex]::Matches($q, '0x([0-9a-fA-F]{8})') | ForEach-Object { $_.Groups[1].Value })
    $s['power: USB selective suspend (AC/DC, 1=on 0=off)'] = if ($hex.Count -ge 2) { "$([Convert]::ToInt32($hex[-2],16))/$([Convert]::ToInt32($hex[-1],16))" } else { 'not shown on this PC' }
    $s['power: sleep states'] = ((Native 'powercfg.exe' @('/a')) | Select-Object -First 4 | ForEach-Object { $_.Trim() }) -join ' | '
    try {
        if (-not ('LioKitPower' -as [type])) {
            Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class LioKitPower {
              [DllImport("powrprof.dll")] static extern uint PowerGetEffectiveOverlayScheme(out Guid g);
              [DllImport("powrprof.dll")] static extern uint PowerGetUserConfiguredACPowerMode(out Guid g);
              public static string Overlay() { try { Guid g; return PowerGetEffectiveOverlayScheme(out g)==0 ? g.ToString() : "error"; } catch (EntryPointNotFoundException) { return "not available"; } }
              public static string UserAc() { try { Guid g; return PowerGetUserConfiguredACPowerMode(out g)==0 ? g.ToString() : "error"; } catch (EntryPointNotFoundException) { return "not available"; } } }'
        }
        $names = @{ 'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best performance'; '00000000-0000-0000-0000-000000000000' = 'Balanced'; '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best power efficiency' }
        $o = [LioKitPower]::Overlay(); $u = [LioKitPower]::UserAc()
        $s['power: power mode in effect now'] = "$o ($($names[$o]))"
        $s['power: power mode chosen in Settings (plugged in)'] = "$u ($($names[$u]))"
    } catch { $s['power: power mode'] = "could not read: $($_.Exception.Message)" }
    try { $b = Get-CimInstance Win32_Battery | Select-Object -First 1; $s['power: battery'] = if ($b) { "present, status $($b.BatteryStatus) (1=on battery, 2=plugged in), $($b.EstimatedChargeRemaining)%" } else { 'none (desktop)' } } catch { }

    # --- Network ---
    $cls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    foreach ($a in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)) {
        $pm = try { [string](Get-NetAdapterPowerManagement -Name $a.Name -ErrorAction Stop).AllowComputerToTurnOffDevice } catch { 'n/a' }
        $key = Get-ChildItem $cls -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' -and [string]$_.GetValue('NetCfgInstanceId') -eq [string]$a.InterfaceGuid } | Select-Object -First 1
        $pnp = if ($key) { $v = $key.GetValue('PnPCapabilities'); if ($null -eq $v) { '(not set = Windows may turn it off)' } else { "$v $(if ($v -band 0x10) { '(power saving OFF)' } else { '' })" } } else { '(driver key not found)' }
        $dns = try { (@((Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses) -join ', ') } catch { 'no IPv4' }
        $s["network: $($a.Name) [$($a.InterfaceDescription)]"] = "status $($a.Status); 'allow turn off' reported by Windows: $pm; PnPCapabilities: $pnp; DNS: $dns"
    }

    # --- Fortnite ---
    $ini = Join-Path $env:LOCALAPPDATA 'FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini'
    if (Test-Path $ini) {
        $s['fortnite: settings file SHA-256'] = (Get-FileHash $ini).Hash
        $want = 'bUseVSync', 'bMotionBlur', 'FrameRateLimit', 'PreferredRHI', 'sg.ResolutionQuality', 'sg.ViewDistanceQuality', 'sg.AntiAliasingQuality', 'sg.ShadowQuality', 'sg.GlobalIlluminationQuality', 'sg.ReflectionQuality', 'sg.PostProcessQuality', 'sg.TextureQuality', 'sg.EffectsQuality', 'sg.FoliageQuality', 'sg.ShadingQuality'
        foreach ($l in Get-Content $ini) { if ($l -match '^\s*([^=;\[]+?)\s*=\s*(.*)$' -and $want -contains $Matches[1]) { $s["fortnite: $($Matches[1])"] = $Matches[2].Trim() } }
    } else { $s['fortnite: settings file'] = '(not found)' }
    $man = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    foreach ($f in @(Get-ChildItem $man -Filter *.item -ErrorAction SilentlyContinue)) { try { $j = Get-Content $f.FullName -Raw | ConvertFrom-Json; if ($j.AppName -eq 'Fortnite') { $s['fortnite: install folder'] = $j.InstallLocation } } catch { } }

    # --- Lio Tweaks' own files + restore points ---
    $lt = Join-Path $env:ProgramData 'LioTweaks'
    $s['lio: files'] = if (Test-Path $lt) { (@(Get-ChildItem $lt -File | ForEach-Object { "$($_.Name) ($($_.Length) bytes, $($_.LastWriteTime.ToString('HH:mm:ss')))" }) -join ' | ') } else { '(no LioTweaks folder)' }
    try { $s['restore points'] = (@(Get-ComputerRestorePoint -ErrorAction Stop | ForEach-Object { "$($_.Description) @ $($_.ConvertToDateTime($_.CreationTime).ToString('yyyy-MM-dd HH:mm'))" }) -join ' | ') } catch { $s['restore points'] = "could not read (run as administrator): $($_.Exception.Message)" }
    return $s
}

if ($Snapshot) {
    $snap = New-Snapshot
    $file = Join-Path $dir "$Snapshot.json"
    $snap | ConvertTo-Json -Depth 4 | Set-Content -Path $file -Encoding UTF8
    $txt = Join-Path $dir "$Snapshot.txt"
    ($snap.GetEnumerator() | ForEach-Object { "{0} = {1}" -f $_.Key, $_.Value }) | Set-Content -Path $txt -Encoding UTF8
    Write-Host "Saved snapshot '$Snapshot' ($($snap.Count) items) to $file"
    Write-Host "Readable copy: $txt"
}
elseif ($Compare) {
    if ($Compare.Count -ne 2) { Write-Host 'Use: -Compare before after'; exit 1 }
    $a = Get-Content (Join-Path $dir "$($Compare[0]).json") -Raw | ConvertFrom-Json
    $b = Get-Content (Join-Path $dir "$($Compare[1]).json") -Raw | ConvertFrom-Json
    $keys = @($a.PSObject.Properties.Name + $b.PSObject.Properties.Name | Where-Object { $_ -notlike '_*' } | Select-Object -Unique)
    $out = @("Lio Tweaks Test Kit - compare '$($Compare[0])' ($($a._taken)) -> '$($Compare[1])' ($($b._taken))", '')
    $n = 0
    foreach ($k in $keys) {
        $x = [string]$a.$k; $y = [string]$b.$k
        if ($x -ne $y) { $n++; $out += "CHANGED  $k"; $out += "   was: $x"; $out += "   now: $y" }
    }
    $out += ''; $out += $(if ($n) { "$n item(s) changed." } else { 'NO DIFFERENCES - every recorded setting is identical.' })
    $out | ForEach-Object { Write-Host $_ }
    $out | Set-Content -Path (Join-Path $dir "compare-$($Compare[0])-vs-$($Compare[1]).txt") -Encoding UTF8
}
elseif ($Show) { Get-Content (Join-Path $dir "$Show.txt") }
else { Write-Host 'Use -Snapshot <name>, -Compare <name1> <name2>, or -Show <name>. Read-only: nothing on your PC is changed.' }
