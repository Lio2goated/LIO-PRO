# Fake Windows for the safety tests (test-safety.ps1 and the child processes it starts).
# Dot-source AFTER LioEngine.ps1 so these replace the engine's Windows calls. Nothing here touches a real PC.
#   $script:REG                     fake registry, "<path>|<name>" -> @{ Kind; Value }
#   $script:RegLog                  every registry write/delete, in order
#   $script:PC                      power plans, active plan, USB values, power mode
#   $script:Acl                     fake permissions per path (see Get-LioAclInfo below); default = protected
#   $script:IcaclsExit              exit code the fake icacls returns (0 = success)
#   $script:GoneAccounts            SIDs whose Windows profile no longer exists
#   $script:RP                      restore point behaviour: 'ok' | 'throw' | 'daily'
$script:REG = @{}; $script:RegLog = New-Object System.Collections.Generic.List[string]
function Get-LioReg($Path, $Name) { $k = "$Path|$Name"; if ($script:REG.ContainsKey($k)) { return @{ Exists = $true; Kind = $script:REG[$k].Kind; Value = $script:REG[$k].Value } }; return @{ Exists = $false; Kind = $null; Value = $null } }
function Set-LioReg($Path, $Name, $Kind, $Value) {
    if (Get-Command Assert-LioRegistryWritable -ErrorAction SilentlyContinue) { Assert-LioRegistryWritable }   # same guard as the real writer
    if ($Kind -eq 'DWord') { $Value = [int32]([int64]$Value) }
    $script:RegLog.Add("set $Path|$Name=$Value"); $script:REG["$Path|$Name"] = @{ Kind = $Kind; Value = $Value }
}
function Remove-LioReg($Path, $Name) {
    if (Get-Command Assert-LioRegistryWritable -ErrorAction SilentlyContinue) { Assert-LioRegistryWritable }
    $script:RegLog.Add("del $Path|$Name"); [void]$script:REG.Remove("$Path|$Name")
}
$script:PC = @{ Plans = [ordered]@{ '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Balanced'; '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'High performance' }; Active = '381b4222-f694-41f0-9685-ff5bb260df2e'; Usb = @{}; ModernStandby = $false; Overlay = $null; UserMode = $null }
function Invoke-Powercfg {
    $a = @($args)
    switch ($a[0]) {
        '/getactivescheme' { return "Power Scheme GUID: $($script:PC.Active)  ($($script:PC.Plans[$script:PC.Active]))" }
        '/list' { return ($script:PC.Plans.Keys | ForEach-Object { "Power Scheme GUID: $_  ($($script:PC.Plans[$_]))" }) }
        '/a' { if ($script:PC.ModernStandby) { return 'Standby (S0 Low Power Idle) Network Connected' } return 'Standby (S3)' }
        '-duplicatescheme' {
            if ($a[1] -ne 'e9a42b02-d5df-448d-aa00-03f14749eb61' -and -not $script:PC.Plans.Contains($a[1])) { return 'Unable to perform operation. The power scheme does not exist.' }
            $g = if ($a.Count -ge 3 -and $a[2]) { ([string]$a[2]).ToLower() } else { [guid]::NewGuid().ToString() }
            $script:PC.Plans[$g] = 'copy'; return "Power Scheme GUID: $g  (High performance)"
        }
        '/changename' { $script:PC.Plans[$a[1]] = $a[2]; return }
        '/setactive' { if ($script:PC.Plans.Contains($a[1])) { $script:PC.Active = $a[1] }; return }
        '/delete' { $script:PC.Plans.Remove($a[1]); return }
        '/query' { $u = $script:PC.Usb[$a[1]]; if (-not $u) { $u = @{ Ac = 1; Dc = 1 } }; return "    Current AC Power Setting Index: 0x{0:x8}`n    Current DC Power Setting Index: 0x{1:x8}" -f $u.Ac, $u.Dc }
        '/setacvalueindex' { if (-not $script:PC.Usb[$a[1]]) { $script:PC.Usb[$a[1]] = @{ Ac = 1; Dc = 1 } }; $script:PC.Usb[$a[1]].Ac = [int]$a[4]; return }
        '/setdcvalueindex' { if (-not $script:PC.Usb[$a[1]]) { $script:PC.Usb[$a[1]] = @{ Ac = 1; Dc = 1 } }; $script:PC.Usb[$a[1]].Dc = [int]$a[4]; return }
    }
}
function Get-LioPowerOverlay { return $script:PC.Overlay }
function Set-LioPowerOverlay($g) { $script:PC.Overlay = $g; return $true }
function Get-LioUserPowerMode { return $script:PC.UserMode }
function Set-LioUserPowerMode($g) { if ($script:PC.UserMode) { $script:PC.UserMode = $g }; return [bool]$script:PC.UserMode }
function Test-LioOnBattery { return $false }
function Test-LioFortniteRunning { return $false }
function Get-LioFortniteExe { return $null }
function Get-LioDisplays { [pscustomobject]@{ Device = '\\.\DISPLAY1'; Width = 1920; Height = 1080; CurrentHz = 60; MaxHz = 144 } }
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) if ($ClassName -eq 'Win32_OperatingSystem') { [pscustomobject]@{ LastBootUpTime = (Get-Date).AddHours(-3); BuildNumber = 22631 } } }

