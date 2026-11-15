<#
  =====================================================================
   LIO TWEAKS OPTIMIZER - engine
   Created by slpet lio  -  https://liostweaks.netlify.app

   How every optimization works:
     1. Scan   - read the current Windows value (is it already optimal?)
     2. Backup - save the original value before touching anything
     3. Apply  - change the setting
     4. Verify - read the value back; only then is it reported as applied
     5. Undo   - restore the saved original value at any time

   Safety rules:
     - Never touches antivirus, Windows Defender, firewall, Windows Update
       security, UAC or essential Windows services.
     - Never edits game program files or anti-cheat. Fortnite changes are made
       only in Fortnite's own settings file (the same settings as its menu),
       with a backup, and only while Fortnite is closed.
     - Personal settings are written to the player's own Windows account even
       if another administrator approved the permission prompt.
  =====================================================================
#>

$ErrorActionPreference = 'Stop'
$script:LioVersion = '2.0.0'
$script:LioRoot = Join-Path $env:ProgramData 'LioTweaks'
$script:BackupFile = Join-Path $script:LioRoot 'backup.json'
$script:StateFile = Join-Path $script:LioRoot 'state.json'
$script:Backup = $null
$script:Ctx = @{ Sid = $null; UserName = $null; ProfilePath = $null; SameUser = $true; Options = @{ FortnitePreset = 'smooth'; UseCloudflareDns = $false } }

# =====================================================================
#  Wrappers around Windows (kept small so they can be tested)
# =====================================================================
function Invoke-Powercfg { & powercfg.exe @args 2>&1 }

function Get-LioReg($Path, $Name) {
    $r = @{ Exists = $false; Kind = $null; Value = $null }
    if (Test-Path -LiteralPath $Path) {
        $key = Get-Item -LiteralPath $Path
        if ($key.GetValueNames() -contains $Name) {
            $r.Exists = $true
            $r.Kind = $key.GetValueKind($Name).ToString()
            $r.Value = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    }
    return $r
}
function Set-LioReg($Path, $Name, $Kind, $Value) {
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $Kind -Value $Value -Force | Out-Null
}
function Remove-LioReg($Path, $Name) {
    if (Test-Path -LiteralPath $Path) { Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue }
}

# =====================================================================
#  Native helpers: display refresh rate, power mode, live mouse/keyboard
# =====================================================================
$script:NativeSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class LioNative
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
        public int dmFields; public int dmPositionX; public int dmPositionY; public int dmDisplayOrientation; public int dmDisplayFixedOutput;
        public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
        public int dmDisplayFlags; public int dmDisplayFrequency;
        public int dmICMMethod; public int dmICMIntent; public int dmMediaType; public int dmDitherType;
        public int dmReserved1; public int dmReserved2; public int dmPanningWidth; public int dmPanningHeight;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string lpDevice, int iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, int dwFlags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsEx(string deviceName, ref DEVMODE devMode, IntPtr hwnd, int flags, IntPtr lParam);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfo", SetLastError = true)] public static extern bool SystemParametersInfoPtr(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
    [DllImport("powrprof.dll", EntryPoint = "PowerSetActiveOverlayScheme")] static extern uint PowerSetActiveOverlayScheme(ref Guid overlay);
    [DllImport("powrprof.dll", EntryPoint = "PowerGetEffectiveOverlayScheme")] static extern uint PowerGetEffectiveOverlayScheme(out Guid overlay);

    const int ENUM_CURRENT_SETTINGS = -1;
    const int DISPLAY_DEVICE_ATTACHED_TO_DESKTOP = 0x1;
    const int DM_DISPLAYFREQUENCY = 0x400000;
    const int CDS_UPDATEREGISTRY = 0x1;
    const int CDS_TEST = 0x2;

    static DEVMODE NewMode() { DEVMODE m = new DEVMODE(); m.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE)); return m; }

    // One line per active display: "deviceName|width|height|currentHz|maxHz"
    public static string[] GetDisplays()
    {
        List<string> result = new List<string>();
        for (int i = 0; i < 16; i++)
        {
            DISPLAY_DEVICE d = new DISPLAY_DEVICE(); d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevices(null, i, ref d, 0)) break;
            if ((d.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP) == 0) continue;
            DEVMODE cur = NewMode();
            if (!EnumDisplaySettings(d.DeviceName, ENUM_CURRENT_SETTINGS, ref cur)) continue;
            int max = cur.dmDisplayFrequency;
            DEVMODE m = NewMode();
            for (int n = 0; EnumDisplaySettings(d.DeviceName, n, ref m); n++)
            {
                if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmBitsPerPel == cur.dmBitsPerPel && m.dmDisplayFrequency > max)
                    max = m.dmDisplayFrequency;
                m = NewMode();
            }
            result.Add(d.DeviceName + "|" + cur.dmPelsWidth + "|" + cur.dmPelsHeight + "|" + cur.dmDisplayFrequency + "|" + max);
        }
        return result.ToArray();
    }

    // Returns 0 on success (DISP_CHANGE_SUCCESSFUL), otherwise the Windows error code.
    public static int SetFrequency(string deviceName, int hz)
    {
        DEVMODE cur = NewMode();
        if (!EnumDisplaySettings(deviceName, ENUM_CURRENT_SETTINGS, ref cur)) return -100;
        cur.dmDisplayFrequency = hz;
        cur.dmFields = DM_DISPLAYFREQUENCY;
        int test = ChangeDisplaySettingsEx(deviceName, ref cur, IntPtr.Zero, CDS_TEST, IntPtr.Zero);
        if (test != 0) return test;
        return ChangeDisplaySettingsEx(deviceName, ref cur, IntPtr.Zero, CDS_UPDATEREGISTRY, IntPtr.Zero);
    }

    public static string GetOverlay()
    {
        try { Guid g; uint r = PowerGetEffectiveOverlayScheme(out g); return r == 0 ? g.ToString() : null; }
        catch (EntryPointNotFoundException) { return null; }
    }
    public static bool SetOverlay(string guid)
    {
        try { Guid g = new Guid(guid); return PowerSetActiveOverlayScheme(ref g) == 0; }
        catch (EntryPointNotFoundException) { return false; }
    }
}
'@
function Initialize-LioNative { if (-not ('LioNative' -as [type])) { Add-Type -TypeDefinition $script:NativeSource -Language CSharp } }

function Get-LioDisplays {
    Initialize-LioNative
    foreach ($line in [LioNative]::GetDisplays()) {
        $p = $line -split '\|'
        [pscustomobject]@{ Device = $p[0]; Width = [int]$p[1]; Height = [int]$p[2]; CurrentHz = [int]$p[3]; MaxHz = [int]$p[4] }
    }
}
function Set-LioDisplayHz($Device, $Hz) { Initialize-LioNative; return [LioNative]::SetFrequency($Device, [int]$Hz) }
function Get-LioPowerOverlay { Initialize-LioNative; return [LioNative]::GetOverlay() }
function Set-LioPowerOverlay($Guid) { Initialize-LioNative; return [LioNative]::SetOverlay($Guid) }

