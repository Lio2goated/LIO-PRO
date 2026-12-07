<#
  Guards for the test tools that may run on real Windows (any OS can load this file; loading it changes nothing).
    Invoke-VoidIsolationGate  the first statements of every tool that CHANGES Windows: refuses unless this is Windows AND
                              Confirm-VoidIsolated allows it
    Get-VoidSandboxEvidence   is this process Windows Sandbox's account ON THIS COMPUTER? (process token, computer name and
                              local machine SID; never environment variables alone)
    Confirm-VoidIsolated      may a tool that CHANGES Windows run here? Only in Windows Sandbox after typing SANDBOX, or on a
                              machine the person explicitly declares disposable (-ThrowawayMachine) after typing
                              THIS-PC-IS-DISPOSABLE. Case-sensitive. Anything else refuses.
    Test-VoidTempFolder       is a path exactly a fresh, protected void-compat-<GUID> folder directly inside a safe system
                              temp folder? Any error means "not trusted".
    New-VoidTempFolder        create one with restrictive permissions from the first moment, and check it
    Remove-VoidTree           delete a folder tree WITHOUT following links, junctions or other reparse points, never outside
                              the folder, and never changing a file that has other hard links
    Get-VoidExistingDataProblem   refuse to work in a folder that already holds data (it is never erased)
#>
function Test-VoidIsWindows { return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) }
function Get-VoidCurrentIdentity { return [Security.Principal.WindowsIdentity]::GetCurrent() }
$script:VoidTrustedSids = @('S-1-5-32-544', 'S-1-5-18')   # Administrators, SYSTEM

# ---------------- Windows Sandbox identity ----------------
# The local machine SID: the domain part of the one built-in Administrator account (RID 500), and every local account
# must share it. Any error, no RID-500 account, several, or a mix of domains: $null (never Sandbox).
function Get-VoidLocalMachineSid {
    try {
        $users = @(Get-LocalUser -ErrorAction Stop)
        $admin = @($users | Where-Object { [string]$_.SID.Value -match '^S-1-5-21-\d+-\d+-\d+-500$' })
        if ($admin.Count -ne 1) { return $null }
        $ms = ([string]$admin[0].SID.Value) -replace '-500$', ''
        foreach ($u in $users) { if ((([string]$u.SID.Value) -replace '-\d+$', '') -ne $ms) { return $null } }
        return $ms
    } catch { return $null }
}
# Sandbox ONLY when all of these come from the process TOKEN and this computer:
#   - the token's account name is exactly <this computer's name>\WDAGUtilityAccount (the account Windows Sandbox signs in),
#   - the token's SID is <this computer's local machine SID>-504 (the fixed RID Windows gives WDAGUtilityAccount).
# A domain account, an account from another machine, or a lookup that fails is never Sandbox. On an everyday PC this
# account exists but is disabled. USERNAME is recorded only to show whether it agrees.
function Get-VoidSandboxEvidence($Identity, [string]$EnvUserName, [string]$ComputerName = $env:COMPUTERNAME, [string]$MachineSid) {
    if (-not $PSBoundParameters.ContainsKey('MachineSid')) { $MachineSid = Get-VoidLocalMachineSid }
    $name = ''; $sid = ''
    try { $name = [string]$Identity.Name; $sid = [string]$Identity.User.Value } catch { }
    $byName = ($ComputerName -match '^[^\\]+$') -and [string]::Equals($name, "$ComputerName\WDAGUtilityAccount", [StringComparison]::OrdinalIgnoreCase)
    $byRid = ($sid -match '^S-1-5-21-\d+-\d+-\d+-504$')
    $byMachine = ($MachineSid -match '^S-1-5-21-\d+-\d+-\d+$') -and ($sid -ceq "$MachineSid-504")
    return [ordered]@{ IsSandbox = ($byName -and $byRid -and $byMachine); TokenName = $name; TokenSid = $sid; NameIsWdagOnThisPc = $byName; RidIs504 = $byRid; SidIsThisMachine = $byMachine; ComputerName = $ComputerName; MachineSid = $MachineSid; EnvUserName = $EnvUserName }
}

