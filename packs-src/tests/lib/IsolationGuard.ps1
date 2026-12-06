<#
  Guards for the test tools that may run on real Windows (any OS can load this file; nothing here changes anything).
    Get-VoidSandboxEvidence   is this process running as Windows Sandbox's account? (process token, not environment)
    Confirm-VoidIsolated      may a tool that CHANGES Windows run here? Only in Windows Sandbox after typing SANDBOX, or on a
                              machine the person explicitly declares disposable (-ThrowawayMachine) after typing
                              THIS-PC-IS-DISPOSABLE. Anything else refuses.
    Test-VoidTempFolder       is a path exactly a fresh void-compat-<GUID> folder directly inside the system temp folder?
    New-VoidTempFolder        create one, and check it
    Remove-VoidTree           delete a folder tree WITHOUT following links, junctions or other reparse points
#>
function Test-VoidIsWindows { return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) }

# Evidence comes from the process TOKEN (who Windows says is running), never from environment variables alone:
#   - the token's account name is <computer>\WDAGUtilityAccount, the account Windows Sandbox signs in, AND
#   - the token's SID is a local account with RID 504, the fixed RID Windows gives WDAGUtilityAccount.
# On an everyday PC that account exists but is disabled. USERNAME is recorded only to show whether it agrees.
function Get-VoidSandboxEvidence($Identity, [string]$EnvUserName) {
    $name = [string]$Identity.Name; $sid = [string]$Identity.User.Value
    $byName = ($name -match '\\WDAGUtilityAccount$')
    $byRid = ($sid -match '^S-1-5-21-\d+-\d+-\d+-504$')
    return [ordered]@{ IsSandbox = ($byName -and $byRid); TokenName = $name; TokenSid = $sid; NameIsWdag = $byName; RidIs504 = $byRid; EnvUserName = $EnvUserName }
}

# Returns @{ Allowed; Reason; Mode }. $Ask is called as & $Ask <phrase> only when -ConfirmPhrase is empty.
function Confirm-VoidIsolated([string]$Purpose, $Identity, [switch]$ThrowawayMachine, [string]$ConfirmPhrase, [scriptblock]$Ask) {
    if (-not $Identity) { return @{ Allowed = $false; Mode = $null; Reason = 'the account running this could not be read' } }
    $sb = Get-VoidSandboxEvidence $Identity
    if ($sb.IsSandbox) { $want = 'SANDBOX'; $mode = 'Windows Sandbox' }
    elseif ($ThrowawayMachine) { $want = 'THIS-PC-IS-DISPOSABLE'; $mode = 'declared disposable machine' }
    else { return @{ Allowed = $false; Mode = $null; Reason = "this is not Windows Sandbox (account $($sb.TokenName), $($sb.TokenSid)). $Purpose changes real Windows settings, so it only runs in Windows Sandbox, or on a disposable virtual machine when started with -ThrowawayMachine" } }
    $typed = if ($ConfirmPhrase) { $ConfirmPhrase } elseif ($Ask) { [string](& $Ask $want) } else { '' }
    if ($typed -cne $want) { return @{ Allowed = $false; Mode = $mode; Reason = "the confirmation $want was not given" } }
    return @{ Allowed = $true; Mode = $mode; Reason = "confirmed: $mode" }
}

