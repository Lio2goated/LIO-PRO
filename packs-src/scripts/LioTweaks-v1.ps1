<#
  =====================================================================
   LIO TWEAKS - version 1 UNDO ONLY
   Created by slpet lio  -  https://liostweaks.netlify.app

   This script only puts back settings that the original Lio Tweaks
   version 1 changed. It cannot change anything else and cannot optimize.
   Backups are read from your own account's folder:
       %LOCALAPPDATA%\LioTweaks
   Every backup file is checked completely before anything is changed:
     - only the 16 settings version 1 ever changed can be restored;
     - power plan and network adapter IDs, DNS addresses and USB power
       values must have exactly the form version 1 wrote;
     - the file must be small, not a link, and owned by you or by
       Administrators/Windows.
   If anything in a backup is unexpected, nothing at all is changed and the
   backup is kept. A backup is deleted only after every setting in it was
   restored. Run with -Mode Validate to check backups without changing anything.
  =====================================================================
#>
param(
    [ValidateSet('fps', 'input', 'network', 'all')]
    [string]$Pack = 'all',

    [ValidateSet('Undo', 'Validate', 'Apply')]
    [string]$Mode = 'Undo',

    # Validate only: check this one file (for support), print a JSON verdict, change nothing
    [string]$BackupPath
)

$ErrorActionPreference = 'Stop'
try { $Host.UI.RawUI.WindowTitle = "Lio Tweaks v1 - $Pack - $Mode" } catch { }
# The account's real folder (not whatever the LOCALAPPDATA variable says)
$BackupDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LioTweaks'
$PackNames = @{ fps = 'FPS Boost Pack'; input = 'Input Delay Pack'; network = 'Network & Ping Pack' }
$script:Done = New-Object System.Collections.Generic.List[string]
$script:Skipped = New-Object System.Collections.Generic.List[string]
$script:NeedsRestart = $false
$script:Failed = $false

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
function Write-Fail($text) { Write-Host "  [NOT RESTORED] $text" -ForegroundColor Red; $script:Failed = $true }
function Write-Info($text) { Write-Host "         $text" -ForegroundColor Gray }