# Returns @{ Allowed; Reason; Mode }. $Ask is called as & $Ask <phrase> only when -ConfirmPhrase is empty.
# -ComputerName / -MachineSid are passed on to Get-VoidSandboxEvidence only when given (otherwise it looks them up).
function Confirm-VoidIsolated([string]$Purpose, $Identity, [switch]$ThrowawayMachine, [string]$ConfirmPhrase, [scriptblock]$Ask, [string]$ComputerName, [string]$MachineSid) {
    if (-not $Identity) { return @{ Allowed = $false; Mode = $null; Reason = 'the account running this could not be read' } }
    $ev = @{}
    foreach ($k in 'ComputerName', 'MachineSid') { if ($PSBoundParameters.ContainsKey($k)) { $ev[$k] = $PSBoundParameters[$k] } }
    $sb = Get-VoidSandboxEvidence $Identity @ev
    if ($sb.IsSandbox) { $want = 'SANDBOX'; $mode = 'Windows Sandbox' }
    elseif ($ThrowawayMachine) { $want = 'THIS-PC-IS-DISPOSABLE'; $mode = 'declared disposable machine' }
    else { return @{ Allowed = $false; Mode = $null; Reason = "this is not Windows Sandbox (account $($sb.TokenName), $($sb.TokenSid); computer $($sb.ComputerName); machine SID $($sb.MachineSid)). $Purpose changes real Windows settings, so it only runs in Windows Sandbox, or on a disposable virtual machine when started with -ThrowawayMachine" } }
    $typed = if ($ConfirmPhrase) { $ConfirmPhrase } elseif ($Ask) { [string](& $Ask $want) } else { '' }
    if ($typed -cne $want) { return @{ Allowed = $false; Mode = $mode; Reason = "the confirmation $want was not given (it is case-sensitive)" } }
    return @{ Allowed = $true; Mode = $mode; Reason = "confirmed: $mode" }
}

# The guard every tool that changes Windows runs as its first statement after loading this file. Returns @{ Allowed; Reason }.
function Invoke-VoidIsolationGate([string]$Purpose, [switch]$ThrowawayMachine, [string]$ConfirmPhrase, [string]$Warning) {
    if (-not (Test-VoidIsWindows)) { return @{ Allowed = $false; Reason = "$Purpose only runs on Windows (Windows Sandbox or a disposable virtual machine)" } }
    $id = $null; try { $id = Get-VoidCurrentIdentity } catch { }
    $ask = { param($want) Read-Host "$Warning Type $want to continue" }   # $Warning is this function's (dynamic scope)
    try { return (Confirm-VoidIsolated -Purpose $Purpose -Identity $id -ThrowawayMachine:$ThrowawayMachine -ConfirmPhrase $ConfirmPhrase -Ask $ask) }
    catch { return @{ Allowed = $false; Reason = "the isolation check could not finish ($($_.Exception.Message))" } }
}

