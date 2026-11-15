<#
  =====================================================================
   LIO TWEAKS - Windows performance packs
   Created by slpet lio  -  https://liostweaks.netlify.app

   Every setting is backed up BEFORE it is changed, and the Undo file
   puts it back. Backups and logs are saved in:
       %LOCALAPPDATA%\LioTweaks
   Nothing here edits game files, installs drivers, or touches anti-cheat.
  =====================================================================
#>
param(
    [ValidateSet('fps', 'input', 'network', 'all')]
    [string]$Pack = 'all',

    [ValidateSet('Apply', 'Undo')]
    [string]$Mode = 'Apply'
)

$ErrorActionPreference = 'Stop'
try { $Host.UI.RawUI.WindowTitle = "Lio Tweaks - $Pack - $Mode" } catch { }
$BackupDir = Join-Path $env:LOCALAPPDATA 'LioTweaks'
$PackNames = @{ fps = 'FPS Boost Pack'; input = 'Input Delay Pack'; network = 'Network & Ping Pack' }
$script:Done = New-Object System.Collections.Generic.List[string]
$script:Skipped = New-Object System.Collections.Generic.List[string]
$script:NeedsRestart = $false

# ---------------------------------------------------------------------
#  Output helpers
# ---------------------------------------------------------------------
function Write-Title($text) {
    Write-Host ''
    Write-Host ('=' * 60) -ForegroundColor DarkMagenta
    Write-Host ("  " + $text) -ForegroundColor Magenta
    Write-Host ('=' * 60) -ForegroundColor DarkMagenta
}
function Write-Ok($text)   { Write-Host "  [OK]   $text" -ForegroundColor Green;  $script:Done.Add($text) }
function Write-Skip($text) { Write-Host "  [SKIP] $text" -ForegroundColor Yellow; $script:Skipped.Add($text) }
function Write-Info($text) { Write-Host "         $text" -ForegroundColor Gray }

# ---------------------------------------------------------------------
#  Safety checks
# ---------------------------------------------------------------------
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---------------------------------------------------------------------
#  Backup file (one per pack). Re-running Apply keeps the ORIGINAL values.
# ---------------------------------------------------------------------
function Get-BackupPath($p) { Join-Path $BackupDir "backup-$p.json" }

function Read-Backup($p) {
    $path = Get-BackupPath $p
    if (Test-Path $path) {
        $raw = Get-Content -Path $path -Raw | ConvertFrom-Json
        return @{
            created        = $raw.created
            registry       = @($raw.registry | Where-Object { $_ })
            powerPrevious  = $raw.powerPrevious
            powerCreated   = $raw.powerCreated
            usbSuspend     = $raw.usbSuspend
            dns            = @($raw.dns | Where-Object { $_ })
        }
    }
    return @{ created = (Get-Date).ToString('s'); registry = @(); powerPrevious = $null; powerCreated = $null; usbSuspend = $null; dns = @() }
}

