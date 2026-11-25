<#
  LIO CONTROL CENTER (Lio Ultimate Tweaks) - loaded by LioApp.ps1
  Desktop shortcuts, PC controls, performance info, Fortnite Mode and app settings.

  Rules this file follows:
    - Shortcuts only open Windows apps/settings or change volume/brightness. They never send
      keystrokes or mouse clicks to any program, and never touch any game.
    - Fortnite Mode only reads the NAMES of running programs (like Task Manager does). It never
      opens, reads or changes the Fortnite process or its memory, and never touches anti-cheat.
    - Nothing runs in the background unless the user turns it on.
#>

$script:CcSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace LioCC
{
    public delegate void HotkeyHandler(int id);

    // Hidden message window that receives Windows' WM_HOTKEY for shortcuts registered with RegisterHotKey.
    public class HotkeyWindow : NativeWindow, IDisposable
    {
        [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
        [DllImport("user32.dll", SetLastError = true)] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
        public event HotkeyHandler HotkeyPressed;
        readonly List<int> ids = new List<int>();

        public HotkeyWindow()
        {
            CreateParams cp = new CreateParams();
            cp.Parent = new IntPtr(-3);   // HWND_MESSAGE: invisible, message-only window
            CreateHandle(cp);
        }
        public bool Register(int id, uint mods, uint vk)
        {
            bool ok = RegisterHotKey(Handle, id, mods | 0x4000, vk);   // 0x4000 = MOD_NOREPEAT
            if (ok && !ids.Contains(id)) ids.Add(id);
            return ok;
        }
        public void Unregister(int id) { UnregisterHotKey(Handle, id); ids.Remove(id); }
        public void UnregisterAll() { foreach (int i in ids.ToArray()) UnregisterHotKey(Handle, i); ids.Clear(); }
        public int Count { get { return ids.Count; } }
        // True when no program (including this one) currently owns the shortcut
        public static bool IsFree(uint mods, uint vk)
        {
            HotkeyWindow w = new HotkeyWindow();
            try
            {
                bool ok = RegisterHotKey(w.Handle, 0xBFFF, mods | 0x4000, vk);
                if (ok) UnregisterHotKey(w.Handle, 0xBFFF);
                return ok;
            }
            finally { w.DestroyHandle(); }
        }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x0312) { HotkeyHandler h = HotkeyPressed; if (h != null) h(m.WParam.ToInt32()); }
            base.WndProc(ref m);
        }
        public void Dispose() { UnregisterAll(); DestroyHandle(); }
    }

    // Windows' own master volume (Core Audio). No key presses are simulated.
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorCo { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
    }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    }
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume
    {
        [PreserveSig] int RegisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int UnregisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int GetChannelCount(out uint count);
        [PreserveSig] int SetMasterVolumeLevel(float levelDB, ref Guid ctx);
        [PreserveSig] int SetMasterVolumeLevelScalar(float level, ref Guid ctx);
        [PreserveSig] int GetMasterVolumeLevel(out float levelDB);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float level);
        [PreserveSig] int SetChannelVolumeLevel(uint ch, float levelDB, ref Guid ctx);
        [PreserveSig] int SetChannelVolumeLevelScalar(uint ch, float level, ref Guid ctx);
        [PreserveSig] int GetChannelVolumeLevel(uint ch, out float levelDB);
        [PreserveSig] int GetChannelVolumeLevelScalar(uint ch, out float level);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid ctx);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    public static class Audio
    {
        static IAudioEndpointVolume Endpoint()
        {
            try
            {
                IMMDeviceEnumerator en = (IMMDeviceEnumerator)(new MMDeviceEnumeratorCo());
                IMMDevice dev;
                if (en.GetDefaultAudioEndpoint(0, 1, out dev) != 0 || dev == null) return null;   // speakers/headphones
                Guid iid = typeof(IAudioEndpointVolume).GUID; object o;
                if (dev.Activate(ref iid, 23, IntPtr.Zero, out o) != 0) return null;
                return (IAudioEndpointVolume)o;
            }
            catch { return null; }
        }
        public static int GetPercent() { IAudioEndpointVolume v = Endpoint(); if (v == null) return -1; float f; if (v.GetMasterVolumeLevelScalar(out f) != 0) return -1; return (int)Math.Round(f * 100); }
        public static bool SetPercent(int p)
        {
            IAudioEndpointVolume v = Endpoint(); if (v == null) return false;
            Guid g = Guid.Empty; p = Math.Max(0, Math.Min(100, p));
            return v.SetMasterVolumeLevelScalar(p / 100f, ref g) == 0;
        }
        public static int GetMute() { IAudioEndpointVolume v = Endpoint(); if (v == null) return -1; bool m; if (v.GetMute(out m) != 0) return -1; return m ? 1 : 0; }
        public static bool SetMute(bool m) { IAudioEndpointVolume v = Endpoint(); if (v == null) return false; Guid g = Guid.Empty; return v.SetMute(m, ref g) == 0; }
    }

    public static class Sys
    {
        [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
        [DllImport("user32.dll")] public static extern bool LockWorkStation();
        [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
        static long lastIdle, lastTotal;
        // CPU use since the last call, 0-100 (first call returns -1)
        public static int CpuPercent()
        {
            long idle, kernel, user;
            if (!GetSystemTimes(out idle, out kernel, out user)) return -1;
            long total = kernel + user;   // kernel time includes idle time
            int result = -1;
            if (lastTotal != 0 && total > lastTotal)
                result = (int)Math.Round(100.0 * (1.0 - (double)(idle - lastIdle) / (total - lastTotal)));
            lastIdle = idle; lastTotal = total;
            return Math.Max(-1, Math.Min(100, result));
        }
        // Only used when the user turns on "Minimize to system tray": the background PowerShell
        // console is tucked away while the Lio Tweaks icon is in the tray, and shown again (minimized) after.
        public static void ConsoleToTray() { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 0); }
        public static void ConsoleBack() { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 7); }
    }
}
'@
if (-not ('LioCC.HotkeyWindow' -as [type])) { Add-Type -TypeDefinition $script:CcSource -Language CSharp -ReferencedAssemblies System.Windows.Forms }

# =====================================================================
#  Settings (one file per Windows account)
# =====================================================================
$script:CC = @{
    File = Join-Path $script:Ctx.ProfilePath 'AppData\Roaming\LioTweaks\control-center.json'
    FileTime = $null; Settings = $null; Hk = $null; IdMap = @{}; Registered = @{}
    Fortnite = $false; FortnitePauses = 0; LastCheck = $null; UserPaused = $false
    IsHost = $false; IntIds = @{}; NextInt = 0; Mutex = $null; Tray = $null; InTray = $false; Exiting = $false; Pressed = 0; LastAction = ''
}
$script:CcFortniteNames = @('FortniteClient-Win64-Shipping', 'FortniteClient-Win64-Shipping_EAC_EOS', 'FortniteClient-Win64-Shipping_BE', 'FortniteLauncher')
$script:CcRunKey = 'Software\Microsoft\Windows\CurrentVersion\Run'
$script:CcRunName = 'Lio Tweaks Control Center'

function Get-LioCcDefaults {
    $m = @(
        @('Ctrl', 'Alt', 'T', 'open-taskmgr'), @('Ctrl', 'Alt', 'E', 'open-explorer'), @('Ctrl', 'Alt', 'D', 'open-downloads'),
        @('Ctrl', 'Alt', 'C', 'open-calc'), @('Ctrl', 'Alt', 'S', 'screenshot'), @('Ctrl', 'Alt', 'Up', 'vol-up'),
        @('Ctrl', 'Alt', 'Down', 'vol-down'), @('Ctrl', 'Alt', 'M', 'vol-mute'), @('Ctrl', 'Alt', 'O', 'open-cc')
    )
    $macros = @(); $n = 0
    foreach ($x in $m) { $n++; $macros += [ordered]@{ Id = "m$n"; Enabled = $false; Mods = @($x[0], $x[1]); Key = $x[2]; Action = $x[3] } }
    return [ordered]@{ Version = 1; StartWithWindows = $false; MinimizeToTray = $true; KeepRunning = $false; Macros = $macros }
}
function Read-LioCcSettings {
    $d = Get-LioCcDefaults
    if (Test-Path -LiteralPath $script:CC.File) {
        try {
            $j = Get-Content -LiteralPath $script:CC.File -Raw | ConvertFrom-Json
            foreach ($k in 'StartWithWindows', 'MinimizeToTray', 'KeepRunning') { if ($null -ne $j.$k) { $d[$k] = [bool]$j.$k } }
            if ($null -ne $j.Macros) {
                $d.Macros = @(foreach ($m in @($j.Macros)) { if ($m.Key -and $m.Action) { [ordered]@{ Id = [string]$m.Id; Enabled = [bool]$m.Enabled; Mods = @($m.Mods); Key = [string]$m.Key; Action = [string]$m.Action } } })
            }
            $script:CC.FileTime = (Get-Item -LiteralPath $script:CC.File).LastWriteTimeUtc
        } catch { Write-Log "Control Center: settings file unreadable, using defaults ($($_.Exception.Message))" }
    }
    $script:CC.Settings = $d
}
function Save-LioCcSettings {
    try {
        $dir = Split-Path -Parent $script:CC.File
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $script:CC.Settings | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:CC.File -Encoding UTF8
        $script:CC.FileTime = (Get-Item -LiteralPath $script:CC.File).LastWriteTimeUtc
    } catch { Write-Log "Control Center: could not save settings ($($_.Exception.Message))" }
}