# ---- folder permissions: one fake ACL per path; anything not listed is protected ----
$script:SidAdmins = 'S-1-5-32-544'; $script:SidSystem = 'S-1-5-18'; $script:SidUsers = 'S-1-5-32-545'
$script:Acl = @{}
function New-FakeAcl([string]$Owner = 'S-1-5-32-544', [bool]$Protected = $true, $Extra = @()) {
    $rules = @(@{ Sid = 'S-1-5-18'; Allow = $true; Rights = 0x1F01FF }, @{ Sid = 'S-1-5-32-544'; Allow = $true; Rights = 0x1F01FF }, @{ Sid = 'S-1-5-32-545'; Allow = $true; Rights = 0x1200A9 }) + @($Extra)
    return @{ OwnerSid = $Owner; Protected = $Protected; Rules = $rules }
}
function Get-LioAclInfo([string]$Path) {
    $key = [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $a = if ($script:Acl.ContainsKey($key)) { $script:Acl[$key] } else { New-FakeAcl }
    $isLink = $false; try { $isLink = [bool]((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) } catch { }
    return @{ OwnerSid = $a.OwnerSid; Protected = $a.Protected; Rules = $a.Rules; IsLink = $isLink }
}
function Set-FakeAcl([string]$Path, $Acl) { $script:Acl[[IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar)] = $Acl }
$script:IcaclsExit = 0; $script:IcaclsCalls = New-Object System.Collections.Generic.List[string]
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) {
    if ($Exe -eq 'icacls.exe') { $script:IcaclsCalls.Add(($ArgList -join ' ')); return @{ Output = @("fake icacls exit $script:IcaclsExit"); ExitCode = $script:IcaclsExit } }
    return @{ Output = @(); ExitCode = 0 }
}
# The old engine (d8cd118) runs icacls through Invoke-LioNative and ignores the result: the fake reports the same failure
function Invoke-LioNative($Exe, [object[]]$ArgList) { if ($Exe -eq 'icacls.exe') { $script:IcaclsCalls.Add(($ArgList -join ' ')); $global:LASTEXITCODE = $script:IcaclsExit; return @("fake icacls exit $script:IcaclsExit") }; return @() }
function Test-LioAdmin { return $true }

# ---- Windows accounts ----
#   $script:MachineSid        this PC's account-domain SID (local accounts are <MachineSid>-<RID>); $null = cannot be read
#   $script:GoneAccounts      deleted from Windows: no profile entry, and the account database has no such user
#   $script:LookupErrors      the profile list cannot be read for this SID (e.g. registry error)
#   $script:NameErrors        no profile entry, and asking the account database fails
#   $script:ProfileGone       no profile entry, but the account still exists
#   $script:DomainOffline     a DOMAIN account (not local), no profile entry, domain controller out of reach: a name
#                             lookup answers "not mapped" exactly as it would for a deleted account
$script:MachineSid = 'S-1-5-21-111'
$script:GoneAccounts = @(); $script:LookupErrors = @(); $script:NameErrors = @(); $script:ProfileGone = @(); $script:DomainOffline = @()
function Get-LioProfileListState([string]$Sid) {
    if ($Sid -in $script:LookupErrors) { return 'Error' }
    if ($Sid -in @($script:GoneAccounts) + @($script:NameErrors) + @($script:ProfileGone) + @($script:DomainOffline)) { return 'Absent' }
    return 'Present'
}
function Get-LioMachineSid { return $script:MachineSid }
# This PC's own account database only knows local accounts; for anything else it has no answer
function Get-LioLocalUserState([string]$Sid) {
    if (-not $script:MachineSid -or $Sid -notmatch ('^' + [regex]::Escape([string]$script:MachineSid) + '-[0-9]+$')) { return 'Error' }
    if ($Sid -in $script:NameErrors -or $Sid -in $script:LookupErrors) { return 'Error' }
    if ($Sid -in $script:GoneAccounts) { return 'Absent' }
    return 'Present'
}
# What a SID -> name lookup answers (used by the 0fd8929 engine): "not mapped" for deleted accounts AND for domain
# accounts whose domain controller is out of reach
function Resolve-LioSidName([string]$Sid) {
    if ($Sid -in $script:NameErrors -or $Sid -in $script:LookupErrors) { return 'Error' }
    if ($Sid -in $script:GoneAccounts -or $Sid -in $script:DomainOffline) { return 'NotMapped' }
    return 'Mapped'
}
# The cce0a86 engine asked only "does the profile-list key exist?" (Test-Path), so any lookup problem counted as deleted
function Test-LioAccountExists([string]$Sid) { return ((Get-LioProfileListState $Sid) -eq 'Present') }

# ---- restore points ----
$script:RP = 'ok'; $script:RPMade = 0
function Checkpoint-Computer { param($Description, $RestorePointType, $WarningAction, $WarningVariable, $ErrorAction)
    switch ($script:RP) {
        'throw' { throw 'System Protection is turned off (0x80042306)' }
        'daily' { Set-Variable -Name $WarningVariable -Scope 1 -Value @('A new system restore point cannot be created because one has already been created within the past 1440 minutes.'); return }
        default { $script:RPMade++ }
    }
}
function Get-ComputerRestorePoint { param($ErrorAction) if ($script:RPMade) { $o = [pscustomobject]@{ Description = 'Before Void Gaming Tweaks'; CreationTime = '20991231000000.000000-000' }; $o | Add-Member -MemberType ScriptMethod -Name ConvertToDateTime -Value { param($x) Get-Date } -PassThru } }

# ---- one Windows account's view: which player, which backup file ----
function Use-FakeAccount([string]$Sid, [string]$Name = 'PC\player') {
    $script:Ctx.Sid = $Sid; $script:Ctx.UserName = $Name; $script:Ctx.SameUser = $true
    if (-not $script:Ctx.ProfilePath) { $script:Ctx.ProfilePath = Join-Path $env:ProgramData '..\Users\player' }
    $script:BackupFile = Join-Path $script:LioRoot "backup-$Sid.json"
}
# New code: Open-LioSession takes this account's lock and reads the backups. The old code has no lock, so the
# tests fall back to what the old app did at start: read the backup. Returns @{ Ok; State; Problem }.
function Open-TestSession([int]$WaitSeconds = 0) {
    if (Get-Command Open-LioSession -ErrorAction SilentlyContinue) { return (Open-LioSession -WaitSeconds $WaitSeconds) }
    if (Get-Command Protect-LioFolder -ErrorAction SilentlyContinue) { Protect-LioFolder }   # what the old app did at start (Initialize-LioContext)
    Read-LioBackup; return @{ Ok = $true; State = $script:BackupState; Problem = $null; OldCode = $true }
}
function Close-TestSession { if (Get-Command Close-LioSession -ErrorAction SilentlyContinue) { Close-LioSession } }