# ---------------- paths ----------------
function Get-VoidAttributes([string]$Path) { return [IO.File]::GetAttributes($Path) }
# FAIL CLOSED: $true when the item is a link, junction or other reparse point, AND whenever that cannot be confirmed
# (missing, access denied, any error). Only a readable, ordinary item gives $false.
function Test-VoidReparsePoint([string]$Path) {
    try { return [bool]((Get-VoidAttributes $Path) -band [IO.FileAttributes]::ReparsePoint) } catch { return $true }
}
function Get-VoidTrimmedPath([string]$Path) {
    $f = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($f)
    if ($f.Length -gt $root.Length) { $f = $f.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) }
    return $f
}
# Path forms that are never trusted, checked on the raw text before anything is resolved: network (UNC) paths,
# extended-length and device paths (\\?\, \\.\, \??\), and on Windows anything with a drive-relative or stream colon.
function Get-VoidPathFormProblem([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return 'no path given' }
    if ($Path -match '^[\\/]{2}[?.][\\/]' -or $Path -match '^\\\?\?\\') { return "$Path is an extended-length or device path (\\?\ or \\.\), which is never trusted" }
    if ($Path -match '^[\\/]{2}') { return "$Path is a network (UNC) path, which is never trusted" }
    if ((Test-VoidIsWindows) -and ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2).Contains(':'))) { return "$Path is not a plain local path (drive letter, colon and backslash)" }
    return $null
}
# On Windows, expand 8.3 short names (LORENZ~1) to long names using the file system itself: listing the parent folder with
# the short name as the pattern returns the long name. Any component that cannot be expanded to exactly one entry throws.
function Resolve-VoidLongPath([string]$Path) {
    if (-not (Test-VoidIsWindows) -or $Path -notmatch '~') { return $Path }
    $full = [IO.Path]::GetFullPath($Path)
    $cur = [IO.Path]::GetPathRoot($full)
    foreach ($part in ($full.Substring($cur.Length) -split '[\\/]' | Where-Object { $_ })) {
        if ($part -match '~') {
            $hit = @([IO.Directory]::GetFileSystemEntries($cur, $part))
            if ($hit.Count -ne 1) { throw "the short name $part in $Path could not be expanded" }
            $cur = $hit[0]
        } else { $cur = Join-Path $cur $part }
    }
    return $cur
}
function Test-VoidHasShortName([string]$Path) { return [bool]($Path -match '(^|[\\/])[^\\/]*~\d[^\\/]*') }
function Get-VoidPathCompare { if (Test-VoidIsWindows) { return [StringComparison]::OrdinalIgnoreCase } return [StringComparison]::Ordinal }
# $true when $Path is $Root itself or inside it (both already full, trimmed paths)
function Test-VoidPathInside([string]$Path, [string]$Root, [switch]$AllowEqual) {
    $cmp = Get-VoidPathCompare
    if ([string]::Equals($Path, $Root, $cmp)) { return [bool]$AllowEqual }
    $r = if ($Root.EndsWith([string][IO.Path]::DirectorySeparatorChar)) { $Root } else { $Root + [IO.Path]::DirectorySeparatorChar }
    return $Path.StartsWith($r, $cmp)
}
# Places the system temp folder must never be. Exact: must not BE one of these. Tree: must not be one of these or inside one.
function Get-VoidDangerRoots {
    $exact = @(); $tree = @()
    foreach ($sf in 'UserProfile', 'Desktop', 'MyDocuments', 'LocalApplicationData', 'ApplicationData') { try { $p = [Environment]::GetFolderPath($sf); if ($p) { $exact += $p } } catch { } }
    try { $up = [Environment]::GetFolderPath('UserProfile'); if ($up) { $exact += (Split-Path -Parent $up) } } catch { }   # the folder holding every profile
    foreach ($sf in 'CommonApplicationData', 'Windows', 'System', 'SystemX86', 'ProgramFiles', 'ProgramFilesX86', 'CommonProgramFiles') { try { $p = [Environment]::GetFolderPath($sf); if ($p) { $tree += $p } } catch { } }
    foreach ($e in $env:SystemRoot, $env:windir) { if ($e) { $tree += $e } }
    return @{ Exact = $exact; Tree = $tree }
}
# Checks the system temp folder. Returns @{ Problem; Root } (Problem $null when it is safe).
function Get-VoidTempRootCheck {
    $raw = [IO.Path]::GetTempPath()
    $form = Get-VoidPathFormProblem $raw
    if ($form) { return @{ Problem = "the system temp folder is unsafe: $form"; Root = $null } }
    $tempRoot = Get-VoidTrimmedPath (Resolve-VoidLongPath $raw)
    if (Test-VoidHasShortName $tempRoot) { return @{ Problem = "the system temp folder $tempRoot contains a short (8.3) name that could not be expanded"; Root = $null } }
    $cmp = Get-VoidPathCompare
    if ([string]::Equals($tempRoot, [IO.Path]::GetPathRoot($tempRoot), $cmp)) { return @{ Problem = "the system temp folder is $tempRoot, which is a drive root"; Root = $null } }
    $d = Get-VoidDangerRoots
    foreach ($x in @($d.Exact | Where-Object { $_ })) {
        $xf = Get-VoidTrimmedPath $x
        if ([string]::Equals($tempRoot, $xf, $cmp)) { return @{ Problem = "the system temp folder is $tempRoot, which is a profile or personal folder"; Root = $null } }
    }
    foreach ($x in @($d.Tree | Where-Object { $_ })) {
        $xf = Get-VoidTrimmedPath $x
        if (Test-VoidPathInside $tempRoot $xf -AllowEqual) { return @{ Problem = "the system temp folder $tempRoot is $xf or inside it (ProgramData, Windows or Program Files)"; Root = $null } }
    }
    if (Test-VoidReparsePoint $tempRoot) { return @{ Problem = "the system temp folder $tempRoot is a link or junction, or its attributes could not be read"; Root = $null } }
    return @{ Problem = $null; Root = $tempRoot }
}
# Restrictive permissions for the folder: Windows - owner Administrators, inherited permissions off, full control for
# Administrators and SYSTEM only (a program running WITHOUT elevation, even as the same person, cannot add anything).
# Other systems - owned by this user, mode 700.
function Get-VoidFolderProtectionProblem([string]$Path) {
    try {
        if (Test-VoidIsWindows) {
            $acl = [IO.Directory]::GetAccessControl($Path)
            $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
            if ($owner -notin $script:VoidTrustedSids) { return "$Path is owned by $owner, not Administrators or SYSTEM" }
            if (-not $acl.AreAccessRulesProtected) { return "$Path still takes permissions from its parent folder" }
            foreach ($r in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
                if ($r.AccessControlType -eq 'Allow' -and $r.IdentityReference.Value -notin $script:VoidTrustedSids) { return "$Path gives $($r.IdentityReference.Value) access" }
            }
            return $null
        }
        $st = (Get-Item -LiteralPath $Path -Force -ErrorAction Stop).UnixStat
        if (-not $st) { return "the permissions of $Path could not be read" }
        if (($st.Mode -band 0x3F) -ne 0) { return ("{0} can be used by other accounts (mode {1})" -f $Path, [Convert]::ToString(($st.Mode -band 0x1FF), 8)) }
        if ([string]$st.UserId -ne [string](& id -u)) { return "$Path is owned by another account (uid $($st.UserId))" }
        return $null
    } catch { return "the permissions of $Path could not be checked ($($_.Exception.Message))" }
}
function New-VoidProtectedDirectory([string]$Path) {
    if (Test-VoidIsWindows) {
        $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
        $system = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
        $ds = New-Object Security.AccessControl.DirectorySecurity
        $ds.SetAccessRuleProtection($true, $false)
        foreach ($s in $admins, $system) { $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($s, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))) }
        $ds.SetOwner($admins)
        [void][IO.Directory]::CreateDirectory($Path, $ds)   # created WITH these permissions, never even briefly without them
    } else {
        [void][IO.Directory]::CreateDirectory($Path)
        [IO.File]::SetUnixFileMode($Path, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute')
    }
}
# Returns @{ Ok; Problem; Full }. Never changes anything.
function Test-VoidTempFolder([string]$Path, [switch]$RequireEmpty, [switch]$RequireProtected) {
    # Any unexpected error means "not trusted"
    try { return (Test-VoidTempFolderCore $Path -RequireEmpty:$RequireEmpty -RequireProtected:$RequireProtected) }
    catch { return @{ Ok = $false; Problem = "the folder could not be checked ($($_.Exception.Message))"; Full = $null } }
}
function Test-VoidTempFolderCore([string]$Path, [switch]$RequireEmpty, [switch]$RequireProtected) {
    $r = @{ Ok = $false; Problem = $null; Full = $null }
    $form = Get-VoidPathFormProblem $Path
    if ($form) { $r.Problem = $form; return $r }
    $root = Get-VoidTempRootCheck
    if ($root.Problem) { $r.Problem = $root.Problem; return $r }
    $tempRoot = $root.Root
    try { $full = Get-VoidTrimmedPath (Resolve-VoidLongPath $Path) } catch { $r.Problem = "the path could not be resolved ($($_.Exception.Message))"; return $r }
    $r.Full = $full
    if (Test-VoidHasShortName $full) { $r.Problem = "$full contains a short (8.3) name that could not be expanded"; return $r }
    $cmp = Get-VoidPathCompare
    # The folder: exactly void-compat-<GUID>, directly inside the system temp folder
    $leaf = [IO.Path]::GetFileName($full)
    if ($leaf -notmatch '^void-compat-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') { $r.Problem = "$full is not named void-compat-<GUID>"; return $r }
    $dirName = [IO.Path]::GetDirectoryName($full)
    if (-not $dirName) { $r.Problem = "$full has no parent folder"; return $r }
    if (-not [string]::Equals((Get-VoidTrimmedPath $dirName), $tempRoot, $cmp)) { $r.Problem = "$full is not directly inside the system temp folder $tempRoot"; return $r }
    if (Test-VoidReparsePoint $full) { $r.Problem = "$full is a link, junction or other reparse point, or does not exist, or its attributes could not be read"; return $r }
    if (-not [IO.Directory]::Exists($full)) { $r.Problem = "$full does not exist or is not a folder"; return $r }
    if ($RequireProtected) { $p = Get-VoidFolderProtectionProblem $full; if ($p) { $r.Problem = $p; return $r } }
    if ($RequireEmpty -and @([IO.Directory]::GetFileSystemEntries($full)).Count) { $r.Problem = "$full is not empty, so it was not made by this run"; return $r }
    $r.Ok = $true
    return $r
}
# Creates a NEW, protected void-compat-<GUID> folder (checks the system temp folder first; refuses if the name already
# exists) and checks it. Returns @{ Ok; Path; Problem }.
function New-VoidTempFolder {
    try { $root = Get-VoidTempRootCheck } catch { return @{ Ok = $false; Path = $null; Problem = "the system temp folder could not be checked ($($_.Exception.Message))" } }
    if ($root.Problem) { return @{ Ok = $false; Path = $null; Problem = "$($root.Problem); nothing was created" } }
    $path = Join-Path $root.Root ('void-compat-' + [guid]::NewGuid().ToString())
    if ([IO.Directory]::Exists($path) -or [IO.File]::Exists($path)) { return @{ Ok = $false; Path = $null; Problem = "$path already exists" } }
    try { New-VoidProtectedDirectory $path }
    catch {
        $why = $_.Exception.Message
        if ([IO.Directory]::Exists($path) -and -not (Test-VoidReparsePoint $path)) { try { [IO.Directory]::Delete($path, $false) } catch { } }
        return @{ Ok = $false; Path = $null; Problem = "could not create the protected folder ${path}: $why" }
    }
    $v = Test-VoidTempFolder $path -RequireEmpty -RequireProtected
    if (-not $v.Ok) {
        # It is the empty folder this call just made: remove only that (not recursive, and never a link)
        if (-not (Test-VoidReparsePoint $path)) { try { [IO.Directory]::Delete($path, $false) } catch { } }
        return @{ Ok = $false; Path = $null; Problem = $v.Problem }
    }
    return @{ Ok = $true; Path = $v.Full; Problem = $null }
}

