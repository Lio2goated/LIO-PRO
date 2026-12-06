<#
  =====================================================================
   VOID GAMING TWEAKS OPTIMIZER - engine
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
$script:LioVersion = '2.1.0'
$script:LioRoot = Join-Path $env:ProgramData 'LioTweaks'
$script:BackupFile = Join-Path $script:LioRoot 'backup.json'
$script:StateFile = Join-Path $script:LioRoot 'state.json'
$script:Backup = $null
$script:EngineDir = $PSScriptRoot
$script:Ctx = @{ Sid = $null; UserName = $null; ProfilePath = $null; SameUser = $true; Build = 22631; Options = @{ FortnitePreset = 'smooth'; UseCloudflareDns = $false } }

# =====================================================================
#  Wrappers around Windows (kept small so they can be tested)
# =====================================================================
function Invoke-LioNative($Exe, [object[]]$ArgList) {
    # Windows PowerShell 5.1 turns any text a program prints on stderr into an error,
    # which would stop the app under 'Stop'. Run the tool safely and return plain text lines.
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Exe @ArgList 2>&1 | ForEach-Object { [string]$_ } } finally { $ErrorActionPreference = $old }
    return $out
}
function Invoke-Powercfg { Invoke-LioNative 'powercfg.exe' $args }
# Like Invoke-LioNative, but also returns the program's exit code, so a failure is never taken for success
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $out = @(); $code = -1
    try { $global:LASTEXITCODE = 0; $out = @(& $Exe @ArgList 2>&1 | ForEach-Object { [string]$_ }); $code = [int]$global:LASTEXITCODE }
    catch { $out = @([string]$_.Exception.Message); $code = -1 }
    finally { $ErrorActionPreference = $old }
    return @{ Output = $out; ExitCode = $code }
}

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
    Assert-LioRegistryWritable   # never change Windows while the backup of the originals is unreadable
    if (-not (Test-Path -LiteralPath $Path)) {
        # Every folder about to be created (the folder and any missing parents) is saved in the backup FIRST, so a crash
        # at any point leaves only folders that are recorded; Undo later removes them again if they are empty.
        # If that cannot be saved, nothing is created.
        if ($null -eq $script:Backup) { throw "The registry folder '$Path' does not exist and the backup is not loaded, so it was not created." }
        $missing = @(Get-LioMissingRegKeys $Path)
        $notAllowed = @($missing | Where-Object { -not (Test-LioSafeCreatedKey $_) })
        if ($notAllowed.Count) { throw "The registry folder '$($notAllowed[0])' does not exist and is not one Void Gaming Tweaks could remove again, so it was not created." }
        $hadList = $script:Backup.ContainsKey('_createdKeys'); $oldList = $script:Backup['_createdKeys']
        $list = @(@($oldList) | Where-Object { $_ })
        $add = @($missing | Where-Object { $list -notcontains $_ })
        if ($add.Count) {
            $script:Backup['_createdKeys'] = @($list) + $add
            try { Save-LioBackup } catch { if ($hadList) { $script:Backup['_createdKeys'] = $oldList } else { [void]$script:Backup.Remove('_createdKeys') }; throw }
        }
        # Create one level at a time, top down. New-Item -Force is never used: on an existing registry folder it
        # recreates it and its values are lost. Windows itself says whether each level was created or already there.
        $foreign = @()
        for ($i = $missing.Count - 1; $i -ge 0; $i--) {
            if ((New-LioRegKey $missing[$i]) -eq 'Existed') { $foreign += $missing[$i] }
        }
        if ($foreign.Count) {
            # Another program created these folders after the check: they are not Lio's, so they come off the record
            # (their values were never touched, and Undo will never remove them)
            $before = $script:Backup['_createdKeys']
            $script:Backup['_createdKeys'] = @(@($before) | Where-Object { $_ -and $foreign -notcontains $_ })
            if (-not @($script:Backup['_createdKeys']).Count) { [void]$script:Backup.Remove('_createdKeys') }
            try { Save-LioBackup } catch {
                $script:Backup['_createdKeys'] = $before   # memory matches the file again
                throw "Another program created the registry folder '$($foreign[0])' at the same moment, and the backup could not be updated to say it is not the app's ($($_.Exception.Message)). Its contents were not touched and nothing was written."
            }
        }
    }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $Kind -Value $Value -Force | Out-Null
}
# Creates ONE registry folder (its parent must exist) or opens it if it already exists. Unlike New-Item -Force it never
# recreates an existing folder, so nothing in it is lost. Returns 'Created' or 'Existed' as Windows reports it
# (RegCreateKeyEx disposition), so a folder another program made at the same moment is never taken for Lio's.
$script:RegCreateSource = @'
using System;
using System.Runtime.InteropServices;
public static class LioRegCreate {
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int RegCreateKeyExW(IntPtr hKey, string lpSubKey, int Reserved, string lpClass, int dwOptions, int samDesired, IntPtr lpSecurityAttributes, out IntPtr phkResult, out int lpdwDisposition);
    [DllImport("advapi32.dll")]
    static extern int RegCloseKey(IntPtr hKey);
    // Returns 1 (REG_CREATED_NEW_KEY) or 2 (REG_OPENED_EXISTING_KEY); throws on any error
    public static int Create(bool machine, string subKey) {
        IntPtr root = new IntPtr(unchecked(machine ? (int)0x80000002 : (int)0x80000003));   // HKEY_LOCAL_MACHINE / HKEY_USERS
        IntPtr key; int disposition;
        int rc = RegCreateKeyExW(root, subKey, 0, null, 0, 0x20019, IntPtr.Zero, out key, out disposition);   // KEY_READ: the handle is only closed
        if (rc != 0) { throw new System.ComponentModel.Win32Exception(rc); }
        RegCloseKey(key);
        return disposition;
    }
}
'@
function New-LioRegKey($Path) {
    if ([string]$Path -notmatch '^Registry::(HKEY_USERS|HKEY_LOCAL_MACHINE)\\(.+)$') { throw "Void Gaming Tweaks does not create registry folders here: $Path" }
    $machine = ($Matches[1] -eq 'HKEY_LOCAL_MACHINE'); $sub = $Matches[2]
    if (-not ('LioRegCreate' -as [type])) { Add-Type -TypeDefinition $script:RegCreateSource -Language CSharp }
    $d = [LioRegCreate]::Create($machine, $sub)
    if ($d -eq 1) { return 'Created' }
    return 'Existed'
}
# The folder and each parent that does not exist yet, deepest first
function Get-LioMissingRegKeys($Path) {
    $out = @(); $p = [string]$Path
    while (-not (Test-Path -LiteralPath $p)) {
        $out += $p
        $i = $p.LastIndexOf('\'); if ($i -lt 0) { break }
        $p = $p.Substring(0, $i); if ($p.IndexOf('\') -lt 0) { break }   # stop at the hive itself (Registry::HKEY_...)
    }
    return $out
}
function Remove-LioReg($Path, $Name) {
    Assert-LioRegistryWritable
    if (Test-Path -LiteralPath $Path) { Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue }
}

# =====================================================================
#  Native helpers: display refresh rate (read only - Void Gaming Tweaks never changes a display mode), power mode, live mouse/keyboard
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
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfo", SetLastError = true)] public static extern bool SystemParametersInfoPtr(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
    [DllImport("powrprof.dll", EntryPoint = "PowerSetActiveOverlayScheme")] static extern uint PowerSetActiveOverlayScheme(ref Guid overlay);
    [DllImport("powrprof.dll", EntryPoint = "PowerGetEffectiveOverlayScheme")] static extern uint PowerGetEffectiveOverlayScheme(out Guid overlay);

    const int ENUM_CURRENT_SETTINGS = -1;
    const int DISPLAY_DEVICE_ATTACHED_TO_DESKTOP = 0x1;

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

    // Windows 11: the power mode the user picked in Settings (plugged in). Missing on older Windows.
    [DllImport("powrprof.dll", EntryPoint = "PowerGetUserConfiguredACPowerMode")] static extern uint PowerGetUserConfiguredACPowerMode(out Guid mode);
    [DllImport("powrprof.dll", EntryPoint = "PowerSetUserConfiguredACPowerMode")] static extern uint PowerSetUserConfiguredACPowerMode(ref Guid mode);
    public static string GetUserAcMode()
    {
        try { Guid g; return PowerGetUserConfiguredACPowerMode(out g) == 0 ? g.ToString() : null; }
        catch (EntryPointNotFoundException) { return null; }
    }
    public static bool SetUserAcMode(string guid)
    {
        try { Guid g = new Guid(guid); return PowerSetUserConfiguredACPowerMode(ref g) == 0; }
        catch (EntryPointNotFoundException) { return false; }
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
function Get-LioPowerOverlay { Initialize-LioNative; return [LioNative]::GetOverlay() }
function Get-LioUserPowerMode { Initialize-LioNative; return [LioNative]::GetUserAcMode() }
function Set-LioUserPowerMode($Guid) { Initialize-LioNative; return [LioNative]::SetUserAcMode($Guid) }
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
# =====================================================================
#  Backup folder protection (C:\ProgramData\LioTweaks)
#  Backups are read by Undo, which runs as administrator, so only administrators, Windows (SYSTEM) and
#  TrustedInstaller may change the folder or anything in it. The permissions are set AND checked: every icacls step
#  must succeed, and the permissions Windows then reports are verified before any backup is read, and again before
#  every save. Links (symbolic links, junctions) are refused. A file that a standard account owned, or could change,
#  before the folder was protected is listed in untrusted-files.json (name + SHA-256) and is never read.
# =====================================================================
$script:TrustedSids = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')   # SYSTEM, Administrators, TrustedInstaller
# Write data, append, write extended attributes, write attributes, delete child, delete, change permissions, take ownership, generic all, generic write
$script:WriteRights = 0x2 -bor 0x4 -bor 0x10 -bor 0x40 -bor 0x100 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000
$script:UntrustedListName = 'untrusted-files.json'
$script:LioUntrusted = @()
$script:FolderProblem = $null
function Test-LioReparsePoint($Path) {
    try { $i = Get-Item -LiteralPath $Path -Force -ErrorAction Stop; return [bool]($i.Attributes -band [IO.FileAttributes]::ReparsePoint) } catch { return $false }
}
# Owner, inheritance and allow/deny rules of one file or folder, as SIDs (works in every Windows language)
function Get-LioAclInfo([string]$Path) {
    $acl = Get-Acl -LiteralPath $Path
    $rules = @(foreach ($r in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        @{ Sid = $r.IdentityReference.Value; Allow = ($r.AccessControlType -eq 'Allow'); Rights = [int64][int]$r.FileSystemRights }
    })
    return @{ OwnerSid = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value; Protected = [bool]$acl.AreAccessRulesProtected; Rules = $rules; IsLink = (Test-LioReparsePoint $Path) }
}
# The trusted accounts, plus the administrator this app runs as (Windows can be set to make that account, rather than
# the Administrators group, the owner of files an administrator creates)
function Get-LioTrustedSids {
    $t = @($script:TrustedSids)
    try { if (Test-LioAdmin) { $t += [Security.Principal.WindowsIdentity]::GetCurrent().User.Value } } catch { }
    return $t
}
# Why this file or folder cannot be trusted ($null when it can). -Folder also requires inherited permissions to be off.
function Get-LioUntrustedReason($Info, [switch]$Folder) {
    $trusted = Get-LioTrustedSids
    if ($Info.IsLink) { return 'it is a link to another location' }
    if ([string]$Info.OwnerSid -notin $trusted) { return "its owner is $($Info.OwnerSid), not an administrator or Windows" }
    if ($Folder -and -not $Info.Protected) { return 'it still takes its permissions from the parent folder' }
    foreach ($r in @($Info.Rules)) {
        if ($r.Allow -and [string]$r.Sid -notin $trusted -and (([int64]$r.Rights) -band $script:WriteRights)) { return ('{0} can change it (rights 0x{1:x})' -f $r.Sid, [int64]$r.Rights) }
    }
    return $null
}
# Checks the folder and everything directly in it. Returns @{ Ok; Problem }.
function Test-LioFolderProtected {
    try {
        if (-not (Test-Path -LiteralPath $script:LioRoot -PathType Container)) { return @{ Ok = $false; Problem = "the folder $($script:LioRoot) does not exist" } }
        $why = Get-LioUntrustedReason (Get-LioAclInfo $script:LioRoot) -Folder
        if ($why) { return @{ Ok = $false; Problem = "the folder $($script:LioRoot) is not protected: $why" } }
        foreach ($item in @(Get-ChildItem -LiteralPath $script:LioRoot -Force -ErrorAction Stop)) {
            $why = Get-LioUntrustedReason (Get-LioAclInfo $item.FullName)
            if ($why) { return @{ Ok = $false; Problem = "$($item.Name) in the backup folder is not protected: $why" } }
        }
        return @{ Ok = $true; Problem = $null }
    } catch { return @{ Ok = $false; Problem = "the folder permissions could not be checked ($($_.Exception.Message))" } }
}
# Run once when the app opens (Open-LioSession). Returns @{ Ok; State; Problem; Untrusted = names of files never to read }.
function Initialize-LioFolder {
    $res = @{ Ok = $false; State = 'Unprotected'; Problem = $null; Untrusted = @() }
    try {
        $root = $script:LioRoot
        if (Test-Path -LiteralPath $root) {
            if (Test-LioReparsePoint $root) { $res.Problem = "the folder $root is a link to another location"; return $res }
            if (-not (Test-Path -LiteralPath $root -PathType Container)) { $res.Problem = "$root is a file, not a folder"; return $res }
        } else { New-Item -ItemType Directory -Path $root | Out-Null }
        $items = @(Get-ChildItem -LiteralPath $root -Force -ErrorAction Stop)
        # Before anything is changed: a link is refused (icacls would change what it points to), and every file a standard
        # account owns or can change is remembered now, because protecting the folder makes such a file look trusted.
        $suspect = @()
        foreach ($i in $items) {
            if (Test-LioReparsePoint $i.FullName) { $res.Problem = "$($i.Name) in the backup folder is a link to another location"; return $res }
            $why = Get-LioUntrustedReason (Get-LioAclInfo $i.FullName)
            if ($why -and -not $i.PSIsContainer) { $suspect += [ordered]@{ Name = $i.Name; Sha256 = (Get-LioFileHashText $i.FullName); Why = $why; Found = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } }
        }
        if (Test-LioAdmin) {
            $steps = @(, @($root, '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX', '/Q'))
            if ($items.Count) { $steps += , @((Join-Path $root '*'), '/reset', '/T', '/C', '/Q') }
            $steps += , @($root, '/setowner', '*S-1-5-32-544', '/T', '/C', '/Q')
            foreach ($st in $steps) {
                $r = Invoke-LioNativeChecked 'icacls.exe' $st
                if ($r.ExitCode -ne 0) { $res.Problem = "Windows could not set the folder permissions (icacls $($st[1]) ended with code $($r.ExitCode): $(@($r.Output) | Select-Object -First 1))"; return $res }
            }
        }
        $t = Test-LioFolderProtected
        if (-not $t.Ok) { $res.Problem = $t.Problem; return $res }
        # The list is read only once the folder is protected, and only ever grows
        $listPath = Join-Path $root $script:UntrustedListName
        $list = @()
        if (Test-Path -LiteralPath $listPath) {
            try { $list = @(Get-Content -LiteralPath $listPath -Raw | ConvertFrom-Json) } catch { $res.Problem = "the list of untrusted backup files ($script:UntrustedListName) could not be read ($($_.Exception.Message))"; return $res }
        }
        $new = @($suspect | Where-Object { $s = $_; -not @($list | Where-Object { [string]$_.Name -eq $s.Name -and [string]$_.Sha256 -eq $s.Sha256 }).Count })
        if ($new.Count) {
            $all = @($list) + $new
            $tmp = "$listPath.tmp"
            [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject @($all) -Depth 3), (New-Object Text.UTF8Encoding($false)))
            Move-Item -LiteralPath $tmp -Destination $listPath -Force
            $list = $all
        }
        foreach ($e in @($list)) {
            $p = Join-Path $root ([IO.Path]::GetFileName([string]$e.Name))
            if ((Test-Path -LiteralPath $p -PathType Leaf) -and (Get-LioFileHashText $p) -eq [string]$e.Sha256) { $res.Untrusted += [IO.Path]::GetFileName([string]$e.Name) }
        }
        $res.Ok = $true; $res.State = 'Ok'
    } catch { $res.Problem = "the backup folder could not be checked ($($_.Exception.Message))" }
    return $res
}
function Initialize-LioContext {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    $sid = $me.User.Value; $name = $me.Name
    try {
        # The desktop (explorer.exe) in OUR session belongs to the person sitting at the PC.
        # When a standard user types an admin password, this app runs as the admin but in
        # the player's session - so their explorer.exe tells us whose settings to change.
        $session = (Get-Process -Id $PID).SessionId
        $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Select-Object -First 1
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
    $script:Ctx.Build = 0
    try { $script:Ctx.Build = [int](Get-CimInstance Win32_OperatingSystem).BuildNumber } catch { }
    # One backup per Windows account, so two players on one PC never mix up their originals. It is read by
    # Open-LioSession, after this account's lock is taken and the folder is protected and checked.
    $script:BackupFile = Join-Path $script:LioRoot "backup-$sid.json"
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
#
#  The backup is the only record of the user's original settings, so it is handled strictly:
#   - Read-LioBackup sets $script:BackupState to Missing, Ok or Unreadable.
#   - Unreadable (damaged, cut off, too large, wrong checksum, locked, unknown format, invalid entry)
#     stops every Apply, Undo, registry write and save. The file is never deleted, overwritten,
#     moved or cleaned up; an identical copy is kept next to it for support.
#   - A missing backup with leftovers next to it (<backup>.bak, <backup>.tmp or a support copy) is
#     treated the same way: it is not a first run, and every file is left as it is.
#   - Saving writes a temporary file, reads it back and checks it, then swaps it in with
#     File.Replace, which keeps the previous version as <backup>.bak.
#   - Before an existing <backup>.bak is replaced it is checked. If it does not read correctly, an
#     exact support copy is kept first (and the log says so); if no copy can be kept, the save is
#     refused and nothing is changed.
#   - There is no automatic or offered recovery: restoring from .bak or a support copy is a manual
#     support task, so no code path ever replaces the main backup with another version.
#   - File format 2: {"_format":2,"sha256":"<hash of entries>","entries":"<entries as JSON text>"}.
#     The checksum catches damage, not deliberate edits; the folder permissions (Initialize-LioFolder,
#     checked again before every save) are what stop other accounts from editing it.
#   - Nothing is saved, applied or undone unless this copy holds the account's lock (see Open-LioSession), and every
#     save first checks that the file on disk is still exactly the one this copy read (compare-and-swap on SHA-256).
# =====================================================================
$script:BackupFormat = 2
$script:BackupMaxBytes = 1MB
$script:BackupState = 'NotLoaded'   # NotLoaded | Missing | Ok | Unreadable | Untrusted | Unprotected | ChangedOnDisk | Locked
$script:BackupHash = $null          # SHA-256 of the file as this copy last read or wrote it ('<none>' = no file)
$script:BackupProblem = $null
$script:BackupCopy = $null          # support copy of an unreadable backup
$script:BackupLegacy = $false       # read from the format written by version 2.1.0 and earlier
$script:BackupNotes = @()           # things the user or support should know, e.g. a damaged .bak that was copied

function Get-LioTextHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') })) } finally { $sha.Dispose() }
}
# True only for a JSON object (not a string, number or list that PowerShell happens to wrap)
function Test-LioJsonObject($x) { return ($null -ne $x -and $x.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) }
function Get-LioFileHashText($Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

# Reads and checks one backup file without changing anything. Returns State, Entries, Problem, Legacy.
#  -StructureOnly skips the per-entry Undo safety check (used to check a freshly written temporary file).
function Read-LioBackupFile($Path, [switch]$StructureOnly) {
    $r = @{ State = 'Missing'; Entries = @{}; Problem = $null; Legacy = $false }
    if (Test-Path -LiteralPath $Path -PathType Container) { $r.State = 'Unreadable'; $r.Problem = 'a folder is where the backup file should be'; return $r }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $r }
    $r.State = 'Unreadable'
    try {
        $len = (Get-Item -LiteralPath $Path -Force).Length
        if ($len -eq 0) { $r.Problem = 'the file is empty'; return $r }
        if ($len -gt $script:BackupMaxBytes) { $r.Problem = "the file is larger than $([int]($script:BackupMaxBytes / 1KB)) KB"; return $r }
        $bytes = [IO.File]::ReadAllBytes($Path)
        $text = (New-Object Text.UTF8Encoding($false, $true)).GetString($bytes)   # throws on invalid text
        if ($text.Length -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
        $doc = $text | ConvertFrom-Json
        if (-not (Test-LioJsonObject $doc)) { $r.Problem = 'the file does not contain a backup'; return $r }
        $names = @($doc.PSObject.Properties.Name)
        if ($names -contains '_format') {
            if ([string]$doc._format -ne [string]$script:BackupFormat) { $r.Problem = "unknown backup format '$($doc._format)'"; return $r }
            if ($doc.entries -isnot [string] -or $doc.sha256 -isnot [string]) { $r.Problem = 'the backup is missing its checksum or entries'; return $r }
            if ((Get-LioTextHash $doc.entries) -ne $doc.sha256.ToLowerInvariant()) { $r.Problem = 'the checksum does not match (the file was damaged or changed)'; return $r }
            $entries = $doc.entries | ConvertFrom-Json
        } else {
            $entries = $doc; $r.Legacy = $true
        }
        if (-not (Test-LioJsonObject $entries)) { $r.Problem = 'the backup entries are not readable'; return $r }
        $catalog = @{}; foreach ($t in Get-LioCatalog) { $catalog[$t.Id] = $t }
        foreach ($p in $entries.PSObject.Properties) {
            if ($p.Name -eq '_createdKeys') {
                if (@($p.Value | Where-Object { $_ -isnot [string] }).Count) { $r.Problem = 'the list of created registry folders is not valid'; return $r }
            } elseif (-not (Test-LioJsonObject $p.Value) -or [string]::IsNullOrWhiteSpace([string]$p.Value.Type)) {
                $r.Problem = "the saved entry '$($p.Name)' is not valid"; return $r
            } elseif ($script:StoreName -eq 'Machine' -and -not (Test-LioOwnerList $p.Value)) {
                # Checked on every read, including the read-back of a freshly written temporary file (-StructureOnly): if the
                # JSON writer ever turned a one-owner list into a plain string, the save fails before the real file is
                # replaced, instead of leaving a shared backup that would not read back
                $r.Problem = "the shared entry '$($p.Name)' has no valid list of Windows accounts"; return $r
            } elseif ($r.Legacy -and -not $StructureOnly) {
                # Old files have no checksum: check every entry the way Undo would before trusting the file
                if (-not $catalog.ContainsKey($p.Name)) { $r.Problem = "the backup contains an unknown change '$($p.Name)'"; return $r }
                $why = Test-LioSafeUndo $catalog[$p.Name] $p.Value
                if ($why) { $r.Problem = "the saved entry '$($p.Name)' failed the safety check ($why)"; return $r }
            }
            $r.Entries[$p.Name] = $p.Value
        }
        $r.State = 'Ok'
    } catch {
        $r.State = 'Unreadable'; $r.Problem = "the file could not be read ($($_.Exception.Message))"
    }
    return $r
}

# Keeps a byte-for-byte copy of an unreadable backup file (the main backup by default, or its .bak) for
# support, named <backup>.unreadable-[<Kind>]<time>.json. Never moves or changes the original; never
# overwrites a file. Returns the copy's path, or $null if no exact copy could be kept.
function Save-LioBackupSupportCopy([string]$Source = $script:BackupFile, [string]$Kind = '') {
    try {
        if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { return $null }
        $want = Get-LioFileHashText $Source
        $dir = [IO.Path]::GetDirectoryName($script:BackupFile); $stem = [IO.Path]::GetFileNameWithoutExtension($script:BackupFile)
        foreach ($c in @(Get-ChildItem -LiteralPath $dir -Filter "$stem.unreadable-*.json" -File -ErrorAction SilentlyContinue)) {
            if ((Get-LioFileHashText $c.FullName) -eq $want) { return $c.FullName }   # already kept (app opened again)
        }
        $copy = Join-Path $dir ("{0}.unreadable-{1}{2}.json" -f $stem, $Kind, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        for ($i = 2; Test-Path -LiteralPath $copy; $i++) { $copy = Join-Path $dir ("{0}.unreadable-{1}{2}-{3}.json" -f $stem, $Kind, (Get-Date -Format 'yyyyMMdd-HHmmss'), $i) }
        [IO.File]::Copy($Source, $copy, $false)
        if ((Get-LioFileHashText $copy) -ne $want) { return $null }
        return $copy
    } catch { return $null }   # e.g. the file is locked: the original is still left exactly as it is
}

# Files that mean a backup existed before: the previous version, an interrupted save, or a support copy
function Get-LioBackupLeftovers {
    $dir = [IO.Path]::GetDirectoryName($script:BackupFile); $stem = [IO.Path]::GetFileNameWithoutExtension($script:BackupFile)
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    $names = @("$([IO.Path]::GetFileName($script:BackupFile)).bak", "$([IO.Path]::GetFileName($script:BackupFile)).tmp")
    return @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -in $names -or $_.Name -like "$stem.unreadable-*" } | ForEach-Object Name)
}

# Reads the backup the backup functions currently point at (this account's, or the shared machine one inside Use-LioStore)
function Read-LioBackupStore {
    $script:Backup = @{}; $script:BackupProblem = $null; $script:BackupCopy = $null; $script:BackupLegacy = $false; $script:BackupHash = $null
    $leaf = [IO.Path]::GetFileName($script:BackupFile)
    $listed = @(@("$leaf", "$leaf.bak", "$leaf.tmp") | Where-Object { $_ -in @($script:LioUntrusted) })
    if ($listed.Count) {
        $script:BackupState = 'Untrusted'
        $script:BackupProblem = "$($listed -join ', ') was created or could be changed by a standard (non-administrator) Windows account before the backup folder was protected, so it was not read"
        return
    }
    if (Test-LioReparsePoint $script:BackupFile) { $script:BackupState = 'Unprotected'; $script:BackupProblem = 'the backup file is a link to another location, so it was not read'; return }
    $r = Read-LioBackupFile $script:BackupFile
    if ($r.State -eq 'Missing') {
        # Not a first run if earlier backup files are still there: block until support has looked at them
        $left = @(Get-LioBackupLeftovers)
        if ($left.Count) { $r.State = 'Unreadable'; $r.Problem = "the backup file is missing, but earlier backup files are still there ($($left -join ', '))" }
    }
    $script:BackupState = $r.State
    if ($r.State -eq 'Ok') { $script:Backup = $r.Entries; $script:BackupLegacy = $r.Legacy; $script:BackupHash = Get-LioFileHashText $script:BackupFile }
    elseif ($r.State -eq 'Missing') { $script:BackupHash = '<none>' }
    elseif ($r.State -eq 'Unreadable') {
        $script:BackupProblem = $r.Problem
        if (Test-Path -LiteralPath $script:BackupFile -PathType Leaf) { $script:BackupCopy = Save-LioBackupSupportCopy }
    }
}
# This account's backup, and (unless -SkipMachine) the shared backup of settings that belong to the whole PC
function Read-LioBackup([switch]$SkipMachine) {
    Use-LioStore 'Account' { Read-LioBackupStore }
    if (-not $SkipMachine) { Use-LioStore 'Machine' { Read-LioBackupStore } }
}

# =====================================================================
#  One copy per Windows account, and settings shared by every account on the PC
#  - Open-LioSession takes a named lock for this account (Global\VoidGamingTweaks-Backup-<SID>) and keeps it until the
#    app closes, so a second copy for the same account is refused instead of overwriting the first copy's records.
#    Nothing is saved, applied or undone without it. A lock belongs to the thread that took it and is only released
#    there; if a copy crashes, Windows frees the lock and the next copy reads whatever was saved.
#  - Settings that belong to the whole PC (MachineIds) are kept in backup-machine.json, one record per setting, with
#    the list of Windows accounts that rely on it ("Owners"). The first account to change a setting records the TRUE
#    original; later accounts are only added to the list - they never record a value another account set as their
#    "original". Undo by one account removes it from the list and leaves the setting as it is (result 'Shared'); the
#    last account's Undo restores the true original. Accounts that no longer exist in Windows are taken off the list.
#    Undo with -ForAllAccounts (only after the user confirms) restores the original at once for everyone.
#    The shared file is only read and written while holding Global\VoidGamingTweaks-Machine, and is read again under
#    that lock before every change, so changes made by other accounts in between are never lost.
# =====================================================================
$script:MachineIds = @('power-plan', 'gpu-scheduling', 'usb-suspend', 'nic-power', 'delivery-optimization', 'network-throttling', 'dns-cloudflare')
$script:MachineLockName = 'Global\VoidGamingTweaks-Machine'
$script:MachineLockWait = 10
$script:Locks = @{}
$script:StoreName = 'Account'
$script:Stores = @{}
function Get-LioMachineFile { return (Join-Path $script:LioRoot 'backup-machine.json') }
function New-LioStoreRecord([string]$File) { return @{ Backup = @{}; BackupFile = $File; BackupState = 'NotLoaded'; BackupProblem = $null; BackupCopy = $null; BackupLegacy = $false; BackupHash = $null } }
function Get-LioStoreSnapshot { return @{ Backup = $script:Backup; BackupFile = $script:BackupFile; BackupState = $script:BackupState; BackupProblem = $script:BackupProblem; BackupCopy = $script:BackupCopy; BackupLegacy = $script:BackupLegacy; BackupHash = $script:BackupHash } }
function Set-LioStoreSnapshot($x) { $script:Backup = $x.Backup; $script:BackupFile = $x.BackupFile; $script:BackupState = $x.BackupState; $script:BackupProblem = $x.BackupProblem; $script:BackupCopy = $x.BackupCopy; $script:BackupLegacy = $x.BackupLegacy; $script:BackupHash = $x.BackupHash }
function Reset-LioStores {
    if ($script:StoreName -ne 'Account') { Set-LioStoreSnapshot $script:Stores['Account'] }
    $script:StoreName = 'Account'
    $script:Backup = @{}; $script:BackupState = 'NotLoaded'; $script:BackupProblem = $null; $script:BackupCopy = $null; $script:BackupLegacy = $false; $script:BackupHash = $null
    $script:Stores = @{ Machine = (New-LioStoreRecord (Get-LioMachineFile)) }
    $script:LioUntrusted = @(); $script:FolderProblem = $null
}
# Runs $Body with every backup function pointed at this account's backup or at the shared machine backup
function Use-LioStore([ValidateSet('Account', 'Machine')][string]$Name, [scriptblock]$Body) {
    if ($script:StoreName -eq $Name) { return (& $Body) }
    if (-not $script:Stores.ContainsKey($Name)) { $script:Stores[$Name] = New-LioStoreRecord (Get-LioMachineFile) }
    $prev = $script:StoreName
    $script:Stores[$prev] = Get-LioStoreSnapshot
    Set-LioStoreSnapshot $script:Stores[$Name]; $script:StoreName = $Name
    try { return (& $Body) }
    finally {
        $script:Stores[$Name] = Get-LioStoreSnapshot
        Set-LioStoreSnapshot $script:Stores[$prev]; $script:StoreName = $prev
    }
}
function Get-LioStoreState([string]$Name) {
    if ($script:StoreName -eq $Name) { return $script:BackupState }
    if ($script:Stores.ContainsKey($Name)) { return $script:Stores[$Name].BackupState }
    return 'NotLoaded'
}
function Get-LioStoreValue([string]$Name, [string]$Field) {
    if ($script:StoreName -eq $Name) { return (Get-LioStoreSnapshot)[$Field] }
    if ($script:Stores.ContainsKey($Name)) { return $script:Stores[$Name][$Field] }
    return $null
}

# ---- named locks (System.Threading.Mutex) ----
function Get-LioThreadId { return [Threading.Thread]::CurrentThread.ManagedThreadId }
function Enter-LioLock([string]$Name, [int]$WaitSeconds = 0) {
    $l = $script:Locks[$Name]
    if ($l) { if ($l.ThreadId -ne (Get-LioThreadId)) { return $false }; $l.Count++; return $true }
    $m = $null
    try { $m = New-Object System.Threading.Mutex($false, $Name) } catch { return $false }   # e.g. another program made it and Windows does not let this app open it
    $got = $false
    try { $got = $m.WaitOne([TimeSpan]::FromSeconds([math]::Max(0, $WaitSeconds))) }
    catch [System.Threading.AbandonedMutexException] { $got = $true }   # the copy that held it ended without releasing it (a crash): it is ours now
    catch { $got = $false }
    if (-not $got) { $m.Dispose(); return $false }
    $script:Locks[$Name] = @{ Name = $Name; Mutex = $m; ThreadId = (Get-LioThreadId); Count = 1 }
    return $true
}
function Assert-LioLockThread($l) {
    if ($l.ThreadId -ne (Get-LioThreadId)) { throw "The lock $($l.Name) was taken on thread $($l.ThreadId) and can only be released on that thread (this is thread $(Get-LioThreadId)), so it was kept." }
}
function Exit-LioLock([string]$Name, [switch]$All) {
    $l = $script:Locks[$Name]; if (-not $l) { return }
    Assert-LioLockThread $l
    if ($All) { $l.Count = 0 } else { $l.Count-- }
    if ($l.Count -gt 0) { return }
    try { $l.Mutex.ReleaseMutex() } finally { $l.Mutex.Dispose(); [void]$script:Locks.Remove($Name) }
}
function Get-LioBackupLockName { return "Global\VoidGamingTweaks-Backup-$($script:Ctx.Sid)" }
function Enter-LioBackupLock([int]$WaitSeconds = 0) { if (-not $script:Ctx.Sid) { return $false }; return (Enter-LioLock (Get-LioBackupLockName) $WaitSeconds) }
function Test-LioLockHeld([string]$Name) { $l = $script:Locks[$Name]; return [bool]($l -and $l.ThreadId -eq (Get-LioThreadId)) }
function Test-LioBackupLockHeld { return (Test-LioLockHeld (Get-LioBackupLockName)) }
function Enter-LioMachineLock([int]$WaitSeconds = $script:MachineLockWait) { return (Enter-LioLock $script:MachineLockName $WaitSeconds) }
function Exit-LioMachineLock { Exit-LioLock $script:MachineLockName }
function Test-LioMachineLockHeld { return (Test-LioLockHeld $script:MachineLockName) }

# Opens this account's backups for this window: takes the account's lock, protects and checks the folder, reads the
# account backup and (under the shared lock) the shared machine backup, and moves shared settings that older versions
# kept in the account's own file into the shared file. Returns @{ Ok; State; Problem }. The lock is kept until
# Close-LioSession, which must run on the same thread (the window's thread in the app).
function Open-LioSession([int]$WaitSeconds = 0) {
    Reset-LioStores
    $script:BackupFile = Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json"
    $script:Stores['Machine'] = New-LioStoreRecord (Get-LioMachineFile)
    if (-not (Enter-LioBackupLock $WaitSeconds)) {
        $script:BackupState = 'Locked'; $script:BackupProblem = 'Void Gaming Tweaks is already open for this Windows account (or another program is holding its lock)'
        return @{ Ok = $false; State = 'Locked'; Problem = $script:BackupProblem }
    }
    $f = Initialize-LioFolder
    if (-not $f.Ok) { $script:BackupState = $f.State; $script:BackupProblem = $f.Problem; return @{ Ok = $false; State = $f.State; Problem = $f.Problem } }
    $script:LioUntrusted = @($f.Untrusted)
    $script:SessionNotes = @()
    $haveMachine = Enter-LioMachineLock
    try {
        Read-LioBackup -SkipMachine:(-not $haveMachine)
        if (-not $haveMachine) { $script:SessionNotes += 'Another Windows account was changing shared settings, so the shared backup will be read when it is needed.' }
        elseif ((Get-LioStoreState 'Account') -in @('Ok', 'Missing') -and (Get-LioStoreState 'Machine') -in @('Ok', 'Missing')) {
            $m = Move-LioSharedEntries; if ($m) { $script:SessionNotes += $m }
        }
    } finally { if ($haveMachine) { Exit-LioMachineLock } }
    $a = Get-LioStoreState 'Account'; $ms = Get-LioStoreState 'Machine'
    if ($a -notin @('Ok', 'Missing')) { return @{ Ok = $false; State = $a; Problem = $script:BackupProblem } }
    if ($ms -notin @('Ok', 'Missing', 'NotLoaded')) { return @{ Ok = $false; State = $ms; Problem = (Get-LioStoreValue 'Machine' 'BackupProblem') } }
    return @{ Ok = $true; State = $a; Problem = $null }
}
# Releases this window's locks. Refuses (and releases nothing) when called from a different thread than the one that took them.
function Close-LioSession {
    foreach ($l in @($script:Locks.Values)) { Assert-LioLockThread $l }
    foreach ($n in @($script:Locks.Keys)) { Exit-LioLock $n -All }
    if ($script:StoreName -ne 'Account') { Set-LioStoreSnapshot $script:Stores['Account']; $script:StoreName = 'Account' }
    $script:BackupState = 'NotLoaded'
    if ($script:Stores.ContainsKey('Machine')) { $script:Stores['Machine'].BackupState = 'NotLoaded' }
}

# Why changes are blocked right now ($null = not blocked)
function Get-LioBlockReason {
    if (-not (Test-LioBackupLockHeld)) { return 'NoLock' }
    if ($script:FolderProblem) { return 'Folder' }
    $a = Get-LioStoreState 'Account'; if ($a -notin @('Ok', 'Missing')) { return "Account:$a" }
    $m = Get-LioStoreState 'Machine'; if ($m -notin @('Ok', 'Missing', 'NotLoaded')) { return "Machine:$m" }
    return $null
}
function Test-LioBackupBlocked { return [bool](Get-LioBlockReason) }
function Get-LioBackupBlockedText {
    $why = Get-LioBlockReason
    if (-not $why) { return '' }
    if ($why -eq 'NoLock') {
        if ((Get-LioStoreState 'Account') -eq 'Locked') { return 'Void Gaming Tweaks is already open for this Windows account (or another program is holding its lock), so nothing was changed. Close the other Void Gaming Tweaks window and try again.' }
        return 'Void Gaming Tweaks is not open for this Windows account (its backup lock is not held), so nothing was changed.'
    }
    if ($why -eq 'Folder') { return "The Void Gaming Tweaks backup folder ($script:LioRoot) is no longer protected ($script:FolderProblem), so nothing was changed and no backup was saved. Close Void Gaming Tweaks and open it again; if this keeps happening, click Save report and send it to Void Gaming Tweaks support." }
    $store, $state = $why -split ':', 2
    $problem = Get-LioStoreValue $store 'BackupProblem'; $copy = Get-LioStoreValue $store 'BackupCopy'
    $what = if ($store -eq 'Machine') { 'the file that holds the original values of settings shared by every Windows account on this PC' } else { 'the file that holds your original Windows settings' }
    switch ($state) {
        'Unprotected' { return "Void Gaming Tweaks could not make sure that only administrators can change $what ($problem), so nothing was read or changed. Click Save report and send it to Void Gaming Tweaks support." }
        'Untrusted' { return "Void Gaming Tweaks did not use $what ($problem). Nothing was changed and the file was left exactly as it is. Click Save report and send it to Void Gaming Tweaks support." }
        'ChangedOnDisk' { return "$($what.Substring(0,1).ToUpper())$($what.Substring(1)) changed on disk after this window read it (another program or another copy changed it), so nothing more was changed or saved. Close Void Gaming Tweaks and open it again." }
        'NotLoaded' { return 'The backup was not loaded yet, so nothing was changed.' }
    }
    $t = "Void Gaming Tweaks could not read $what ($problem), so nothing was changed and the file was left exactly as it is."
    if ($copy) { $t += " A copy was kept at $copy." }
    return $t + ' Click Save report and send it to Void Gaming Tweaks support.'
}
# Called by every registry write and delete
function Assert-LioRegistryWritable { if (Test-LioBackupBlocked) { throw (Get-LioBackupBlockedText) } }
# The file on disk is not the one this copy read or last wrote
function Test-LioBackupFileChanged {
    if ($null -eq $script:BackupHash) { return $false }
    $now = if (Test-Path -LiteralPath $script:BackupFile -PathType Leaf) { Get-LioFileHashText $script:BackupFile } else { '<none>' }
    return ($now -ne $script:BackupHash)
}
function Set-LioChangedOnDisk {
    $script:BackupState = 'ChangedOnDisk'; $script:BackupProblem = 'the file changed on disk after this window read it'
}
# Called before every save
function Assert-LioBackupWritable {
    if (-not (Test-LioBackupLockHeld)) { throw 'Void Gaming Tweaks is not open for this Windows account (its backup lock is not held), so nothing was saved.' }
    if ($script:StoreName -eq 'Machine' -and -not (Test-LioMachineLockHeld)) { throw 'The lock for settings shared by every Windows account is not held, so the shared backup was not saved.' }
    if (Test-LioBackupBlocked) { throw (Get-LioBackupBlockedText) }
    if ($script:BackupState -notin @('Ok', 'Missing')) { throw 'The backup was not loaded yet, so it was not saved.' }
    $p = Test-LioFolderProtected
    if (-not $p.Ok) { $script:FolderProblem = $p.Problem; throw "The backup folder is no longer protected ($($p.Problem)), so nothing was saved." }
    if (Test-LioBackupFileChanged) { Set-LioChangedOnDisk; throw 'The backup file changed on disk after this window read it (another program or another copy changed it), so it was not saved. Close Void Gaming Tweaks and open it again.' }
}

function Save-LioBackup {
    Assert-LioBackupWritable
    if (-not (Test-Path -LiteralPath $script:LioRoot)) { New-Item -ItemType Directory -Path $script:LioRoot -Force | Out-Null }
    $entries = ConvertTo-Json -InputObject $script:Backup -Depth 8 -Compress
    $doc = [ordered]@{ _format = $script:BackupFormat; sha256 = (Get-LioTextHash $entries); entries = $entries; saved = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $text = ConvertTo-Json -InputObject $doc -Depth 2 -Compress
    $tmp = "$($script:BackupFile).tmp"
    $bak = "$($script:BackupFile).bak"
    # The previous version is about to be replaced: check it first, and never overwrite a damaged one
    # without an exact copy. Done before anything is written, so a refusal changes nothing.
    if (Test-Path -LiteralPath $bak) {
        $bakCheck = Read-LioBackupFile $bak
        if ($bakCheck.State -ne 'Ok') {
            $bakCopy = Save-LioBackupSupportCopy $bak 'bak-'
            if (-not $bakCopy) { throw "Could not save the backup of your original settings: the previous version ($([IO.Path]::GetFileName($bak))) could not be read ($($bakCheck.Problem)) and an exact copy of it could not be kept, so nothing was changed." }
            $note = "The previous backup version ($([IO.Path]::GetFileName($bak))) could not be read ($($bakCheck.Problem)); an exact copy was kept at $bakCopy before it was replaced."
            $script:BackupNotes += $note
            if (Get-Command Write-Log -CommandType Function -ErrorAction SilentlyContinue) { Write-Log $note }
        }
    }
    try {
        [IO.File]::WriteAllText($tmp, $text, (New-Object Text.UTF8Encoding($false)))
        $check = Read-LioBackupFile $tmp -StructureOnly
        if ($check.State -ne 'Ok') { throw "the new backup did not read back correctly ($($check.Problem))" }
        if (Test-Path -LiteralPath $script:BackupFile -PathType Leaf) { [IO.File]::Replace($tmp, $script:BackupFile, "$($script:BackupFile).bak") }
        else { [IO.File]::Move($tmp, $script:BackupFile) }
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw "Could not save the backup of your original settings: $($_.Exception.Message). The previous backup was kept unchanged."
    }
    $script:BackupState = 'Ok'; $script:BackupLegacy = $false
    $script:BackupHash = Get-LioFileHashText $script:BackupFile
}
function Get-LioBackupEntry($Id) { if ($script:Backup.ContainsKey($Id)) { return $script:Backup[$Id] } return $null }
function Set-LioBackupEntry($Id, $Data) {
    if ($script:Backup.ContainsKey($Id)) { return }
    if ($script:StoreName -eq 'Machine' -and $Data -is [hashtable]) { $Data = $Data.Clone(); $Data['Owners'] = @($script:Ctx.Sid) }   # the account that records the true original
    $script:Backup[$Id] = $Data
    try { Save-LioBackup } catch { $script:Backup.Remove($Id); throw }   # not saved = not kept, so the change is not made either
}
function Remove-LioBackupEntry($Id) {
    if (-not $script:Backup.ContainsKey($Id)) { return }
    $old = $script:Backup[$Id]; $script:Backup.Remove($Id)
    try { Save-LioBackup } catch { $script:Backup[$Id] = $old; throw }
}

# ---- shared machine settings: who relies on each record ----
function Test-LioMachineTweak($T) { return ([string]$T.Id -in $script:MachineIds) }
# A shared entry must have an Owners list (written with every entry): a real JSON array of SIDs. Owners:null, a missing
# Owners, a single string or anything else is not valid. An EMPTY array is an orphaned record (every account that relied
# on it was deleted from Windows): it stays readable, so it never blocks anyone; any account may undo it (restoring the
# true original), and the next account that applies it adopts it.
function Test-LioOwnerList($Entry) {
    if ($Entry -is [hashtable]) { if (-not $Entry.ContainsKey('Owners')) { return $false }; $v = $Entry['Owners'] }
    else { $prop = $Entry.PSObject.Properties['Owners']; if (-not $prop) { return $false }; $v = $prop.Value }
    if (-not (Test-LioJsonList $v)) { return $false }
    foreach ($x in $v) { if ($x -isnot [string] -or $x -notmatch '^S-1-[0-9]+(-[0-9]+)+$') { return $false } }
    return $true
}
# A JSON list as PowerShell hands it over: an array (or another IList - Windows PowerShell 5.1 and PowerShell 7 may use
# different list types), never $null, a string, a dictionary or an object
function Test-LioJsonList($v) {
    if ($null -eq $v -or $v -is [string] -or $v -is [System.Collections.IDictionary]) { return $false }
    return ($v -is [System.Collections.IList])
}
# Is this Windows account still on the PC? Returns 'Exists', 'Deleted' or 'Unknown'.
# 'Deleted' is returned only when deletion is established by a source that cannot be out of reach:
#   - the SID is a LOCAL account of this PC (its domain part is this PC's own account-domain SID), AND
#   - Windows' profile list was read and has no entry for it, AND
#   - this PC's own account database (SAM, via Get-LocalUser -SID) says no such user exists.
# A name lookup (SID -> name, LookupAccountSid / .NET Translate) is NOT used to decide deletion: it reports
# IdentityNotMappedException (STATUS_NONE_MAPPED / STATUS_SOME_NOT_MAPPED) not only for deleted accounts but also when a
# domain controller cannot be reached, so a domain account could look deleted while the PC is offline. Domain, Microsoft
# Entra ID (S-1-12-...) and other non-local accounts are therefore never 'Deleted' - they stay owners until they undo,
# or until the user chooses "restore for every account". Any error or unknown result is 'Unknown', which never prunes.
function Get-LioProfileListState([string]$Sid) {
    try {
        $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList')
        if (-not $k) { return 'Error' }
        try { $s = $k.OpenSubKey($Sid); if ($s) { $s.Close(); return 'Present' }; return 'Absent' } finally { $k.Close() }
    } catch { return 'Error' }
}
# This PC's own account-domain SID (the part every local account SID starts with), or $null when it cannot be
# established. Taken from the built-in Administrator account (RID 500): Windows always has it on every edition, even when
# it is disabled or renamed, and it cannot be deleted. As a cross-check, EVERY local account Windows lists must share the
# same account-domain SID; if anything is inconsistent or unreadable, $null is returned and no owner is ever pruned.
function Get-LioMachineSid {
    try {
        $all = @(Get-LocalUser -ErrorAction Stop)
        $admin = @($all | Where-Object { $_.SID -and [string]$_.SID.Value -match '^S-1-5-21-\d+-\d+-\d+-500$' })
        if ($admin.Count -ne 1) { return $null }
        $domain = [string]$admin[0].SID.AccountDomainSid.Value
        if ($domain -notmatch '^S-1-5-21-\d+-\d+-\d+$') { return $null }
        foreach ($u in $all) { if (-not $u.SID -or [string]$u.SID.AccountDomainSid.Value -ne $domain) { return $null } }
        return $domain
    } catch { return $null }
}
# Asks this PC's own account database (no network involved). 'Present', 'Absent' or 'Error'.
# 'Absent' only for the one answer that means "no such local user": Get-LocalUser's UserNotFoundException with the error
# ID UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand. Both must match. Anything else - access denied,
# the module missing (32-bit PowerShell), RPC or SAM errors, a different exception - is 'Error'. A user object whose SID
# is not the one asked for is 'Error' too.
function Get-LioLocalUserState([string]$Sid) {
    try {
        $u = @(Get-LocalUser -SID $Sid -ErrorAction Stop)
        if ($u.Count -eq 1 -and $u[0].SID -and [string]$u[0].SID.Value -eq $Sid) { return 'Present' }
        return 'Error'
    } catch {
        $e = $_.Exception
        if ($e -and $e.GetType().FullName -eq 'Microsoft.PowerShell.Commands.UserNotFoundException' -and
            [string]$_.FullyQualifiedErrorId -eq 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand') { return 'Absent' }
        return 'Error'
    }
}
function Get-LioAccountStatus([string]$Sid) {
    if ($Sid -notmatch '^S-1-[0-9]+(-[0-9]+)+$') { return 'Unknown' }
    $p = Get-LioProfileListState $Sid
    if ($p -eq 'Present') { return 'Exists' }
    if ($p -ne 'Absent') { return 'Unknown' }
    $machine = Get-LioMachineSid
    if (-not $machine -or $Sid -notmatch ('^' + [regex]::Escape($machine) + '-[0-9]+$')) { return 'Unknown' }   # not a local account of this PC
    $l = Get-LioLocalUserState $Sid
    if ($l -eq 'Present') { return 'Exists' }    # the account is still there (its profile was removed)
    if ($l -eq 'Absent') { return 'Deleted' }
    return 'Unknown'
}
function Get-LioEntryOwners($e) { return @(@($e.Owners) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
function Set-LioEntryOwners($e, $Owners) {
    $o = @($Owners)
    if ($e -is [hashtable]) { $e['Owners'] = $o } else { $e | Add-Member -NotePropertyName Owners -NotePropertyValue $o -Force }
}
# The following run with the machine backup selected (Use-LioStore 'Machine') and the shared lock held.
# Each saves at once; if the save fails, the record in memory is put back so it still matches the file.
function Update-LioEntryOwners($Id, [scriptblock]$Change) {
    $e = Get-LioBackupEntry $Id; if (-not $e) { return $false }
    $old = Get-LioEntryOwners $e
    $new = @(& $Change $old)
    if (($new -join ',') -eq ($old -join ',')) { return $false }
    if (-not $new.Count) { throw "Void Gaming Tweaks would have left the shared record '$Id' without any Windows account, so it was not changed." }   # never written: an empty list is only ever read, never made
    Set-LioEntryOwners $e $new
    try { Save-LioBackup } catch { Set-LioEntryOwners $e $old; throw }
    return $true
}
# Takes owners off a record only when Windows confirms their account was deleted. If that leaves nobody (an orphaned
# record), this account adopts it instead of saving an empty list: it is the account now acting on the record.
function Remove-LioGoneOwners($Id) {
    $me = $script:Ctx.Sid
    return (Update-LioEntryOwners $Id {
        param($o)
        $keep = @($o | Where-Object { $_ -eq $me -or (Get-LioAccountStatus $_) -ne 'Deleted' })
        if (-not $keep.Count) { $keep = @($me) }
        $keep
    })
}
function Add-LioSharedOwner($Id) { $me = $script:Ctx.Sid; return (Update-LioEntryOwners $Id { param($o) if ($o -contains $me) { $o } else { @($o) + $me } }) }
function Remove-LioSharedOwner($Id) { $me = $script:Ctx.Sid; return (Update-LioEntryOwners $Id { param($o) @($o | Where-Object { $_ -ne $me }) }) }
function ConvertTo-LioHashtable($e) {
    if ($e -is [hashtable]) { return $e.Clone() }
    $h = @{}; foreach ($p in $e.PSObject.Properties) { $h[$p.Name] = $p.Value }; return $h
}
# True when a saved registry 'original' is exactly the value the tweak sets - i.e. it recorded a change another
# account had already made, not the PC's real original
function Test-LioEntryIsTarget($T, $e) {
    if (-not $T -or $T.Custom -or [string]$e.Type -ne 'reg') { return $false }
    $vals = @($e.Values); if (-not $vals.Count) { return $false }
    foreach ($v in $vals) {
        $r = @($T.Reg | Where-Object { $_[0] -eq $v.Scope -and $_[1] -eq $v.Sub -and $_[2] -eq $v.Name })[0]
        if (-not $r -or -not $v.Existed -or -not (Test-LioValueEqual @{ Exists = $true; Value = $v.Value } $r[3] $r[4])) { return $false }
    }
    return $true
}
# Versions before this one kept shared settings in each account's own file, so a second account could record the first
# account's change as its "original". Moves them into the shared file (account backup selected, shared lock held):
#  - no shared record yet: this account's record becomes it, with this account as owner;
#  - a shared record exists: this account is added as an owner; if the shared record's original is just the tweak's
#    own value and this account's is not, this account's (earlier, true) original replaces it.
# The shared file is saved first, then the account file; if the second save fails both hold the record, which is
# harmless: Undo of shared settings only reads the shared file, and the move is repeated next time.
function Move-LioSharedEntries {
    $ids = @($script:MachineIds | Where-Object { $script:Backup.ContainsKey($_) })
    $hk = @(@($script:Backup['_createdKeys']) | Where-Object { [string]$_ -like 'Registry::HKEY_LOCAL_MACHINE\*' })
    if (-not $ids.Count -and -not $hk.Count) { return $null }
    $cat = @{}; foreach ($c in Get-LioCatalog) { $cat[$c.Id] = $c }
    $legacy = @{}; foreach ($id in $ids) { $legacy[$id] = $script:Backup[$id] }
    $sid = $script:Ctx.Sid
    try {
        Use-LioStore 'Machine' {
            foreach ($id in $legacy.Keys) {
                $mine = $legacy[$id]; $cur = Get-LioBackupEntry $id
                if (-not $cur) { $h = ConvertTo-LioHashtable $mine; $h['Owners'] = @($sid); $script:Backup[$id] = $h }
                else {
                    $owners = @(Get-LioEntryOwners $cur)
                    if ($owners -notcontains $sid) { $owners += $sid }
                    if ((Test-LioEntryIsTarget $cat[$id] $cur) -and -not (Test-LioEntryIsTarget $cat[$id] $mine)) { $h = ConvertTo-LioHashtable $mine; $h['Owners'] = $owners; $script:Backup[$id] = $h }
                    else { Set-LioEntryOwners $cur $owners }
                }
            }
            if ($hk.Count) { $list = @(@($script:Backup['_createdKeys']) | Where-Object { $_ }); $script:Backup['_createdKeys'] = @($list) + @($hk | Where-Object { $list -notcontains $_ }) }
            Save-LioBackup
        }
    } catch {
        Use-LioStore 'Machine' { Read-LioBackupStore }   # memory matches the file again
        return "Shared settings recorded by an older version could not be moved to the shared backup ($($_.Exception.Message)); they were left where they are."
    }
    $oldBackup = $script:Backup.Clone()
    foreach ($id in $ids) { [void]$script:Backup.Remove($id) }
    if ($hk.Count) { $rest = @(@($script:Backup['_createdKeys']) | Where-Object { $_ -and $hk -notcontains $_ }); if ($rest.Count) { $script:Backup['_createdKeys'] = $rest } else { [void]$script:Backup.Remove('_createdKeys') } }
    try { Save-LioBackup } catch { $script:Backup = $oldBackup; return "Shared settings were copied to the shared backup, but this account's backup could not be updated ($($_.Exception.Message)); both keep the record, which is safe." }
    return "Moved $($ids.Count) shared setting record(s) from this account's backup to the shared backup."
}
# Is there anything this account can undo for this tweak? (a shared record counts only if this account relies on it)
function Test-LioHasUndoRecord($t) {
    if (-not (Test-LioMachineTweak $t)) { return [bool](Get-LioBackupEntry $t.Id) }
    $e = Use-LioStore 'Machine' { Get-LioBackupEntry $t.Id }
    if (-not $e) { return $false }
    $o = @(Get-LioEntryOwners $e)
    return (-not $o.Count -or $o -contains $script:Ctx.Sid)
}
# Reads the shared backup again under the shared lock, so changes other accounts made since are never overwritten.
# Returns @{ Ok; Problem }. On Ok the caller must call Exit-LioMachineLock.
function Open-LioMachineStore {
    if (-not (Enter-LioMachineLock)) { return @{ Ok = $false; Problem = 'Another Windows account is changing settings shared by the whole PC right now, so shared settings were not changed. Try again in a moment.' } }
    Use-LioStore 'Machine' { Read-LioBackupStore }
    if ((Get-LioStoreState 'Machine') -notin @('Ok', 'Missing')) { Exit-LioMachineLock; return @{ Ok = $false; Problem = (Get-LioBackupBlockedText) } }
    # Shared records an older version kept in this account's file (not moved at start because the shared lock was busy)
    # are moved now, before anything reads or records a shared setting: otherwise a new record could take an earlier
    # change as the original, and the true original would be left behind in the account's file
    $legacy = Use-LioStore 'Account' { @($script:MachineIds | Where-Object { $script:Backup.ContainsKey($_) }) }
    if ($legacy.Count) {
        $m = Use-LioStore 'Account' { Move-LioSharedEntries }
        $still = Use-LioStore 'Account' { @($script:MachineIds | Where-Object { $script:Backup.ContainsKey($_) }) }
        $inShared = Use-LioStore 'Machine' { @($still | Where-Object { -not $script:Backup.ContainsKey($_) }) }
        if ($inShared.Count) { Exit-LioMachineLock; return @{ Ok = $false; Problem = "Shared settings recorded by an older version could not be moved to the shared backup ($m), so shared settings were not changed. Nothing was changed." } }
    }
    return @{ Ok = $true; Problem = $null }
}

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
    $bad = @()
    foreach ($v in @($Entry.Values)) {
        # Only values that belong to this tweak, with ordinary value types, are ever written back
        $known = @($T.Reg | Where-Object { $_[0] -eq $v.Scope -and $_[1] -eq $v.Sub -and $_[2] -eq $v.Name }).Count -gt 0
        if (-not $known -or ($v.Existed -and $v.Kind -notin @('DWord', 'String', 'ExpandString', 'QWord'))) { $bad += "ignored an unexpected backup entry ($($v.Sub)\$($v.Name))"; continue }
        $path = Resolve-LioRegPath $v.Scope $v.Sub
        try {
            if ($v.Existed) {
                $val = $v.Value
                if ($v.Kind -eq 'DWord') { $val = [int64]$val; if ($val -gt [int32]::MaxValue) { $val = [int32]($val - 4294967296) } }
                Set-LioReg $path $v.Name $v.Kind $val
                if (-not (Test-LioValueEqual (Get-LioReg $path $v.Name) $v.Kind $val)) { $bad += "$($v.Name) did not go back" }
            } else {
                Remove-LioReg $path $v.Name
                if ((Get-LioReg $path $v.Name).Exists) { $bad += "$($v.Name) could not be removed" }
            }
        } catch { $bad += "$($v.Name): $($_.Exception.Message)" }
    }
    if ($bad.Count) { return @{ Ok = $false; Detail = 'Could not restore: ' + ($bad -join '; ') } }
    return @{ Ok = $true; Detail = 'Original values restored (checked).' }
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
function Get-LioPlanIds { return @([regex]::Matches(((Invoke-Powercfg /list) -join ' '), $script:GuidRx) | ForEach-Object { $_.Value.ToLower() }) }
$script:BuiltInPlans = @('381b4222-f694-41f0-9685-ff5bb260df2e', 'a1841308-3541-4fab-bc81-f71556f20b4a', $script:PlanHigh, $script:PlanUltimate)
function New-LioRandomGuid { return [guid]::NewGuid().ToString() }
# A fresh ID for the plan Lio is about to create: never one that exists on this PC or a Windows built-in plan
function New-LioPlanGuid($Existing) {
    for ($i = 0; $i -lt 10; $i++) {
        $g = ([string](New-LioRandomGuid)).ToLower()
        if ($g -match $script:GuidOnly -and $g -notin @($Existing) -and $g -notin $script:BuiltInPlans) { return $g }
    }
    return $null
}
# The only way Lio removes a plan outside Undo. Removes the plan with exactly this ID, and only if it is a valid ID,
# not a Windows built-in plan, absent from the list taken before this run, present now, and not the active plan.
# Never by name. Returns Gone (no plan with this ID remains) and Keep (true when the plan must never be removed).
function Remove-LioNewPlan($Id, $PlansBefore) {
    $id = ([string]$Id).ToLower()
    if ($id -notmatch $script:GuidOnly) { return @{ Gone = $false; Keep = $true; Reason = 'it is not a valid plan ID' } }
    if ($id -in $script:BuiltInPlans) { return @{ Gone = $false; Keep = $true; Reason = 'it is a Windows built-in plan' } }
    if ($id -in @($PlansBefore)) { return @{ Gone = $false; Keep = $true; Reason = 'it existed before Void Gaming Tweaks ran' } }
    if (-not (Test-LioPlanExists $id)) { return @{ Gone = $true; Keep = $false; Reason = 'no plan with this ID exists' } }
    if ($id -eq (Get-LioActivePlan)) { return @{ Gone = $false; Keep = $false; Reason = 'it is the active plan' } }
    [void](Invoke-Powercfg /delete $id)
    if (Test-LioPlanExists $id) { return @{ Gone = $false; Keep = $false; Reason = 'Windows did not remove it' } }
    return @{ Gone = $true; Keep = $false; Reason = 'removed' }
}
# Windows answered with an ID Lio did not ask for, so the backup does not know it: remove that plan only if it is new.
function Remove-LioUnrecordedPlan($Created, $PlansBefore, $Why) {
    $id = ([string]$Created).ToLower()
    if (-not (Test-LioPlanExists $id) -and $id -notin $script:BuiltInPlans -and $id -notin @($PlansBefore)) { return @{ Ok = $false; Detail = "$Why No plan with that ID is present, so nothing was removed. Nothing else was changed." } }
    $r = Remove-LioNewPlan $id $PlansBefore
    if ($r.Keep) { return @{ Ok = $false; Detail = "$Why That plan was left alone because $($r.Reason). Nothing else was changed." } }
    if ($r.Gone) { return @{ Ok = $false; Detail = "$Why The power plan Windows had just created was removed again. Nothing else was changed." } }
    return @{ Ok = $false; Detail = "$Why The power plan Windows created ($id) could not be removed automatically ($($r.Reason)). Remove the plan with that ID in Control Panel > Power Options. Nothing else was changed." }
}
function Set-LioPlanEntryCreated($b, $Value) { if ($b -is [hashtable]) { $b['Created'] = $Value } else { $b | Add-Member -NotePropertyName Created -NotePropertyValue $Value -Force } }
# Take back the ID recorded before creating the plan. Throws if that cannot be saved; the record in memory then still
# matches the file (it keeps the new ID).
function Undo-LioPlanRecord($b, $OldCreated, $NewId) {
    if ($b) {
        Set-LioPlanEntryCreated $b $OldCreated
        try { Save-LioBackup } catch { Set-LioPlanEntryCreated $b $NewId; throw }
    } else { Remove-LioBackupEntry 'power-plan' }
}
# Before Windows power mode is used instead of a plan: a plan record left by an earlier run whose plan does not exist
# (interrupted run, or a record that could not be taken back) is removed - but only if Undo of it would change nothing.
# If its previous plan still exists and is not the active one, Undo would switch the user back to it, so the record
# is real recovery data: it is kept and power mode is not changed. Returns the problem text, or $null to go ahead.
function Clear-LioStalePlanRecord {
    $e = Get-LioBackupEntry 'power-plan'
    if (-not $e) { return $null }
    if ($e.Type -ne 'plan') { return 'An earlier Void Gaming Tweaks power record is in the backup, so power mode was not changed. Run Undo, then Optimize again. Nothing was changed.' }
    if ($e.Created -and (Test-LioPlanExists $e.Created)) { return 'The Void Gaming Tweaks power plan from an earlier run still exists, so power mode was not changed. Run Undo, then Optimize again. Nothing was changed.' }
    $p = ([string]$e.Previous).ToLower()
    if ($p -match $script:GuidOnly -and $p -ne (Get-LioActivePlan) -and (Test-LioPlanExists $p)) {
        return "An earlier Void Gaming Tweaks record still holds the power plan you used before ($p), so power mode was not changed: the record is kept so Undo can switch you back to it. Run Undo, then Optimize again. Nothing was changed."
    }
    try { Remove-LioBackupEntry 'power-plan' } catch {   # the record is put back in memory and the file is unchanged
        return "An earlier Void Gaming Tweaks power-plan record could not be cleared from the backup ($($_.Exception.Message)), so power mode was not changed. It is kept. Nothing was changed."
    }
    return $null
}
# No usable plan came back under Lio's ID. Windows may still have created it despite reporting an error, so before
# the recorded ID is taken back, any plan under exactly that ID is removed (subject to Remove-LioNewPlan's checks).
# If it cannot be removed, the record stays so Undo can remove it later. Returns the problem text, or $null.
function Clear-LioPlanRecord($b, $OldCreated, $NewId, $PlansBefore) {
    if (Test-LioPlanExists $NewId) {
        $r = Remove-LioNewPlan $NewId $PlansBefore
        if (-not $r.Gone) { return "Windows reported an error, but a power plan with the ID Void Gaming Tweaks chose ($NewId) exists and could not be removed ($($r.Reason)). It stays recorded in the backup, so Undo will remove it." }
    }
    try { Undo-LioPlanRecord $b $OldCreated $NewId } catch { return "The backup could not be updated ($($_.Exception.Message)); the recorded plan ID ($NewId) was kept, which is harmless because no plan exists under it." }
    return $null
}
function Test-LioModernStandby { return (((Invoke-Powercfg /a) -join ' ') -match 'S0 Low Power Idle') }
function Test-LioOnBattery {
    try { $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1; return ($b -and $b.BatteryStatus -eq 1) } catch { return $false }
}

$script:PowerTweak = @{
    Detect = {
        $pb = Get-LioBackupEntry 'power-plan'
        if (($pb -and $pb.Type -eq 'overlay') -or ((Test-LioModernStandby) -and -not ($pb -and $pb.Type -eq 'plan'))) {
            if (Test-LioBestMode) { return @{ State = 'Optimal'; Detail = 'Power mode is already Best performance.' } }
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
        $pb = Get-LioBackupEntry 'power-plan'
        $script:LioOverlayTried = $null
        if (($pb -and $pb.Type -eq 'overlay') -or ((Test-LioModernStandby) -and -not ($pb -and $pb.Type -eq 'plan'))) {
            $o = Invoke-LioOverlayApply
            if ($o.Ok -or ($pb -and $pb.Type -eq 'overlay')) { return $o }
            $script:LioOverlayTried = $o.Detail   # power mode refused: try a performance power plan below
        }
        $prev = Get-LioActivePlan
        $b = Get-LioBackupEntry 'power-plan'
        $target = $null
        if ($b -and $b.Created -and (Test-LioPlanExists $b.Created)) { $target = $b.Created }
        else {
            # Crash-safe order: Lio picks the new plan's ID itself, saves it in the backup, and only then asks Windows to
            # create the plan under that exact ID (powercfg /duplicatescheme <source> <new ID>). Whatever moment the app
            # stops at, the plan either does not exist yet or is recorded, and Undo removes exactly that ID.
            $plansBefore = @(Get-LioPlanIds)
            $newId = New-LioPlanGuid $plansBefore
            if (-not $newId) { return @{ Ok = $false; Detail = 'Could not pick a new ID for the power plan. Nothing was changed.' } }
            $oldCreated = if ($b) { $b.Created } else { $null }
            try {
                if ($b) { Set-LioPlanEntryCreated $b $newId; Save-LioBackup }
                else { Set-LioBackupEntry 'power-plan' @{ Type = 'plan'; Previous = $prev; Created = $newId } }
            } catch {
                if ($b) { Set-LioPlanEntryCreated $b $oldCreated }   # memory matches the file again
                return @{ Ok = $false; Detail = "The backup of your original settings could not be saved ($($_.Exception.Message)), so no power plan was created. Nothing was changed." }
            }
            foreach ($base in @($script:PlanUltimate, $script:PlanHigh)) {
                $out = (Invoke-Powercfg -duplicatescheme $base $newId) -join ' '
                if ($out -match $script:GuidRx) { $target = $Matches[0].ToLower(); break }
            }
            if ($target -and $target -ne $newId) {
                # Windows answered with another ID: that plan is not in the backup, so it is removed again if it is new
                $m = Remove-LioUnrecordedPlan $target $plansBefore "Windows answered with a different power plan ID than Void Gaming Tweaks asked for ($target instead of $newId), so it was not used."
                $problem = Clear-LioPlanRecord $b $oldCreated $newId $plansBefore
                if ($problem) { $m.Detail += " $problem" }
                return $m
            }
            if ($target -and -not (Test-LioPlanExists $newId)) {
                $d = 'Windows reported a new power plan but it is not in the list of plans, so it was not used. Nothing else was changed.'
                $problem = Clear-LioPlanRecord $b $oldCreated $newId $plansBefore
                if ($problem) { $d += " $problem" }
                return @{ Ok = $false; Detail = $d }
            }
            if (-not $target) {
                # No plan came back: make sure none exists under Lio's ID, take the recorded ID back, then fall back to
                # Windows power mode, so the power-mode code sees exactly the backup it saw before
                $problem = Clear-LioPlanRecord $b $oldCreated $newId $plansBefore
                if ($problem) { return @{ Ok = $false; Detail = "No performance power plan could be created. $problem Power mode was not changed." } }
                if ($script:LioOverlayTried) { $d = $script:LioOverlayTried; $script:LioOverlayTried = $null; return @{ Ok = $false; Detail = "This PC has no high-performance power plan, and $d" } }
                # Power mode is only ever changed under its own backup record, so a stale plan record from an earlier run
                # (no plan behind it: an interrupted run, or a record that could not be taken back) must go first.
                $stale = Clear-LioStalePlanRecord
                if ($stale) { return @{ Ok = $false; Detail = $stale } }
                # No performance plan on this PC (many laptops): use Windows power mode instead
                $o = Invoke-LioOverlayApply
                if ($o.Ok) { return $o }
                return @{ Ok = $false; Detail = 'This PC has no high-performance power plan, and ' + $o.Detail }
            }
            [void](Invoke-Powercfg /changename $target 'Void Gaming Tweaks Performance' 'Created by Void Gaming Tweaks. Undo removes it.')
        }
        [void](Invoke-Powercfg /setactive $target)
        if ((Get-LioActivePlan) -eq $target.ToLower()) {
            $msg = "'Void Gaming Tweaks Performance' power plan is active (checked; keeps the CPU at full speed)."
            if (Test-LioOnBattery) { $msg += ' Plug in your charger while gaming.' }
            return @{ Ok = $true; Detail = $msg }
        }
        return @{ Ok = $false; Detail = 'Windows did not switch to the performance power plan.' }
    }
    Undo = {
        param($E)
        if ($E.Type -eq 'overlay') {
            if ($E.PreviousUser) { [void](Set-LioUserPowerMode $E.PreviousUser) }
            if ($E.Previous) { [void](Set-LioPowerOverlay $E.Previous) }
            $now = Get-LioPowerOverlay; $nowUser = Get-LioUserPowerMode
            $okO = (-not $E.Previous) -or ($now -and $now.ToLower() -eq ([string]$E.Previous).ToLower())
            $okU = (-not $E.PreviousUser) -or ($nowUser -and $nowUser.ToLower() -eq ([string]$E.PreviousUser).ToLower())
            if ($okO -and $okU) { return @{ Ok = $true; Detail = 'Previous power mode restored (checked).' } }
            return @{ Ok = $false; Detail = 'Windows did not switch the power mode back. Set it in Settings > System > Power > Power mode.' }
        }
        $planThere = [bool]($E.Created -and (Test-LioPlanExists $E.Created))   # false if the app stopped before Windows created it
        if ($E.Previous -and (Test-LioPlanExists $E.Previous)) { [void](Invoke-Powercfg /setactive $E.Previous) }
        elseif ($planThere -and (Get-LioActivePlan) -eq ([string]$E.Created).ToLower()) { [void](Invoke-Powercfg /setactive '381b4222-f694-41f0-9685-ff5bb260df2e') }  # original gone: fall back to Balanced
        if ($planThere) { [void](Invoke-Powercfg /delete $E.Created) }
        $active = Get-LioActivePlan
        if ($planThere -and (Test-LioPlanExists $E.Created)) { return @{ Ok = $false; Detail = 'The Void Gaming Tweaks power plan could not be removed.' } }
        if ($E.Previous -and $active -ne ([string]$E.Previous).ToLower() -and (Test-LioPlanExists $E.Previous)) { return @{ Ok = $false; Detail = 'Windows did not switch back to your previous power plan.' } }
        if (-not $planThere) { return @{ Ok = $true; Detail = 'Previous power plan restored (checked). The Void Gaming Tweaks plan was not on this PC, so there was nothing to remove.' } }
        return @{ Ok = $true; Detail = 'Previous power plan restored and the Void Gaming Tweaks plan removed (checked).' }
    }
}

function Test-LioBestMode { $o = Get-LioPowerOverlay; $u = Get-LioUserPowerMode; return (($o -and $o.ToLower() -eq $script:OverlayBest) -or ($u -and $u.ToLower() -eq $script:OverlayBest)) }
function Invoke-LioOverlayApply {
    $prev = Get-LioPowerOverlay; $prevUser = Get-LioUserPowerMode
    if (-not $prev -and -not $prevUser) { return @{ Ok = $false; Detail = 'this version of Windows does not let apps change power mode. Set it yourself in Settings > System > Power > Power mode > Best performance.' } }
    $existing = Get-LioBackupEntry 'power-plan'
    # Never change power mode without its own record: an entry of another kind would keep this change from being undone
    if ($existing -and $existing.Type -ne 'overlay') { return @{ Ok = $false; Detail = 'an earlier Void Gaming Tweaks power-plan record is still in the backup, so power mode was not changed (Undo could not put it back). Run Undo, then Optimize again.' } }
    $hadEntry = [bool]$existing
    Set-LioBackupEntry 'power-plan' @{ Type = 'overlay'; Previous = $prev; PreviousUser = $prevUser }
    if ($prevUser) { [void](Set-LioUserPowerMode $script:OverlayBest) }   # what Settings shows (Windows 11)
    [void](Set-LioPowerOverlay $script:OverlayBest)                          # takes effect right away
    if (Test-LioBestMode) {
        $msg = 'Windows power mode set to Best performance (checked).'
        if (Test-LioOnBattery) { $msg += ' You are on battery right now - plug in the charger while gaming.' }
        else { $msg += ' Applies when plugged in - laptops still slow down on battery.' }
        return @{ Ok = $true; Detail = $msg }
    }
    # Windows ignored it (some PCs and editions do): put things back and say so
    if ($prev) { [void](Set-LioPowerOverlay $prev) }; if ($prevUser) { [void](Set-LioUserPowerMode $prevUser) }
    if (-not $hadEntry) { Remove-LioBackupEntry 'power-plan' }
    return @{ Ok = $false; Detail = 'Windows did not accept the power mode change. Set it in Settings > System > Power > Power mode > Best performance.' }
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
            $v = Get-LioUsbSuspend $E.Plan
            if ($v.Ac -ne [int]$E.Ac -or $v.Dc -ne [int]$E.Dc) { return @{ Ok = $false; Detail = 'Windows did not put the USB power setting back.' } }
            return @{ Ok = $true; Detail = 'USB power setting restored (checked).' }
        }
        return @{ Ok = $true; Detail = 'USB setting was on the Void Gaming Tweaks power plan, which Undo removed.' }
    }
}

# =====================================================================
#  Display refresh rate (the most common real problem: 144Hz monitor at 60Hz)
# =====================================================================
# Void Gaming Tweaks never changes a display mode (not even to undo). The item only checks, and tells the user where Windows
# lets them change it. Entries written by older versions (which did change it) are handled as guidance only: Undo
# shows the saved rate and the steps, and the entry is kept until the user confirms they set it back.
$script:RefreshSteps = "To change it: Settings > System > Display > Advanced display, choose the display, then pick the rate under 'Choose a refresh rate'. Windows asks you to keep or revert the change. Void Gaming Tweaks never changes it for you."
function Get-LioDisplayLabel($Device) { if ([string]$Device -match 'DISPLAY(\d+)$') { return "Display $($Matches[1]) ($Device)" }; return [string]$Device }
$script:RefreshTweak = @{
    Detect = {
        $d = @(Get-LioDisplays)
        if (-not $d.Count) { return @{ State = 'Unsupported'; Detail = 'Could not read your displays.' } }
        $low = @($d | Where-Object { $_.MaxHz -gt $_.CurrentHz })
        if ($low.Count) {
            $what = ($low | ForEach-Object { "$(Get-LioDisplayLabel $_.Device) runs at $($_.CurrentHz) Hz but supports $($_.MaxHz) Hz" }) -join '; '
            return @{ State = 'NotApplied'; Detail = "$what. $script:RefreshSteps" }
        }
        return @{ State = 'Optimal'; Detail = 'Every display already runs at its highest refresh rate (' + (($d | ForEach-Object { "$($_.CurrentHz) Hz" }) -join ', ') + ').' }
    }
    Apply = { return @{ Ok = $false; Skip = $true; Detail = "Not changed - Void Gaming Tweaks only checks the refresh rate. $script:RefreshSteps" } }   # never called for a check-only item; kept as a second guard
    Undo = {
        param($E)
        $cur = @(); try { $cur = @(Get-LioDisplays) } catch { }
        $lines = foreach ($p in @($E.Displays)) {
            $now = $cur | Where-Object { $_.Device -eq $p.Device } | Select-Object -First 1
            $state = if (-not $now) { 'it is not connected now' } elseif ([int]$now.CurrentHz -eq [int]$p.Hz) { "it already runs at $($p.Hz) Hz again" } else { "it runs at $($now.CurrentHz) Hz now" }
            "$(Get-LioDisplayLabel $p.Device) ran at $($p.Hz) Hz before Void Gaming Tweaks changed it; $state."
        }
        return @{ Ok = $false; Manual = $true; Detail = (@($lines) -join ' ') + " Void Gaming Tweaks no longer changes display settings, so it will not change this back for you. To set it back: Settings > System > Display > Advanced display, choose the display, then pick the saved rate under 'Choose a refresh rate' (Windows asks you to keep or revert the change). When you are done, confirm that you set it back so Void Gaming Tweaks can clear this record; until then it is kept." }
    }
}

# =====================================================================
#  Windows "Optimizations for windowed games" (lower latency in borderless)
# =====================================================================
$script:DxSub = 'Software\Microsoft\DirectX\UserGpuPreferences'
function Test-LioStringRestored($Path, $Name, $E) {
    $now = Get-LioReg $Path $Name
    if ($E.Existed -and $now.Exists -and [string]$now.Value -eq [string]$E.Value) { return @{ Ok = $true; Detail = 'Original setting restored (checked).' } }
    if (-not $E.Existed -and -not $now.Exists) { return @{ Ok = $true; Detail = 'Original setting restored (checked).' } }
    return @{ Ok = $false; Detail = 'The setting did not go back to its original value.' }
}
function ConvertFrom-LioDxString($s) { $h = [ordered]@{}; foreach ($part in ([string]$s -split ';')) { if ($part -match '^\s*([^=]+)=(.*)$') { $h[$Matches[1].Trim()] = $Matches[2].Trim() } }; return $h }
function ConvertTo-LioDxString($h) { return (($h.Keys | ForEach-Object { "$_=$($h[$_])" }) -join ';') + ';' }

$script:WindowedTweak = @{
    Detect = {
        if ($script:Ctx.Build -and $script:Ctx.Build -lt 22000) { return @{ State = 'Unsupported'; Detail = 'Windows 11 feature - not available on Windows 10.' } }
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
        return (Test-LioStringRestored $path 'DirectXUserGlobalSettings' $E)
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
        return (Test-LioStringRestored $path $E.Exe $E)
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
    # Frame cap: only ever RAISED to the monitor's refresh rate. An unlimited cap (0) or a higher cap is left alone,
    # so Void Gaming Tweaks can never lower anyone's FPS limit.
    $cur = $null
    try {
        $cfg = Get-LioFortniteConfig
        if (Test-Path $cfg) { $v = (Read-LioIniValues (Get-Content -Path $cfg) @('FrameRateLimit'))['FrameRateLimit']; if ($v) { $cur = [double]$v } }
    } catch { }
    if ($hz -ge 60 -and $null -ne $cur -and $cur -gt 0 -and $cur -lt $hz) { $t['FrameRateLimit'] = ('{0}.000000' -f $hz) }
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
        if (-not (Test-Path $cfg)) { return @{ State = 'Unsupported'; Detail = 'Fortnite settings file not found - launch Fortnite once, then run Void Gaming Tweaks again.' } }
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
        if (-not (Get-LioBackupEntry 'fortnite-settings')) {
            # An existing copy may be the only record of the user's original file (for example if the backup was lost),
            # so it is never overwritten: a new copy gets its own name.
            $backupCopy = Join-Path $script:LioRoot "Fortnite-GameUserSettings-$($script:Ctx.Sid).backup.ini"
            for ($i = 1; Test-Path -LiteralPath $backupCopy; $i++) { $backupCopy = Join-Path $script:LioRoot ("Fortnite-GameUserSettings-{0}-{1}{2}.backup.ini" -f $script:Ctx.Sid, (Get-Date -Format 'yyyyMMddHHmmss'), $i) }
            [IO.File]::Copy($cfg, $backupCopy, $false)
            Set-LioBackupEntry 'fortnite-settings' @{ Type = 'file'; File = $cfg; Copy = $backupCopy }
        }
        $item = Get-Item -Path $cfg
        $wasReadOnly = $item.IsReadOnly
        if ($wasReadOnly) { $item.IsReadOnly = $false }
        $t = Get-LioFortniteTargets
        $r = Set-LioIniValues (Get-Content -Path $cfg) $t
        # Keep the file's original text encoding (Fortnite writes plain text, sometimes UTF-16)
        $head = [System.IO.File]::ReadAllBytes($cfg) | Select-Object -First 3
        $enc = New-Object System.Text.UTF8Encoding($false)
        if ($head.Count -ge 2 -and $head[0] -eq 0xFF -and $head[1] -eq 0xFE) { $enc = New-Object System.Text.UnicodeEncoding($false, $true) }
        elseif ($head.Count -ge 3 -and $head[0] -eq 0xEF -and $head[1] -eq 0xBB -and $head[2] -eq 0xBF) { $enc = New-Object System.Text.UTF8Encoding($true) }
        [System.IO.File]::WriteAllText($cfg, (($r.Lines -join "`r`n") + "`r`n"), $enc)
        if ($wasReadOnly) { (Get-Item -Path $cfg).IsReadOnly = $true }
        $check = Read-LioIniValues (Get-Content -Path $cfg) @($t.Keys)
        $bad = @($t.Keys | Where-Object { $check.ContainsKey($_) -and $check[$_] -ne $t[$_] })
        if ($bad.Count) { return @{ Ok = $false; Detail = 'Some Fortnite settings did not save: ' + ($bad -join ', ') } }
        $msg = "Fortnite: V-Sync off, motion blur off"
        if ($t.Contains('FrameRateLimit')) { $msg += ", frame cap raised to $([int][double]$t['FrameRateLimit']) FPS (your monitor's maximum)" } else { $msg += ', frame cap left as it was' }
        switch ($script:Ctx.Options.FortnitePreset) { 'smooth' { $msg += ', heavy effects lowered (Smooth preset)' } 'maxfps' { $msg += ', graphics set for maximum FPS' } }
        $msg += '.'
        if ($r.Missing.Count) { $msg += " ($($r.Missing.Count) setting(s) not in your file were left alone.)" }
        return @{ Ok = $true; Detail = $msg }
    }
    Undo = {
        param($E)
        if (Test-LioFortniteRunning) { return @{ Ok = $false; Detail = 'Close Fortnite first, then click Undo again.' } }
        if (-not (Test-Path $E.Copy)) { return @{ Ok = $false; Detail = "Backup copy of Fortnite settings not found ($($E.Copy))." } }
        if (Test-Path $E.File) { $i = Get-Item $E.File; if ($i.IsReadOnly) { $i.IsReadOnly = $false } }
        Copy-Item -Path $E.Copy -Destination $E.File -Force
        if ((Get-FileHash $E.Copy).Hash -eq (Get-FileHash $E.File).Hash) { return @{ Ok = $true; Detail = 'Your original Fortnite settings file was restored (checked).' } }
        return @{ Ok = $false; Detail = 'The Fortnite settings file could not be restored.' }
    }
}

# =====================================================================
#  Network
# =====================================================================
# Network adapter power saving = Device Manager > adapter > Power Management >
# "Allow the computer to turn off this device to save power". Windows stores that checkbox as
# PnPCapabilities in the adapter's driver key (0x18 = off). This works on every Windows version,
# unlike Set-NetAdapterPowerManagement, which lost that option in newer Windows.
$script:NetClass = 'SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
function Get-LioNicKey($InterfaceGuid) {
    $base = Get-LioMachinePath $script:NetClass
    foreach ($k in @(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
        if ($k.PSChildName -notmatch '^\d{4}$') { continue }
        try { if ([string]$k.GetValue('NetCfgInstanceId') -eq [string]$InterfaceGuid) { return "$base\$($k.PSChildName)" } } catch { }
    }
    return $null
}
function Get-LioNicPower {
    # Every connected physical adapter: Enabled (Windows may turn it off) / Disabled / Unsupported
    foreach ($x in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })) {
        $supported = $true
        try {
            $pm = Get-NetAdapterPowerManagement -Name $x.Name -ErrorAction Stop
            if ([string]$pm.AllowComputerToTurnOffDevice -eq 'Unsupported') { $supported = $false }
        } catch { $supported = $false }
        $key = Get-LioNicKey $x.InterfaceGuid
        $cap = if ($key) { Get-LioReg $key 'PnPCapabilities' } else { @{ Exists = $false } }
        $state = 'Unsupported'
        if ($supported -and $key) { $state = if ($cap.Exists -and (([int64]$cap.Value -band 0x10) -ne 0)) { 'Disabled' } else { 'Enabled' } }
        [pscustomobject]@{ Name = $x.Name; Guid = [string]$x.InterfaceGuid; Key = $key; State = $state; Existed = [bool]$cap.Exists; Value = $cap.Value }
    }
}
$script:NicPowerTweak = @{
    Detect = {
        $a = @(Get-LioNicPower)
        if (-not $a.Count) { return @{ State = 'Unsupported'; Detail = 'No connected network adapter.' } }
        if (-not @($a | Where-Object { $_.State -ne 'Unsupported' }).Count) { return @{ State = 'Unsupported'; Detail = 'Your network adapter does not have this power setting.' } }
        if (@($a | Where-Object { $_.State -eq 'Enabled' }).Count) { return @{ State = 'NotApplied'; Detail = 'Windows is allowed to power down your network adapter to save energy, which can cause lag spikes or drops.' } }
        return @{ State = 'Optimal'; Detail = 'Network adapter power saving is already off.' }
    }
    Apply = {
        $a = @(Get-LioNicPower)
        $todo = @($a | Where-Object { $_.State -eq 'Enabled' })
        Set-LioBackupEntry 'nic-power' @{ Type = 'nic2'; Adapters = @($todo | ForEach-Object { @{ Name = $_.Name; Guid = $_.Guid; Existed = $_.Existed; Value = $_.Value } }) }
        $msgs = @(); $ok = $true
        foreach ($x in $todo) {
            try {
                Set-LioReg $x.Key 'PnPCapabilities' 'DWord' 24
                if ((Get-LioReg $x.Key 'PnPCapabilities').Value -eq 24) { $msgs += "'$($x.Name)' power saving off (checked; active after restart)" }
                else { $ok = $false; $msgs += "'$($x.Name)' did not change" }
            } catch { $ok = $false; $msgs += "'$($x.Name)': $($_.Exception.Message)" }
        }
        if (-not $msgs.Count) { $msgs += 'Nothing to change.' }
        return @{ Ok = $ok; Detail = ($msgs -join '; ') }
    }
    Undo = {
        param($E)
        $bad = @()
        foreach ($p in @($E.Adapters)) {
            if ($E.Type -ne 'nic2') { continue }
            $key = Get-LioNicKey $p.Guid
            if (-not $key) { continue }   # adapter removed since: nothing to restore
            try {
                if ($p.Existed) { Set-LioReg $key 'PnPCapabilities' 'DWord' ([int64]$p.Value) ; if ([int64](Get-LioReg $key 'PnPCapabilities').Value -ne [int64]$p.Value) { $bad += $p.Name } }
                else { Remove-LioReg $key 'PnPCapabilities'; if ((Get-LioReg $key 'PnPCapabilities').Exists) { $bad += $p.Name } }
            } catch { $bad += "$($p.Name) ($($_.Exception.Message))" }
        }
        if ($bad.Count) { return @{ Ok = $false; Detail = 'Could not restore power setting on: ' + ($bad -join ', ') } }
        return @{ Ok = $true; Detail = 'Network adapter power settings restored (checked; active after restart).' }
    }
}

function Get-LioDnsOf($Index) { try { return (@((Get-DnsClientServerAddress -InterfaceIndex $Index -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses) -join ',') } catch { return $null } }
function Get-LioDnsAdapters { @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $null -ne (Get-LioDnsOf $_.ifIndex) }) }   # skip adapters without IPv4
$script:DnsTweak = @{
    Detect = {
        $a = @(Get-LioDnsAdapters)
        if (-not $a.Count) { return @{ State = 'Unsupported'; Detail = 'No connected network adapter.' } }
        $all = @($a | Where-Object { (Get-LioDnsOf $_.ifIndex) -eq '1.1.1.1,1.0.0.1' })
        if ($all.Count -eq $a.Count) { return @{ State = 'Optimal'; Detail = 'Already using Cloudflare DNS.' } }
        return @{ State = 'NotApplied'; Detail = 'Optional: faster, reliable DNS lookups. Does not lower in-game ping.' }
    }
    Apply = {
        $a = @(Get-LioDnsAdapters)
        $prev = @()
        foreach ($x in $a) {
            $static = ''
            try { $static = [string](Get-ItemProperty -LiteralPath (Get-LioMachinePath "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($x.InterfaceGuid)") -Name NameServer -ErrorAction Stop).NameServer } catch { }
            $prev += @{ Guid = [string]$x.InterfaceGuid; Name = $x.Name; Static = $static }
        }
        Set-LioBackupEntry 'dns-cloudflare' @{ Type = 'dns'; Adapters = $prev }
        $bad = @()
        foreach ($x in $a) {
            try { Set-DnsClientServerAddress -InterfaceIndex $x.ifIndex -ServerAddresses @('1.1.1.1', '1.0.0.1') -ErrorAction Stop } catch { }
            if ((Get-LioDnsOf $x.ifIndex) -ne '1.1.1.1,1.0.0.1') { $bad += $x.Name }
        }
        try { Clear-DnsClientCache -ErrorAction Stop } catch { }
        if ($bad.Count) { return @{ Ok = $false; Detail = 'DNS did not change on: ' + ($bad -join ', ') } }
        return @{ Ok = $true; Detail = 'DNS set to Cloudflare (1.1.1.1 / 1.0.0.1) (checked).' }
    }
    Undo = {
        param($E)
        $bad = @()
        foreach ($p in @($E.Adapters)) {
            $x = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { [string]$_.InterfaceGuid -eq $p.Guid } | Select-Object -First 1
            if (-not $x) { continue }
            $want = @(([string]$p.Static) -split '[,\s]+' | Where-Object { $_ })
            try {
                if (-not $want.Count) { Set-DnsClientServerAddress -InterfaceIndex $x.ifIndex -ResetServerAddresses -ErrorAction Stop }
                else { Set-DnsClientServerAddress -InterfaceIndex $x.ifIndex -ServerAddresses $want -ErrorAction Stop }
            } catch { }
            $nowStatic = ''
            try { $nowStatic = [string](Get-ItemProperty -LiteralPath (Get-LioMachinePath "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($p.Guid)") -Name NameServer -ErrorAction Stop).NameServer } catch { }
            if ((@($nowStatic -split '[,\s]+' | Where-Object { $_ }) -join ',') -ne ($want -join ',')) { $bad += $x.Name }
        }
        try { Clear-DnsClientCache -ErrorAction Stop } catch { }
        if ($bad.Count) { return @{ Ok = $false; Detail = 'DNS could not be restored on: ' + ($bad -join ', ') } }
        return @{ Ok = $true; Detail = 'Previous DNS settings restored (checked).' }
    }
}

# =====================================================================
#  Cleanup actions (no undo needed - nothing important is removed)
# =====================================================================
# Void Gaming Tweaks' own leftovers ONLY. Nothing outside Void Gaming Tweaks' two folders is ever looked at.
#   C:\ProgramData\LioTweaks\logs      lio-YYYYMMDD-HHMMSS.txt older than 30 days (the newest 10 are always kept),
#                                      selftest*.json (left by Void Gaming Tweaks' automated tests)
#   C:\ProgramData\LioTweaks           Fortnite-GameUserSettings-<account>.backup.ini that no backup needs any more
#   %LOCALAPPDATA%\LioTweaks           old v1 log files log-*-*-*.txt older than 30 days (v1 backups are kept)
# Only files directly in those folders, whose names match exactly, are deleted. No subfolders, no shortcuts/links.
function Get-LioCleanupFiles {
    $out = @()
    $cut = (Get-Date).AddDays(-30)
    $plain = { param($f) -not $f.PSIsContainer -and -not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) }
    $inDir = { param($f, $dir) [string]::Equals([IO.Path]::GetDirectoryName($f.FullName), $dir, [StringComparison]::OrdinalIgnoreCase) }
    $logs = Join-Path $script:LioRoot 'logs'
    if (Test-Path -LiteralPath $logs) {
        $all = @(Get-ChildItem -LiteralPath $logs -File -Force -ErrorAction SilentlyContinue | Where-Object { (& $plain $_) -and (& $inDir $_ $logs) })
        $lio = @($all | Where-Object { $_.Name -match '^lio-\d{8}-\d{6}\.txt$' } | Sort-Object LastWriteTime -Descending)
        $out += @($lio | Select-Object -Skip 10 | Where-Object { $_.LastWriteTime -lt $cut } | ForEach-Object { @{ File = $_; Why = 'log older than 30 days' } })
        $out += @($all | Where-Object { $_.Name -match '^selftest(-tray)?\.json$' } | ForEach-Object { @{ File = $_; Why = 'test result file' } })
    }
    # Backups, their previous versions, support copies and Fortnite original copies are never cleaned up:
    # a copy that looks unused may be the only record of someone's original settings.
    $v1 = Join-Path $script:Ctx.ProfilePath 'AppData\Local\LioTweaks'
    if (Test-Path -LiteralPath $v1) {
        $out += @(Get-ChildItem -LiteralPath $v1 -File -Force -ErrorAction SilentlyContinue |
            Where-Object { (& $plain $_) -and (& $inDir $_ $v1) -and $_.Name -match '^log-(fps|input|network|all)-(apply|undo)-\d{8}-\d{6}\.txt$' -and $_.LastWriteTime -lt $cut } |
            ForEach-Object { @{ File = $_; Why = 'old v1 log' } })
    }
    return $out
}
$script:TempTweak = @{
    Detect = {
        $f = @(Get-LioCleanupFiles)
        if (-not $f.Count) { return @{ State = 'Optimal'; Detail = 'Nothing to clean. Void Gaming Tweaks only ever removes its own old log files and never deletes a backup.' } }
        return @{ State = 'NotApplied'; Detail = "$($f.Count) old Void Gaming Tweaks file(s): logs older than 30 days or test leftovers. Never touches your other files or any backup." }
    }
    Apply = {
        $removed = 0; $kept = 0; $bytes = 0
        foreach ($x in @(Get-LioCleanupFiles)) {
            try { $len = $x.File.Length; Remove-Item -LiteralPath $x.File.FullName -Force -ErrorAction Stop; $removed++; $bytes += $len; Write-Verbose "removed $($x.File.FullName) ($($x.Why))" }
            catch { $kept++ }
        }
        $msg = "Removed $removed old Void Gaming Tweaks file(s) ($('{0:N1}' -f ($bytes / 1KB)) KB) - only Void Gaming Tweaks' own old logs; backups are always kept"
        if ($kept) { $msg += "; $kept in use were left alone" }
        $msg += '. To clear Windows temporary files, use Settings > System > Storage > Temporary files.'
        return @{ Ok = $true; NoUndo = $true; Detail = $msg }
    }
}
$script:FlushDnsTweak = @{
    Detect = { return @{ State = 'NotApplied'; Detail = 'Clears old network lookups that can cause connection problems.' } }
    Apply = {
        try { Clear-DnsClientCache -ErrorAction Stop; return @{ Ok = $true; NoUndo = $true; Detail = 'DNS cache cleared (Windows confirmed).' } }
        catch { return @{ Ok = $false; Detail = "Windows could not clear the DNS cache: $($_.Exception.Message)" } }
    }
}

# Sticky / Filter / Toggle Keys: only switch off the shortcut pop-up (the "hotkey" bit).
# If someone actually uses one of these accessibility features, it stays ON.
$script:AccessKeys = @(
    @{ Sub = 'Control Panel\Accessibility\StickyKeys'; Default = 510 },
    @{ Sub = 'Control Panel\Accessibility\Keyboard Response'; Default = 126 },
    @{ Sub = 'Control Panel\Accessibility\ToggleKeys'; Default = 62 }
)
function Get-LioAccessFlags($K) { $v = Get-LioReg (Get-LioUserPath $K.Sub) 'Flags'; $n = 0; if ($v.Exists -and [int]::TryParse([string]$v.Value, [ref]$n)) { return @{ Exists = $true; Raw = $v.Value; Kind = $v.Kind; Num = $n } }; return @{ Exists = $v.Exists; Raw = $v.Value; Kind = $v.Kind; Num = $K.Default } }
$script:AccessTweak = @{
    Detect = {
        $on = @($script:AccessKeys | Where-Object { ((Get-LioAccessFlags $_).Num -band 4) -ne 0 })
        if ($on.Count) { return @{ State = 'NotApplied'; Detail = 'Pressing Shift 5 times (or holding Shift) in a game can open a Sticky/Filter Keys pop-up and minimize the game.' } }
        return @{ State = 'Optimal'; Detail = 'Shortcut pop-ups are already off.' }
    }
    Apply = {
        $orig = @(); foreach ($k in $script:AccessKeys) { $f = Get-LioAccessFlags $k; $orig += @{ Sub = $k.Sub; Existed = $f.Exists; Kind = $f.Kind; Value = $f.Raw } }
        Set-LioBackupEntry 'accessibility-popups' @{ Type = 'access'; Saved = $orig }
        $bad = @()
        foreach ($k in $script:AccessKeys) {
            $f = Get-LioAccessFlags $k
            $want = [string]($f.Num -band (-bnot 4))
            try { Set-LioReg (Get-LioUserPath $k.Sub) 'Flags' 'String' $want } catch { $bad += "$($k.Sub): $($_.Exception.Message)"; continue }
            if ([string](Get-LioReg (Get-LioUserPath $k.Sub) 'Flags').Value -ne $want) { $bad += "$($k.Sub) did not change" }
        }
        if ($bad.Count) { return @{ Ok = $false; Detail = ($bad -join '; ') } }
        return @{ Ok = $true; Detail = 'Sticky, Filter and Toggle Keys shortcut pop-ups turned off (the features themselves are unchanged).' }
    }
    Undo = {
        param($E)
        $bad = @()
        foreach ($v in @($E.Saved)) {
            $path = Get-LioUserPath $v.Sub
            if ($v.Existed) { Set-LioReg $path 'Flags' $(if ($v.Kind) { $v.Kind } else { 'String' }) $v.Value; if ([string](Get-LioReg $path 'Flags').Value -ne [string]$v.Value) { $bad += $v.Sub } }
            else { Remove-LioReg $path 'Flags'; if ((Get-LioReg $path 'Flags').Exists) { $bad += $v.Sub } }
        }
        if ($bad.Count) { return @{ Ok = $false; Detail = 'Could not restore: ' + ($bad -join ', ') } }
        return @{ Ok = $true; Detail = 'Original accessibility settings restored (checked).' }
    }
}

# =====================================================================
#  THE OPTIMIZATION LIST
#  Packs: fps, input, network (Void Optimizer includes all of them)
# =====================================================================
function Get-LioCatalog {
    return @(
        @{ Id = 'refresh-rate'; Name = 'Monitor refresh rate (check only)'; Packs = 'fps', 'input'; Recommended = $false; CheckOnly = $true; GuidanceUndo = $true; Restart = $false
           Why = 'Many 120/144/165 Hz monitors are left at 60 Hz. Void Gaming Tweaks checks it and shows where to change it in Windows; it never changes it.'; Custom = $script:RefreshTweak }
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
        @{ Id = 'gpu-scheduling'; Name = 'Hardware-accelerated GPU scheduling'; Packs = 'fps'; Recommended = $true; Restart = $true; MinBuild = 19041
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
        @{ Id = 'temp-clean'; Name = 'Void Gaming Tweaks cleanup (own old files only)'; Packs = 'fps'; Recommended = $true; Restart = $false; Custom = $script:TempTweak }
        @{ Id = 'usb-suspend'; Name = 'USB devices stay awake'; Packs = 'input'; Recommended = $true; Restart = $false; Custom = $script:UsbTweak }
        @{ Id = 'mouse-accel'; Name = 'Mouse acceleration off (desktop)'; Packs = 'input'; Recommended = $true; Restart = $false
           Why = 'Makes cursor movement consistent. Most shooters already use raw mouse input.'; Done = 'Enhance pointer precision turned off.'
           Reg = @(@('User', 'Control Panel\Mouse', 'MouseSpeed', 'String', '0'), @('User', 'Control Panel\Mouse', 'MouseThreshold1', 'String', '0'), @('User', 'Control Panel\Mouse', 'MouseThreshold2', 'String', '0'))
           After = { Update-LioMouseLive } }
        @{ Id = 'keyboard-repeat'; Name = 'Fastest keyboard repeat'; Packs = 'input'; Recommended = $true; Restart = $false
           Why = 'Shortest delay before a held key repeats.'; Done = 'Keyboard repeat set to fastest.'
           Reg = @(@('User', 'Control Panel\Keyboard', 'KeyboardDelay', 'String', '0'), @('User', 'Control Panel\Keyboard', 'KeyboardSpeed', 'String', '31'))
           After = { Update-LioKeyboardLive } }
        @{ Id = 'accessibility-popups'; Name = 'Sticky Keys pop-ups off'; Packs = 'input'; Recommended = $true; Restart = $false; Custom = $script:AccessTweak }
        @{ Id = 'nic-power'; Name = 'Network adapter power saving off'; Packs = 'network'; Recommended = $true; Restart = $true; Custom = $script:NicPowerTweak }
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
            $o | Add-Member -NotePropertyName Selected -NotePropertyValue ([bool]$t.Recommended -and -not $t.CheckOnly) -Force
            $o
        }
    }
    return @($list)
}

# =====================================================================
#  Scan / Apply / Undo
# =====================================================================
# Detects one tweak; shared machine settings are checked against the shared backup
function Get-LioTweakState($t) {
    if (Test-LioMachineTweak $t) { return (Use-LioStore 'Machine' { if ($t.Custom) { & $t.Custom.Detect } else { Get-LioRegTweakState $t } }) }
    if ($t.Custom) { return (& $t.Custom.Detect) }
    return (Get-LioRegTweakState $t)
}
function Invoke-LioScan($Tweaks) {
    foreach ($t in $Tweaks) {
        try {
            if ($t.MinBuild -and $script:Ctx.Build -and $script:Ctx.Build -lt $t.MinBuild) { $r = @{ State = 'Unsupported'; Detail = 'Needs a newer version of Windows (update Windows to use this).' } }
            else { $r = Get-LioTweakState $t }
            $t.State = $r.State; $t.Detail = $r.Detail
            if ($r.State -eq 'Unsupported' -or $t.CheckOnly) { $t.Selected = $false }   # a check-only item is never selected for a change
        } catch { $t.State = 'Unknown'; $t.Detail = "Could not check: $($_.Exception.Message)" }
    }
}

# Creates a Windows restore point. Windows' own limit (one restore point every 24 hours) is respected: the
# SystemRestorePointCreationFrequency setting is never changed.
function New-LioRestorePoint {
    if (-not (Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue)) {
        return @{ Ok = $false; Detail = 'Restore points are not available on this edition of Windows. Your settings are still backed up for Undo.' }
    }
    $started = Get-Date
    try {
        $warn = $null
        Checkpoint-Computer -Description 'Before Void Gaming Tweaks' -RestorePointType 'MODIFY_SETTINGS' -WarningAction SilentlyContinue -WarningVariable warn -ErrorAction Stop
        if ($warn -and ([string]$warn[0] -match '1440|24 hours|already been created')) {
            return @{ Ok = $false; Detail = 'Windows already made a restore point in the last 24 hours, so it did not make another one (Windows allows one a day). Your settings are still backed up for Undo.' }
        }
        # Verify: the restore point must really exist
        $rp = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object { $_.Description -eq 'Before Void Gaming Tweaks' -and $_.ConvertToDateTime($_.CreationTime) -ge $started.AddMinutes(-2) })
        if ($rp.Count) { return @{ Ok = $true; Detail = 'Windows restore point created (checked).' } }
        $why = if ($warn) { [string]$warn[0] } else { 'Windows did not create it' }
        return @{ Ok = $false; Detail = "Restore point not created ($why). Your settings are still backed up for Undo." }
    } catch {
        $why = $_.Exception.Message
        if ($why -match 'disabled|turned off|0x80042306|service') { $why = 'System Protection is turned off on this PC' }
        return @{ Ok = $false; Detail = "Restore point not created ($why). Your settings are still backed up for Undo." }
    }
}

# One shared machine setting, with the machine backup selected and the shared lock held. The setting is checked again
# first (another account may have changed it since the scan). If a record exists, its true original is kept and this
# account is only added to its list of owners. Returns @{ Done = result to report } or @{ R = what Apply returned }.
function Invoke-LioSharedApply($t) {
    $s = if ($t.Custom) { & $t.Custom.Detect } else { Get-LioRegTweakState $t }
    $t.State = $s.State; if ($s.Detail) { $t.Detail = $s.Detail }
    [void](Remove-LioGoneOwners $t.Id)
    $had = [bool](Get-LioBackupEntry $t.Id)
    if ($t.State -eq 'Unsupported') { return @{ Done = 'Skipped' } }
    if ($t.State -eq 'Optimal' -and $t.Id -notin @('flush-dns')) {
        if ($had) {
            [void](Add-LioSharedOwner $t.Id)
            $t.Detail = 'Already set by Void Gaming Tweaks for another Windows account on this PC. This account now relies on it too; the original value is kept until every account that relies on it has undone it.'
        }
        return @{ Done = 'Optimal' }
    }
    $r = if ($t.Custom) { & $t.Custom.Apply } else { Invoke-LioRegTweakApply $t }
    if ($had) { [void](Add-LioSharedOwner $t.Id) }   # the existing record keeps its true original; this account is added to it
    return @{ R = $r }
}
function Invoke-LioApply($Tweaks, [scriptblock]$OnProgress) {
    $sum = [ordered]@{ Applied = 0; Optimal = 0; Failed = 0; Skipped = 0; Restart = $false; RestartFor = @(); Blocked = $false; BlockedDetail = $null }
    if (-not (Test-LioBackupBlocked) -and (Use-LioStore 'Account' { Test-LioBackupFileChanged })) { Use-LioStore 'Account' { Set-LioChangedOnDisk } }
    if (Test-LioBackupBlocked) { $sum.Blocked = $true; $sum.BlockedDetail = Get-LioBackupBlockedText; return $sum }   # nothing is changed
    $chosen = @($Tweaks | Where-Object { $_.Selected })
    $machine = $null
    if (@($chosen | Where-Object { (Test-LioMachineTweak $_) -and -not $_.CheckOnly }).Count) { $machine = Open-LioMachineStore }
    try {
        foreach ($t in $chosen) {
            if ($OnProgress) { & $OnProgress $t 'working' }
            try {
                if ($t.CheckOnly) {
                    # Never changed, even if a caller selected it: report what was found and where Windows lets the user change it
                    $s = $null; try { $s = & $t.Custom.Detect } catch { }
                    $found = if ($s -and $s.Detail) { [string]$s.Detail } else { '' }
                    $t.Result = 'Skipped'; $sum.Skipped++
                    $t.Detail = "Not changed - Void Gaming Tweaks only checks this. $found"
                    if ($t.Detail -notmatch 'Advanced display') { $t.Detail += " $script:RefreshSteps" }
                    if ($OnProgress) { & $OnProgress $t 'done' }
                    continue
                }
                $r = $null; $done = $null
                if (Test-LioMachineTweak $t) {
                    if (-not $machine.Ok) { $t.Result = 'Failed'; $t.Detail = $machine.Problem; $sum.Failed++; if ($OnProgress) { & $OnProgress $t 'done' }; continue }
                    $x = Use-LioStore 'Machine' { Invoke-LioSharedApply $t }
                    $done = $x.Done; $r = $x.R
                } else {
                    if ($t.State -eq 'Unknown' -or -not $t.State) { $s = Get-LioTweakState $t; $t.State = $s.State; $t.Detail = $s.Detail }
                    if ($t.State -eq 'Unsupported') { $done = 'Skipped' }
                    elseif ($t.State -eq 'Optimal' -and $t.Id -notin @('flush-dns')) { $done = 'Optimal' }
                    else { $r = if ($t.Custom) { & $t.Custom.Apply } else { Invoke-LioRegTweakApply $t } }
                }
                if ($done -eq 'Skipped') { $t.Result = 'Skipped'; $sum.Skipped++ }
                elseif ($done -eq 'Optimal') { $t.Result = 'Optimal'; $sum.Optimal++ }
                else {
                    $t.Detail = $r.Detail
                    if ($r.Ok) {
                        if ($t.After) { & $t.After }
                        $t.Result = 'Applied'; $t.State = 'Optimal'; $sum.Applied++
                        if ($t.Restart) { $sum.Restart = $true; $sum.RestartFor += $t.Name }
                        elseif ($t.After -and -not $script:Ctx.SameUser) {
                            # Live refresh only works for the signed-in admin; another account picks it up at next sign-in
                            $t.Detail += ' Takes effect after you restart or sign out and back in.'
                            $sum.Restart = $true; $sum.RestartFor += $t.Name
                        }
                    } elseif ($r.Skip) { $t.Result = 'Skipped'; $sum.Skipped++ }
                    else { $t.Result = 'Failed'; $sum.Failed++ }
                }
            } catch {
                $t.Result = 'Failed'; $t.Detail = "Unexpected error while applying: $($_.Exception.Message) (nothing else was changed for this item; Undo can restore it)"; $sum.Failed++
            }
            if ($OnProgress) { & $OnProgress $t 'done' }
        }
    } finally { if ($machine -and $machine.Ok) { Exit-LioMachineLock } }
    Add-LioRestartReasons @($sum.RestartFor)
    return $sum
}

$script:GuidOnly = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
# Checks a backup entry before Undo uses it, so a damaged or edited backup can never make
# Undo (which runs as administrator) change anything outside what the tweak itself changes.
# The user confirms they restored a setting Void Gaming Tweaks no longer undoes itself (refresh rate). Only then is its backup
# entry cleared, through the guarded save. Refused (entry kept) if the backup is unreadable, the item is not one of
# these, the entry fails validation, or the save fails.
function Confirm-LioManualUndo([string]$Id) {
    if (Test-LioBackupBlocked) { return @{ Ok = $false; Detail = "Nothing was cleared: $(Get-LioBackupBlockedText)" } }
    $c = Get-LioCatalog | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $c -or -not $c.GuidanceUndo) { return @{ Ok = $false; Detail = "'$Id' is not a setting you restore by hand, so its backup record was not cleared." } }
    $e = Get-LioBackupEntry $Id
    if (-not $e) { return @{ Ok = $false; Detail = 'There is no record to clear for this setting.' } }
    $why = Test-LioSafeUndo ([pscustomobject]$c) $e
    if ($why) { return @{ Ok = $false; Detail = "The saved record is not valid ($why), so it was kept. Nothing was changed." } }
    try { Remove-LioBackupEntry $Id } catch { return @{ Ok = $false; Detail = "The backup could not be updated ($($_.Exception.Message)), so the record was kept. Nothing was changed." } }
    return @{ Ok = $true; Detail = 'Record cleared. Void Gaming Tweaks will not show these steps again.' }
}
function Test-LioSafeUndo($T, $E) {
    $g = { param($x) ([string]::IsNullOrEmpty([string]$x)) -or ([string]$x -match $script:GuidOnly) }
    switch ($T.Id) {
        'power-plan' {
            if (-not ((& $g $E.Previous) -and (& $g $E.Created) -and (& $g $E.PreviousUser))) { return 'power plan IDs are not valid' }
            if ($E.Created -and ([string]$E.Created).ToLower() -in $script:BuiltInPlans) { return 'the recorded plan is a Windows built-in plan, which Void Gaming Tweaks never removes' }
        }
        'usb-suspend' { if (-not ((& $g $E.Plan) -and [int]$E.Ac -in 0..3 -and [int]$E.Dc -in 0..3)) { return 'USB setting values are not valid' } }
        'refresh-rate' { foreach ($d in @($E.Displays)) { if ([string]$d.Device -notmatch '^\\\\\.\\DISPLAY\d+$' -or [int]$d.Hz -lt 23 -or [int]$d.Hz -gt 1000) { return 'display values are not valid' } } }
        'fortnite-gpu' { if ([string]$E.Exe -notmatch '[\\/]FortniteClient-Win64-Shipping\.exe$') { return 'Fortnite path is not valid' } }
        'fortnite-settings' {
            $okFile = ([string]$E.File -match '[\\/]AppData[\\/]Local[\\/]FortniteGame[\\/]Saved[\\/]Config[\\/]WindowsClient[\\/]GameUserSettings\.ini$') -and ([string]$E.File).StartsWith($script:Ctx.ProfilePath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
            $okCopy = ([IO.Path]::GetDirectoryName([string]$E.Copy) -eq $script:LioRoot) -and ([IO.Path]::GetFileName([string]$E.Copy) -match '^Fortnite-GameUserSettings-S-[\d-]+\.backup\.ini$')
            if (-not ($okFile -and $okCopy)) { return 'Fortnite file locations are not valid' }
        }
        'accessibility-popups' { foreach ($v in @($E.Saved)) { if ($v.Sub -notin @($script:AccessKeys | ForEach-Object { $_.Sub }) -or ($v.Existed -and [string]$v.Value -notmatch '^\d{1,5}$')) { return 'accessibility values are not valid' } } }
        'nic-power' { foreach ($a in @($E.Adapters)) { if ([string]$a.Guid -notmatch '^\{[0-9a-fA-F-]{36}\}$' -or ($a.Existed -and [string]$a.Value -notmatch '^\d{1,10}$')) { return 'network adapter values are not valid' } } }
        'dns-cloudflare' { foreach ($a in @($E.Adapters)) { foreach ($ip in @(([string]$a.Static) -split '[,\s]+' | Where-Object { $_ })) { $x = $null; if (-not [System.Net.IPAddress]::TryParse($ip, [ref]$x)) { return 'DNS values are not valid' } } } }
    }
    return $null
}
function Test-LioSafeCreatedKey($k) {
    # Folders Void Gaming Tweaks writes to, plus their parents at least three levels deep (a missing parent is created with
    # them). Removal also requires the folder to be empty, and only folders recorded as missing beforehand are listed.
    $subs = @(foreach ($t in Get-LioCatalog) { foreach ($r in @($t.Reg)) { if ($r) { $r[1] } } }) + @($script:DxSub) + @($script:AccessKeys | ForEach-Object { $_.Sub })
    $all = @(foreach ($sub in $subs) { $parts = @($sub -split '\\'); for ($n = [math]::Min(3, $parts.Count); $n -le $parts.Count; $n++) { $parts[0..($n - 1)] -join '\' } })
    $roots = @("Registry::HKEY_USERS\$($script:Ctx.Sid)\", 'Registry::HKEY_LOCAL_MACHINE\')
    foreach ($root in $roots) { foreach ($sub in $all) { if ([string]$k -ieq ($root + $sub)) { return $true } } }
    return $false
}
# Undoes one tweak from the backup currently selected. For a shared machine setting (-Shared) only the last account that
# relies on it restores the true original; an earlier account is taken off the list and the setting stays (result
# 'Shared'). -ForAll restores the original for every account at once (the user confirmed this).
function Invoke-LioUndoEntry($t, $sum, [scriptblock]$OnProgress, [switch]$Shared, [switch]$ForAll) {
    $e = Get-LioBackupEntry $t.Id
    if (-not $e) { return }
    if ($Shared) {
        [void](Remove-LioGoneOwners $t.Id); $e = Get-LioBackupEntry $t.Id
        $owners = @(Get-LioEntryOwners $e); $me = $script:Ctx.Sid
        if (-not $ForAll -and $owners.Count -and $owners -notcontains $me) { return }   # another account's change: nothing for this account to undo
        if (-not $ForAll -and $owners.Count -gt 1) {
            if ($OnProgress) { & $OnProgress $t 'working' }
            [void](Remove-LioSharedOwner $t.Id)
            $others = $owners.Count - 1
            $t.Result = 'Shared'; $sum.Shared++
            $t.Detail = "Left as it is: $others other Windows account(s) on this PC still rely on this setting. It goes back to its original value when the last of them undoes it (or choose to restore it for every account)."
            if ($OnProgress) { & $OnProgress $t 'done' }
            return
        }
    }
    if ($OnProgress) { & $OnProgress $t 'working' }
    try {
        $why = Test-LioSafeUndo $t $e
        $r = if ($why) { @{ Ok = $false; Detail = "Backup not used - $why. Nothing was changed for this item." } }
             elseif ($t.Custom) { & $t.Custom.Undo $e } else { Invoke-LioRegTweakUndo $t $e }
        if ($r.Ok) {
            $recordError = $null
            try { Remove-LioBackupEntry $t.Id } catch { $recordError = $_.Exception.Message -replace ',? so nothing was changed\.?\s*$', '' }   # the setting is already back either way; 'nothing was changed' would be untrue here
            if ($t.After) { & $t.After }
            $t.Result = 'Restored'; $sum.Restored++
            if ($recordError) {
                $t.Detail = "$($r.Detail) Your setting was restored, but the backup record could not be updated ($recordError). The backup entry with your original values was kept, so running Undo again is safe."
                $sum.RecordNotUpdated++
            } else { $t.Detail = $r.Detail }
            if ($t.Restart) { $sum.Restart = $true }
        } elseif ($r.Manual) { $t.Result = 'Manual'; $t.Detail = $r.Detail; $sum.Manual++ }   # entry kept until the user confirms
        else { $t.Result = 'Failed'; $t.Detail = $r.Detail; $sum.Failed++ }
    } catch { $t.Result = 'Failed'; $t.Detail = "Unexpected error while undoing: $($_.Exception.Message) (the backup is kept, so you can try Undo again)"; $sum.Failed++ }
    if ($OnProgress) { & $OnProgress $t 'done' }
}
# Removes registry folders recorded in the selected backup as created by Void Gaming Tweaks, if they are empty again
function Remove-LioCreatedKeys($sum, [switch]$OnlyIfAny) {
    $keys = @($script:Backup['_createdKeys']) | Where-Object { $_ }
    if ($OnlyIfAny -and -not @($keys).Count) { return }
    $left = @()
    foreach ($k in ($keys | Sort-Object Length -Descending)) {
        if (-not (Test-LioSafeCreatedKey $k)) { continue }   # only folders Void Gaming Tweaks itself creates
        try {
            if (Test-Path -LiteralPath $k) {
                $item = Get-Item -LiteralPath $k
                if ($item.ValueCount -eq 0 -and $item.SubKeyCount -eq 0) { Remove-Item -LiteralPath $k -Force } else { $left += $k }
            }
        } catch { $left += $k }
    }
    if ($left.Count) { $script:Backup['_createdKeys'] = $left } elseif ($script:Backup.ContainsKey('_createdKeys')) { $script:Backup.Remove('_createdKeys') }
    try { Save-LioBackup } catch { if (-not $sum.SaveError) { $sum.SaveError = $_.Exception.Message -replace ',? so nothing was changed\.?\s*$', '' } }   # reported with the summary; the backup on disk is unchanged
}
function Invoke-LioUndo($Tweaks, [scriptblock]$OnProgress, [switch]$ForAllAccounts) {
    # Restored counts settings that are really back in Windows. RecordNotUpdated counts those whose backup entry could
    # not be removed afterwards: the entry (with the original values) is kept, so running Undo again is safe.
    # Manual counts entries Lio no longer undoes itself (refresh rate): the steps are shown and the entry is kept until
    # the user confirms with Confirm-LioManualUndo. Shared counts shared settings left on because other accounts rely on them.
    $sum = [ordered]@{ Restored = 0; Failed = 0; Manual = 0; Shared = 0; RecordNotUpdated = 0; Restart = $false; Blocked = $false; BlockedDetail = $null; SaveError = $null }
    if (-not (Test-LioBackupBlocked) -and (Use-LioStore 'Account' { Test-LioBackupFileChanged })) { Use-LioStore 'Account' { Set-LioChangedOnDisk } }
    if (Test-LioBackupBlocked) { $sum.Blocked = $true; $sum.BlockedDetail = Get-LioBackupBlockedText; return $sum }   # nothing is changed, the file is not touched
    $machine = $null
    if (@($Tweaks | Where-Object { Test-LioMachineTweak $_ }).Count) { $machine = Open-LioMachineStore }
    try {
        foreach ($t in $Tweaks) {
            if (Test-LioMachineTweak $t) {
                if (-not $machine.Ok) {
                    if (Use-LioStore 'Machine' { Get-LioBackupEntry $t.Id }) { $t.Result = 'Failed'; $t.Detail = $machine.Problem; $sum.Failed++; if ($OnProgress) { & $OnProgress $t 'done' } }
                    continue
                }
                Use-LioStore 'Machine' { Invoke-LioUndoEntry $t $sum $OnProgress -Shared -ForAll:$ForAllAccounts }
            } else { Invoke-LioUndoEntry $t $sum $OnProgress }
        }
        if ($sum.Restart) { Add-LioRestartReasons @('Undoing earlier changes') }
        Remove-LioCreatedKeys $sum
        if ($machine -and $machine.Ok) { Use-LioStore 'Machine' { Remove-LioCreatedKeys $sum -OnlyIfAny } }
    } finally { if ($machine -and $machine.Ok) { Exit-LioMachineLock } }
    return $sum
}

# =====================================================================
#  Restart tracking
# =====================================================================
function Add-LioRestartReasons($Reasons) {
    $Reasons = @($Reasons | Where-Object { $_ })
    if (-not $Reasons.Count) { return }
    $all = @(Get-LioRestartPending) + $Reasons | Where-Object { $_ } | Select-Object -Unique   # keep reasons from earlier runs until the PC restarts
    Save-LioState @{ LastApply = (Get-Date).ToString('o'); RestartPending = $true; RestartFor = @($all) }
}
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
function Restart-LioComputer { [void](Invoke-LioNative 'shutdown.exe' @('/r', '/t', '15', '/c', 'Void Gaming Tweaks: restarting to finish optimizing your PC. Save your work.')) }

# =====================================================================
#  PC Check - things worth fixing that can't (or shouldn't) be automated
# =====================================================================
function Get-LioPcCheck {
    $items = @()
    try {
        foreach ($g in Get-CimInstance Win32_VideoController) {
            if ($g.Name -match 'Microsoft Basic Display|Microsoft Hyper-V|Remote Display') { $items += @{ Level = 'warn'; Text = "$($g.Name): Windows' basic display driver is in use. Install your graphics card's driver (NVIDIA App, AMD Software or Intel) - without it games run very poorly." }; continue }
            if ($g.DriverDate -and $g.DriverDate.Year -gt 2006) {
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

# =====================================================================
#  FPS limits check - READ ONLY. It only reads settings and counters; it never changes anything.
#  Each item: Level (warn/ok/info/check), Area, Text = what was found -> what it means -> what to do.
# =====================================================================
function New-LioFpsItem($Level, $Area, $Found, $Means, $Fix) {
    $t = "$($Area): $Found"
    if ($Means) { $t += " - $Means" }
    if ($Fix) { $t += " What to do: $Fix" }
    return @{ Level = $Level; Area = $Area; Text = $t }
}
# Live reading while Fortnite runs: graphics card and processor load over a few seconds (read-only counters)
function Get-LioLiveLoad([int]$Seconds = 6) {
    if (-not (Test-LioFortniteRunning)) { return $null }
    $gpu = @(); $cpu = @(); $core = @()
    for ($i = 0; $i -lt $Seconds; $i++) {
        try {
            $e = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop | Where-Object { $_.Name -like '*engtype_3D' })
            $by = @{}; foreach ($x in $e) { $l = if ($x.Name -match 'luid_0x[0-9A-Fa-f]+_0x[0-9A-Fa-f]+') { $Matches[0] } else { 'gpu' }; $by[$l] = [int]$by[$l] + [int]$x.UtilizationPercentage }
            if ($by.Count) { $gpu += [math]::Min(100, ($by.Values | Measure-Object -Maximum).Maximum) }
        } catch { }
        try {
            $p = @(Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -ErrorAction Stop)
            $cpu += [int]($p | Where-Object Name -eq '_Total').PercentProcessorTime
            $core += [int](($p | Where-Object Name -ne '_Total' | Measure-Object PercentProcessorTime -Maximum).Maximum)
        } catch { }
        Start-Sleep -Milliseconds 700
    }
    $avg = { param($a) if ($a.Count) { [int](($a | Measure-Object -Average).Average) } else { -1 } }
    return @{ Gpu = (& $avg $gpu); Cpu = (& $avg $cpu); Core = (& $avg $core); Samples = [math]::Max($gpu.Count, $cpu.Count) }
}
function Get-LioFpsCheck([switch]$NoLive) {
    $r = New-Object System.Collections.Generic.List[object]
    $laptop = $false; try { $laptop = @(Get-CimInstance Win32_Battery -ErrorAction Stop).Count -gt 0 } catch { }
    $onBattery = $false; if ($laptop) { try { $onBattery = Test-LioOnBattery } catch { } }
    $maxHz = 0; $curHz = 0
    try { $d = @(Get-LioDisplays); $maxHz = ($d | Measure-Object MaxHz -Maximum).Maximum; $curHz = ($d | Measure-Object CurrentHz -Maximum).Maximum } catch { }
    $cap = $null; $vsync = $false; $heavy = @(); $onIgpu = $false

    # 1. Fortnite's own settings
    $cfg = Get-LioFortniteConfig
    if (Test-Path $cfg) {
        $keys = 'FrameRateLimit', 'bUseVSync', 'PreferredRHI', 'sg.ResolutionQuality', 'sg.ViewDistanceQuality', 'sg.AntiAliasingQuality', 'sg.ShadowQuality', 'sg.GlobalIlluminationQuality', 'sg.ReflectionQuality', 'sg.PostProcessQuality', 'sg.TextureQuality', 'sg.EffectsQuality', 'sg.FoliageQuality', 'sg.ShadingQuality'
        $v = Read-LioIniValues (Get-Content -Path $cfg) $keys
        $cap = 0; if ($v['FrameRateLimit']) { $cap = [int][double]$v['FrameRateLimit'] }
        if ($cap -gt 0) { $r.Add((New-LioFpsItem 'warn' 'Fortnite frame cap' "$cap FPS." "Fortnite will never go above $cap FPS. If your FPS counter sits at exactly $cap, this cap is the limit - not your PC, and no Windows setting can raise it." "Fortnite > Settings > Video > Frame Rate Limit (set it to your screen's rate or Unlimited). Void Gaming Tweaks never lowers this cap.")) }
        else { $r.Add((New-LioFpsItem 'ok' 'Fortnite frame cap' 'Unlimited.' 'Fortnite itself is not capping FPS.' $null)) }
        $vsync = ($v['bUseVSync'] -eq 'True')
        if ($vsync) { $r.Add((New-LioFpsItem 'warn' 'Fortnite V-Sync' 'On.' "FPS cannot go above your screen's refresh rate ($curHz Hz)." 'Fortnite > Settings > Video > V-Sync Off (Void Gaming Tweaks Optimize also turns it off).')) }
        else { $r.Add((New-LioFpsItem 'ok' 'Fortnite V-Sync' 'Off.' $null $null)) }
        $heavy = @($keys | Where-Object { $_ -like 'sg.*' -and $_ -notin 'sg.ResolutionQuality', 'sg.TextureQuality' -and $v[$_] -in '2', '3' } | ForEach-Object { $_ -replace '^sg\.|Quality$', '' })
        if ($heavy.Count) { $r.Add((New-LioFpsItem 'warn' 'Fortnite graphics' "$($heavy.Count) heavy setting(s) on High or Epic: $($heavy -join ', ')." 'These cost the most FPS when the graphics card is the limit.' "Choose the Smooth or Max FPS preset in Void Gaming Tweaks and click Optimize, or lower them in Fortnite.")) }
        else { $r.Add((New-LioFpsItem 'ok' 'Fortnite graphics' 'No heavy settings on High or Epic.' 'Lowering graphics further will change little.' $null)) }
        if ($v['sg.ResolutionQuality'] -and [double]$v['sg.ResolutionQuality'] -lt 100) { $r.Add((New-LioFpsItem 'info' 'Fortnite 3D resolution' "$([int][double]$v['sg.ResolutionQuality'])%." 'The game is already rendered below your screen resolution.' $null)) }
        $r.Add((New-LioFpsItem 'info' 'Fortnite rendering mode' "$(if ($v['PreferredRHI']) { $v['PreferredRHI'] } else { 'not set' })." "Fortnite's own 'Performance' rendering mode usually changes FPS the most on laptops that struggle, but it lowers visuals." 'Your choice: Fortnite > Settings > Video > Rendering Mode. Void Gaming Tweaks never changes it.'))
        $r.Add((New-LioFpsItem 'check' 'Ray tracing / Nanite' 'Void Gaming Tweaks cannot read these.' 'Hardware Ray Tracing and Nanite are among the heaviest settings.' 'Check they are Off in Fortnite > Settings > Video.'))
    } else { $r.Add((New-LioFpsItem 'info' 'Fortnite settings' 'Settings file not found.' 'Fortnite has not been started on this Windows account yet.' 'Launch Fortnite once, then run PC Check again.')) }

    # 2. Which graphics chip Fortnite uses
    try {
        $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Basic Display|Remote|Virtual|Hyper-V' })
        if ($gpus.Count -ge 2) {
            $exe = Get-LioFortniteExe
            $pref = if ($exe) { (ConvertFrom-LioDxString (Get-LioReg (Get-LioUserPath $script:DxSub) $exe).Value)['GpuPreference'] } else { $null }
            $onIgpu = ($pref -ne '2')
            if ($onIgpu) { $r.Add((New-LioFpsItem 'warn' 'Graphics chip' "Two chips ($(($gpus | ForEach-Object Name) -join ' + ')); Fortnite is NOT set to the high-performance one." 'Fortnite may run on the much weaker built-in chip.' 'Click Optimize (Void FPS Boost or Void Optimizer), or Settings > System > Display > Graphics > Fortnite > High performance.')) }
            else { $r.Add((New-LioFpsItem 'ok' 'Graphics chip' "Two chips ($(($gpus | ForEach-Object Name) -join ' + ')); Windows runs Fortnite on the high-performance one." $null 'Confirm while playing: Task Manager > Performance - the NVIDIA/AMD GPU should be busy.')) }
        } elseif ($gpus.Count -eq 1) { $r.Add((New-LioFpsItem 'info' 'Graphics chip' "$($gpus[0].Name)." "Only one chip is active, so there's nothing to switch (laptops in 'dGPU only'/MUX mode show just the NVIDIA/AMD card)." $null)) }
    } catch { }

    # 3. Power
    if ($laptop) {
        if ($onBattery) { $r.Add((New-LioFpsItem 'warn' 'Power' 'Running on battery.' 'Windows, the laptop and NVIDIA (Battery Boost, often a 30-60 FPS cap) all hold back performance on battery.' 'Plug in the charger before playing or testing FPS.')) }
        else { $r.Add((New-LioFpsItem 'ok' 'Power' 'Plugged in.' $null $null)) }
        $mode = $null; try { $mode = Get-LioUserPowerMode } catch { }; if (-not $mode) { try { $mode = Get-LioPowerOverlay } catch { } }
        if ($mode) {
            $name = switch ($mode.ToLower()) { $script:OverlayBest { 'Best performance' } '00000000-0000-0000-0000-000000000000' { 'Balanced' } '961cc777-2547-4f9d-8174-7d86181b8a7a' { 'Best power efficiency' } default { $mode } }
            $best = ($mode.ToLower() -eq $script:OverlayBest)
            $r.Add((New-LioFpsItem $(if ($best) { 'ok' } else { 'warn' }) 'Windows power mode' "$name." $(if ($best) { $null } else { 'Windows may slow the processor and graphics to save power.' }) $(if ($best) { $null } else { 'Click Optimize, or Settings > System > Power > Power mode > Best performance.' })))
        }
        $maker = try { (Get-CimInstance Win32_ComputerSystem).Manufacturer } catch { '' }
        $tool = switch -Regex ($maker) { 'ASUS' { 'Armoury Crate (Turbo/Performance, GPU mode Ultimate/Standard)' } 'LENOVO' { 'Legion Space / Lenovo Vantage (Performance, Fn+Q)' } 'HP' { 'OMEN Gaming Hub (Performance)' } 'Micro-Star|MSI' { 'MSI Center (Extreme Performance)' } 'Dell|Alienware' { 'Alienware Command Center (Performance)' } 'Acer' { 'PredatorSense / NitroSense (Turbo)' } 'Razer' { 'Razer Synapse (Performance)' } 'GIGABYTE|AORUS' { 'Gigabyte Control Center (Turbo)' } default { "the laptop maker's control app" } }
        $r.Add((New-LioFpsItem 'check' 'Laptop performance mode' 'Void Gaming Tweaks cannot read or change this.' "Gaming laptops have their own fan/power mode that Windows can't override - in Silent or Balanced it caps performance." "Set $tool while plugged in."))
        $r.Add((New-LioFpsItem 'check' 'NVIDIA Battery Boost / Max Frame Rate' 'Void Gaming Tweaks cannot read these.' 'Either one caps FPS at a fixed number.' 'NVIDIA App > Graphics > Max Frame Rate: Off; NVIDIA App > System > Battery Boost: Off (if you test on battery).'))
    } else {
        $r.Add((New-LioFpsItem 'check' 'NVIDIA / AMD frame limit' 'Void Gaming Tweaks cannot read these.' 'A Max Frame Rate (NVIDIA) or Frame Rate Target Control (AMD) caps FPS at a fixed number.' 'Check NVIDIA App > Graphics or AMD Software > Gaming > Graphics.'))
    }

    # 4. Screen
    if ($maxHz) {
        if ($curHz -lt $maxHz) { $r.Add((New-LioFpsItem 'warn' 'Screen' "$curHz Hz, but it supports $maxHz Hz." 'With V-Sync or a matching frame cap, FPS is held at this number.' 'Change it in Settings > System > Display > Advanced display (Void Gaming Tweaks never changes it).')) }
        else { $r.Add((New-LioFpsItem 'ok' 'Screen' "$curHz Hz (its maximum)." "You only SEE up to $curHz frames per second; more FPS mainly lowers input delay." $null)) }
    }

    # 5. Live reading while Fortnite is running
    $live = if ($NoLive) { $null } else { Get-LioLiveLoad }
    if ($live -and $live.Samples) {
        if ($live.Gpu -ge 90) { $r.Add((New-LioFpsItem 'warn' 'Live load (Fortnite running)' "Graphics card $($live.Gpu)%, processor $($live.Cpu)% (busiest core $($live.Core)%)." 'The graphics card is the limit. Only lower Fortnite graphics, 3D resolution or rendering mode will raise FPS.' 'Smooth / Max FPS preset, then test again.')) }
        elseif ($live.Gpu -ge 0) { $r.Add((New-LioFpsItem 'warn' 'Live load (Fortnite running)' "Graphics card only $($live.Gpu)%, processor $($live.Cpu)% (busiest core $($live.Core)%)." 'The graphics card is NOT the limit: a frame cap/V-Sync, the processor, or a power/laptop mode is holding FPS back. Lowering graphics will change little.' 'Check the frame cap, V-Sync, power and laptop mode items above.')) }
    } else { $r.Add((New-LioFpsItem 'info' 'Live load' 'Not measured (Fortnite is not running).' 'With Fortnite open, PC Check also measures whether the graphics card or something else is the limit.' 'Start a match or replay, press Alt+Tab, click PC Check.')) }

    # Most likely limit, first
    $top = if ($onBattery) { 'Running on battery - plug in.' }
           elseif ($cap -gt 0 -and $maxHz -and $cap -le $maxHz) { "Fortnite's frame cap ($cap FPS)." }
           elseif ($vsync) { 'V-Sync in Fortnite.' }
           elseif ($onIgpu) { 'Fortnite may be running on the built-in graphics chip.' }
           elseif ($live -and $live.Gpu -ge 90 -and $heavy.Count) { 'Graphics card at full load with heavy Fortnite settings.' }
           elseif ($live -and $live.Gpu -ge 0 -and $live.Gpu -lt 90) { 'Not the graphics card: processor, a frame limit in NVIDIA/AMD software, or the laptop performance mode.' }
           elseif ($heavy.Count) { 'Heavy Fortnite graphics settings (if the graphics card is the limit).' }
           else { 'Nothing obvious found. Run PC Check while Fortnite is open for a live reading.' }
    $r.Insert(0, (New-LioFpsItem 'info' 'MOST LIKELY LIMIT' $top 'Details below. This check only reads settings - it changes nothing.' $null))
    return $r.ToArray()
}

# Support report: one file with PC Check, FPS check and recent logs. Account name, account ID, PC name and
# profile path are replaced so it is safe to share. This is the only thing here that writes a file.
function Protect-LioReportText([string]$text) {
    $meName = try { [Security.Principal.WindowsIdentity]::GetCurrent().Name } catch { '' }
    $names = @($env:COMPUTERNAME, $env:USERNAME, ($meName -split '\\')[-1], ([string]$script:Ctx.UserName -split '\\')[-1]) | Where-Object { $_ -and $_.Length -ge 2 } | Select-Object -Unique
    foreach ($p in @($script:Ctx.ProfilePath, $env:USERPROFILE) | Where-Object { $_ } | Select-Object -Unique) { $text = $text -replace [regex]::Escape($p), '<your profile>' }
    $text = $text -replace 'S-1-5-21-[\d-]+', '<account id>'
    foreach ($n in $names) { $text = $text -replace ('(?i)\b' + [regex]::Escape($n) + '\b'), '<name>' }
    return $text
}
function New-LioSupportReport($LogDir, $Packs, $Folder) {
    $l = New-Object System.Collections.Generic.List[string]
    $l.Add("VOID GAMING TWEAKS SUPPORT REPORT - version $script:LioVersion - $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
    $l.Add('Your Windows account name, account ID, PC name and profile folder were removed from this file.')
    $l.Add('')
    $l.Add('=== BACKUP OF ORIGINAL SETTINGS')
    $l.Add("State: $script:BackupState$(if ($script:BackupLegacy) { ' (older format)' })")
    if ($script:BackupProblem) { $l.Add("Problem: $script:BackupProblem") }
    if ($script:BackupCopy) { $l.Add("Support copy: $([IO.Path]::GetFileName($script:BackupCopy))") }
    $copies = @(Get-ChildItem -LiteralPath ([IO.Path]::GetDirectoryName($script:BackupFile)) -Filter "$([IO.Path]::GetFileNameWithoutExtension($script:BackupFile)).unreadable-*.json" -File -ErrorAction SilentlyContinue | ForEach-Object Name)
    if ($copies.Count) { $l.Add("Support copies kept: $($copies -join ', ')") }
    foreach ($n in @($script:BackupNotes)) { $l.Add("Note: $n") }
    $l.Add('')
    $l.Add('=== PC CHECK'); foreach ($i in @(Get-LioPcCheck)) { $l.Add("[$($i.Level)] $($i.Text)") }
    if (@($Packs) -contains 'fps') { $l.Add(''); $l.Add('=== WHAT LIMITS FORTNITE FPS'); foreach ($i in @(Get-LioFpsCheck)) { $l.Add("[$($i.Level)] $($i.Text)") } }
    foreach ($f in @(Get-ChildItem -LiteralPath $LogDir -Filter 'lio-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3)) {
        $l.Add(''); $l.Add("=== LOG $($f.Name)")
        foreach ($x in @(Get-Content -LiteralPath $f.FullName -Tail 600 -ErrorAction SilentlyContinue)) { $l.Add($x) }
    }
    $text = Protect-LioReportText ($l -join "`r`n")
    if (-not (Test-Path -LiteralPath $Folder)) { $Folder = $LogDir }
    $file = Join-Path $Folder ("Void Gaming Tweaks report {0}.txt" -f (Get-Date -Format 'yyyy-MM-dd HHmm'))
    [System.IO.File]::WriteAllText($file, $text, (New-Object System.Text.UTF8Encoding($true)))
    return $file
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

# =====================================================================
#  OPTIMIZATION CENTER (FPS Boost, Network Boost, PC Health Check)
#  Scans here are READ-ONLY. Changes still go through Invoke-LioApply /
#  Invoke-LioUndo above (backup -> apply -> verify -> undo), one at a time,
#  only after the app has shown the explanation and the user said Yes.
# =====================================================================

# Plain-language explanation of every optimization, shown before it is applied
$script:LioExplain = @{
    'refresh-rate'          = @{ What = 'Nothing. Void Gaming Tweaks only checks whether each monitor runs at the highest refresh rate it supports, and never changes it.'; Where = 'You change it yourself in Settings > System > Display > Advanced display.'; Risk = 'None from Void Gaming Tweaks. When you change it in Windows, Windows shows a keep-or-revert prompt.' }
    'power-plan'            = @{ What = 'Switches Windows to a high-performance power plan or the Best performance power mode.'; Where = 'Windows power settings.'; Risk = 'Low. Uses more power and on laptops more heat and fan noise. Battery life is shorter while it is on.' }
    'fortnite-gpu'          = @{ What = 'Tells Windows to run Fortnite on your strongest graphics card (matters on PCs with two graphics chips).'; Where = 'Settings > System > Display > Graphics, for Fortnite only.'; Risk = 'Very low. Uses more power on laptops.' }
    'fortnite-settings'     = @{ What = "Changes Fortnite's own video settings (V-Sync off, motion blur off, frame cap to your screen's rate, and lower heavy effects depending on the preset). Never lowers your frame cap."; Where = "Fortnite's settings file (the same settings as its menu), only while Fortnite is closed. A copy of the file is kept."; Risk = 'Low. The game may look less detailed with the Smooth or Max FPS presets.' }
    'windowed-opt'          = @{ What = 'Turns on Windows optimizations for windowed and borderless games.'; Where = 'Windows graphics settings (your account).'; Risk = 'Very low.' }
    'game-dvr'              = @{ What = 'Stops Xbox Game Bar recording gameplay in the background.'; Where = 'Windows gaming settings (your account).'; Risk = 'Very low. Game Bar clips (Win+Alt+R) stop working until you undo it.' }
    'game-mode'             = @{ What = 'Turns on Windows Game Mode, which gives your game priority and pauses some background work.'; Where = 'Settings > Gaming > Game Mode.'; Risk = 'Very low.' }
    'gpu-scheduling'        = @{ What = 'Turns on hardware-accelerated GPU scheduling (supported graphics cards, Windows 10 2004 or newer).'; Where = 'Windows graphics settings. Needs a restart.'; Risk = 'Low. On a few older drivers it can cause stutter; Undo turns it off again.' }
    'visual-effects'        = @{ What = 'Reduces window animations and transparency so Windows feels snappier.'; Where = 'Windows appearance settings (your account).'; Risk = 'Very low. Windows looks a little plainer.' }
    'windows-tips'          = @{ What = 'Turns off Windows tips, suggestions and "finish setting up" pop-ups.'; Where = 'Windows notification settings (your account).'; Risk = 'None for performance or security.' }
    'temp-clean'            = @{ What = "Deletes Void Gaming Tweaks' own old log files. Never touches your files, Windows Temp folders or any backup."; Where = 'C:\ProgramData\LioTweaks only.'; Risk = 'None. (Cannot be undone, but only Void Gaming Tweaks files are removed.)' }
    'usb-suspend'           = @{ What = 'Stops Windows putting USB devices (mouse, keyboard, controller) to sleep to save power.'; Where = 'Power plan setting.'; Risk = 'Very low. Slightly more power use.' }
    'mouse-accel'           = @{ What = "Turns off 'Enhance pointer precision' so the cursor moves the same distance for the same hand movement."; Where = 'Settings > Bluetooth & devices > Mouse (your account).'; Risk = 'None. The desktop cursor may feel different for a day.' }
    'keyboard-repeat'       = @{ What = 'Sets the shortest delay and fastest speed for held keys.'; Where = 'Control Panel > Keyboard (your account).'; Risk = 'None. Held keys repeat sooner when typing.' }
    'accessibility-popups'  = @{ What = 'Stops the Sticky Keys / Filter Keys pop-up when you press Shift five times. If you use Sticky Keys it stays on.'; Where = 'Accessibility settings (your account).'; Risk = 'None.' }
    'nic-power'             = @{ What = 'Stops Windows turning off your network adapter to save power.'; Where = 'Device Manager > network adapter > Power Management. Needs a restart.'; Risk = 'Very low. Slightly more power use on laptops.' }
    'delivery-optimization' = @{ What = 'Stops Windows Update uploading updates to other PCs over your connection. Windows still downloads and installs every update.'; Where = 'Windows Update delivery settings.'; Risk = 'None for security. Updates are still installed.' }
    'network-throttling'    = @{ What = 'Turns off a Windows limit on network traffic while media plays.'; Where = 'Windows multimedia settings. Needs a restart.'; Risk = 'Very low.' }
    'flush-dns'             = @{ What = "Clears Windows' saved list of website addresses so it looks them up fresh."; Where = 'Windows DNS cache.'; Risk = 'None. Websites may load a fraction slower the first time.' }
    'dns-cloudflare'        = @{ What = 'Uses Cloudflare DNS (1.1.1.1) to look up website and game server addresses instead of your internet provider.'; Where = 'Network adapter DNS settings.'; Risk = 'Low. Does not change ping to game servers; can help if your provider DNS is slow or failing. Some school or work networks require their own DNS.' }
}
function Get-LioExplanation($T) {
    $e = $script:LioExplain[$T.Id]
    if (-not $e) { return $null }
    $l = @("$($T.Name)", '', "What it changes: $($e.What)", "Where: $($e.Where)")
    if ($T.Why) { $l += "Why: $($T.Why)" }
    $l += "Risk: $($e.Risk)"
    $l += $(if ($T.Restart) { 'Restart: needed before it takes full effect.' } else { 'Restart: not needed.' })
    $l += $(if ($T.Id -eq 'temp-clean') { 'Undo: not needed (only Void Gaming Tweaks files are removed).' } else { 'Undo: Void Gaming Tweaks saves the current value first. Click Undo on this item (or Undo All) to put it back.' })
    $l += 'Never touched: antivirus, Windows Defender, firewall, Windows Update security, UAC, anti-cheat or game files.'
    return ($l -join "`r`n")
}

# Presets: which optimizations each one turns on. Only items in the customer's pack are used.
function Get-LioPresets {
    $bal = @('game-mode', 'game-dvr', 'windowed-opt', 'fortnite-gpu', 'fortnite-settings', 'windows-tips', 'temp-clean')
    $perf = $bal + @('power-plan', 'gpu-scheduling', 'visual-effects', 'usb-suspend')
    $comp = $perf + @('mouse-accel', 'keyboard-repeat', 'accessibility-popups', 'nic-power', 'delivery-optimization', 'network-throttling', 'flush-dns')
    return [ordered]@{
        balanced    = @{ Name = 'Balanced Gaming'; Fortnite = 'keep'; Ids = $bal; Text = 'Safe everyday changes. Keeps your Fortnite graphics; only fixes frame cap, V-Sync and blur. No power plan change.' }
        performance = @{ Name = 'Performance Mode'; Fortnite = 'smooth'; Ids = $perf; Text = 'Balanced plus high-performance power, GPU scheduling, fewer animations and awake USB devices. Lowers heavy Fortnite effects, keeps textures.' }
        competitive = @{ Name = 'Competitive Gaming'; Fortnite = 'maxfps'; Ids = $comp; Text = 'Performance plus input and network settings (mouse acceleration off, fast key repeat, network adapter awake). Lowest Fortnite graphics.' }
    }
}
function Select-LioPreset($Tweaks, [string]$PresetId) {
    $p = (Get-LioPresets)[$PresetId]
    if (-not $p) { throw "Unknown preset '$PresetId'" }
    $have = @($Tweaks | ForEach-Object Id)
    foreach ($t in $Tweaks) { $t.Selected = ($p.Ids -contains $t.Id) -and $t.State -ne 'Unsupported' -and -not $t.CheckOnly }
    return @{
        Name = $p.Name; Fortnite = $p.Fortnite
        Selected = @($Tweaks | Where-Object Selected | ForEach-Object Id)
        NotInPack = @($p.Ids | Where-Object { $have -notcontains $_ })
    }
}

# ---- small read wrappers (replaced by fakes in the simulated tests) ----
function Get-LioCim($Class, $Namespace = 'root/cimv2') { @(Get-CimInstance -ClassName $Class -Namespace $Namespace -ErrorAction Stop) }
function Get-LioProcessList { @(Get-Process -ErrorAction SilentlyContinue) }
function Get-LioWifiText { Invoke-LioNative 'netsh.exe' @('wlan', 'show', 'interfaces') }
function Test-LioPing($Target) {
    try {
        $r = Test-Connection -ComputerName $Target -Count 1 -ErrorAction Stop
        $t = if ($r.PSObject.Properties['ResponseTime']) { $r.ResponseTime } else { $r.Latency }
        return [int]$t
    } catch { return $null }
}
function Get-LioGateway {
    try { $g = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric | Select-Object -First 1); if ($g.Count -and $g[0].NextHop -ne '0.0.0.0') { return [string]$g[0].NextHop } } catch { }
    return $null
}

function New-LioReading($Key, $Label, $Value, $Status, $Note) { [pscustomobject]@{ Key = $Key; Label = $Label; Value = $Value; Status = $Status; Note = $Note } }
$script:NotReadable = 'Not available on this PC'

# PC Health Check - READ ONLY
function Get-LioHealth([int]$Samples = 3) {
    $r = New-Object System.Collections.Generic.List[object]
    # Windows version
    try {
        $os = (Get-LioCim 'Win32_OperatingSystem')[0]
        $r.Add((New-LioReading 'windows' 'Windows' "$($os.Caption) (build $($os.BuildNumber))" $(if ($os.Caption -match 'Windows 10') { 'warn' } else { 'ok' }) $(if ($os.Caption -match 'Windows 10') { 'Windows 10 no longer gets free security updates. Upgrade to Windows 11 if your PC supports it.' } else { $null })))
    } catch { $os = $null; $r.Add((New-LioReading 'windows' 'Windows' $script:NotReadable 'unavailable' $null)) }

    # CPU
    try {
        $name = try { ((Get-LioCim 'Win32_Processor')[0].Name -replace '\s+', ' ').Trim() } catch { 'Processor' }
        $vals = @(); for ($i = 0; $i -lt $Samples; $i++) {
            $p = @(Get-LioCim 'Win32_PerfFormattedData_PerfOS_Processor' | Where-Object Name -eq '_Total')
            if ($p.Count) { $vals += [int]$p[0].PercentProcessorTime }
            if ($i -lt $Samples - 1) { Start-Sleep -Milliseconds 500 }
        }
        if (-not $vals.Count) { throw 'no counter' }
        $cpu = [int](($vals | Measure-Object -Average).Average)
        $r.Add((New-LioReading 'cpu' 'CPU usage' "$cpu% ($name)" $(if ($cpu -ge 80) { 'warn' } else { 'ok' }) $(if ($cpu -ge 80) { 'Your processor is busy even before a game starts. See Background processes below.' } else { $null })))
    } catch { $r.Add((New-LioReading 'cpu' 'CPU usage' $script:NotReadable 'unavailable' 'Windows did not return processor counters.')) }

    # GPU (3D engine load per graphics chip, from Windows' own counters)
    try {
        $e = @(Get-LioCim 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine' | Where-Object { $_.Name -like '*engtype_3D' })
        if (-not $e.Count) { throw 'no counter' }
        $by = @{}; foreach ($x in $e) { $l = if ($x.Name -match 'luid_0x[0-9A-Fa-f]+_0x[0-9A-Fa-f]+') { $Matches[0] } else { 'gpu' }; $by[$l] = [int]$by[$l] + [int]$x.UtilizationPercentage }
        $gpu = [math]::Min(100, [int]($by.Values | Measure-Object -Maximum).Maximum)
        $names = try { (@(Get-LioCim 'Win32_VideoController' | ForEach-Object Name) -join ' + ') } catch { '' }
        $r.Add((New-LioReading 'gpu' 'GPU usage' "$gpu%$(if ($names) { " ($names)" })" 'ok' 'Measured while nothing is in the foreground. Open your game and scan again to see its load.'))
    } catch { $r.Add((New-LioReading 'gpu' 'GPU usage' $script:NotReadable 'unavailable' 'Windows did not return graphics counters (needs Windows 10 1709+ and a WDDM 2.0 graphics driver).')) }

    # RAM
    try {
        if (-not $os) { throw 'no os' }
        $total = [double]$os.TotalVisibleMemorySize; $free = [double]$os.FreePhysicalMemory
        $pct = [int][math]::Round(100 - ($free / $total * 100)); $gb = [math]::Round($total / 1MB, 1)
        $st = if ($pct -ge 85 -or $gb -lt 8) { 'warn' } else { 'ok' }
        $note = if ($pct -ge 85) { 'Memory is nearly full. Close browsers and apps you are not using before playing.' } elseif ($gb -lt 12) { '16 GB is recommended for modern games.' } else { $null }
        $r.Add((New-LioReading 'ram' 'RAM usage' "$pct% of $gb GB" $st $note))
    } catch { $r.Add((New-LioReading 'ram' 'RAM usage' $script:NotReadable 'unavailable' $null)) }

    # Storage (every fixed drive)
    try {
        $disks = @(Get-LioCim 'Win32_LogicalDisk' | Where-Object { [int]$_.DriveType -eq 3 -and [double]$_.Size -gt 0 })
        if (-not $disks.Count) { throw 'none' }
        foreach ($d in $disks) {
            $freePct = [int][math]::Round([double]$d.FreeSpace / [double]$d.Size * 100)
            $r.Add((New-LioReading "disk-$($d.DeviceID)" "Storage $($d.DeviceID)" ("{0} GB free of {1} GB ({2}% free)" -f [math]::Round($d.FreeSpace / 1GB), [math]::Round($d.Size / 1GB), $freePct) $(if ($freePct -lt 15) { 'warn' } else { 'ok' }) $(if ($freePct -lt 15) { 'Less than 15% free. Free up space (Settings > System > Storage) so Windows and game updates have room.' } else { $null })))
        }
    } catch { $r.Add((New-LioReading 'disk' 'Storage' $script:NotReadable 'unavailable' $null)) }

    # Temperature: only Windows' ACPI thermal zones are readable without vendor tools. Many PCs don't report them.
    $temps = @()
    try { foreach ($z in @(Get-LioCim 'Win32_PerfFormattedData_Counters_ThermalZoneInformation')) { $k = [double]$z.HighPrecisionTemperature / 10; if ($k -le 0) { $k = [double]$z.Temperature }; $c = [math]::Round($k - 273.15) ; if ($c -gt 5 -and $c -lt 115) { $temps += $c } } } catch { }
    if (-not $temps.Count) { try { foreach ($z in @(Get-LioCim 'MSAcpi_ThermalZoneTemperature' 'root/wmi')) { $c = [math]::Round([double]$z.CurrentTemperature / 10 - 273.15); if ($c -gt 5 -and $c -lt 115) { $temps += $c } } } catch { } }
    if ($temps.Count) {
        $max = ($temps | Measure-Object -Maximum).Maximum
        $r.Add((New-LioReading 'temp' 'Temperature' "$max C (hottest of $($temps.Count) Windows thermal zone(s))" $(if ($max -ge 90) { 'warn' } else { 'ok' }) 'This is a motherboard/ACPI sensor, not the exact CPU core or graphics card temperature. For those, use your graphics app (NVIDIA App, AMD Software) or Task Manager > Performance > GPU.'))
    } else { $r.Add((New-LioReading 'temp' 'Temperature' $script:NotReadable 'unavailable' "This PC doesn't share temperatures with Windows. Task Manager > Performance > GPU shows the graphics card temperature on many PCs.")) }

    # Startup apps (read-only list)
    try {
        $s = @(Get-LioCim 'Win32_StartupCommand' | Where-Object { $_.Name } | Sort-Object Name -Unique)
        $names = @($s | ForEach-Object { [string]$_.Name })
        $r.Add((New-LioReading 'startup' 'Startup apps' $(if ($names.Count) { "$($names.Count): $(($names | Select-Object -First 12) -join ', ')$(if ($names.Count -gt 12) { ', ...' })" } else { 'None found' }) $(if ($names.Count -gt 10) { 'warn' } else { 'ok' }) 'Apps that start with Windows keep using memory and processor. Turn off the ones you do not need in Task Manager > Startup apps (Void Gaming Tweaks only shows them; it does not turn them off).'))
    } catch { $r.Add((New-LioReading 'startup' 'Startup apps' $script:NotReadable 'unavailable' $null)) }

    # Background processes (top by memory and by processor time)
    try {
        $sys = '^(System|Idle|Memory Compression|Registry|svchost|csrss|wininit|services|lsass|smss|winlogon|fontdrvhost|dwm|MsMpEng|NisSrv|SecurityHealthService)$'
        $ps = @(Get-LioProcessList | Where-Object { $_.ProcessName -notmatch $sys })
        $mem = @($ps | Sort-Object WorkingSet64 -Descending | Select-Object -First 6 | ForEach-Object { "$($_.ProcessName) ($([math]::Round($_.WorkingSet64 / 1MB)) MB)" })
        $r.Add((New-LioReading 'processes' 'Background processes' "$(@(Get-LioProcessList).Count) running. Most memory: $($mem -join ', ')" 'info' 'Close apps you are not using before playing (Task Manager > Processes). Void Gaming Tweaks never closes apps for you.'))
    } catch { $r.Add((New-LioReading 'processes' 'Background processes' $script:NotReadable 'unavailable' $null)) }

    # Laptop on battery
    try { if (Test-LioOnBattery) { $r.Add((New-LioReading 'battery' 'Power' 'Running on battery' 'warn' 'Laptops slow down on battery. Plug in the charger before gaming.')) } } catch { }
    return $r.ToArray()
}

# FPS scan: hardware + health readings + what limits FPS, turned into a short list of likely bottlenecks
function Get-LioBottlenecks($Health, $Fps) {
    $out = @()
    foreach ($h in @($Health)) { if ($h.Status -eq 'warn') { $out += "$($h.Label): $($h.Value). $($h.Note)" } }
    foreach ($i in @($Fps)) { if ($i.Level -eq 'warn') { $out += [string]$i.Text } }
    return $out
}

# Network: which connection is in use (READ ONLY)
function Get-LioNetworkInfo {
    $info = [ordered]@{ Type = 'Unknown'; Adapter = $null; LinkSpeed = $null; Signal = $null; Band = $null; Radio = $null; Gateway = $null; Note = $null }
    try {
        $up = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
        $wired = @($up | Where-Object { $_.MediaType -eq '802.3' -and $_.InterfaceDescription -notmatch 'Wi-?Fi|Wireless|802\.11' })
        $wifi = @($up | Where-Object { $_.MediaType -match '802\.11|Wireless' -or $_.InterfaceDescription -match 'Wi-?Fi|Wireless|802\.11' })
        if ($wired.Count) { $info.Type = 'Ethernet'; $a = $wired[0] } elseif ($wifi.Count) { $info.Type = 'Wi-Fi'; $a = $wifi[0] } elseif ($up.Count) { $info.Type = 'Other'; $a = $up[0] } else { $info.Type = 'None'; $a = $null }
        if ($a) { $info.Adapter = [string]$a.InterfaceDescription; $info.LinkSpeed = [string]$a.LinkSpeed }
    } catch { $info.Note = 'Could not read network adapters.' }
    if ($info.Type -eq 'Wi-Fi') {
        try {
            $txt = @(Get-LioWifiText) -join "`n"
            if ($txt -match '(?m)^\s*Signal\s*:\s*(\d+)\s*%') { $info.Signal = [int]$Matches[1] }
            if ($txt -match '(?m)^\s*Radio type\s*:\s*(.+)$') { $info.Radio = $Matches[1].Trim() }
            if ($txt -match '(?m)^\s*Band\s*:\s*(.+)$') { $info.Band = $Matches[1].Trim() }
            elseif ($txt -match '(?m)^\s*Channel\s*:\s*(\d+)') { $ch = [int]$Matches[1]; $info.Band = if ($ch -le 14) { '2.4 GHz' } elseif ($ch -le 177) { '5 GHz' } else { $null } }
        } catch { }
    }
    $info.Gateway = Get-LioGateway
    return [pscustomobject]$info
}

# Network test: internet (and the router, if known) - ping, jitter, packet loss. READ ONLY.
function Measure-LioLink($Target, [int]$Count = 20) {
    $times = @(); for ($i = 0; $i -lt $Count; $i++) { $t = Test-LioPing $Target; if ($null -ne $t) { $times += [int]$t } }
    if (-not $times.Count) { return [pscustomobject]@{ Target = $Target; Ok = $false; Avg = $null; Jitter = $null; Loss = 100; Sent = $Count } }
    $jit = 0; for ($i = 1; $i -lt $times.Count; $i++) { $jit += [math]::Abs($times[$i] - $times[$i - 1]) }
    return [pscustomobject]@{ Target = $Target; Ok = $true; Avg = [int][math]::Round(($times | Measure-Object -Average).Average); Jitter = $(if ($times.Count -gt 1) { [int][math]::Round($jit / ($times.Count - 1)) } else { 0 }); Loss = [int][math]::Round(($Count - $times.Count) / $Count * 100); Sent = $Count }
}
function Get-LioNetworkDiagnosis($Info, $Internet, $Router) {
    $p = @(); $fix = @()
    if (-not $Internet.Ok) {
        $p += 'No reply from the internet test server (1.1.1.1). You may be offline, or your network blocks ping.'
        $fix += 'Check that websites load. If they do, your network blocks ping tests; use the Void Gaming Tweaks website Connection Test instead.'
    } else {
        if ($Internet.Avg -ge 80) { $p += "High ping to the internet: $($Internet.Avg) ms."; $fix += 'High ping usually comes from distance to the server or a busy connection: pick the closest game server region, pause downloads and streaming on other devices, and use Ethernet.' }
        if ($Internet.Jitter -ge 15) { $p += "Unstable ping (jitter $($Internet.Jitter) ms)."; $fix += 'Jitter is usually Wi-Fi interference or other devices using the connection. Use Ethernet, or move closer to the router.' }
        if ($Internet.Loss -gt 0) { $p += "Packet loss to the internet: $($Internet.Loss)%."; $fix += 'Packet loss causes rubber-banding. Restart the router, use Ethernet, and if it continues contact your internet provider.' }
    }
    if ($Router -and $Router.Ok -and ($Router.Loss -gt 0 -or $Router.Jitter -ge 10 -or $Router.Avg -ge 10)) {
        $p += "Your home network itself is unstable (router: $($Router.Avg) ms, jitter $($Router.Jitter) ms, loss $($Router.Loss)%)."
        $fix += 'The problem is between this PC and your router, not your internet provider. Ethernet, or a closer/less crowded Wi-Fi band, fixes this.'
    } elseif ($Router -and $Router.Ok -and $Internet.Ok -and ($Internet.Loss -gt 0 -or $Internet.Jitter -ge 15)) {
        $p += 'Your home network looks fine, so the problem is past your router (internet provider or the route to the server).'
    }
    if ($Info.Type -eq 'Wi-Fi') {
        $fix += 'Ethernet is the biggest single fix for lag spikes. Powerline or mesh Ethernet ports work if a cable cannot reach.'
        if ($null -ne $Info.Signal -and $Info.Signal -lt 60) { $p += "Weak Wi-Fi signal ($($Info.Signal)%)."; $fix += 'Move closer to the router, or remove walls and metal objects between them.' }
        if ($Info.Band -match '2\.4') { $p += 'Connected on the 2.4 GHz Wi-Fi band.'; $fix += 'Connect to the 5 GHz (or 6 GHz) network if your router has one: less interference, lower ping.' }
    }
    if ($Info.Type -eq 'Ethernet' -and $Info.LinkSpeed -match '^\s*(10|100)\s*Mbps') { $p += "Ethernet link is only $($Info.LinkSpeed)."; $fix += 'Try another cable (Cat5e or newer) or router port; gigabit links show 1 Gbps.' }
    if (-not $p.Count) { $p += 'No connection problems found in this test.' }
    return [pscustomobject]@{ Problems = $p; Fixes = $fix }
}

# =====================================================================
#  UPDATES - only when the user clicks "Check for Updates". Reads one small public
#  file from the Void Gaming Tweaks website. Never downloads or installs anything.
# =====================================================================
$script:UpdateUrl = 'https://liostweaks.netlify.app/app-version.json'
$script:SiteRoot = 'https://liostweaks.netlify.app/'
function Get-LioWebJson($Url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    return Invoke-RestMethod -Uri $Url -TimeoutSec 15 -UseBasicParsing -Headers @{ 'Cache-Control' = 'no-cache' }
}
function Test-LioVersionText($v) { return ([string]$v -match '^\d{1,3}\.\d{1,3}\.\d{1,4}$') }
function Get-LioUpdateInfo([string]$Url = $script:UpdateUrl) {
    $cur = $script:LioVersion
    $r = [ordered]@{ Ok = $false; Current = $cur; Latest = $null; Newer = $false; WhatsNew = @(); Released = $null; Page = ($script:SiteRoot + '#/download'); Error = $null }
    try { $j = Get-LioWebJson $Url } catch {
        $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch { }
        $r.Error = if ($code -ge 400) { "The Void Gaming Tweaks website answered, but the update information isn't available there yet (error $code). Try again later." } else { "Couldn't reach the Void Gaming Tweaks website to check for updates. Check your internet connection and try again." }
        return [pscustomobject]$r
    }
    if (-not $j -or $j.app -ne 'Lio Tweaks Optimizer' -or -not $j.latest -or -not (Test-LioVersionText $j.latest.version)) { $r.Error = 'The update information from the website was not in the expected format.'; return [pscustomobject]$r }
    if ($j.latest.tested -ne $true) { $r.Error = 'The website has no tested release information yet.'; return [pscustomobject]$r }
    $r.Ok = $true
    $r.Latest = [string]$j.latest.version
    $r.Newer = ([version]$r.Latest -gt [version]$cur)
    $r.WhatsNew = @(@($j.latest.whatsNew) | Where-Object { $_ } | Select-Object -First 20 | ForEach-Object { $t = [string]$_; if ($t.Length -gt 300) { $t.Substring(0, 300) } else { $t } })
    if ($j.latest.released -and [string]$j.latest.released -match '^\d{4}-\d{2}-\d{2}$') { $r.Released = [string]$j.latest.released }
    # Only ever open a page on the Void Gaming Tweaks website
    if ($j.downloadPage -and ([string]$j.downloadPage).StartsWith($script:SiteRoot)) { $r.Page = [string]$j.downloadPage }
    return [pscustomobject]$r
}