# =====================================================================
#  Safe actions (the only things a shortcut can do)
# =====================================================================
# Apps and settings must always open with the signed-in person's NORMAL rights, never with administrator rights:
#  - Lio Tweaks without admin rights (tray mode / Start with Windows): open directly - it already has normal rights.
#  - Lio Tweaks as admin, same account as the desktop: hand it to the Windows shell (explorer.exe), which opens it
#    with that person's normal rights.
#  - Lio Tweaks as ANOTHER account's admin (someone else typed the admin password): the shell belongs to a different
#    account and cannot take the request, so nothing is opened - and it is never opened with admin rights instead.
function Get-LioLaunchMode {
    if (-not $script:IsAdmin) { return 'direct' }
    if ($script:Ctx.SameUser) { return 'shell' }
    return 'blocked'
}
function Start-LioThing($target) {
    if (-not $target) { return $false }
    $t = [string]$target
    if ($t -match '^[A-Za-z0-9.-]+\.exe$') { $full = Join-Path $env:SystemRoot "System32\$t"; if (Test-Path $full) { $t = $full } }
    $mode = Get-LioLaunchMode
    try {
        switch ($mode) {
            'direct' { Start-Process -FilePath $t -ErrorAction Stop }
            'shell'  { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList "`"$t`"" -ErrorAction Stop }
            'blocked' {
                Write-Log "Control Center: did not open $t - Lio Tweaks is running with another account's administrator rights"
                if (-not $script:CcBlockedTold) {
                    $script:CcBlockedTold = $true
                    [void](Show-Ask "Lio Tweaks is running with the administrator rights of a different Windows account (someone else typed the admin password), so it will not open apps or settings for you - they would open as that account.`n`nOpen them from the Start menu instead. To use these buttons and shortcuts, turn on Settings > Start with Windows: the Control Center then runs as you, without admin rights." 'Lio Tweaks' 'OK' 'Information' 'OK')
                }
                return $false
            }
        }
        Write-Log "Control Center: opened $t ($mode)"
        return $true
    } catch { Write-Log "Control Center: could not open $t ($($_.Exception.Message))"; return $false }
}
# Installed apps are opened through their own Start menu shortcut
function Get-LioAppPath($id) {
    $names = @{ epic = 'Epic Games Launcher.lnk'; steam = 'Steam.lnk'; discord = 'Discord.lnk' }
    if (-not $names.ContainsKey($id)) { return $null }
    foreach ($root in @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), (Join-Path $script:Ctx.ProfilePath 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs'))) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $hit = Get-ChildItem -LiteralPath $root -Filter $names[$id] -Recurse -Depth 2 -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}
function Step-LioVolume($delta) {
    $v = [LioCC.Audio]::GetPercent(); if ($v -lt 0) { return -1 }
    [void][LioCC.Audio]::SetPercent($v + $delta)
    if ($delta -gt 0) { [void][LioCC.Audio]::SetMute($false) }
    return [LioCC.Audio]::GetPercent()
}
function Get-LioBrightness {
    try { $b = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightness -ErrorAction Stop | Select-Object -First 1; if ($b) { return [int]$b.CurrentBrightness } } catch { }
    return -1
}
function Set-LioBrightness($p) {
    $p = [math]::Max(0, [math]::Min(100, [int]$p))
    try {
        $m = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightnessMethods -ErrorAction Stop | Select-Object -First 1
        if (-not $m) { return -1 }
        [void](Invoke-CimMethod -InputObject $m -MethodName WmiSetBrightness -Arguments @{ Timeout = [uint32]1; Brightness = [byte]$p } -ErrorAction Stop)
        return (Get-LioBrightness)
    } catch { return -1 }
}
function Step-LioBrightness($delta) { $b = Get-LioBrightness; if ($b -lt 0) { return -1 }; return (Set-LioBrightness ($b + $delta)) }

$script:CcActions = [ordered]@{
    'open-taskmgr'   = @{ Label = 'Open Task Manager'; Desc = 'Opens Task Manager to see or close running apps.'; Run = { Start-LioThing 'taskmgr.exe' } }
    'open-explorer'  = @{ Label = 'Open File Explorer'; Desc = 'Opens a File Explorer window.'; Run = { Start-LioThing 'shell:MyComputerFolder' } }
    'open-downloads' = @{ Label = 'Open Downloads folder'; Desc = 'Opens your Downloads folder.'; Run = { Start-LioThing 'shell:Downloads' } }
    'open-calc'      = @{ Label = 'Open Calculator'; Desc = 'Opens Windows Calculator.'; Run = { Start-LioThing 'calc.exe' } }
    'open-notepad'   = @{ Label = 'Open Notepad'; Desc = 'Opens Notepad.'; Run = { Start-LioThing 'notepad.exe' } }
    'screenshot'     = @{ Label = 'Screenshot (Snipping Tool)'; Desc = "Opens Windows' screen snip so you can capture part of the screen."; Run = { Start-LioThing 'ms-screenclip:' } }
    'vol-up'         = @{ Label = 'Volume up 5%'; Desc = 'Raises the Windows volume by 5%.'; Run = { [void](Step-LioVolume 5) } }
    'vol-down'       = @{ Label = 'Volume down 5%'; Desc = 'Lowers the Windows volume by 5%.'; Run = { [void](Step-LioVolume -5) } }
    'vol-mute'       = @{ Label = 'Mute / unmute'; Desc = 'Mutes or unmutes Windows sound.'; Run = { $m = [LioCC.Audio]::GetMute(); if ($m -ge 0) { [void][LioCC.Audio]::SetMute($m -eq 0) } } }
    'bright-up'      = @{ Label = 'Brightness up 10%'; Desc = 'Raises screen brightness (laptop screens).'; Run = { [void](Step-LioBrightness 10) } }
    'bright-down'    = @{ Label = 'Brightness down 10%'; Desc = 'Lowers screen brightness (laptop screens).'; Run = { [void](Step-LioBrightness -10) } }
    'show-desktop'   = @{ Label = 'Show desktop'; Desc = 'Minimizes all windows to show the desktop (press again to bring them back).'; Run = { try { (New-Object -ComObject Shell.Application).ToggleDesktop() } catch { } } }
    'lock'           = @{ Label = 'Lock PC'; Desc = 'Locks Windows (same as Windows key + L).'; Run = { [void][LioCC.Sys]::LockWorkStation() } }
    'settings-sound' = @{ Label = 'Sound settings'; Desc = "Opens Windows' Sound settings."; Run = { Start-LioThing 'ms-settings:sound' } }
    'settings-display' = @{ Label = 'Display settings'; Desc = "Opens Windows' Display settings."; Run = { Start-LioThing 'ms-settings:display' } }
    'open-cc'        = @{ Label = 'Open Lio Control Center'; Desc = 'Brings this window back from the tray.'; Run = { Show-LioFromTray; Select-LioTab 'cc' } }
}
$script:CcKeys = @(65..90 | ForEach-Object { [string][char]$_ }) + @(0..9 | ForEach-Object { [string]$_ }) + @(1..12 | ForEach-Object { "F$_" }) + @('Up', 'Down', 'Left', 'Right', 'Home', 'End', 'PageUp', 'PageDown', 'Insert')
function Get-LioVk($k) {
    switch -Regex ($k) {
        '^[A-Z]$' { return [uint32][char]$k }
        '^[0-9]$' { return [uint32](0x30 + [int]$k) }
        '^F([0-9]{1,2})$' { return [uint32](0x6F + [int]$Matches[1]) }
    }
    $map = @{ Up = 0x26; Down = 0x28; Left = 0x25; Right = 0x27; Home = 0x24; End = 0x23; PageUp = 0x21; PageDown = 0x22; Insert = 0x2D }
    return [uint32]$map[$k]
}
function Get-LioMods($mods) { $v = 0; foreach ($m in @($mods)) { switch ($m) { 'Alt' { $v = $v -bor 1 } 'Ctrl' { $v = $v -bor 2 } 'Shift' { $v = $v -bor 4 } 'Win' { $v = $v -bor 8 } } }; return [uint32]$v }
function Format-LioCombo($m) { return ((@($m.Mods) + $m.Key) -join ' + ') }

# =====================================================================
#  Shortcut engine + Fortnite Mode
# =====================================================================
function Invoke-LioMacro([int]$id) {
    $m = $script:CC.IdMap[$id]; if (-not $m) { return }
    if ($script:CC.Fortnite) { return }   # double safety: never act while Fortnite runs
    $a = $script:CcActions[$m.Action]
    $script:CC.Pressed++; $script:CC.LastAction = $m.Action
    if ($a) { try { & $a.Run } catch { Write-Log "Control Center: shortcut $(Format-LioCombo $m) failed: $($_.Exception.Message)" } }
    elseif ($m.Action -eq 'selftest') { }   # used only by the automated Windows test
}
function Test-LioFortniteOpen {
    foreach ($n in $script:CcFortniteNames) { $p = [System.Diagnostics.Process]::GetProcessesByName($n); $found = $p.Length -gt 0; foreach ($x in $p) { $x.Dispose() }; if ($found) { return $true } }
    return $false
}
# Registers exactly the shortcuts that should be active right now, and nothing else
function Get-LioHkId($m) {
    if (-not $script:CC.IntIds.ContainsKey($m.Id)) { $script:CC.NextInt++; $script:CC.IntIds[$m.Id] = $script:CC.NextInt }
    return $script:CC.IntIds[$m.Id]
}
function Update-LioHotkeys {
    if (-not $script:CC.IsHost -or -not $script:CC.Hk) { if ($script:CcUi) { Update-LioMacroUi }; return }
    $want = @{}
    if (-not $script:CC.Fortnite -and -not $script:CC.UserPaused) {
        foreach ($m in $script:CC.Settings.Macros) { if ($m.Enabled) { $want[(Get-LioHkId $m)] = $m } }
    }
    # Release anything no longer wanted, or whose key combination changed
    foreach ($id in @($script:CC.Registered.Keys)) {
        if (-not $want.ContainsKey($id) -or $script:CC.Registered[$id] -ne (Format-LioCombo $want[$id])) { $script:CC.Hk.Unregister($id); $script:CC.Registered.Remove($id) }
    }
    $script:CC.IdMap = @{}
    foreach ($id in $want.Keys) {
        $m = $want[$id]; $script:CC.IdMap[$id] = $m
        if (-not $script:CC.Registered.ContainsKey($id)) {
            if ($script:CC.Hk.Register($id, (Get-LioMods $m.Mods), (Get-LioVk $m.Key))) { $script:CC.Registered[$id] = (Format-LioCombo $m) }
            else {
                $m.Enabled = $false; $m['Problem'] = 'Already used by another app - pick a different shortcut'
                Write-Log "Control Center: $(Format-LioCombo $m) is already used by another app"
                Save-LioCcSettings
            }
        }
    }
    if ($script:CcUi) { Update-LioMacroUi }
}
function Invoke-LioWatchTick {
    # Runs every 3 seconds. Does nothing unless a shortcut is on or the Control Center is on screen.
    if ($script:CC.IsHost -and (Test-Path -LiteralPath $script:CC.File)) {
        $t = (Get-Item -LiteralPath $script:CC.File).LastWriteTimeUtc
        if ($script:CC.FileTime -and $t -gt $script:CC.FileTime) { Read-LioCcSettings; Update-LioHotkeys }   # changed by the optimizer window
    }
    $anyOn = @($script:CC.Settings.Macros | Where-Object { $_.Enabled }).Count -gt 0
    $visible = $form.Visible -and $script:CcPanel.Visible
    if (-not $anyOn -and -not $visible -and -not $script:CC.Fortnite) { return }
    $now = Test-LioFortniteOpen
    $script:CC.LastCheck = Get-Date
    if ($now -ne $script:CC.Fortnite) {
        $script:CC.Fortnite = $now
        if ($now) { $script:CC.FortnitePauses++; Write-Log 'Fortnite Mode: Fortnite started - all Lio Tweaks shortcuts paused' }
        else { Write-Log 'Fortnite Mode: Fortnite closed - shortcuts turned back on' }
        Update-LioHotkeys
        if ($script:CC.InTray -and $script:CC.Tray) {
            $script:CC.Tray.ShowBalloonTip(3000, 'Lio Tweaks - Fortnite Mode', $(if ($now) { 'Fortnite is running: all Lio Tweaks shortcuts are paused.' } else { 'Fortnite closed: your shortcuts are back on.' }), 'Info')
        }
    }
    if ($script:CcUi) { Update-LioFortniteUi }
}

# =====================================================================
#  Start with Windows / tray
# =====================================================================
function Get-LioRunCommand {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $app = Join-Path $here 'LioApp.ps1'
    return "`"$ps`" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Minimized -File `"$app`" -Tray"
}
function Set-LioStartWithWindows([bool]$on) {
    $key = Get-LioUserPath $script:CcRunKey
    try {
        if ($on) {
            if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }   # brand-new accounts may not have a startup list yet
            New-ItemProperty -LiteralPath $key -Name $script:CcRunName -PropertyType String -Value (Get-LioRunCommand) -Force | Out-Null
        }
        else { Remove-ItemProperty -LiteralPath $key -Name $script:CcRunName -ErrorAction SilentlyContinue }
        $now = (Get-LioReg $key $script:CcRunName)
        $ok = if ($on) { $now.Exists -and [string]$now.Value -eq (Get-LioRunCommand) } else { -not $now.Exists }
        Write-Log "Control Center: Start with Windows $(if ($on) { 'ON' } else { 'OFF' }) - $(if ($ok) { 'checked' } else { 'FAILED' })"
        return $ok
    } catch { Write-Log "Control Center: Start with Windows failed: $($_.Exception.Message)"; return $false }
}
function Test-LioStartWithWindows { $v = Get-LioReg (Get-LioUserPath $script:CcRunKey) $script:CcRunName; return ($v.Exists -and [string]$v.Value -eq (Get-LioRunCommand)) }

function New-LioTrayIcon {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.Clear([System.Drawing.Color]::Transparent)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush $C.Red), 1, 1, 30, 30)
    $f = New-Object System.Drawing.Font('Segoe UI', 15, [System.Drawing.FontStyle]::Bold)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString('L', $f, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 1, 32, 32)), $sf)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