# ---------------- link-safe delete ----------------
# The number of hard links of a file, or $null when it cannot be read (then the file is never changed or deleted).
function Get-VoidLinkCount([string]$Path) {
    try {
        if (Test-VoidIsWindows) {
            if (-not ('VoidLinkInfo' -as [type])) {
                Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class VoidLinkInfo {
    // BY_HANDLE_FILE_INFORMATION: 13 DWORDs (each FILETIME is two DWORDs), 52 bytes, nNumberOfLinks at offset 40
    [StructLayout(LayoutKind.Sequential)] public struct Info { public uint Attr, CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, WrittenLow, WrittenHigh, Vol, SizeHigh, SizeLow, Links, IdHigh, IdLow; }
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info i);
    public static long Links(SafeFileHandle h) { Info i; if (!GetFileInformationByHandle(h, out i)) return -1; return i.Links; }
}
'@
            }
            $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
            try { $n = [VoidLinkInfo]::Links($fs.SafeFileHandle) } finally { $fs.Dispose() }
            if ($n -lt 1) { return $null }
            return [long]$n
        }
        $st = (Get-Item -LiteralPath $Path -Force -ErrorAction Stop).UnixStat
        if (-not $st) { return $null }
        return [long]$st.HardlinkCount
    } catch { return $null }
}
# Deletes a folder tree without ever following a link, junction or other reparse point. Rules:
#   - every folder's attributes are read AGAIN immediately before it is listed (a folder swapped for a junction after its
#     parent was listed is caught and left alone), and a folder is removed only non-recursively;
#   - anything whose attributes cannot be read, any link, and anything that resolves outside the folder is left in place
#     and reported;
#   - a file is deleted only when it has exactly one hard link; its read-only flag is cleared only then (otherwise the
#     flag of a file somewhere else would change). Files with other hard links are left and reported.
# Returns @{ Ok; Problems }. -BeforeListing is for tests only: called with each folder just before it is re-checked.
function Remove-VoidTree([string]$Path, [scriptblock]$BeforeListing) {
    $problems = New-Object System.Collections.Generic.List[string]
    try { $a = Get-VoidAttributes $Path }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return @{ Ok = $true; Problems = @() } }
    catch { return @{ Ok = $false; Problems = @("$Path could not be checked ($($_.Exception.Message)); nothing was deleted") } }
    if ($a -band [IO.FileAttributes]::ReparsePoint) { return @{ Ok = $false; Problems = @("$Path is a link or junction; it was not deleted and nothing it points to was touched") } }
    if (-not ($a -band [IO.FileAttributes]::Directory)) { return @{ Ok = $false; Problems = @("$Path is not a folder; nothing was deleted") } }
    $rootFull = Get-VoidTrimmedPath $Path
    $clear = {
        param([string]$Dir)
        if ($BeforeListing) { & $BeforeListing $Dir }
        # Checked again right before listing: still a real folder inside the tree, not a link
        $da = $null; try { $da = Get-VoidAttributes $Dir } catch { }
        if ($null -eq $da) { $problems.Add("$Dir could not be checked again before listing; left in place"); return $false }
        if ($da -band [IO.FileAttributes]::ReparsePoint) { $problems.Add("$Dir became a link or junction; it was left in place and nothing it points to was touched"); return $false }
        if (-not ($da -band [IO.FileAttributes]::Directory)) { $problems.Add("$Dir is no longer a folder; left in place"); return $false }
        if (-not (Test-VoidPathInside (Get-VoidTrimmedPath $Dir) $rootFull -AllowEqual)) { $problems.Add("$Dir is outside $rootFull; left in place"); return $false }
        $empty = $true
        foreach ($e in @([IO.Directory]::GetFileSystemEntries($Dir))) {
            if (-not (Test-VoidPathInside (Get-VoidTrimmedPath $e) $rootFull)) { $problems.Add("$e is outside $rootFull; left in place"); $empty = $false; continue }
            $ea = $null; try { $ea = Get-VoidAttributes $e } catch { }
            if ($null -eq $ea) { $problems.Add("$e could not be checked; left in place"); $empty = $false; continue }
            if ($ea -band [IO.FileAttributes]::ReparsePoint) { $problems.Add("$e is a link or junction; it was left in place and nothing it points to was touched"); $empty = $false; continue }
            if ($ea -band [IO.FileAttributes]::Directory) {
                if (& $clear $e) {
                    if (Test-VoidReparsePoint $e) { $problems.Add("$e became a link or junction; left in place"); $empty = $false; continue }
                    try { [IO.Directory]::Delete($e, $false) } catch { $problems.Add("$e could not be deleted: $($_.Exception.Message)"); $empty = $false }
                } else { $empty = $false }
                continue
            }
            $links = Get-VoidLinkCount $e
            if ($links -ne 1) {
                $problems.Add($(if ($null -eq $links) { "$e : its hard-link count could not be read; it was left unchanged" } else { "$e has $links hard links (another name points to the same file); it was left unchanged" }))
                $empty = $false; continue
            }
            try {
                if ($ea -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($e, ($ea -band (-bnot [IO.FileAttributes]::ReadOnly))) }
                [IO.File]::Delete($e)
            } catch { $problems.Add("$e could not be deleted: $($_.Exception.Message)"); $empty = $false }
        }
        return $empty
    }
    if (& $clear $rootFull) {
        if (Test-VoidReparsePoint $rootFull) { $problems.Add("$rootFull became a link or junction; left in place") }
        else { try { [IO.Directory]::Delete($rootFull, $false) } catch { $problems.Add("$rootFull could not be deleted: $($_.Exception.Message)") } }
    }
    return @{ Ok = ($problems.Count -eq 0); Problems = @($problems) }
}

# A folder a tool is about to write into must not already hold anything: existing data (for example real v1 backups)
# is never erased or overwritten. Returns $null when the folder does not exist or is an empty, ordinary folder.
function Get-VoidExistingDataProblem([string]$Folder) {
    try {
        if (-not [IO.Directory]::Exists($Folder) -and -not [IO.File]::Exists($Folder)) {
            # A dangling link reports "does not exist" but is still something
            try { [void](Get-VoidAttributes $Folder); return "$Folder exists as a broken link; it was not touched" } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return $null }
        }
        if (Test-VoidReparsePoint $Folder) { return "$Folder is a link or junction (or could not be checked); it was not touched" }
        if (-not [IO.Directory]::Exists($Folder)) { return "$Folder is a file, not a folder; it was not touched" }
        $n = @([IO.Directory]::GetFileSystemEntries($Folder)).Count
        if ($n) { return "$Folder already holds $n item(s), possibly real version 1 backups; they are never erased - use a fresh Windows Sandbox, or move them away yourself" }
        return $null
    } catch { return "$Folder could not be checked ($($_.Exception.Message)); nothing was touched" }
}
