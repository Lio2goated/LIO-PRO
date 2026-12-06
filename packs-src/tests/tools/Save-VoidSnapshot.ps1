<#
  Save-VoidSnapshot - a TESTING AID for the real-Windows checklist (not part of any package). Read-only.
  Writes every setting Void Gaming Tweaks can change to a text file on the desktop, so two snapshots (before Optimize
  and after Undo) can be compared line by line.
    . .\Save-VoidSnapshot.ps1; Save-VoidSnapshot before
  Run it in an administrator PowerShell on the PC being tested.
  Revised 2026-12-06 (remediation plan): reads the desktop account (not HKCU of the administrator), power mode,
  USB values as numbers for every plan, network adapter PnPCapabilities, saved static DNS, every monitor, the
  restore-point frequency value, and tells missing folders from missing values.
#>
function Get-VoidDesktopSid {
    try {
        $session = (Get-Process -Id $PID).SessionId
        $ex = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Select-Object -First 1
        if ($ex) { $o = Invoke-CimMethod -InputObject $ex -MethodName GetOwnerSid; if ($o.Sid) { return $o.Sid } }
    } catch { }
    try { return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { return $null }
}
# "<type> <value>", "(not set)" when the folder exists but the value does not, "(no folder)" when the folder is missing
function Format-VoidReg([string]$Path, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Path)) { return '(no folder)' }
    $k = Get-Item -LiteralPath $Path
    if ($k.GetValueNames() -notcontains $Name) { return '(not set)' }
    $kind = $k.GetValueKind($Name); $v = $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
    if ($kind -eq 'DWord') { $v = '0x{0:x8} ({0})' -f ([uint32]([int64]$v -band 0xFFFFFFFFL)) }
    return "$kind $v"
}
function Save-VoidSnapshot([Parameter(Mandatory)][string]$label, [string]$Folder = [Environment]::GetFolderPath('Desktop')) {
    $out = Join-Path $Folder "void-snapshot-$label.txt"
    $lines = New-Object System.Collections.Generic.List[string]
    $sid = Get-VoidDesktopSid
    $user = "Registry::HKEY_USERS\$sid"; $machine = 'Registry::HKEY_LOCAL_MACHINE'
    $profile = $null; try { $profile = (Get-ItemProperty -LiteralPath "$machine\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid").ProfileImagePath } catch { }
    $lines.Add("Snapshot '$label' $(Get-Date -Format s); desktop account $sid; profile $profile; run by $(try { [Security.Principal.WindowsIdentity]::GetCurrent().Name } catch { $env:USERNAME })")
    function Add-Reg($root, $label, $path, $names) { foreach ($n in $names) { $lines.Add("$label\$path\$n = $(Format-VoidReg "$root\$path" $n)") } }
    Add-Reg $user 'USER' 'System\GameConfigStore' @('GameDVR_Enabled')
    Add-Reg $user 'USER' 'Software\Microsoft\Windows\CurrentVersion\GameDVR' @('AppCaptureEnabled')
    Add-Reg $user 'USER' 'Software\Microsoft\GameBar' @('AutoGameModeEnabled', 'AllowAutoGameMode')
    Add-Reg $machine 'MACHINE' 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers' @('HwSchMode')
    Add-Reg $user 'USER' 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' @('EnableTransparency')
    Add-Reg $user 'USER' 'Control Panel\Desktop\WindowMetrics' @('MinAnimate')
    Add-Reg $user 'USER' 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' @('TaskbarAnimations')
    Add-Reg $user 'USER' 'Control Panel\Desktop' @('MenuShowDelay')
    Add-Reg $user 'USER' 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' @('SubscribedContent-338389Enabled', 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled')
    Add-Reg $user 'USER' 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' @('ScoobeSystemSettingEnabled')
    Add-Reg $user 'USER' 'Control Panel\Mouse' @('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2')
    Add-Reg $user 'USER' 'Control Panel\Keyboard' @('KeyboardDelay', 'KeyboardSpeed')
    Add-Reg $user 'USER' 'Control Panel\Accessibility\StickyKeys' @('Flags')
    Add-Reg $user 'USER' 'Control Panel\Accessibility\Keyboard Response' @('Flags')
    Add-Reg $user 'USER' 'Control Panel\Accessibility\ToggleKeys' @('Flags')
    Add-Reg $machine 'MACHINE' 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' @('DODownloadMode')
    Add-Reg $machine 'MACHINE' 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' @('NetworkThrottlingIndex')
    Add-Reg $machine 'MACHINE' 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' @('SystemRestorePointCreationFrequency')
    $gp = "$user\Software\Microsoft\DirectX\UserGpuPreferences"
    if (Test-Path -LiteralPath $gp) { $k = Get-Item -LiteralPath $gp; $names = @($k.GetValueNames() | Sort-Object); if (-not $names.Count) { $lines.Add('GPU preferences: (folder, no values)') }; foreach ($n in $names) { $lines.Add("GPU preference: $n = $(Format-VoidReg $gp $n)") } }
    else { $lines.Add('GPU preferences: (no folder)') }
    # Power: plans, active plan, power mode (overlay), USB selective suspend as numbers for every plan
    $lines.Add('Active power plan: ' + ((powercfg /getactivescheme) -join ' '))
    $plans = @(powercfg /list | Where-Object { $_ -match '([0-9a-fA-F-]{36})' } | ForEach-Object { $_.Trim() })
    foreach ($p in $plans) { $lines.Add("Power plan: $p") }
    foreach ($p in $plans) {
        if ($p -notmatch '([0-9a-fA-F-]{36})') { continue }; $g = $Matches[1]
        $q = (powercfg /query $g 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226) -join "`n"
        $h = @([regex]::Matches($q, ':\s*0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
        $lines.Add("USB selective suspend ${g}: " + $(if ($h.Count -ge 2) { "AC $($h[-2]) / DC $($h[-1])" } else { '(not available)' }))
    }
    try {
        Add-Type -Namespace VoidSnap -Name Power -MemberDefinition '[DllImport("powrprof.dll")] public static extern uint PowerGetEffectiveOverlayScheme(out System.Guid g); [DllImport("powrprof.dll")] public static extern uint PowerGetUserConfiguredACPowerMode(out System.Guid g);' -ErrorAction SilentlyContinue
        $g = [guid]::Empty; $r1 = [VoidSnap.Power]::PowerGetEffectiveOverlayScheme([ref]$g); $lines.Add("Power mode (effective overlay): $(if ($r1 -eq 0) { $g } else { "(not available, code $r1)" })")
        $g2 = [guid]::Empty; $r2 = [VoidSnap.Power]::PowerGetUserConfiguredACPowerMode([ref]$g2); $lines.Add("Power mode (Settings, plugged in): $(if ($r2 -eq 0) { $g2 } else { "(not available, code $r2)" })")
    } catch { $lines.Add("Power mode: (could not read: $($_.Exception.Message))") }
    # Network adapters: the value the engine changes (PnPCapabilities in the driver key), DNS in use and saved static DNS
    $class = "$machine\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}"
    foreach ($a in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $key = $null
        foreach ($k in @(Get-ChildItem -LiteralPath $class -ErrorAction SilentlyContinue)) { if ($k.PSChildName -match '^\d{4}$') { try { if ([string]$k.GetValue('NetCfgInstanceId') -eq [string]$a.InterfaceGuid) { $key = $k.PSPath } } catch { } } }
        $lines.Add("Network adapter $($a.Name) [$($a.Status)] PnPCapabilities = $(if ($key) { Format-VoidReg $key 'PnPCapabilities' } else { '(driver key not found)' })")
        $lines.Add("Network adapter $($a.Name) saved static DNS (NameServer) = $(Format-VoidReg "$machine\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)" 'NameServer')")
        $dns = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses }) -join ', '
        $lines.Add("Network adapter $($a.Name) DNS in use = $(if ($dns) { $dns } else { '(none)' })")
    }
    # Fortnite settings file of the desktop account
    $fn = if ($profile) { Join-Path $profile 'AppData\Local\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini' } else { $null }
    $lines.Add('Fortnite settings file: ' + $(if ($fn -and (Test-Path -LiteralPath $fn)) { (Get-FileHash -LiteralPath $fn).Hash } else { '(not found)' }))
    # Every monitor separately (Void Gaming Tweaks never changes display modes; this proves it)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        foreach ($s in [System.Windows.Forms.Screen]::AllScreens) { $lines.Add("Monitor $($s.DeviceName): $($s.Bounds.Width) x $($s.Bounds.Height), primary $($s.Primary)") }
    } catch { }
    foreach ($m in @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction SilentlyContinue)) { $lines.Add("Monitor ID: $($m.InstanceName)") }
    Get-CimInstance Win32_VideoController | ForEach-Object { $lines.Add("Graphics $($_.Name): $($_.CurrentHorizontalResolution) x $($_.CurrentVerticalResolution) at $($_.CurrentRefreshRate) Hz") }
    $lines | Set-Content -LiteralPath $out -Encoding UTF8
    Write-Host "Saved $out ($($lines.Count) lines). Nothing was changed."
}