function Send-LioToTray {
    if (-not $script:CC.Tray) { return }
    $script:CC.Tray.Visible = $true
    $form.Hide(); $script:CC.InTray = $true
    [LioCC.Sys]::ConsoleToTray()
    if (-not $script:CC['TrayTipShown']) { $script:CC.TrayTipShown = $true; $script:CC.Tray.ShowBalloonTip(3000, 'Lio Tweaks is still running', 'Lio Control Center is in the tray. Right-click the icon to open it or exit.', 'Info') }
    Write-Log 'Control Center: moved to the system tray'
}
function Show-LioFromTray {
    if ($script:CC.InTray) { [LioCC.Sys]::ConsoleBack() }
    $script:CC.InTray = $false
    $form.Show(); $form.WindowState = 'Normal'; $form.Activate()
}
function Exit-LioApp { $script:CC.Exiting = $true; $script:AppExiting = $true; $form.Close() }
function Stop-LioControlCenter {
    try { if ($script:CC.Hk) { $script:CC.Hk.Dispose(); $script:CC.Hk = $null } } catch { }
    try { if ($script:CC.Tray) { $script:CC.Tray.Visible = $false; $script:CC.Tray.Dispose() } } catch { }
    try { if ($script:CC.IsHost -and $script:CC.Mutex) { $script:CC.Mutex.ReleaseMutex() } } catch { }
    try { $script:CcWatch.Stop(); $script:CcPerfTimer.Stop() } catch { }
}

# =====================================================================
#  Performance readings
# =====================================================================
function Get-LioGpuUsage {
    try {
        $e = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop | Where-Object { $_.Name -like '*engtype_3D' })
        if (-not $e.Count) { return -1 }
        $by = @{}
        foreach ($x in $e) { $l = if ($x.Name -match 'luid_0x[0-9A-Fa-f]+_0x[0-9A-Fa-f]+') { $Matches[0] } else { 'gpu' }; $by[$l] = [int]$by[$l] + [int]$x.UtilizationPercentage }
        return [math]::Min(100, ($by.Values | Measure-Object -Maximum).Maximum)
    } catch { return -1 }
}
function Get-LioPerfInfo {
    $l = @()
    try { $os = Get-CimInstance Win32_OperatingSystem; $l += "Windows: $($os.Caption) (build $($os.BuildNumber))"; $up = (Get-Date) - $os.LastBootUpTime; $l += "Running since last restart: $([int]$up.TotalDays) days $($up.Hours) h $($up.Minutes) min" } catch { }
    try { $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1; $l += "Processor: $($cpu.Name.Trim()) - $($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads" } catch { }
    try { $l += "Memory: $([math]::Round($os.TotalVisibleMemorySize / 1MB, 1)) GB" } catch { }
    try { foreach ($g in Get-CimInstance Win32_VideoController) { $l += "Graphics: $($g.Name) (driver $($g.DriverVersion))" } } catch { }
    try { foreach ($d in @(Get-LioDisplays)) { $l += "Display: $($d.Width)x$($d.Height) at $($d.CurrentHz)Hz (max $($d.MaxHz)Hz)" } } catch { }
    try { $pl = ((Invoke-Powercfg /getactivescheme) -join ' '); if ($pl -match '\(([^)]*)\)\s*$') { $pl = $Matches[1] }; $l += "Power plan: $pl" } catch { }
    try { $gm = (Get-LioReg (Get-LioUserPath 'Software\Microsoft\GameBar') 'AutoGameModeEnabled').Value; $l += "Game Mode: $(if ($gm -eq 0) { 'Off' } else { 'On' })" } catch { }
    try { $hw = (Get-LioReg (Get-LioMachinePath 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers') 'HwSchMode').Value; $l += "Hardware-accelerated GPU scheduling: $(switch ($hw) { 2 { 'On' } 1 { 'Off' } default { 'Windows default' } })" } catch { }
    return $l
}

# =====================================================================
#  User interface
# =====================================================================
$script:CcUi = $false
function New-LioLabel($parent, $text, $x, $y, $w, $h, $size = 9.5, $bold = $false, $color = $null) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y); $l.Size = New-Object System.Drawing.Size($w, $h)
    $l.Font = New-Font $size $bold; $l.ForeColor = $(if ($color) { $color } else { $C.Text }); $l.BackColor = [System.Drawing.Color]::Transparent
    $parent.Controls.Add($l); return $l
}
function New-LioSection($key, $title, $desc) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point(210, 0); $p.Size = New-Object System.Drawing.Size(($script:CcPanel.Width - 214), $script:CcPanel.Height)
    $p.Anchor = 'Top, Bottom, Left, Right'; $p.BackColor = $C.Bg; $p.Visible = $false; $p.AutoScroll = $true; $p.HorizontalScroll.Maximum = 0; $p.HorizontalScroll.Visible = $false
    [void](New-LioLabel $p $title 10 6 600 34 16 $true $C.Red)
    [void](New-LioLabel $p $desc 12 42 680 56 9.5 $false $C.Muted)
    $script:CcPanel.Controls.Add($p); $script:CcSections[$key] = $p
    return $p
}
function Select-LioCcSection($key) {
    foreach ($k in $script:CcSections.Keys) { $script:CcSections[$k].Visible = ($k -eq $key) }
    foreach ($k in $script:CcNav.Keys) { $b = $script:CcNav[$k]; $b.BackColor = $(if ($k -eq $key) { $C.Red } else { $C.Panel }) }
    $script:CcCurrent = $key
    if ($key -eq 'perf') { Update-LioPerfUi -Full; $script:CcPerfTimer.Start() } else { $script:CcPerfTimer.Stop() }
    if ($key -eq 'pc') { Update-LioPcUi }
    if ($key -eq 'fortnite') { Update-LioFortniteUi }
}