# ---------------------------------------------------------------------
#  Safety checks
# ---------------------------------------------------------------------
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Get-V1FileOwnerSid($Path) {
    try { return (Get-Acl -LiteralPath $Path).GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { return $null }
}
function Get-V1TrustedOwners {
    $t = @('S-1-5-32-544', 'S-1-5-18')   # Administrators, SYSTEM (version 1 always ran as administrator)
    try { $t += [Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { }
    return $t
}
# The account whose desktop this window runs on (the person at the PC). Version 1 kept its backups in the folder of the
# account that ran it as administrator; if an administrator approved the prompt for a standard user, that is not the
# player's folder, so Undo refuses instead of restoring someone else's settings.
function Get-V1DesktopSid {
    try {
        $session = (Get-Process -Id $PID).SessionId
        $ex = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Select-Object -First 1
        if ($ex) { return (Invoke-CimMethod -InputObject $ex -MethodName GetOwnerSid).Sid }
    } catch { }
    return $null
}
function Get-V1CurrentSid { try { return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { return $null } }
function Test-V1SameAccount {
    $me = Get-V1CurrentSid
    $desk = Get-V1DesktopSid
    if (-not $desk -or -not $me) { return $true }   # no desktop to compare with (e.g. a remote shell): the running account is used
    return ($desk -eq $me)
}
function Test-V1Link($Path) {
    try { return [bool]((Get-Item -LiteralPath $Path -Force -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint) } catch { return $false }
}

# ---------------------------------------------------------------------
#  What version 1 could change (identical in every released version 1)
# ---------------------------------------------------------------------
$Allowed = @{
    fps     = @('HKCU:\Software\Microsoft\GameBar|AutoGameModeEnabled', 'HKCU:\Software\Microsoft\GameBar|AllowAutoGameMode', 'HKCU:\System\GameConfigStore|GameDVR_Enabled',
                'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR|AppCaptureEnabled', 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers|HwSchMode',
                'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize|EnableTransparency')
    input   = @('HKCU:\Control Panel\Mouse|MouseSpeed', 'HKCU:\Control Panel\Mouse|MouseThreshold1', 'HKCU:\Control Panel\Mouse|MouseThreshold2', 'HKCU:\Control Panel\Keyboard|KeyboardDelay',
                'HKCU:\Control Panel\Keyboard|KeyboardSpeed', 'HKCU:\Control Panel\Accessibility\StickyKeys|Flags', 'HKCU:\Control Panel\Accessibility\Keyboard Response|Flags',
                'HKCU:\Control Panel\Accessibility\ToggleKeys|Flags')
    network = @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile|NetworkThrottlingIndex', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization|DODownloadMode')
}
$AllowedType = @{ fps = 'DWord'; input = 'String'; network = 'DWord' }   # the type version 1 wrote, and Windows keeps, for each pack's settings
$GuidOnly = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
$BuiltInPlans = @('381b4222-f694-41f0-9685-ff5bb260df2e', 'a1841308-3541-4fab-bc81-f71556f20b4a', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', 'e9a42b02-d5df-448d-aa00-03f14749eb61')
$LioPlanName = 'Lio Tweaks Performance'
$MaxBytes = 64KB

function Get-BackupPath($p) { Join-Path $BackupDir "backup-$p.json" }
function Test-IsObject($x) { return ($null -ne $x -and $x.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) }
# A JSON list as PowerShell hands it over (Windows PowerShell 5.1 and PowerShell 7 may use different list types)
function Test-IsList($x) { return ($null -ne $x -and $x -isnot [string] -and $x -isnot [System.Collections.IDictionary] -and $x -is [System.Collections.IList]) }
function Test-IsInteger($x) { return ($x -is [int] -or $x -is [long] -or $x -is [int16] -or $x -is [byte]) }
function Test-IpList([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $true }
    $parts = @($Text -split '[,\s]+' | Where-Object { $_ })
    if ($parts.Count -gt 4) { return $false }
    foreach ($ip in $parts) {
        $x = $null
        $form = ($ip -match '^\d{1,3}(\.\d{1,3}){3}$') -or ($ip -match '^[0-9a-fA-F:.]+$' -and $ip.Contains(':'))
        if (-not $form -or -not [System.Net.IPAddress]::TryParse($ip, [ref]$x)) { return $false }
    }
    return $true
}

# Reads and checks one backup file completely. Changes nothing. Returns @{ State = Missing | Ok | Invalid; Problem; Data }.
function Test-V1Backup([string]$p, [string]$Path) {
    $r = @{ State = 'Invalid'; Problem = $null; Data = $null }
    $path = if ($Path) { $Path } else { Get-BackupPath $p }
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { $r.State = 'Missing'; return $r }
    if (Test-V1Link $dir) { $r.Problem = "the folder $dir is a link to another location"; return $r }
    if (-not (Test-Path -LiteralPath $path)) { $r.State = 'Missing'; return $r }
    if (Test-V1Link $path) { $r.Problem = 'the backup file is a link to another file'; return $r }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $r.Problem = 'a folder is where the backup file should be'; return $r }
    try {
        $owner = Get-V1FileOwnerSid $path
        if ($owner -notin @(Get-V1TrustedOwners)) { $r.Problem = "the backup file belongs to another account ($owner)"; return $r }
        $len = (Get-Item -LiteralPath $path -Force).Length
        if ($len -eq 0) { $r.Problem = 'the file is empty'; return $r }
        if ($len -gt $MaxBytes) { $r.Problem = 'the file is larger than 64 KB'; return $r }
        $text = (New-Object Text.UTF8Encoding($false, $true)).GetString([IO.File]::ReadAllBytes($path))
        if ($text.Length -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }   # Windows PowerShell 5.1 wrote a byte order mark
        $raw = $text | ConvertFrom-Json
    } catch { $r.Problem = "the file could not be read ($($_.Exception.Message))"; return $r }
    if (-not (Test-IsObject $raw)) { $r.Problem = 'the file does not contain a version 1 backup'; return $r }
    $fields = @($raw.PSObject.Properties.Name)
    $extra = @($fields | Where-Object { $_ -notin @('created', 'registry', 'powerPrevious', 'powerCreated', 'usbSuspend', 'dns') })
    if ($extra.Count) { $r.Problem = "the file has fields version 1 never wrote ($($extra -join ', '))"; return $r }
    # Version 1 always wrote all six fields (Read-Backup creates them all, Save-Backup writes the whole record), with
    # registry and dns as lists. A file without them is not a version 1 backup.
    $missing = @(@('created', 'registry', 'powerPrevious', 'powerCreated', 'usbSuspend', 'dns') | Where-Object { $_ -notin $fields })
    if ($missing.Count) { $r.Problem = "the file is missing fields every version 1 backup has ($($missing -join ', '))"; return $r }
    if (-not (Test-IsList $raw.registry)) { $r.Problem = "the registry list is not a list"; return $r }
    if (-not (Test-IsList $raw.dns)) { $r.Problem = "the DNS list is not a list"; return $r }
    if ($null -ne $raw.created -and ($raw.created -isnot [string] -and $raw.created -isnot [datetime])) { $r.Problem = 'the creation date is not valid'; return $r }

    $reg = @(); $seen = @{}
    foreach ($e in @($raw.registry)) {
        # Version 1 never wrote an empty slot in the list: a null element means the file was damaged or edited, and
        # restoring "the rest" would be a partial restore of a damaged backup
        if ($null -eq $e) { $r.Problem = 'the registry list has an empty element'; return $r }
        if (-not (Test-IsObject $e)) { $r.Problem = 'a registry entry is not valid'; return $r }
        $ef = @($e.PSObject.Properties.Name)
        if (@($ef | Where-Object { $_ -notin @('Path', 'Name', 'Existed', 'Type', 'Value') }).Count -or $ef.Count -ne 5) { $r.Problem = 'a registry entry has unexpected fields'; return $r }
        $key = "$($e.Path)|$($e.Name)"
        if ($e.Path -isnot [string] -or $e.Name -isnot [string] -or $key -notin $Allowed[$p]) { $r.Problem = "the backup names a setting this pack never changed ($($e.Path)\$($e.Name))"; return $r }
        if ($seen.ContainsKey($key.ToLowerInvariant())) { $r.Problem = "the setting $key is listed twice"; return $r }
        $seen[$key.ToLowerInvariant()] = $true
        if ($e.Existed -isnot [bool]) { $r.Problem = "the setting $key is not valid"; return $r }
        if ($e.Existed) {
            if ($e.Type -ne $AllowedType[$p]) { $r.Problem = "the saved value of $key has the type '$($e.Type)', but this setting is always $($AllowedType[$p])"; return $r }
            if ($e.Type -eq 'DWord') {
                if (-not (Test-IsInteger $e.Value) -or [int64]$e.Value -lt [int32]::MinValue -or [int64]$e.Value -gt [uint32]::MaxValue) { $r.Problem = "the saved value of $key is not a valid number"; return $r }
            } elseif ($e.Type -eq 'String') {
                if ($e.Value -isnot [string] -or $e.Value.Length -gt 64 -or $e.Value -notmatch '^[\x20-\x7E]*$') { $r.Problem = "the saved value of $key is not valid"; return $r }
            } else { $r.Problem = "the saved value of $key has a type version 1 never restored ($($e.Type))"; return $r }
        } elseif ($null -ne $e.Type -or $null -ne $e.Value) { $r.Problem = "the setting $key is marked as not existing but has a value"; return $r }
        $reg += $e
    }

    $prev = $raw.powerPrevious; $created = $raw.powerCreated
    foreach ($g in @($prev, $created)) { if ($null -ne $g -and ($g -isnot [string] -or ($g -ne '' -and $g -notmatch $GuidOnly))) { $r.Problem = 'a power plan ID is not valid'; return $r } }
    if (($prev -or $created) -and $p -ne 'fps') { $r.Problem = 'this pack never changed the power plan'; return $r }
    if ($created) {
        if ($created.ToLowerInvariant() -in $BuiltInPlans) { $r.Problem = 'the backup names a Windows built-in power plan as created by Lio Tweaks'; return $r }
        if ($prev -and $created.ToLowerInvariant() -eq $prev.ToLowerInvariant()) { $r.Problem = 'the created power plan is the same as the previous one'; return $r }
    }

    $usb = $raw.usbSuspend
    if ($null -ne $usb) {
        if ($p -ne 'input') { $r.Problem = 'this pack never changed USB power settings'; return $r }
        if (-not (Test-IsObject $usb) -or @($usb.PSObject.Properties.Name | Where-Object { $_ -notin @('scheme', 'ac', 'dc') }).Count) { $r.Problem = 'the USB power record is not valid'; return $r }
        if ([string]$usb.scheme -notmatch $GuidOnly -or -not (Test-IsInteger $usb.ac) -or -not (Test-IsInteger $usb.dc) -or [int]$usb.ac -notin 0, 1 -or [int]$usb.dc -notin 0, 1) { $r.Problem = 'the USB power values are not valid'; return $r }
    }

    $dns = @()
    foreach ($d in @($raw.dns)) {
        if ($null -eq $d) { $r.Problem = 'the DNS list has an empty element'; return $r }
        if ($p -ne 'network') { $r.Problem = 'this pack never changed DNS settings'; return $r }
        # Version 1 wrote every DNS record as exactly { guid, index, name, staticServers }: the adapter's InterfaceGuid,
        # its ifIndex, its name, and the static servers read from the registry - '' when the adapter used automatic DNS.
        # staticServers is therefore always a string: a missing or null value is not "automatic", it is a damaged record.
        if (-not (Test-IsObject $d)) { $r.Problem = 'a DNS record is not valid'; return $r }
        $df = @($d.PSObject.Properties.Name)
        $dm = @(@('guid', 'index', 'name', 'staticServers') | Where-Object { $_ -notin $df })
        if ($dm.Count) { $r.Problem = "a DNS record is missing $($dm -join ', ')"; return $r }
        if (@($df | Where-Object { $_ -notin @('guid', 'index', 'name', 'staticServers') }).Count) { $r.Problem = 'a DNS record has unexpected fields'; return $r }
        if ($d.guid -isnot [string] -or $d.guid -notmatch '^\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}$') { $r.Problem = 'a network adapter ID is not valid'; return $r }
        if (-not (Test-IsInteger $d.index) -or [int64]$d.index -lt 0) { $r.Problem = 'a network adapter number is not valid'; return $r }
        if ($d.name -isnot [string] -or $d.name.Length -gt 256) { $r.Problem = 'a network adapter name is not valid'; return $r }
        if ($d.staticServers -isnot [string]) { $r.Problem = "the saved DNS servers of adapter $($d.guid) are missing or not text (version 1 always saved them, '' for automatic)"; return $r }
        if (-not (Test-IpList $d.staticServers)) { $r.Problem = 'saved DNS servers are not valid IP addresses (at most 4)'; return $r }
        $dns += $d
    }
    # It must hold something this pack can restore. Version 1 recorded the original value BEFORE each change, so even an
    # interrupted apply saved at least one item; a backup with nothing in it cannot be one this pack wrote.
    $useful = $reg.Count
    switch ($p) { 'fps' { if ($prev) { $useful++ }; if ($created) { $useful++ } } 'input' { if ($usb) { $useful++ } } 'network' { $useful += $dns.Count } }
    if (-not $useful) { $r.Problem = 'the backup holds no saved settings for this pack'; return $r }
    $r.State = 'Ok'
    $r.Data = @{ registry = $reg; powerPrevious = $prev; powerCreated = $created; usbSuspend = $usb; dns = $dns }
    return $r
}

# ---------------------------------------------------------------------
#  Restore (only ever called with a backup that passed Test-V1Backup)
# ---------------------------------------------------------------------
function Restore-Registry($B) {
    $failedBefore = $script:Failed; $script:Failed = $false
    foreach ($e in @($B.registry)) {
        try {
            if ($e.Existed) {
                if (-not (Test-Path $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
                $v = $e.Value
                if ($e.Type -eq 'DWord') { $v = [int64]$v; if ($v -gt [int32]::MaxValue) { $v = [int32]($v - 4294967296) } }
                New-ItemProperty -Path $e.Path -Name $e.Name -PropertyType $e.Type -Value $v -Force | Out-Null
            } elseif (Test-Path $e.Path) {
                Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction Stop
            }
        } catch {
            if ($e.Existed -or $_.Exception.Message -notmatch 'does not exist|not exist at path|Property .* does not exist') { Write-Fail "Couldn't restore $($e.Path)\$($e.Name): $($_.Exception.Message)" }
        }
    }
    $ok = -not $script:Failed
    $script:Failed = $failedBefore -or $script:Failed
    return $ok
}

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

$GuidPattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
function Get-ActiveScheme { $o = (powercfg /getactivescheme) -join ' '; if ($o -match $GuidPattern) { return $Matches[0].ToLowerInvariant() } return $null }
function Get-SchemeLine($guid) { return (@(powercfg /list) | Where-Object { $_ -match [regex]::Escape($guid) } | Select-Object -First 1) }
function Test-Scheme($guid) { if (-not $guid) { return $false }; return [bool](Get-SchemeLine $guid) }

$UsbSub = '2a737441-1930-4402-8d77-b2bebba308a3'
$UsbSet = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
function Get-UsbSuspend($scheme) {
    $out = (powercfg /query $scheme $UsbSub $UsbSet 2>$null) -join "`n"
    $hex = @([regex]::Matches($out, ':\s*0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    if ($hex.Count -ge 2) { return @{ ac = $hex[$hex.Count - 2]; dc = $hex[$hex.Count - 1] } }
    return $null
}

function Invoke-FpsUndo($B) {
    if ((Restore-Registry $B) -and @($B.registry).Count) { Write-Ok 'Game Mode, Game DVR, GPU scheduling and transparency settings restored' }
    $script:NeedsRestart = $true
    $prev = $B.powerPrevious; $created = $B.powerCreated
    if ($prev) {
        if (-not (Test-Scheme $prev)) {
            Write-Fail "The power plan you used before ($prev) is no longer on this PC, so it could not be switched back. Choose a power plan in Control Panel > Power Options; this backup is kept."
        } elseif ((Get-ActiveScheme) -ne $prev.ToLowerInvariant()) {
            powercfg /setactive $prev | Out-Null
            if ((Get-ActiveScheme) -eq $prev.ToLowerInvariant()) { Write-Ok 'Your previous power plan is active again' } else { Write-Fail 'Windows did not switch back to your previous power plan.' }
        }
    }
    if ($created -and (Test-Scheme $created)) {
        $line = [string](Get-SchemeLine $created)
        if ($line -notmatch [regex]::Escape("($LioPlanName)")) {
            Write-Fail "The power plan $created is no longer named '$LioPlanName', so it was not deleted (it may be yours now). Delete it yourself in Control Panel > Power Options if you do not need it."
        } elseif ((Get-ActiveScheme) -eq $created.ToLowerInvariant()) {
            Write-Fail "'$LioPlanName' is still the active power plan (your previous plan is no longer on this PC), so it was not deleted. Choose another plan in Control Panel > Power Options, then run Undo again."
        } else {
            powercfg /delete $created | Out-Null
            if (Test-Scheme $created) { Write-Fail "Windows did not delete the '$LioPlanName' power plan." } else { Write-Ok "'$LioPlanName' power plan removed" }
        }
    }
}

function Invoke-InputUndo($B) {
    $regOk = Restore-Registry $B
    Update-MouseLive
    Update-KeyboardLive
    if ($regOk -and @($B.registry).Count) { Write-Ok 'Mouse, keyboard and accessibility settings restored' }
    $u = $B.usbSuspend
    if ($u -and -not (Test-Scheme $u.scheme)) {
        Write-Fail "The power plan the USB power setting was saved for ($($u.scheme)) is no longer on this PC, so the setting could not be put back. This backup is kept."
    } elseif ($u) {
        powercfg /setacvalueindex $u.scheme $UsbSub $UsbSet ([int]$u.ac) | Out-Null
        powercfg /setdcvalueindex $u.scheme $UsbSub $UsbSet ([int]$u.dc) | Out-Null
        if ((Get-ActiveScheme) -eq ([string]$u.scheme).ToLowerInvariant()) { powercfg /setactive $u.scheme | Out-Null }
        $now = Get-UsbSuspend $u.scheme
        if ($now -and $now.ac -eq [int]$u.ac -and $now.dc -eq [int]$u.dc) { Write-Ok 'USB selective suspend restored' } else { Write-Fail 'Windows did not put the USB power setting back.' }
    }
}

function Invoke-NetworkUndo($B) {
    if ((Restore-Registry $B) -and @($B.registry).Count) { Write-Ok 'Network throttling and Windows Update sharing settings restored' }
    foreach ($d in @($B.dns)) {
        try {
            $a = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceGuid -eq $d.guid } | Select-Object -First 1
            if (-not $a) { Write-Fail "Network adapter '$($d.name)' ($($d.guid)) is not on this PC now, so its saved DNS could not be put back. This backup is kept; run Undo again when the adapter is connected."; continue }
            if ([string]::IsNullOrWhiteSpace($d.staticServers)) {
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses
                Write-Ok "DNS on '$($a.Name)' set back to automatic"
            } else {
                $servers = @($d.staticServers -split '[,\s]+' | Where-Object { $_ })
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $servers
                Write-Ok "DNS on '$($a.Name)' set back to $($servers -join ', ')"
            }
        } catch { Write-Fail "Couldn't restore DNS on $($d.name): $($_.Exception.Message)" }
    }
    ipconfig /flushdns | Out-Null
    $script:NeedsRestart = $true
}

# =====================================================================
#  MAIN (skipped when the file is dot-sourced, e.g. by tests)
# =====================================================================
if ($MyInvocation.InvocationName -ne '.') {
    Write-Title "LIO TWEAKS v1  -  $(if ($Pack -eq 'all') { 'Ultimate Bundle' } else { $PackNames[$Pack] })  -  $Mode"
    if ($env:OS -ne 'Windows_NT') { Write-Host '  This pack only runs on Windows.' -ForegroundColor Red; exit 1 }
    if ($Mode -eq 'Apply') {
        Write-Host '  This old version (v1) can only UNDO its earlier changes. To optimize, open the Void Gaming Tweaks Optimizer.' -ForegroundColor Yellow
        exit 1
    }
    if ($BackupPath) {
        if ($Mode -ne 'Validate') { Write-Host '  -BackupPath can only be used with -Mode Validate.' -ForegroundColor Red; exit 1 }
        $vp = if ($Pack -eq 'all') { ([IO.Path]::GetFileNameWithoutExtension($BackupPath) -replace '^backup-', '' -replace '\..*$', '') } else { $Pack }
        if ($vp -notin @('fps', 'input', 'network')) { Write-Host '  Name the pack with -Pack fps, input or network.' -ForegroundColor Red; exit 1 }
        $c = Test-V1Backup $vp $BackupPath
        $verdict = [ordered]@{ file = $BackupPath; pack = $vp; state = $c.State; problem = $c.Problem; settings = @(@($c.Data.registry) | Where-Object { $_ } | ForEach-Object { "$($_.Path)\$($_.Name)" }) }
        [Console]::Out.WriteLine(($verdict | ConvertTo-Json -Compress))
        if ($c.State -eq 'Invalid') { exit 2 }
        exit 0
    }
    if ($Mode -eq 'Undo' -and -not (Test-Admin)) {
        Write-Host '  Please run the .bat file instead (it asks Windows for permission).' -ForegroundColor Red
        exit 1
    }
    if ($Mode -eq 'Undo' -and -not (Test-V1SameAccount)) {
        Write-Host '  Windows is running this Undo as a different account from the one signed in at this PC (an administrator approved it).' -ForegroundColor Red
        Write-Host '  Version 1 kept its backups in the folder of the account that ran it, so this would restore that account''s settings, not yours.' -ForegroundColor Red
        Write-Host '  Nothing was changed. Sign in to Windows as the account that ran Lio Tweaks version 1 (an administrator) and run Undo there.' -ForegroundColor Yellow
        exit 2
    }
    # Input first: its USB setting may belong to the 'Lio Tweaks Performance' plan, which the FPS Undo removes
    $packs = if ($Pack -eq 'all') { @('input', 'network', 'fps') } else { @($Pack) }

    # 1. Check every backup first. If any is unexpected, nothing at all is changed.
    $checked = @{}; $bad = @()
    foreach ($p in $packs) {
        $c = Test-V1Backup $p; $checked[$p] = $c
        if ($c.State -eq 'Invalid') { $bad += $p; Write-Host ("  [STOPPED] {0}: {1}. The backup was kept exactly as it is." -f $PackNames[$p], $c.Problem) -ForegroundColor Red }
        elseif ($c.State -eq 'Missing') { Write-Skip "$($PackNames[$p]): nothing to undo - this pack has not been applied on this account." }
        else { Write-Info "$($PackNames[$p]): backup checked - $(@($c.Data.registry).Count) setting(s) can be restored." }
    }
    if ($bad.Count) {
        Write-Title 'NOTHING WAS CHANGED'
        Write-Host '  A backup did not pass the safety check, so no setting was changed and every backup was kept.' -ForegroundColor Red
        Write-Info 'Need help? Contact Void Gaming Tweaks support and include this window.'
        exit 2
    }
    if ($Mode -eq 'Validate') {
        Write-Title 'CHECK FINISHED'
        Write-Host '  Every backup passed the safety check. Nothing was changed.' -ForegroundColor White
        exit 0
    }

    # 2. Restore. A backup is deleted only when every setting in it was restored.
    $logFile = Join-Path $BackupDir ("log-{0}-undo-{1}.txt" -f $Pack, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if (Test-Path -LiteralPath $BackupDir) { try { Start-Transcript -Path $logFile -Force | Out-Null } catch { } }
    $kept = @()
    foreach ($p in $packs) {
        $c = $checked[$p]; if ($c.State -ne 'Ok') { continue }
        Write-Host ''
        Write-Host ("  --- {0} ---" -f $PackNames[$p]) -ForegroundColor Magenta
        $script:Failed = $false
        try {
            switch ($p) { 'fps' { Invoke-FpsUndo $c.Data } 'input' { Invoke-InputUndo $c.Data } 'network' { Invoke-NetworkUndo $c.Data } }
        } catch { Write-Fail "Unexpected error: $($_.Exception.Message)" }
        if ($script:Failed) { $kept += $p; Write-Info 'Not everything was restored, so this backup was kept. Run Undo again after fixing the problem shown above.' }
        else {
            try { Remove-Item -LiteralPath (Get-BackupPath $p) -Force; Write-Info 'Everything was restored, so this backup was removed.' }
            catch { $kept += $p; Write-Info "Everything was restored, but the backup could not be removed ($($_.Exception.Message))." }
        }
    }

    Write-Title 'FINISHED'
    Write-Host ("  {0} change(s) restored, {1} skipped." -f $script:Done.Count, $script:Skipped.Count) -ForegroundColor White
    if ($kept.Count) { Write-Host "  Kept for another Undo: $(($kept | ForEach-Object { $PackNames[$_] }) -join ', ')." -ForegroundColor Yellow }
    if ($script:NeedsRestart) { Write-Host '  Restart your PC to finish undoing everything.' -ForegroundColor Magenta }
    Write-Info "Backup and log folder: $BackupDir"
    try { Stop-Transcript | Out-Null } catch { }
    if ($kept.Count) { exit 2 }
    exit 0
}
