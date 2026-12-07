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
    Remove-VoidTree           delete a folder tree through a native helper that checks and lists every folder, and checks
                              and deletes every file, through ONE safe handle (no link is ever followed, nothing open can be
                              renamed or swapped, files with other hard links and items with untrusted owners are left)
    Set-VoidDefaultOwnerAdministrators   Windows: make Administrators the owner of everything this process creates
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
            $ownerRightsOk = $false
            foreach ($r in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
                if ($r.AccessControlType -ne 'Allow') { continue }
                $who = $r.IdentityReference.Value
                if ($who -in $script:VoidTrustedSids) { continue }
                if ($who -eq 'S-1-3-4' -and -not ([int64][int]$r.FileSystemRights -band $script:VoidWriteRights)) {
                    if (($r.InheritanceFlags -band 'ContainerInherit') -and ($r.InheritanceFlags -band 'ObjectInherit')) { $ownerRightsOk = $true }
                    continue
                }
                return "$Path gives $who access"
            }
            if (-not $ownerRightsOk) { return "$Path has no inherited OWNER RIGHTS entry limiting owners to reading" }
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

# ---------------- link-safe delete (native helper) ----------------
# Cleanup is done by a small native helper (C# 5, so Windows PowerShell 5.1 can compile it) that never works through
# paths it has not just opened safely:
#   Windows: every folder and file is opened with FILE_FLAG_OPEN_REPARSE_POINT (a link is opened as the link itself, never
#     followed) and WITHOUT FILE_SHARE_DELETE, so while the handle is open nobody can rename, move, replace or delete it.
#     A folder is checked through its handle (not a link, really a folder, owner Administrators or SYSTEM, and its final
#     path is exactly where it should be) and then listed THROUGH THE SAME HANDLE (GetFileInformationByHandleEx), so there
#     is no gap between checking and listing. A file is checked through its handle (not a link, one hard link, trusted
#     owner, expected final path), its read-only flag is cleared through that handle, and it is deleted through that same
#     handle (FileDispositionInfo). Folders are deleted the same way, only when empty.
#   Linux (where the tests run): every step is relative to an open folder descriptor (openat/statx/unlinkat with
#     O_NOFOLLOW), a file is checked through its own descriptor, and the name is removed only if it still refers to
#     exactly the object that was checked (same device and inode).
# Anything that cannot be opened or checked this way is left in place and reported. If the helper cannot be loaded, or
# the system is neither Windows nor Linux (x64/Arm64), cleanup is refused: nothing is deleted.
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
    static bool IsTrusted(string owner) { foreach (string t in trusted) { if (string.Equals(t, owner, StringComparison.OrdinalIgnoreCase)) return true; } return false; }

    // Deletes the folder tree at root. trustedOwners: Windows SIDs, or Linux uids as text. unixArch: "X64" or "Arm64"
    // (ignored on Windows). testHook (tests only) is called with ("before-open" | "after-check" | "before-delete", path).
    public static string[] Delete(string root, string[] trustedOwners, string unixArch, Action<string, string> testHook)
    {
        problems = new List<string>(); hook = testHook; trusted = trustedOwners ?? new string[0];
        try
        {
            if (Path.DirectorySeparatorChar == '\\') WinDeleteRoot(root);
            else if (Directory.Exists("/proc/self/fd") && SetUnixArch(unixArch)) UnixDeleteRoot(root);
            else Problem("safe cleanup is only available on Windows and on Linux (x64 or Arm64); nothing was deleted");
        }
        catch (Exception e) { Problem("cleanup stopped (" + e.GetType().Name + ": " + e.Message + "); what was not yet deleted is left in place"); }
        return problems.ToArray();
    }

    // ---------------- Windows ----------------
    const uint FILE_LIST_DIRECTORY = 0x1, FILE_READ_ATTRIBUTES = 0x80, FILE_WRITE_ATTRIBUTES = 0x100, DELETE = 0x10000, READ_CONTROL = 0x20000, SYNCHRONIZE = 0x100000;
    const uint FILE_SHARE_READ = 0x1, FILE_SHARE_WRITE = 0x2;          // never FILE_SHARE_DELETE (0x4): nobody may rename or delete what is open
    const uint OPEN_EXISTING = 3, FILE_FLAG_BACKUP_SEMANTICS = 0x02000000, FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;
    const uint ATTR_READONLY = 0x1, ATTR_DIRECTORY = 0x10, ATTR_NORMAL = 0x80, ATTR_REPARSE = 0x400;
    const int FileBasicInfoClass = 0, FileDispositionInfoClass = 4, FileFullDirectoryInfoClass = 14, FileFullDirectoryRestartInfoClass = 15;
    // FILE_FULL_DIR_INFO: NextEntryOffset @0, FileAttributes @56, FileNameLength (bytes) @60, FileName @68
    const int DirNext = 0, DirAttr = 56, DirNameLen = 60, DirName = 68;

    // BY_HANDLE_FILE_INFORMATION: 13 DWORDs (each FILETIME is two DWORDs), 52 bytes, nNumberOfLinks at offset 40
    [StructLayout(LayoutKind.Sequential)] public struct Info { public uint Attr, CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, WrittenLow, WrittenHigh, Vol, SizeHigh, SizeLow, Links, IdHigh, IdLow; }
    // FILE_BASIC_INFO: four LARGE_INTEGER times (0 = leave unchanged) and the attributes, 40 bytes
    [StructLayout(LayoutKind.Sequential)] public struct BasicInfo { public long Created, Accessed, Written, Changed; public uint Attr; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info info);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandleEx(SafeFileHandle h, int cls, byte[] buf, uint size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFileInformationByHandle(SafeFileHandle h, int cls, byte[] buf, uint size);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder buf, uint size, uint flags);
    [DllImport("advapi32.dll", SetLastError = true)] static extern uint GetSecurityInfo(SafeFileHandle h, int objectType, uint info, out IntPtr owner, IntPtr group, IntPtr dacl, IntPtr sacl, out IntPtr sd);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ConvertSidToStringSidW(IntPtr sid, out IntPtr text);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);

    static SafeFileHandle WinOpen(string path, bool folder)
    {
        uint access = folder ? (FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES | READ_CONTROL | DELETE | SYNCHRONIZE)
                             : (FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES | READ_CONTROL | DELETE | SYNCHRONIZE);
        SafeFileHandle h = CreateFileW(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero);
        if (h.IsInvalid) { Problem(path + " could not be opened safely (Windows error " + Marshal.GetLastWin32Error() + "); left in place"); h.Dispose(); return null; }
        return h;
    }
    static string WinFinalPath(SafeFileHandle h)
    {
        StringBuilder sb = new StringBuilder(1024);
        uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
        if (n == 0 || n >= sb.Capacity) return null;
        return sb.ToString();
    }
    static string WinOwner(SafeFileHandle h)
    {
        IntPtr owner, sd, text;
        if (GetSecurityInfo(h, 1, 1, out owner, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, out sd) != 0) return null;
        try { if (!ConvertSidToStringSidW(owner, out text)) return null; try { return Marshal.PtrToStringUni(text); } finally { LocalFree(text); } }
        finally { LocalFree(sd); }
    }
    // Everything about an opened item is read through its handle. Returns false (and reports) if it must not be touched.
    static bool WinCheck(SafeFileHandle h, string expected, bool folder, out Info info)
    {
        if (!GetFileInformationByHandle(h, out info)) { Problem(expected + " could not be checked (Windows error " + Marshal.GetLastWin32Error() + "); left in place"); return false; }
        if ((info.Attr & ATTR_REPARSE) != 0) { Problem(expected + " is a link, junction or other reparse point; it was left in place and nothing it points to was touched"); return false; }
        if (folder != ((info.Attr & ATTR_DIRECTORY) != 0)) { Problem(expected + (folder ? " is no longer a folder" : " is a folder, not a file") + "; left in place"); return false; }
        string fp = WinFinalPath(h);
        if (fp == null || !string.Equals(fp, expected, StringComparison.OrdinalIgnoreCase)) { Problem(expected + " resolves to " + (fp ?? "an unknown place") + "; left in place"); return false; }
        string owner = WinOwner(h);
        if (owner == null || !IsTrusted(owner)) { Problem(expected + " is owned by " + (owner ?? "an unknown account") + ", not Administrators or SYSTEM; left in place (it may have been changed by someone else)"); return false; }
        if (!folder && info.Links != 1) { Problem(expected + " has " + info.Links + " hard links (another name points to the same file); it was left unchanged"); return false; }
        return true;
    }
    static bool WinDispose(SafeFileHandle h, string path)
    {
        if (!SetFileInformationByHandle(h, FileDispositionInfoClass, new byte[] { 1 }, 1)) { Problem(path + " could not be deleted (Windows error " + Marshal.GetLastWin32Error() + ")"); return false; }
        return true;   // removed when this handle closes
    }
    static void WinDeleteRoot(string root)
    {
        string want = @"\\?\" + Path.GetFullPath(root).TrimEnd('\\');
        SafeFileHandle h = WinOpen(want, true);
        if (h == null) return;
        using (h)
        {
            Info info;
            if (!WinCheck(h, want, true, out info)) return;
            Hook("after-check", want);
            if (WinClear(h, want)) WinDispose(h, want);
        }
    }
    // Lists the folder THROUGH ITS OPEN HANDLE and deletes what it may. Returns true when the folder is now empty.
    static bool WinClear(SafeFileHandle dir, string dirPath)
    {
        List<string> names = new List<string>(); List<uint> attrs = new List<uint>();
        byte[] buf = new byte[65536]; int cls = FileFullDirectoryRestartInfoClass;
        while (true)
        {
            if (!GetFileInformationByHandleEx(dir, cls, buf, (uint)buf.Length))
            {
                int err = Marshal.GetLastWin32Error();
                if (err == 18) break;   // ERROR_NO_MORE_FILES
                Problem(dirPath + " could not be listed (Windows error " + err + "); left in place"); return false;
            }
            cls = FileFullDirectoryInfoClass;
            int off = 0;
            while (true)
            {
                uint next = BitConverter.ToUInt32(buf, off + DirNext);
                string nm = Encoding.Unicode.GetString(buf, off + DirName, (int)BitConverter.ToUInt32(buf, off + DirNameLen));
                if (nm != "." && nm != "..") { names.Add(nm); attrs.Add(BitConverter.ToUInt32(buf, off + DirAttr)); }
                if (next == 0) break;
                off += (int)next;
            }
        }
        bool empty = true;
        for (int i = 0; i < names.Count; i++)
        {
            string child = dirPath + "\\" + names[i];
            if ((attrs[i] & ATTR_REPARSE) != 0) { Problem(child + " is a link, junction or other reparse point; it was left in place and nothing it points to was touched"); empty = false; continue; }
            bool folder = (attrs[i] & ATTR_DIRECTORY) != 0;
            Hook("before-open", child);
            SafeFileHandle h = WinOpen(child, folder);
            if (h == null) { empty = false; continue; }
            using (h)
            {
                Info info;
                if (!WinCheck(h, child, folder, out info)) { empty = false; continue; }
                if (folder)
                {
                    Hook("after-check", child);
                    if (!WinClear(h, child) || !WinDispose(h, child)) empty = false;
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

    // ---------------- Linux ----------------
    const int AT_FDCWD = -100, AT_SYMLINK_NOFOLLOW = 0x100, AT_REMOVEDIR = 0x200, AT_EMPTY_PATH = 0x1000;
    const int O_RDONLY = 0, O_NONBLOCK = 0x800, O_CLOEXEC = 0x80000;
    static int O_DIRECTORY, O_NOFOLLOW; static long SYS_getdents64;
    const uint S_IFMT = 0xF000, S_IFDIR = 0x4000, S_IFREG = 0x8000, S_IFLNK = 0xA000;

    [DllImport("libc", SetLastError = true)] static extern int openat(int dirfd, string path, int flags, int mode);
    [DllImport("libc", SetLastError = true)] static extern int close(int fd);
    [DllImport("libc", SetLastError = true)] static extern int statx(int dirfd, string path, int flags, uint mask, byte[] buf);
    [DllImport("libc", SetLastError = true)] static extern int unlinkat(int dirfd, string path, int flags);
    [DllImport("libc", SetLastError = true)] static extern int fchmod(int fd, uint mode);
    [DllImport("libc", SetLastError = true)] static extern long syscall(long number, int fd, byte[] buf, long count);
    [DllImport("libc")] static extern uint geteuid();
    public static string UnixEuid() { return geteuid().ToString(); }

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
    static bool SameObject(St a, St b) { return a != null && b != null && a.Ino == b.Ino && a.DevMajor == b.DevMajor && a.DevMinor == b.DevMinor; }
    static bool UnixCheck(int fd, string path, bool folder, out St s)
    {
        s = Statx(fd, "", AT_EMPTY_PATH);
        if (s == null) { Problem(path + " could not be checked (error " + Marshal.GetLastWin32Error() + "); left in place"); return false; }
        if (s.Type != (folder ? S_IFDIR : S_IFREG)) { Problem(path + (folder ? " is no longer a folder" : " is not a regular file") + "; left in place"); return false; }
        if (!IsTrusted(s.Uid.ToString())) { Problem(path + " is owned by uid " + s.Uid + ", not this account; left in place (it may have been changed by someone else)"); return false; }
        if (!folder && s.Nlink != 1) { Problem(path + " has " + s.Nlink + " hard links (another name points to the same file); it was left unchanged"); return false; }
        return true;
    }
    // Removes name from the open folder only if it is still exactly the object that was checked
    static bool UnixRemove(int dirfd, string name, St checkedObj, bool folder, string path)
    {
        St now = Statx(dirfd, name, AT_SYMLINK_NOFOLLOW);
        if (!SameObject(now, checkedObj)) { Problem(path + " was replaced after it was checked; the new item was left in place and nothing it points to was touched"); return false; }
        if (unlinkat(dirfd, name, folder ? AT_REMOVEDIR : 0) != 0) { Problem(path + " could not be deleted (error " + Marshal.GetLastWin32Error() + ")"); return false; }
        return true;
    }
    static void UnixDeleteRoot(string root)
    {
        string full = Path.GetFullPath(root).TrimEnd('/');
        string parent = Path.GetDirectoryName(full), leaf = Path.GetFileName(full);
        if (string.IsNullOrEmpty(parent) || string.IsNullOrEmpty(leaf)) { Problem(root + " has no parent folder; nothing was deleted"); return; }
        int pfd = openat(AT_FDCWD, parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
        if (pfd < 0) { Problem(parent + " could not be opened (error " + Marshal.GetLastWin32Error() + "); nothing was deleted"); return; }
        try
        {
            int fd = openat(pfd, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0);
            if (fd < 0) { Problem(full + " could not be opened safely (it may be a link; error " + Marshal.GetLastWin32Error() + "); nothing was deleted"); return; }
            try
            {
                St s;
                if (!UnixCheck(fd, full, true, out s)) return;
                Hook("after-check", full);
                if (UnixClear(fd, full)) UnixRemove(pfd, leaf, s, true, full);
            }
            finally { close(fd); }
        }
        finally { close(pfd); }
    }
    static List<string> UnixList(int fd, string path)
    {
        List<string> names = new List<string>(); byte[] buf = new byte[65536];
        while (true)
        {
            long n = syscall(SYS_getdents64, fd, buf, buf.Length);
            if (n < 0) { Problem(path + " could not be listed (error " + Marshal.GetLastWin32Error() + "); left in place"); return null; }
            if (n == 0) break;
            int off = 0;
            while (off < n)
            {
                int reclen = BitConverter.ToUInt16(buf, off + 16);
                int start = off + 19, end = Array.IndexOf(buf, (byte)0, start, reclen - 19);
                string nm = Encoding.UTF8.GetString(buf, start, (end < 0 ? off + reclen : end) - start);
                if (nm != "." && nm != "..") names.Add(nm);
                off += reclen;
            }
        }
        return names;
    }
    // Lists the folder THROUGH ITS OPEN DESCRIPTOR and deletes what it may. Returns true when the folder is now empty.
    static bool UnixClear(int dirfd, string dirPath)
    {
        List<string> names = UnixList(dirfd, dirPath);
        if (names == null) return false;
        bool empty = true;
        foreach (string name in names)
        {
            string child = dirPath + "/" + name;
            St l = Statx(dirfd, name, AT_SYMLINK_NOFOLLOW);
            if (l == null) { Problem(child + " could not be checked; left in place"); empty = false; continue; }
            if (l.Type == S_IFLNK) { Problem(child + " is a link; it was left in place and nothing it points to was touched"); empty = false; continue; }
            if (l.Type != S_IFDIR && l.Type != S_IFREG) { Problem(child + " is not a regular file or folder; left in place"); empty = false; continue; }
            bool folder = l.Type == S_IFDIR;
            Hook("before-open", child);
            int fd = openat(dirfd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | (folder ? O_DIRECTORY : 0), 0);
            if (fd < 0) { Problem(child + " could not be opened safely (it may have been replaced by a link; error " + Marshal.GetLastWin32Error() + "); left in place"); empty = false; continue; }
            try
            {
                St s;
                if (!UnixCheck(fd, child, folder, out s)) { empty = false; continue; }
                if (folder)
                {
                    Hook("after-check", child);
                    if (!UnixClear(fd, child) || !UnixRemove(dirfd, name, s, true, child)) empty = false;
                    continue;
                }
                if ((s.Mode & 0x80) == 0 && fchmod(fd, (s.Mode & 0xFFF) | 0x80) != 0) { Problem(child + " : its read-only flag could not be cleared; left in place"); empty = false; continue; }
                Hook("before-delete", child);
                if (!UnixRemove(dirfd, name, s, false, child)) empty = false;
            }
            finally { close(fd); }
        }
        return empty;
    }
}

public static class VoidTokenOwner
{
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool CreateWellKnownSid(int type, IntPtr domain, byte[] sid, ref uint size);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr token, int cls, IntPtr[] info, uint size);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int cls, IntPtr buf, uint size, out uint needed);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ConvertSidToStringSidW(IntPtr sid, out IntPtr text);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);
    const uint TOKEN_QUERY = 0x8, TOKEN_ADJUST_DEFAULT = 0x80; const int TokenOwner = 4, WinBuiltinAdministratorsSid = 26;

    // The default owner of everything this process creates from now on. Returns the SID as text, or null.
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
    // Makes the Administrators group the default owner of everything this process (and the engine in it) creates, so no
    // file or folder in the test folder is owned by the person's own account (whose owner rights a program running
    // without elevation could use). Returns null on success, otherwise the problem.
    public static string SetAdministrators()
    {
        IntPtr tok;
        if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY | TOKEN_ADJUST_DEFAULT, out tok)) return "the process token could not be opened (Windows error " + Marshal.GetLastWin32Error() + ")";
        try
        {
            byte[] sid = new byte[68]; uint size = 68;
            if (!CreateWellKnownSid(WinBuiltinAdministratorsSid, IntPtr.Zero, sid, ref size)) return "the Administrators SID could not be built (Windows error " + Marshal.GetLastWin32Error() + ")";
            GCHandle g = GCHandle.Alloc(sid, GCHandleType.Pinned);
            try { if (!SetTokenInformation(tok, TokenOwner, new IntPtr[] { g.AddrOfPinnedObject() }, (uint)IntPtr.Size)) return "Windows refused to make Administrators the default owner (Windows error " + Marshal.GetLastWin32Error() + ")"; }
            finally { g.Free(); }
        }
        finally { CloseHandle(tok); }
        string now = Get();
        return now == "S-1-5-32-544" ? null : "the default owner is still " + (now ?? "unknown") + " after setting it";
    }
}
'@
# Loads the native helper once. Returns $null, or the reason it could not be loaded (then nothing is ever deleted).
function Initialize-VoidNative {
    try { if (-not ('VoidSafeTree' -as [type])) { Add-Type -TypeDefinition $script:VoidNativeSource -ErrorAction Stop }; return $null }
    catch { return "the safe-delete helper could not be loaded ($($_.Exception.Message))" }
}
# Windows only: make Administrators the default owner for everything this process creates, and confirm it.
# Returns $null on success, otherwise the reason (callers must then stop).
function Set-VoidDefaultOwnerAdministrators {
    if (-not (Test-VoidIsWindows)) { return 'only meaningful on Windows' }
    $n = Initialize-VoidNative; if ($n) { return $n }
    try { return [VoidTokenOwner]::SetAdministrators() } catch { return "the default owner could not be set ($($_.Exception.Message))" }
}
# Deletes a folder tree with the native helper (see above). Returns @{ Ok; Problems }. -TestHook is for tests only:
# called as & $TestHook <phase> <path> with phase before-open, after-check (the folder is open and checked, just before
# it is listed) or before-delete (a file is checked, just before it is deleted).
function Remove-VoidTree([string]$Path, [scriptblock]$TestHook) {
    try { [void](Get-VoidAttributes $Path) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return @{ Ok = $true; Problems = @() } }
    catch { return @{ Ok = $false; Problems = @("$Path could not be checked ($($_.Exception.Message)); nothing was deleted") } }
    $n = Initialize-VoidNative
    if ($n) { return @{ Ok = $false; Problems = @("$n; nothing was deleted") } }
    try {
        $trustedOwners = if (Test-VoidIsWindows) { [string[]]$script:VoidTrustedSids } else { [string[]]@([VoidSafeTree]::UnixEuid()) }
        $arch = if (Test-VoidIsWindows) { '' } else { [string][Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture }
        $h = if ($TestHook) { [Action[string, string]]$TestHook } else { $null }
        $p = @([VoidSafeTree]::Delete($Path, $trustedOwners, $arch, $h))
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