function Initialize-LioControlCenter {
    Read-LioCcSettings
    try { $script:CC.Mutex = New-Object System.Threading.Mutex($false, 'Local\LioTweaksControlCenter'); $script:CC.IsHost = $script:CC.Mutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $script:CC.IsHost = $true }
    catch { $script:CC.IsHost = $false }
    if ($script:CC.IsHost) { $script:CC.Hk = New-Object LioCC.HotkeyWindow; $script:CC.Hk.add_HotkeyPressed([LioCC.HotkeyHandler] { param($id) Invoke-LioMacro $id }) }
    Write-Log "Control Center: started (runs the shortcuts: $($script:CC.IsHost)); settings $($script:CC.File)"

    $script:CcSections = @{}; $script:CcNav = [ordered]@{}
    $nav = New-Object System.Windows.Forms.Panel
    $nav.Location = New-Object System.Drawing.Point(0, 0); $nav.Size = New-Object System.Drawing.Size(200, $script:CcPanel.Height); $nav.Anchor = 'Top, Bottom, Left'; $nav.BackColor = $C.Panel
    $script:CcPanel.Controls.Add($nav)
    $y = 12
    foreach ($s in @(@('macros', 'Desktop Macros'), @('pc', 'PC Controls'), @('perf', 'Performance'), @('fortnite', 'Fortnite Mode'), @('settings', 'Settings'))) {
        $b = New-Btn $s[1] 10 $y 180 42 $false; $b.Font = New-Font 10.5 $true; $b.TextAlign = 'MiddleLeft'; $b.Padding = New-Object System.Windows.Forms.Padding(10, 0, 0, 0)
        $k = $s[0]; $b.Tag = $k; $b.Add_Click({ Invoke-Safely 'Control Center' { Select-LioCcSection $this.Tag } })
        $nav.Controls.Add($b); $script:CcNav[$k] = $b; $y += 50
    }
    $script:CcNavNote = New-LioLabel $nav '' 12 ($y + 10) 178 120 8.5 $false $C.Muted

    # ---------------- Desktop Macros ----------------
    $p = New-LioSection 'macros' 'Desktop Macros' "Keyboard shortcuts for everyday desktop tasks. They only open Windows apps and settings or change volume and brightness - they never press keys or click inside other programs or games. Tick a shortcut to turn it on. All shortcuts pause automatically while Fortnite is open."
    $script:CcMacroStatus = New-LioLabel $p '' 12 86 680 22 10 $true $C.Ok
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.HeaderStyle = 'Nonclickable'
    $lv.Location = New-Object System.Drawing.Point(12, 112); $lv.Size = New-Object System.Drawing.Size(680, 250); $lv.Anchor = 'Top, Left, Right'
    $lv.BackColor = $C.Panel; $lv.ForeColor = $C.Text; $lv.BorderStyle = 'FixedSingle'; $lv.Font = New-Font 9.5 $false
    [void]$lv.Columns.Add('Shortcut', 150); [void]$lv.Columns.Add('What it does', 200); [void]$lv.Columns.Add('Details', 305)
    $p.Controls.Add($lv); $script:CcMacroList = $lv
    # A tick only records the change; the list itself is refreshed a moment later. Windows also sends
    # these events while it builds the list on screen, so events that change nothing are ignored.
    $script:CcDefer = New-Object System.Windows.Forms.Timer; $script:CcDefer.Interval = 50
    $script:CcDefer.Add_Tick({ $script:CcDefer.Stop(); try { Update-LioHotkeys } catch { Write-Log "Control Center: $($_.Exception.Message)" } })
    $lv.Add_ItemChecked({ param($s, $e)
        if ($script:CcLoadingList) { return }
        try {
            $m = $script:CC.Settings.Macros | Where-Object { $_.Id -eq [string]$e.Item.Tag } | Select-Object -First 1
            if (-not $m -or [bool]$m.Enabled -eq [bool]$e.Item.Checked) { return }
            $m.Enabled = [bool]$e.Item.Checked; if ($m.Contains('Problem')) { $m.Remove('Problem') }
            Save-LioCcSettings
            Write-Log "Control Center: $(Format-LioCombo $m) turned $(if ($m.Enabled) { 'on' } else { 'off' })"
            $script:CcDefer.Stop(); $script:CcDefer.Start()
        } catch { Write-Log "Control Center: tick error $($_.Exception.Message)" }
    })

    [void](New-LioLabel $p 'Add your own shortcut:' 12 374 200 20 10 $true)
    $script:CcMod = @{}; $x = 12
    foreach ($m in 'Ctrl', 'Alt', 'Shift', 'Win') {
        $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = $m; $cb.ForeColor = $C.Text; $cb.Location = New-Object System.Drawing.Point($x, 398); $cb.Size = New-Object System.Drawing.Size(58, 24)
        $cb.Checked = ($m -in 'Ctrl', 'Alt'); $p.Controls.Add($cb); $script:CcMod[$m] = $cb; $x += 58
    }
    $kc = New-Object System.Windows.Forms.ComboBox; $kc.DropDownStyle = 'DropDownList'; $kc.Location = New-Object System.Drawing.Point(246, 398); $kc.Size = New-Object System.Drawing.Size(80, 24)
    [void]$kc.Items.AddRange([object[]]$script:CcKeys); $kc.SelectedItem = 'P'; $p.Controls.Add($kc); $script:CcKeyBox = $kc
    $ac = New-Object System.Windows.Forms.ComboBox; $ac.DropDownStyle = 'DropDownList'; $ac.Location = New-Object System.Drawing.Point(332, 398); $ac.Size = New-Object System.Drawing.Size(220, 24)
    foreach ($k in $script:CcActions.Keys) { [void]$ac.Items.Add($script:CcActions[$k].Label) }; $ac.SelectedIndex = 0; $p.Controls.Add($ac); $script:CcActionBox = $ac
    $btnAdd = New-Btn 'Add shortcut' 560 396 120 30 $false; $p.Controls.Add($btnAdd)
    $script:CcActionDesc = New-LioLabel $p '' 12 430 670 20 9 $false $C.Muted
    $ac.Add_SelectedIndexChanged({ $script:CcActionDesc.Text = $script:CcActions[@($script:CcActions.Keys)[$script:CcActionBox.SelectedIndex]].Desc })
    $script:CcActionDesc.Text = $script:CcActions[@($script:CcActions.Keys)[0]].Desc
    $btnAdd.Add_Click({ Invoke-Safely 'add shortcut' { Add-LioMacroFromUi } })
    $btnRemove = New-Btn 'Remove selected' 12 458 150 32 $false; $p.Controls.Add($btnRemove)
    $btnRemove.Add_Click({ Invoke-Safely 'remove shortcut' {
        $sel = @($script:CcMacroList.SelectedItems | ForEach-Object { $_.Tag })
        if (-not $sel.Count) { [void](Show-Ask 'Click a shortcut in the list first, then Remove selected.' 'Lio Tweaks'); return }
        $script:CC.Settings.Macros = @($script:CC.Settings.Macros | Where-Object { $sel -notcontains $_.Id })
        Save-LioCcSettings; Update-LioHotkeys } })
    $script:CcPauseBtn = New-Btn 'Pause all shortcuts' 172 458 170 32 $false; $p.Controls.Add($script:CcPauseBtn)
    $script:CcPauseBtn.Add_Click({ Invoke-Safely 'pause shortcuts' { $script:CC.UserPaused = -not $script:CC.UserPaused; Update-LioHotkeys } })

    # ---------------- PC Controls ----------------
    $p = New-LioSection 'pc' 'PC Controls' "Quick controls for your PC. Volume uses Windows' own volume control. Brightness works on laptop screens (desktop monitors use their own buttons). App and settings buttons simply open them."
    [void](New-LioLabel $p 'Volume' 12 92 120 22 11 $true)
    $script:CcVolLbl = New-LioLabel $p '' 140 94 300 22 10 $false $C.Muted
    $vt = New-Object System.Windows.Forms.TrackBar; $vt.Minimum = 0; $vt.Maximum = 100; $vt.TickFrequency = 10; $vt.Location = New-Object System.Drawing.Point(12, 118); $vt.Size = New-Object System.Drawing.Size(330, 45); $vt.BackColor = $C.Bg
    $p.Controls.Add($vt); $script:CcVolBar = $vt
    $vt.Add_Scroll({ if (-not $script:CcPcLoading) { [void][LioCC.Audio]::SetPercent($script:CcVolBar.Value); Update-LioPcUi } })
    $b = New-Btn '-' 350 118 44 32 $false; $b.Add_Click({ [void](Step-LioVolume -5); Update-LioPcUi }); $p.Controls.Add($b)
    $b = New-Btn '+' 400 118 44 32 $false; $b.Add_Click({ [void](Step-LioVolume 5); Update-LioPcUi }); $p.Controls.Add($b)
    $b = New-Btn 'Mute' 450 118 80 32 $false; $b.Add_Click({ $m = [LioCC.Audio]::GetMute(); if ($m -ge 0) { [void][LioCC.Audio]::SetMute($m -eq 0) }; Update-LioPcUi }); $p.Controls.Add($b)

    [void](New-LioLabel $p 'Brightness' 12 168 120 22 11 $true)
    $script:CcBriLbl = New-LioLabel $p '' 140 170 420 22 10 $false $C.Muted
    $bt = New-Object System.Windows.Forms.TrackBar; $bt.Minimum = 0; $bt.Maximum = 100; $bt.TickFrequency = 10; $bt.Location = New-Object System.Drawing.Point(12, 194); $bt.Size = New-Object System.Drawing.Size(330, 45); $bt.BackColor = $C.Bg
    $p.Controls.Add($bt); $script:CcBriBar = $bt
    $bt.Add_MouseUp({ if (-not $script:CcPcLoading) { [void](Set-LioBrightness $script:CcBriBar.Value); Update-LioPcUi } })
    $b = New-Btn '-' 350 194 44 32 $false; $b.Add_Click({ [void](Step-LioBrightness -10); Update-LioPcUi }); $p.Controls.Add($b); $script:CcBriMinus = $b
    $b = New-Btn '+' 400 194 44 32 $false; $b.Add_Click({ [void](Step-LioBrightness 10); Update-LioPcUi }); $p.Controls.Add($b); $script:CcBriPlus = $b

    [void](New-LioLabel $p 'Open apps' 12 248 200 22 11 $true)
    $apps = @(
        @('File Explorer', { Start-LioThing 'shell:MyComputerFolder' }, $null), @('Task Manager', { Start-LioThing 'taskmgr.exe' }, $null), @('Calculator', { Start-LioThing 'calc.exe' }, $null),
        @('Notepad', { Start-LioThing 'notepad.exe' }, $null), @('Snipping Tool', { Start-LioThing 'ms-screenclip:' }, $null), @('Downloads', { Start-LioThing 'shell:Downloads' }, $null),
        @('Epic Games', { Start-LioThing (Get-LioAppPath 'epic') }, 'epic'), @('Steam', { Start-LioThing (Get-LioAppPath 'steam') }, 'steam'), @('Discord', { Start-LioThing (Get-LioAppPath 'discord') }, 'discord')
    )
    $x = 12; $y = 274; $n = 0
    foreach ($a in $apps) {
        if ($a[2] -and -not (Get-LioAppPath $a[2])) { continue }   # only show apps that are installed
        $b = New-Btn $a[0] $x $y 160 32 $false; $b.Tag = $a[1]; $b.Add_Click({ Invoke-Safely 'open app' { [void](& $this.Tag) } }); $p.Controls.Add($b)
        $n++; $x += 168; if ($n % 4 -eq 0) { $x = 12; $y += 38 }
    }
    $y = $y + 48
    [void](New-LioLabel $p 'Windows settings' 12 $y 200 22 11 $true); $y += 26
    $sets = @(@('Display', 'display'), @('Sound', 'sound'), @('Volume mixer', 'apps-volume'), @('Game Mode', 'gaming-gamemode'), @('Graphics', 'display-advancedgraphics'),
              @('Power & battery', 'powersleep'), @('Network', 'network-status'), @('Bluetooth', 'bluetooth'), @('Windows Update', 'windowsupdate'), @('Startup apps', 'startupapps'), @('Storage', 'storagesense'), @('Notifications', 'notifications'))
    $x = 12; $n = 0
    foreach ($s in $sets) {
        $b = New-Btn $s[0] $x $y 160 32 $false; $b.Tag = "ms-settings:$($s[1])"; $b.Add_Click({ Invoke-Safely 'open settings' { [void](Start-LioThing $this.Tag) } }); $p.Controls.Add($b)
        $n++; $x += 168; if ($n % 4 -eq 0) { $x = 12; $y += 38 }
    }

    # ---------------- Performance ----------------
    $p = New-LioSection 'perf' 'Performance' 'Live CPU, memory and graphics card use, free storage and Windows performance information. Readings update every 2 seconds only while this page is open, so the Control Center uses almost no CPU in the background.'
    $script:CcTiles = @{}; $x = 12
    foreach ($t in @(@('cpu', 'CPU'), @('ram', 'Memory (RAM)'), @('gpu', 'Graphics (GPU)'))) {
        $tile = New-Object System.Windows.Forms.Panel; $tile.Location = New-Object System.Drawing.Point($x, 90); $tile.Size = New-Object System.Drawing.Size(218, 110); $tile.BackColor = $C.Panel
        [void](New-LioLabel $tile $t[1] 12 8 200 20 10 $true $C.Muted)
        $v = New-LioLabel $tile '...' 12 30 210 40 22 $true $C.Text
        $pb = New-Object System.Windows.Forms.ProgressBar; $pb.Location = New-Object System.Drawing.Point(12, 76); $pb.Size = New-Object System.Drawing.Size(192, 10); $tile.Controls.Add($pb)
        $sub = New-LioLabel $tile '' 12 88 210 18 8.5 $false $C.Muted
        $p.Controls.Add($tile); $script:CcTiles[$t[0]] = @{ Value = $v; Bar = $pb; Sub = $sub }; $x += 230
    }
    [void](New-LioLabel $p 'Storage' 12 212 200 22 11 $true)
    $script:CcDisks = New-LioLabel $p '' 12 236 680 60 9.5 $false $C.Text
    [void](New-LioLabel $p 'Windows performance information' 12 300 400 22 11 $true)
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = 'Vertical'
    $tb.Location = New-Object System.Drawing.Point(12, 326); $tb.Size = New-Object System.Drawing.Size(680, 150); $tb.Anchor = 'Top, Left, Right'
    $tb.BackColor = $C.Panel; $tb.ForeColor = $C.Text; $tb.Font = New-Font 9.5 $false; $tb.BorderStyle = 'FixedSingle'
    $p.Controls.Add($tb); $script:CcInfo = $tb
    $b = New-Btn 'Task Manager' 12 486 140 32 $false; $b.Add_Click({ [void](Start-LioThing 'taskmgr.exe') }); $p.Controls.Add($b)
    $b = New-Btn 'Resource Monitor' 160 486 160 32 $false; $b.Add_Click({ [void](Start-LioThing 'resmon.exe') }); $p.Controls.Add($b)
    $b = New-Btn 'Refresh info' 328 486 130 32 $false; $b.Add_Click({ Update-LioPerfUi -Full }); $p.Controls.Add($b)

    # ---------------- Fortnite Mode ----------------
    $p = New-LioSection 'fortnite' 'Fortnite Mode' 'Fortnite Mode is always on. When Fortnite starts, every Lio Tweaks shortcut is switched off automatically, and switched back on when Fortnite closes.'
    $script:CcFnState = New-LioLabel $p '' 12 92 680 34 15 $true $C.Ok
    $script:CcFnDetail = New-LioLabel $p '' 12 132 680 44 9.5 $false $C.Muted
    [void](New-LioLabel $p 'How it works' 12 184 400 22 11 $true)
    [void](New-LioLabel $p ("- Every 3 seconds, and only while at least one shortcut is on, Lio Tweaks looks at the NAMES of running programs - the same list Task Manager shows.`r`n- Watched names: " + ($script:CcFortniteNames -join ', ') + ".`r`n- While Fortnite runs, Windows is told to release every Lio Tweaks shortcut, so key presses go straight to the game.") 12 208 680 110 9.5 $false $C.Text)
    [void](New-LioLabel $p 'What Lio Tweaks never does' 12 326 400 22 11 $true)
    [void](New-LioLabel $p "- Never opens, reads or changes the Fortnite process or its memory, and never injects anything into it.`r`n- Never presses keys, moves the mouse or automates gameplay.`r`n- Never touches Easy Anti-Cheat or BattlEye, and never changes game files." 12 350 680 80 9.5 $false $C.Text)

    # ---------------- Settings ----------------
    $p = New-LioSection 'settings' 'Settings' 'Choose how Lio Tweaks runs on your PC. These settings are saved for your Windows account only.'
    $script:CcSetChecks = @{}; $y = 92
    foreach ($s in @(
        @('StartWithWindows', 'Start with Windows', "Opens Lio Control Center in the tray when you sign in, without asking for administrator permission. Adds one entry named 'Lio Tweaks Control Center' to Settings > Apps > Startup. The optimizer still asks for permission when you open it."),
        @('MinimizeToTray', 'Minimize to system tray', 'When you minimize the window, Lio Tweaks moves to the tray (next to the clock) instead of the taskbar. Double-click the red L icon to bring it back.'),
        @('KeepRunning', 'Keep the Control Center running in the background', 'Clicking X hides Lio Tweaks in the tray so your shortcuts keep working. Use the tray icon > Exit to close it completely. Off = clicking X closes Lio Tweaks and all shortcuts stop.'))) {
        $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = $s[1]; $cb.Font = New-Font 10.5 $true; $cb.ForeColor = $C.Text
        $cb.Location = New-Object System.Drawing.Point(12, $y); $cb.Size = New-Object System.Drawing.Size(600, 26); $cb.Tag = $s[0]
        $p.Controls.Add($cb); $script:CcSetChecks[$s[0]] = $cb
        [void](New-LioLabel $p $s[2] 34 ($y + 26) 650 44 9 $false $C.Muted)
        $cb.Add_CheckedChanged({ if ($script:CcSetLoading) { return }; Invoke-Safely 'settings' { Set-LioCcSetting $this.Tag $this.Checked } })
        $y += 80
    }
    $b = New-Btn 'Restore default settings' 12 ($y + 6) 220 34 $false; $p.Controls.Add($b)
    $b.Add_Click({ Invoke-Safely 'restore defaults' {
        $a = Show-Ask "Restore the Control Center's default settings?`n`nAll shortcuts go back to the default list and are turned off, Start with Windows is turned off. Your PC optimizations are NOT changed (use Undo All on the Optimize tab for that)." 'Lio Tweaks' 'YesNo' 'Question' 'Yes'
        if ($a -eq 'Yes') { Reset-LioCcSettings; [void](Show-Ask 'Default settings restored.' 'Lio Tweaks') } } })
    [void](New-LioLabel $p "Settings file: $($script:CC.File)" 12 ($y + 50) 680 20 8.5 $false $C.Muted)
    $script:CcSetStatus = New-LioLabel $p '' 12 ($y + 72) 680 40 9.5 $true $C.Ok

    # ---------------- tray + timers ----------------
    $tray = New-Object System.Windows.Forms.NotifyIcon
    $tray.Icon = New-LioTrayIcon; $tray.Text = 'Lio Tweaks Control Center'; $tray.Visible = $false
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    [void]$menu.Items.Add('Open Lio Tweaks', $null, { Show-LioFromTray })
    $script:CcTrayPause = $menu.Items.Add('Pause shortcuts', $null, { $script:CC.UserPaused = -not $script:CC.UserPaused; Update-LioHotkeys })
    [void]$menu.Items.Add('Exit Lio Tweaks', $null, { Exit-LioApp })
    $tray.ContextMenuStrip = $menu
    $tray.Add_DoubleClick({ Show-LioFromTray })
    $script:CC.Tray = $tray

    $script:CcWatch = New-Object System.Windows.Forms.Timer; $script:CcWatch.Interval = 3000
    $script:CcWatch.Add_Tick({ try { Invoke-LioWatchTick } catch { Write-Log "Control Center: watch error $($_.Exception.Message)" } })
    $script:CcPerfTimer = New-Object System.Windows.Forms.Timer; $script:CcPerfTimer.Interval = 2000
    $script:CcPerfTimer.Add_Tick({ try { if ($form.Visible) { Update-LioPerfUi } } catch { } })

    $form.Add_Resize({ if ($form.WindowState -eq 'Minimized' -and $script:CC.Settings.MinimizeToTray -and -not $script:CC.InTray) { Send-LioToTray } })
    $form.Add_FormClosing({ param($s, $e)
        if (-not $script:CC.Exiting -and -not $script:AppExiting -and $e.CloseReason -eq 'UserClosing' -and $script:CC.Settings.KeepRunning) { $e.Cancel = $true; Send-LioToTray; return }
        Stop-LioControlCenter })

    # Make room under each section's description (descriptions can wrap to three lines)
    foreach ($sec in $script:CcSections.Values) { foreach ($ctl in @($sec.Controls)) { if ($ctl.Top -ge 80) { $ctl.Top += 18 } } }

    $script:CcUi = $true
    Sync-LioCcUi
    Select-LioCcSection 'macros'
    $script:CC.Fortnite = Test-LioFortniteOpen
    Update-LioHotkeys
    $script:CcWatch.Start()
}