function Save-Backup($p, $data) {
    if (-not (Test-Path $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
    $data | ConvertTo-Json -Depth 6 | Set-Content -Path (Get-BackupPath $p) -Encoding UTF8
}

# ---------------------------------------------------------------------
#  Registry helpers (record the old value, then change it)
# ---------------------------------------------------------------------
function Get-RegState($Path, $Name) {
    $state = [ordered]@{ Path = $Path; Name = $Name; Existed = $false; Type = $null; Value = $null }
    if (Test-Path $Path) {
        $key = Get-Item -Path $Path
        if ($key.GetValueNames() -contains $Name) {
            $state.Existed = $true
            $state.Type = $key.GetValueKind($Name).ToString()
            $state.Value = $key.GetValue($Name)
        }
    }
    return $state
}

function Set-Reg($B, $Path, $Name, $Type, $Value) {
    $already = $B.registry | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name }
    if (-not $already) { $B.registry += , (Get-RegState $Path $Name) }
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -PropertyType $Type -Value $Value -Force | Out-Null
}

function Restore-Registry($B) {
    foreach ($e in @($B.registry)) {
        try {
            if ($e.Existed) {
                if (-not (Test-Path $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
                $v = $e.Value
                if ($e.Type -eq 'DWord') { $v = [int64]$v; if ($v -gt [int32]::MaxValue) { $v = [int32]($v - 4294967296) } }
                New-ItemProperty -Path $e.Path -Name $e.Name -PropertyType $e.Type -Value $v -Force | Out-Null
            } elseif (Test-Path $e.Path) {
                Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction SilentlyContinue
            }
        } catch {
            Write-Skip "Couldn't restore $($e.Path)\$($e.Name): $($_.Exception.Message)"
        }
    }
}

# ---------------------------------------------------------------------
#  Live-apply mouse/keyboard settings without signing out
# ---------------------------------------------------------------------
function Initialize-Native {
    if (-not ('Lio.Native' -as [type])) {
        Add-Type -Namespace Lio -Name Native -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
[DllImport("user32.dll", EntryPoint = "SystemParametersInfo", SetLastError = true)]
public static extern bool SystemParametersInfoPtr(uint uiAction, uint uiParam, System.IntPtr pvParam, uint fWinIni);
'@
    }
}
function Update-MouseLive {
    try {
        Initialize-Native
        $m = Get-ItemProperty -Path 'HKCU:\Control Panel\Mouse'
        $vals = [int[]]@([int]$m.MouseThreshold1, [int]$m.MouseThreshold2, [int]$m.MouseSpeed)
        [void][Lio.Native]::SystemParametersInfo(0x0004, 0, $vals, 3)      # SPI_SETMOUSE
    } catch { Write-Info 'Mouse change will finish after you sign out or restart.' }
}
function Update-KeyboardLive {
    try {
        Initialize-Native
        $k = Get-ItemProperty -Path 'HKCU:\Control Panel\Keyboard'
        [void][Lio.Native]::SystemParametersInfoPtr(0x0017, [uint32]$k.KeyboardDelay, [IntPtr]::Zero, 3)   # SPI_SETKEYBOARDDELAY
        [void][Lio.Native]::SystemParametersInfoPtr(0x000B, [uint32]$k.KeyboardSpeed, [IntPtr]::Zero, 3)   # SPI_SETKEYBOARDSPEED
    } catch { Write-Info 'Keyboard change will finish after you sign out or restart.' }
}

# ---------------------------------------------------------------------
#  Power plan helpers
# ---------------------------------------------------------------------
$GuidPattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
function Get-ActiveScheme { $o = (powercfg /getactivescheme) -join ' '; if ($o -match $GuidPattern) { return $Matches[0] } return $null }
function Test-Scheme($guid) { if (-not $guid) { return $false }; return (((powercfg /list) -join ' ') -match [regex]::Escape($guid)) }

$UsbSub = '2a737441-1930-4402-8d77-b2bebba308a3'
$UsbSet = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
function Get-UsbSuspend($scheme) {
    $out = (powercfg /query $scheme $UsbSub $UsbSet 2>$null) -join "`n"
    $hex = @([regex]::Matches($out, ':\s*0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    if ($hex.Count -ge 2) { return @{ scheme = $scheme; ac = $hex[$hex.Count - 2]; dc = $hex[$hex.Count - 1] } }
    return @{ scheme = $scheme; ac = 1; dc = 1 }      # Windows default: enabled
}

# ---------------------------------------------------------------------
#  Ping test (shows before/after numbers honestly)
# ---------------------------------------------------------------------
function Measure-Ping($target = '1.1.1.1', $count = 10) {
    $times = @()
    for ($i = 0; $i -lt $count; $i++) {
        try {
            $r = Test-Connection -ComputerName $target -Count 1 -ErrorAction Stop
            $t = if ($r.PSObject.Properties['ResponseTime']) { $r.ResponseTime } else { $r.Latency }
            $times += [int]$t
        } catch { }
    }
    $lost = $count - $times.Count
    $avg = if ($times.Count) { [math]::Round(($times | Measure-Object -Average).Average) } else { $null }
    return @{ avg = $avg; lost = $lost; count = $count }
}
function Show-Ping($label, $p) {
    if ($null -eq $p.avg) { Write-Info "$label ping: no reply (check your internet connection)"; return }
    Write-Info ("{0} ping to 1.1.1.1: {1} ms average, {2} of {3} packets lost" -f $label, $p.avg, $p.lost, $p.count)
}

# =====================================================================
#  FPS BOOST PACK
# =====================================================================
function Invoke-FpsApply($B) {
    # Game Mode on
    Set-Reg $B 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 'DWord' 1
    Set-Reg $B 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 'DWord' 1
    Write-Ok 'Game Mode turned on'

    # Background game recording off (Xbox Game Bar capture)
    Set-Reg $B 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 'DWord' 0
    Set-Reg $B 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 'DWord' 0
    Write-Ok 'Background game recording (Game DVR) turned off'

    # Hardware-accelerated GPU scheduling (used only if your graphics card supports it)
    Set-Reg $B 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 'DWord' 2
    $script:NeedsRestart = $true
    Write-Ok 'Hardware-accelerated GPU scheduling turned on (supported graphics cards, after restart)'

    # Window transparency off (lighter desktop effects)
    Set-Reg $B 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 'DWord' 0
    Write-Ok 'Window transparency effects turned off'

    # High-performance power plan
    $current = Get-ActiveScheme
    if (-not $B.powerPrevious) { $B.powerPrevious = $current }
    if ($B.powerCreated -and (Test-Scheme $B.powerCreated)) {
        powercfg /setactive $B.powerCreated | Out-Null
        Write-Ok 'Lio Tweaks performance power plan is active'
    } else {
        $created = $null
        foreach ($base in @('e9a42b02-d5df-448d-aa00-03f14749eb61', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')) {   # Ultimate, then High performance
            $out = (powercfg -duplicatescheme $base 2>$null) -join ' '
            if ($out -match $GuidPattern) { $created = $Matches[0]; break }
        }
        if ($created) {
            powercfg /changename $created 'Lio Tweaks Performance' 'Created by Lio Tweaks. Undo removes it.' | Out-Null
            powercfg /setactive $created | Out-Null
            $B.powerCreated = $created
            Write-Ok "'Lio Tweaks Performance' power plan created and turned on"
        } else {
            Write-Skip 'Your PC does not offer a high-performance power plan (common on newer laptops). Set Windows power mode to Best performance in Settings > System > Power instead.'
        }
    }
    if (Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue) {
        Write-Info 'Laptop detected: the performance plan uses more battery. Keep the charger plugged in while gaming.'
    }

    # Temporary files cleanup (safe; Windows recreates what it needs)
    $before = (Get-ChildItem -Path $env:TEMP -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    Get-ChildItem -Path $env:TEMP -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    $after = (Get-ChildItem -Path $env:TEMP -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    $freed = [math]::Round((($before - $after) / 1MB), 1)
    if ($freed -lt 0) { $freed = 0 }
    Write-Ok "Temporary files cleaned ($freed MB freed; files in use were left alone)"
}

function Invoke-FpsUndo($B) {
    Restore-Registry $B
    Write-Ok 'Game Mode, Game DVR, GPU scheduling and transparency settings restored'
    $script:NeedsRestart = $true
    if ($B.powerPrevious -and (Test-Scheme $B.powerPrevious)) {
        powercfg /setactive $B.powerPrevious | Out-Null
        Write-Ok 'Your previous power plan is active again'
    }
    if ($B.powerCreated -and (Test-Scheme $B.powerCreated)) {
        powercfg /delete $B.powerCreated | Out-Null
        Write-Ok "'Lio Tweaks Performance' power plan removed"
    }
    Write-Info 'Deleted temporary files are not restored (Windows recreates what it needs).'
}

# =====================================================================
#  INPUT DELAY PACK
# =====================================================================
function Invoke-InputApply($B) {
    # Mouse acceleration ("Enhance pointer precision") off
    Set-Reg $B 'HKCU:\Control Panel\Mouse' 'MouseSpeed' 'String' '0'
    Set-Reg $B 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' 'String' '0'
    Set-Reg $B 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' 'String' '0'
    Update-MouseLive
    Write-Ok 'Mouse acceleration (Enhance pointer precision) turned off'

    # Fastest keyboard repeat
    Set-Reg $B 'HKCU:\Control Panel\Keyboard' 'KeyboardDelay' 'String' '0'
    Set-Reg $B 'HKCU:\Control Panel\Keyboard' 'KeyboardSpeed' 'String' '31'
    Update-KeyboardLive
    Write-Ok 'Keyboard repeat delay set to shortest and repeat rate to fastest'

    # Stop accessibility pop-ups from interrupting games (features stay available)
    Set-Reg $B 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' 'String' '506'
    Set-Reg $B 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' 'String' '122'
    Set-Reg $B 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' 'String' '58'
    Write-Ok 'Sticky Keys / Filter Keys / Toggle Keys shortcut pop-ups turned off'

    # USB selective suspend off on the active power plan (stops USB devices sleeping)
    $scheme = Get-ActiveScheme
    if ($scheme) {
        if (-not $B.usbSuspend) { $B.usbSuspend = Get-UsbSuspend $scheme }
        powercfg /setacvalueindex $scheme $UsbSub $UsbSet 0 | Out-Null
        powercfg /setdcvalueindex $scheme $UsbSub $UsbSet 0 | Out-Null
        powercfg /setactive $scheme | Out-Null
        Write-Ok 'USB selective suspend turned off (mice, keyboards and controllers stay awake)'
    } else {
        Write-Skip 'Could not read the active power plan, so USB power settings were not changed.'
    }
}

function Invoke-InputUndo($B) {
    Restore-Registry $B
    Update-MouseLive
    Update-KeyboardLive
    Write-Ok 'Mouse, keyboard and accessibility settings restored'
    if ($B.usbSuspend -and (Test-Scheme $B.usbSuspend.scheme)) {
        powercfg /setacvalueindex $B.usbSuspend.scheme $UsbSub $UsbSet ([int]$B.usbSuspend.ac) | Out-Null
        powercfg /setdcvalueindex $B.usbSuspend.scheme $UsbSub $UsbSet ([int]$B.usbSuspend.dc) | Out-Null
        if ((Get-ActiveScheme) -eq $B.usbSuspend.scheme) { powercfg /setactive $B.usbSuspend.scheme | Out-Null }
        Write-Ok 'USB selective suspend restored'
    }
}

# =====================================================================
#  NETWORK & PING PACK
# =====================================================================
function Get-GamingAdapters {
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }
}

function Invoke-NetworkApply($B) {
    Write-Info 'Measuring your connection first...'
    $pre = Measure-Ping
    Show-Ping 'Before' $pre

    ipconfig /flushdns | Out-Null
    Write-Ok 'DNS cache flushed'

    # Stop Windows throttling network traffic while games/media run
    Set-Reg $B 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'NetworkThrottlingIndex' 'DWord' 0xffffffff
    Write-Ok 'Windows network throttling for multimedia turned off'
    $script:NeedsRestart = $true

    # Stop Windows Update sharing (uploading) updates to other PCs in the background
    Set-Reg $B 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 'DWord' 0
    Write-Ok 'Windows Update peer-to-peer uploading turned off (frees upload bandwidth)'

    # Fast public DNS (Cloudflare) on connected adapters; previous settings are saved
    $adapters = @(Get-GamingAdapters)
    if (-not $adapters.Count) {
        Write-Skip 'No connected network adapter found, so DNS was not changed.'
    } else {
        foreach ($a in $adapters) {
            $already = $B.dns | Where-Object { $_.guid -eq $a.InterfaceGuid }
            if (-not $already) {
                $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)"
                $static = ''
                try { $static = (Get-ItemProperty -Path $regPath -Name NameServer -ErrorAction Stop).NameServer } catch { }
                $B.dns += , ([ordered]@{ guid = $a.InterfaceGuid; index = $a.ifIndex; name = $a.Name; staticServers = $static })
            }
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses @('1.1.1.1', '1.0.0.1')
            Write-Ok "DNS on '$($a.Name)' set to Cloudflare (1.1.1.1 / 1.0.0.1)"
        }
        ipconfig /flushdns | Out-Null
    }

    Start-Sleep -Seconds 2
    $post = Measure-Ping
    Show-Ping 'After ' $post
    Write-Info 'Note: these changes reduce background traffic and speed up lookups. In-game ping mostly depends on your'
    Write-Info 'internet provider, Wi-Fi vs cable, and distance to the game server - a wired connection helps most.'
}

function Invoke-NetworkUndo($B) {
    Restore-Registry $B
    Write-Ok 'Network throttling and Windows Update sharing settings restored'
    foreach ($d in @($B.dns)) {
        try {
            $a = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceGuid -eq $d.guid } | Select-Object -First 1
            if (-not $a) { continue }
            if ([string]::IsNullOrWhiteSpace($d.staticServers)) {
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses
                Write-Ok "DNS on '$($a.Name)' set back to automatic"
            } else {
                $servers = $d.staticServers -split '[,\s]+' | Where-Object { $_ }
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $servers
                Write-Ok "DNS on '$($a.Name)' set back to $($servers -join ', ')"
            }
        } catch { Write-Skip "Couldn't restore DNS on $($d.name): $($_.Exception.Message)" }
    }
    ipconfig /flushdns | Out-Null
    $script:NeedsRestart = $true
}

# =====================================================================
#  MAIN
# =====================================================================
Write-Title "LIO TWEAKS  -  $(if ($Pack -eq 'all') { 'Ultimate Bundle' } else { $PackNames[$Pack] })  -  $Mode"

if ($env:OS -ne 'Windows_NT') { Write-Host '  This pack only runs on Windows.' -ForegroundColor Red; exit 1 }
if (-not (Test-Admin)) {
    Write-Host '  Please run the .bat file instead (it asks Windows for permission).' -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
$logFile = Join-Path $BackupDir ("log-{0}-{1}-{2}.txt" -f $Pack, $Mode.ToLower(), (Get-Date -Format 'yyyyMMdd-HHmmss'))
try { Start-Transcript -Path $logFile -Force | Out-Null } catch { }

$packs = if ($Pack -eq 'all') { @('fps', 'input', 'network') } else { @($Pack) }

if ($Mode -eq 'Apply') {
    try {
        $rpWarn = $null
        Checkpoint-Computer -Description "Before Lio Tweaks ($Pack)" -RestorePointType 'MODIFY_SETTINGS' -WarningAction SilentlyContinue -WarningVariable rpWarn
        if ($rpWarn) { throw 'skipped' }
        Write-Ok 'Windows restore point created (extra safety net)'
    } catch {
        Write-Skip 'Restore point not created (System Protection is off, or Windows already made one today). Your settings are still backed up for Undo.'
    }
}

foreach ($p in $packs) {
    Write-Host ''
    Write-Host ("  --- {0} ---" -f $PackNames[$p]) -ForegroundColor Magenta
    $B = Read-Backup $p
    try {
        switch ("$p-$Mode") {
            'fps-Apply'     { Invoke-FpsApply $B; Save-Backup $p $B }
            'input-Apply'   { Invoke-InputApply $B; Save-Backup $p $B }
            'network-Apply' { Invoke-NetworkApply $B; Save-Backup $p $B }
            'fps-Undo'      { if (Test-Path (Get-BackupPath $p)) { Invoke-FpsUndo $B; Remove-Item (Get-BackupPath $p) } else { Write-Skip 'Nothing to undo - this pack has not been applied on this PC.' } }
            'input-Undo'    { if (Test-Path (Get-BackupPath $p)) { Invoke-InputUndo $B; Remove-Item (Get-BackupPath $p) } else { Write-Skip 'Nothing to undo - this pack has not been applied on this PC.' } }
            'network-Undo'  { if (Test-Path (Get-BackupPath $p)) { Invoke-NetworkUndo $B; Remove-Item (Get-BackupPath $p) } else { Write-Skip 'Nothing to undo - this pack has not been applied on this PC.' } }
        }
    } catch {
        # Save whatever was recorded so Undo can still reverse partial changes
        if ($Mode -eq 'Apply') { Save-Backup $p $B }
        Write-Host "  [ERROR] $($_.Exception.Message)" -ForegroundColor Red
        Write-Info 'Anything changed before this error was backed up and can be reversed with the Undo file.'
    }
}

Write-Title 'FINISHED'
Write-Host ("  {0} change(s) completed, {1} skipped." -f $script:Done.Count, $script:Skipped.Count) -ForegroundColor White
if ($script:NeedsRestart) { Write-Host '  Restart your PC to finish applying everything.' -ForegroundColor Magenta }
if ($Mode -eq 'Apply') { Write-Info 'Changed your mind? Run the Undo file in this folder to put everything back.' }
Write-Info "Backup and log folder: $BackupDir"
Write-Info 'Need help? Join the Lio Tweaks Discord: https://discord.gg/meK8HTgKV'
try { Stop-Transcript | Out-Null } catch { }