function Update-LioMouseLive {
    if (-not $script:Ctx.SameUser) { return }
    try {
        Initialize-LioNative
        $m = Get-ItemProperty -LiteralPath (Get-LioUserPath 'Control Panel\Mouse')
        [void][LioNative]::SystemParametersInfo(0x0004, 0, [int[]]@([int]$m.MouseThreshold1, [int]$m.MouseThreshold2, [int]$m.MouseSpeed), 3)
    } catch { }
}
function Update-LioKeyboardLive {
    if (-not $script:Ctx.SameUser) { return }
    try {
        Initialize-LioNative
        $k = Get-ItemProperty -LiteralPath (Get-LioUserPath 'Control Panel\Keyboard')
        [void][LioNative]::SystemParametersInfoPtr(0x0017, [uint32]$k.KeyboardDelay, [IntPtr]::Zero, 3)
        [void][LioNative]::SystemParametersInfoPtr(0x000B, [uint32]$k.KeyboardSpeed, [IntPtr]::Zero, 3)
    } catch { }
}

# =====================================================================
#  Which Windows account is the player? (fixes the "wrong account" bug)
# =====================================================================
function Initialize-LioContext {
    if (-not (Test-Path $script:LioRoot)) { New-Item -ItemType Directory -Path $script:LioRoot -Force | Out-Null }
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    $sid = $me.User.Value; $name = $me.Name
    try {
        $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Select-Object -First 1
        if ($explorer) {
            $owner = Invoke-CimMethod -InputObject $explorer -MethodName GetOwnerSid
            $ownerName = Invoke-CimMethod -InputObject $explorer -MethodName GetOwner
            if ($owner.Sid) { $sid = $owner.Sid; $name = "$($ownerName.Domain)\$($ownerName.User)" }
        }
    } catch { }
    $profilePath = $null
    try { $profilePath = (Get-ItemProperty -LiteralPath "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid").ProfileImagePath } catch { }
    if (-not $profilePath) { $profilePath = $env:USERPROFILE }
    $script:Ctx.Sid = $sid
    $script:Ctx.UserName = $name
    $script:Ctx.ProfilePath = $profilePath
    $script:Ctx.SameUser = ($sid -eq $me.User.Value)
    Read-LioBackup
}
function Get-LioUserPath($Sub) { return "Registry::HKEY_USERS\$($script:Ctx.Sid)\$Sub" }
function Get-LioMachinePath($Sub) { return "Registry::HKEY_LOCAL_MACHINE\$Sub" }
function Resolve-LioRegPath($Scope, $Sub) { if ($Scope -eq 'User') { Get-LioUserPath $Sub } else { Get-LioMachinePath $Sub } }

function Test-LioAdmin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# =====================================================================
#  Backups (original values are kept from the FIRST time a tweak runs)
# =====================================================================
function Read-LioBackup {
    $script:Backup = @{}
    if (Test-Path $script:BackupFile) {
        try {
            $raw = Get-Content -Path $script:BackupFile -Raw | ConvertFrom-Json
            foreach ($p in $raw.PSObject.Properties) { $script:Backup[$p.Name] = $p.Value }
        } catch { $script:Backup = @{} }
    }
}
function Save-LioBackup {
    if (-not (Test-Path $script:LioRoot)) { New-Item -ItemType Directory -Path $script:LioRoot -Force | Out-Null }
    $script:Backup | ConvertTo-Json -Depth 8 | Set-Content -Path $script:BackupFile -Encoding UTF8
}
function Get-LioBackupEntry($Id) { if ($script:Backup.ContainsKey($Id)) { return $script:Backup[$Id] } return $null }
function Set-LioBackupEntry($Id, $Data) { if (-not $script:Backup.ContainsKey($Id)) { $script:Backup[$Id] = $Data; Save-LioBackup } }
function Remove-LioBackupEntry($Id) { if ($script:Backup.ContainsKey($Id)) { $script:Backup.Remove($Id); Save-LioBackup } }

# =====================================================================
#  Registry tweak helpers (scan / apply+verify / undo)
# =====================================================================
function Test-LioValueEqual($Have, $Kind, $Want) {
    if (-not $Have.Exists) { return $false }
    if ($Kind -eq 'DWord') { return (([int64]$Have.Value -band 0xFFFFFFFF) -eq ([int64]$Want -band 0xFFFFFFFF)) }
    return ([string]$Have.Value -eq [string]$Want)
}
function Get-LioRegTweakState($T) {
    foreach ($r in $T.Reg) {
        $have = Get-LioReg (Resolve-LioRegPath $r[0] $r[1]) $r[2]
        if (-not (Test-LioValueEqual $have $r[3] $r[4])) { return @{ State = 'NotApplied'; Detail = $T.Why } }
    }
    return @{ State = 'Optimal'; Detail = 'Already set correctly.' }
}
function Invoke-LioRegTweakApply($T) {
    $orig = @()
    foreach ($r in $T.Reg) {
        $path = Resolve-LioRegPath $r[0] $r[1]
        $have = Get-LioReg $path $r[2]
        $orig += , ([ordered]@{ Scope = $r[0]; Sub = $r[1]; Name = $r[2]; Existed = $have.Exists; Kind = $have.Kind; Value = $have.Value })
    }
    Set-LioBackupEntry $T.Id @{ Type = 'reg'; Values = $orig }
    $failed = @()
    foreach ($r in $T.Reg) {
        $path = Resolve-LioRegPath $r[0] $r[1]
        try { Set-LioReg $path $r[2] $r[3] $r[4] } catch { $failed += "$($r[2]): $($_.Exception.Message)" ; continue }
        if (-not (Test-LioValueEqual (Get-LioReg $path $r[2]) $r[3] $r[4])) { $failed += "$($r[2]) did not change" }
    }
    if ($failed.Count) { return @{ Ok = $false; Detail = ($failed -join '; ') } }
    return @{ Ok = $true; Detail = $T.Done }
}
function Invoke-LioRegTweakUndo($T, $Entry) {
    foreach ($v in @($Entry.Values)) {
        $path = Resolve-LioRegPath $v.Scope $v.Sub
        if ($v.Existed) {
            $val = $v.Value
            if ($v.Kind -eq 'DWord') { $val = [int64]$val; if ($val -gt [int32]::MaxValue) { $val = [int32]($val - 4294967296) } }
            Set-LioReg $path $v.Name $v.Kind $val
        } else { Remove-LioReg $path $v.Name }
    }
    return @{ Ok = $true; Detail = 'Original values restored.' }
}

# =====================================================================
#  Power plan / power mode
# =====================================================================
$script:GuidRx = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
$script:PlanUltimate = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$script:PlanHigh = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$script:OverlayBest = 'ded574b5-45a0-4f42-8737-46345c09c238'
function Get-LioActivePlan { $o = (Invoke-Powercfg /getactivescheme) -join ' '; if ($o -match $script:GuidRx) { return $Matches[0].ToLower() } return $null }
function Test-LioPlanExists($Guid) { if (-not $Guid) { return $false }; return (((Invoke-Powercfg /list) -join ' ') -match [regex]::Escape($Guid)) }
function Test-LioModernStandby { return (((Invoke-Powercfg /a) -join ' ') -match 'S0 Low Power Idle') }
function Test-LioOnBattery {
    try { $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1; return ($b -and $b.BatteryStatus -eq 1) } catch { return $false }
}