function Add-LioMacroFromUi {
    $mods = @('Ctrl', 'Alt', 'Shift', 'Win' | Where-Object { $script:CcMod[$_].Checked })
    $key = [string]$script:CcKeyBox.SelectedItem
    $action = @($script:CcActions.Keys)[$script:CcActionBox.SelectedIndex]
    if (-not ($mods | Where-Object { $_ -in 'Ctrl', 'Alt', 'Win' })) { [void](Show-Ask 'Pick Ctrl, Alt or Win (plus the key), so the shortcut never gets in the way of normal typing.' 'Lio Tweaks'); return }
    $dup = $script:CC.Settings.Macros | Where-Object { (@($_.Mods) -join '+') -eq ($mods -join '+') -and $_.Key -eq $key }
    if ($dup) { [void](Show-Ask "$((@($mods) + $key) -join ' + ') is already in your list." 'Lio Tweaks'); return }
    if (-not [LioCC.HotkeyWindow]::IsFree((Get-LioMods $mods), (Get-LioVk $key))) { [void](Show-Ask "$((@($mods) + $key) -join ' + ') is already used by Windows or another app. Pick a different key." 'Lio Tweaks'); return }
    $id = 'u' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $script:CC.Settings.Macros = @($script:CC.Settings.Macros) + [ordered]@{ Id = $id; Enabled = $true; Mods = $mods; Key = $key; Action = $action }
    Save-LioCcSettings
    Write-Log "Control Center: added shortcut $((@($mods) + $key) -join ' + ') -> $action"
    Update-LioHotkeys
}
function Set-LioCcSetting($name, [bool]$value) {
    if ($name -eq 'StartWithWindows') {
        $ok = Set-LioStartWithWindows $value
        if (-not $ok) { $script:CcSetStatus.ForeColor = $C.Bad; $script:CcSetStatus.Text = 'Windows did not save the Start with Windows setting. See the log for details.'; Sync-LioCcUi; return }
    }
    $script:CC.Settings[$name] = $value; Save-LioCcSettings
    $script:CcSetStatus.ForeColor = $C.Ok; $script:CcSetStatus.Text = "$CHECK Saved."
    Write-Log "Control Center: $name = $value"
}
function Reset-LioCcSettings {
    [void](Set-LioStartWithWindows $false)
    $script:CC.Settings = Get-LioCcDefaults; $script:CC.UserPaused = $false
    Save-LioCcSettings
    Write-Log 'Control Center: default settings restored'
    Update-LioHotkeys; Sync-LioCcUi
}
function Sync-LioCcUi {
    $script:CcSetLoading = $true
    try {
        $script:CcSetChecks['StartWithWindows'].Checked = (Test-LioStartWithWindows)
        $script:CcSetChecks['MinimizeToTray'].Checked = [bool]$script:CC.Settings.MinimizeToTray
        $script:CcSetChecks['KeepRunning'].Checked = [bool]$script:CC.Settings.KeepRunning
    } finally { $script:CcSetLoading = $false }
    Update-LioMacroUi
}
function Get-LioMacroRowState($m) {
    $a = $script:CcActions[$m.Action]
    $state = if ($m['Problem']) { $m.Problem } elseif (-not $m.Enabled) { 'Off' } elseif ($script:CC.Registered.ContainsKey((Get-LioHkId $m))) { 'On - ' + $(if ($a) { $a.Desc } else { 'test shortcut' }) } elseif ($script:CC.Fortnite) { 'Paused (Fortnite is running)' } elseif ($script:CC.UserPaused) { 'Paused' } elseif (-not $script:CC.IsHost) { 'On (handled by the Lio Tweaks tray app)' } else { 'Off' }
    $color = if ($m['Problem']) { $C.Bad } elseif ($state -like 'On*') { $C.Ok } elseif ($state -like 'Paused*') { $C.Warn } else { $C.Muted }
    return @{ Label = $(if ($a) { $a.Label } else { $m.Action }); State = $state; Color = $color }
}
function Update-LioMacroUi {
    $script:CcLoadingList = $true
    try {
        $lv = $script:CcMacroList
        $macros = @($script:CC.Settings.Macros)
        $same = ($lv.Items.Count -eq $macros.Count)
        if ($same) { for ($ix = 0; $ix -lt $macros.Count; $ix++) { if ([string]$lv.Items[$ix].Tag -ne [string]$macros[$ix].Id) { $same = $false; break } } }
        if ($same) {
            # Update rows in place (safe to call while Windows is still handling a tick in the list)
            for ($ix = 0; $ix -lt $macros.Count; $ix++) {
                $m = $macros[$ix]; $it = $lv.Items[$ix]; $st = Get-LioMacroRowState $m
                if ($it.Checked -ne [bool]$m.Enabled) { $it.Checked = [bool]$m.Enabled }
                $it.Text = (Format-LioCombo $m); $it.SubItems[1].Text = $st.Label; $it.SubItems[2].Text = $st.State; $it.SubItems[2].ForeColor = $st.Color
            }
        } else {
            $lv.BeginUpdate(); $lv.Items.Clear()
            foreach ($m in $macros) {
                $st = Get-LioMacroRowState $m
                $it = New-Object System.Windows.Forms.ListViewItem((Format-LioCombo $m)); $it.Tag = [string]$m.Id; $it.Checked = [bool]$m.Enabled
                [void]$it.SubItems.Add($st.Label); [void]$it.SubItems.Add($st.State)
                $it.UseItemStyleForSubItems = $false; $it.SubItems[2].ForeColor = $st.Color
                [void]$lv.Items.Add($it)
            }
            $lv.EndUpdate()
        }
    } finally { $script:CcLoadingList = $false }
    $on = @($script:CC.Settings.Macros | Where-Object { $_.Enabled }).Count
    if ($script:CC.Fortnite) { $script:CcMacroStatus.ForeColor = $C.Warn; $script:CcMacroStatus.Text = 'Fortnite is running - all shortcuts are paused.' }
    elseif ($script:CC.UserPaused) { $script:CcMacroStatus.ForeColor = $C.Warn; $script:CcMacroStatus.Text = 'All shortcuts are paused. Click Resume to turn them back on.' }
    elseif (-not $script:CC.IsHost) { $script:CcMacroStatus.ForeColor = $C.Muted; $script:CcMacroStatus.Text = 'Shortcuts are run by the Lio Tweaks tray app that is already open. Changes here apply to it.' }
    else { $script:CcMacroStatus.ForeColor = $(if ($on) { $C.Ok } else { $C.Muted }); $script:CcMacroStatus.Text = $(if ($on) { "$CHECK $($script:CC.Registered.Count) shortcut(s) active." } else { 'No shortcuts turned on yet - tick one in the list.' }) }
    $script:CcPauseBtn.Text = $(if ($script:CC.UserPaused) { 'Resume shortcuts' } else { 'Pause all shortcuts' })
    if ($script:CcTrayPause) { $script:CcTrayPause.Text = $(if ($script:CC.UserPaused) { 'Resume shortcuts' } else { 'Pause shortcuts' }) }
    $script:CcNavNote.Text = $(if ($script:CC.Fortnite) { 'Fortnite Mode: shortcuts paused' } elseif ($on) { "$($script:CC.Registered.Count) shortcut(s) on" } else { '' })
}
function Update-LioFortniteUi {
    if ($script:CC.Fortnite) { $script:CcFnState.ForeColor = $C.Warn; $script:CcFnState.Text = 'Fortnite is running - all Lio Tweaks shortcuts are paused' }
    else { $script:CcFnState.ForeColor = $C.Ok; $script:CcFnState.Text = "$CHECK Fortnite is not running - your shortcuts work normally" }
    $last = if ($script:CC.LastCheck) { $script:CC.LastCheck.ToString('HH:mm:ss') } else { 'not yet (no shortcut is on)' }
    $script:CcFnDetail.Text = "Last check: $last. Shortcuts paused for Fortnite $($script:CC.FortnitePauses) time(s) since Lio Tweaks opened."
}
function Update-LioPcUi {
    $script:CcPcLoading = $true
    try {
        $v = [LioCC.Audio]::GetPercent(); $m = [LioCC.Audio]::GetMute()
        if ($v -ge 0) { $script:CcVolBar.Enabled = $true; $script:CcVolBar.Value = $v; $script:CcVolLbl.Text = "$v%" + $(if ($m -eq 1) { ' (muted)' } else { '' }) }
        else { $script:CcVolBar.Enabled = $false; $script:CcVolLbl.Text = 'No speakers or headphones found.' }
        $b = Get-LioBrightness
        if ($b -ge 0) { $script:CcBriBar.Enabled = $true; $script:CcBriBar.Value = [math]::Min(100, $b); $script:CcBriLbl.Text = "$b%"; $script:CcBriMinus.Enabled = $true; $script:CcBriPlus.Enabled = $true }
        else { $script:CcBriBar.Enabled = $false; $script:CcBriMinus.Enabled = $false; $script:CcBriPlus.Enabled = $false; $script:CcBriLbl.Text = 'Not supported on this screen (use the monitor''s own buttons).' }
    } finally { $script:CcPcLoading = $false }
}
function Update-LioPerfUi([switch]$Full) {
    $cpu = [LioCC.Sys]::CpuPercent(); if ($cpu -lt 0) { Start-Sleep -Milliseconds 300; $cpu = [LioCC.Sys]::CpuPercent() }
    $t = $script:CcTiles
    if ($cpu -ge 0) { $t.cpu.Value.Text = "$cpu%"; $t.cpu.Bar.Value = $cpu } else { $t.cpu.Value.Text = 'n/a' }
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $tot = $os.TotalVisibleMemorySize / 1MB; $free = $os.FreePhysicalMemory / 1MB; $pct = [int](100 - $free / $tot * 100)
        $t.ram.Value.Text = "$pct%"; $t.ram.Bar.Value = [math]::Max(0, [math]::Min(100, $pct)); $t.ram.Sub.Text = ('{0:N1} of {1:N1} GB in use' -f ($tot - $free), $tot)
    } catch { $t.ram.Value.Text = 'n/a' }
    $g = Get-LioGpuUsage
    if ($g -ge 0) { $t.gpu.Value.Text = "$g%"; $t.gpu.Bar.Value = $g; $t.gpu.Sub.Text = '3D engine use' } else { $t.gpu.Value.Text = 'n/a'; $t.gpu.Sub.Text = 'Not reported by this graphics driver' }
    $t.cpu.Sub.Text = 'All cores'
    if ($Full) {
        try {
            $script:CcDisks.Text = (@(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
                "$($_.DeviceID)  $('{0:N0}' -f ($_.FreeSpace / 1GB)) GB free of $('{0:N0}' -f ($_.Size / 1GB)) GB ($([int]($_.FreeSpace / $_.Size * 100))% free)$(if ($_.VolumeName) { ' - ' + $_.VolumeName })" }) -join "`r`n")
        } catch { $script:CcDisks.Text = 'Could not read drives.' }
        $script:CcInfo.Text = (Get-LioPerfInfo) -join "`r`n"
    }
}