function Test-VoidReparsePoint([string]$Path) {
    try { return [bool]([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) } catch { return $false }
}
function Get-VoidTrimmedPath([string]$Path) {
    $f = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($f)
    if ($f.Length -gt $root.Length) { $f = $f.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) }
    return $f
}
# Returns @{ Ok; Problem; Full }. Never changes anything.
function Test-VoidTempFolder([string]$Path, [switch]$RequireEmpty) {
    # Any unexpected error means "not trusted"
    try { return (Test-VoidTempFolderCore $Path -RequireEmpty:$RequireEmpty) }
    catch { return @{ Ok = $false; Problem = "the folder could not be checked ($($_.Exception.Message))"; Full = $null } }
}
function Test-VoidTempFolderCore([string]$Path, [switch]$RequireEmpty) {
    $r = @{ Ok = $false; Problem = $null; Full = $null }
    if ([string]::IsNullOrWhiteSpace($Path)) { $r.Problem = 'no folder given'; return $r }
    try { $full = Get-VoidTrimmedPath $Path; $tempRoot = Get-VoidTrimmedPath ([IO.Path]::GetTempPath()) } catch { $r.Problem = "the path could not be resolved ($($_.Exception.Message))"; return $r }
    $r.Full = $full
    $cmp = if (Test-VoidIsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    # The system temp folder itself must not be a dangerous place
    $danger = @()
    $danger += [IO.Path]::GetPathRoot($tempRoot)
    foreach ($sf in 'UserProfile', 'CommonApplicationData', 'Windows', 'System', 'ProgramFiles', 'ProgramFilesX86', 'Desktop', 'MyDocuments', 'LocalApplicationData', 'ApplicationData') {
        try { $p = [Environment]::GetFolderPath($sf); if ($p) { $danger += (Get-VoidTrimmedPath $p) } } catch { }
    }
    try { $up = [Environment]::GetFolderPath('UserProfile'); if ($up) { $danger += (Get-VoidTrimmedPath (Split-Path -Parent $up)) } } catch { }   # the folder holding every profile
    foreach ($d in @($danger | Where-Object { $_ } | ForEach-Object { Get-VoidTrimmedPath $_ })) {
        if ([string]::Equals($tempRoot, $d, $cmp)) { $r.Problem = "the system temp folder is $tempRoot, which is a drive root, a profile or a system folder"; return $r }
    }
    $pd = [Environment]::GetFolderPath('CommonApplicationData')
    if ($pd -and $tempRoot.StartsWith((Get-VoidTrimmedPath $pd) + [IO.Path]::DirectorySeparatorChar, $cmp)) { $r.Problem = "the system temp folder $tempRoot is inside $pd"; return $r }
    if (Test-VoidReparsePoint $tempRoot) { $r.Problem = "the system temp folder $tempRoot is a link or junction"; return $r }
    # The folder: exactly void-compat-<GUID>, directly inside the system temp folder
    $leaf = [IO.Path]::GetFileName($full)
    if ($leaf -notmatch '^void-compat-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') { $r.Problem = "$full is not named void-compat-<GUID>"; return $r }
    $dirName = [IO.Path]::GetDirectoryName($full)
    if (-not $dirName) { $r.Problem = "$full has no parent folder"; return $r }
    $parent = Get-VoidTrimmedPath $dirName
    if (-not [string]::Equals($parent, $tempRoot, $cmp)) { $r.Problem = "$full is not directly inside the system temp folder $tempRoot"; return $r }
    if (-not [IO.Directory]::Exists($full)) { $r.Problem = "$full does not exist or is not a folder"; return $r }
    if (Test-VoidReparsePoint $full) { $r.Problem = "$full is a link, junction or other reparse point"; return $r }
    if ($RequireEmpty -and @([IO.Directory]::GetFileSystemEntries($full)).Count) { $r.Problem = "$full is not empty, so it was not made by this run"; return $r }
    $r.Ok = $true
    return $r
}
# Creates a NEW void-compat-<GUID> folder (refuses if the name already exists) and checks it. Returns @{ Ok; Path; Problem }.
function New-VoidTempFolder {
    $path = Join-Path ([IO.Path]::GetTempPath()) ('void-compat-' + [guid]::NewGuid().ToString())
    if ([IO.Directory]::Exists($path) -or [IO.File]::Exists($path)) { return @{ Ok = $false; Path = $null; Problem = "$path already exists" } }
    try { [void](New-Item -ItemType Directory -Path $path -ErrorAction Stop) } catch { return @{ Ok = $false; Path = $null; Problem = "could not create ${path}: $($_.Exception.Message)" } }
    $v = Test-VoidTempFolder $path -RequireEmpty
    if (-not $v.Ok) {
        # It is the empty folder this call just made: remove only that (not recursive, and never a link)
        if (-not (Test-VoidReparsePoint $path)) { try { [IO.Directory]::Delete($path, $false) } catch { } }
        return @{ Ok = $false; Path = $null; Problem = $v.Problem }
    }
    return @{ Ok = $true; Path = $v.Full; Problem = $null }
}
# Deletes a folder tree without ever following a link, junction or other reparse point: such an item is left in place
# (with the folders that hold it) and reported, and nothing it points to is touched. Returns @{ Ok; Problems }.
function Remove-VoidTree([string]$Path) {
    $problems = New-Object System.Collections.Generic.List[string]
    $top = New-Object IO.DirectoryInfo($Path)
    if (-not $top.Exists) { return @{ Ok = $true; Problems = @() } }
    if ($top.Attributes -band [IO.FileAttributes]::ReparsePoint) { return @{ Ok = $false; Problems = @("$Path is a link or junction; it was not deleted and nothing it points to was touched") } }
    $clear = {
        param([IO.DirectoryInfo]$Dir)
        $empty = $true
        foreach ($i in @($Dir.GetFileSystemInfos())) {
            if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { $problems.Add("$($i.FullName) is a link or junction; it was left in place and nothing it points to was touched"); $empty = $false; continue }
            if ($i -is [IO.DirectoryInfo]) {
                if (& $clear $i) { try { $i.Delete($false) } catch { $problems.Add("$($i.FullName) could not be deleted: $($_.Exception.Message)"); $empty = $false } } else { $empty = $false }
            } else {
                try { if ($i.Attributes -band [IO.FileAttributes]::ReadOnly) { $i.Attributes = $i.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly) }; $i.Delete() }
                catch { $problems.Add("$($i.FullName) could not be deleted: $($_.Exception.Message)"); $empty = $false }
            }
        }
        return $empty
    }
    if (& $clear $top) { try { $top.Delete($false) } catch { $problems.Add("$Path could not be deleted: $($_.Exception.Message)") } }
    return @{ Ok = ($problems.Count -eq 0); Problems = @($problems) }
}