$script:PowerTweak = @{
    Detect = {
        if (Test-LioModernStandby) {
            $o = Get-LioPowerOverlay
            if ($o -and $o.ToLower() -eq $script:OverlayBest) { return @{ State = 'Optimal'; Detail = 'Power mode is already Best performance.' } }
            return @{ State = 'NotApplied'; Detail = 'Windows power mode is not on Best performance, so the CPU and GPU may hold back.' }
        }
        $active = Get-LioActivePlan
        $b = Get-LioBackupEntry 'power-plan'
        if ($active -and ($active -eq $script:PlanUltimate -or $active -eq $script:PlanHigh -or ($b -and $b.Created -and $active -eq $b.Created.ToLower()))) {
            return @{ State = 'Optimal'; Detail = 'A high-performance power plan is already active.' }
        }
        return @{ State = 'NotApplied'; Detail = 'A power-saving plan is active, so the CPU can slow down while gaming.' }
    }
    Apply = {
        if (Test-LioModernStandby) {
            $prev = Get-LioPowerOverlay
            if (-not $prev) { return @{ Ok = $false; Detail = 'This version of Windows does not allow changing power mode automatically. Set it in Settings > System > Power > Power mode.' } }
            Set-LioBackupEntry 'power-plan' @{ Type = 'overlay'; Previous = $prev }
            [void](Set-LioPowerOverlay $script:OverlayBest)
            $now = Get-LioPowerOverlay
            if ($now -and $now.ToLower() -eq $script:OverlayBest) {
                $msg = 'Power mode set to Best performance.'
                if (Test-LioOnBattery) { $msg += ' Plug in your charger - laptops limit performance on battery.' }
                return @{ Ok = $true; Detail = $msg }
            }
            return @{ Ok = $false; Detail = 'Windows did not accept the power mode change. Set it in Settings > System > Power > Power mode.' }
        }
        $prev = Get-LioActivePlan
        $b = Get-LioBackupEntry 'power-plan'
        $target = $null
        if ($b -and $b.Created -and (Test-LioPlanExists $b.Created)) { $target = $b.Created }
        else {
            foreach ($base in @($script:PlanUltimate, $script:PlanHigh)) {
                $out = (Invoke-Powercfg -duplicatescheme $base) -join ' '
                if ($out -match $script:GuidRx) { $target = $Matches[0].ToLower(); break }
            }
            if (-not $target) { return @{ Ok = $false; Detail = 'This PC has no high-performance power plan available.' } }
            [void](Invoke-Powercfg /changename $target 'Lio Tweaks Performance' 'Created by Lio Tweaks. Undo removes it.')
            if ($b) {
                if ($b -is [hashtable]) { $b['Created'] = $target } else { $b | Add-Member -NotePropertyName Created -NotePropertyValue $target -Force }
                Save-LioBackup
            }
            else { Set-LioBackupEntry 'power-plan' @{ Type = 'plan'; Previous = $prev; Created = $target } }
        }
        [void](Invoke-Powercfg /setactive $target)
        if ((Get-LioActivePlan) -eq $target.ToLower()) {
            $msg = "'Lio Tweaks Performance' power plan is active (keeps the CPU at full speed)."
            if (Test-LioOnBattery) { $msg += ' Plug in your charger while gaming.' }
            return @{ Ok = $true; Detail = $msg }
        }
        return @{ Ok = $false; Detail = 'Windows did not switch to the performance power plan.' }
    }
    Undo = {
        param($E)
        if ($E.Type -eq 'overlay') { [void](Set-LioPowerOverlay $E.Previous); return @{ Ok = $true; Detail = 'Previous power mode restored.' } }
        if ($E.Previous -and (Test-LioPlanExists $E.Previous)) { [void](Invoke-Powercfg /setactive $E.Previous) }
        if ($E.Created -and (Test-LioPlanExists $E.Created)) { [void](Invoke-Powercfg /delete $E.Created) }
        return @{ Ok = $true; Detail = 'Previous power plan restored; Lio Tweaks plan removed.' }
    }
}