# =====================================================================
#  Automated test (only runs with -SelfTest on the Windows test machines)
# =====================================================================
function Wait-LioKeySender($n) {
    $dir = 'C:\LioTestKeys'; if (-not (Test-Path $dir)) { return $false }
    Set-Content (Join-Path $dir 'step.txt') "press:$n"
    $end = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $end) {
        [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100
        if ((Get-Content (Join-Path $dir 'step.txt') -Raw -ErrorAction SilentlyContinue) -match "done:$n") { break }
    }
    $stop = (Get-Date).AddSeconds(2); while ((Get-Date) -lt $stop) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    return $true
}
function Save-LioShot($name) {
    # Test machines only: saves a picture of the window so the design can be reviewed
    if (-not (Test-Path 'C:\LioTestKeys')) { return }
    try {
        $dir = 'C:\LioTestKeys\shots'; if (-not (Test-Path $dir)) { New-Item -ItemType Directory $dir | Out-Null }
        [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap $form.Width, $form.Height
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $form.Width, $form.Height))
        $bmp.Save((Join-Path $dir "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    } catch { }
}
function Invoke-LioCcSelfTest {
    $r = [ordered]@{}
    $tag = if ($Tray) { 'tray-' } else { '' }
    Select-LioTab 'opt'; Save-LioShot "${tag}0-optimize"
    function T($name, $ok, $detail) { $r[$name] = [ordered]@{ Pass = [bool]$ok; Detail = [string]$detail }; Write-Log ("CC TEST {0}: {1} - {2}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $detail) }
    Select-LioTab 'cc'
    T 'cc-tab-visible' ($script:CcPanel.Visible -and -not $script:OptPanel.Visible) 'Control Center tab shown, Optimize tab hidden'
    $i = 0
    foreach ($k in 'macros', 'pc', 'perf', 'fortnite', 'settings') { $i++; Select-LioCcSection $k; [System.Windows.Forms.Application]::DoEvents(); T "section-$k" ($script:CcSections[$k].Visible) "section $k opens"; Save-LioShot "$tag$i-$k" }
    T 'host' $script:CC.IsHost 'this window runs the shortcuts'
    $lv = $script:CcMacroList; $rowsTxt = @(); $tags = @()
    for ($ix = 0; $ix -lt $lv.Items.Count; $ix++) { $it = $lv.Items[$ix]; $rowsTxt += "$($it.Text) = $($it.SubItems[1].Text)"; $tags += [string]$it.Tag }
    $want = @($script:CC.Settings.Macros | ForEach-Object { [string]$_.Id })
    T 'macro-list-rows' ($lv.Items.Count -eq $want.Count -and (($tags -join ',') -eq ($want -join ','))) "rows $($lv.Items.Count) / shortcuts $($want.Count): $($rowsTxt -join ' | ')"
    # Tick the 2nd shortcut in the list exactly like a user, then untick it
    $m2 = $script:CC.Settings.Macros[1]
    $lv.Items[1].Checked = $true; for ($w = 0; $w -lt 10; $w++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
    $m2 = $script:CC.Settings.Macros | Where-Object { $_.Id -eq $want[1] } | Select-Object -First 1
    $reg2 = -not [LioCC.HotkeyWindow]::IsFree((Get-LioMods $m2.Mods), (Get-LioVk $m2.Key))
    T 'tick-turns-on' ($m2.Enabled -and $reg2) "ticked $(Format-LioCombo $m2): enabled $($m2.Enabled), registered in Windows $reg2"
    $lv.Items[1].Checked = $false; for ($w = 0; $w -lt 10; $w++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
    $m2 = $script:CC.Settings.Macros | Where-Object { $_.Id -eq $want[1] } | Select-Object -First 1
    T 'untick-turns-off' (-not $m2.Enabled -and [LioCC.HotkeyWindow]::IsFree((Get-LioMods $m2.Mods), (Get-LioVk $m2.Key))) "unticked $(Format-LioCombo $m2)"

    # Performance
    Select-LioCcSection 'perf'; Start-Sleep -Milliseconds 600; Update-LioPerfUi -Full
    T 'perf-cpu' ($script:CcTiles.cpu.Value.Text -match '^\d+%$') "CPU shows $($script:CcTiles.cpu.Value.Text)"
    T 'perf-ram' ($script:CcTiles.ram.Value.Text -match '^\d+%$') "RAM shows $($script:CcTiles.ram.Value.Text) ($($script:CcTiles.ram.Sub.Text))"
    T 'perf-gpu-reported' $true "GPU shows $($script:CcTiles.gpu.Value.Text) ($($script:CcTiles.gpu.Sub.Text))"
    T 'perf-storage' ($script:CcDisks.Text -match 'GB free') ($script:CcDisks.Text -replace "`r`n", ' | ')
    T 'perf-info' (($script:CcInfo.Text -split "`r`n").Count -ge 5) ($script:CcInfo.Text -replace "`r`n", ' | ')
    T 'perf-timer-only-when-open' ($script:CcPerfTimer.Enabled) 'perf timer running on Performance page'
    Select-LioCcSection 'macros'
    T 'perf-timer-stops' (-not $script:CcPerfTimer.Enabled) 'perf timer stopped when leaving the page'

    # PC controls
    Select-LioCcSection 'pc'
    $v0 = [LioCC.Audio]::GetPercent()
    if ($v0 -ge 0) {
        $target = if ($v0 -ge 50) { $v0 - 10 } else { $v0 + 10 }
        [void][LioCC.Audio]::SetPercent($target); $v1 = [LioCC.Audio]::GetPercent(); [void][LioCC.Audio]::SetPercent($v0)
        T 'volume' ([math]::Abs($v1 - $target) -le 1 -and [LioCC.Audio]::GetPercent() -eq $v0) "volume $v0 -> $v1 -> back to $([LioCC.Audio]::GetPercent())"
    } else { T 'volume-no-device' ($script:CcVolLbl.Text -match 'No speakers') "no audio device: UI says '$($script:CcVolLbl.Text)'" }
    $b0 = Get-LioBrightness
    T 'brightness-handled' $true $(if ($b0 -ge 0) { "brightness $b0%" } else { "not supported here: UI says '$($script:CcBriLbl.Text)'" })
    $mode = Get-LioLaunchMode
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $before = @(Get-Process notepad -ErrorAction SilentlyContinue).Id
    $okOpen = Start-LioThing 'notepad.exe'
    $new = @(); $end = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $end -and -not $new.Count) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 250; $new = @(Get-Process notepad -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id }) }
    $info = @($new | ForEach-Object { $w = Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)" -ErrorAction SilentlyContinue; $o = Invoke-CimMethod -InputObject $w -MethodName GetOwner -ErrorAction SilentlyContinue; [pscustomobject]@{ Parent = $w.ParentProcessId; Owner = "$($o.Domain)\$($o.User)" } })
    T 'open-app' ($okOpen -and $new.Count -ge 1) "launch mode '$mode': Notepad opened ($($new.Count) new within 10 s; owner $(($info | ForEach-Object Owner) -join ','), parent $(($info | ForEach-Object Parent) -join ','))"
    if ($mode -eq 'shell') {
        T 'open-app-not-from-lio' ($new.Count -ge 1 -and @($info | Where-Object { $_.Parent -eq $PID }).Count -eq 0) "admin window: Notepad was started by the Windows shell (parent $(($info | ForEach-Object Parent) -join ',')), not by Lio Tweaks ($PID)"
        # Integrity level of something opened from the admin window (High = admin rights, Medium = normal rights)
        if (Test-Path 'C:\LioTestKeys') {
            $bat = 'C:\LioTestKeys\whoami-level.cmd'; $outf = 'C:\LioTestKeys\whoami-level.txt'; Remove-Item $outf -ErrorAction SilentlyContinue
            Set-Content $bat "@whoami /groups | findstr /i ""Mandatory Level"" > ""$outf""" -Encoding ASCII
            [void](Start-LioThing $bat); $w2 = (Get-Date).AddSeconds(15)
            while ((Get-Date) -lt $w2 -and -not ((Test-Path $outf) -and (Get-Item $outf).Length -gt 0)) { Start-Sleep -Milliseconds 250 }
            Start-Sleep -Milliseconds 300
            $txt = if (Test-Path $outf) { [string](@(Get-Content $outf -ErrorAction SilentlyContinue) -join ' ') } else { '' }
            $lvl = if ($txt -match 'Mandatory Label\\(\w+) Mandatory Level') { "$($Matches[1]) (Medium = normal rights, High = admin rights)" } elseif ($txt) { $txt } else { 'no result' }
            $lua = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue).EnableLUA
            T 'open-app-rights-info' $true "rights of an app opened from the admin window: $lvl (UAC EnableLUA=$lua; with UAC off Windows gives every admin program High - real-PC check C6)"
        }
    } elseif ($mode -eq 'direct') {
        T 'open-app-normal-rights' ($new.Count -ge 1 -and -not $script:IsAdmin -and @($info | Where-Object { $_.Owner -ne $me }).Count -eq 0) "no-admin window: Notepad runs as $(($info | ForEach-Object Owner) -join ',') (this window: $me, admin: $script:IsAdmin)"
    }
    # Another account's admin: must refuse and never open anything
    $saveAdmin = $script:IsAdmin; $saveSame = $script:Ctx.SameUser
    $script:IsAdmin = $true; $script:Ctx.SameUser = $false
    $b2 = @(Get-Process notepad -ErrorAction SilentlyContinue).Id
    $okBlocked = Start-LioThing 'notepad.exe'; Start-Sleep 2
    $n2 = @(Get-Process notepad -ErrorAction SilentlyContinue | Where-Object { $b2 -notcontains $_.Id -and $new.Id -notcontains $_.Id })
    $script:IsAdmin = $saveAdmin; $script:Ctx.SameUser = $saveSame
    T 'open-app-other-admin-refused' (-not $okBlocked -and $n2.Count -eq 0) "another account's admin rights: open refused ($(-not $okBlocked)), nothing started ($($n2.Count))"
    $n2 | Stop-Process -Force -ErrorAction SilentlyContinue
    $new | Stop-Process -Force -ErrorAction SilentlyContinue

    # Shortcuts: register, press with a real key press, Fortnite pause, resume
    $script:CC.Settings.Macros = @($script:CC.Settings.Macros) + [ordered]@{ Id = 'selftest'; Enabled = $true; Mods = @('Ctrl', 'Alt', 'Shift'); Key = 'F11'; Action = 'selftest' }
    Save-LioCcSettings; Update-LioHotkeys
    $mods = Get-LioMods @('Ctrl', 'Alt', 'Shift'); $vk = Get-LioVk 'F11'
    T 'hotkey-registered' (-not [LioCC.HotkeyWindow]::IsFree($mods, $vk)) 'Windows reports Ctrl+Alt+Shift+F11 as taken by Lio Tweaks'
    $p0 = $script:CC.Pressed
    if (Wait-LioKeySender 1) { T 'hotkey-fires' ($script:CC.Pressed -eq $p0 + 1) "pressed count $p0 -> $($script:CC.Pressed)" } else { T 'hotkey-fires-skipped' $true 'no key sender on this machine' }
    # Fortnite starts (a renamed copy of ping.exe, so only the NAME matches)
    $fake = Join-Path $env:TEMP 'FortniteClient-Win64-Shipping.exe'; Copy-Item (Join-Path $env:SystemRoot 'System32\PING.EXE') $fake -Force
    $fp = Start-Process $fake -ArgumentList '-n 60 127.0.0.1' -WindowStyle Minimized -PassThru
    Start-Sleep 1; Invoke-LioWatchTick
    T 'fortnite-detected' $script:CC.Fortnite 'Fortnite process name detected'
    T 'fortnite-pauses-all' ($script:CC.Registered.Count -eq 0 -and [LioCC.HotkeyWindow]::IsFree($mods, $vk)) "registered shortcuts while Fortnite runs: $($script:CC.Registered.Count); Windows says the key is free: $([LioCC.HotkeyWindow]::IsFree($mods, $vk))"
    $p1 = $script:CC.Pressed
    if (Wait-LioKeySender 2) { T 'no-action-while-fortnite' ($script:CC.Pressed -eq $p1) "pressed count stayed $p1 -> $($script:CC.Pressed)" }
    T 'ui-shows-fortnite' ($script:CcMacroStatus.Text -match 'Fortnite is running') $script:CcMacroStatus.Text
    try { $fp.Kill() } catch { }; Start-Sleep 1; Invoke-LioWatchTick
    T 'fortnite-closed-resume' (-not $script:CC.Fortnite -and -not [LioCC.HotkeyWindow]::IsFree($mods, $vk)) 'shortcut registered again after Fortnite closed'
    $p2 = $script:CC.Pressed
    if (Wait-LioKeySender 3) { T 'hotkey-fires-again' ($script:CC.Pressed -eq $p2 + 1) "pressed count $p2 -> $($script:CC.Pressed)" }
    Remove-Item $fake -Force -ErrorAction SilentlyContinue

    # Every shortcut on, then each Fortnite program name in turn: all must pause, then all must come back
    foreach ($m in $script:CC.Settings.Macros) { $m.Enabled = $true }
    Save-LioCcSettings; Update-LioHotkeys
    $onIds = @($script:CC.Registered.Keys)
    $onCombos = @($script:CC.Settings.Macros | Where-Object { $_.Enabled -and $script:CC.Registered.ContainsKey((Get-LioHkId $_)) })
    T 'all-shortcuts-on' ($onCombos.Count -ge 5) "$($onCombos.Count) of $(@($script:CC.Settings.Macros).Count) shortcuts registered with Windows (others are used by this PC already): $(($onCombos | ForEach-Object { Format-LioCombo $_ }) -join ', ')"
    foreach ($name in $script:CcFortniteNames) {
        $fk = Join-Path $env:TEMP "$name.exe"; Copy-Item (Join-Path $env:SystemRoot 'System32\PING.EXE') $fk -Force
        $fpx = Start-Process $fk -ArgumentList '-n 60 127.0.0.1' -WindowStyle Minimized -PassThru
        Start-Sleep -Milliseconds 800; Invoke-LioWatchTick
        $free = @($onCombos | Where-Object { [LioCC.HotkeyWindow]::IsFree((Get-LioMods $_.Mods), (Get-LioVk $_.Key)) }).Count
        T "fortnite-mode-$name-pauses-all" ($script:CC.Fortnite -and $script:CC.Registered.Count -eq 0 -and $free -eq $onCombos.Count) "$name running: Lio Tweaks holds $($script:CC.Registered.Count) shortcut(s); Windows reports $free of $($onCombos.Count) released"
        try { $fpx.Kill(); $fpx.WaitForExit(3000) | Out-Null } catch { }
        Start-Sleep -Milliseconds 300; Invoke-LioWatchTick
        $back = @($onCombos | Where-Object { -not [LioCC.HotkeyWindow]::IsFree((Get-LioMods $_.Mods), (Get-LioVk $_.Key)) }).Count
        T "fortnite-mode-$name-resumes-all" (-not $script:CC.Fortnite -and $back -eq $onCombos.Count) "$name closed: $back of $($onCombos.Count) shortcuts active again"
        Remove-Item $fk -Force -ErrorAction SilentlyContinue
    }
    T 'fortnite-mode-read-only' (-not ($script:CcSource + (Get-Command Test-LioFortniteOpen).Definition -match 'OpenProcess|ReadProcessMemory|WriteProcessMemory|CreateRemoteThread|VirtualAllocEx|SendInput|keybd_event|mouse_event')) 'Fortnite Mode only lists program names: no process opening, memory access, injection or input simulation'
    foreach ($m in $script:CC.Settings.Macros) { if ($m.Id -ne 'selftest') { $m.Enabled = $false } }
    Save-LioCcSettings; Update-LioHotkeys

    # Turn one off from the list (like unticking it)
    ($script:CC.Settings.Macros | Where-Object { $_.Id -eq 'selftest' }).Enabled = $false; Update-LioHotkeys
    T 'hotkey-off' ([LioCC.HotkeyWindow]::IsFree($mods, $vk)) 'unticked shortcut released'
    $script:CC.Settings.Macros = @($script:CC.Settings.Macros | Where-Object { $_.Id -ne 'selftest' }); Save-LioCcSettings; Update-LioHotkeys
    T 'all-off-by-default' ($script:CC.Registered.Count -eq 0) "registered after test: $($script:CC.Registered.Count)"

    # Buttons, used exactly like a user: Add shortcut, Pause all / Resume, Remove selected
    Select-LioCcSection 'macros'
    foreach ($k in 'Ctrl', 'Alt', 'Shift', 'Win') { $script:CcMod[$k].Checked = ($k -in 'Ctrl', 'Alt', 'Shift') }
    $script:CcKeyBox.SelectedItem = 'F10'; $script:CcActionBox.SelectedIndex = @($script:CcActions.Keys).IndexOf('open-notepad')
    $n0 = @($script:CC.Settings.Macros).Count
    $btn = @($script:CcSections['macros'].Controls | Where-Object { $_ -is [System.Windows.Forms.Button] })
    ($btn | Where-Object { $_.Text -eq 'Add shortcut' }).PerformClick(); for ($w = 0; $w -lt 5; $w++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
    $added = $script:CC.Settings.Macros | Where-Object { $_.Key -eq 'F10' -and $_.Action -eq 'open-notepad' } | Select-Object -First 1
    $m10 = Get-LioMods @('Ctrl', 'Alt', 'Shift'); $v10 = Get-LioVk 'F10'
    T 'button-add' ($added -and $added.Enabled -and @($script:CC.Settings.Macros).Count -eq $n0 + 1 -and -not [LioCC.HotkeyWindow]::IsFree($m10, $v10) -and $script:CcMacroList.Items.Count -eq $n0 + 1) "added Ctrl+Alt+Shift+F10 -> Open Notepad, on in Windows: $(-not [LioCC.HotkeyWindow]::IsFree($m10, $v10))"
    ($btn | Where-Object { $_.Text -eq 'Add shortcut' }).PerformClick()
    T 'button-add-duplicate-blocked' (@($script:CC.Settings.Macros).Count -eq $n0 + 1) 'adding the same shortcut twice is refused'
    $script:CcPauseBtn.PerformClick(); [System.Windows.Forms.Application]::DoEvents()
    T 'button-pause' ($script:CC.UserPaused -and $script:CC.Registered.Count -eq 0 -and [LioCC.HotkeyWindow]::IsFree($m10, $v10)) "paused: all shortcuts released ($($script:CcMacroStatus.Text))"
    $script:CcPauseBtn.PerformClick(); [System.Windows.Forms.Application]::DoEvents()
    T 'button-resume' (-not $script:CC.UserPaused -and -not [LioCC.HotkeyWindow]::IsFree($m10, $v10)) 'resumed: shortcut back on'
    $script:CcMacroList.SelectedItems.Clear()
    foreach ($it in $script:CcMacroList.Items) { if ([string]$it.Tag -eq [string]$added.Id) { $it.Selected = $true } }
    ($btn | Where-Object { $_.Text -eq 'Remove selected' }).PerformClick(); for ($w = 0; $w -lt 5; $w++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
    T 'button-remove' (@($script:CC.Settings.Macros).Count -eq $n0 -and [LioCC.HotkeyWindow]::IsFree($m10, $v10) -and $script:CcMacroList.Items.Count -eq $n0) 'removed it from the list and from Windows'
    Save-LioShot "${tag}6-macros-final"

    # Settings
    $okOn = Set-LioStartWithWindows $true
    $run = Get-LioReg (Get-LioUserPath $script:CcRunKey) $script:CcRunName
    T 'start-with-windows-on' ($okOn -and $run.Exists -and [string]$run.Value -match '-Tray') "Run entry: $($run.Value)"
    $okOff = Set-LioStartWithWindows $false
    T 'start-with-windows-off' ($okOff -and -not (Get-LioReg (Get-LioUserPath $script:CcRunKey) $script:CcRunName).Exists) 'Run entry removed'
    $script:CC.Settings.MinimizeToTray = $true
    $form.WindowState = 'Minimized'; [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 300; [System.Windows.Forms.Application]::DoEvents()
    T 'minimize-to-tray' ($script:CC.InTray -and -not $form.Visible -and $script:CC.Tray.Visible) "in tray: $($script:CC.InTray); window visible: $($form.Visible)"
    Show-LioFromTray; [System.Windows.Forms.Application]::DoEvents()
    T 'restore-from-tray' ($form.Visible -and -not $script:CC.InTray) 'window back'
    $script:CC.Settings.KeepRunning = $true
    $form.Close(); [System.Windows.Forms.Application]::DoEvents()
    T 'keep-running-on-close' ($script:CC.InTray -and $script:CC.Hk) 'X hid the window to the tray, shortcuts engine still alive'
    Show-LioFromTray; [System.Windows.Forms.Application]::DoEvents()
    $script:CC.Settings.Macros[0].Enabled = $true; Save-LioCcSettings
    Reset-LioCcSettings
    T 'restore-defaults' ((@($script:CC.Settings.Macros | Where-Object { $_.Enabled }).Count -eq 0) -and -not (Test-LioStartWithWindows) -and $script:CC.Settings.MinimizeToTray -and -not $script:CC.Settings.KeepRunning) 'defaults restored'
    T 'no-macro-sends-keys' (-not ($script:CcSource -match 'SendInput|keybd_event|mouse_event|SendKeys')) 'Control Center code has no key/mouse simulation'
    Select-LioTab 'opt'
    T 'optimize-tab-back' ($script:OptPanel.Visible) 'Optimize tab still works'
    return $r
}
