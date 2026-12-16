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
    New-VoidTempFolder        create one with restrictive permissions from the first moment, then check it and record its
                              identity through ONE open handle (Get-VoidFolderCheck); on any failure nothing is deleted
                              and the location is reported
    Remove-VoidTree           delete exactly the folder New-VoidTempFolder created (recorded identity) through a native helper
                              that opens every item relative to its parent's handle, verifies it is the item the listing
                              named, checks owner and permissions, and lists/deletes through that same handle
    Enter-/Exit-VoidAdminDefaultOwner   Windows: save this process's default owner, make it Administrators, restore it
                              (two attempts at most; restored only when the original is read back)
    Get-VoidV1FolderProblem   capture-on-windows.ps1: LOCALAPPDATA must be valid and its LioTweaks folder unused
    Get-VoidExistingDataProblem   refuse to work in a folder that already holds data (it is never erased)
#>
function Test-VoidIsWindows { return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) }
# Path SYNTAX follows the file system actually in use (identical to Test-VoidIsWindows on real Windows; kept separate so
# simulated-Windows tests on Linux still check Linux paths with Linux rules)
function Test-VoidWindowsPaths { return ([IO.Path]::DirectorySeparatorChar -eq '\') }
function Get-VoidCurrentIdentity { return [Security.Principal.WindowsIdentity]::GetCurrent() }
$script:VoidTrustedSids = @('S-1-5-32-544', 'S-1-5-18')   # Administrators, SYSTEM
# Write data, append, write extended attributes, delete child, write attributes, delete, change permissions, take ownership, generic all, generic write
$script:VoidWriteRights = 0x2 -bor 0x4 -bor 0x10 -bor 0x40 -bor 0x100 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000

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
# On Linux, when the native helper is available, the item is first checked without following a link (IO.File.GetAttributes
# follows a link, which updates the link's access time): a link reports ReparsePoint without being followed, a missing item
# throws FileNotFoundException, and anything that cannot be checked throws. Only an item that is not a link is then read
# with GetAttributes. When the helper cannot be loaded, GetAttributes alone is used, as before; nothing can be deleted then,
# because the cleanup and the identity capture both need the helper and refuse without it.
function Get-VoidAttributes([string]$Path) {
    if (-not (Test-VoidIsWindows) -and -not (Initialize-VoidNative)) {
        $ty = [VoidSafeTree]::UnixTypeNoFollow($Path, (Get-VoidUnixArch))
        if ($ty -eq -2) { throw (New-Object System.IO.FileNotFoundException("$Path does not exist", $Path)) }
        if ($ty -lt 0) { throw (New-Object System.IO.IOException("$Path could not be checked without following links")) }
        if ($ty -eq 0xA000) { return [IO.FileAttributes]::ReparsePoint }
    }
    return [IO.File]::GetAttributes($Path)
}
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
    if ((Test-VoidWindowsPaths) -and ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2).Contains(':'))) { return "$Path is not a plain local path (drive letter, colon and backslash)" }
    return $null
}
# On Windows, expand 8.3 short names (LORENZ~1) to long names using the file system itself: listing the parent folder with
# the short name as the pattern returns the long name. Any component that cannot be expanded to exactly one entry throws.
function Resolve-VoidLongPath([string]$Path) {
    if (-not (Test-VoidWindowsPaths) -or $Path -notmatch '~') { return $Path }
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
function Get-VoidPathCompare { if (Test-VoidWindowsPaths) { return [StringComparison]::OrdinalIgnoreCase } return [StringComparison]::Ordinal }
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
# The access rules of the top folder (Windows): only Administrators and SYSTEM may be allowed in, plus OWNER RIGHTS with
# no write rights, inherited by folders AND files (ContainerInherit + ObjectInherit) and neither InheritOnly nor
# NoPropagateInherit. Returns $null when the rules pass, otherwise the problem. $Rules: FileSystemAccessRule objects
# (kept separate from reading them so the rule logic can be tested without Windows).
function Get-VoidRootRuleProblem([string]$Path, [object[]]$Rules) {
    $ownerRightsOk = $false
    foreach ($r in $Rules) {
        if ($r.AccessControlType -ne 'Allow') { continue }
        $who = $r.IdentityReference.Value
        if ($who -in $script:VoidTrustedSids) { continue }
        if ($who -eq 'S-1-3-4' -and -not ([int64][int]$r.FileSystemRights -band $script:VoidWriteRights)) {
            if (($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -or ($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::NoPropagateInherit)) { return "$Path has an OWNER RIGHTS entry marked inherit-only or no-propagate ($($r.PropagationFlags))" }
            if (($r.InheritanceFlags -band 'ContainerInherit') -and ($r.InheritanceFlags -band 'ObjectInherit')) { $ownerRightsOk = $true }
            continue
        }
        return "$Path gives $who access"
    }
    if (-not $ownerRightsOk) { return "$Path has no inherited OWNER RIGHTS entry limiting owners to reading" }
    return $null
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
            return (Get-VoidRootRuleProblem $Path @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])))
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
        # OWNER RIGHTS, inherited by everything inside: whoever owns an item gets only these rights, not the owner's
        # automatic right to change its permissions (so an item owned by the person's own account cannot be reopened
        # by a program running without elevation)
        $ownerRights = New-Object Security.Principal.SecurityIdentifier('S-1-3-4')
        $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($ownerRights, 'ReadAndExecute, Synchronize', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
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
# exists), then checks it and records its identity through ONE open handle (Get-VoidFolderCheck). Returns
# @{ Ok; Path; Identity; LeftAt; Problem }. NOTHING is ever deleted here: if creation, checking or identity capture
# fails, whatever stands at the path is left exactly as it is and its location is returned in LeftAt (and named in
# Problem), because it may no longer be the folder this call made. -TestHook is for tests only: called as
# & $TestHook <phase> <path> with phase 'created' (made, not yet checked) and 'opened' (the check's handle is open).
function New-VoidTempFolder([scriptblock]$TestHook) {
    try { $root = Get-VoidTempRootCheck } catch { return @{ Ok = $false; Path = $null; Identity = $null; LeftAt = $null; Problem = "the system temp folder could not be checked ($($_.Exception.Message)); nothing was created" } }
    if ($root.Problem) { return @{ Ok = $false; Path = $null; Identity = $null; LeftAt = $null; Problem = "$($root.Problem); nothing was created" } }
    $path = Join-Path $root.Root ('void-compat-' + [guid]::NewGuid().ToString())
    if ([IO.Directory]::Exists($path) -or [IO.File]::Exists($path)) { return @{ Ok = $false; Path = $null; Identity = $null; LeftAt = $null; Problem = "$path already exists; nothing was created or deleted" } }
    $fail = {
        param([string]$Why)
        $there = $true; try { $there = [IO.Directory]::Exists($path) -or [IO.File]::Exists($path) -or [bool]([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { $there = $false } catch { $there = $true }
        if ($there) { return @{ Ok = $false; Path = $null; Identity = $null; LeftAt = $path; Problem = "${Why}; nothing was deleted - whatever is at $path was left in place (check it by hand; remove it only if it is the empty folder this run made)" } }
        return @{ Ok = $false; Path = $null; Identity = $null; LeftAt = $null; Problem = "${Why}; nothing is at $path and nothing was deleted" }
    }
    try { New-VoidProtectedDirectory $path }
    catch { return (& $fail "could not create the protected folder ${path}: $($_.Exception.Message)") }
    if ($TestHook) { & $TestHook 'created' $path }
    # The path rules (name, directly inside the system temp folder, plain local form). These read only the path text and
    # attributes; everything about the folder itself is decided below through one handle.
    $v = Test-VoidTempFolder $path
    if (-not $v.Ok) { return (& $fail $v.Problem) }
    # Opened ONCE; location, type, owner, permissions, emptiness and identity all come from that same handle
    $c = Get-VoidFolderCheck $v.Full -RequireEmpty -TestHook $TestHook
    if (-not $c.Ok) { return (& $fail "$($v.Full) did not pass the check made through its own handle ($($c.Problem))") }
    return @{ Ok = $true; Path = $v.Full; Identity = $c.Identity; LeftAt = $null; Problem = $null }
}

# ---------------- link-safe delete (native helper) ----------------
# Cleanup is done by a small native helper (C# 5, so Windows PowerShell 5.1 can compile it). It never opens anything
# inside the tree by a path it has built:
#   Windows: the top folder is opened by path once and must have the identity (volume serial + file ID) recorded when it
#     was created, and pass the same strict owner / inheritance / access-list rules as when it was created. Every item inside is opened RELATIVE TO ITS PARENT'S OPEN HANDLE (NtCreateFile with RootDirectory),
#     by the name the parent's listing returned, as itself (FILE_OPEN_REPARSE_POINT, never followed) and without
#     FILE_SHARE_DELETE (it cannot be renamed, moved or deleted while open). The opened item must be exactly the object
#     the listing named: same file ID (FileIdBothDirectoryInfo) and same volume as its parent. Then, through that handle:
#     not a link, the right kind, its owner AND its whole access list (DACL) must be safe (owner Administrators or
#     SYSTEM; nobody else may do more than read), files must have one hard link. A folder is listed through that same
#     handle; a file's read-only flag is cleared and the file deleted through that same handle (FileDispositionInfo).
#   Linux (where the tests run): the same rules with openat/statx/unlinkat relative to the open parent descriptor; the
#     opened item must have the inode the listing (getdents64) named, on the parent's device; nobody but this account
#     may write to it (mode); a name is removed only if it still refers to the checked object.
# Anything whose identity, owner or permissions cannot be verified is left untouched and reported (a folder's contents
# too). If the helper cannot be loaded, or the system is neither Windows nor Linux (x64/Arm64), nothing is deleted.
$script:VoidNativeSource = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

public static class VoidSafeTree
{
    // ---------------- shared ----------------
    static List<string> problems;
    static Action<string, string> hook;
    static string[] trusted;
    static void Problem(string s) { problems.Add(s); }
    static void Hook(string phase, string path) { if (hook != null) hook(phase, path); }
    static bool IsTrustedIn(string sid, string[] list) { foreach (string t in list) { if (string.Equals(t, sid, StringComparison.OrdinalIgnoreCase)) return true; } return false; }

    // Rights anyone other than Administrators/SYSTEM may hold on an item in the tree: read data/list, read extended
    // attributes, execute/traverse, read attributes, read permissions, synchronize, generic read, generic execute.
    public const uint ReadOnlyRights = 0x1 | 0x8 | 0x20 | 0x80 | 0x20000 | 0x100000 | 0x80000000 | 0x20000000;

    // A binary SID as text (S-R-A-S1-S2...). Null if malformed, including when the bytes from off on are not EXACTLY one
    // SID (8 + 4 * sub-authority count): trailing bytes are refused, so nothing can hide after a SID.
    public static string SidToString(byte[] b, int off)
    {
        if (b == null || off < 0 || b.Length < off + 8) return null;
        int n = b[off + 1];
        if (b[off] != 1 || n > 15 || b.Length != off + 8 + 4 * n) return null;
        long auth = 0; for (int i = 0; i < 6; i++) auth = (auth << 8) | b[off + 2 + i];
        StringBuilder sb = new StringBuilder("S-1-" + auth);
        for (int i = 0; i < n; i++) sb.Append("-" + BitConverter.ToUInt32(b, off + 8 + 4 * i));
        return sb.ToString();
    }
    // Checks a binary DACL. Returns null when only the trusted SIDs may do more than read; otherwise the problem.
    // A missing DACL (anyone may do anything), an entry type that cannot be checked, or a malformed list is a problem.
    // Only ACL revisions 2 (ACL_REVISION) and 4 (ACL_REVISION_DS) are accepted; any other revision byte is refused.
    // Deny entries only take rights away, so they are accepted. Inherit-only entries are checked too (they decide what
    // anything created inside gets).
    public static string EvaluateAcl(byte[] acl, string[] trustedSids)
    {
        if (acl == null) return "has no access list (anyone may change it)";
        if (acl.Length < 8) return "has a malformed access list";
        if (acl[0] != 2 && acl[0] != 4) return "has an access list of unsupported revision " + acl[0] + " (only 2 and 4 are accepted)";
        int size = BitConverter.ToUInt16(acl, 2), count = BitConverter.ToUInt16(acl, 4);
        if (size > acl.Length || size < 8) return "has a malformed access list";
        int off = 8;
        for (int i = 0; i < count; i++)
        {
            if (off + 8 > size) return "has a malformed access list";
            byte type = acl[off]; int aceSize = BitConverter.ToUInt16(acl, off + 2);
            if (aceSize < 8 || off + aceSize > size) return "has a malformed access list";
            if (type == 1) { off += aceSize; continue; }                      // ACCESS_DENIED_ACE
            if (type != 0) return "has an access entry of type " + type + " that cannot be checked";
            uint mask = BitConverter.ToUInt32(acl, off + 4);
            byte[] sidBytes = new byte[aceSize - 8]; Array.Copy(acl, off + 8, sidBytes, 0, aceSize - 8);
            string sid = SidToString(sidBytes, 0);
            if (sid == null) return "has a malformed access entry";
            if (!IsTrustedIn(sid, trustedSids) && (mask & ~ReadOnlyRights) != 0) return "gives " + sid + " rights 0x" + mask.ToString("X8") + " (more than reading)";
            off += aceSize;
        }
        return null;
    }
    public const string OwnerRightsSid = "S-1-3-4";
    // The stricter rule for the top folder itself (what New-VoidProtectedDirectory creates): everything EvaluateAcl
    // requires, AND no allow entry for anyone but the trusted SIDs except OWNER RIGHTS, AND an OWNER RIGHTS entry
    // (read-only, as EvaluateAcl already guarantees) inherited by both folders and files (OBJECT_INHERIT 0x1 and
    // CONTAINER_INHERIT 0x2), so whoever owns an item created inside cannot change its permissions. An OWNER RIGHTS
    // entry marked NO_PROPAGATE_INHERIT (0x4: not passed below the first level) or INHERIT_ONLY (0x8: not applied to the
    // folder itself) is refused outright.
    public const byte ObjectInheritAce = 0x1, ContainerInheritAce = 0x2, NoPropagateInheritAce = 0x4, InheritOnlyAce = 0x8;
    public static string EvaluateRootAcl(byte[] acl, string[] trustedSids)
    {
        string basic = EvaluateAcl(acl, trustedSids);
        if (basic != null) return basic;
        bool ownerRights = false;
        int count = BitConverter.ToUInt16(acl, 4), off = 8;
        for (int i = 0; i < count; i++)
        {
            byte type = acl[off], flags = acl[off + 1]; int aceSize = BitConverter.ToUInt16(acl, off + 2);
            if (type == 0)
            {
                byte[] sidBytes = new byte[aceSize - 8]; Array.Copy(acl, off + 8, sidBytes, 0, aceSize - 8);
                string sid = SidToString(sidBytes, 0);
                if (!IsTrustedIn(sid, trustedSids))
                {
                    if (sid != OwnerRightsSid) return "gives " + sid + " access (only Administrators, SYSTEM and a read-only OWNER RIGHTS entry are allowed on this folder)";
                    if ((flags & (NoPropagateInheritAce | InheritOnlyAce)) != 0) return "has an OWNER RIGHTS entry marked no-propagate or inherit-only (flags 0x" + flags.ToString("X2") + ")";
                    if ((flags & (ObjectInheritAce | ContainerInheritAce)) == (ObjectInheritAce | ContainerInheritAce)) ownerRights = true;
                }
            }
            off += aceSize;
        }
        if (!ownerRights) return "has no inherited OWNER RIGHTS entry limiting owners to reading";
        return null;
    }

    // Deletes the folder tree at root. trustedOwners: Windows SIDs, or Linux uids as text. unixArch: "X64" or "Arm64"
    // (ignored on Windows). expectedRootIdentity: what Identity() returned when the folder was created ("" = not checked).
    // testHook (tests only) is called with ("before-open" | "after-check" | "before-delete", path).
    public static string[] Delete(string root, string[] trustedOwners, string unixArch, string expectedRootIdentity, Action<string, string> testHook)
    {
        problems = new List<string>(); hook = testHook; trusted = trustedOwners ?? new string[0];
        try
        {
            if (Path.DirectorySeparatorChar == '\\') WinDeleteRoot(root, expectedRootIdentity ?? "");
            else if (Directory.Exists("/proc/self/fd") && SetUnixArch(unixArch)) UnixDeleteRoot(root, expectedRootIdentity ?? "");
            else Problem("safe cleanup is only available on Windows and on Linux (x64 or Arm64); nothing was deleted");
        }
        catch (Exception e) { Problem("cleanup stopped (" + e.GetType().Name + ": " + e.Message + "); what was not yet deleted is left in place"); }
        return problems.ToArray();
    }
    // The identity of a folder (Windows: volume serial and file ID; Linux: device and inode), or null.
    public static string Identity(string path, string unixArch)
    {
        if (Path.DirectorySeparatorChar == '\\')
        {
            SafeFileHandle h = CreateFileW(@"\\?\" + Path.GetFullPath(path).TrimEnd('\\'), FILE_READ_ATTRIBUTES | SYNCHRONIZE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero);
            if (h.IsInvalid) { h.Dispose(); return null; }
            using (h) { Info info; if (!GetFileInformationByHandle(h, out info) || (info.Attr & ATTR_REPARSE) != 0) return null; return WinId(info); }
        }
        if (!Directory.Exists("/proc/self/fd") || !SetUnixArch(unixArch)) return null;
        St s = Statx(AT_FDCWD, Path.GetFullPath(path), AT_SYMLINK_NOFOLLOW);
        if (s == null || s.Type == S_IFLNK) return null;
        return UnixId(s);
    }
    public sealed class FolderCheck { public string Identity; public string Problem; }
    // Opens the folder at path ONCE, never following a link, and checks it through that one handle only: its real
    // location is exactly path, it is a folder, its owner and permissions are this tool's (Windows: WinRootSecurityProblem;
    // Linux: owned by a trusted uid, mode 700 or tighter) and, with requireEmpty, it is empty. Its identity is read from
    // that same handle. On Windows the handle is opened without FILE_SHARE_DELETE, so the folder cannot be renamed, moved
    // or deleted while it is checked. Identity is set only when every check passed; otherwise Problem says why.
    // Never changes anything. testHook (tests only) is called with ("opened", path) once the handle is open.
    public static FolderCheck CheckFolder(string path, string[] trustedOwners, string unixArch, bool requireEmpty, Action<string, string> testHook)
    {
        problems = new List<string>(); hook = testHook; trusted = trustedOwners ?? new string[0];
        string id = null;
        try
        {
            if (Path.DirectorySeparatorChar == '\\') id = WinCheckFolder(path, requireEmpty);
            else if (Directory.Exists("/proc/self/fd") && SetUnixArch(unixArch)) id = UnixCheckFolder(path, requireEmpty);
            else Problem("the folder can only be checked safely on Windows and on Linux (x64 or Arm64)");
        }
        catch (Exception e) { Problem("the check stopped (" + e.GetType().Name + ": " + e.Message + ")"); }
        FolderCheck r = new FolderCheck();
        if (problems.Count == 0 && !string.IsNullOrEmpty(id)) r.Identity = id;
        else r.Problem = problems.Count > 0 ? string.Join("; ", problems.ToArray()) : path + ": its identity could not be read";
        return r;
    }

    // ---------------- Windows ----------------
    const uint FILE_LIST_DIRECTORY = 0x1, FILE_READ_ATTRIBUTES = 0x80, FILE_WRITE_ATTRIBUTES = 0x100, DELETE = 0x10000, READ_CONTROL = 0x20000, SYNCHRONIZE = 0x100000;
    const uint FILE_SHARE_READ = 0x1, FILE_SHARE_WRITE = 0x2;          // never FILE_SHARE_DELETE (0x4): nobody may rename or delete what is open
    const uint OPEN_EXISTING = 3, FILE_FLAG_BACKUP_SEMANTICS = 0x02000000, FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;
    // NtCreateFile: open (never create) relative to the parent handle, as itself, synchronously
    const uint FILE_OPEN = 1, FILE_DIRECTORY_FILE = 0x1, FILE_SYNCHRONOUS_IO_NONALERT = 0x20, FILE_NON_DIRECTORY_FILE = 0x40, FILE_OPEN_FOR_BACKUP_INTENT = 0x4000, FILE_OPEN_REPARSE_POINT = 0x00200000, OBJ_CASE_INSENSITIVE = 0x40;
    const uint ATTR_READONLY = 0x1, ATTR_DIRECTORY = 0x10, ATTR_NORMAL = 0x80, ATTR_REPARSE = 0x400;
    const int FileBasicInfoClass = 0, FileDispositionInfoClass = 4, FileIdBothDirectoryInfoClass = 10, FileIdBothDirectoryRestartInfoClass = 11;
    // FILE_ID_BOTH_DIR_INFO: NextEntryOffset @0, FileAttributes @56, FileNameLength (bytes) @60, FileId @96, FileName @104
    public const int DirNext = 0, DirAttr = 56, DirNameLen = 60, DirFileId = 96, DirName = 104;
    const uint OWNER_SECURITY_INFORMATION = 0x1, DACL_SECURITY_INFORMATION = 0x4; const int SE_FILE_OBJECT = 1; const ushort SE_DACL_PROTECTED = 0x1000;

    // BY_HANDLE_FILE_INFORMATION: 13 DWORDs (each FILETIME is two DWORDs), 52 bytes, nNumberOfLinks at offset 40
    [StructLayout(LayoutKind.Sequential)] public struct Info { public uint Attr, CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, WrittenLow, WrittenHigh, Vol, SizeHigh, SizeLow, Links, IdHigh, IdLow; }
    // FILE_BASIC_INFO: four LARGE_INTEGER times (0 = leave unchanged) and the attributes, 40 bytes
    [StructLayout(LayoutKind.Sequential)] public struct BasicInfo { public long Created, Accessed, Written, Changed; public uint Attr; }
    // FILE_ID_BOTH_DIR_INFO up to FileName (layout check only; the listing is read with the Dir* offsets above)
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct IdBothDirInfo { public uint Next, Index; public long Created, Accessed, Written, Changed, EndOfFile, Allocation; public uint Attr, NameLength, EaSize; public byte ShortNameLength; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 12)] public char[] ShortName; public long FileId; }
    [StructLayout(LayoutKind.Sequential)] public struct UnicodeString { public ushort Length, MaximumLength; public IntPtr Buffer; }
    [StructLayout(LayoutKind.Sequential)] public struct ObjectAttributes { public int Length; public IntPtr RootDirectory; public IntPtr ObjectName; public uint Attributes; public IntPtr SecurityDescriptor; public IntPtr SecurityQualityOfService; }
    [StructLayout(LayoutKind.Sequential)] public struct IoStatusBlock { public IntPtr Status; public IntPtr Information; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("ntdll.dll")] static extern int NtCreateFile(out SafeFileHandle handle, uint access, ref ObjectAttributes oa, out IoStatusBlock io, IntPtr allocationSize, uint fileAttributes, uint share, uint disposition, uint options, IntPtr ea, uint eaLength);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info info);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandleEx(SafeFileHandle h, int cls, byte[] buf, uint size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFileInformationByHandle(SafeFileHandle h, int cls, byte[] buf, uint size);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder buf, uint size, uint flags);
    [DllImport("advapi32.dll", SetLastError = true)] static extern uint GetSecurityInfo(SafeFileHandle h, int objectType, uint info, out IntPtr owner, out IntPtr group, out IntPtr dacl, out IntPtr sacl, out IntPtr sd);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetSecurityDescriptorControl(IntPtr sd, out ushort control, out uint revision);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);

    static string WinId(Info i) { return i.Vol.ToString("X8") + ":" + i.IdHigh.ToString("X8") + i.IdLow.ToString("X8"); }
    static string WinFinalPath(SafeFileHandle h)
    {
        StringBuilder sb = new StringBuilder(1024);
        uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
        if (n == 0 || n >= sb.Capacity) return null;
        return sb.ToString();
    }
    static uint Access(bool folder) { return folder ? (FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES | READ_CONTROL | DELETE | SYNCHRONIZE) : (FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES | READ_CONTROL | DELETE | SYNCHRONIZE); }
    // Opens name INSIDE the folder held by parent (NtCreateFile with RootDirectory = parent): the name is looked up in that
    // exact folder object, whatever happens to any path above it. Never follows a link; never creates anything.
    static SafeFileHandle WinOpenRelative(SafeFileHandle parent, string name, bool folder, string display)
    {
        if (name.Length == 0 || name == "." || name == ".." || name.IndexOf('\\') >= 0 || name.IndexOf('/') >= 0) { Problem(display + " has an unusable name; left in place"); return null; }
        IntPtr nameBuf = Marshal.StringToHGlobalUni(name);
        IntPtr us = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(UnicodeString)));
        bool added = false;
        try
        {
            UnicodeString u = new UnicodeString(); u.Length = (ushort)(name.Length * 2); u.MaximumLength = (ushort)(name.Length * 2 + 2); u.Buffer = nameBuf;
            Marshal.StructureToPtr(u, us, false);
            parent.DangerousAddRef(ref added);
            ObjectAttributes oa = new ObjectAttributes();
            oa.Length = Marshal.SizeOf(typeof(ObjectAttributes)); oa.RootDirectory = parent.DangerousGetHandle(); oa.ObjectName = us; oa.Attributes = OBJ_CASE_INSENSITIVE;
            IoStatusBlock io; SafeFileHandle h;
            uint options = FILE_SYNCHRONOUS_IO_NONALERT | FILE_OPEN_REPARSE_POINT | FILE_OPEN_FOR_BACKUP_INTENT | (folder ? FILE_DIRECTORY_FILE : FILE_NON_DIRECTORY_FILE);
            int status = NtCreateFile(out h, Access(folder), ref oa, out io, IntPtr.Zero, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, FILE_OPEN, options, IntPtr.Zero, 0);
            if (status != 0 || h == null || h.IsInvalid) { Problem(display + " could not be opened safely inside its folder (NTSTATUS 0x" + status.ToString("X8") + "); left in place"); if (h != null) h.Dispose(); return null; }
            return h;
        }
        finally { if (added) parent.DangerousRelease(); Marshal.FreeHGlobal(us); Marshal.FreeHGlobal(nameBuf); }
    }
    // Owner (as text), DACL (a copy; null = no DACL) and security-descriptor control flags, read through the handle.
    // Returns null when all three were read, otherwise the problem.
    static string WinReadSecurity(SafeFileHandle h, out string ownerText, out byte[] acl, out ushort control)
    {
        ownerText = null; acl = null; control = 0;
        IntPtr owner, group, dacl, sacl, sd;
        if (GetSecurityInfo(h, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION, out owner, out group, out dacl, out sacl, out sd) != 0) return "its owner and permissions could not be read";
        try
        {
            if (owner == IntPtr.Zero) return "has no owner";
            byte[] head = new byte[8]; Marshal.Copy(owner, head, 0, 8);
            byte[] ownerSid = new byte[8 + 4 * head[1]]; Marshal.Copy(owner, ownerSid, 0, ownerSid.Length);
            ownerText = SidToString(ownerSid, 0);
            uint revision;
            if (!GetSecurityDescriptorControl(sd, out control, out revision)) return "its security descriptor could not be read";
            if (dacl != IntPtr.Zero) { byte[] ah = new byte[8]; Marshal.Copy(dacl, ah, 0, 8); acl = new byte[BitConverter.ToUInt16(ah, 2)]; Marshal.Copy(dacl, acl, 0, acl.Length); }
            return null;
        }
        finally { LocalFree(sd); }
    }
    // Owner and DACL of an item inside the tree, read through the handle. Returns null when both are safe.
    static string WinSecurityProblem(SafeFileHandle h)
    {
        string ownerText; byte[] acl; ushort control;
        string p = WinReadSecurity(h, out ownerText, out acl, out control);
        if (p != null) return p;
        if (ownerText == null || !IsTrustedIn(ownerText, trusted)) return "is owned by " + (ownerText ?? "an unknown account") + ", not Administrators or SYSTEM";
        return EvaluateAcl(acl, trusted);
    }
    // The top folder, read through the handle: owner Administrators or SYSTEM, inheritance from its parent turned off
    // (SE_DACL_PROTECTED), and the strict list (EvaluateRootAcl). Returns null when all hold.
    static string WinRootSecurityProblem(SafeFileHandle h)
    {
        string ownerText; byte[] acl; ushort control;
        string p = WinReadSecurity(h, out ownerText, out acl, out control);
        if (p != null) return p;
        if (ownerText == null || !IsTrustedIn(ownerText, trusted)) return "is owned by " + (ownerText ?? "an unknown account") + ", not Administrators or SYSTEM";
        if ((control & SE_DACL_PROTECTED) == 0) return "still takes permissions from its parent folder";
        return EvaluateRootAcl(acl, trusted);
    }
    // CheckFolder on Windows: one handle (by path, never following a link, no FILE_SHARE_DELETE); everything else through it
    static string WinCheckFolder(string path, bool requireEmpty)
    {
        string want = @"\\?\" + Path.GetFullPath(path).TrimEnd('\\');
        SafeFileHandle h = CreateFileW(want, FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES | READ_CONTROL | SYNCHRONIZE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero);
        if (h.IsInvalid) { Problem(path + " could not be opened safely (Windows error " + Marshal.GetLastWin32Error() + ")"); h.Dispose(); return null; }
        using (h)
        {
            Hook("opened", want);
            Info info;
            if (!GetFileInformationByHandle(h, out info)) { Problem(path + " could not be checked (Windows error " + Marshal.GetLastWin32Error() + ")"); return null; }
            if ((info.Attr & ATTR_REPARSE) != 0) { Problem(path + " is a link, junction or other reparse point"); return null; }
            if ((info.Attr & ATTR_DIRECTORY) == 0) { Problem(path + " is not a folder"); return null; }
            string fp = WinFinalPath(h);
            if (fp == null || !string.Equals(fp, want, StringComparison.OrdinalIgnoreCase)) { Problem(path + " is really at " + (fp ?? "an unknown place") + ", not " + want); return null; }
            string sec = WinRootSecurityProblem(h);
            if (sec != null) { Problem(path + " " + sec); return null; }
            if (requireEmpty)
            {
                List<string> names = new List<string>(); List<uint> attrs = new List<uint>(); List<string> ids = new List<string>();
                if (!WinList(h, path, info.Vol, names, attrs, ids)) return null;
                if (names.Count != 0) { Problem(path + " is not empty (" + names.Count + " items), so it is not the folder just created"); return null; }
            }
            return WinId(info);
        }
    }
    // Everything about an opened item is read through its handle. listedId/parentVol: what the parent's listing named
    // (null for the top folder, which is checked against its recorded identity instead).
    static bool WinCheck(SafeFileHandle h, string expectedPath, bool folder, string listedId, out Info info)
    {
        if (!GetFileInformationByHandle(h, out info)) { Problem(expectedPath + " could not be checked (Windows error " + Marshal.GetLastWin32Error() + "); left in place"); return false; }
        if (listedId != null && (listedId.EndsWith(":0000000000000000") || WinId(info) != listedId)) { Problem(expectedPath + " is not the item its folder listed (identity " + WinId(info) + ", listed " + listedId + "); it may have been replaced, so it was left in place"); return false; }
        if ((info.Attr & ATTR_REPARSE) != 0) { Problem(expectedPath + " is a link, junction or other reparse point; it was left in place and nothing it points to was touched"); return false; }
        if (folder != ((info.Attr & ATTR_DIRECTORY) != 0)) { Problem(expectedPath + (folder ? " is no longer a folder" : " is a folder, not a file") + "; left in place"); return false; }
        string fp = WinFinalPath(h);
        if (fp == null || !string.Equals(fp, expectedPath, StringComparison.OrdinalIgnoreCase)) { Problem(expectedPath + " resolves to " + (fp ?? "an unknown place") + "; left in place"); return false; }
        string sec = WinSecurityProblem(h);
        if (sec != null) { Problem(expectedPath + " " + sec + "; it was left untouched (with anything inside it)"); return false; }
        if (!folder && info.Links != 1) { Problem(expectedPath + " has " + info.Links + " hard links (another name points to the same file); it was left unchanged"); return false; }
        return true;
    }
    static bool WinDispose(SafeFileHandle h, string path)
    {
        if (!SetFileInformationByHandle(h, FileDispositionInfoClass, new byte[] { 1 }, 1)) { Problem(path + " could not be deleted (Windows error " + Marshal.GetLastWin32Error() + ")"); return false; }
        return true;   // removed when this handle closes
    }
    static void WinDeleteRoot(string root, string expectedId)
    {
        if (expectedId.Length == 0) { Problem(root + ": the identity recorded when it was created was not given; nothing was deleted"); return; }
        string want = @"\\?\" + Path.GetFullPath(root).TrimEnd('\\');
        SafeFileHandle h = CreateFileW(want, Access(true), FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero);
        if (h.IsInvalid) { Problem(root + " could not be opened safely (Windows error " + Marshal.GetLastWin32Error() + "); nothing was deleted"); h.Dispose(); return; }
        using (h)
        {
            Info info;
            if (!WinCheck(h, want, true, null, out info)) return;
            if (WinId(info) != expectedId) { Problem(root + " is not the folder this run created (identity " + WinId(info) + ", created as " + expectedId + "); it may have been replaced, so nothing was deleted"); return; }
            string rootSec = WinRootSecurityProblem(h);
            if (rootSec != null) { Problem(root + " " + rootSec + "; nothing was deleted"); return; }
            Hook("after-check", want);
            if (WinClear(h, want, info.Vol)) WinDispose(h, want);
        }
    }
    // Lists the folder THROUGH ITS OPEN HANDLE (names, attributes and file IDs), opens each entry relative to that handle,
    // and deletes what it may. Returns true when the folder is now empty.
    static bool WinClear(SafeFileHandle dir, string dirPath, uint vol)
    {
        List<string> names = new List<string>(); List<uint> attrs = new List<uint>(); List<string> ids = new List<string>();
        if (!WinList(dir, dirPath, vol, names, attrs, ids)) return false;
        bool empty = true;
        for (int i = 0; i < names.Count; i++)
        {
            string child = dirPath + "\\" + names[i];
            if ((attrs[i] & ATTR_REPARSE) != 0) { Problem(child + " is a link, junction or other reparse point; it was left in place and nothing it points to was touched"); empty = false; continue; }
            bool folder = (attrs[i] & ATTR_DIRECTORY) != 0;
            Hook("before-open", child);
            SafeFileHandle h = WinOpenRelative(dir, names[i], folder, child);
            if (h == null) { empty = false; continue; }
            using (h)
            {
                Info info;
                string parentNow = WinFinalPath(dir);
                if (parentNow == null) { Problem(dirPath + " : its location could not be read; " + child + " left in place"); empty = false; continue; }
                if (!WinCheck(h, parentNow + "\\" + names[i], folder, ids[i], out info)) { empty = false; continue; }
                if (folder)
                {
                    Hook("after-check", child);
                    if (!WinClear(h, parentNow + "\\" + names[i], vol) || !WinDispose(h, child)) empty = false;
                    continue;
                }
                if ((info.Attr & ATTR_READONLY) != 0)
                {
                    BasicInfo bi = new BasicInfo(); bi.Attr = info.Attr & ~ATTR_READONLY; if (bi.Attr == 0) bi.Attr = ATTR_NORMAL;
                    byte[] b = new byte[Marshal.SizeOf(typeof(BasicInfo))];
                    GCHandle g = GCHandle.Alloc(b, GCHandleType.Pinned);
                    try { Marshal.StructureToPtr(bi, g.AddrOfPinnedObject(), false); } finally { g.Free(); }
                    if (!SetFileInformationByHandle(h, FileBasicInfoClass, b, (uint)b.Length)) { Problem(child + " : its read-only flag could not be cleared; left in place"); empty = false; continue; }
                }
                Hook("before-delete", child);
                if (!WinDispose(h, child)) empty = false;
            }
        }
        return empty;
    }
    // Lists a folder THROUGH ITS OPEN HANDLE: each entry's name, attributes and file ID (on the folder's volume vol).
    // Returns false (and adds a problem) if the folder cannot be listed or any listing buffer is malformed; then names,
    // attrs and ids are left EMPTY - a failed listing never exposes partial results.
    static bool WinList(SafeFileHandle dir, string dirPath, uint vol, List<string> names, List<uint> attrs, List<string> ids)
    {
        int cls = FileIdBothDirectoryRestartInfoClass;
        string bad = ReadDirBatches(delegate(byte[] b)
        {
            bool ok = GetFileInformationByHandleEx(dir, cls, b, (uint)b.Length);
            int err = ok ? 0 : Marshal.GetLastWin32Error();
            cls = FileIdBothDirectoryInfoClass;
            return ok ? 0 : (err == 0 ? -1 : err);
        }, vol, MaxDirBatches, names, attrs, ids);
        if (bad != null) { Problem(dirPath + " could not be listed safely (" + bad + "); left in place"); return false; }
        return true;
    }
    // At most this many listing buffers per folder (each holds at least one entry); a listing that never ends is refused
    public const int MaxDirBatches = 65536;
    // Reads listing buffers from fetch until it reports ERROR_NO_MORE_FILES (18). fetch fills the buffer it is given and
    // returns 0, or returns the Windows error code (any other non-zero value) when it could not. Every buffer is parsed
    // by ParseDirBuffer. Entries are collected privately and copied to names, attrs and ids only when EVERY buffer was
    // read and valid; on any failure (an error, an exception thrown by fetch, a malformed buffer, more than maxBatches
    // buffers) the three lists are cleared and the problem is returned. The lists are cleared in a finally block, so they
    // are empty after ANY failure, even an unexpected exception (which is then passed on). Returns null on success.
    // Pure code apart from fetch, so it is tested anywhere.
    public static string ReadDirBatches(Func<byte[], int> fetch, uint vol, int maxBatches, List<string> names, List<uint> attrs, List<string> ids)
    {
        bool done = false;
        try
        {
            List<string> n = new List<string>(); List<uint> a = new List<uint>(); List<string> d = new List<string>();
            byte[] buf = new byte[65536];
            string problem = null;
            for (int batch = 0; ; batch++)
            {
                if (batch >= maxBatches) { problem = "the listing did not end after " + maxBatches + " buffers"; break; }
                int err;
                try { err = fetch(buf); }
                catch (Exception e) { problem = "the listing stopped (" + e.GetType().Name + ": " + e.Message + ")"; break; }
                if (err == 18) break;   // ERROR_NO_MORE_FILES
                if (err != 0) { problem = "Windows error " + err; break; }
                // Every record is validated before anything in it is used; a malformed buffer refuses the whole listing
                problem = ParseDirBuffer(buf, buf.Length, vol, n, a, d);
                if (problem != null) break;
            }
            if (problem != null) return problem;
            names.Clear(); attrs.Clear(); ids.Clear();
            names.AddRange(n); attrs.AddRange(a); ids.AddRange(d);
            done = true;
            return null;
        }
        finally { if (!done) { names.Clear(); attrs.Clear(); ids.Clear(); } }
    }
    // FILE_ID_BOTH_DIR_INFO records start on 8-byte boundaries; NTFS and ReFS names are at most 255 UTF-16 units (510 bytes)
    public const int DirAlign = 8, DirMaxNameBytes = 510;
    // Parses one buffer filled by GetFileInformationByHandleEx(FileIdBothDirectory[Restart]Info), the first len bytes of buf.
    // Every offset and length is checked BEFORE it is read: the record header must fit, the name must be non-empty, an even
    // number of bytes, at most DirMaxNameBytes and inside the buffer, and NextEntryOffset must be 0 (last record) or an
    // aligned step that covers this record and stays inside the buffer. A name holding NUL, '\', '/' or ':' is refused.
    // Any malformed or truncated record makes the whole buffer unusable: nothing from it is added and the problem is
    // returned. Returns null when every record was valid. Pure code (no Windows calls), so it is tested on any system.
    public static string ParseDirBuffer(byte[] buf, int len, uint vol, List<string> names, List<uint> attrs, List<string> ids)
    {
        if (buf == null || len < 0 || len > buf.Length) return "the listing buffer is invalid";
        List<string> n = new List<string>(); List<uint> a = new List<uint>(); List<string> d = new List<string>();
        char[] badChars = new char[] { '\0', '\\', '/', ':' };
        int off = 0;
        while (true)
        {
            if (off % DirAlign != 0 || off > len - DirName) return "a listing record at offset " + off + " is misaligned or truncated";
            uint next = BitConverter.ToUInt32(buf, off + DirNext);
            uint nameLen = BitConverter.ToUInt32(buf, off + DirNameLen);
            if (nameLen == 0 || nameLen % 2 != 0 || nameLen > DirMaxNameBytes) return "a listing record at offset " + off + " has an invalid name length (" + nameLen + ")";
            if (nameLen > (uint)(len - off - DirName)) return "a listing record at offset " + off + " has a name running past the end of the buffer";
            if (next != 0 && (next % DirAlign != 0 || next < (uint)DirName + nameLen || next > (uint)(len - off))) return "a listing record at offset " + off + " has an invalid next-entry offset (" + next + ")";
            string nm = Encoding.Unicode.GetString(buf, off + DirName, (int)nameLen);
            if (nm.IndexOfAny(badChars) >= 0) return "a listing record at offset " + off + " has a name with a character no file name may have";
            if (nm != "." && nm != "..") { n.Add(nm); a.Add(BitConverter.ToUInt32(buf, off + DirAttr)); d.Add(vol.ToString("X8") + ":" + BitConverter.ToUInt64(buf, off + DirFileId).ToString("X16")); }
            if (next == 0) break;
            off += (int)next;
        }
        names.AddRange(n); attrs.AddRange(a); ids.AddRange(d);
        return null;
    }

    // ---------------- Linux ----------------
    // On Linux this helper NEVER deletes, renames, moves or changes anything. Linux has no system call that deletes an
    // object only while a given name still refers to it: unlink, unlinkat and rmdir act on whatever the name refers to at
    // that moment, and no call deletes through an open descriptor. A name could therefore be swapped for another object
    // between checking it and deleting it. UnixDeleteRoot (the name the shared Delete() calls) only inspects the tree
    // read-only and always reports that nothing was deleted, so a Linux cleanup of a folder that exists is never Ok.
    // System calls used on Linux, and nothing else: openat, close, statx, readlink, geteuid, syscall(SYS_getdents64).
    // Every folder that is listed is opened with O_NOATIME, so listing it does not change its access time. If the kernel
    // refuses O_NOATIME (EPERM: only the owner, or an account allowed to override that, may use it), the folder is NOT
    // inspected and this is reported - it is never retried without O_NOATIME. Files are opened O_PATH (never read).
    public const string UnixNoDeleteReason = "deletion is intentionally disabled on Linux: Linux has no system call that deletes an object only while a given name still refers to it, so a name could be swapped for another object between checking and deleting; to avoid ever deleting a replacement, nothing is deleted on Linux";
    const int AT_FDCWD = -100, AT_SYMLINK_NOFOLLOW = 0x100, AT_EMPTY_PATH = 0x1000;
    // The type bits (S_IFMT) of the object at path, read with statx and AT_SYMLINK_NOFOLLOW, so a link is
    // never followed and nothing is opened, read or changed (a followed link has its access time updated; this does not).
    // -2: nothing is there (ENOENT or ENOTDIR); -1: it could not be read, or this is not Linux.
    public static int UnixTypeNoFollow(string path, string unixArch)
    {
        if (Path.DirectorySeparatorChar == '\\' || !Directory.Exists("/proc/self/fd") || !SetUnixArch(unixArch)) return -1;
        St s = Statx(AT_FDCWD, Path.GetFullPath(path), AT_SYMLINK_NOFOLLOW);
        if (s == null) { int e = Marshal.GetLastWin32Error(); return (e == 2 || e == 20) ? -2 : -1; }
        return (int)s.Type;
    }
    // O_PATH (010000000 octal) is the same on x64 and Arm64: include/uapi/asm-generic/fcntl.h, not overridden by arm64
    // O_NOATIME (01000000 octal) likewise: asm-generic/fcntl.h, not overridden by arm64 (x86 has no fcntl.h of its own).
    // It exists since Linux 2.6.8; statx, without which nothing is inspected, needs Linux 4.11.
    const int O_RDONLY = 0, O_NONBLOCK = 0x800, O_CLOEXEC = 0x80000, O_PATH = 0x200000, O_NOATIME = 0x40000, EPERM = 1;
    const string UnixNoAtimeRefused = " could not be opened without changing its access time (the kernel refused O_NOATIME: only its owner, or an account allowed to override that, may use it), so it was not inspected";
    static int O_DIRECTORY, O_NOFOLLOW; static long SYS_getdents64;
    const uint S_IFMT = 0xF000, S_IFDIR = 0x4000, S_IFREG = 0x8000, S_IFLNK = 0xA000;

    [DllImport("libc", SetLastError = true)] static extern int openat(int dirfd, string path, int flags, int mode);
    [DllImport("libc", SetLastError = true)] static extern int close(int fd);
    [DllImport("libc", SetLastError = true)] static extern int statx(int dirfd, string path, int flags, uint mask, byte[] buf);
    // Used ONLY as syscall(SYS_getdents64, fd, buf, count), to list a folder through its descriptor. Nothing else.
    [DllImport("libc", SetLastError = true)] static extern long syscall(long number, int fd, byte[] buf, long count);
    [DllImport("libc")] static extern uint geteuid();
    [DllImport("libc", SetLastError = true)] static extern long readlink(string path, byte[] buf, long size);
    public static string UnixEuid() { return geteuid().ToString(); }
    // Where an open descriptor really is, from the kernel's own record (/proc/self/fd/N), or null. A folder moved after
    // it was opened shows its new place; a deleted one ends in " (deleted)".
    static string UnixFdPath(int fd)
    {
        byte[] b = new byte[4097];
        long n = readlink("/proc/self/fd/" + fd, b, b.Length);
        if (n <= 0 || n >= b.Length) return null;
        return Encoding.UTF8.GetString(b, 0, (int)n);
    }
    // CheckFolder on Linux: the parent opened by path, the folder opened relative to it with O_NOFOLLOW (never a link);
    // everything else through that one descriptor
    static string UnixCheckFolder(string path, bool requireEmpty)
    {
        string full = Path.GetFullPath(path).TrimEnd('/');
        string parent = Path.GetDirectoryName(full), leaf = Path.GetFileName(full);
        if (string.IsNullOrEmpty(parent) || string.IsNullOrEmpty(leaf)) { Problem(path + " has no parent folder"); return null; }
        int pfd = openat(AT_FDCWD, parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
        if (pfd < 0) { Problem(parent + " could not be opened (error " + Marshal.GetLastWin32Error() + ")"); return null; }
        try
        {
            int fd = openat(pfd, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOATIME, 0);
            if (fd < 0) { int e = Marshal.GetLastWin32Error(); Problem(full + (e == EPERM ? UnixNoAtimeRefused : " could not be opened safely (it may be a link or not a folder; error " + e + ")")); return null; }
            try
            {
                Hook("opened", full);
                St s = Statx(fd, "", AT_EMPTY_PATH);
                if (s == null) { Problem(full + " could not be checked (error " + Marshal.GetLastWin32Error() + ")"); return null; }
                if (s.Type != S_IFDIR) { Problem(full + " is not a folder"); return null; }
                string loc = UnixFdPath(fd);
                if (loc == null || loc != full) { Problem(full + " is really at " + (loc ?? "an unknown place") + " (it was moved, replaced or deleted after it was opened)"); return null; }
                if (!IsTrustedIn(s.Uid.ToString(), trusted)) { Problem(full + " is owned by uid " + s.Uid + ", not this account"); return null; }
                if ((s.Mode & 0x3F) != 0) { Problem(full + " can be used by other accounts (mode " + Convert.ToString(s.Mode & 0x1FF, 8) + ")"); return null; }
                if (requireEmpty)
                {
                    List<string> names = new List<string>(); List<ulong> inos = new List<ulong>();
                    if (!UnixList(fd, full, names, inos)) return null;
                    if (names.Count != 0) { Problem(full + " is not empty (" + names.Count + " items), so it is not the folder just created"); return null; }
                }
                return UnixId(s);
            }
            finally { close(fd); }
        }
        finally { close(pfd); }
    }

    // Architecture-specific numbers, from the Linux 6.18.44 headers. x64: O_DIRECTORY 00200000 and O_NOFOLLOW 00400000
    // (include/uapi/asm-generic/fcntl.h), getdents64 = 217 (arch/x86/entry/syscalls/syscall_64.tbl). Arm64: O_DIRECTORY
    // 040000 and O_NOFOLLOW 0100000 (arch/arm64/include/uapi/asm/fcntl.h), getdents64 = 61 (scripts/syscall.tbl, which
    // arch/arm64/tools/syscall_64.tbl refers to). Any other architecture: nothing is inspected.
    static bool SetUnixArch(string arch)
    {
        if (arch == "X64") { O_DIRECTORY = 0x10000; O_NOFOLLOW = 0x20000; SYS_getdents64 = 217; return true; }
        if (arch == "Arm64") { O_DIRECTORY = 0x4000; O_NOFOLLOW = 0x8000; SYS_getdents64 = 61; return true; }
        return false;
    }
    class St { public uint Nlink, Uid, Mode, DevMajor, DevMinor; public ulong Ino; public uint Type { get { return Mode & S_IFMT; } } }
    // struct statx is the same on every architecture: nlink @16, uid @20, mode @28, ino @32, dev major/minor @136/@140
    static St Statx(int dirfd, string path, int flags)
    {
        byte[] b = new byte[256];
        if (statx(dirfd, path, flags, 0x7ff, b) != 0) return null;
        St s = new St();
        s.Nlink = BitConverter.ToUInt32(b, 16); s.Uid = BitConverter.ToUInt32(b, 20); s.Mode = BitConverter.ToUInt16(b, 28);
        s.Ino = BitConverter.ToUInt64(b, 32); s.DevMajor = BitConverter.ToUInt32(b, 136); s.DevMinor = BitConverter.ToUInt32(b, 140);
        return s;
    }
    static string UnixId(St s) { return s.DevMajor + ":" + s.DevMinor + ":" + s.Ino; }
    // listedIno: the inode the parent's listing named (0 = the top folder); parent: the parent's checked status
    static bool UnixCheck(int fd, string path, bool folder, ulong listedIno, St parent, out St s)
    {
        s = Statx(fd, "", AT_EMPTY_PATH);
        if (s == null) { Problem(path + " could not be checked (error " + Marshal.GetLastWin32Error() + "); left in place"); return false; }
        if (parent != null && (listedIno == 0 || s.Ino != listedIno || s.DevMajor != parent.DevMajor || s.DevMinor != parent.DevMinor)) { Problem(path + " is not the item its folder listed (inode " + s.Ino + ", listed " + listedIno + "); it may have been replaced, so it was left in place"); return false; }
        if (s.Type != (folder ? S_IFDIR : S_IFREG)) { Problem(path + (folder ? " is no longer a folder" : " is not a regular file") + "; left in place"); return false; }
        if (!IsTrustedIn(s.Uid.ToString(), trusted)) { Problem(path + " is owned by uid " + s.Uid + ", not this account; it was left untouched (with anything inside it)"); return false; }
        if ((s.Mode & 0x12) != 0) { Problem(path + " can be changed by other accounts (mode " + Convert.ToString(s.Mode & 0x1FF, 8) + "); it was left untouched (with anything inside it)"); return false; }
        if (!folder && s.Nlink != 1) { Problem(path + " has " + s.Nlink + " hard links (another name points to the same file); it was left unchanged"); return false; }
        return true;
    }
    // Called by the shared Delete() on Linux. It NEVER deletes. The result always has this shape:
    //   1. FIRST, the "was not deleted" notice (UnixNoDeleteReason). This is the intended Linux behaviour, NOT an inspection
    //      failure, and it is never counted as one. Being first, it survives an early return or an exception.
    //   2. One line per inspection failure - of the top folder itself or of any item below it - each counted once in
    //      `failed` (through Fail(), or failed++ right after UnixCheck/UnixList reported it). An exception during the
    //      inspection is caught here and counted the same way.
    //   3. LAST, always, one summary line: whether the top folder was inspected, what passed, and `failed`, which therefore
    //      equals the number of lines between the notice and the summary.
    static void UnixDeleteRoot(string root, string expectedId)
    {
        Problem(root + " was not deleted: " + UnixNoDeleteReason + "; it is left in place");
        int files = 0, folders = 0, failed = 0; bool reached = false, stopped = false;
        try { reached = UnixInspectRoot(root, expectedId, ref files, ref folders, ref failed); }
        catch (Exception e) { stopped = true; Fail(ref failed, root + ": inspection stopped (" + e.GetType().Name + ": " + e.Message + "); what was not yet inspected is left in place"); }
        string state = stopped ? "inspection stopped early" : (reached ? "inspected read-only" : "not inspected");
        Problem(root + ": left in place; " + state + "; " + folders + " folder(s) and " + files + " file(s) passed the checks; " + failed + " item(s) failed a check or could not be inspected, each reported separately (the \"was not deleted\" line is intended Linux behaviour, not a failure, and is not counted)");
    }
    // Reports one inspection failure and counts it. Every inspection failure in UnixInspectRoot and UnixInspect goes through
    // this, except those UnixCheck/UnixList report themselves, which their callers count with failed++ immediately.
    static bool Fail(ref int failed, string message) { Problem(message); failed++; return false; }
    // The top folder, read-only: the parent opened by path, the folder opened relative to it with O_NOFOLLOW; then,
    // through that descriptor, the identity recorded when it was created, its real location (/proc/self/fd), owner and
    // mode 700. Only then is it walked (UnixInspect). Returns true when the walk was reached. files/folders count the items
    // below it that passed every check; failed counts every inspection failure, the top folder's included.
    static bool UnixInspectRoot(string root, string expectedId, ref int files, ref int folders, ref int failed)
    {
        if (expectedId.Length == 0) return Fail(ref failed, root + ": the identity recorded when it was created was not given; nothing was deleted");
        string full = Path.GetFullPath(root).TrimEnd('/');
        string parent = Path.GetDirectoryName(full), leaf = Path.GetFileName(full);
        if (string.IsNullOrEmpty(parent) || string.IsNullOrEmpty(leaf)) return Fail(ref failed, root + " has no parent folder; nothing was deleted");
        int pfd = openat(AT_FDCWD, parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
        if (pfd < 0) return Fail(ref failed, parent + " could not be opened (error " + Marshal.GetLastWin32Error() + "); nothing was deleted");
        try
        {
            int fd = openat(pfd, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOATIME, 0);
            if (fd < 0) { int e = Marshal.GetLastWin32Error(); return Fail(ref failed, full + (e == EPERM ? UnixNoAtimeRefused : " could not be opened safely (it may be a link; error " + e + ")") + "; nothing was deleted"); }
            try
            {
                St s;
                if (!UnixCheck(fd, full, true, 0, null, out s)) { failed++; return false; }
                if (UnixId(s) != expectedId) return Fail(ref failed, full + " is not the folder this run created (identity " + UnixId(s) + ", created as " + expectedId + "); it may have been replaced, so nothing was deleted");
                string loc = UnixFdPath(fd);
                if (loc == null || loc != full) return Fail(ref failed, full + " is really at " + (loc ?? "an unknown place") + "; nothing was deleted");
                if ((s.Mode & 0x3F) != 0) return Fail(ref failed, full + " can be used by other accounts (mode " + Convert.ToString(s.Mode & 0x1FF, 8) + "); nothing was deleted");
                Hook("after-check", full);
                UnixInspect(fd, full, s, ref files, ref folders, ref failed);
                return true;
            }
            finally { close(fd); }
        }
        finally { close(pfd); }
    }
    // Lists the folder through its open descriptor: names and the inode each name had when listed
    static bool UnixList(int fd, string path, List<string> names, List<ulong> inos)
    {
        byte[] buf = new byte[65536];
        while (true)
        {
            long n = syscall(SYS_getdents64, fd, buf, buf.Length);
            if (n < 0) { Problem(path + " could not be listed (error " + Marshal.GetLastWin32Error() + "); left in place"); return false; }
            if (n == 0) break;
            int off = 0;
            while (off < n)
            {
                // struct linux_dirent64: d_ino @0 (8), d_off @8 (8), d_reclen @16 (2), d_type @18 (1), d_name @19. A record that
                // is too short or runs past what the kernel returned stops the listing (it never loops or reads past the end).
                if (n - off < 20) { Problem(path + " could not be listed (a listing record is truncated); left in place"); return false; }
                int reclen = BitConverter.ToUInt16(buf, off + 16);
                if (reclen < 20 || reclen > n - off) { Problem(path + " could not be listed (a listing record has an invalid length " + reclen + "); left in place"); return false; }
                int start = off + 19, end = Array.IndexOf(buf, (byte)0, start, reclen - 19);
                string nm = Encoding.UTF8.GetString(buf, start, (end < 0 ? off + reclen : end) - start);
                if (nm != "." && nm != "..") { names.Add(nm); inos.Add(BitConverter.ToUInt64(buf, off)); }
                off += reclen;
            }
        }
        return true;
    }
    // Walks the folder held open as dirfd READ-ONLY. It is listed through its descriptor (getdents64); each name is looked
    // at with statx relative to dirfd without following links; each entry is opened relative to dirfd with O_NOFOLLOW -
    // folders O_RDONLY | O_DIRECTORY | O_NOATIME (so they can be listed without changing their access time), files O_PATH
    // (which allows statx but never reading or writing the file). An item that fails a check is reported once and counted
    // once in failed (Fail(), or failed++ right after UnixCheck/UnixList reported it), and not descended into. Nothing is changed.
    static void UnixInspect(int dirfd, string dirPath, St dirSt, ref int files, ref int folders, ref int failed)
    {
        List<string> names = new List<string>(); List<ulong> inos = new List<ulong>();
        if (!UnixList(dirfd, dirPath, names, inos)) { failed++; return; }
        for (int i = 0; i < names.Count; i++)
        {
            string name = names[i], child = dirPath + "/" + name;
            St l = Statx(dirfd, name, AT_SYMLINK_NOFOLLOW);
            if (l == null) { Fail(ref failed, child + " could not be checked; left in place"); continue; }
            if (l.Type == S_IFLNK) { Fail(ref failed, child + " is a link; it was left in place and nothing it points to was touched"); continue; }
            if (l.Type != S_IFDIR && l.Type != S_IFREG) { Fail(ref failed, child + " is not a regular file or folder; left in place"); continue; }
            bool folder = l.Type == S_IFDIR;
            Hook("before-open", child);
            int fd = openat(dirfd, name, folder ? (O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOATIME) : (O_PATH | O_NOFOLLOW | O_CLOEXEC), 0);
            if (fd < 0) { int e = Marshal.GetLastWin32Error(); Fail(ref failed, child + (folder && e == EPERM ? UnixNoAtimeRefused : " could not be opened safely (it may have been replaced by a link; error " + e + ")") + "; left in place"); continue; }
            try
            {
                St s;
                if (!UnixCheck(fd, child, folder, inos[i], dirSt, out s)) { failed++; continue; }
                if (!folder) { files++; continue; }
                folders++;
                Hook("after-check", child);
                UnixInspect(fd, child, s, ref files, ref folders, ref failed);
            }
            finally { close(fd); }
        }
    }
}

public static class VoidTokenOwner
{
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ConvertStringSidToSidW(string text, out IntPtr sid);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr token, int cls, IntPtr[] info, uint size);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int cls, IntPtr buf, uint size, out uint needed);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ConvertSidToStringSidW(IntPtr sid, out IntPtr text);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);
    const uint TOKEN_QUERY = 0x8, TOKEN_ADJUST_DEFAULT = 0x80; const int TokenOwner = 4;

    // The default owner of everything this process creates from now on (TokenOwner of the process token), or null.
    public static string Get()
    {
        IntPtr tok;
        if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, out tok)) return null;
        IntPtr buf = Marshal.AllocHGlobal(256);
        try
        {
            uint needed;
            if (!GetTokenInformation(tok, TokenOwner, buf, 256, out needed)) return null;
            IntPtr text;
            if (!ConvertSidToStringSidW(Marshal.ReadIntPtr(buf), out text)) return null;
            try { return Marshal.PtrToStringUni(text); } finally { LocalFree(text); }
        }
        finally { Marshal.FreeHGlobal(buf); CloseHandle(tok); }
    }
    // Sets the default owner of this process's token to the given SID and reads it back. Only this process's token is
    // changed (no machine or user setting). Returns null when the read-back value equals sid, otherwise the problem.
    public static string Set(string sidText)
    {
        IntPtr tok, sid;
        if (!ConvertStringSidToSidW(sidText, out sid)) return "the SID " + sidText + " is not valid";
        try
        {
            if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY | TOKEN_ADJUST_DEFAULT, out tok)) return "the process token could not be opened (Windows error " + Marshal.GetLastWin32Error() + ")";
            try { if (!SetTokenInformation(tok, TokenOwner, new IntPtr[] { sid }, (uint)IntPtr.Size)) return "Windows refused to make " + sidText + " the default owner (Windows error " + Marshal.GetLastWin32Error() + ")"; }
            finally { CloseHandle(tok); }
        }
        finally { LocalFree(sid); }
        string now = Get();
        return string.Equals(now, sidText, StringComparison.OrdinalIgnoreCase) ? null : "the default owner is " + (now ?? "unknown") + ", not " + sidText + ", after setting it";
    }
}
'@
# Loads the native helper once. Returns $null, or the reason it could not be loaded (then nothing is ever deleted).
function Initialize-VoidNative {
    try { if (-not ('VoidSafeTree' -as [type])) { Add-Type -TypeDefinition $script:VoidNativeSource -ErrorAction Stop }; return $null }
    catch { return "the safe-delete helper could not be loaded ($($_.Exception.Message))" }
}
function Get-VoidUnixArch { if (Test-VoidIsWindows) { return '' } return [string][Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture }

# ---------------- this process's default owner (Windows) ----------------
# Only the current process's own token is read or changed - never a machine-wide or per-user setting.
function Get-VoidDefaultOwner {
    if (-not (Test-VoidIsWindows)) { return $null }
    if (Initialize-VoidNative) { return $null }
    try { return [VoidTokenOwner]::Get() } catch { return $null }
}
function Set-VoidDefaultOwner([string]$Sid) {
    if (-not (Test-VoidIsWindows)) { return 'only possible on Windows' }
    $n = Initialize-VoidNative; if ($n) { return $n }
    try { return [VoidTokenOwner]::Set($Sid) } catch { return "the default owner could not be set ($($_.Exception.Message))" }
}
# Saves this process's current default owner, then makes Administrators the default owner (checked by reading it back).
# Returns the state Exit-VoidAdminDefaultOwner needs. State.Ok is $true only when the change is in place; on any failure
# the original is restored at once (State.RestoreProblem says if that failed too). -RetryDelayMs: pause before the
# second restore attempt (tests pass 0).
function Enter-VoidAdminDefaultOwner([int]$RetryDelayMs = 250) {
    $st = @{ Ok = $false; Original = $null; Changed = $false; Restored = $false; ReadBack = $null; RestoreAttempts = 0; MaxRestoreAttempts = 2
             RetryDelayMs = $RetryDelayMs; Problem = $null; RestoreProblem = $null }
    try { $st.Original = Get-VoidDefaultOwner } catch { $st.Original = $null }
    if ([string]::IsNullOrWhiteSpace([string]$st.Original)) { $st.Original = $null; $st.Problem = 'the current default owner of this process could not be read, so it could not be restored afterwards; nothing was changed'; return $st }
    # From here on, restore whatever happens (a failed set may still have changed it). Until a restore has been READ
    # BACK as the original, the state says "not restored" - so an interrupted restore can never look like a success.
    $st.Changed = $true
    $st.RestoreProblem = "this PowerShell process's default owner has not been confirmed as restored to $($st.Original) - close this PowerShell window now; new files it creates may be owned by Administrators"
    $p = 'the default owner was not set'
    try { $p = Set-VoidDefaultOwner 'S-1-5-32-544' } catch { $p = $_.Exception.Message }
    if ($p) { $st.Problem = "Administrators could not be made the default owner ($p)"; [void](Exit-VoidAdminDefaultOwner $st); return $st }
    $st.Ok = $true
    return $st
}
# Puts the saved default owner back. Up to MaxRestoreAttempts (2) attempts in total, across all calls: if the first fails
# (or is interrupted), the next attempt is made at once, or by the next call. An attempt counts as a success only when
# the setter reports no problem AND a separate read (Get-VoidDefaultOwner) returns exactly the original value.
# Returns $null only when restored and read back (or nothing was ever changed); otherwise the problem, which callers must
# report as a failure. Once restored, or once the attempts are used up, further calls change nothing.
function Exit-VoidAdminDefaultOwner($State) {
    if (-not $State -or -not $State.Changed) { return $null }
    if ($State.Restored) { return $null }
    while ($State.RestoreAttempts -lt $State.MaxRestoreAttempts) {
        if ($State.RestoreAttempts -gt 0 -and $State.RetryDelayMs -gt 0) { Start-Sleep -Milliseconds $State.RetryDelayMs }
        $State.RestoreAttempts++
        $n = $State.RestoreAttempts
        $p = 'the default owner was not restored'
        try { $p = Set-VoidDefaultOwner $State.Original } catch { $p = "the restore stopped: $($_.Exception.Message)" }
        $now = $null
        try { $now = [string](Get-VoidDefaultOwner) } catch { $now = $null }
        if (-not $p -and -not [string]::IsNullOrEmpty($now) -and [string]::Equals($now, [string]$State.Original, [StringComparison]::OrdinalIgnoreCase)) {
            $State.Restored = $true; $State.ReadBack = $now; $State.RestoreProblem = $null
            return $null
        }
        $why = if ($p) { $p } elseif ([string]::IsNullOrEmpty($now)) { 'it could not be read back' } else { "it reads back as $now" }
        $State.RestoreProblem = "this PowerShell process's default owner could not be restored to $($State.Original) (attempt $n of $($State.MaxRestoreAttempts): $why) - close this PowerShell window now; new files it creates would be owned by Administrators"
    }
    return $State.RestoreProblem
}

# The identity of a folder (Windows: volume serial + file ID; Linux: device + inode), or $null if it cannot be read.
function Get-VoidPathIdentity([string]$Path) {
    if (Initialize-VoidNative) { return $null }
    try { return [VoidSafeTree]::Identity($Path, (Get-VoidUnixArch)) } catch { return $null }
}
# The owners trusted inside the tree: Windows - Administrators and SYSTEM; Linux - this account (the native helper must be loaded)
function Get-VoidTrustedOwners { if (Test-VoidIsWindows) { return [string[]]$script:VoidTrustedSids } return [string[]]@([VoidSafeTree]::UnixEuid()) }
# Opens the folder ONCE (never following a link) and, through that one handle only, checks its real location, that it
# is a folder, its owner and permissions (Windows: owner Administrators/SYSTEM, inheritance off, nobody else allowed in
# except an inherited read-only OWNER RIGHTS entry; Linux: owned by this account, mode 700 or tighter) and, with
# -RequireEmpty, that it is empty - then reads its identity from that same handle. Returns @{ Ok; Identity; Problem }.
# Never changes anything. -TestHook (tests only) is called with ('opened', path) once the handle is open.
function Get-VoidFolderCheck([string]$Path, [switch]$RequireEmpty, [scriptblock]$TestHook) {
    $n = Initialize-VoidNative
    if ($n) { return @{ Ok = $false; Identity = $null; Problem = $n } }
    try {
        $h = if ($TestHook) { [Action[string, string]]$TestHook } else { $null }
        $c = [VoidSafeTree]::CheckFolder($Path, (Get-VoidTrustedOwners), (Get-VoidUnixArch), [bool]$RequireEmpty, $h)
    } catch { return @{ Ok = $false; Identity = $null; Problem = "the folder could not be checked ($($_.Exception.Message))" } }
    if ($c.Problem -or [string]::IsNullOrEmpty($c.Identity)) { return @{ Ok = $false; Identity = $null; Problem = $(if ($c.Problem) { $c.Problem } else { 'its identity could not be read' }) } }
    return @{ Ok = $true; Identity = $c.Identity; Problem = $null }
}
# Deletes a folder tree with the native helper (see above). Returns @{ Ok; Problems }. -ExpectedIdentity: what
# New-VoidTempFolder recorded; without it nothing is deleted. -TestHook is for tests only: called as
# & $TestHook <phase> <path> with phase before-open, after-check (the folder is open and checked, just before it is
# listed) or before-delete (a file is checked, just before it is deleted).
function Remove-VoidTree([string]$Path, [string]$ExpectedIdentity, [scriptblock]$TestHook) {
    try { [void](Get-VoidAttributes $Path) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return @{ Ok = $true; Problems = @() } }
    catch { return @{ Ok = $false; Problems = @("$Path could not be checked ($($_.Exception.Message)); nothing was deleted") } }
    $n = Initialize-VoidNative
    if ($n) { return @{ Ok = $false; Problems = @("$n; nothing was deleted") } }
    try {
        $trustedOwners = Get-VoidTrustedOwners
        $h = if ($TestHook) { [Action[string, string]]$TestHook } else { $null }
        $p = @([VoidSafeTree]::Delete($Path, $trustedOwners, (Get-VoidUnixArch), [string]$ExpectedIdentity, $h))
    } catch { return @{ Ok = $false; Problems = @("cleanup could not run ($($_.Exception.Message)); nothing more was deleted") } }
    return @{ Ok = ($p.Count -eq 0); Problems = $p }
}

# capture-on-windows.ps1: the version 1 folder is <LOCALAPPDATA>\LioTweaks. LOCALAPPDATA must be a plain, absolute local
# path to an existing, ordinary folder (not empty, relative, network, extended-length, a link or unreadable), and
# LioTweaks inside it must not exist yet or be empty. Returns $null only then; any error is a refusal.
function Get-VoidV1FolderProblem([string]$LocalAppData) {
    try {
        if ([string]::IsNullOrWhiteSpace($LocalAppData)) { return 'LOCALAPPDATA is empty or not set' }
        if ($LocalAppData -ne $LocalAppData.Trim()) { return "LOCALAPPDATA ('$LocalAppData') starts or ends with spaces" }
        $form = Get-VoidPathFormProblem $LocalAppData
        if ($form) { return "LOCALAPPDATA is not usable: $form" }
        if (-not [IO.Path]::IsPathRooted($LocalAppData)) { return "LOCALAPPDATA ($LocalAppData) is not an absolute path" }
        $full = Get-VoidTrimmedPath $LocalAppData
        if ([string]::Equals($full, [IO.Path]::GetPathRoot($full), (Get-VoidPathCompare))) { return "LOCALAPPDATA ($full) is a drive root" }
        if (Test-VoidReparsePoint $full) { return "LOCALAPPDATA ($full) is a link, does not exist, or could not be checked" }
        if (-not [IO.Directory]::Exists($full)) { return "LOCALAPPDATA ($full) is not a folder" }
        return (Get-VoidExistingDataProblem (Join-Path $full 'LioTweaks'))
    } catch { return "LOCALAPPDATA could not be checked ($($_.Exception.Message))" }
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