# USB selective suspend (keeps mice/keyboards/controllers awake)
$script:UsbSub = '2a737441-1930-4402-8d77-b2bebba308a3'
$script:UsbSet = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
function Get-LioUsbSuspend($Plan) {
    $out = (Invoke-Powercfg /query $Plan $script:UsbSub $script:UsbSet) -join "`n"
    $hex = @([regex]::Matches($out, ':\s*0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    if ($hex.Count -ge 2) { return @{ Plan = $Plan; Ac = $hex[$hex.Count - 2]; Dc = $hex[$hex.Count - 1]; Known = $true } }
    return @{ Plan = $Plan; Ac = 1; Dc = 1; Known = $false }
}
$script:UsbTweak = @{
    Detect = {
        $plan = Get-LioActivePlan
        if (-not $plan) { return @{ State = 'Unsupported'; Detail = 'Could not read the power plan.' } }
        $u = Get-LioUsbSuspend $plan
        if (-not $u.Known) { return @{ State = 'Unsupported'; Detail = 'USB power setting is not available on this PC.' } }
        if ($u.Ac -eq 0 -and $u.Dc -eq 0) { return @{ State = 'Optimal'; Detail = 'USB devices are already kept awake.' } }
        return @{ State = 'NotApplied'; Detail = 'Windows can put USB devices to sleep, which can cause a short delay or disconnect.' }
    }
    Apply = {
        $plan = Get-LioActivePlan
        $u = Get-LioUsbSuspend $plan
        Set-LioBackupEntry 'usb-suspend' @{ Type = 'usb'; Plan = $plan; Ac = $u.Ac; Dc = $u.Dc }
        [void](Invoke-Powercfg /setacvalueindex $plan $script:UsbSub $script:UsbSet 0)
        [void](Invoke-Powercfg /setdcvalueindex $plan $script:UsbSub $script:UsbSet 0)
        [void](Invoke-Powercfg /setactive $plan)
        $v = Get-LioUsbSuspend $plan
        if ($v.Ac -eq 0 -and $v.Dc -eq 0) { return @{ Ok = $true; Detail = 'USB selective suspend turned off.' } }
        return @{ Ok = $false; Detail = 'Windows did not accept the USB power change.' }
    }
    Undo = {
        param($E)
        if (Test-LioPlanExists $E.Plan) {
            [void](Invoke-Powercfg /setacvalueindex $E.Plan $script:UsbSub $script:UsbSet ([int]$E.Ac))
            [void](Invoke-Powercfg /setdcvalueindex $E.Plan $script:UsbSub $script:UsbSet ([int]$E.Dc))
            if ((Get-LioActivePlan) -eq $E.Plan) { [void](Invoke-Powercfg /setactive $E.Plan) }
        }
        return @{ Ok = $true; Detail = 'USB power setting restored.' }
    }
}

# =====================================================================
#  Display refresh rate (the most common real problem: 144Hz monitor at 60Hz)
# =====================================================================
$script:RefreshTweak = @{
    Detect = {
        $d = @(Get-LioDisplays)
        if (-not $d.Count) { return @{ State = 'Unsupported'; Detail = 'Could not read your displays.' } }
        $low = @($d | Where-Object { $_.MaxHz -gt $_.CurrentHz })
        if ($low.Count) {
            return @{ State = 'NotApplied'; Detail = (($low | ForEach-Object { "Display running at $($_.CurrentHz)Hz but supports $($_.MaxHz)Hz" }) -join '; ') }
        }
        return @{ State = 'Optimal'; Detail = 'Every display is already at its highest refresh rate (' + (($d | ForEach-Object { "$($_.CurrentHz)Hz" }) -join ', ') + ').' }
    }
    Apply = {
        $d = @(Get-LioDisplays)
        $prev = @($d | ForEach-Object { @{ Device = $_.Device; Hz = $_.CurrentHz } })
        Set-LioBackupEntry 'refresh-rate' @{ Type = 'refresh'; Displays = $prev }
        $msgs = @(); $ok = $true
        foreach ($x in $d) {
            if ($x.MaxHz -le $x.CurrentHz) { continue }
            $code = Set-LioDisplayHz $x.Device $x.MaxHz
            $after = @(Get-LioDisplays) | Where-Object { $_.Device -eq $x.Device } | Select-Object -First 1
            if ($code -eq 0 -and $after -and $after.CurrentHz -eq $x.MaxHz) { $msgs += "Display set from $($x.CurrentHz)Hz to $($x.MaxHz)Hz" }
            else { $ok = $false; $msgs += "Display could not be set to $($x.MaxHz)Hz (Windows code $code) - check your cable supports it" }
        }
        if (-not $msgs.Count) { $msgs += 'Already at the highest refresh rate.' }
        return @{ Ok = $ok; Detail = ($msgs -join '; ') }
    }
    Undo = {
        param($E)
        foreach ($p in @($E.Displays)) { try { [void](Set-LioDisplayHz $p.Device $p.Hz) } catch { } }
        return @{ Ok = $true; Detail = 'Previous refresh rate restored.' }
    }
}

# =====================================================================
#  Windows "Optimizations for windowed games" (lower latency in borderless)
# =====================================================================
$script:DxSub = 'Software\Microsoft\DirectX\UserGpuPreferences'
function ConvertFrom-LioDxString($s) { $h = [ordered]@{}; foreach ($part in ([string]$s -split ';')) { if ($part -match '^\s*([^=]+)=(.*)$') { $h[$Matches[1].Trim()] = $Matches[2].Trim() } }; return $h }
function ConvertTo-LioDxString($h) { return (($h.Keys | ForEach-Object { "$_=$($h[$_])" }) -join ';') + ';' }

$script:WindowedTweak = @{
    Detect = {
        $have = Get-LioReg (Get-LioUserPath $script:DxSub) 'DirectXUserGlobalSettings'
        $h = ConvertFrom-LioDxString $have.Value
        if ($h['SwapEffectUpgradeEnable'] -eq '1') { return @{ State = 'Optimal'; Detail = 'Already on.' } }
        return @{ State = 'NotApplied'; Detail = 'Borderless/windowed games can use a faster, lower-latency display mode (Windows 11).' }
    }
    Apply = {
        $path = Get-LioUserPath $script:DxSub
        $have = Get-LioReg $path 'DirectXUserGlobalSettings'
        Set-LioBackupEntry 'windowed-opt' @{ Type = 'dxglobal'; Existed = $have.Exists; Value = $have.Value }
        $h = ConvertFrom-LioDxString $have.Value
        $h['SwapEffectUpgradeEnable'] = '1'
        Set-LioReg $path 'DirectXUserGlobalSettings' 'String' (ConvertTo-LioDxString $h)
        $v = ConvertFrom-LioDxString (Get-LioReg $path 'DirectXUserGlobalSettings').Value
        if ($v['SwapEffectUpgradeEnable'] -eq '1') { return @{ Ok = $true; Detail = 'Optimizations for windowed games turned on (takes effect next time you start a game).' } }
        return @{ Ok = $false; Detail = 'The setting did not save.' }
    }
    Undo = {
        param($E)
        $path = Get-LioUserPath $script:DxSub
        if ($E.Existed) { Set-LioReg $path 'DirectXUserGlobalSettings' 'String' $E.Value } else { Remove-LioReg $path 'DirectXUserGlobalSettings' }
        return @{ Ok = $true; Detail = 'Restored.' }
    }
}

# =====================================================================
#  Fortnite: find the game, use the strong graphics card, tune its settings file
# =====================================================================
function Get-LioFortniteExe {
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (Test-Path $dir) {
        foreach ($f in Get-ChildItem -Path $dir -Filter *.item -ErrorAction SilentlyContinue) {
            try {
                $j = Get-Content -Path $f.FullName -Raw | ConvertFrom-Json
                if ($j.AppName -eq 'Fortnite' -or $j.DisplayName -eq 'Fortnite') {
                    $exe = Join-Path $j.InstallLocation 'FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
                    if (Test-Path $exe) { return $exe }
                }
            } catch { }
        }
    }
    return $null
}
function Get-LioFortniteConfig { return Join-Path $script:Ctx.ProfilePath 'AppData\Local\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini' }
function Test-LioFortniteRunning { return [bool](Get-Process -Name 'FortniteClient-Win64-Shipping', 'FortniteLauncher' -ErrorAction SilentlyContinue) }

$script:FortniteGpuTweak = @{
    Detect = {
        $exe = Get-LioFortniteExe
        if (-not $exe) { return @{ State = 'Unsupported'; Detail = 'Fortnite is not installed through the Epic Games Launcher on this PC.' } }
        $h = ConvertFrom-LioDxString (Get-LioReg (Get-LioUserPath $script:DxSub) $exe).Value
        if ($h['GpuPreference'] -eq '2') { return @{ State = 'Optimal'; Detail = 'Fortnite already uses the high-performance graphics card.' } }
        return @{ State = 'NotApplied'; Detail = 'On laptops, Fortnite can end up on the weaker built-in graphics.' }
    }
    Apply = {
        $exe = Get-LioFortniteExe
        if (-not $exe) { return @{ Ok = $false; Skip = $true; Detail = 'Fortnite not found.' } }
        $path = Get-LioUserPath $script:DxSub
        $have = Get-LioReg $path $exe
        Set-LioBackupEntry 'fortnite-gpu' @{ Type = 'gpupref'; Exe = $exe; Existed = $have.Exists; Value = $have.Value }
        $h = ConvertFrom-LioDxString $have.Value
        $h['GpuPreference'] = '2'
        Set-LioReg $path $exe 'String' (ConvertTo-LioDxString $h)
        if ((ConvertFrom-LioDxString (Get-LioReg $path $exe).Value)['GpuPreference'] -eq '2') {
            return @{ Ok = $true; Detail = 'Fortnite set to use the high-performance graphics card.' }
        }
        return @{ Ok = $false; Detail = 'The graphics preference did not save.' }
    }
    Undo = {
        param($E)
        $path = Get-LioUserPath $script:DxSub
        if ($E.Existed) { Set-LioReg $path $E.Exe 'String' $E.Value } else { Remove-LioReg $path $E.Exe }
        return @{ Ok = $true; Detail = 'Restored.' }
    }
}

# Fortnite settings file presets (Unreal Engine scalability: 0=Low 1=Medium 2=High 3=Epic)
$script:FortnitePresets = @{
    smooth = @{ 'sg.ShadowQuality' = '0'; 'sg.PostProcessQuality' = '0'; 'sg.GlobalIlluminationQuality' = '0'; 'sg.ReflectionQuality' = '0'; 'sg.FoliageQuality' = '0'; 'sg.EffectsQuality' = '1' }
    maxfps = @{ 'sg.ShadowQuality' = '0'; 'sg.PostProcessQuality' = '0'; 'sg.GlobalIlluminationQuality' = '0'; 'sg.ReflectionQuality' = '0'; 'sg.FoliageQuality' = '0'; 'sg.EffectsQuality' = '0'; 'sg.AntiAliasingQuality' = '0'; 'sg.ShadingQuality' = '0' }
    keep   = @{}
}
function Get-LioFortniteTargets {
    $hz = 0
    try { $hz = (@(Get-LioDisplays) | Measure-Object -Property MaxHz -Maximum).Maximum } catch { }
    $t = [ordered]@{
        'bUseVSync'     = 'False'
        'bMotionBlur'   = 'False'
    }
    if ($hz -ge 60) { $t['FrameRateLimit'] = ('{0}.000000' -f $hz) }
    $preset = $script:FortnitePresets[$script:Ctx.Options.FortnitePreset]
    if ($preset) { foreach ($k in $preset.Keys) { $t[$k] = $preset[$k] } }
    return $t
}
function Read-LioIniValues($Lines, $Keys) {
    $found = @{}
    foreach ($l in $Lines) { if ($l -match '^\s*([^;=\[]+?)\s*=\s*(.*)$' -and ($Keys -contains $Matches[1])) { $found[$Matches[1]] = $Matches[2].Trim() } }
    return $found
}
function Set-LioIniValues($Lines, $Targets) {
    # Only changes keys that already exist in Fortnite's own file - never adds unknown settings
    $changed = @(); $missing = @()
    $out = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($l in $Lines) {
        if ($l -match '^(\s*)([^;=\[]+?)(\s*=\s*)(.*)$' -and $Targets.Contains($Matches[2])) {
            $k = $Matches[2]; $seen[$k] = $true
            if ($Matches[4].Trim() -ne $Targets[$k]) { $changed += $k }
            $out.Add("$($Matches[1])$k=$($Targets[$k])")
        } else { $out.Add($l) }
    }
    foreach ($k in $Targets.Keys) { if (-not $seen.ContainsKey($k)) { $missing += $k } }
    return @{ Lines = $out.ToArray(); Changed = $changed; Missing = $missing }
}

$script:FortniteSettingsTweak = @{
    Detect = {
        $cfg = Get-LioFortniteConfig
        if (-not (Test-Path $cfg)) { return @{ State = 'Unsupported'; Detail = 'Fortnite settings file not found - launch Fortnite once, then run Lio Tweaks again.' } }
        $t = Get-LioFortniteTargets
        $have = Read-LioIniValues (Get-Content -Path $cfg) @($t.Keys)
        $diff = @($t.Keys | Where-Object { $have.ContainsKey($_) -and $have[$_] -ne $t[$_] })
        if (-not $diff.Count) { return @{ State = 'Optimal'; Detail = 'Fortnite settings already optimized.' } }
        return @{ State = 'NotApplied'; Detail = "Fortnite has $($diff.Count) setting(s) that cost performance (V-Sync, motion blur, frame cap or heavy graphics)." }
    }
    Apply = {
        $cfg = Get-LioFortniteConfig
        if (-not (Test-Path $cfg)) { return @{ Ok = $false; Skip = $true; Detail = 'Fortnite settings file not found - launch Fortnite once first.' } }
        if (Test-LioFortniteRunning) { return @{ Ok = $false; Skip = $true; Detail = 'Close Fortnite (and the Fortnite launcher), then click Optimize again.' } }
        $backupCopy = Join-Path $script:LioRoot 'Fortnite-GameUserSettings.backup.ini'
        if (-not (Get-LioBackupEntry 'fortnite-settings')) { Copy-Item -Path $cfg -Destination $backupCopy -Force }
        Set-LioBackupEntry 'fortnite-settings' @{ Type = 'file'; File = $cfg; Copy = $backupCopy }
        $item = Get-Item -Path $cfg
        $wasReadOnly = $item.IsReadOnly
        if ($wasReadOnly) { $item.IsReadOnly = $false }
        $t = Get-LioFortniteTargets
        $r = Set-LioIniValues (Get-Content -Path $cfg) $t
        [System.IO.File]::WriteAllLines($cfg, $r.Lines, (New-Object System.Text.UTF8Encoding($false)))
        if ($wasReadOnly) { (Get-Item -Path $cfg).IsReadOnly = $true }
        $check = Read-LioIniValues (Get-Content -Path $cfg) @($t.Keys)
        $bad = @($t.Keys | Where-Object { $check.ContainsKey($_) -and $check[$_] -ne $t[$_] })
        if ($bad.Count) { return @{ Ok = $false; Detail = 'Some Fortnite settings did not save: ' + ($bad -join ', ') } }
        $msg = "Fortnite: V-Sync off, motion blur off"
        if ($t.Contains('FrameRateLimit')) { $msg += ", frame cap $([int][double]$t['FrameRateLimit']) FPS (matches your monitor)" }
        switch ($script:Ctx.Options.FortnitePreset) { 'smooth' { $msg += ', heavy effects lowered (Smooth preset)' } 'maxfps' { $msg += ', graphics set for maximum FPS' } }
        $msg += '.'
        if ($r.Missing.Count) { $msg += " ($($r.Missing.Count) setting(s) not in your file were left alone.)" }
        return @{ Ok = $true; Detail = $msg }
    }
    Undo = {
        param($E)
        if (Test-LioFortniteRunning) { return @{ Ok = $false; Detail = 'Close Fortnite first, then click Undo again.' } }
        if (Test-Path $E.Copy) { Copy-Item -Path $E.Copy -Destination $E.File -Force; return @{ Ok = $true; Detail = 'Your original Fortnite settings were restored.' } }
        return @{ Ok = $false; Detail = 'Backup copy of Fortnite settings not found.' }
    }
}

# =====================================================================
#  Network
# =====================================================================
$script:NicPowerTweak = @{
    Detect = {
        $a = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
        if (-not $a.Count) { return @{ State = 'Unsupported'; Detail = 'No connected network adapter.' } }
        $on = @($a | Where-Object { try { (Get-NetAdapterPowerManagement -Name $_.Name -ErrorAction Stop).AllowComputerToTurnOffDevice -eq 'Enabled' } catch { $false } })
        if ($on.Count) { return @{ State = 'NotApplied'; Detail = 'Windows is allowed to power down your network adapter to save energy, which can cause lag spikes.' } }
        return @{ State = 'Optimal'; Detail = 'Network adapter power saving is already off.' }
    }
    Apply = {
        $a = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
        $prev = @(); $msgs = @(); $ok = $true
        foreach ($x in $a) {
            try {
                $pm = Get-NetAdapterPowerManagement -Name $x.Name -ErrorAction Stop
                $prev += @{ Name = $x.Name; Allow = [string]$pm.AllowComputerToTurnOffDevice }
                if ($pm.AllowComputerToTurnOffDevice -eq 'Enabled') {
                    Set-NetAdapterPowerManagement -Name $x.Name -AllowComputerToTurnOffDevice Disabled -ErrorAction Stop
                    if ((Get-NetAdapterPowerManagement -Name $x.Name).AllowComputerToTurnOffDevice -eq 'Disabled') { $msgs += "'$($x.Name)' power saving off" }
                    else { $ok = $false; $msgs += "'$($x.Name)' did not change" }
                }
            } catch { $msgs += "'$($x.Name)' does not support this setting" }
        }
        Set-LioBackupEntry 'nic-power' @{ Type = 'nic'; Adapters = $prev }
        if (-not $msgs.Count) { $msgs += 'Nothing to change.' }
        return @{ Ok = $ok; Detail = ($msgs -join '; ') }
    }
    Undo = {
        param($E)
        foreach ($p in @($E.Adapters)) { if ($p.Allow -eq 'Enabled') { try { Set-NetAdapterPowerManagement -Name $p.Name -AllowComputerToTurnOffDevice Enabled -ErrorAction Stop } catch { } } }
        return @{ Ok = $true; Detail = 'Network adapter power settings restored.' }
    }
}

$script:DnsTweak = @{
    Detect = {
        $a = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
        if (-not $a.Count) { return @{ State = 'Unsupported'; Detail = 'No connected network adapter.' } }
        $all = @($a | Where-Object { (@(Get-DnsClientServerAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4).ServerAddresses -join ',') -eq '1.1.1.1,1.0.0.1' })
        if ($all.Count -eq $a.Count) { return @{ State = 'Optimal'; Detail = 'Already using Cloudflare DNS.' } }
        return @{ State = 'NotApplied'; Detail = 'Optional: faster, reliable DNS lookups. Does not lower in-game ping.' }
    }
    Apply = {
        $a = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
        $prev = @()
        foreach ($x in $a) {
            $static = ''
            try { $static = (Get-ItemProperty -LiteralPath (Get-LioMachinePath "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($x.InterfaceGuid)") -Name NameServer -ErrorAction Stop).NameServer } catch { }
            $prev += @{ Guid = [string]$x.InterfaceGuid; Static = $static }
            Set-DnsClientServerAddress -InterfaceIndex $x.ifIndex -ServerAddresses @('1.1.1.1', '1.0.0.1')
        }
        Set-LioBackupEntry 'dns-cloudflare' @{ Type = 'dns'; Adapters = $prev }
        ipconfig /flushdns | Out-Null
        return @{ Ok = $true; Detail = 'DNS set to Cloudflare (1.1.1.1 / 1.0.0.1).' }
    }
    Undo = {
        param($E)
        foreach ($p in @($E.Adapters)) {
            $x = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { [string]$_.InterfaceGuid -eq $p.Guid } | Select-Object -First 1
            if (-not $x) { continue }
            if ([string]::IsNullOrWhiteSpace($p.Static)) { Set-DnsClientServerAddress -InterfaceIndex $x.ifIndex -ResetServerAddresses }
            else { Set-DnsClientServerAddress -InterfaceIndex $x.ifIndex -ServerAddresses ($p.Static -split '[,\s]+' | Where-Object { $_ }) }
        }
        ipconfig /flushdns | Out-Null
        return @{ Ok = $true; Detail = 'Previous DNS settings restored.' }
    }
}

# =====================================================================
#  Cleanup actions (no undo needed - nothing important is removed)
# =====================================================================
$script:TempTweak = @{
    Detect = { return @{ State = 'NotApplied'; Detail = 'Clears leftover temporary files (frees disk space; does not change FPS).' } }
    Apply = {
        $dirs = @((Join-Path $script:Ctx.ProfilePath 'AppData\Local\Temp'), (Join-Path $env:SystemRoot 'Temp')) | Where-Object { Test-Path $_ }
        $freed = 0
        foreach ($d in $dirs) {
            foreach ($f in Get-ChildItem -Path $d -Force -ErrorAction SilentlyContinue) {
                $size = 0
                try { $size = (Get-ChildItem -Path $f.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum } catch { }
                if ($f.PSIsContainer -eq $false) { $size = $f.Length }
                try { Remove-Item -Path $f.FullName -Recurse -Force -ErrorAction Stop; $freed += $size } catch { }
            }
        }
        return @{ Ok = $true; NoUndo = $true; Detail = ('{0:N0} MB of temporary files cleaned (files in use were skipped).' -f ($freed / 1MB)) }
    }
}
$script:FlushDnsTweak = @{
    Detect = { return @{ State = 'NotApplied'; Detail = 'Clears old network lookups that can cause connection problems.' } }
    Apply = { $o = (ipconfig /flushdns) -join ' '; return @{ Ok = $true; NoUndo = $true; Detail = 'DNS cache flushed.' } }
}

# =====================================================================
#  THE OPTIMIZATION LIST
#  Packs: fps, input, network (the Ultimate Bundle includes all of them)
# =====================================================================
function Get-LioCatalog {
    return @(
        @{ Id = 'refresh-rate'; Name = 'Monitor at its highest refresh rate'; Packs = 'fps', 'input'; Recommended = $true; Restart = $false
           Why = 'Many 120/144/165Hz monitors are left at 60Hz.'; Custom = $script:RefreshTweak }
        @{ Id = 'power-plan'; Name = 'High-performance power mode'; Packs = 'fps'; Recommended = $true; Restart = $false; Custom = $script:PowerTweak }
        @{ Id = 'fortnite-gpu'; Name = 'Fortnite uses your strongest graphics card'; Packs = 'fps'; Recommended = $true; Restart = $false; Custom = $script:FortniteGpuTweak }
        @{ Id = 'fortnite-settings'; Name = 'Fortnite performance settings'; Packs = 'fps'; Recommended = $true; Restart = $false; Custom = $script:FortniteSettingsTweak }
        @{ Id = 'windowed-opt'; Name = 'Optimizations for windowed & borderless games'; Packs = 'fps', 'input'; Recommended = $true; Restart = $false; Custom = $script:WindowedTweak }
        @{ Id = 'game-dvr'; Name = 'Background game recording off'; Packs = 'fps', 'input'; Recommended = $true; Restart = $false
           Why = 'Xbox Game Bar can record gameplay in the background, using CPU, GPU and disk.'; Done = 'Background recording (Game DVR) turned off.'
           Reg = @(@('User', 'System\GameConfigStore', 'GameDVR_Enabled', 'DWord', 0), @('User', 'Software\Microsoft\Windows\CurrentVersion\GameDVR', 'AppCaptureEnabled', 'DWord', 0)) }
        @{ Id = 'game-mode'; Name = 'Game Mode on'; Packs = 'fps', 'input'; Recommended = $true; Restart = $false
           Why = 'Game Mode tells Windows to prioritize your game and pause background updates.'; Done = 'Game Mode turned on.'
           Reg = @(@('User', 'Software\Microsoft\GameBar', 'AutoGameModeEnabled', 'DWord', 1), @('User', 'Software\Microsoft\GameBar', 'AllowAutoGameMode', 'DWord', 1)) }
        @{ Id = 'gpu-scheduling'; Name = 'Hardware-accelerated GPU scheduling'; Packs = 'fps'; Recommended = $true; Restart = $true
           Why = 'Lets your graphics card manage its own memory (supported cards, Windows 10 2004+).'; Done = 'GPU scheduling turned on (after restart, on supported graphics cards).'
           Reg = @(, @('Machine', 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers', 'HwSchMode', 'DWord', 2)) }
        @{ Id = 'visual-effects'; Name = 'Snappier Windows (fewer animations)'; Packs = 'fps'; Recommended = $true; Restart = $true
           Why = 'Window animations and transparency add delay to the desktop.'; Done = 'Animations and transparency reduced; menus open faster.'
           Reg = @(@('User', 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'EnableTransparency', 'DWord', 0),
                   @('User', 'Control Panel\Desktop\WindowMetrics', 'MinAnimate', 'String', '0'),
                   @('User', 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced', 'TaskbarAnimations', 'DWord', 0),
                   @('User', 'Control Panel\Desktop', 'MenuShowDelay', 'String', '100')) }
        @{ Id = 'windows-tips'; Name = 'Windows tips & suggestion pop-ups off'; Packs = 'fps'; Recommended = $true; Restart = $false
           Why = 'Stops Windows suggestion pop-ups and background "finish setting up" nags.'; Done = 'Tips, suggestions and setup nags turned off.'
           Reg = @(@('User', 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SubscribedContent-338389Enabled', 'DWord', 0),
                   @('User', 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SystemPaneSuggestionsEnabled', 'DWord', 0),
                   @('User', 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SoftLandingEnabled', 'DWord', 0),
                   @('User', 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement', 'ScoobeSystemSettingEnabled', 'DWord', 0)) }
        @{ Id = 'temp-clean'; Name = 'Temporary files cleanup'; Packs = 'fps'; Recommended = $true; Restart = $false; Custom = $script:TempTweak }
        @{ Id = 'usb-suspend'; Name = 'USB devices stay awake'; Packs = 'input'; Recommended = $true; Restart = $false; Custom = $script:UsbTweak }
        @{ Id = 'mouse-accel'; Name = 'Mouse acceleration off (desktop)'; Packs = 'input'; Recommended = $true; Restart = $false
           Why = 'Makes cursor movement consistent. Most shooters already use raw mouse input.'; Done = 'Enhance pointer precision turned off.'
           Reg = @(@('User', 'Control Panel\Mouse', 'MouseSpeed', 'String', '0'), @('User', 'Control Panel\Mouse', 'MouseThreshold1', 'String', '0'), @('User', 'Control Panel\Mouse', 'MouseThreshold2', 'String', '0'))
           After = { Update-LioMouseLive } }
        @{ Id = 'keyboard-repeat'; Name = 'Fastest keyboard repeat'; Packs = 'input'; Recommended = $true; Restart = $false
           Why = 'Shortest delay before a held key repeats.'; Done = 'Keyboard repeat set to fastest.'
           Reg = @(@('User', 'Control Panel\Keyboard', 'KeyboardDelay', 'String', '0'), @('User', 'Control Panel\Keyboard', 'KeyboardSpeed', 'String', '31'))
           After = { Update-LioKeyboardLive } }
        @{ Id = 'accessibility-popups'; Name = 'Sticky Keys pop-ups off'; Packs = 'input'; Recommended = $true; Restart = $false
           Why = 'Stops Sticky/Filter/Toggle Keys pop-ups from interrupting games (the features stay available).'; Done = 'Sticky Keys, Filter Keys and Toggle Keys shortcut pop-ups turned off.'
           Reg = @(@('User', 'Control Panel\Accessibility\StickyKeys', 'Flags', 'String', '506'), @('User', 'Control Panel\Accessibility\Keyboard Response', 'Flags', 'String', '122'), @('User', 'Control Panel\Accessibility\ToggleKeys', 'Flags', 'String', '58')) }
        @{ Id = 'nic-power'; Name = 'Network adapter power saving off'; Packs = 'network'; Recommended = $true; Restart = $false; Custom = $script:NicPowerTweak }
        @{ Id = 'delivery-optimization'; Name = 'Windows Update background uploading off'; Packs = 'network'; Recommended = $true; Restart = $false
           Why = 'Stops Windows sharing updates with other PCs over your connection.'; Done = 'Windows Update peer-to-peer uploading turned off.'
           Reg = @(, @('Machine', 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization', 'DODownloadMode', 'DWord', 0)) }
        @{ Id = 'network-throttling'; Name = 'Multimedia network throttling off'; Packs = 'network'; Recommended = $true; Restart = $true
           Why = 'Windows can limit network traffic while media plays.'; Done = 'Network throttling turned off (after restart).'
           Reg = @(, @('Machine', 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile', 'NetworkThrottlingIndex', 'DWord', -1)) }
        @{ Id = 'flush-dns'; Name = 'DNS cache flush'; Packs = 'network'; Recommended = $true; Restart = $false; Custom = $script:FlushDnsTweak }
        @{ Id = 'dns-cloudflare'; Name = 'Cloudflare DNS (optional)'; Packs = 'network'; Recommended = $false; Restart = $false; Custom = $script:DnsTweak }
    )
}

function Get-LioTweaks([string[]]$Packs) {
    $list = foreach ($t in Get-LioCatalog) {
        if (@($t.Packs | Where-Object { $Packs -contains $_ }).Count) {
            $o = [pscustomobject]$t
            $o | Add-Member -NotePropertyName State -NotePropertyValue 'Unknown' -Force
            $o | Add-Member -NotePropertyName Detail -NotePropertyValue '' -Force
            $o | Add-Member -NotePropertyName Result -NotePropertyValue '' -Force
            $o | Add-Member -NotePropertyName Selected -NotePropertyValue ([bool]$t.Recommended) -Force
            $o
        }
    }
    return @($list)
}

# =====================================================================
#  Scan / Apply / Undo
# =====================================================================
function Invoke-LioScan($Tweaks) {
    foreach ($t in $Tweaks) {
        try {
            $r = if ($t.Custom) { & $t.Custom.Detect } else { Get-LioRegTweakState $t }
            $t.State = $r.State; $t.Detail = $r.Detail
            if ($r.State -eq 'Unsupported') { $t.Selected = $false }
        } catch { $t.State = 'Unknown'; $t.Detail = "Could not check: $($_.Exception.Message)" }
    }
}

function New-LioRestorePoint {
    $key = Get-LioMachinePath 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $old = Get-LioReg $key 'SystemRestorePointCreationFrequency'
    try {
        Set-LioReg $key 'SystemRestorePointCreationFrequency' 'DWord' 0    # allow a restore point even if Windows made one today
        $warn = $null
        Checkpoint-Computer -Description 'Before Lio Tweaks' -RestorePointType 'MODIFY_SETTINGS' -WarningAction SilentlyContinue -WarningVariable warn
        if ($warn) { return @{ Ok = $false; Detail = 'Restore point not created (System Protection is off on this PC). Your settings are still backed up for Undo.' } }
        return @{ Ok = $true; Detail = 'Windows restore point created.' }
    } catch {
        return @{ Ok = $false; Detail = 'Restore point not created (System Protection is off on this PC). Your settings are still backed up for Undo.' }
    } finally {
        try { if ($old.Exists) { Set-LioReg $key 'SystemRestorePointCreationFrequency' $old.Kind $old.Value } else { Remove-LioReg $key 'SystemRestorePointCreationFrequency' } } catch { }
    }
}

function Invoke-LioApply($Tweaks, [scriptblock]$OnProgress) {
    $sum = [ordered]@{ Applied = 0; Optimal = 0; Failed = 0; Skipped = 0; Restart = $false; RestartFor = @() }
    foreach ($t in @($Tweaks | Where-Object { $_.Selected })) {
        if ($OnProgress) { & $OnProgress $t 'working' }
        try {
            if ($t.State -eq 'Unknown' -or -not $t.State) {
                $s = if ($t.Custom) { & $t.Custom.Detect } else { Get-LioRegTweakState $t }
                $t.State = $s.State; $t.Detail = $s.Detail
            }
            if ($t.State -eq 'Unsupported') { $t.Result = 'Skipped'; $sum.Skipped++ }
            elseif ($t.State -eq 'Optimal' -and $t.Id -notin @('temp-clean', 'flush-dns')) { $t.Result = 'Optimal'; $sum.Optimal++ }
            else {
                $r = if ($t.Custom) { & $t.Custom.Apply } else { Invoke-LioRegTweakApply $t }
                $t.Detail = $r.Detail
                if ($r.Ok) {
                    if ($t.After) { & $t.After }
                    $t.Result = 'Applied'; $t.State = 'Optimal'; $sum.Applied++
                    if ($t.Restart) { $sum.Restart = $true; $sum.RestartFor += $t.Name }
                } elseif ($r.Skip) { $t.Result = 'Skipped'; $sum.Skipped++ }
                else { $t.Result = 'Failed'; $sum.Failed++ }
            }
        } catch {
            $t.Result = 'Failed'; $t.Detail = "Error: $($_.Exception.Message)"; $sum.Failed++
        }
        if ($OnProgress) { & $OnProgress $t 'done' }
    }
    Save-LioState @{ LastApply = (Get-Date).ToString('o'); RestartPending = [bool]$sum.Restart; RestartFor = @($sum.RestartFor) }
    return $sum
}

function Invoke-LioUndo($Tweaks, [scriptblock]$OnProgress) {
    $sum = [ordered]@{ Restored = 0; Failed = 0; Restart = $false }
    foreach ($t in $Tweaks) {
        $e = Get-LioBackupEntry $t.Id
        if (-not $e) { continue }
        if ($OnProgress) { & $OnProgress $t 'working' }
        try {
            $r = if ($t.Custom) { & $t.Custom.Undo $e } else { Invoke-LioRegTweakUndo $t $e }
            if ($r.Ok) {
                Remove-LioBackupEntry $t.Id
                if ($t.After) { & $t.After }
                $t.Result = 'Restored'; $t.Detail = $r.Detail; $sum.Restored++
                if ($t.Restart) { $sum.Restart = $true }
            } else { $t.Result = 'Failed'; $t.Detail = $r.Detail; $sum.Failed++ }
        } catch { $t.Result = 'Failed'; $t.Detail = "Error: $($_.Exception.Message)"; $sum.Failed++ }
        if ($OnProgress) { & $OnProgress $t 'done' }
    }
    if ($sum.Restart) { Save-LioState @{ LastApply = (Get-Date).ToString('o'); RestartPending = $true; RestartFor = @('Undo') } }
    return $sum
}

# =====================================================================
#  Restart tracking
# =====================================================================
function Save-LioState($S) { $S | ConvertTo-Json -Depth 4 | Set-Content -Path $script:StateFile -Encoding UTF8 }
function Get-LioRestartPending {
    if (-not (Test-Path $script:StateFile)) { return $null }
    try {
        $s = Get-Content -Path $script:StateFile -Raw | ConvertFrom-Json
        if (-not $s.RestartPending) { return $null }
        $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
        if ($boot -gt [datetime]$s.LastApply) { Save-LioState @{ LastApply = $s.LastApply; RestartPending = $false; RestartFor = @() }; return $null }
        return @($s.RestartFor)
    } catch { return $null }
}
function Restart-LioComputer { & shutdown.exe /r /t 15 /c "Lio Tweaks: restarting to finish optimizing your PC. Save your work." }

# =====================================================================
#  PC Check - things worth fixing that can't (or shouldn't) be automated
# =====================================================================
function Get-LioPcCheck {
    $items = @()
    try {
        foreach ($g in Get-CimInstance Win32_VideoController) {
            if ($g.DriverDate) {
                $age = ((Get-Date) - $g.DriverDate).Days
                if ($age -gt 180) { $items += @{ Level = 'warn'; Text = "Graphics driver for $($g.Name) is $([math]::Round($age / 30)) months old. Update it with the NVIDIA App, AMD Software or Intel's driver tool - one of the biggest real FPS fixes." } }
                else { $items += @{ Level = 'ok'; Text = "Graphics driver for $($g.Name) is up to date (less than 6 months old)." } }
            }
        }
    } catch { }
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $totalGb = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $usedPct = [math]::Round(100 - ($os.FreePhysicalMemory / $os.TotalVisibleMemorySize * 100))
        if ($totalGb -lt 12) { $items += @{ Level = 'warn'; Text = "$totalGb GB of RAM. 16 GB is recommended for modern games - close browsers and other apps before playing." } }
        else { $items += @{ Level = 'ok'; Text = "$totalGb GB of RAM ($usedPct% in use right now)." } }
        if ($os.Caption -match 'Windows 10') { $items += @{ Level = 'warn'; Text = 'Windows 10 no longer gets free security updates. Upgrade to Windows 11 if your PC supports it.' } }
    } catch { }
    try {
        $c = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop
        $freePct = [math]::Round($c.Free / ($c.Used + $c.Free) * 100)
        if ($freePct -lt 15) { $items += @{ Level = 'warn'; Text = "Only $freePct% free space on drive $env:SystemDrive. Free up space so updates and games run smoothly." } }
        else { $items += @{ Level = 'ok'; Text = "Drive $env:SystemDrive has $freePct% free space." } }
    } catch { }
    try {
        $wifi = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and ($_.MediaType -match '802\.11|Wireless' -or $_.InterfaceDescription -match 'Wi-?Fi|Wireless') })
        $wired = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.MediaType -eq '802.3' })
        if ($wired.Count) { $wifi = @() }
        if ($wifi.Count) { $items += @{ Level = 'warn'; Text = 'You are on Wi-Fi. An Ethernet cable is the single biggest fix for lag spikes in online games.' } }
    } catch { }
    try { if (Test-LioOnBattery) { $items += @{ Level = 'warn'; Text = 'Your laptop is on battery. Plug in the charger - laptops reduce performance on battery.' } } } catch { }
    try {
        $heavy = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -notmatch '^(System|Idle|Memory Compression|Registry|svchost|explorer|dwm|csrss|wininit|services|lsass|smss|MsMpEng|powershell|pwsh)$' } |
                 Sort-Object WorkingSet64 -Descending | Select-Object -First 4
        if ($heavy) { $items += @{ Level = 'info'; Text = 'Using the most memory right now: ' + (($heavy | ForEach-Object { "$($_.ProcessName) ($([math]::Round($_.WorkingSet64 / 1MB)) MB)" }) -join ', ') + '. Close what you do not need before gaming.' } }
    } catch { }
    return $items
}

# Connection test: average ping, jitter and packet loss
function Measure-LioConnection($Target = '1.1.1.1', $Count = 20) {
    $times = @()
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $r = Test-Connection -ComputerName $Target -Count 1 -ErrorAction Stop
            $t = if ($r.PSObject.Properties['ResponseTime']) { $r.ResponseTime } else { $r.Latency }
            $times += [int]$t
        } catch { }
    }
    if (-not $times.Count) { return @{ Ok = $false; Text = 'No reply - check your internet connection.' } }
    $avg = [math]::Round(($times | Measure-Object -Average).Average)
    $jit = 0; for ($i = 1; $i -lt $times.Count; $i++) { $jit += [math]::Abs($times[$i] - $times[$i - 1]) }
    $jit = if ($times.Count -gt 1) { [math]::Round($jit / ($times.Count - 1)) } else { 0 }
    $loss = [math]::Round(($Count - $times.Count) / $Count * 100)
    $verdict = if ($loss -gt 0) { 'Packet loss detected - use a cable or move closer to your router.' } elseif ($jit -gt 15) { 'High jitter (unstable) - Wi-Fi or busy network likely.' } else { 'Connection looks stable.' }
    return @{ Ok = $true; Avg = $avg; Jitter = $jit; Loss = $loss; Text = "Ping $avg ms, jitter $jit ms, packet loss $loss%. $verdict" }
}
