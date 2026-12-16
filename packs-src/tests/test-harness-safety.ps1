<#
  Regression tests for the test tools themselves (any OS, PowerShell 7). Nothing here touches Windows or real backups.
  H1  test-v1-restore.ps1 refuses to run on Windows BEFORE it touches any file (proved with -AssumeWindows).
  H2  windows-compat/Test-VoidWindowsCompat.ps1 (its functions in VoidCompat.Helpers.ps1), with every Windows command
      replaced: the temporary account is created DISABLED, removed only if THIS run created it and only by its SID,
      never after a failed creation or a name collision; cleanup always runs and its failures are reported; the report
      is always written; the run stops before any check if the engine is not pointed at the temporary folder; the
      Sandbox decision comes from the process token, the computer name and the machine SID, not from USERNAME; B6-B9 only
      after Confirm-VoidIsolated.
  H3  lib/IsolationGuard.ps1: the temporary folder (dangerous system temp folders, path forms, permissions, fail-closed
      link checks) and cleanup. On Linux cleanup NEVER deletes: it inspects the tree read-only and always reports that
      deletion is intentionally disabled (Ok = false). The Windows delete is checked only statically and with pure code here.
  H3k Linux fail-closed cleanup: L1 static call graph and system calls, L2 unchanged sections and packages, L3-L7 real
      read-only checks (nothing deleted, renamed, moved or changed), L8 the compatibility run's report, L10 wording.
      Trees are compared with a test-only helper (HarnessHash, below) that never follows a link and never opens anything
      but a regular file it has first pinned and checked.
  L9  (last) every path this run created in the system temp folder (and its own work folder), recorded with its identity
      when made: one outcome per path, originals told apart from substitutes, never searched for or removed. Also the P3b
      check: a parent folder replaced after a file was pinned is caught by the full checks.
  The compatibility run's two report writes go through a descriptor-based proxy: created exclusively, written through the
  descriptor, and read back later through a descriptor the proxy kept, never through the name.
  Requires PowerShell 7.3 or later, Linux on x64 or Arm64, and GNU find (findutils); otherwise it stops before creating anything.
  H4  account removal counts only when Windows confirms the exact SID is gone.
  H5  the tools that change Windows: their real first statements, run with Windows simulated; existing v1 data is never erased.
  H6  GitHub Actions: the disposable-machine confirmation only on GitHub-hosted runners.
  H7  the fake Windows commands behave like Windows PowerShell 5.1 (compiled Get-LocalUser, New-LocalUser limits).
    pwsh -NoProfile -File test-harness-safety.ps1
#>
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$Pwsh = (Get-Process -Id $PID).Path
$out = New-Object System.Collections.Generic.List[string]; $script:hFails = 0; $script:hPasses = 0
function T($cond, $msg) { if ($cond) { $script:hPasses++; $out.Add("PASS  $msg") } else { $script:hFails++; $out.Add("FAIL  $msg") } }
# ---- Requirements, checked before anything is created: PowerShell 7.3+ (the report proxy's clean block), Linux on x64 or
#      Arm64 with /proc/self/fd (the test-only helper below), and GNU find (the NUL-separated -printf listings). After the
#      helper is compiled, a preflight checks the capabilities (CAP_CHOWN, CAP_FOWNER) and probes the kernel. Arm64 is
#      supported by the flag values from the arm64 uapi headers but has NOT been run on Arm64 hardware ----
# Every external tool runs through Invoke-Tool: arguments as a list (no shell, no word splitting), stdout and stderr read
# separately, stdout decoded as strict UTF-8 (invalid bytes are reported, never silently replaced), LC_ALL=C and TZ=UTC.
function Invoke-Tool([string]$Exe, [string[]]$ArgList) {
    # P0 (must stay the first statements): only the four approved programs, by their real path with EVERY component's links
    # followed; the resolved path is what is launched; never PowerShell; find never with an action that runs, writes or deletes
    $r3Real = { param([string]$P) if (-not $P -or -not $P.StartsWith('/')) { return $null }; try { $cur = '/'; foreach ($part in ([System.IO.Path]::GetFullPath($P)).TrimStart('/').Split('/')) { if (-not $part) { continue }; $next = [System.IO.Path]::Join($cur, $part); $hops = 0; while ($true) { $fi = [System.IO.FileInfo]::new($next); $di = [System.IO.DirectoryInfo]::new($next); $lt = if ($fi.Exists -and $fi.LinkTarget) { $fi.LinkTarget } elseif ($di.Exists -and $di.LinkTarget) { $di.LinkTarget } else { $null }; if (-not $lt) { break }; if (++$hops -gt 40) { return $null }; $next = [System.IO.Path]::GetFullPath($(if ($lt.StartsWith('/')) { $lt } else { [System.IO.Path]::Join([System.IO.Path]::GetDirectoryName($next), $lt) })) }; if (-not ([System.IO.File]::Exists($next) -or [System.IO.Directory]::Exists($next))) { return $null }; $cur = $next }; if ([System.IO.File]::Exists($cur)) { $cur } else { $null } } catch { return $null } }
    $r3Me = & $r3Real $Exe; $r3Find = & $r3Real '/usr/bin/find'; $r3Ok = @(foreach ($r3t in '/usr/bin/touch', '/usr/bin/mknod', '/usr/bin/mkfifo', '/usr/bin/find') { & $r3Real $r3t }) | Where-Object { $_ }
    if (-not $r3Me -or $r3Ok -cnotcontains $r3Me -or $r3Me -ceq (& $r3Real ([Environment]::ProcessPath)) -or [System.IO.Path]::GetFileName($r3Me) -match '(?i)^(pwsh|powershell)' -or [System.IO.Path]::GetFileName($Exe) -match '(?i)^(pwsh|powershell)' -or ($r3Me -ceq $r3Find -and @($ArgList | Where-Object { $_ -match '(?i)^-(exec|execdir|ok|okdir|delete|fprint|fprint0|fprintf|fls)$' }).Count)) { throw "P0 REFUSED: Invoke-Tool may not run '$Exe'" }
    $psi = [System.Diagnostics.ProcessStartInfo]::new($r3Me)
    foreach ($a in @($ArgList)) { $psi.ArgumentList.Add([string]$a) }
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
    $psi.Environment['LC_ALL'] = 'C'; $psi.Environment['TZ'] = 'UTC'
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $ms = New-Object System.IO.MemoryStream; $p.StandardOutput.BaseStream.CopyTo($ms); $p.WaitForExit()
    $bytes = $ms.ToArray(); $text = $null
    try { $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes) } catch { $text = $null }
    return [pscustomobject]@{ ExitCode = $p.ExitCode; Bytes = $bytes; Out = $text; Utf8Ok = ($null -ne $text); Err = $errTask.Result }
}
$script:HcArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
$reqProblem = $null
if ($PSVersionTable.PSVersion -lt [version]'7.3') { $reqProblem = "PowerShell 7.3 or later is required (this is $($PSVersionTable.PSVersion))" }
elseif (-not $IsLinux -or $script:HcArch -notin 'X64', 'Arm64' -or -not [IO.Directory]::Exists('/proc/self/fd')) { $reqProblem = "Linux on x64 or Arm64 with /proc/self/fd is required (this is $([Environment]::OSVersion.Platform) $script:HcArch)" }
else {
    $findCmd = @(Get-Command -Name 'find' -CommandType Application -ErrorAction SilentlyContinue)[0]
    $script:FindExe = if ($findCmd) { [string]$findCmd.Source } else { '' }
    $findVer = $null; $findRefused = $null
    if ($script:FindExe) { try { $findVer = Invoke-Tool $script:FindExe @('--version') } catch { $findRefused = $_.Exception.Message } }
    $findFirst = if ($findVer -and $findVer.Utf8Ok) { ($findVer.Out -split "`n")[0] } else { '' }
    if (-not $findVer -or $findVer.ExitCode -ne 0 -or $findFirst -notmatch '^find \(GNU findutils\) \d+\.\d+') { $reqProblem = "GNU find (findutils) at /usr/bin/find is required for the tree listings; '$($script:FindExe)' $(if ($findRefused) { "was refused ($findRefused)" } else { "reports '$findFirst'" })" }
    elseif (-not [IO.File]::Exists('/usr/bin/touch')) { $reqProblem = '/usr/bin/touch is required (the baselines set sentinel access times with it)' }
    elseif (-not ([IO.File]::Exists('/usr/bin/mknod') -and [IO.File]::Exists('/usr/bin/mkfifo'))) { $reqProblem = '/usr/bin/mknod and /usr/bin/mkfifo are required (the device-node tests make substitute nodes with them)' }
    elseif (-not [IO.File]::Exists('/usr/bin/bash')) { $reqProblem = '/usr/bin/bash is required (the L6 racer runs with it)' }
}
if ($reqProblem) { Write-Output "STOPPED: $reqProblem. Nothing was run and nothing was created."; exit 2 }
$out.Add("INFO  requirements: PowerShell $($PSVersionTable.PSVersion), Linux $script:HcArch, $findFirst at $script:FindExe")
Add-Type -TypeDefinition @'
// Test-only helper for test-harness-safety.ps1 (never part of IsolationGuard.ps1). Linux x64 / Arm64.
// System calls: openat, statx, pread, close, readlinkat, getdents64 (through syscall()).
// Flag values (Linux uapi headers; checked against linux-libc-dev-arm64-cross 6.8.0-25 and the x86_64 host headers):
//   x64:   O_DIRECTORY 0200000 = 0x10000, O_NOFOLLOW 0400000 = 0x20000, getdents64 = 217
//   Arm64: O_DIRECTORY  040000 = 0x4000,  O_NOFOLLOW 0100000 = 0x8000  (arch/arm64 overrides asm-generic), getdents64 = 61
//   both:  O_NOATIME 0x40000, O_PATH 0x200000, O_CLOEXEC 0x80000, O_NONBLOCK 0x800, O_CREAT 0x40, O_EXCL 0x80
// Probe() checks the meaning of O_DIRECTORY, O_NOFOLLOW, O_PATH and getdents64 on the running kernel before any use.
// Every path is reached from "/" one component at a time with O_PATH|O_DIRECTORY|O_NOFOLLOW (a link or anything that is
// not a folder in any parent component stops the walk); only the last component is then read relative to its parent.
// Hashing: every folder above the file is walked with O_PATH|O_DIRECTORY|O_NOFOLLOW (checked against the listing and the
// anchors); the file is PINNED with O_PATH|O_NOFOLLOW (which never runs a device's or pipe's open routine and never reads),
// its type and identity are checked through that descriptor, and only then is a readable descriptor obtained by reopening
// /proc/self/fd/<pin> with O_NOATIME - the pinned object itself, never whatever the name refers to now.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

public static class HarnessHash
{
    const int AT_FDCWD = -100, O_RDONLY = 0, O_WRONLY = 1, O_CREAT = 0x40, O_EXCL = 0x80, O_NONBLOCK = 0x800,
              O_CLOEXEC = 0x80000, O_PATH = 0x200000, O_NOATIME = 0x40000, AT_EMPTY_PATH = 0x1000, AT_SYMLINK_NOFOLLOW = 0x100, EPERM = 1;
    const uint STATX_MASK = 0xfff, STATX_BTIME = 0x800, S_IFMT = 0xF000, S_IFDIR = 0x4000, S_IFREG = 0x8000;
    static int O_DIRECTORY, O_NOFOLLOW; static long SYS_getdents64;
    public static readonly bool ArchOk = SetArch(RuntimeInformation.OSArchitecture.ToString());
    public static int LastErrno;                // errno of the last failed LStat/ReadLink (2 = nothing there; -1 = an anchored or listed folder differs)
    public static string LastFailedAt;          // the path component at which the last LStat/ReadLink stopped

    [DllImport("libc", SetLastError = true)] static extern int openat(int dirfd, string path, int flags, int mode);
    [DllImport("libc", SetLastError = true)] static extern int close(int fd);
    [DllImport("libc", SetLastError = true)] static extern int statx(int dirfd, string path, int flags, uint mask, byte[] buf);
    [DllImport("libc", SetLastError = true)] static extern long pread(int fd, byte[] buf, long count, long offset);
    [DllImport("libc", SetLastError = true)] static extern long readlinkat(int dirfd, string path, byte[] buf, long size);
    [DllImport("libc", SetLastError = true)] static extern long syscall(long number, int fd, byte[] buf, long count);

    public class Meta
    {
        public ulong Dev, Ino, Size; public uint Type, Mode, Nlink, Uid; public long ASec, MSec, CSec; public uint ANsec, MNsec, CNsec;
        public bool HasBirth; public long BSec; public uint BNsec;
        public string BirthText() { return HasBirth ? BSec + "." + BNsec.ToString("D9") : "unavailable"; }
        public override string ToString()
        {
            return "dev=" + Dev + " ino=" + Ino + " type=0x" + Type.ToString("x") + " size=" + Size + " mtime=" + MSec + "." + MNsec.ToString("D9")
                 + " ctime=" + CSec + "." + CNsec.ToString("D9") + " btime=" + BirthText();
        }
    }
    public class Listed { public ulong Dev, Ino, Size; public long MSec, CSec; public uint MNsec, CNsec; }
    public class Result { public bool Ok; public string Hash; public string Problem; public Meta Before; }
    public static Action<long> AfterChunk;      // test hook (null in normal use)
    public static Action<string> AfterPin;      // test hook: called with the path after the O_PATH pin, before the reopen

    public static bool SetArch(string arch)
    {
        if (arch == "X64") { O_DIRECTORY = 0x10000; O_NOFOLLOW = 0x20000; SYS_getdents64 = 217; return true; }
        if (arch == "Arm64") { O_DIRECTORY = 0x4000; O_NOFOLLOW = 0x8000; SYS_getdents64 = 61; return true; }
        return false;
    }
    static ulong MakeDev(uint major, uint minor)
    {
        return ((ulong)(major & 0xfff) << 8) | ((ulong)(major & 0xfffff000) << 32) | (minor & 0xff) | ((ulong)(minor & 0xffffff00) << 12);
    }
    static Meta Parse(byte[] b)
    {
        Meta m = new Meta();
        uint mask = BitConverter.ToUInt32(b, 0);
        m.Nlink = BitConverter.ToUInt32(b, 16); m.Uid = BitConverter.ToUInt32(b, 20);
        uint mode = BitConverter.ToUInt16(b, 28); m.Type = mode & S_IFMT; m.Mode = mode & 0xFFF;
        m.Ino = BitConverter.ToUInt64(b, 32); m.Size = BitConverter.ToUInt64(b, 40);
        m.ASec = BitConverter.ToInt64(b, 64); m.ANsec = BitConverter.ToUInt32(b, 72);
        m.HasBirth = (mask & STATX_BTIME) != 0; m.BSec = BitConverter.ToInt64(b, 80); m.BNsec = BitConverter.ToUInt32(b, 88);
        m.CSec = BitConverter.ToInt64(b, 96); m.CNsec = BitConverter.ToUInt32(b, 104);
        m.MSec = BitConverter.ToInt64(b, 112); m.MNsec = BitConverter.ToUInt32(b, 120);
        m.Dev = MakeDev(BitConverter.ToUInt32(b, 136), BitConverter.ToUInt32(b, 140));
        return m;
    }
    public static Meta StatFd(int fd) { byte[] b = new byte[256]; return statx(fd, "", AT_EMPTY_PATH, STATX_MASK, b) == 0 ? Parse(b) : null; }
    // The identity of the object at path, reached WITHOUT following a link in any component: the parents are walked with
    // O_PATH|O_DIRECTORY|O_NOFOLLOW from "/", the last component is read with statx relative to its parent's descriptor
    // (AT_SYMLINK_NOFOLLOW). A link in a parent component is never followed: the walk stops there (ENOTDIR), LastFailedAt
    // names the component. With anchors, a folder on the way that differs from its anchored identity also stops it (-1), and
    // so does the object at path itself when path is anchored (the temp and work folders): LastFailedAt is then path.
    public static Meta LStat(string path) { return LStatAnchored(path, null); }
    static Meta CheckAnchor(string path, Meta m, IDictionary<string, Meta> anchors)
    {
        if (m == null || anchors == null || !anchors.ContainsKey(path)) return m;
        if (SameIdentity(m, anchors[path]) && SameBirth(m, anchors[path])) return m;
        LastErrno = -1; LastFailedAt = path; return null;
    }
    public static Meta LStatAnchored(string path, IDictionary<string, Meta> anchors)
    {
        LastErrno = 0; LastFailedAt = null;
        if (!ArchOk) { LastErrno = 95; LastFailedAt = path; return null; }
        byte[] b = new byte[256];
        if (path == "/") { if (statx(AT_FDCWD, "/", AT_SYMLINK_NOFOLLOW, STATX_MASK, b) == 0) return CheckAnchor(path, Parse(b), anchors); LastErrno = Marshal.GetLastWin32Error(); LastFailedAt = "/"; return null; }
        string[] parts = SplitAbsolute(path);
        if (parts == null) { LastErrno = 22; LastFailedAt = path; return null; }
        List<int> fds = new List<int>();
        try
        {
            string problem; int err; string failedAt;
            int dir = WalkToParent(parts, anchors, null, fds, out problem, out err, out failedAt);
            if (dir < 0) { LastErrno = err; LastFailedAt = failedAt; return null; }
            if (statx(dir, parts[parts.Length - 1], AT_SYMLINK_NOFOLLOW, STATX_MASK, b) == 0) return CheckAnchor(path, Parse(b), anchors);
            LastErrno = Marshal.GetLastWin32Error(); LastFailedAt = path; return null;
        }
        finally { foreach (int f in fds) close(f); }
    }
    // The target text of the link at path, read with readlinkat relative to its parent, reached as in LStatAnchored
    public static string ReadLinkAnchored(string path, IDictionary<string, Meta> anchors)
    {
        LastErrno = 0; LastFailedAt = null;
        string[] parts = SplitAbsolute(path);
        if (!ArchOk || parts == null) { LastErrno = 22; LastFailedAt = path; return null; }
        List<int> fds = new List<int>();
        try
        {
            string problem; int err; string failedAt;
            int dir = WalkToParent(parts, anchors, null, fds, out problem, out err, out failedAt);
            if (dir < 0) { LastErrno = err; LastFailedAt = failedAt; return null; }
            byte[] buf = new byte[4096];
            long n = readlinkat(dir, parts[parts.Length - 1], buf, buf.Length);
            if (n < 0) { LastErrno = Marshal.GetLastWin32Error(); LastFailedAt = path; return null; }
            if (n >= buf.Length) { LastErrno = 36; LastFailedAt = path; return null; }
            try { return new System.Text.UTF8Encoding(false, true).GetString(buf, 0, (int)n); } catch { return "(target is not valid UTF-8)"; }
        }
        finally { foreach (int f in fds) close(f); }
    }
    static Meta StatAt(int dir, string name) { byte[] b = new byte[256]; return statx(dir, name, AT_SYMLINK_NOFOLLOW, STATX_MASK, b) == 0 ? Parse(b) : null; }
    public static Listed ListedFrom(Meta m) { return new Listed { Dev = m.Dev, Ino = m.Ino, Size = m.Size, MSec = m.MSec, MNsec = m.MNsec, CSec = m.CSec, CNsec = m.CNsec }; }
    public static bool SameIdentity(Meta a, Meta b) { return a.Dev == b.Dev && a.Ino == b.Ino && a.Type == b.Type; }
    // Birth: compared only when BOTH sides have it; one side with and one without is a mismatch (same file system => same support)
    public static bool SameBirth(Meta a, Meta b) { if (a.HasBirth != b.HasBirth) return false; return !a.HasBirth || (a.BSec == b.BSec && a.BNsec == b.BNsec); }
    public static bool SameEverything(Meta a, Meta b)
    {
        return SameIdentity(a, b) && a.Size == b.Size && a.MSec == b.MSec && a.MNsec == b.MNsec && a.CSec == b.CSec && a.CNsec == b.CNsec && SameBirth(a, b);
    }
    // Against the find listing: only the fields find provides (it has no usable birth time)
    static bool MatchesListing(Meta a, Listed l)
    {
        return a.Dev == l.Dev && a.Ino == l.Ino && a.Size == l.Size && a.MSec == l.MSec && a.MNsec == l.MNsec && a.CSec == l.CSec && a.CNsec == l.CNsec;
    }
    static Result Refuse(string why) { return new Result { Ok = false, Problem = why }; }
    static Result Refuse(string why, int err) { return new Result { Ok = false, Problem = why + " (errno " + err + ")" }; }
    static string[] SplitAbsolute(string path)
    {
        if (string.IsNullOrEmpty(path) || path[0] != '/' || path.IndexOf('\0') >= 0) return null;
        string[] parts = path.Substring(1).Split('/');
        foreach (string p in parts) if (p.Length == 0 || p == "." || p == "..") return null;
        return parts;
    }
    // err: errno of the failing openat (ENOTDIR 20 for a link or non-folder component, ENOENT 2 for a missing one), or -1
    // when a folder differs from its anchored or listed identity; failedAt: that component
    static int WalkToParent(string[] parts, IDictionary<string, Meta> anchors, IDictionary<string, Listed> listedDirs, List<int> fds, out string problem, out int err, out string failedAt)
    {
        problem = null; err = 0; failedAt = null;
        int dir = openat(AT_FDCWD, "/", O_PATH | O_DIRECTORY | O_CLOEXEC, 0);
        if (dir < 0) { err = Marshal.GetLastWin32Error(); failedAt = "/"; problem = "/ could not be opened (errno " + err + ")"; return -1; }
        fds.Add(dir);
        string sofar = "";
        for (int i = 0; i < parts.Length - 1; i++)
        {
            sofar += "/" + parts[i];
            int next = openat(dir, parts[i], O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
            if (next < 0) { err = Marshal.GetLastWin32Error(); failedAt = sofar; problem = sofar + " is a link, not a folder, or could not be opened (errno " + err + ")"; return -1; }
            fds.Add(next);
            Meta dm = StatFd(next);
            if (dm == null || dm.Type != S_IFDIR) { err = 20; failedAt = sofar; problem = sofar + " is not a folder"; return -1; }
            if (anchors != null && anchors.ContainsKey(sofar) && !(SameIdentity(dm, anchors[sofar]) && SameBirth(dm, anchors[sofar]))) { err = -1; failedAt = sofar; problem = sofar + " is not the folder recorded at start"; return -1; }
            if (listedDirs != null && listedDirs.ContainsKey(sofar) && !(dm.Dev == listedDirs[sofar].Dev && dm.Ino == listedDirs[sofar].Ino)) { err = -1; failedAt = sofar; problem = sofar + " is not the listed folder"; return -1; }
            dir = next;
        }
        return dir;
    }

    // baseline: null on the baseline pass (identity incl. birth is then recorded in Before); on the verification pass, the
    // identity recorded by the baseline
    public static Result Sha256NoFollow(string path, string arch, Listed listed, IDictionary<string, Listed> listedDirs, IDictionary<string, Meta> anchors, Meta baseline)
    {
        if (!SetArch(arch)) return Refuse("unsupported architecture");
        string[] parts = SplitAbsolute(path);
        if (parts == null) return Refuse("path is not a plain absolute path");
        List<int> fds = new List<int>();
        try
        {
            string problem; int werr; string wat;
            int dir = WalkToParent(parts, anchors, listedDirs, fds, out problem, out werr, out wat);
            if (dir < 0) return Refuse(problem);
            string name = parts[parts.Length - 1];
            // 1. PIN: O_PATH never runs a device's or pipe's open routine and never reads; O_NOFOLLOW pins a link itself
            int pin = openat(dir, name, O_PATH | O_NOFOLLOW | O_CLOEXEC, 0);
            if (pin < 0) return Refuse("the entry could not be pinned", Marshal.GetLastWin32Error());
            fds.Add(pin);
            Meta p = StatFd(pin);
            if (p == null) return Refuse("the pinned entry could not be checked");
            if (p.Type != S_IFREG) return Refuse("not a regular file (type 0x" + p.Type.ToString("x") + "); never opened for reading");
            if (!MatchesListing(p, listed)) return Refuse("not the listed file: pinned " + p + "; listed dev=" + listed.Dev + " ino=" + listed.Ino + " size=" + listed.Size);
            if (baseline != null && !SameEverything(p, baseline)) return Refuse("not the file recorded in the baseline: now " + p + " | baseline " + baseline);
            if (AfterPin != null) AfterPin(path);
            // 2. REOPEN the pinned object itself for reading (not the name)
            int fd = openat(AT_FDCWD, "/proc/self/fd/" + pin, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOATIME, 0);
            if (fd < 0) { int e = Marshal.GetLastWin32Error(); return Refuse(e == EPERM ? "the kernel refused O_NOATIME" : "the pinned file could not be reopened for reading", e); }
            fds.Add(fd);
            Meta s1 = StatFd(fd);
            if (s1 == null || !SameEverything(s1, p)) return Refuse("the reopened descriptor is not the pinned file: " + (s1 == null ? "unreadable" : s1.ToString()) + " | pinned " + p);
            using (SHA256 sha = SHA256.Create())
            {
                byte[] buf = new byte[1 << 16]; long off = 0;
                while (true)
                {
                    long n = pread(fd, buf, buf.Length, off);
                    if (n < 0) return Refuse("read failed", Marshal.GetLastWin32Error());
                    if (n == 0) break;
                    sha.TransformBlock(buf, 0, (int)n, null, 0); off += n;
                    if (AfterChunk != null) AfterChunk(off);
                }
                sha.TransformFinalBlock(new byte[0], 0, 0);
                if ((ulong)off != s1.Size) return Refuse("read " + off + " bytes, but the size was " + s1.Size);
                Meta s2 = StatFd(fd);
                if (s2 == null || !SameEverything(s1, s2)) return Refuse("changed during the read: before " + s1 + " | after " + (s2 == null ? "unreadable" : s2.ToString()));
                Meta s3 = StatAt(dir, name);
                if (s3 == null || !SameIdentity(s3, s1)) return Refuse("the name no longer refers to the file that was read (the hash is of the pinned file)");
                return new Result { Ok = true, Hash = BitConverter.ToString(sha.Hash).Replace("-", "").ToLowerInvariant(), Before = s1 };
            }
        }
        finally { for (int k = fds.Count - 1; k >= 0; k--) close(fds[k]); }
    }

    // Report proxy: create exclusively (O_CREAT|O_EXCL|O_NOFOLLOW) relative to a parent reached without links. fd >= 0, or -errno
    // (-17: something already exists at the path; -2: a folder on the way could not be walked).
    public static int CreateExclusive(string path, string arch, out string problem)
    {
        problem = null;
        if (!SetArch(arch)) { problem = "unsupported architecture"; return -1; }
        string[] parts = SplitAbsolute(path);
        if (parts == null) { problem = "path is not a plain absolute path"; return -1; }
        List<int> fds = new List<int>();
        try
        {
            int werr; string wat;
            int dir = WalkToParent(parts, null, null, fds, out problem, out werr, out wat);
            if (dir < 0) return -2;
            int fd = openat(dir, parts[parts.Length - 1], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0x180);
            if (fd < 0) { int e = Marshal.GetLastWin32Error(); problem = "could not be created exclusively (errno " + e + (e == 17 ? ": something already exists at that path" : "") + ")"; return -e; }
            return fd;
        }
        finally { foreach (int f in fds) close(f); }
    }
    public static int Close(int fd) { return close(fd); }

    // Report reading by identity: the proxy reopens ITS OWN descriptor (via /proc/self/fd) read-only and keeps it; the harness
    // later reads through that descriptor. No name is resolved, so a link or a substitute at the report path is never followed.
    public static int ReopenReadOnly(int fd)
    {
        int r = openat(AT_FDCWD, "/proc/self/fd/" + fd, O_RDONLY | O_CLOEXEC, 0);
        return r >= 0 ? r : -Marshal.GetLastWin32Error();
    }
    public static byte[] ReadHeld(int fd, Meta expect, long max, out string problem)
    {
        problem = null;
        Meta a = StatFd(fd);
        if (a == null || a.Type != S_IFREG || !SameIdentity(a, expect) || !SameBirth(a, expect)) { problem = "the held descriptor is not the recorded file: " + (a == null ? "unreadable" : a.ToString()) + " | recorded " + expect; return null; }
        if ((long)a.Size > max) { problem = "larger than " + max + " bytes"; return null; }
        byte[] data = new byte[a.Size]; byte[] buf = new byte[1 << 16]; long off = 0;
        while (true)
        {
            long n = pread(fd, buf, buf.Length, off);
            if (n < 0) { problem = "read failed (errno " + Marshal.GetLastWin32Error() + ")"; return null; }
            if (n == 0) break;
            if (off + n > data.LongLength) { problem = "the file grew during the read"; return null; }
            Buffer.BlockCopy(buf, 0, data, (int)off, (int)n); off += n;
        }
        Meta b = StatFd(fd);
        if ((ulong)off != a.Size || b == null || !SameEverything(a, b)) { problem = "changed during the read"; return null; }
        return data;
    }

    // ---- Order of names and paths: the byte order of their UTF-8 encoding ----
    // For valid Unicode text this is the order of the code points; it differs from .NET's ordinal (UTF-16 code unit) order
    // when a character above U+FFFF (a surrogate pair, 0xD800-0xDFFF) meets one in U+E000-U+FFFF. Names are decoded with
    // strict UTF-8 (invalid names are refused), so every name compared here is valid; a lone surrogate, which cannot come
    // from such a name, compares by its code unit.
    public sealed class Utf8Order : IComparer<string>
    {
        public static readonly Utf8Order Instance = new Utf8Order();
        public int Compare(string a, string b)
        {
            if (ReferenceEquals(a, b)) return 0; if (a == null) return -1; if (b == null) return 1;
            int i = 0, j = 0;
            while (i < a.Length && j < b.Length)
            {
                int ca = CodePoint(a, ref i), cb = CodePoint(b, ref j);
                if (ca != cb) return ca < cb ? -1 : 1;
            }
            return i < a.Length ? 1 : (j < b.Length ? -1 : 0);
        }
        static int CodePoint(string s, ref int i)
        {
            char c = s[i];
            if (char.IsHighSurrogate(c) && i + 1 < s.Length && char.IsLowSurrogate(s[i + 1])) { int cp = char.ConvertToUtf32(c, s[i + 1]); i += 2; return cp; }
            i++; return c;
        }
    }

    // ---- Read-only tree listing that changes no access time ----
    // The root is reached as in LStatAnchored; every folder is opened relative to its parent with
    // O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_NOATIME, its entries read with getdents64, each entry read with statx relative to the
    // folder's descriptor (AT_SYMLINK_NOFOLLOW). A sub-folder is opened only if it is still the object statx just named
    // (same device and inode). Links are listed, never followed. Names are processed in UTF-8 byte order (Utf8Order), so the
    // order is the same on every file system. O_NOATIME refused (EPERM) is a problem, never retried without it.
    public class Entry { public string Path; public char Type; public Meta Meta; }
    public class TreeList { public List<Entry> Entries = new List<Entry>(); public List<string> Problems = new List<string>(); }
    static char TypeChar(uint t) { switch (t) { case 0x4000: return 'd'; case 0x8000: return 'f'; case 0xA000: return 'l'; case 0x2000: return 'c'; case 0x6000: return 'b'; case 0x1000: return 'p'; case 0xC000: return 's'; default: return '?'; } }
    public static TreeList ListTree(string root, IDictionary<string, Meta> anchors)
    {
        TreeList res = new TreeList();
        string[] parts = SplitAbsolute(root);
        if (!ArchOk || parts == null) { res.Problems.Add(root + ": not a plain absolute path, or unsupported architecture"); return res; }
        List<int> fds = new List<int>();
        try
        {
            string problem; int err; string failedAt;
            int dir = WalkToParent(parts, anchors, null, fds, out problem, out err, out failedAt);
            if (dir < 0) { res.Problems.Add(root + ": " + problem); return res; }
            string leaf = parts[parts.Length - 1];
            Meta rm = StatAt(dir, leaf);
            if (rm == null) { res.Problems.Add(root + " could not be read (errno " + Marshal.GetLastWin32Error() + ")"); return res; }
            res.Entries.Add(new Entry { Path = root, Type = TypeChar(rm.Type), Meta = rm });
            if (rm.Type == S_IFDIR) ListInto(dir, leaf, root, rm, res, 0);
        }
        finally { foreach (int f in fds) close(f); }
        return res;
    }
    static void ListInto(int parentFd, string name, string path, Meta expect, TreeList res, int depth)
    {
        if (depth > 64 || res.Entries.Count > 200000) { res.Problems.Add(path + ": the tree is too deep or too large; listing stopped"); return; }
        int fd = openat(parentFd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOATIME, 0);
        if (fd < 0) { int e = Marshal.GetLastWin32Error(); res.Problems.Add(path + (e == EPERM ? ": the kernel refused O_NOATIME; not listed" : ": could not be opened (errno " + e + "); not listed")); return; }
        try
        {
            Meta now = StatFd(fd);
            if (now == null || !SameIdentity(now, expect) || !SameBirth(now, expect)) { res.Problems.Add(path + ": not the folder that was just read (replaced); not listed"); return; }
            List<string> names = new List<string>(); byte[] buf = new byte[32768];
            System.Text.UTF8Encoding utf8 = new System.Text.UTF8Encoding(false, true);
            while (true)
            {
                long n = syscall(SYS_getdents64, fd, buf, buf.Length);
                if (n < 0) { res.Problems.Add(path + ": could not be listed (errno " + Marshal.GetLastWin32Error() + ")"); return; }
                if (n == 0) break;
                int off = 0;
                while (off < n)
                {
                    if (off + 19 > n) { res.Problems.Add(path + ": a malformed directory record"); return; }
                    int reclen = BitConverter.ToUInt16(buf, off + 16);
                    if (reclen < 20 || off + reclen > n) { res.Problems.Add(path + ": a malformed directory record"); return; }
                    int end = off + 19; while (end < off + reclen && buf[end] != 0) end++;
                    if (end >= off + reclen) { res.Problems.Add(path + ": a directory record without an end"); return; }
                    string nm;
                    try { nm = utf8.GetString(buf, off + 19, end - (off + 19)); } catch { res.Problems.Add(path + ": an entry name that is not valid UTF-8; not read"); off += reclen; continue; }
                    if (nm != "." && nm != "..") names.Add(nm);
                    off += reclen;
                }
            }
            names.Sort(Utf8Order.Instance);
            foreach (string nm in names)
            {
                if (nm.IndexOf('/') >= 0) { res.Problems.Add(path + ": an entry name containing '/'"); continue; }
                string child = path == "/" ? "/" + nm : path + "/" + nm;
                Meta m = StatAt(fd, nm);
                if (m == null) { res.Problems.Add(child + " could not be read (errno " + Marshal.GetLastWin32Error() + ")"); continue; }
                res.Entries.Add(new Entry { Path = child, Type = TypeChar(m.Type), Meta = m });
                if (m.Type == S_IFDIR)
                {
                    if (m.Dev != now.Dev) { res.Problems.Add(child + ": another file system is mounted here; not listed"); continue; }
                    ListInto(fd, nm, child, m, res, depth + 1);
                }
            }
        }
        finally { close(fd); }
    }

    // ---- Preflight: the flag values mean what they should on this kernel, and O_NOATIME is allowed ----
    // Read-only probes of /proc/self and "/" (O_PATH opens and one getdents64 call); nothing is created or changed.
    public static string Probe()
    {
        if (!ArchOk) return "unsupported architecture " + RuntimeInformation.OSArchitecture;
        int fd = openat(AT_FDCWD, "/", O_PATH | O_DIRECTORY | O_CLOEXEC, 0);
        if (fd < 0) return "O_PATH|O_DIRECTORY on / failed (errno " + Marshal.GetLastWin32Error() + ")";
        Meta m = StatFd(fd); close(fd);
        if (m == null || m.Type != S_IFDIR) return "/ opened with O_PATH|O_DIRECTORY is not a folder";
        fd = openat(AT_FDCWD, "/proc/self/status", O_PATH | O_DIRECTORY | O_CLOEXEC, 0);
        if (fd >= 0) { close(fd); return "O_DIRECTORY does not refuse a regular file (/proc/self/status opened): the O_DIRECTORY value is wrong here"; }
        if (Marshal.GetLastWin32Error() != 20) return "O_DIRECTORY on a regular file did not fail with ENOTDIR";
        fd = openat(AT_FDCWD, "/proc/self/cwd", O_PATH | O_NOFOLLOW | O_CLOEXEC, 0);
        if (fd < 0) return "O_PATH|O_NOFOLLOW on the link /proc/self/cwd failed (errno " + Marshal.GetLastWin32Error() + ")";
        m = StatFd(fd); close(fd);
        if (m == null || m.Type != 0xA000) return "O_NOFOLLOW did not open the link itself (/proc/self/cwd gave type 0x" + (m == null ? "?" : m.Type.ToString("x")) + "): the O_NOFOLLOW value is wrong here";
        fd = openat(AT_FDCWD, "/proc/self/cwd", O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
        if (fd >= 0) { close(fd); return "O_PATH|O_DIRECTORY|O_NOFOLLOW followed the link /proc/self/cwd"; }
        fd = openat(AT_FDCWD, "/proc/self", O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
        if (fd < 0) return "/proc/self could not be opened for listing (errno " + Marshal.GetLastWin32Error() + ")";
        bool sawStatus = false, sawFd = false;
        try
        {
            byte[] buf = new byte[32768];
            long n = syscall(SYS_getdents64, fd, buf, buf.Length);
            if (n <= 0) return "getdents64 (syscall " + SYS_getdents64 + ") did not list /proc/self (result " + n + ", errno " + Marshal.GetLastWin32Error() + ")";
            int off = 0;
            while (off < n)
            {
                int reclen = BitConverter.ToUInt16(buf, off + 16);
                if (reclen < 20 || off + reclen > n) return "getdents64 (syscall " + SYS_getdents64 + ") returned malformed records";
                int end = off + 19; while (end < off + reclen && buf[end] != 0) end++;
                string nm = System.Text.Encoding.ASCII.GetString(buf, off + 19, end - (off + 19));
                if (nm == "status") sawStatus = true; if (nm == "fd") sawFd = true;
                off += reclen;
            }
        }
        finally { close(fd); }
        if (!sawStatus || !sawFd) return "getdents64 (syscall " + SYS_getdents64 + ") did not return the expected entries of /proc/self";
        fd = openat(AT_FDCWD, "/", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOATIME, 0);
        if (fd < 0) { int e = Marshal.GetLastWin32Error(); return e == EPERM ? "the kernel refused O_NOATIME on / (owned by another account): this needs root or CAP_FOWNER" : "O_NOATIME open of / failed (errno " + e + ")"; }
        close(fd);
        return null;
    }
}
'@
# ---- Preflight, after the helper is compiled and still before anything is created ----
#   Capabilities (CapEff in /proc/self/status): CAP_CHOWN (bit 0) for the L3 fixture owned by user id 4321, and CAP_FOWNER
#   (bit 3) because every content read and every verification listing uses O_NOATIME, which the kernel allows only on
#   objects the caller owns unless it has CAP_FOWNER (open(2): EPERM). CAP_MKNOD (bit 27) is optional (P3b falls back to a
#   named pipe). Then HarnessHash.Probe() checks on this kernel, read-only, that O_DIRECTORY refuses a regular file,
#   O_PATH|O_NOFOLLOW opens a link itself, adding O_DIRECTORY refuses it, getdents64 lists /proc/self, and O_NOATIME is
#   accepted on "/" (owned by root). Finally the system temp folder must be reachable from "/" without a link on the way.
#   Any failure stops the run here; there is no fallback to opens without O_NOATIME.
$capLine = @([IO.File]::ReadAllLines('/proc/self/status') | Where-Object { $_ -like 'CapEff:*' })[0]
$capEff = if ($capLine -match '^CapEff:\s*([0-9a-fA-F]{16})$') { [Convert]::ToUInt64($Matches[1], 16) } else { $null }
$preProblem = $null
if ($null -eq $capEff) { $preProblem = "the effective capabilities could not be read from /proc/self/status ('$capLine')" }
elseif (-not ($capEff -band [uint64]1)) { $preProblem = 'CAP_CHOWN is required (the L3 fixture gives a file to user id 4321); run it as root in a throwaway container or VM' }
elseif (-not ($capEff -band [uint64]8)) { $preProblem = 'CAP_FOWNER is required: files and folders are read with O_NOATIME, which the kernel refuses (EPERM) for objects owned by another account, such as the L3 fixture owned by user id 4321; run it as root in a throwaway container or VM' }
else { $probe = [HarnessHash]::Probe(); if ($probe) { $preProblem = "kernel probe failed: $probe" } }
if (-not $preProblem) {
    $tmpM = [HarnessHash]::LStat([IO.Path]::GetTempPath().TrimEnd('/'))
    if (-not $tmpM -or $tmpM.Type -ne 0x4000) { $preProblem = "the system temp folder $([IO.Path]::GetTempPath()) must be a folder reachable from / with no link on the way (errno $([HarnessHash]::LastErrno) at $([HarnessHash]::LastFailedAt))" }
}
if ($preProblem) { Write-Output "STOPPED: $preProblem. Nothing was run and nothing was created."; exit 2 }
$out.Add("INFO  preflight: CapEff 0x$($capEff.ToString('x16')) (CAP_CHOWN and CAP_FOWNER present; CAP_MKNOD $(if ($capEff -band [uint64]0x8000000) { 'present' } else { 'absent: the P3b substitute will be a named pipe' })); kernel probe of O_DIRECTORY, O_NOFOLLOW, O_PATH, getdents64 and O_NOATIME passed")
$work = Join-Path ([IO.Path]::GetTempPath()) ("lioharness-" + [guid]::NewGuid()); New-Item -ItemType Directory $work | Out-Null
# ---- L9 recording ----
# Every path this run creates DIRECTLY in the system temp folder - and its own work folder - is recorded when it is made,
# with its identity at that moment (device, inode, type and birth time, read with statx; links never followed). Anything
# made inside the work folder or inside a recorded folder is covered by that folder. Nothing is ever searched for, listed,
# opened or deleted for L9. The harness deletes nothing it made.
#   Roles: work-folder, original, left-after-failure, moved-original, substitute-folder, substitute-link, substitute-file,
#          report-file, fixture, unexpected.
#   Kinds: created, intended (recorded BEFORE an attempt), moved-away, removed-by-scenario, created-by-proxy, written,
#          unexpected. Each observation also records what was found, reached without following a link in any component:
#          present (with the identity), absent (ENOENT only) or stat-failed (a parent that is a link or not a folder, an
#          anchor that differs, or another errno). -Meta gives an identity read earlier (for an object just moved away).
$script:HarnessObs = New-Object System.Collections.Generic.List[object]
# The identity at P, reached WITHOUT following a link in any component (HarnessHash.LStatAnchored: every parent opened with
# O_PATH|O_DIRECTORY|O_NOFOLLOW from "/", the system temp folder and the work folder also compared with their identities
# recorded at start - including P itself when P is one of them - the last component read with statx relative to its
# parent). "absent" ONLY when the last component itself is missing (ENOENT from the final statx); a missing parent, a
# parent that is a link or not a folder (ENOTDIR), or an anchor that differs is "stat-failed" and nothing behind it is read.
function Get-L9Stat([string]$P) {
    $m = [HarnessHash]::LStatAnchored($P, $script:L9Anchors); $e = [HarnessHash]::LastErrno; $at = [HarnessHash]::LastFailedAt
    $absent = (-not $m -and $e -eq 2 -and $at -ceq $P)
    $state = if ($m) { 'present' } elseif ($absent) { 'absent' }
             elseif ($e -eq 2) { "stat-failed (parent $at is missing)" }
             elseif ($e -eq 20 -and $at -cne $P) { "stat-failed (parent $at is a link or not a folder; not followed)" }
             elseif ($e -eq -1 -and $at -ceq $P) { "stat-failed ($at is not the folder recorded at start)" }
             elseif ($e -eq -1) { "stat-failed (folder $at is not the one recorded at start; not followed)" }
             else { "stat-failed (errno $e at $at)" }
    return [pscustomobject]@{ Meta = $m; Errno = $e; At = $at; Absent = $absent; State = $state }
}
function Add-HarnessObs([string]$P, [string]$Role, [string]$Kind = 'created', [string]$Detail = '', $Meta) {
    if (-not $P) { return }
    if ($PSBoundParameters.ContainsKey('Meta')) { $m = $Meta; $state = if ($m) { 'present' } else { 'absent' } }
    else { $st = Get-L9Stat $P; $m = $st.Meta; $state = $st.State }
    $script:HarnessObs.Add([pscustomobject]@{ Seq = $script:HarnessObs.Count + 1; Path = $P; Role = $Role; Kind = $Kind; Detail = $Detail; Meta = $m; State = $state })
}
function Get-SubstituteRole($M) { switch ($M.Type) { 0x4000 { 'substitute-folder' } 0xA000 { 'substitute-link' } default { 'substitute-file' } } }
# After a scenario has moved, replaced or removed a recorded path P: record what is now at P and at the sibling names the
# scenarios use (P-orig, P-moved, P-old), each compared by identity with the object recorded before. Exactly those names
# are read (descriptor-relative, as in Get-L9Stat); nothing is listed or searched. A name that cannot be read is recorded
# as unexpected, so the L9 listing fails closed.
function Register-AfterSwap([string]$P, $Before) {
    $movedTo = $null
    foreach ($s in "$P-orig", "$P-moved", "$P-old") {
        $ss = Get-L9Stat $s; $sm = $ss.Meta
        if (-not $sm) { if (-not $ss.Absent) { Add-HarnessObs $s 'unexpected' 'unexpected' "could not be read after the scenario: $($ss.State)" -Meta $null }; continue }
        if ($Before -and [HarnessHash]::SameIdentity($sm, $Before) -and [HarnessHash]::SameBirth($sm, $Before)) { Add-HarnessObs $s 'moved-original' 'created' "the object recorded at $P, moved here by the scenario"; $movedTo = $s }
        else { Add-HarnessObs $s 'unexpected' 'created' "found next to $P after the scenario; not the object recorded there" }
    }
    $ns = Get-L9Stat $P; $now = $ns.Meta
    if (-not $now -and -not $ns.Absent) { Add-HarnessObs $P 'unexpected' 'unexpected' "could not be read after the scenario: $($ns.State)" -Meta $null; return }
    if (-not $Before) { if ($now) { Add-HarnessObs $P 'unexpected' 'created' 'present after the scenario; nothing was recorded here before' }; return }
    $sameNow = $now -and [HarnessHash]::SameIdentity($now, $Before) -and [HarnessHash]::SameBirth($now, $Before)
    if ($sameNow) { return }                                              # the same object (changed in place at most)
    if ($movedTo) { Add-HarnessObs $P 'original' 'moved-away' "moved to $movedTo" -Meta $Before }
    else { Add-HarnessObs $P 'original' 'removed-by-scenario' 'gone after the scenario, and not at any sibling name' -Meta $Before }
    if ($now) { Add-HarnessObs $P (Get-SubstituteRole $now) 'created' 'put in place of the original by the scenario' }
}
$script:TempRoot9 = [IO.Path]::GetTempPath().TrimEnd('/')
$script:L9Anchors = New-Object 'System.Collections.Generic.Dictionary[string,HarnessHash+Meta]'
$script:TempAnchor = [HarnessHash]::LStat($script:TempRoot9); if ($script:TempAnchor) { $script:L9Anchors[$script:TempRoot9] = $script:TempAnchor }
$script:WorkAnchor = [HarnessHash]::LStatAnchored($work, $script:L9Anchors); if ($script:WorkAnchor) { $script:L9Anchors[$work] = $script:WorkAnchor }
$script:R1Results = New-Object System.Collections.Generic.List[string]     # every path New-VoidTempFolder returned (route R1)
$script:RunFiles = New-Object System.Collections.Generic.List[string]      # every report path a run returned (route R5)
Add-HarnessObs $work 'work-folder'

# =====================================================================
$out.Add('== H1. test-v1-restore.ps1 refuses to run on Windows before any file access')
# =====================================================================
$v1Test = Join-Path $here 'test-v1-restore.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($v1Test, [ref]$null, [ref]$null)
$first = $ast.EndBlock.Statements[0]
T ($first -is [System.Management.Automation.Language.IfStatementAst] -and $first.Extent.Text -match 'Win32NT' -and $first.Extent.Text -match 'AssumeWindows' -and $first.Extent.Text -match 'exit 3') 'H1 the refusal is the very first statement after the parameters'
$defaults = @($ast.ParamBlock.Parameters | ForEach-Object { if ($_.DefaultValue) { $_.DefaultValue.Extent.Text } })
T (-not @($defaults | Where-Object { $_ -match 'Get-|Test-Path|Resolve-Path|Remove-|New-Item|Copy-|Set-Content|\[IO\.' }).Count) "H1 parameter defaults only build a path string, they read nothing ($($defaults -join '; '))"
# A sandbox: its own temp folder, its own 'LocalApplicationData' holding a sentinel v1 backup, and a -Script that does not exist
$sbx = Join-Path $work 'h1'; $tmpDir = Join-Path $sbx 'tmp'; $data = Join-Path $sbx 'data'
New-Item -ItemType Directory $tmpDir, (Join-Path $data 'LioTweaks') -Force | Out-Null
$sentinel = Join-Path $data 'LioTweaks/backup-fps.json'; Set-Content -LiteralPath $sentinel '{"sentinel":"real customer backup"}'
(Get-Item $sentinel).LastWriteTimeUtc = [datetime]'2020-01-01'
$h0 = (Get-FileHash $sentinel).Hash
$psi = New-Object System.Diagnostics.ProcessStartInfo($Pwsh)
foreach ($a in @('-NoProfile', '-File', $v1Test, '-AssumeWindows', '-Script', (Join-Path $sbx 'does-not-exist.ps1'))) { $psi.ArgumentList.Add($a) }
$psi.Environment['TMPDIR'] = $tmpDir; $psi.Environment['XDG_DATA_HOME'] = $data; $psi.Environment['LOCALAPPDATA'] = $data
$psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true; $psi.UseShellExecute = $false
$p = [System.Diagnostics.Process]::Start($psi); $so = $p.StandardOutput.ReadToEnd(); $se = $p.StandardError.ReadToEnd(); $p.WaitForExit()
T ($p.ExitCode -eq 3 -and $se -match 'REFUSED') "H1 with -AssumeWindows it exits 3 with REFUSED (exit $($p.ExitCode))"
T ($se -notmatch 'does-not-exist|Cannot find path|Resolve-Path') 'H1 it stopped before resolving the -Script path (a missing file was never looked at)'
T (@(Get-ChildItem -LiteralPath $tmpDir -Force).Count -eq 0) 'H1 no temporary lab folder was created'
T ((Get-FileHash $sentinel).Hash -eq $h0 -and (Get-Item $sentinel).LastWriteTimeUtc -eq [datetime]'2020-01-01' -and @(Get-ChildItem (Join-Path $data 'LioTweaks')).Count -eq 1) 'H1 the sentinel backup in LocalApplicationData is unchanged and nothing was added next to it'
T ($so -notmatch 'PASS|FAIL') 'H1 no test ran'

# =====================================================================
$out.Add(''); $out.Add('== H2. Test-VoidWindowsCompat.ps1: temporary account, cleanup, report, safety stop')
# =====================================================================
$compat = Join-Path $here 'windows-compat/Test-VoidWindowsCompat.ps1'
$ctext = Get-Content -LiteralPath $compat -Raw
T ($ctext -match '\$env:ProgramData = \$tmp' -and $ctext.IndexOf('$env:ProgramData = $tmp') -lt $ctext.IndexOf("LioEngine.ps1')")) 'H2 the main script points ProgramData at the temporary folder BEFORE loading the engine'
T ($ctext -match 'PSVersion\.Major -ne 5' -and $ctext -match 'IsInRole') 'H2 the main script still requires Windows PowerShell 5.1 and administrator'
$cast = [System.Management.Automation.Language.Parser]::ParseFile($compat, [ref]$null, [ref]$null)
$cst = @($cast.EndBlock.Statements | ForEach-Object { $_.Extent.Text })
$iEnter = [array]::FindIndex([string[]]$cst, [Predicate[string]] { param($x) $x -ceq '$owner = Enter-VoidAdminDefaultOwner' })
$iStop = [array]::FindIndex([string[]]$cst, [Predicate[string]] { param($x) $x -match '^if \(-not \$owner\.Ok\) \{' -and $x -match 'exit 1' })
$iTry = [array]::FindIndex([string[]]$cst, [Predicate[string]] { param($x) $x -match '^try \{' -and $x -match 'New-VoidTempFolder' })
$iExit = [array]::FindIndex([string[]]$cst, [Predicate[string]] { param($x) $x -ceq 'exit $code' })
$tryAst = if ($iTry -ge 0) { $cast.EndBlock.Statements[$iTry] } else { $null }
$tryBody = if ($tryAst) { $tryAst.Body.Extent.Text } else { '' }
$finallyBody = if ($tryAst -and $tryAst.Finally) { $tryAst.Finally.Extent.Text } else { '' }
$exitsInTry = if ($tryAst) { @($tryAst.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.ExitStatementAst] }, $true)).Count } else { -1 }
$between = if ($iEnter -ge 0 -and $iTry -gt $iEnter) { @($cst[($iEnter + 1)..($iTry - 1)]) } else { @('missing') }
T ($iEnter -ge 0 -and $iStop -eq $iEnter + 1 -and $iTry -gt $iStop -and $iExit -eq $cst.Count - 1 -and @($between | Where-Object { $_ -match 'New-VoidTempFolder|LioEngine|Invoke-VoidCompat|ProgramData = \$tmp|missing' }).Count -eq 0) "H2 the main script saves and changes the default owner first (Enter, statement $iEnter), stops if that fails, and does everything else inside one try block (statement $iTry); exit only at the very end"
T ($tryBody -match 'New-VoidTempFolder' -and $tryBody -match "LioEngine\.ps1'\)" -and $tryBody -match 'Invoke-VoidCompat ' -and $tryBody -match '\$env:ProgramData = \$tmp' -and $exitsInTry -eq 0) "H2 ... the folder, the engine, the checks and every child process all run inside that try block, which contains no exit ($exitsInTry exit statements)"
T ($finallyBody -match '\$rp = Exit-VoidAdminDefaultOwner \$owner' -and $finallyBody -match 'if \(\$rp -or -not \$owner\.Restored\) \{ Write-Host "FAIL  CLEANUP default owner  ' -and $finallyBody -match '\$code = 1 \}' -and $finallyBody -match '\$env:ProgramData = \$savedProgramData') 'H2 ... its finally block restores the default owner; anything but a restore that was READ BACK (a problem, or no confirmed restore) is printed as FAIL and the exit code becomes 1; $env:ProgramData is put back'
T ($tryBody -match '-BeforeReport \{' -and $tryBody -match 'Exit-VoidAdminDefaultOwner \$owner' -and $tryBody -match "if \(\`$rp -or -not \`$owner\.Restored\) \{ Add-VoidResult \`$false 'CLEANUP default owner'" -and $tryBody -match 'read back as \$\(\$owner\.ReadBack\)') 'H2 ... and the restore result is also written into the report (restored just before the report); it is reported as restored only with the value read back'
T ($tryBody -match 'Nothing was deleted\.\$\(if \(\$made\.LeftAt\) \{ " Left in place: \$\(\$made\.LeftAt\)" \}\)' -and $tryBody -notmatch 'Nothing was changed or deleted') 'H2 ... if the temporary folder cannot be made and checked, the run says where anything was left (it is never deleted, and never described as "nothing changed")'
$helpers = Join-Path $here 'windows-compat/VoidCompat.Helpers.ps1'
$guardFilePath = Join-Path $here 'lib/IsolationGuard.ps1'
$htext = Get-Content -LiteralPath $helpers -Raw
T ($htext -match 'New-LocalUser -Name \$Name -NoPassword -Disabled') 'H2 the temporary account is created with -Disabled'
T ($htext -notmatch 'Remove-LocalUser -Name') 'H2 no code removes a local account by name'

# The engine and the helpers, with the Windows commands replaced
$tmp0 = Join-Path $work 'pd0'; New-Item -ItemType Directory $tmp0 | Out-Null
$env:ProgramData = $tmp0
. (Join-Path $here '../app/LioEngine.ps1')
. $helpers
$ErrorActionPreference = 'Stop'
# Every folder New-VoidTempFolder makes (or leaves after a failure) is recorded for L9 with its identity (route R1). The
# wrapper only records: the real function runs unchanged, and its variable name cannot shadow one of the real function's
# (dynamic scoping).
$script:RealNewVoidTempFolder = ${function:New-VoidTempFolder}
function New-VoidTempFolder([scriptblock]$TestHook) {
    $hcMade = & $script:RealNewVoidTempFolder -TestHook $TestHook
    if ($hcMade.Path) { $script:R1Results.Add([string]$hcMade.Path); Add-HarnessObs $hcMade.Path 'original' }
    if ($hcMade.LeftAt) { $script:R1Results.Add([string]$hcMade.LeftAt); Add-HarnessObs $hcMade.LeftAt 'left-after-failure' }
    return $hcMade
}
# Every folder creation New-VoidTempFolder attempts goes through New-VoidProtectedDirectory: each path it is asked for is
# recorded (L9: intended) BEFORE the real function runs (route R2). "Nothing was created" is then checked from these
# recorded paths only - the system temp folder (or any other folder) is never searched.
$script:CreateAttempts = New-Object System.Collections.Generic.List[string]
$script:RealNewVoidProtectedDirectory = ${function:New-VoidProtectedDirectory}
function New-VoidProtectedDirectory([string]$Path) { $script:CreateAttempts.Add($Path); Add-HarnessObs $Path 'original' 'intended' 'creation attempt, recorded before it is made'; & $script:RealNewVoidProtectedDirectory $Path }
# Enter-/Exit-VoidAdminDefaultOwner with this process's token replaced by a stand-in (Linux has no Windows token)
$realGetOwner = ${function:Get-VoidDefaultOwner}; $realSetOwner = ${function:Set-VoidDefaultOwner}
function Use-FakeToken([string]$Start, [string]$FailSetTo, [string]$IgnoreSetTo, [switch]$GetFails) {
    $script:FakeOwner = $Start; $script:FakeSetCalls = New-Object System.Collections.Generic.List[string]
    $script:FakeCfg = @{ FailSetTo = $FailSetTo; IgnoreSetTo = $IgnoreSetTo; GetFails = [bool]$GetFails }
    Set-Item function:Get-VoidDefaultOwner { if ($script:FakeCfg.GetFails) { return $null }; return $script:FakeOwner }
    Set-Item function:Set-VoidDefaultOwner { param([string]$Sid) $script:FakeSetCalls.Add($Sid)
        if ($script:FakeCfg.FailSetTo -and $Sid -eq $script:FakeCfg.FailSetTo) { return 'Windows refused (simulated)' }
        if ($script:FakeCfg.IgnoreSetTo -and $Sid -eq $script:FakeCfg.IgnoreSetTo) { return "the default owner is $($script:FakeOwner), not $Sid, after setting it" }
        $script:FakeOwner = $Sid; return $null }
}
function Restore-RealToken { Set-Item function:Get-VoidDefaultOwner $realGetOwner; Set-Item function:Set-VoidDefaultOwner $realSetOwner }
$userSid = "$M-1001"
try {
    Use-FakeToken $userSid
    $st = Enter-VoidAdminDefaultOwner; $during = $script:FakeOwner; $rp = Exit-VoidAdminDefaultOwner $st; $rp2 = Exit-VoidAdminDefaultOwner $st
    T ($st.Ok -and $st.Original -eq $userSid -and $during -eq 'S-1-5-32-544' -and $null -eq $rp -and $script:FakeOwner -eq $userSid -and ($script:FakeSetCalls -join ',') -eq "S-1-5-32-544,$userSid" -and $null -eq $rp2) "H2 default owner: the original ($userSid) is saved, Administrators set during the run, the original put back afterwards; a second restore call does nothing"
    Use-FakeToken $userSid
    $st = Enter-VoidAdminDefaultOwner
    try { try { throw 'a check crashed (simulated)' } finally { $rp = Exit-VoidAdminDefaultOwner $st } } catch { }
    T ($script:FakeOwner -eq $userSid -and $null -eq $rp) 'H2 default owner: restored when the work in between throws'
    Use-FakeToken $userSid -FailSetTo 'S-1-5-32-544'
    $st = Enter-VoidAdminDefaultOwner
    T (-not $st.Ok -and $st.Problem -match 'could not be made the default owner' -and $script:FakeOwner -eq $userSid -and $st.Restored -and $st.RestoreAttempts -eq 1 -and $null -eq $st.RestoreProblem -and ($script:FakeSetCalls -join ',') -eq "S-1-5-32-544,$userSid") 'H2 default owner: if Administrators cannot be set, the run stops and the original is written back at once'
    Use-FakeToken $userSid -IgnoreSetTo 'S-1-5-32-544'
    $st = Enter-VoidAdminDefaultOwner
    T (-not $st.Ok -and $st.Problem -match 'not S-1-5-32-544' -and $script:FakeOwner -eq $userSid) 'H2 default owner: if the read-back value is not Administrators, the run stops (original kept)'
    Use-FakeToken $userSid -GetFails
    $st = Enter-VoidAdminDefaultOwner
    T (-not $st.Ok -and $st.Problem -match 'could not be read' -and $script:FakeSetCalls.Count -eq 0 -and -not $st.Changed) 'H2 default owner: if the current owner cannot be read (so it could not be restored), nothing is changed and the run stops'
    Use-FakeToken $userSid -FailSetTo $userSid
    $st = Enter-VoidAdminDefaultOwner; $rp = Exit-VoidAdminDefaultOwner $st
    T ($st.Ok -and $rp -match "could not be restored to $userSid" -and $rp -match 'attempt 2 of 2' -and $rp -match 'close this PowerShell window' -and $script:FakeOwner -eq 'S-1-5-32-544' -and -not $st.Restored -and ($script:FakeSetCalls -join ',') -eq "S-1-5-32-544,$userSid,$userSid") "H2 default owner: a failed restore is returned as a clear problem for the FAIL report ($rp)"
    # ---- a second, verified restore attempt; success only with the original read back ----
    function Use-FakeToken2([string]$Start, [int]$FailRestore = 0, [int]$IgnoreRestore = 0, [int]$ThrowRestore = 0, [int]$UnreadableAfterRestore = 0, [switch]$LieAlways, [switch]$FailAdmin) {
        $script:FakeOwner = $Start; $script:FakeSetCalls = New-Object System.Collections.Generic.List[string]
        $script:Fake2 = @{ Start = $Start; FailRestore = $FailRestore; IgnoreRestore = $IgnoreRestore; ThrowRestore = $ThrowRestore; Unreadable = 0; UnreadableAfterRestore = $UnreadableAfterRestore; LieAlways = [bool]$LieAlways; FailAdmin = [bool]$FailAdmin }
        Set-Item function:Get-VoidDefaultOwner { if ($script:Fake2.Unreadable -gt 0) { $script:Fake2.Unreadable--; return $null }; return $script:FakeOwner }
        Set-Item function:Set-VoidDefaultOwner { param([string]$Sid) $script:FakeSetCalls.Add($Sid); $f = $script:Fake2
            if ($Sid -eq $f.Start) {
                if ($f.ThrowRestore -gt 0) { $f.ThrowRestore--; throw 'the process token could not be opened (simulated exception)' }
                if ($f.FailRestore -gt 0) { $f.FailRestore--; return 'Windows refused (simulated)' }
                if ($f.LieAlways) { return $null }                                   # claims success, changes nothing, every time
                if ($f.IgnoreRestore -gt 0) { $f.IgnoreRestore--; return $null }     # claims success, changes nothing, this time
                $script:FakeOwner = $Sid
                if ($f.UnreadableAfterRestore -gt 0) { $f.UnreadableAfterRestore--; $f.Unreadable = 1 }   # applied, but the next read fails
                return $null }
            if ($f.FailAdmin) { $script:FakeOwner = $Sid; return 'Windows reported an error (simulated), though the value changed' }
            $script:FakeOwner = $Sid; return $null }
    }
    $adm = 'S-1-5-32-544'
    Use-FakeToken2 $userSid -FailRestore 1
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $rp = Exit-VoidAdminDefaultOwner $st; $rp2 = Exit-VoidAdminDefaultOwner $st
    T ($st.Ok -and $null -eq $rp -and $null -eq $rp2 -and $st.Restored -and $st.RestoreAttempts -eq 2 -and $st.ReadBack -eq $userSid -and $script:FakeOwner -eq $userSid -and ($script:FakeSetCalls -join ',') -eq "$adm,$userSid,$userSid") 'H2 default owner, TRANSIENT failure: the first restore is refused, a second attempt is made and verified by reading back; later calls change nothing'
    Use-FakeToken2 $userSid -ThrowRestore 1
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $rp = Exit-VoidAdminDefaultOwner $st
    T ($null -eq $rp -and $st.Restored -and $st.RestoreAttempts -eq 2 -and $script:FakeOwner -eq $userSid) 'H2 default owner, transient failure: the first restore throws an exception; the second attempt restores (read back)'
    Use-FakeToken2 $userSid -IgnoreRestore 1
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $rp = Exit-VoidAdminDefaultOwner $st
    T ($null -eq $rp -and $st.Restored -and $st.RestoreAttempts -eq 2 -and $script:FakeOwner -eq $userSid) 'H2 default owner: a setter that claims success without changing anything is caught by the separate read-back; the second attempt restores'
    Use-FakeToken2 $userSid -UnreadableAfterRestore 1
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $rp = Exit-VoidAdminDefaultOwner $st
    T ($null -eq $rp -and $st.Restored -and $st.RestoreAttempts -eq 2 -and $st.ReadBack -eq $userSid) 'H2 default owner: a restore whose result cannot be read back is NOT counted as a success (a second attempt is made and read back)'
    Use-FakeToken2 $userSid -FailRestore 99
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $rp = Exit-VoidAdminDefaultOwner $st; $nCalls = $script:FakeSetCalls.Count; $rp3 = Exit-VoidAdminDefaultOwner $st; $rp4 = Exit-VoidAdminDefaultOwner $st
    T ($rp -match "could not be restored to $userSid" -and $rp -match 'attempt 2 of 2' -and $rp -match 'close this PowerShell window' -and -not $st.Restored -and $script:FakeOwner -eq $adm -and $nCalls -eq 3 -and $script:FakeSetCalls.Count -eq 3 -and $rp3 -eq $rp -and $rp4 -eq $rp) "H2 default owner, PERSISTENT failure: exactly two attempts, then reported as a failure every time it is asked (never as restored) ($rp)"
    Use-FakeToken2 $userSid -LieAlways
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $rp = Exit-VoidAdminDefaultOwner $st; $rp2 = Exit-VoidAdminDefaultOwner $st
    T ($rp -match "reads back as $adm" -and $rp2 -eq $rp -and -not $st.Restored -and $null -eq $st.ReadBack) "H2 default owner: a setter that always claims success while nothing changes is never reported as restored ($rp)"
    Use-FakeToken2 $userSid -FailAdmin -FailRestore 1
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0
    T (-not $st.Ok -and $st.Problem -match 'could not be made the default owner' -and $st.Restored -and $null -eq $st.RestoreProblem -and $st.RestoreAttempts -eq 2 -and $script:FakeOwner -eq $userSid) 'H2 default owner: setting Administrators fails but changed the value AND the first restore fails: the run stops and the second attempt restores (read back)'
    # Interruption: a restore cut off after its attempt began, before its result (the counter is taken first)
    Use-FakeToken2 $userSid
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $st.RestoreAttempts = 1; $script:FakeSetCalls.Clear()
    T (-not $st.Restored -and $st.RestoreProblem -match 'has not been confirmed as restored') 'H2 default owner, INTERRUPTION: a restore cut off before its result leaves the state "not confirmed" (never a success)'
    $rp = Exit-VoidAdminDefaultOwner $st
    T ($null -eq $rp -and $st.Restored -and $st.RestoreAttempts -eq 2 -and ($script:FakeSetCalls -join ',') -eq $userSid -and $script:FakeOwner -eq $userSid) 'H2 ... the next call makes the second attempt and restores (read back)'
    Use-FakeToken2 $userSid
    $st = Enter-VoidAdminDefaultOwner -RetryDelayMs 0; $st.RestoreAttempts = 2; $script:FakeSetCalls.Clear()
    $rp = Exit-VoidAdminDefaultOwner $st
    T ($rp -match 'has not been confirmed as restored' -and -not $st.Restored -and $script:FakeSetCalls.Count -eq 0) "H2 ... both attempts cut off: reported as NOT restored, nothing claimed ($rp)"
    T ((Get-Command Enter-VoidAdminDefaultOwner).Definition -match 'RetryDelayMs = 250' -and (Get-Command Exit-VoidAdminDefaultOwner).Definition -match 'Start-Sleep -Milliseconds \$State\.RetryDelayMs') 'H2 default owner: the second attempt comes after a short pause (250 ms) in real runs'
} finally { Restore-RealToken }
T ($null -eq (Get-VoidDefaultOwner) -and (Set-VoidDefaultOwner 'S-1-5-32-544') -eq 'only possible on Windows' -and -not (Enter-VoidAdminDefaultOwner).Ok) 'H2 outside Windows the real token functions refuse, so Enter-VoidAdminDefaultOwner stops the run'
# Ctrl+C (the pipeline is stopped) while the checks run: the finally block still restores (separate process)
$ccFile = Join-Path $work 'ctrlc-test.ps1'
$ccLines = @(
    ". '$guardFilePath'",
    '$script:FakeOwner = "S-1-5-21-1-2-3-1001"',
    'function Get-VoidDefaultOwner { $script:FakeOwner }',
    'function Set-VoidDefaultOwner([string]$Sid) { $script:FakeOwner = $Sid; $null }',
    '$owner = Enter-VoidAdminDefaultOwner',
    'try { try { throw (New-Object System.Management.Automation.PipelineStoppedException) } finally { [void](Exit-VoidAdminDefaultOwner $owner); [Console]::Out.WriteLine("AFTER-STOP owner=" + $script:FakeOwner) } } catch { }')
$ccLines | Set-Content -LiteralPath $ccFile
$cc = & $Pwsh -NoProfile -File $ccFile 2>&1 | Out-String
T ($cc -match 'AFTER-STOP owner=S-1-5-21-1-2-3-1001') "H2 default owner: restored even when the run is stopped like Ctrl+C ($($cc.Trim()))"
# Ctrl+C-like stop DURING the first restore attempt (the setter itself is stopped), then the outer finally: still restored
$cc2File = Join-Path $work 'ctrlc-during-restore.ps1'
$cc2Lines = @(
    ". '$guardFilePath'",
    '$script:FakeOwner = "S-1-5-21-1-2-3-1001"; $script:Stops = 1',
    'function Get-VoidDefaultOwner { $script:FakeOwner }',
    'function Set-VoidDefaultOwner([string]$Sid) { if ($Sid -ne "S-1-5-32-544" -and $script:Stops -gt 0) { $script:Stops--; throw (New-Object System.Management.Automation.PipelineStoppedException) }; $script:FakeOwner = $Sid; $null }',
    '$owner = Enter-VoidAdminDefaultOwner -RetryDelayMs 0',
    'try { try { throw (New-Object System.Management.Automation.PipelineStoppedException) } finally { [void](Exit-VoidAdminDefaultOwner $owner) } } catch { } finally { [void](Exit-VoidAdminDefaultOwner $owner); [Console]::Out.WriteLine("RESULT owner=" + $script:FakeOwner + " restored=" + $owner.Restored + " attempts=" + $owner.RestoreAttempts) }')
$cc2Lines | Set-Content -LiteralPath $cc2File
$cc2 = & $Pwsh -NoProfile -File $cc2File 2>&1 | Out-String
T ($cc2 -match 'RESULT owner=S-1-5-21-1-2-3-1001 restored=True attempts=2') "H2 default owner, INTERRUPTION during the first restore attempt (stopped like Ctrl+C): the second attempt still restores, read back ($($cc2.Trim()))"
$tok = $script:VoidNativeSource.Substring($script:VoidNativeSource.IndexOf('public static class VoidTokenOwner'))
T ($tok -match 'OpenProcessToken\(GetCurrentProcess\(\), TOKEN_QUERY \| TOKEN_ADJUST_DEFAULT' -and $tok -match 'SetTokenInformation\(tok, TokenOwner, new IntPtr\[\] \{ sid \}' -and $tok -match 'string\.Equals\(now, sidText' -and $tok -notmatch 'Registry|nodefaultadminowner|LsaSet|SetSecurityInfo|SystemParametersInfo') 'H2 the native code changes only the current process token (TokenOwner via SetTokenInformation, read back); no registry, policy or machine setting'
# The fake Get-LocalUser is a COMPILED cmdlet named exactly like the real one (Microsoft.PowerShell.Commands.
# GetLocalUserCommand), so errors behave as in Windows PowerShell 5.1: written as non-terminating errors, turned into
# terminating ones only by -ErrorAction Stop / $ErrorActionPreference, and PowerShell itself builds the error id
# "<id>,Microsoft.PowerShell.Commands.GetLocalUserCommand". (A fake written as a function cannot: PowerShell appends the
# FUNCTION name to the id instead.) Its answers come from the script block $script:LocalUserHandler.
Add-Type -TypeDefinition @'
using System; using System.Collections; using System.Management.Automation;
namespace Microsoft.PowerShell.Commands {
    public class UserNotFoundException : Exception { public UserNotFoundException(string m) : base(m) {} }
    [Cmdlet(VerbsCommon.Get, "LocalUser")]
    public class GetLocalUserCommand : PSCmdlet {
        public static ScriptBlock Handler;
        [Parameter(Position = 0)] public string[] Name;
        [Parameter] public string[] SID;
        protected override void ProcessRecord() {
            if (Name != null) { foreach (string n in Name) Answer(Handler.Invoke("Name", n), n); return; }
            if (SID != null) { foreach (string s in SID) Answer(Handler.Invoke("SID", s), s); return; }
            Answer(Handler.Invoke("All", null), null);
        }
        void Answer(System.Collections.ObjectModel.Collection<PSObject> res, string target) {
            foreach (PSObject o in res) {
                Hashtable h = (o == null) ? null : o.BaseObject as Hashtable;
                if (h != null && h.ContainsKey("Error")) { Fail((string)h["Error"], target); continue; }
                WriteObject(o);
            }
        }
        void Fail(string kind, string target) {
            switch (kind) {
                case "NotFound": WriteError(new ErrorRecord(new UserNotFoundException("User " + target + " was not found."), "UserNotFound", ErrorCategory.ObjectNotFound, target)); break;
                case "Access": WriteError(new ErrorRecord(new UnauthorizedAccessException("Access is denied."), "AccessDenied", ErrorCategory.PermissionDenied, target)); break;
                case "Rpc": WriteError(new ErrorRecord(new System.Runtime.InteropServices.COMException("The RPC server is unavailable.", unchecked((int)0x800706BA)), "RpcServerUnavailable", ErrorCategory.ResourceUnavailable, target)); break;
                case "OtherType": WriteError(new ErrorRecord(new Exception("User " + target + " was not found."), "UserNotFound", ErrorCategory.ObjectNotFound, target)); break;
                case "OtherId": WriteError(new ErrorRecord(new UserNotFoundException("User " + target + " was not found."), "PrincipalNotFound", ErrorCategory.ObjectNotFound, target)); break;
                case "Module": ThrowTerminatingError(new ErrorRecord(new CommandNotFoundException("The term 'Get-LocalUser' is not recognized."), "CommandNotFoundException", ErrorCategory.ObjectNotFound, "Get-LocalUser")); break;
                default: throw new InvalidOperationException("unknown fake error " + kind);
            }
        }
    }
}
'@
Import-Module -Assembly ([Microsoft.PowerShell.Commands.GetLocalUserCommand].Assembly) -Force
$M = 'S-1-5-21-1004336348-1177238915-682003330'
function New-Sid([string]$v) { [pscustomobject]@{ Value = $v; AccountDomainSid = [pscustomobject]@{ Value = ($v -replace '-\d+$', '') } } }
function Reset-FakeWin {
    $script:Users = [ordered]@{ "$M-500" = 'Administrator'; "$M-504" = 'WDAGUtilityAccount'; "$M-1001" = 'gamer' }
    $script:Calls = New-Object System.Collections.Generic.List[string]
    $script:Descriptions = New-Object System.Collections.Generic.List[string]
    $script:Mode = @{}   # CollideAll, CreateThrows, CreateNoSid, RemoveFails, ThrowInB6, StillThere, VerifyFail, NameLookupFail, LookupModule, PlantLink
    $script:NextRid = 2001; $script:RemovedSids = @()
}
Reset-FakeWin
[Microsoft.PowerShell.Commands.GetLocalUserCommand]::Handler = {
    param($By, $V)
    if ($script:Mode.LookupModule) { return @{ Error = 'Module' } }
    if ($By -eq 'Name') {
        $script:Calls.Add("Get-LocalUser -Name $V")
        if ($script:Mode.NameLookupFail) { return @{ Error = $script:Mode.NameLookupFail } }
        if ($script:Mode.CollideAll -and $V -like 'voidtest*') { return [pscustomobject]@{ Name = $V; SID = (New-Sid "$M-1500") } }
        $hit = @($script:Users.Keys | Where-Object { $script:Users[$_] -eq $V })
        if ($hit.Count) { return [pscustomobject]@{ Name = $V; SID = (New-Sid $hit[0]) } }
        return @{ Error = 'NotFound' }
    }
    if ($By -eq 'SID') {
        # What Windows might answer instead of "not found" when the removal is checked
        if ($script:Mode.VerifyFail -and [string]$V -in $script:RemovedSids) { return @{ Error = $script:Mode.VerifyFail } }
        if ($script:Users.Contains([string]$V)) { return [pscustomobject]@{ Name = $script:Users[[string]$V]; SID = (New-Sid ([string]$V)) } }
        return @{ Error = 'NotFound' }
    }
    foreach ($k in $script:Users.Keys) { [pscustomobject]@{ Name = $script:Users[$k]; SID = (New-Sid $k); PrincipalSource = 'Local'; Enabled = $true } }
}
# New-LocalUser with the real cmdlet's documented limits: name 1-20 characters, description at most 48 characters.
# A longer value fails parameter validation BEFORE any account is made, exactly as on Windows.
function New-LocalUser {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateLength(1, 20)][string]$Name, [switch]$NoPassword, [switch]$Disabled, [ValidateLength(0, 48)][string]$Description)
    $script:Calls.Add("New-LocalUser $Name NoPassword=$NoPassword Disabled=$Disabled"); $script:Descriptions.Add($Description)
    if ($script:Mode.CreateThrows) { $script:Users["$M-1777"] = $Name; throw 'The account could not be created (simulated, after partly creating it)' }
    $sid = "$M-$($script:NextRid)"; $script:NextRid++
    $script:Users[$sid] = $Name
    if ($script:Mode.CreateNoSid) { return [pscustomobject]@{ Name = $Name } }
    return [pscustomobject]@{ Name = $Name; SID = (New-Sid $sid) }
}
function Remove-LocalUser {
    [CmdletBinding()] param($SID, $Name)
    if ($Name) { $script:Calls.Add("Remove-LocalUser -Name $Name"); throw 'removing by name is not allowed in this test' }
    $script:Calls.Add("Remove-LocalUser -SID $SID")
    if ($script:Mode.RemoveFails) { $PSCmdlet.WriteError((New-Object System.Management.Automation.ErrorRecord((New-Object System.UnauthorizedAccessException('Access is denied (simulated)')), 'AccessDenied', 'PermissionDenied', $SID))); return }
    if (-not $script:Users.Contains([string]$SID)) { $PSCmdlet.WriteError((New-Object System.Management.Automation.ErrorRecord((New-Object Microsoft.PowerShell.Commands.UserNotFoundException("User $SID was not found.")), 'UserNotFound', 'ObjectNotFound', $SID))); return }
    if ($script:Mode.StillThere) { return }   # Windows reports success but the account stays
    $script:Users.Remove([string]$SID); $script:RemovedSids += [string]$SID
}
function Get-CimInstance { param($ClassName, $Filter) if ($ClassName -eq 'Win32_UserAccount') { foreach ($k in $script:Users.Keys) { [pscustomobject]@{ SID = $k } } } }
function Get-LioProfileListState([string]$Sid) { if ($Sid -in @("$M-1001", "$M-504")) { 'Present' } else { 'Absent' } }
function Get-LioAclInfo([string]$Path) { @{ OwnerSid = 'S-1-5-32-544'; Protected = $true; Rules = @(); IsLink = $false } }
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) { @{ Output = @(); ExitCode = 0 } }
function Test-LioAdmin { $true }
function Invoke-VoidV1Validate([string]$V1, [string]$Pack, [string]$Path) {
    # PlantLink: while the run is going, a link to a folder OUTSIDE appears inside the temporary folder
    # ReplaceRoot: while the run is going, the temporary folder is renamed away and a look-alike is put in its place
    if ($script:Mode.ReplaceRoot -and -not $script:RootReplaced) { $hcB = [HarnessHash]::LStat($script:CurTmp); [IO.Directory]::Move($script:CurTmp, "$($script:CurTmp)-orig"); [void][IO.Directory]::CreateDirectory($script:CurTmp); [IO.File]::SetUnixFileMode($script:CurTmp, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute'); Set-Content -LiteralPath (Join-Path $script:CurTmp 'look-alike.txt') 'decoy'; Register-AfterSwap $script:CurTmp $hcB; $script:RootReplaced = $true }
    # OpenPerms: while the run is going, a file the engine wrote in LioTweaks is made writable by other accounts
    if ($script:Mode.OpenPerms -and -not $script:Opened) { $f = @(Get-ChildItem -LiteralPath (Join-Path $script:CurTmp 'LioTweaks') -File -Force | Select-Object -First 1)[0]; [IO.File]::SetUnixFileMode($f.FullName, [IO.UnixFileMode]0x1B6); $script:OpenedFile = $f.FullName; $script:Opened = $true }
    if ($script:Mode.PlantLink -and -not $script:Planted) { New-Item -ItemType SymbolicLink -Path (Join-Path $script:CurTmp 'LioTweaks/planted-link') -Target $script:Outside | Out-Null; $script:Planted = $true }
    @{ Exit = 0; Out = '{"file":"x","pack":"' + $Pack + '","state":"Ok"}' }
}
$realGetLioLocalUserState = ${function:Get-LioLocalUserState}
$sandboxId = [pscustomobject]@{ Name = 'SANDBOX-PC\WDAGUtilityAccount'; User = [pscustomobject]@{ Value = "$M-504" } }
$normalId = [pscustomobject]@{ Name = 'MYPC\gamer'; User = [pscustomobject]@{ Value = "$M-1001" } }

# ---- The compatibility report proxy (test-only) ----
# Write-VoidReport writes its two report files with Set-Content -LiteralPath. Inside Invoke-Run, Set-Content is replaced by
# a proxy generated from the real cmdlet's own metadata. A call made DIRECTLY by Write-VoidReport (its caller frame) is
# redirected; every other call passes straight through to the real cmdlet and is logged as passed-through. A redirected call:
#   1. records the path as intended BEFORE anything is created (L9: report-file, for paths outside the work folder);
#   2. creates the file exclusively (O_CREAT|O_EXCL|O_NOFOLLOW) relative to a parent reached without links. Anything already
#      at the path (file, link, folder) is refused unchanged and recorded as unexpected; Write-VoidReport then falls back;
#   3. runs the real Set-Content on /proc/self/fd/<descriptor>: the bytes go into the file just created, never through a name;
#   4. checks that the name still leads to that file (if not: unexpected), keeps a read-only descriptor of the SAME file
#      (held), and closes the write descriptor (also in the clean block, which needs PowerShell 7.3).
# The harness reads reports only through the held descriptors (Get-ReportText), never by name. LIMITATION: the caller is
# recognised by its command name, so H2 checks statically that exactly one function of that name exists and that its two
# Set-Content calls are the only ones the proxy can redirect.
$script:ProxyObs = New-Object System.Collections.Generic.List[object]
$script:HeldReports = New-Object System.Collections.Generic.List[object]
$script:ProxyTestHook = $null; $script:hcFd = -1
function Add-ProxyObs([string]$Kind, [string]$Path, [string]$Detail) {
    $script:ProxyObs.Add([pscustomobject]@{ Seq = $script:ProxyObs.Count + 1; Kind = $Kind; Path = $Path; Detail = $Detail })
    if ($Path -and $Kind -ne 'passed-through' -and $Kind -ne 'not-created' -and -not ($Path -eq $work -or $Path.StartsWith($work + '/'))) {
        if ($Kind -eq 'unexpected') { Add-HarnessObs $Path 'unexpected' 'unexpected' $Detail } else { Add-HarnessObs $Path 'report-file' $Kind $Detail }
    }
}
$hcRealSetContent = Get-Command -Name 'Microsoft.PowerShell.Management\Set-Content' -CommandType Cmdlet
$hcBody = [System.Management.Automation.ProxyCommand]::Create([System.Management.Automation.CommandMetadata]::new($hcRealSetContent))
$hcBegin = @'
    $hcCaller = (Get-PSCallStack)[1].Command
    if ($hcCaller -eq 'Write-VoidReport') {
        $hcTargets = @(if ($PSBoundParameters.ContainsKey('LiteralPath')) { $PSBoundParameters['LiteralPath'] } elseif ($PSBoundParameters.ContainsKey('Path')) { $PSBoundParameters['Path'] })
        if ($hcTargets.Count -ne 1) { throw 'report proxy: exactly one target path is expected' }
        $hcPath = [string]$hcTargets[0]
        Add-ProxyObs 'intended' $hcPath "redirected (caller $hcCaller); registered before anything is created"
        $hcProb = $null; $hcFdNew = [HarnessHash]::CreateExclusive($hcPath, $script:HcArch, [ref]$hcProb)
        if ($hcFdNew -lt 0) {
            $hcThere = [HarnessHash]::LStat($hcPath)
            if ($hcFdNew -eq -17) { Add-ProxyObs 'unexpected' $hcPath ("report path already existed; overwrite refused; found: " + $(if ($hcThere) { $hcThere.ToString() } else { 'unreadable' })) }
            else { Add-ProxyObs 'not-created' $hcPath $hcProb }
            throw "report path refused: $hcPath ($hcProb)"
        }
        $script:hcFd = $hcFdNew; $script:hcPath = $hcPath; $script:hcMeta = [HarnessHash]::StatFd($hcFdNew)
        Add-ProxyObs 'created-by-proxy' $hcPath $script:hcMeta.ToString()
        if ($script:ProxyTestHook) { & $script:ProxyTestHook $hcPath }
        [void]$PSBoundParameters.Remove('Path'); $PSBoundParameters['LiteralPath'] = "/proc/self/fd/$hcFdNew"
    }
    else { Add-ProxyObs 'passed-through' ((@($PSBoundParameters['LiteralPath']) + @($PSBoundParameters['Path']) | Where-Object { $_ }) -join ', ') "caller $hcCaller; not redirected" }
'@
$hcEnd = @'
        if ($script:hcFd -ge 0) {
            $hcAfter = [HarnessHash]::StatFd($script:hcFd); $hcName = [HarnessHash]::LStat($script:hcPath)
            $hcNameOk = ($null -ne $hcName -and [HarnessHash]::SameIdentity($hcName, $script:hcMeta))
            if (-not $hcNameOk) { Add-ProxyObs 'unexpected' $script:hcPath ("the name no longer leads to the file the proxy created; the report went into that file (now " + $hcAfter.ToString() + "), never through the name") }
            else { Add-ProxyObs 'written' $script:hcPath $hcAfter.ToString() }
            $hcRo = [HarnessHash]::ReopenReadOnly($script:hcFd)
            $script:HeldReports.Add([pscustomobject]@{ Path = $script:hcPath; Fd = $hcRo; Meta = $hcAfter; NameOk = $hcNameOk })
            [void][HarnessHash]::Close($script:hcFd); $script:hcFd = -1
        }
'@
$hcClean = @'
    if ($script:hcFd -ge 0) { [void][HarnessHash]::Close($script:hcFd); $script:hcFd = -1 }
'@
function Add-AfterAnchor([string]$Text, [string]$Anchor, [string]$Add) { $i = $Text.IndexOf($Anchor); if ($i -lt 0 -or $Text.IndexOf($Anchor, $i + 1) -ge 0) { throw "report proxy: anchor not found exactly once: $Anchor" }; return $Text.Substring(0, $i + $Anchor.Length) + "`n" + $Add + $Text.Substring($i + $Anchor.Length) }
$hcBody = Add-AfterAnchor $hcBody "begin`n{" $hcBegin
$hcBody = Add-AfterAnchor $hcBody '        $steppablePipeline.End()' $hcEnd
$hcBody = Add-AfterAnchor $hcBody "clean`n{" $hcClean
$script:VoidProxyText = "function Set-Content {`n$hcBody`n}"
# Report readers: through the descriptor the proxy kept for this run's file at that path - never through the name
function Get-HeldFor($Run, [string]$Path) { $hm = @($Run.Held | Where-Object { $_.Path -eq $Path }); if ($hm.Count) { return $hm[-1] } return $null }
function Get-ReportBytes($Run, [string]$Path) {
    $h = Get-HeldFor $Run $Path; if (-not $h -or $h.Fd -lt 0) { return $null }
    $hp = $null; return [HarnessHash]::ReadHeld($h.Fd, $h.Meta, 64MB, [ref]$hp)
}
function Get-ReportText($Run, [string]$Path) {
    $b = Get-ReportBytes $Run $Path; if ($null -eq $b) { return $null }
    try { return (New-Object System.Text.UTF8Encoding($false, $true)).GetString($b) } catch { return $null }
}
# Both returned reports have a held descriptor, the name still led to that file when it was written, and still does now
function Test-ReportsHeld($Run) {
    if (@($Run.Files).Count -ne 2) { return $false }
    foreach ($rf in $Run.Files) {
        $h = Get-HeldFor $Run $rf; $now = [HarnessHash]::LStat($rf)
        if (-not $h -or $h.Fd -lt 0 -or -not $h.NameOk -or -not $now -or -not [HarnessHash]::SameIdentity($now, $h.Meta) -or -not [HarnessHash]::SameBirth($now, $h.Meta)) { return $false }
    }
    return $true
}
function Close-HeldReports { foreach ($h in $script:HeldReports) { if ($h.Fd -ge 0) { [void][HarnessHash]::Close($h.Fd); $h.Fd = -1 } } }
function Invoke-Run([hashtable]$Mode = @{}, $Identity = $sandboxId, [string]$EnvUser = 'WDAGUtilityAccount', [switch]$NoTempUser, [switch]$ThrowawayMachine, [string]$Answer = 'SANDBOX', [string]$OutDir, [switch]$LioRootOutside, [string]$Tmp, [string]$ComputerName = 'SANDBOX-PC', [string]$MachineSid = $M, [switch]$NoIdentity) {
    . ([scriptblock]::Create($script:VoidProxyText))   # the report proxy: in effect in this call and everything it calls, nowhere else
    $heldStart = $script:HeldReports.Count; $obsStart = $script:ProxyObs.Count
    Reset-FakeWin; $script:Mode = $Mode; $script:Planted = $false; $script:RootReplaced = $false; $script:Opened = $false
    $made = $null
    if ($Tmp) { $t = $Tmp } else { $made = New-VoidTempFolder; if (-not $made.Ok) { throw "test setup: $($made.Problem)" }; $t = $made.Path }
    $tid = if ($NoIdentity -or -not $made) { '' } else { $made.Identity }
    $script:CurTmp = $t
    $script:LioRoot = if ($LioRootOutside) { Join-Path $work 'elsewhere/LioTweaks' } else { Join-Path $t 'LioTweaks' }
    $script:BackupFile = Join-Path $script:LioRoot 'backup.json'
    if (-not $OutDir) { $OutDir = Join-Path $work ("out-" + [guid]::NewGuid()); New-Item -ItemType Directory $OutDir | Out-Null }
    if ($Mode.CleanupThrows) { Set-Item function:Get-LioLocalUserState { param($Sid) if ($Sid -like "$M-20*") { throw (New-Object System.InvalidOperationException('simulated crash inside cleanup')) }; & $realGetLioLocalUserState $Sid } }
    elseif ($Mode.ThrowInB6) { Set-Item function:Get-LioLocalUserState { param($Sid) if ($Sid -like "$M-20*" -and $script:Users.Contains([string]$Sid)) { throw 'simulated crash in B6' }; & $realGetLioLocalUserState $Sid } }
    else { Set-Item function:Get-LioLocalUserState $realGetLioLocalUserState }
    $asked = @{ N = 0; Want = @() }
    $files = Invoke-VoidCompat -Repo (Join-Path $here '../..') -Tmp $t -TmpIdentity $tid -OutDir $OutDir -NoTempUser:$NoTempUser -ThrowawayMachine:$ThrowawayMachine -Identity $Identity -EnvUserName $EnvUser -ComputerName $ComputerName -MachineSid $MachineSid -Ask { param($want) $asked.N++; $asked.Want += $want; $Answer }
    Set-Item function:Get-LioLocalUserState $realGetLioLocalUserState
    foreach ($rf in @($files)) { $script:RunFiles.Add([string]$rf) }
    $res = $script:VoidCompatResults.ToArray()
    return @{ Files = @($files); Results = $res; Tmp = $t; Calls = @($script:Calls); Users = $script:Users; Asked = $asked.N; Want = $asked.Want; Descriptions = @($script:Descriptions)
              Held = @($script:HeldReports | Select-Object -Skip $heldStart); ProxyObs = @($script:ProxyObs | Select-Object -Skip $obsStart)
              Line = { param($pat) @($res | Where-Object { $_.Check -match $pat }) } }
}
function Get-R($run, $pat) { return ,@($run.Results | Where-Object { $_.Check -match $pat }) }   # always a list (one result would otherwise unroll into the dictionary itself)

# Remove-VoidTree on a folder made by New-VoidTempFolder, giving its identity as read now (on Linux this only inspects)
function Remove-TestTree([string]$P, [scriptblock]$TestHook) { $id = Get-VoidPathIdentity $P; return (Remove-VoidTree $P -ExpectedIdentity $id -TestHook $TestHook) }
# Linux cleanup never deletes: Ok is false and the FIRST problem names the folder and gives the reason
$script:NoDeleteReason = 'deletion is intentionally disabled on Linux'
function Test-NotDeleted($Result, [string]$Root) {
    $pl = @($Result.Problems)
    return (-not $Result.Ok -and $pl.Count -ge 1 -and ([string]$pl[0]).StartsWith("$Root was not deleted: $script:NoDeleteReason") -and ([string]$pl[0]).EndsWith('; it is left in place'))
}
# The compatibility run on Linux: exactly one CLEANUP temporary folder result, a failure giving the reason; the folder is still there
function Test-LeftAndReported($Run) {
    $cfl = @($Run.Results | Where-Object { $_.Check -eq 'CLEANUP temporary folder' })
    return ($cfl.Count -eq 1 -and $cfl[0].Ok -eq $false -and $cfl[0].Detail -like "* not fully removed: * was not deleted: $script:NoDeleteReason*" -and [IO.Directory]::Exists($Run.Tmp))
}
# ---- Tree baselines. Links are never followed; the tree's content is never changed. ----
# CALL ORDER of New-TreeBaseline (each step may only disturb what later steps re-set):
#   1. Content: a GNU find -P listing of every root (device, inode, type, size, modify and change time, path; NUL-separated,
#      strict UTF-8, every field validated) and the SHA-256 of every regular file through HarnessHash: the folders above it
#      walked with O_PATH|O_NOFOLLOW and checked against the listing and the anchors, the file pinned with O_PATH and
#      type-checked, then read through /proc/self/fd/<pin> with O_NOATIME; its ancestors read before and after.
#      Listing a folder may change its access time, so this is done FIRST.
#   2. Sentinel access times: touch -c -h -a -d @978307200 on every listed entry. This WRITES each entry's access time
#      (and so its change time) - the harness's own test fixtures only. It lists and reads nothing.
#   3. Metadata: statx of every entry (type, inode, links, mode, owner, size, access, modify, change and birth times), read
#      twice: it must be identical, and every access time must be the sentinel. The stored listing values and per-file
#      identities are then taken from this read; only access and change times may differ from step 1 (touch sets them).
# Get-TreeChanges reads the metadata of the SAME entries FIRST (no reads), then the content: listing L1, and for each file
# (in ordinal order of the full path) its ancestors (against the baseline), its pinned hash (against L1, the anchors and
# the baseline identity incl. birth time) and its ancestors again (incl. change time), then listing L2, then the metadata
# of the same entries AGAIN, which must equal the baseline's (access times included). L1 and L2 come from the descriptor
# lister (O_NOATIME), never from find, so no step changes an access time. Any difference is a problem; Ok only with none
# (fail closed). A baseline is used once; take a new one before the next call that is checked.
# LIMITATION: an object moved out of the listed roots shows as missing, not as moved (nothing outside is searched).
# Maps keyed by path use ordinal (exact, case-sensitive) keys and are kept in the UTF-8 byte order of the full path
# (HarnessHash+Utf8Order, the same order the descriptor lister uses for names), so every loop over them runs in the same
# order on every file system, whatever order its folders return their entries in.
function New-OrdinalMap { return New-Object System.Collections.Specialized.OrderedDictionary ([StringComparer]::Ordinal) }
function ConvertTo-OrdinalMap($Raw) {
    $keys = [string[]]@($Raw.Keys); [Array]::Sort($keys, [HarnessHash+Utf8Order]::Instance)
    $m = New-OrdinalMap; foreach ($k in $keys) { $m[$k] = $Raw[$k] }; return $m
}
function Get-SortedKeys($Map) { $keys = [string[]]@($Map.Keys); [Array]::Sort($keys, [HarnessHash+Utf8Order]::Instance); return , $keys }
# GNU find listing: used only by the baseline, BEFORE the sentinel access times are set (find's folder reads change folder
# access times; the touch step afterwards resets them), and cross-checked against the descriptor lister below.
function Get-TreeListing([string[]]$Roots, $Problems) {
    $raw = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($rt in $Roots) {
        if (-not $rt.StartsWith('/')) { throw "test setup: the listing root '$rt' is not an absolute path" }
        $res = Invoke-Tool $script:FindExe @('-P', $rt, '-printf', '%D|%i|%y|%s|%T@|%C@|%p\0')
        if ($res.ExitCode -ne 0 -or -not $res.Utf8Ok) { $Problems.Add("listing of $rt failed (exit $($res.ExitCode)$(if (-not $res.Utf8Ok) { ', not valid UTF-8' }); $($res.Err.Trim()))"); continue }
        foreach ($rec in $res.Out.Split([char]0)) {
            if (-not $rec) { continue }
            $f = $rec.Split('|', 7)
            if ($f.Count -ne 7 -or $f[0] -notmatch '^\d+$' -or $f[1] -notmatch '^\d+$' -or $f[2] -notmatch '^[fdlcbps]$' -or $f[3] -notmatch '^\d+$' -or $f[4] -notmatch '^\d+\.\d+$' -or $f[5] -notmatch '^\d+\.\d+$' -or -not $f[6].StartsWith('/')) { $Problems.Add("unparsable listing record under ${rt}: $rec"); continue }
            $l = New-Object HarnessHash+Listed; $l.Dev = [uint64]$f[0]; $l.Ino = [uint64]$f[1]; $l.Size = [uint64]$f[3]
            $null = $f[4] -match '^(\d+)\.(\d+)$'; $l.MSec = [int64]$Matches[1]; $l.MNsec = [uint32]$Matches[2].PadRight(9, '0').Substring(0, 9)
            $null = $f[5] -match '^(\d+)\.(\d+)$'; $l.CSec = [int64]$Matches[1]; $l.CNsec = [uint32]$Matches[2].PadRight(9, '0').Substring(0, 9)
            $raw[$f[6]] = [pscustomobject]@{ Type = $f[2]; Listed = $l; Root = $rt }
        }
    }
    return ConvertTo-OrdinalMap $raw
}
# Descriptor lister (HarnessHash.ListTree): the root reached with O_PATH|O_DIRECTORY|O_NOFOLLOW parents (anchors checked),
# every folder opened relative to its parent with O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_NOATIME and read with getdents64,
# every entry read with statx relative to its folder. It changes no access time, so every verification listing uses it.
function Get-TreeListingSafe([string[]]$Roots, $Problems, $Anchors) {
    $raw = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($rt in $Roots) {
        $tl = [HarnessHash]::ListTree($rt, $Anchors)
        foreach ($x in $tl.Problems) { $Problems.Add("listing of ${rt}: $x") }
        if ($tl.Entries.Count -and $Anchors -and $Anchors.ContainsKey($rt) -and -not ([HarnessHash]::SameIdentity($tl.Entries[0].Meta, $Anchors[$rt]) -and [HarnessHash]::SameBirth($tl.Entries[0].Meta, $Anchors[$rt]))) { $Problems.Add("listing of ${rt}: the root is not the folder recorded at start") }
        foreach ($e in $tl.Entries) {
            if ([string]$e.Type -eq '?') { $Problems.Add("listing of ${rt}: $($e.Path) has an unknown type"); continue }
            $raw[$e.Path] = [pscustomobject]@{ Type = [string]$e.Type; Listed = [HarnessHash]::ListedFrom($e.Meta); Root = $rt }
        }
    }
    return ConvertTo-OrdinalMap $raw
}
function Get-ListedDirs($Map) { $d = New-Object 'System.Collections.Generic.Dictionary[string,HarnessHash+Listed]'; foreach ($k in $Map.Keys) { if ($Map[$k].Type -eq 'd') { $d[$k] = $Map[$k].Listed } }; return $d }
# Ancestors of $Path from $Top down to its parent, each read with statx (never followed)
function Get-Ancestors([string]$Path, [string]$Top) {
    $res = New-OrdinalMap; $p = [IO.Path]::GetDirectoryName($Path); $chain = @()
    while ($p -and $p.Length -ge $Top.Length) { $chain = , $p + $chain; if ($p -eq $Top) { break }; $p = [IO.Path]::GetDirectoryName($p) }
    foreach ($a in $chain) { $res[$a] = [HarnessHash]::LStat($a) }
    return $res
}
function Compare-Ancestors($Before, $After, [string]$Label, [switch]$WithCtime) {
    $pr = @()
    foreach ($a in $Before.Keys) {
        $b = $Before[$a]; $c = $After[$a]
        if ($null -eq $b -or $null -eq $c) { $pr += "$Label ancestor $a could not be read"; continue }
        if (-not ([HarnessHash]::SameIdentity($b, $c) -and [HarnessHash]::SameBirth($b, $c))) { $pr += "$Label ancestor $a was REPLACED (was ino $($b.Ino) born $($b.BirthText()), now ino $($c.Ino) type 0x$($c.Type.ToString('x')) born $($c.BirthText()))"; continue }
        if ($WithCtime -and ($b.CSec -ne $c.CSec -or $b.CNsec -ne $c.CNsec)) { $pr += "$Label ancestor $a changed (ctime $($b.CSec).$($b.CNsec.ToString('D9')) -> $($c.CSec).$($c.CNsec.ToString('D9')))" }
    }
    return $pr
}
function Compare-Listing($Base, $Now, [string]$Label) {
    $pr = @()
    foreach ($k in $Base.Keys) {
        if (-not $Now.Contains($k)) { $pr += "$Label $k is missing"; continue }
        $b = $Base[$k]; $n = $Now[$k]
        if ($b.Type -ne $n.Type -or $b.Listed.Dev -ne $n.Listed.Dev -or $b.Listed.Ino -ne $n.Listed.Ino) { $pr += "$Label $k is a different object (was $($b.Type) ino $($b.Listed.Ino), now $($n.Type) ino $($n.Listed.Ino))"; continue }
        if ($b.Type -eq 'f' -and ($b.Listed.Size -ne $n.Listed.Size -or $b.Listed.MSec -ne $n.Listed.MSec -or $b.Listed.MNsec -ne $n.Listed.MNsec -or $b.Listed.CSec -ne $n.Listed.CSec -or $b.Listed.CNsec -ne $n.Listed.CNsec)) { $pr += "$Label $k metadata changed" }
    }
    foreach ($k in $Now.Keys) { if (-not $Base.Contains($k)) { $pr += "$Label $k is new ($($Now[$k].Type))" } }
    return $pr
}
# statx of every path: one text line per entry (for comparison) and the identities themselves
function Get-TreeMeta([string[]]$Paths) {
    $obj = New-OrdinalMap; $lines = foreach ($p in $Paths) {
        $m = [HarnessHash]::LStat($p); $obj[$p] = $m
        if (-not $m) { "$p|stat-failed errno $([HarnessHash]::LastErrno)" }
        else { "$p|type 0x$($m.Type.ToString('x'))|ino $($m.Ino)|links $($m.Nlink)|mode $([Convert]::ToString([int]$m.Mode, 8))|uid $($m.Uid)|size $($m.Size)|atime $($m.ASec).$($m.ANsec.ToString('D9'))|mtime $($m.MSec).$($m.MNsec.ToString('D9'))|ctime $($m.CSec).$($m.CNsec.ToString('D9'))|btime $($m.BirthText())" }
    }
    return [pscustomobject]@{ Text = (@($lines) -join "`n"); Obj = $obj }
}
function New-TreeBaseline([string[]]$Roots, [string]$Top, $Anchors) {
    $pr = New-Object System.Collections.Generic.List[string]
    if (-not $Anchors) {
        $Anchors = New-Object 'System.Collections.Generic.Dictionary[string,HarnessHash+Meta]'
        foreach ($rt in $Roots) { $am = [HarnessHash]::LStat($rt); if ($am) { $Anchors[$rt] = $am } else { $pr.Add("baseline: $rt could not be read (errno $([HarnessHash]::LastErrno))") } }
    }
    # 1. content (lists and reads): GNU find and the descriptor lister must agree; the descriptor listing is kept
    $fmap = Get-TreeListing $Roots $pr; $map = Get-TreeListingSafe $Roots $pr $Anchors
    foreach ($x in (Compare-Listing $fmap $map 'baseline: the descriptor lister and GNU find disagree:')) { $pr.Add($x) }
    $dirs = Get-ListedDirs $map; $files = New-OrdinalMap
    foreach ($k in (Get-SortedKeys $map)) {
        if ($map[$k].Type -ne 'f') { continue }
        $tp = if ($Top) { $Top } else { $map[$k].Root }
        $a0 = Get-Ancestors $k $tp
        $h = [HarnessHash]::Sha256NoFollow($k, $script:HcArch, $map[$k].Listed, $dirs, $Anchors, $null)
        $a1 = Get-Ancestors $k $tp
        foreach ($x in (Compare-Ancestors $a0 $a1 "baseline: ${k}:" -WithCtime)) { $pr.Add($x) }
        if (-not $h.Ok) { $pr.Add("baseline: $k $($h.Problem)") } else { $files[$k] = [pscustomobject]@{ Hash = $h.Hash; Meta = $h.Before; Ancestors = $a0; Top = $tp } }
    }
    # 2. sentinel access times (writes access times only)
    $paths = Get-SortedKeys $map
    if ($paths.Count) { $tc = Invoke-Tool '/usr/bin/touch' (@('-c', '-h', '-a', '-d', '@978307200', '--') + $paths); if ($tc.ExitCode -ne 0) { $pr.Add("baseline: touch failed: $($tc.Err.Trim())") } }
    # 3. metadata, twice (no reads)
    $meta = Get-TreeMeta $paths; $meta2 = Get-TreeMeta $paths
    $sentinel = @($paths | Where-Object { $m = $meta.Obj[$_]; -not $m -or $m.ASec -ne 978307200 -or $m.ANsec -ne 0 }).Count -eq 0
    foreach ($k in $paths) {
        $m = $meta.Obj[$k]; if (-not $m) { continue }
        $l = $map[$k].Listed
        if ($m.Dev -ne $l.Dev -or $m.Ino -ne $l.Ino -or $m.Size -ne $l.Size -or $m.MSec -ne $l.MSec -or $m.MNsec -ne $l.MNsec) { $pr.Add("baseline: $k changed between the content and metadata steps") }
        if ($files.Contains($k) -and -not ([HarnessHash]::SameIdentity($m, $files[$k].Meta) -and [HarnessHash]::SameBirth($m, $files[$k].Meta) -and $m.Size -eq $files[$k].Meta.Size)) { $pr.Add("baseline: $k is not the file that was hashed") }
        $map[$k].Listed = [HarnessHash]::ListedFrom($m)
        if ($files.Contains($k)) { $files[$k].Meta = $m }
    }
    $stable = ($paths.Count -gt 0 -and $meta.Text -ceq $meta2.Text -and $sentinel)
    return [pscustomobject]@{ Roots = $Roots; Top = $Top; Anchors = $Anchors; Listing = $map; Files = $files; Paths = $paths; Meta = $meta.Text; MetaStable = $stable; Problems = @($pr); Ok = ($stable -and $pr.Count -eq 0) }
}
function Get-TreeChanges($B) {
    $pr = New-Object System.Collections.Generic.List[string]; $hashes = New-OrdinalMap
    foreach ($x in @($B.Problems)) { $pr.Add("the baseline itself had a problem: $x") }
    if (-not $B.MetaStable) { $pr.Add('the baseline metadata was not stable or not all at the sentinel access time') }
    # metadata of the same entries FIRST (no reads)
    $m = Get-TreeMeta $B.Paths
    if ($m.Text -cne $B.Meta) {
        $was = @($B.Meta -split "`n"); $now = @($m.Text -split "`n")
        for ($i = 0; $i -lt [math]::Max($was.Count, $now.Count); $i++) { if ($was[$i] -cne $now[$i]) { $pr.Add("metadata changed: was '$($was[$i])', now '$($now[$i])'") } }
    }
    # then the content, read only in ways that change no access time: the descriptor lister (O_NOATIME), statx, and the
    # pinned hash (O_PATH walk, O_NOATIME reopen); files in ordinal order of their full paths
    $l1 = Get-TreeListingSafe $B.Roots $pr $B.Anchors; foreach ($x in (Compare-Listing $B.Listing $l1 'before content:')) { $pr.Add($x) }
    $dirs = Get-ListedDirs $l1
    foreach ($k in (Get-SortedKeys $B.Files)) {
        $bf = $B.Files[$k]
        $a0 = Get-Ancestors $k $bf.Top; foreach ($x in (Compare-Ancestors $bf.Ancestors $a0 "${k}: before hash:")) { $pr.Add($x) }
        if (-not $l1.Contains($k) -or $l1[$k].Type -ne 'f') { $pr.Add("${k}: not hashed (not a regular file in the listing)"); continue }
        $r = [HarnessHash]::Sha256NoFollow($k, $script:HcArch, $l1[$k].Listed, $dirs, $B.Anchors, $bf.Meta)
        $a1 = Get-Ancestors $k $bf.Top; foreach ($x in (Compare-Ancestors $a0 $a1 "${k}: after hash:" -WithCtime)) { $pr.Add($x) }
        $hashes[$k] = [pscustomobject]@{ Ok = $r.Ok; Hash = $r.Hash; Problem = $r.Problem; SameAsBaseline = ($r.Ok -and $r.Hash -eq $bf.Hash) }
        if (-not $r.Ok) { $pr.Add("${k}: hash refused: $($r.Problem)") } elseif ($r.Hash -ne $bf.Hash) { $pr.Add("${k}: content differs from the baseline") }
    }
    $l2 = Get-TreeListingSafe $B.Roots $pr $B.Anchors; foreach ($x in (Compare-Listing $B.Listing $l2 'after content:')) { $pr.Add($x) }
    # FINAL metadata of the same entries, after the last listing and the last hash: everything above must have left all of
    # it as the baseline recorded it, access times included (the sentinel)
    $mEnd = Get-TreeMeta $B.Paths
    if ($mEnd.Text -cne $B.Meta) {
        $was = @($B.Meta -split "`n"); $now = @($mEnd.Text -split "`n")
        for ($i = 0; $i -lt [math]::Max($was.Count, $now.Count); $i++) { if ($was[$i] -cne $now[$i]) { $pr.Add("final metadata changed: was '$($was[$i])', now '$($now[$i])'") } }
    }
    # exactly one outcome per path, most specific first; identities come from the listings, never from names
    $byIno = @{}; foreach ($k in $B.Listing.Keys) { $byIno["$($B.Listing[$k].Listed.Dev):$($B.Listing[$k].Listed.Ino)"] = $k }
    $outcomes = New-OrdinalMap
    foreach ($k in (Get-SortedKeys $B.Listing)) {
        $b0 = $B.Listing[$k]
        if (-not $l2.Contains($k)) { $outcomes[$k] = 'missing'; continue }
        $n = $l2[$k]
        if ($n.Type -ne $b0.Type -or $n.Listed.Dev -ne $b0.Listed.Dev -or $n.Listed.Ino -ne $b0.Listed.Ino) { $outcomes[$k] = "substituted (was $($b0.Type) ino $($b0.Listed.Ino), now $($n.Type) ino $($n.Listed.Ino))"; continue }
        $mine = @($pr | Where-Object { $_.StartsWith("${k}: ") -or $_ -match (': ' + [regex]::Escape($k) + ' ') -or $_ -match ('ancestor ' + [regex]::Escape($k) + ' ') -or $_.StartsWith("metadata changed: was '$k|") -or $_.StartsWith("final metadata changed: was '$k|") })
        $outcomes[$k] = if ($mine.Count) { 'changed in place: ' + ($mine[0] -replace '^.*?(after hash|before hash|after content|before content|hash refused): ', '') } else { 'unchanged' }
    }
    foreach ($k in (Get-SortedKeys $l2)) {
        if ($B.Listing.Contains($k)) { continue }
        $id = "$($l2[$k].Listed.Dev):$($l2[$k].Listed.Ino)"
        $outcomes[$k] = if ($byIno.ContainsKey($id) -and $byIno[$id] -ne $k) { "moved-original (the object listed at baseline as $($byIno[$id]))" } else { "unexpected ($($l2[$k].Type))" }
    }
    return [pscustomobject]@{ Ok = ($pr.Count -eq 0); Problems = @($pr); Hashes = $hashes; Outcomes = $outcomes }
}
# Nothing changed since the baseline (a plain true/false for the callers below)
function Test-TreeUnchanged($B) { return [bool](Get-TreeChanges $B).Ok }
# Every Linux cleanup result of the native helper has three parts: FIRST the "was not deleted" notice (the intended
# behaviour, NOT a failure), then one line per inspection failure (the top folder's included), then LAST the summary.
# The summary's failed count must equal the lines in between: the notice is never counted, every failure is.
function Get-InspectSummary($Result) {
    $pl = @($Result.Problems); if ($pl.Count -lt 2) { return $null }
    $sm = [regex]::Match([string]$pl[-1], '^(.+): left in place; (inspected read-only|not inspected|inspection stopped early); (\d+) folder\(s\) and (\d+) file\(s\) passed the checks; (\d+) item\(s\) failed a check or could not be inspected, each reported separately \(the "was not deleted" line is intended Linux behaviour, not a failure, and is not counted\)$')
    if (-not $sm.Success) { return $null }
    return @{ Root = $sm.Groups[1].Value; State = $sm.Groups[2].Value; Folders = [int]$sm.Groups[3].Value; Files = [int]$sm.Groups[4].Value; Failed = [int]$sm.Groups[5].Value }
}
function Test-SummaryAgrees($Result, [int]$Folders = -1, [int]$Files = -1, [string]$State = '') {
    $su = Get-InspectSummary $Result; if (-not $su) { return $false }
    $pl = @($Result.Problems)
    $notices = @($pl | Where-Object { ([string]$_).Contains($script:NoDeleteReason) })
    return (([string]$pl[0]).StartsWith("$($su.Root) was not deleted: $script:NoDeleteReason") -and $notices.Count -eq 1 -and $su.Failed -eq $pl.Count - 2 -and ($Folders -lt 0 -or $su.Folders -eq $Folders) -and ($Files -lt 0 -or $su.Files -eq $Files) -and (-not $State -or $su.State -eq $State))
}
# One file's identity and content without its link count or change time (for files the tests themselves give extra hard
# links): statx, and the SHA-256 through HarnessHash (pinned, never followed, O_NOATIME)
function Get-FileFacts([string]$F) {
    $m = [HarnessHash]::LStat($F); if (-not $m) { return "unreadable $F (errno $([HarnessHash]::LastErrno))" }
    $h = [HarnessHash]::Sha256NoFollow($F, $script:HcArch, [HarnessHash]::ListedFrom($m), $null, $null, $null)
    return "$($m.Ino)|$([Convert]::ToString([int]$m.Mode, 8))|$($m.Uid)|$($m.Size)|$($m.MSec).$($m.MNsec.ToString('D9'))|$(if ($h.Ok) { $h.Hash } else { 'unreadable: ' + $h.Problem })"
}
# Sandbox evidence: the token, THIS computer's name and THIS machine's SID decide; USERNAME alone never does
function Get-Ev($Id, [string]$Cn = 'SANDBOX-PC', $Ms = $M) { try { return (Get-VoidSandboxEvidence $Id 'WDAGUtilityAccount' -ComputerName $Cn -MachineSid $Ms) } catch { return @{ IsSandbox = 'ERROR ' + $_.Exception.Message } } }
function New-Id([string]$n, [string]$s) { [pscustomobject]@{ Name = $n; User = [pscustomobject]@{ Value = $s } } }
T ((Get-Ev $sandboxId).IsSandbox -eq $true) 'H2 Sandbox: <this computer>\WDAGUtilityAccount with <this machine SID>-504 is Sandbox'
foreach ($c in @(
        @{ D = 'a normal account'; Id = $normalId },
        @{ D = 'the WDAGUtilityAccount name with another RID'; Id = (New-Id 'SANDBOX-PC\WDAGUtilityAccount' "$M-1001") },
        @{ D = 'RID 504 with another name'; Id = (New-Id 'SANDBOX-PC\gamer' "$M-504") },
        @{ D = 'the right account on ANOTHER computer name'; Id = $sandboxId; Cn = 'OTHER-PC' },
        @{ D = 'a DOMAIN\WDAGUtilityAccount'; Id = (New-Id 'CORP\WDAGUtilityAccount' "$M-504") },
        @{ D = 'RID 504 from another machine or domain SID'; Id = (New-Id 'SANDBOX-PC\WDAGUtilityAccount' 'S-1-5-21-1111111111-2222222222-3333333333-504') },
        @{ D = 'the machine SID could not be looked up'; Id = $sandboxId; Ms = '' },
        @{ D = 'no computer name'; Id = $sandboxId; Cn = '' },
        @{ D = 'a computer name containing a backslash'; Id = (New-Id 'A\B\WDAGUtilityAccount' "$M-504"); Cn = 'A\B' })) {
    $cn = if ($c.ContainsKey('Cn')) { $c.Cn } else { 'SANDBOX-PC' }; $ms = if ($c.ContainsKey('Ms')) { $c.Ms } else { $M }
    T ((Get-Ev $c.Id $cn $ms).IsSandbox -eq $false) "H2 not Sandbox: $($c.D)"
}
# The machine SID comes from the local RID-500 account (real lookup through the fake Get-LocalUser)
Reset-FakeWin
T ((Get-VoidLocalMachineSid) -eq $M) 'H2 Get-VoidLocalMachineSid reads the machine SID from the local RID-500 account'
$lk = try { Get-VoidSandboxEvidence $sandboxId 'x' -ComputerName 'SANDBOX-PC' } catch { @{ IsSandbox = $_.Exception.Message } }
T ($lk.IsSandbox -eq $true -and $lk.MachineSid -eq $M) 'H2 without -MachineSid the evidence looks the machine SID up itself'
$script:Users["S-1-5-21-9-9-9-1001"] = 'stray'
T ($null -eq (Get-VoidLocalMachineSid)) 'H2 a local account from another domain: no machine SID (never Sandbox)'
Reset-FakeWin; $script:Users.Remove("$M-500")
T ($null -eq (Get-VoidLocalMachineSid)) 'H2 no RID-500 account: no machine SID'
Reset-FakeWin; $script:Mode = @{ LookupModule = $true }
T ($null -eq (Get-VoidLocalMachineSid)) 'H2 Get-LocalUser unavailable: no machine SID'
Reset-FakeWin

# 1. Normal Sandbox run: disabled account, removed once by its SID; report written; temporary folder left in place and
#    reported (Linux never deletes); save checks pass
$r = Invoke-Run
T (@($r.Calls | Where-Object { $_ -match '^New-LocalUser voidtest\d+ NoPassword=True Disabled=True$' }).Count -eq 1) "H2 normal run: exactly one account created, with -Disabled ($(@($r.Calls | Where-Object { $_ -like 'New-*' }) -join '; '))"
$created = @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' })
T (@($r.Calls | Where-Object { $_ -like 'Remove-LocalUser*' }).Count -eq 1 -and @($r.Calls | Where-Object { $_ -match "^Remove-LocalUser -SID $M-2001$" }).Count -eq 1) "H2 normal run: removed exactly once, by the SID it was created with ($(@($r.Calls | Where-Object { $_ -like 'Remove-*' }) -join '; '))"
T (@($r.Users.Values) -contains 'gamer' -and @($r.Users.Values | Where-Object { $_ -like 'voidtest*' }).Count -eq 0) 'H2 normal run: the other accounts are still there, no temporary account left'
T ((Get-R $r '^B8 the same user').Count -and (Get-R $r '^B8 the same user')[0].Ok -and (Get-R $r '^B9').Count -and (Get-R $r '^B9')[0].Ok) 'H2 normal run: B8/B9 (removed -> Absent -> Deleted) pass'
T ((Test-ReportsHeld $r) -and (Test-LeftAndReported $r) -and (Get-ReportText $r $r.Files[1]) -match 'FAIL  CLEANUP temporary folder  .*deletion is intentionally disabled on Linux') "H2 normal run: JSON and text report written; the temporary folder is left in place and the report's CLEANUP line says deletion is intentionally disabled on Linux ($((Get-R $r '^CLEANUP temporary folder')[0].Detail))"
foreach ($c in 'D1 ', 'D2 ', 'D3 ', 'D4 ', 'D5 ', 'C5 .*\(1 owner', 'C5 .*\(2 owner') { $x = Get-R $r "^$c"; T ($x.Count -and @($x | Where-Object { -not $_.Ok }).Count -eq 0) "H2 normal run: $($c.Trim()) passes on the real engine ($(@($x | ForEach-Object { $_.Detail }) -join ' | '))" }
T ((Get-R $r '^D6').Count -and $null -eq (Get-R $r '^D6')[0].Ok) 'H2 normal run: D6 (Windows file locking) reported as skipped outside Windows'
# A3 resolves the built-in Administrator by name with .NET NTAccount.Translate. PowerShell on Linux has no implementation of
# it (PlatformNotSupportedException), the helper's catch {} leaves the value empty, and the fake Windows commands cannot
# replace a .NET method - so here A3 can only FAIL with an empty detail. Exactly that case is accepted and A3 is reported as
# NOT TESTED; any other A3 result, or A1/A2 failing, is a harness FAIL.
$a3Platform = $false
try { [void](New-Object System.Security.Principal.NTAccount('SANDBOX-PC\Administrator')).Translate([Security.Principal.SecurityIdentifier]) }
catch { $a3Platform = ($_.Exception.InnerException -is [System.PlatformNotSupportedException]) }
$rA1 = Get-R $r '^A1 '; $rA2 = Get-R $r '^A2 '; $rA3 = Get-R $r '^A3 '
T ($a3Platform -and $rA1.Count -eq 1 -and $rA1[0].Ok -and $rA2.Count -eq 1 -and $rA2[0].Ok -and $rA3.Count -eq 1 -and $rA3[0].Ok -eq $false -and [string]::IsNullOrEmpty($rA3[0].Detail)) "H2 normal run: A1 and A2 pass; A3 fails only because NTAccount.Translate is not supported on this platform (platform check: $a3Platform; A3 detail '$(if ($rA3.Count) { $rA3[0].Detail })')"
$out.Add('NOT TESTED  A3 (machine SID by resolving the built-in Administrator by name): needs real Windows; on Linux it cannot run')

# 2. Name collision: nothing created, nothing removed
$r = Invoke-Run @{ CollideAll = $true }
T (-not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' -or $_ -like 'Remove-LocalUser*' }).Count) "H2 name collision: no account created and none removed ($($r.Calls -join '; '))"
T ((Get-R $r '^B6 temporary account created').Count -and -not (Get-R $r '^B6 temporary account created')[0].Ok -and (Get-R $r '^B6 temporary account created')[0].Detail -match 'already exists') 'H2 name collision: reported as a failure, the existing account untouched'
# 3. Creation throws (even after partly creating an account): nothing removed
$r = Invoke-Run @{ CreateThrows = $true }
T (-not @($r.Calls | Where-Object { $_ -like 'Remove-LocalUser*' }).Count -and @($r.Users.Values) -contains (@($r.Users.Values | Where-Object { $_ -like 'voidtest*' })[0])) 'H2 failed creation: nothing is removed (a half-created account is left for a person to check)'
T ((Get-R $r '^CLEANUP temporary account').Count -and (Get-R $r '^CLEANUP temporary account')[0].Detail -match 'did not create') 'H2 failed creation: the report says this run did not create an account'
T ((Get-R $r '^B6 temporary account created')[0].Detail -match 'exists anyway' -and (Get-R $r '^B6 temporary account created')[0].Detail -match 'NOT removed') "H2 failed creation that left an account: the report says it exists and was not removed ($((Get-R $r '^B6 temporary account created')[0].Detail))"
# 4. Created but Windows returned no SID: never removed (it cannot be matched by SID)
$r = Invoke-Run @{ CreateNoSid = $true }
T (-not @($r.Calls | Where-Object { $_ -like 'Remove-LocalUser*' }).Count -and (Get-R $r '^B6 temporary account created')[0].Detail -match 'did not return the SID') 'H2 no SID returned: never removed, and the report tells a person to check'
# 5. A check crashes after the account was created: the outer cleanup removes it by its SID, the crash is reported
$r = Invoke-Run @{ ThrowInB6 = $true }
T ((Get-R $r '^B stopped').Count -and -not (Get-R $r '^B stopped')[0].Ok) 'H2 crash after creation: reported as a failure (B stopped)'
T (@($r.Calls | Where-Object { $_ -match "^Remove-LocalUser -SID $M-2001$" }).Count -eq 1 -and -not @($r.Users.Values | Where-Object { $_ -like 'voidtest*' }).Count) 'H2 crash after creation: the account is still removed, by its SID'
T ((Get-R $r '^CLEANUP temporary account').Count -and $null -eq (Get-R $r '^CLEANUP temporary account')[0].Ok -and (Get-R $r '^E1').Count) 'H2 crash after creation: cleanup reported, and the later sections still ran'
T ($r.Files.Count -eq 2 -and (Test-LeftAndReported $r)) 'H2 crash after creation: report written; the temporary folder cleanup still runs (on Linux: left in place and reported)'
# 5b. The cleanup step itself crashes: reported as a CLEANUP failure; the temporary folder cleanup still runs and the report is written
$r = Invoke-Run @{ CleanupThrows = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match 'cleanup stopped' -and $cl[0].Detail -match "Get-LocalUser -SID $M-2001" -and $r.Files.Count -eq 2 -and (Test-LeftAndReported $r)) "H2 cleanup itself crashes: visible CLEANUP failure; the folder cleanup still runs (left in place and reported); report written ($($cl[0].Detail))"
# 6. Removal fails: a visible CLEANUP failure with the exact command to run
$r = Invoke-Run @{ RemoveFails = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match "-SID $M-2001") "H2 removal fails: reported as a CLEANUP failure naming the SID ($($cl[0].Detail))"
T ($r.Files.Count -eq 2 -and (Get-ReportText $r $r.Files[1]) -match 'FAIL  CLEANUP temporary account' -and (Test-LeftAndReported $r)) 'H2 removal fails: the failure is in the written report; the temporary folder cleanup still runs (left in place and reported)'
# 7. B6-B9 only after Confirm-VoidIsolated: Sandbox + SANDBOX, or -ThrowawayMachine + THIS-PC-IS-DISPOSABLE (case-sensitive)
function Test-NoAccount($r) { return (-not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' -or $_ -like 'Remove-LocalUser*' }).Count) }
function Test-AccountMadeAndRemoved($r) { return (@($r.Calls | Where-Object { $_ -like 'New-LocalUser*Disabled=True' }).Count -eq 1 -and @($r.Calls | Where-Object { $_ -match "^Remove-LocalUser -SID $M-2001$" }).Count -eq 1) }
$r = Invoke-Run -Identity $normalId -EnvUser 'WDAGUtilityAccount' -Answer 'SANDBOX'
T ($r.Asked -eq 0 -and (Test-NoAccount $r) -and (Get-R $r '^temporary account')[0].Detail -match 'not Windows Sandbox') 'H2 everyday PC (USERNAME says Sandbox, the token does not), SANDBOX typed: not even asked, NO account'
$r = Invoke-Run -Identity $normalId -NoTempUser
T ($r.Asked -eq 0 -and (Test-NoAccount $r)) 'H2 -NoTempUser: no question, no account'
$r = Invoke-Run -Identity $normalId -ThrowawayMachine -Answer 'SANDBOX'
T ($r.Asked -eq 1 -and @($r.Want) -contains 'THIS-PC-IS-DISPOSABLE' -and (Test-NoAccount $r)) 'H2 -ThrowawayMachine but SANDBOX typed: asked for THIS-PC-IS-DISPOSABLE, no account'
$r = Invoke-Run -Identity $normalId -ThrowawayMachine -Answer 'this-pc-is-disposable'
T ($r.Asked -eq 1 -and @($r.Want) -contains 'THIS-PC-IS-DISPOSABLE' -and (Test-NoAccount $r) -and (Get-R $r '^temporary account')[0].Detail -match 'case-sensitive') 'H2 -ThrowawayMachine, phrase typed in lower case: no account (case-sensitive)'
$r = Invoke-Run -Identity $normalId -ThrowawayMachine -Answer 'THIS-PC-IS-DISPOSABLE'
T ((Test-AccountMadeAndRemoved $r)) 'H2 -ThrowawayMachine + THIS-PC-IS-DISPOSABLE: the disabled account is created and removed by its SID'
$r = Invoke-Run -Answer 'sandbox'
T ($r.Asked -eq 1 -and @($r.Want) -contains 'SANDBOX' -and (Test-NoAccount $r)) 'H2 Sandbox, sandbox typed in lower case: no account (case-sensitive)'
$r = Invoke-Run -Answer ''
T ($r.Asked -eq 1 -and (Test-NoAccount $r) -and (Get-R $r '^temporary account')[0].Detail -match 'SANDBOX was not given') 'H2 Sandbox, nothing typed: asked, no account'
$r = Invoke-Run -Answer 'SANDBOX' -ComputerName 'OTHER-PC'
T ($r.Asked -eq 0 -and (Test-NoAccount $r) -and (Get-R $r '^temporary account')[0].Detail -match 'not Windows Sandbox') 'H2 Sandbox account name but ANOTHER computer name: not Sandbox, no account'
$r = Invoke-Run -Answer 'SANDBOX' -MachineSid 'S-1-5-21-1111111111-2222222222-3333333333'
T ($r.Asked -eq 0 -and (Test-NoAccount $r) -and (Get-R $r '^temporary account')[0].Detail -match 'not Windows Sandbox') 'H2 Sandbox account but a different machine SID: not Sandbox, no account'
$r = Invoke-Run -Answer 'SANDBOX'
T ((Test-AccountMadeAndRemoved $r) -and @($r.Want) -contains 'SANDBOX') 'H2 real Sandbox + SANDBOX: the disabled account is created and removed by its SID'
# 7b. The account description fits New-LocalUser's 48-character limit (the fake enforces it, as Windows does)
T (@($r.Descriptions).Count -eq 1 -and $r.Descriptions[0].Length -le 48 -and $r.Descriptions[0].Length -gt 0) "H2 the temporary account description is $($r.Descriptions[0].Length) characters (limit 48): '$($r.Descriptions[0])'"
$nt = try { New-VoidTempUser 'voidtest55555' } catch { @{ Created = $false; Problem = $_.Exception.Message } }
T ($nt.Created -and $nt.Sid) "H2 New-VoidTempUser succeeds against the 48-character limit ($($nt.Problem))"
# 7c. The name check accepts ONLY Windows' exact "no such user"
foreach ($k in 'OtherType', 'OtherId', 'Access', 'Rpc', 'Module') {
    $r = Invoke-Run @{ NameLookupFail = $k }
    if ($k -eq 'Module') { $r = Invoke-Run @{ LookupModule = $true } }
    $b6 = Get-R $r '^B6 temporary account created'
    T ((Test-NoAccount $r) -and $b6.Count -and -not $b6[0].Ok -and $b6[0].Detail -match 'could not confirm that no account') "H2 name check answered '$k' (not Windows' exact UserNotFound): no account created ($(if ($b6.Count) { $b6[0].Detail }))"
}
# 8. The report folder cannot be written: the report goes to the system temporary folder instead
$r = Invoke-Run -OutDir (Join-Path $work 'no/such/folder')
T ((Test-ReportsHeld $r) -and $r.Files[1].StartsWith([IO.Path]::GetTempPath())) "H2 report folder unwritable: report written to the temporary folder instead ($($r.Files -join ', '))"
T (@($r.Files | Where-Object { $rf = $_; @($script:HarnessObs | Where-Object { $_.Path -eq $rf -and $_.Role -eq 'report-file' -and $_.Kind -eq 'intended' }).Count -eq 1 -and @($script:HarnessObs | Where-Object { $_.Path -eq $rf -and $_.Role -eq 'report-file' -and $_.Kind -eq 'written' }).Count -eq 1 }).Count -eq 2) 'H2 report folder unwritable: both reports in the system temp folder are recorded for L9 (report-file): intended before the file was created, and written'
# 8b. The report proxy. Source level first, because the proxy recognises its caller by name: exactly one function named
#     Write-VoidReport; its two Set-Content calls are direct (not in a nested script block, so the proxy sees
#     Write-VoidReport as the caller) and it writes files no other way; of all Set-Content calls in the files a run loads,
#     exactly those two can be redirected; nothing defines or aliases Set-Content.
#     LIMITATION: these read the source; code assembled at run time from strings is found only by the text scans.
$pxSelf = [IO.Path]::GetFullPath($PSCommandPath)
$pxFiles = @(Get-ChildItem -LiteralPath ([IO.Path]::GetFullPath((Join-Path $here '..'))) -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1')
$pxAst = @{}; foreach ($pf in $pxFiles) { $pxAst[$pf.FullName] = [System.Management.Automation.Language.Parser]::ParseFile($pf.FullName, [ref]$null, [ref]$null) }
$pxDefs = @(foreach ($k in $pxAst.Keys) { $pxAst[$k].FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq 'Write-VoidReport' }, $true) | ForEach-Object { [pscustomobject]@{ File = $k; Node = $_ } } })
$pxDyn = @(foreach ($pf in $pxFiles) { if ($pf.FullName -eq $pxSelf) { continue }; $i = 0; foreach ($ln in [IO.File]::ReadAllLines($pf.FullName)) { $i++; if ($ln -match '(?i)(function:\s*\\?Write-VoidReport|(New|Set)-Alias\b.*Write-VoidReport|Write-VoidReport\s*=)') { "$($pf.Name):$i" } } })
$pxNamed = @(Get-ChildItem -LiteralPath ([IO.Path]::GetFullPath((Join-Path $here '..'))) -Recurse -Force | Where-Object { $_.BaseName -ieq 'Write-VoidReport' })
T ($pxDefs.Count -eq 1 -and $pxDefs[0].File -eq [IO.Path]::GetFullPath($helpers) -and $pxDyn.Count -eq 0 -and $pxNamed.Count -eq 0) "H2 report proxy, source: exactly one function named Write-VoidReport in the $($pxFiles.Count) PowerShell files under packs-src ($(@($pxDefs | ForEach-Object { "$([IO.Path]::GetFileName($_.File)):$($_.Node.Extent.StartLineNumber)" }) -join ', ')); no alias, function: entry or script of that name ($($pxDyn.Count + $pxNamed.Count) found)"
$pxBody = if ($pxDefs.Count -eq 1) { $pxDefs[0].Node.Body } else { $null }
$pxCmds = if ($pxBody) { @($pxBody.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) } else { @() }
$pxSc = @(foreach ($c in @($pxCmds | Where-Object { $_.GetCommandName() -ieq 'Set-Content' })) {
        $lp = ''; for ($i = 0; $i -lt $c.CommandElements.Count; $i++) { $e = $c.CommandElements[$i]; if ($e -is [System.Management.Automation.Language.CommandParameterAst] -and $e.ParameterName -ieq 'LiteralPath' -and $i + 1 -lt $c.CommandElements.Count) { $lp = $c.CommandElements[$i + 1].Extent.Text } }
        $sb = $c.Parent; while ($sb -and $sb -isnot [System.Management.Automation.Language.ScriptBlockAst]) { $sb = $sb.Parent }
        [pscustomobject]@{ Line = $c.Extent.StartLineNumber; Target = $lp; Direct = [object]::ReferenceEquals($sb, $pxBody) } })
$pxWriters = @($pxCmds | Where-Object { $_.GetCommandName() -match '^(?i)(Out-File|Add-Content|New-Item|Copy-Item|Move-Item|Tee-Object|Export-\w+|Set-Item|Clear-Content|Rename-Item|sc|ac)$' })
$pxRedir = if ($pxBody) { @($pxBody.FindAll({ param($n) $n -is [System.Management.Automation.Language.FileRedirectionAst] }, $true)) } else { @() }
$pxMembers = if ($pxBody) { @($pxBody.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Extent.Text -match '(?i)write|create|open|append|copy|move|replace' }, $true)) } else { @() }
T ($pxSc.Count -eq 2 -and (@($pxSc | ForEach-Object { $_.Target }) -join ',') -ceq '$json,$txt' -and @($pxSc | Where-Object { -not $_.Direct }).Count -eq 0 -and $pxWriters.Count -eq 0 -and $pxRedir.Count -eq 0 -and $pxMembers.Count -eq 0) "H2 report proxy, source: Write-VoidReport's only file writes are two direct Set-Content -LiteralPath calls ($(@($pxSc | ForEach-Object { "line $($_.Line) $($_.Target) direct=$($_.Direct)" }) -join '; ')); no other writing command ($($pxWriters.Count)), redirection ($($pxRedir.Count)) or .NET write call ($($pxMembers.Count))"
$pxLoaded = @($pxSelf, [IO.Path]::GetFullPath((Join-Path $here '../app/LioEngine.ps1')), [IO.Path]::GetFullPath($helpers), [IO.Path]::GetFullPath($guardFilePath))
$pxAll = @(foreach ($lf in $pxLoaded) {
        $la = if ($pxAst.ContainsKey($lf)) { $pxAst[$lf] } else { [System.Management.Automation.Language.Parser]::ParseFile($lf, [ref]$null, [ref]$null) }
        $la.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -match '^(?i)(Set-Content|sc)$' }, $true) | ForEach-Object {
            $ef = $_.Parent; while ($ef -and $ef -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $ef = $ef.Parent }
            $sb2 = $_.Parent; while ($sb2 -and $sb2 -isnot [System.Management.Automation.Language.ScriptBlockAst]) { $sb2 = $sb2.Parent }
            [pscustomobject]@{ Where = "$([IO.Path]::GetFileName($lf)):$($_.Extent.StartLineNumber)"; Fn = $(if ($ef) { $ef.Name } else { '(script level)' }); Redirected = [bool]($ef -and $ef.Name -eq 'Write-VoidReport' -and [object]::ReferenceEquals($sb2, $ef.Body)) }
        } })
$pxRed = @($pxAll | Where-Object { $_.Redirected })
T ($pxRed.Count -eq 2 -and @($pxRed | Where-Object { $_.Fn -ne 'Write-VoidReport' }).Count -eq 0) "H2 report proxy, source: of the $($pxAll.Count) Set-Content calls in the files a run loads (this harness, the engine, the helpers, the guard), exactly 2 can be redirected ($(@($pxRed | ForEach-Object { $_.Where }) -join ', ')); the other $($pxAll.Count - $pxRed.Count) pass through"
$pxShadow = @(foreach ($k in $pxAst.Keys) { $pxAst[$k].FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq 'Set-Content' }, $true) })
$pxAlias = @(foreach ($pf in $pxFiles) { if ($pf.FullName -eq $pxSelf) { continue }; $i = 0; foreach ($ln in [IO.File]::ReadAllLines($pf.FullName)) { $i++; if ($ln -match '(?i)((New|Set)-Alias\b.*Set-Content|function:\s*\\?Set-Content)') { "$($pf.Name):$i" } } })
T ($pxShadow.Count -eq 0 -and $pxAlias.Count -eq 0) "H2 report proxy, source: no file defines a function named Set-Content or an alias to it (the proxy exists only as a string dot-sourced inside Invoke-Run) ($($pxShadow.Count + $pxAlias.Count) found)"
# Live: a normal run. A breakpoint counts the engine's own state writes (Save-LioState) during it.
$pxSaveHits = [ref]0
$pxBpSave = Set-PSBreakpoint -Command 'Save-LioState' -Action { $pxSaveHits.Value++ }
$rp = Invoke-Run
$pxOrganic = $pxSaveHits.Value
$pxIntended = @($rp.ProxyObs | Where-Object { $_.Kind -eq 'intended' }); $pxPass = @($rp.ProxyObs | Where-Object { $_.Kind -eq 'passed-through' })
T ((Test-ReportsHeld $rp) -and $pxIntended.Count -eq 2 -and (@($pxIntended | ForEach-Object { $_.Path }) -join '|') -eq (@($rp.Files) -join '|') -and @($pxIntended | Where-Object { $_.Detail -notmatch 'caller Write-VoidReport' }).Count -eq 0 -and @($rp.ProxyObs | Where-Object { $_.Kind -eq 'created-by-proxy' }).Count -eq 2 -and @($rp.ProxyObs | Where-Object { $_.Kind -eq 'written' }).Count -eq 2 -and @($rp.ProxyObs | Where-Object { $_.Kind -eq 'unexpected' }).Count -eq 0 -and $pxPass.Count -eq 0) "H2 report proxy, live: a normal run's Set-Content calls - $($pxIntended.Count) redirected, all from Write-VoidReport, to the two returned report paths, each created exclusively and written through its descriptor; $($pxPass.Count) passed through"
$pxJson = Get-ReportText $rp $rp.Files[0]; $pxTxt = Get-ReportText $rp $rp.Files[1]
T ($pxJson -match '"Check"' -and $pxTxt -match 'FAIL  CLEANUP temporary folder  ') 'H2 report proxy, live: both reports are read back through the descriptors the proxy kept (never by name)'
T ($pxOrganic -eq 0 -and @($rp.ProxyObs | Where-Object { $_.Detail -match 'caller Save-LioState' }).Count -eq 0) "H2 report proxy: the compatibility path itself never calls Save-LioState (breakpoint hits during the run: $pxOrganic; calls from it seen by the proxy: 0)"
# The engine's real Add-LioRestartReasons -> Save-LioState -> Set-Content chain, called INSIDE a run (from the point where
# Invoke-VoidCompat calls Write-VoidReport, so the proxy is in effect): it must pass through, and the real cmdlet must write
$pxSf = [string]$script:StateFile
if (-not $pxSf.StartsWith($work + '/')) { throw "test setup: the engine's state file is not inside the work folder: $pxSf" }
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($pxSf))
$pxInjected = [ref]$false; $pxInside = [ref]''
$pxBpInject = Set-PSBreakpoint -Command 'Write-VoidReport' -Action { if (-not $pxInjected.Value) { $pxInjected.Value = $true; $pxInside.Value = (Get-Command Set-Content).CommandType.ToString(); Add-LioRestartReasons @('harness-s5') } }
try { $rp5 = Invoke-Run } finally { Remove-PSBreakpoint $pxBpInject }
$pxSfObs = @($rp5.ProxyObs | Where-Object { $_.Path -eq $pxSf })
$pxState = try { Get-Content -LiteralPath $pxSf -Raw | ConvertFrom-Json } catch { $null }
T ($pxInjected.Value -and $pxInside.Value -eq 'Function' -and $pxSfObs.Count -eq 1 -and $pxSfObs[0].Kind -eq 'passed-through' -and $pxSfObs[0].Detail -match 'caller Save-LioState' -and $pxState -and @($pxState.RestartFor) -contains 'harness-s5' -and @($rp5.ProxyObs | Where-Object { $_.Kind -eq 'intended' }).Count -eq 2) "H2 report proxy: the engine's Save-LioState called inside a run (where Set-Content is the proxy: $($pxInside.Value)) passes through to the real cmdlet and writes the state file (RestartFor: $(@($pxState.RestartFor) -join ',')); the run's report writes are still the only redirected calls"
$pxC0 = $pxSaveHits.Value; Save-LioState @{ LastApply = 'harness'; RestartPending = $false; RestartFor = @('harness-s5c') }
T (($pxSaveHits.Value - $pxC0) -eq 1) 'H2 report proxy: control - a direct Save-LioState call fires the breakpoint counter once (breakpoints do not fire inside a breakpoint action, so the call above is judged by the proxy log), so the zero above is a real zero'
Remove-PSBreakpoint $pxBpSave
T ((Get-Command Set-Content).CommandType -eq 'Cmdlet') 'H2 report proxy: outside Invoke-Run, Set-Content is the real cmdlet again'
# Existing report paths and an adversarial swap. The fallback temp folder here is a fresh folder inside the work folder, so
# the fixed report names below can never meet a file left by an earlier run in the real system temp folder.
$pxSavedTmp = $env:TMPDIR
$pxTmp = Join-Path $work ('proxy-temp-' + [guid]::NewGuid()); [void][IO.Directory]::CreateDirectory($pxTmp)
$pxOutside = Join-Path $work 'proxy-outside.txt'; [IO.File]::WriteAllText($pxOutside, "OUTSIDE ORIGINAL`n"); $pxOutFacts = Get-FileFacts $pxOutside
$script:PxStamp = '20991231-235959'
function Get-Date { param([string]$Format) if ($Format -eq 'yyyyMMdd-HHmmss') { return $script:PxStamp } Microsoft.PowerShell.Utility\Get-Date @PSBoundParameters }
$env:TMPDIR = $pxTmp + '/'
try {
    # both report names already exist: a file, and a link to an outside file
    $pxOd = Join-Path $work 'proxy-s3'; [void][IO.Directory]::CreateDirectory($pxOd)
    $pxBase = "windows-compat-$env:COMPUTERNAME-$script:PxStamp"
    if ($pxBase -cnotmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$') { throw "test setup: the report name '$pxBase' is not a plain file name" }
    $pxEj = Join-Path $pxOd "$pxBase.json"; $pxEt = Join-Path $pxOd "$pxBase.txt"
    [IO.File]::WriteAllText($pxEj, "EXISTING JSON`n"); New-Item -ItemType SymbolicLink -Path $pxEt -Target $pxOutside | Out-Null
    $pxEjFacts = Get-FileFacts $pxEj; $pxEjMeta = [HarnessHash]::LStat($pxEj)
    $r3 = Invoke-Run -OutDir $pxOd
    $pxEjNow = [HarnessHash]::LStat($pxEj)
    T ((Get-FileFacts $pxEj) -eq $pxEjFacts -and $pxEjNow -and [HarnessHash]::SameEverything($pxEjNow, $pxEjMeta) -and (Get-FileFacts $pxOutside) -eq $pxOutFacts -and @($r3.ProxyObs | Where-Object { $_.Kind -eq 'unexpected' -and $_.Path -eq $pxEj }).Count -eq 1 -and (Test-ReportsHeld $r3) -and $r3.Files[0].StartsWith($pxTmp + '/')) "H2 report proxy: an existing report path is refused and recorded as unexpected; the existing file (content, inode, times) and the outside file behind the link are unchanged; the fallback writes both reports ($($r3.Files -join ', '))"
    # only the .txt name exists, as a link to an outside file: the .json is written there first, then the .txt is refused
    $script:PxStamp = '20991231-235958'; $pxBase = "windows-compat-$env:COMPUTERNAME-$script:PxStamp"
    if ($pxBase -cnotmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$') { throw "test setup: the report name '$pxBase' is not a plain file name" }
    $pxOd = Join-Path $work 'proxy-s3b'; [void][IO.Directory]::CreateDirectory($pxOd)
    $pxBt = Join-Path $pxOd "$pxBase.txt"; New-Item -ItemType SymbolicLink -Path $pxBt -Target $pxOutside | Out-Null
    $r3b = Invoke-Run -OutDir $pxOd
    T ((Get-FileFacts $pxOutside) -eq $pxOutFacts -and @($r3b.ProxyObs | Where-Object { $_.Kind -eq 'unexpected' -and $_.Path -eq $pxBt }).Count -eq 1 -and @($r3b.ProxyObs | Where-Object { $_.Kind -eq 'written' -and $_.Path -eq (Join-Path $pxOd "$pxBase.json") }).Count -eq 1 -and (Test-ReportsHeld $r3b) -and $r3b.Files[0].StartsWith($pxTmp + '/')) 'H2 report proxy: only the .txt name exists (a link to an outside file): it is refused and the outside file is unchanged; the .json already written in that folder is LEFT there and recorded as written; the fallback writes both reports'
    # ADVERSARIAL: between the exclusive creation and Set-Content, each report name is replaced by a link to the outside file
    $script:PxStamp = '20991231-235957'
    $pxOd = Join-Path $work 'proxy-s4'; [void][IO.Directory]::CreateDirectory($pxOd)
    $script:ProxyTestHook = { param($p) [IO.File]::Move($p, "$p-moved"); New-Item -ItemType SymbolicLink -Path $p -Target $pxOutside | Out-Null }
    try { $r4p = Invoke-Run -OutDir $pxOd } finally { $script:ProxyTestHook = $null }
    $pxHeld4 = @(foreach ($pf4 in $r4p.Files) { Get-HeldFor $r4p $pf4 })
    $pxRead4 = @(foreach ($pf4 in $r4p.Files) { , (Get-ReportBytes $r4p $pf4) })    # the unary comma keeps each report's bytes as ONE element (without it the byte arrays are flattened into single bytes)
    $pxMoved4 = @(foreach ($pf4 in $r4p.Files) { $mm = [HarnessHash]::LStat("$pf4-moved"); if ($mm) { [HarnessHash]::Sha256NoFollow("$pf4-moved", $script:HcArch, [HarnessHash]::ListedFrom($mm), $null, $null, $null).Hash } })
    $pxByName4 = @(foreach ($pf4 in $r4p.Files) { $nm = [HarnessHash]::LStat($pf4); if ($nm) { [HarnessHash]::Sha256NoFollow($pf4, $script:HcArch, [HarnessHash]::ListedFrom($nm), $null, $null, $null) } })
    $pxSha4 = @($pxRead4 | ForEach-Object { if ($_) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]]$_)).ToLowerInvariant() } })
    $pxOutSha = ($pxOutFacts -split '\|')[-1]
    T ((Get-FileFacts $pxOutside) -eq $pxOutFacts -and @($r4p.ProxyObs | Where-Object { $_.Kind -eq 'unexpected' -and $_.Detail -match 'never through the name' }).Count -eq 2 -and $pxHeld4.Count -eq 2 -and @($pxHeld4 | Where-Object { $_.NameOk }).Count -eq 0) 'H2 report proxy, ADVERSARIAL: report names swapped for links to an outside file after the exclusive creation - the outside file is unchanged, and both swaps are recorded as unexpected'
    T ($pxSha4.Count -eq 2 -and $pxMoved4.Count -eq 2 -and $pxSha4[0] -eq $pxMoved4[0] -and $pxSha4[1] -eq $pxMoved4[1] -and @($pxSha4 | Where-Object { $_ -eq $pxOutSha }).Count -eq 0 -and ([Text.Encoding]::UTF8.GetString($pxRead4[1])) -match 'CLEANUP temporary folder') 'H2 report proxy, ADVERSARIAL: read through the held descriptors, the reports are the files the proxy created (now at -moved; same SHA-256), never the outside file'
    T ($pxByName4.Count -eq 2 -and @($pxByName4 | Where-Object { $_.Ok -or $_.Problem -notmatch 'not a regular file \(type 0xa000\); never opened for reading' }).Count -eq 0) "H2 report proxy, ADVERSARIAL: reading the same report NAMES with the no-follow helper is refused - the links are never followed ($(@($pxByName4 | ForEach-Object { $_.Problem }) -join ' / '))"
} finally { $env:TMPDIR = $pxSavedTmp; $script:ProxyTestHook = $null; Remove-Item function:Get-Date -ErrorAction SilentlyContinue }
# 9. A link appears inside the temporary folder during the run: cleanup never follows it; what it points to is untouched
$script:Outside = Join-Path $work 'outside-target'; New-Item -ItemType Directory $script:Outside -Force | Out-Null
Set-Content -LiteralPath (Join-Path $script:Outside 'precious.txt') 'must survive'
$r = Invoke-Run @{ PlantLink = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:Planted -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'planted-link is a link' -and (Test-LeftAndReported $r) -and (Get-ReportText $r $r.Files[1]) -match 'FAIL  CLEANUP temporary folder') "H2 link planted inside: reported as a CLEANUP failure ($($cf[0].Detail))"
T ((Test-Path (Join-Path $script:Outside 'precious.txt')) -and (Get-Content (Join-Path $script:Outside 'precious.txt')) -eq 'must survive') 'H2 link planted inside: the folder it points to and its file are untouched'
T ((Get-Item -LiteralPath (Join-Path $r.Tmp 'LioTweaks/planted-link') -Force).LinkType -and @(Get-ChildItem -LiteralPath (Join-Path $r.Tmp 'LioTweaks') -Force | Where-Object { $_.Name -ne 'planted-link' }).Count -gt 0) 'H2 link planted inside: the link and every other file are left in place (Linux never deletes)'
# 10b. The compatibility run inspects only the exact folder it created (and on Linux deletes nothing)
$r = Invoke-Run -NoIdentity
$cf = Get-R $r '^CLEANUP temporary folder'
T ($cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'identity recorded when the folder was created was not given' -and (Test-Path -LiteralPath $r.Tmp)) "H2 compatibility run without the folder's recorded identity: cleanup refused, folder kept ($($cf[0].Detail))"
$r = Invoke-Run @{ ReplaceRoot = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:RootReplaced -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'not the folder this run created' -and (Test-Path -LiteralPath (Join-Path $r.Tmp 'look-alike.txt')) -and (Test-Path -LiteralPath "$($r.Tmp)-orig")) "H2 the temporary folder replaced by a look-alike during the run: cleanup refuses and deletes nothing ($($cf[0].Detail))"
$r = Invoke-Run @{ OpenPerms = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:Opened -and (Test-Path -LiteralPath $script:OpenedFile) -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'can be changed by other accounts') "H2 a file in the engine's LioTweaks tree that other accounts could change: the compatibility cleanup leaves it untouched and reports it ($($cf[0].Detail))"
# 10. The engine is not pointed at the temporary folder: stop before any check or account, delete nothing
$r = Invoke-Run -LioRootOutside
T ((Get-R $r '^SAFETY').Count -and -not (Get-R $r '^SAFETY')[0].Ok -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count -and -not (Get-R $r '^A1').Count -and -not (Get-R $r '^D').Count) 'H2 engine not in the temporary folder: stopped before every check, no account, no save'
T ($r.Files.Count -eq 2 -and -not (Test-Path (Join-Path $work 'elsewhere')) -and (Test-Path -LiteralPath $r.Tmp)) 'H2 engine not in the temporary folder: report written, nothing created outside, nothing deleted'

# =====================================================================
$out.Add(''); $out.Add('== H3. The temporary folder: only a fresh void-compat-<GUID> folder directly in the system temp folder')
# =====================================================================
$tr = Get-VoidTrimmedPath ([IO.Path]::GetTempPath())
$guidName = { 'void-compat-' + [guid]::NewGuid().ToString() }
# Dangerous places, each holding a sentinel file that must survive a full run given that place as -Tmp
$dangerHome = Join-Path $work 'fake-home'; New-Item -ItemType Directory $dangerHome -Force | Out-Null
$cases = [ordered]@{
    'the drive root' = [IO.Path]::GetPathRoot($tr)
    'the system temp folder itself' = $tr
    'the user profile' = [Environment]::GetFolderPath('UserProfile')
    'ProgramData (CommonApplicationData)' = [Environment]::GetFolderPath('CommonApplicationData')
    'a void-compat folder NOT directly in temp' = (Join-Path $work (& $guidName))
    'a folder in temp with another name' = (Join-Path $tr ('void-other-' + [guid]::NewGuid()))
    'a void-compat name with a bad GUID' = (Join-Path $tr 'void-compat-12345')
    'a path climbing out with ..' = (Join-Path $tr ((& $guidName) + '/../..'))
    'an empty path' = ''
}
foreach ($k in $cases.Keys) {
    $p = $cases[$k]
    $v = Test-VoidTempFolder $p -RequireEmpty
    T (-not $v.Ok) "H3 rejected: $k ($p) - $($v.Problem)"
}
# Real folders with the right name that must still be refused: existing non-empty, a symlink, a file
$nonEmpty = Join-Path $tr (& $guidName); New-Item -ItemType Directory $nonEmpty | Out-Null; Set-Content (Join-Path $nonEmpty 'someone-elses.txt') 'keep'
$linkTarget = Join-Path $work 'link-target'; New-Item -ItemType Directory $linkTarget -Force | Out-Null; Set-Content (Join-Path $linkTarget 'precious.txt') 'keep'
$linkDir = Join-Path $tr (& $guidName); New-Item -ItemType SymbolicLink -Path $linkDir -Target $linkTarget | Out-Null
$fileNamed = Join-Path $tr (& $guidName); Set-Content -LiteralPath $fileNamed 'a file'
$missing = Join-Path $tr (& $guidName)
Add-HarnessObs $nonEmpty 'fixture'; Add-HarnessObs $linkDir 'fixture'; Add-HarnessObs $fileNamed 'fixture'
foreach ($c in @(@($nonEmpty, 'an existing folder that is not empty'), @($linkDir, 'a symbolic link to another folder'), @($fileNamed, 'a FILE with the right name'), @($missing, 'a folder that does not exist'))) {
    $v = Test-VoidTempFolder $c[0] -RequireEmpty
    T (-not $v.Ok) "H3 rejected: $($c[1]) - $($v.Problem)"
}
# A full run with each dangerous -Tmp: no check runs, nothing is deleted, the report says so
$sentinels = @()
foreach ($d in @($nonEmpty, $linkDir, $dangerHome, (Join-Path $work 'sub'))) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory $d | Out-Null }
    $sf = Join-Path $d ('sentinel-' + [guid]::NewGuid() + '.txt'); Set-Content -LiteralPath $sf 'must survive'; $sentinels += $sf
    $r = Invoke-Run -Tmp $d
    $sv = Get-R $r '^SAFETY temporary folder'
    T ($sv.Count -and -not $sv[0].Ok -and -not (Get-R $r '^A1').Count -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count) "H3 full run with -Tmp $d : stopped before any check or account ($($sv[0].Detail))"
    T ((Test-Path -LiteralPath $sf) -and (Get-R $r '^CLEANUP temporary folder')[0].Detail -match 'nothing deleted' -and $r.Files.Count -eq 2) "H3 full run with -Tmp $d : nothing deleted (sentinel kept), report written"
}
T ((Test-Path (Join-Path $linkTarget 'precious.txt')) -and (Test-Path (Join-Path $nonEmpty 'someone-elses.txt'))) 'H3 the folder behind the link and the other folder''s file are untouched'
# The system temp folder itself is a link: refused even for a correctly named folder
$realTmpEnv = $env:TMPDIR
$linkTemp = Join-Path $work 'temp-as-link'; New-Item -ItemType SymbolicLink -Path $linkTemp -Target ([IO.Path]::GetTempPath()) | Out-Null
$attH3 = $script:CreateAttempts.Count
$env:TMPDIR = $linkTemp + '/'
$madeL = New-VoidTempFolder
$env:TMPDIR = $realTmpEnv
T (-not $madeL.Ok -and $madeL.Problem -match 'link') "H3 the system temp folder is a link: refused ($($madeL.Problem))"
$env:TMPDIR = '/'; $madeR = New-VoidTempFolder; $env:TMPDIR = $realTmpEnv
T (-not $madeR.Ok -and $madeR.Problem -match 'drive root|system folder') "H3 the system temp folder is the drive root: refused ($($madeR.Problem))"
$env:TMPDIR = [Environment]::GetFolderPath('UserProfile'); $madeU = New-VoidTempFolder; $env:TMPDIR = $realTmpEnv
T (-not $madeU.Ok) "H3 the system temp folder is the user profile: refused ($($madeU.Problem))"
T (@($script:CreateAttempts | Select-Object -Skip $attH3).Count -eq 0) 'H3 ... and no folder creation was even attempted in those places (checked from the creations this run recorded; those folders are not searched)'
$good = New-VoidTempFolder
T ($good.Ok -and (Test-VoidTempFolder $good.Path -RequireEmpty).Ok -and [IO.Path]::GetFileName($good.Path) -match '^void-compat-[0-9a-f-]{36}$') "H3 a fresh folder made by New-VoidTempFolder passes ($($good.Path))"
# Remove-VoidTree on its own (Linux): nested folders, files, a read-only file and links (to a folder and to a file) are all
# inspected read-only and left exactly as they were; the links are reported; what they point to is untouched
$tree = New-VoidTempFolder; $tp = $tree.Path
New-Item -ItemType Directory (Join-Path $tp 'a/b/c') -Force | Out-Null; Set-Content (Join-Path $tp 'a/b/c/f.txt') 'x'; Set-Content (Join-Path $tp 'top.txt') 'x'
$ro = Join-Path $tp 'a/readonly.txt'; Set-Content $ro 'x'; (Get-Item $ro).Attributes = 'ReadOnly'
$tgtFile = Join-Path $work 'target-file.txt'; Set-Content $tgtFile 'keep'
New-Item -ItemType SymbolicLink -Path (Join-Path $tp 'a/dirlink') -Target $linkTarget | Out-Null
New-Item -ItemType SymbolicLink -Path (Join-Path $tp 'filelink') -Target $tgtFile | Out-Null
$bTp = New-TreeBaseline $tp, $linkTarget, $tgtFile
$del = Remove-TestTree $tp
$unchTp = Test-TreeUnchanged $bTp   # compared FIRST: the Test-Path checks below follow the links, which updates the links' access times
T ((Test-NotDeleted $del $tp) -and (Test-SummaryAgrees $del) -and @($del.Problems | Where-Object { $_ -match ' is a link; it was left in place' }).Count -eq 2 -and (Test-Path -LiteralPath (Join-Path $tp 'a/dirlink')) -and (Test-Path -LiteralPath (Join-Path $tp 'filelink'))) "H3 Remove-VoidTree on Linux: Ok = false with the reason first; both links left in place and reported ($(@($del.Problems).Count) problems)"
T ($unchTp -and (Test-Path (Join-Path $tp 'a/b/c/f.txt')) -and (Test-Path $ro)) 'H3 Remove-VoidTree on Linux deletes nothing: the nested folders, the files and the read-only file are exactly as before (content, metadata, access and change times)'
T ((Get-Content (Join-Path $linkTarget 'precious.txt')) -eq 'keep' -and (Get-Content $tgtFile) -eq 'keep') 'H3 Remove-VoidTree never touches what a link points to'
$bTp = New-TreeBaseline $tp, $linkTarget, $tgtFile
$del2 = Remove-TestTree $tp
T ((Test-NotDeleted $del2 $tp) -and (Test-TreeUnchanged $bTp)) 'H3 a second Remove-VoidTree on the same folder also deletes and changes nothing'
$topLink = Join-Path $work 'top-link'; New-Item -ItemType SymbolicLink -Path $topLink -Target $linkTarget | Out-Null
$del3 = Remove-TestTree $topLink
T (-not $del3.Ok -and (Test-Path (Join-Path $linkTarget 'precious.txt'))) 'H3 Remove-VoidTree given a link itself: refuses, nothing behind it deleted'
T ((Get-Content -LiteralPath $helpers -Raw) -notmatch 'Remove-Item' -and (Get-Content -LiteralPath $compat -Raw) -notmatch 'Remove-Item') 'H3 the compatibility script and its helpers never call Remove-Item (no recursive delete that could follow links)'

# ---- H3b. Dangerous system temp folders and path forms (TMPDIR decides GetTempPath() here) ----
$guardFile = Join-Path $here 'lib/IsolationGuard.ps1'; $gtext = Get-Content -LiteralPath $guardFile -Raw
function Test-RootRefused([string]$TempDir, [string]$Want, [string]$D) {
    $att0 = $script:CreateAttempts.Count
    $env:TMPDIR = $TempDir
    try { $mk = New-VoidTempFolder; $v = Test-VoidTempFolder ($TempDir.TrimEnd('/', '\') + '/void-compat-' + [guid]::NewGuid()) } finally { $env:TMPDIR = $realTmpEnv }
    $att1 = @($script:CreateAttempts | Select-Object -Skip $att0)
    T (-not $mk.Ok -and -not $v.Ok -and $mk.Problem -match $Want -and $att1.Count -eq 0) "H3 system temp folder $D ($TempDir): refused, and no folder creation was even attempted ($($mk.Problem))"
}
$pdReal = [Environment]::GetFolderPath('CommonApplicationData')
Test-RootRefused ($pdReal + '/') 'ProgramData|inside' 'is ProgramData itself'
Test-RootRefused ($pdReal + '/void-harness-' + [guid]::NewGuid() + '/Temp/') 'inside' 'is inside ProgramData'
# Windows system folders do not exist here: the same check with stand-in folders (Get-VoidDangerRoots replaced for these cases)
$fakeWin = Join-Path $work 'FakeWindows'; $fakePF = Join-Path $work 'FakeProgramFiles'; New-Item -ItemType Directory (Join-Path $fakeWin 'Temp'), (Join-Path $fakeWin 'System32'), (Join-Path $fakePF 'App') -Force | Out-Null
$realDanger = ${function:Get-VoidDangerRoots}
Set-Item function:Get-VoidDangerRoots { @{ Exact = @(); Tree = @($fakeWin, $fakePF) } }
try {
    Test-RootRefused ($fakeWin + '/') 'inside' 'is the Windows folder'
    Test-RootRefused (Join-Path $fakeWin 'Temp/') 'inside' 'is C:\Windows\Temp (inside the Windows folder)'
    Test-RootRefused (Join-Path $fakeWin 'System32/') 'inside' 'is inside System32'
    Test-RootRefused (Join-Path $fakePF 'App/') 'inside' 'is inside Program Files'
    $sib = Join-Path $work 'FakeWindowsTemp'; New-Item -ItemType Directory $sib -Force | Out-Null
    $env:TMPDIR = $sib + '/'; $sm = New-VoidTempFolder; $env:TMPDIR = $realTmpEnv
    T ($sm.Ok) "H3 a folder that only STARTS with the same letters (FakeWindowsTemp next to FakeWindows) is not mistaken for inside it ($($sm.Problem))"
} finally { Set-Item function:Get-VoidDangerRoots $realDanger }
T ($gtext -match "'CommonApplicationData', 'Windows', 'System', 'SystemX86', 'ProgramFiles', 'ProgramFilesX86'" -and $gtext -match '\$env:SystemRoot, \$env:windir' -and $gtext -match 'Test-VoidPathInside \$tempRoot \$xf -AllowEqual') 'H3 on Windows the same rule covers ProgramData, Windows, System32, SysWOW64, Program Files (x86) and %SystemRoot% - the folder and everything inside'
T ((Test-VoidPathInside '/a/void-compat-x-evil' '/a/void-compat-x') -eq $false -and (Test-VoidPathInside '/a/b/c' '/a/b') -and -not (Test-VoidPathInside '/a/b' '/a/b') -and (Test-VoidPathInside '/a/b' '/a/b' -AllowEqual)) 'H3 Test-VoidPathInside compares whole folder names, never a text prefix'
# Network (UNC), extended-length, device and short (8.3) paths: never trusted, for the folder and for the system temp folder
$g = [guid]::NewGuid()
foreach ($c in @(@("//server/share/void-compat-$g", 'network'), @("\\server\share\void-compat-$g", 'network'), @("\\?\C:\Temp\void-compat-$g", 'extended-length'),
                 @("//?/tmp/void-compat-$g", 'extended-length'), @("\\.\C:\Temp\void-compat-$g", 'extended-length|device'), @("\??\C:\Temp\void-compat-$g", 'extended-length|device'),
                 @((Join-Path $tr "VOID-C~1"), 'short|8\.3|void-compat'), @((Join-Path (Join-Path $tr 'ABCDEF~1') "void-compat-$g"), 'short|8\.3'))) {
    $v = Test-VoidTempFolder $c[0] -RequireEmpty
    T (-not $v.Ok -and $v.Problem -match $c[1]) "H3 rejected path form: $($c[0]) - $($v.Problem)"
}
Test-RootRefused '//server/share/' 'network' 'is a network (UNC) path'
Test-RootRefused '//?/tmp/' 'extended-length' 'is an extended-length path'
$shortDir = Join-Path $work 'TEMPOR~1'; New-Item -ItemType Directory $shortDir -Force | Out-Null
Test-RootRefused ($shortDir + '/') 'short \(8\.3\)' 'has a short (8.3) name'
T ($gtext -match 'GetFileSystemEntries\(\$cur, \$part\)' -and $gtext -match "\[A-Za-z\]:\[\\\\/\]") 'H3 on Windows short names are expanded by the file system (or refused) and only plain drive-letter paths are accepted'
T (-not (Test-Path -LiteralPath '/server') -and -not @(Get-ChildItem -LiteralPath $work -Recurse -Filter 'void-compat-*' -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$tr*" }).Count) 'H3 ... and none of those cases created anything anywhere'

# ---- H3c. Restrictive permissions from the first moment ----
$pf = New-VoidTempFolder
$mode = if ($pf.Ok) { (Get-Item -LiteralPath $pf.Path -Force).UnixStat.Mode -band 0x1FF } else { -1 }
T ($pf.Ok -and $mode -eq 0x1C0) ("H3 New-VoidTempFolder creates the folder for this account only (mode {0}, expected 700)" -f [Convert]::ToString($mode, 8))
T ($pf.Ok -and (Test-VoidTempFolder $pf.Path -RequireEmpty -RequireProtected).Ok) 'H3 ... and it passes the protection check'
foreach ($bad in 0x1FF, 0x1ED, 0x1C8) {
    $loose = Join-Path $tr (& $guidName); [void][IO.Directory]::CreateDirectory($loose); Add-HarnessObs $loose 'fixture'; [IO.File]::SetUnixFileMode($loose, [IO.UnixFileMode]$bad)
    $v = Test-VoidTempFolder $loose -RequireEmpty -RequireProtected
    T (-not $v.Ok -and $v.Problem -match 'other accounts') ("H3 a correctly named empty folder others can use (mode {0}) is refused - {1}" -f [Convert]::ToString($bad, 8), $v.Problem)
    if ($bad -eq 0x1ED) {
        $r = Invoke-Run -Tmp $loose
        T ((Get-R $r '^SAFETY temporary folder').Count -and -not (Get-R $r '^SAFETY temporary folder')[0].Ok -and (Test-NoAccount $r) -and [IO.Directory]::Exists($loose)) 'H3 a full run on an unprotected folder stops before any check and deletes nothing'
    }
}
$npd = $script:RealNewVoidProtectedDirectory.ToString(); $fpp = (Get-Command Get-VoidFolderProtectionProblem).Definition
T ($npd -match 'CreateDirectory\(\$Path, \$ds\)' -and $npd -match 'SetAccessRuleProtection\(\$true, \$false\)' -and $npd -match "SetOwner\(\`$admins\)" -and $npd -match "'S-1-5-32-544'" -and $npd -match "'S-1-5-18'" -and $npd -match 'foreach \(\$s in \$admins, \$system\)' -and @([regex]::Matches($npd, 'FileSystemAccessRule\(')).Count -eq 2) 'H3 on Windows the folder is CREATED with its permissions: owner Administrators, no inheritance, full control for Administrators and SYSTEM'
T ($npd -match "SecurityIdentifier\('S-1-3-4'\)" -and $npd -match "FileSystemAccessRule\(\`$ownerRights, 'ReadAndExecute, Synchronize', 'ContainerInherit, ObjectInherit'") 'H3 on Windows an inherited OWNER RIGHTS entry limits whoever owns an item inside to reading (no automatic right to change its permissions)'
$frp = (Get-Command Get-VoidRootRuleProblem).Definition
T ($fpp -match 'GetOwner' -and $fpp -match 'AreAccessRulesProtected' -and $fpp -match 'VoidTrustedSids' -and $fpp -match 'return \(Get-VoidRootRuleProblem \$Path @\(\$acl\.GetAccessRules\(\$true, \$true, \[Security\.Principal\.SecurityIdentifier\]\)\)\)' -and $frp -match "AccessControlType -ne 'Allow'" -and $frp -match 'VoidTrustedSids' -and $frp -match "S-1-3-4' -and -not \(\[int64\]\[int\]\`$r\.FileSystemRights -band \`$script:VoidWriteRights\)" -and $frp -match 'has no inherited OWNER RIGHTS entry') 'H3 on Windows the check verifies owner, no inheritance, nobody else allowed in, and that the OWNER RIGHTS entry exists and grants no write rights (the rules are checked by Get-VoidRootRuleProblem)'
# Get-VoidRootRuleProblem on rule objects shaped like FileSystemAccessRule (the same properties, real .NET flag enums)
function New-PsRule([string]$Sid, [int]$Rights, [Security.AccessControl.InheritanceFlags]$Inh, [Security.AccessControl.PropagationFlags]$Prop, [Security.AccessControl.AccessControlType]$Type = 'Allow') {
    return [pscustomobject]@{ IdentityReference = [pscustomobject]@{ Value = $Sid }; FileSystemRights = $Rights; InheritanceFlags = $Inh; PropagationFlags = $Prop; AccessControlType = $Type }
}
$psFC = 0x1F01FF; $psRX = 0x1200A9; $psMOD = 0x1301BF; $CIOI = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
$psBase = @((New-PsRule 'S-1-5-32-544' $psFC $CIOI 'None'), (New-PsRule 'S-1-5-18' $psFC $CIOI 'None'))
$psCases = @(
    @{ D = 'OWNER RIGHTS read, ContainerInherit + ObjectInherit, no propagation flags (what New-VoidProtectedDirectory makes)'; R = $psBase + @(New-PsRule 'S-1-3-4' $psRX $CIOI 'None'); Ok = $true },
    @{ D = 'OWNER RIGHTS marked InheritOnly'; R = $psBase + @(New-PsRule 'S-1-3-4' $psRX $CIOI 'InheritOnly'); Ok = $false; Why = 'inherit-only or no-propagate \(InheritOnly\)' },
    @{ D = 'OWNER RIGHTS marked NoPropagateInherit'; R = $psBase + @(New-PsRule 'S-1-3-4' $psRX $CIOI 'NoPropagateInherit'); Ok = $false; Why = 'inherit-only or no-propagate \(NoPropagateInherit\)' },
    @{ D = 'OWNER RIGHTS marked InheritOnly and NoPropagateInherit'; R = $psBase + @(New-PsRule 'S-1-3-4' $psRX $CIOI 'InheritOnly, NoPropagateInherit'); Ok = $false; Why = 'inherit-only or no-propagate' },
    @{ D = 'a good OWNER RIGHTS entry plus a second, InheritOnly one'; R = $psBase + @((New-PsRule 'S-1-3-4' $psRX $CIOI 'None'), (New-PsRule 'S-1-3-4' $psRX $CIOI 'InheritOnly')); Ok = $false; Why = 'inherit-only or no-propagate' },
    @{ D = 'OWNER RIGHTS inherited by folders only'; R = $psBase + @(New-PsRule 'S-1-3-4' $psRX 'ContainerInherit' 'None'); Ok = $false; Why = 'no inherited OWNER RIGHTS' },
    @{ D = 'no OWNER RIGHTS entry'; R = $psBase; Ok = $false; Why = 'no inherited OWNER RIGHTS' },
    @{ D = 'OWNER RIGHTS may modify'; R = $psBase + @(New-PsRule 'S-1-3-4' $psMOD $CIOI 'None'); Ok = $false; Why = 'gives S-1-3-4 access' },
    @{ D = 'Users may read'; R = $psBase + @((New-PsRule 'S-1-3-4' $psRX $CIOI 'None'), (New-PsRule 'S-1-5-32-545' $psRX $CIOI 'None')); Ok = $false; Why = 'gives S-1-5-32-545 access' },
    @{ D = 'a deny entry for Everyone (only takes rights away)'; R = $psBase + @((New-PsRule 'S-1-3-4' $psRX $CIOI 'None'), (New-PsRule 'S-1-1-0' $psMOD 'None' 'None' 'Deny')); Ok = $true })
foreach ($c in $psCases) {
    $res = Get-VoidRootRuleProblem 'C:\Temp\void-compat-test' $c.R
    $ok = if ($c.Ok) { $null -eq $res } else { $null -ne $res -and $res -match $c.Why }
    T $ok "H3 PowerShell top-folder rules: $($c.D) -> $(if ($c.Ok) { 'accepted' } else { 'REFUSED' }) ($res)"
}
T ((Get-Content -LiteralPath $helpers -Raw) -match 'Test-VoidTempFolder \$Tmp -RequireEmpty -RequireProtected' -and (Get-Content -LiteralPath $helpers -Raw) -match 'Test-VoidTempFolder \$Tmp -RequireProtected') 'H3 the compatibility run requires the protection before the checks AND before deleting'

# ---- H3d. Link detection fails CLOSED ----
$plainDir = Join-Path $work 'plain-dir'; New-Item -ItemType Directory $plainDir -Force | Out-Null
$slink = Join-Path $work 'plain-link'; if (-not (Test-Path -LiteralPath $slink)) { New-Item -ItemType SymbolicLink -Path $slink -Target $plainDir | Out-Null }
T ((Test-VoidReparsePoint $plainDir) -eq $false -and (Test-VoidReparsePoint $slink) -eq $true) 'H3 Test-VoidReparsePoint: an ordinary folder is not a link, a symbolic link is'
T ((Test-VoidReparsePoint (Join-Path $work 'does-not-exist')) -eq $true -and (Test-VoidReparsePoint (Join-Path $work ('x' * 300))) -eq $true) 'H3 Test-VoidReparsePoint: a missing item or one whose attributes cannot be read counts as a link (fail closed)'
$realAttr = ${function:Get-VoidAttributes}
$deny = Get-VoidTrimmedPath ([IO.Path]::GetTempPath())
Set-Item function:Get-VoidAttributes { param([string]$Path) if ((Get-VoidTrimmedPath $Path) -eq $deny) { throw (New-Object System.UnauthorizedAccessException("Access to the path '$Path' is denied.")) }; & $realAttr $Path }
$attD = $script:CreateAttempts.Count
try { $mk = New-VoidTempFolder } finally { Set-Item function:Get-VoidAttributes $realAttr }
T (-not $mk.Ok -and $mk.Problem -match 'could not be read' -and $script:CreateAttempts.Count -eq $attD -and -not $mk.Path -and -not $mk.LeftAt) "H3 the system temp folder's attributes cannot be read (access denied): refused, and no folder creation was even attempted ($($mk.Problem))"
$ok1 = New-VoidTempFolder; $deny = $ok1.Path
Set-Item function:Get-VoidAttributes { param([string]$Path) if ((Get-VoidTrimmedPath $Path) -eq $deny) { throw (New-Object System.IO.IOException('The device is not ready.')) }; & $realAttr $Path }
try { $v = Test-VoidTempFolder $ok1.Path -RequireEmpty -RequireProtected; T (-not $v.Ok) "H3 the folder's own attributes cannot be read: refused ($($v.Problem))" } finally { Set-Item function:Get-VoidAttributes $realAttr }

# ---- H3e. Inspection through ONE descriptor per item: swaps at every step are caught; nothing is deleted; nothing outside is touched ----
$outside2 = Join-Path $work 'swap-target'; New-Item -ItemType Directory $outside2 -Force | Out-Null; Set-Content (Join-Path $outside2 'precious.txt') 'keep'
function New-SwapTree { $t = (New-VoidTempFolder).Path; New-Item -ItemType Directory (Join-Path $t 'a/b') -Force | Out-Null; Set-Content (Join-Path $t 'a/b/inner.txt') 'x'; Set-Content (Join-Path $t 'a/other.txt') 'x'; return $t }
function Test-OutsideIntact { return ((Test-Path (Join-Path $outside2 'precious.txt')) -and (Get-Content (Join-Path $outside2 'precious.txt')) -eq 'keep' -and @(Get-ChildItem $outside2).Count -eq 1) }
# (1) THE window from the review: the folder has been opened and checked, and is about to be listed
$sp = New-SwapTree; $swapAt = Join-Path $sp 'a/b'; $sw = @{ Done = $false; Phases = @() }
$del = Remove-TestTree $sp -TestHook {
    param($Phase, $P)
    $sw.Phases += $Phase
    if (-not $sw.Done -and $Phase -eq 'after-check' -and $P -eq $swapAt) { [IO.Directory]::Move($swapAt, $swapAt + '-moved'); New-Item -ItemType SymbolicLink -Path $swapAt -Target $outside2 | Out-Null; $sw.Done = $true }
}
T ($sw.Done -and (Test-OutsideIntact)) 'H3 a folder swapped for a link AFTER it was checked and BEFORE it is listed: nothing behind the link is listed, opened or changed'
T ((Test-NotDeleted $del $sp) -and (Test-Path -LiteralPath $swapAt) -and ((Get-Item -LiteralPath $swapAt -Force).LinkType) -and (Test-Path -LiteralPath "$swapAt-moved/inner.txt") -and (Test-Path -LiteralPath (Join-Path $sp 'a/other.txt'))) "H3 ... the folder is listed through the descriptor opened before the swap; the swapped-in link, the moved folder and its file are all left in place ($(@($del.Problems) -join ' | '))"
# (2) before a folder is opened
$sp = New-SwapTree; $swapAt = Join-Path $sp 'a/b'; $sw = @{ Done = $false }
$del = Remove-TestTree $sp -TestHook { param($Phase, $P) if (-not $sw.Done -and $Phase -eq 'before-open' -and $P -eq $swapAt) { [IO.Directory]::Move($swapAt, $swapAt + '-moved'); New-Item -ItemType SymbolicLink -Path $swapAt -Target $outside2 | Out-Null; $sw.Done = $true } }
T ($sw.Done -and (Test-OutsideIntact) -and (Test-NotDeleted $del $sp) -and (@($del.Problems) -join ' ') -match 'could not be opened safely' -and (Test-Path -LiteralPath "$swapAt-moved/inner.txt")) "H3 a folder swapped for a link just before it is opened: the link is never opened or followed; nothing is deleted ($(@($del.Problems) -join ' | '))"
# (3) a file swapped for a hard link to a file OUTSIDE just before it is opened (a file is opened O_PATH: never read or written)
$sp = New-SwapTree; $fileAt = Join-Path $sp 'a/other.txt'; $sw = @{ Done = $false }
$outFile = Join-Path $outside2 'precious.txt'; $outMode = (Get-Item $outFile).UnixStat.Mode
$del = Remove-TestTree $sp -TestHook { param($Phase, $P) if (-not $sw.Done -and $Phase -eq 'before-open' -and $P -eq $fileAt) { [IO.File]::Move($fileAt, $fileAt + '-moved'); New-Item -ItemType HardLink -Path $fileAt -Target $outFile | Out-Null; $sw.Done = $true } }
T ($sw.Done -and (Test-Path -LiteralPath $fileAt) -and (Test-Path -LiteralPath "$fileAt-moved") -and (Get-Item $outFile).UnixStat.HardlinkCount -eq 2 -and (Get-Item $outFile).UnixStat.Mode -eq $outMode -and (Get-Content $outFile) -eq 'keep' -and (Test-NotDeleted $del $sp) -and (@($del.Problems) -join ' ') -match 'other\.txt is not the item its folder listed') "H3 a file swapped for a hard link to an outside file just before it is opened: refused; the new name, the moved original and the outside file (mode, content, both names) are unchanged ($(@($del.Problems) -join ' | '))"
T ($sw.Done -and @(Get-ChildItem $outside2).Count -eq 1) 'H3 ... nothing was added to or removed from the outside folder'

# ---- H3i. Identity: the exact folder that was created, the exact child each listing named; permissions others can write ----
# (1) The top folder is replaced (renamed away, a look-alike put in its place) after it was created
$rf = New-VoidTempFolder; $rp0 = $rf.Path
Set-Content (Join-Path $rp0 'original.txt') 'o'
$hcB = [HarnessHash]::LStat($rp0); [IO.Directory]::Move($rp0, "$rp0-moved"); [void][IO.Directory]::CreateDirectory($rp0); [IO.File]::SetUnixFileMode($rp0, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute'); Set-Content (Join-Path $rp0 'look-alike.txt') 'decoy'; Register-AfterSwap $rp0 $hcB
$del = Remove-VoidTree $rp0 -ExpectedIdentity $rf.Identity
T ((Test-NotDeleted $del $rp0) -and (@($del.Problems) -join ' ') -match 'not the folder this run created' -and (Test-Path (Join-Path $rp0 'look-alike.txt')) -and (Test-Path "$rp0-moved/original.txt")) "H3 the top folder replaced by a look-alike after creation: NOTHING deleted (identity differs) ($(@($del.Problems) -join ' | '))"
$del = Remove-VoidTree $rp0
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'identity recorded when it was created was not given' -and (Test-Path (Join-Path $rp0 'look-alike.txt'))) 'H3 without the recorded identity nothing is deleted at all'
# (2) A file is substituted (the original moved aside, a different object put under its name) between listing and opening.
#     (Linux identifies objects by inode number, which a just-deleted file can hand straight to a new one; the original is
#     therefore kept alive by moving it, as a real substitution would. Windows file IDs include NTFS's sequence number.)
$sb = (New-VoidTempFolder).Path; Set-Content (Join-Path $sb 'swap.txt') 'original'; Set-Content (Join-Path $sb 'keep-going.txt') 'x'
$del = Remove-TestTree $sb -TestHook { param($Phase, $P) if ($Phase -eq 'before-open' -and $P -like '*/swap.txt') { [IO.File]::Move($P, "$P-moved"); Set-Content -LiteralPath $P 'substitute' } }
T ((Test-Path (Join-Path $sb 'swap.txt')) -and (Get-Content (Join-Path $sb 'swap.txt')) -eq 'substitute' -and (@($del.Problems) -join ' ') -match 'swap\.txt is not the item its folder listed' -and (Test-Path (Join-Path $sb 'swap.txt-moved')) -and (Test-Path (Join-Path $sb 'keep-going.txt')) -and (Test-NotDeleted $del $sb)) "H3 a file substituted between listing and opening: refused; the substitute, the moved original and the other file are all left ($(@($del.Problems) -join ' | '))"
# (3) A folder is substituted between listing and opening
$sb = (New-VoidTempFolder).Path; New-Item -ItemType Directory (Join-Path $sb 'd') | Out-Null; Set-Content (Join-Path $sb 'd/in-original.txt') 'x'
$del = Remove-TestTree $sb -TestHook { param($Phase, $P) if ($Phase -eq 'before-open' -and $P -like '*/d') { [IO.Directory]::Move($P, "$P-old"); [void][IO.Directory]::CreateDirectory($P); Set-Content -LiteralPath (Join-Path $P 'in-substitute.txt') 'decoy' } }
T ((Test-Path (Join-Path $sb 'd/in-substitute.txt')) -and (Test-Path (Join-Path $sb 'd-old/in-original.txt')) -and (@($del.Problems) -join ' ') -match '/d is not the item its folder listed' -and (Test-NotDeleted $del $sb)) "H3 a folder substituted between listing and opening: refused, the substitute and its contents untouched ($(@($del.Problems) -join ' | '))"
# (4) A PARENT folder is replaced by a link to an outside folder with the same layout while its contents are being inspected
$outside3 = Join-Path $work 'parent-swap-target'; New-Item -ItemType Directory (Join-Path $outside3 'b') -Force | Out-Null; Set-Content (Join-Path $outside3 'b/inner.txt') 'precious'
$pp = (New-VoidTempFolder).Path; New-Item -ItemType Directory (Join-Path $pp 'a/b') -Force | Out-Null; Set-Content (Join-Path $pp 'a/b/inner.txt') 'ours'
$aPath = Join-Path $pp 'a'; $sw = @{ Done = $false }
$del = Remove-TestTree $pp -TestHook { param($Phase, $P) if (-not $sw.Done -and $Phase -eq 'before-open' -and $P -like '*/a/b/inner.txt') { [IO.Directory]::Move($aPath, "$aPath-moved"); New-Item -ItemType SymbolicLink -Path $aPath -Target $outside3 | Out-Null; $sw.Done = $true } }
T ($sw.Done -and (Get-Content (Join-Path $outside3 'b/inner.txt')) -eq 'precious' -and @(Get-ChildItem -Recurse $outside3).Count -eq 2 -and (Test-Path "$aPath-moved/b/inner.txt") -and (Get-Item -LiteralPath $aPath -Force).LinkType -and (Test-NotDeleted $del $pp)) "H3 a parent folder replaced by a link to an outside folder with the same names mid-inspection: the outside file is untouched, and our own file (now under the moved parent) is left too ($(@($del.Problems) -join ' | '))"
# (5) Permissions: anything another account could change is left untouched, with its contents
$pm = (New-VoidTempFolder).Path; Set-Content (Join-Path $pm 'open-file.txt') 'x'; New-Item -ItemType Directory (Join-Path $pm 'open-dir') | Out-Null; Set-Content (Join-Path $pm 'open-dir/inside.txt') 'x'; Set-Content (Join-Path $pm 'normal.txt') 'x'
[IO.File]::SetUnixFileMode((Join-Path $pm 'open-file.txt'), [IO.UnixFileMode]0x1B6); [IO.File]::SetUnixFileMode((Join-Path $pm 'open-dir'), [IO.UnixFileMode]0x1FF)
$del = Remove-TestTree $pm
T ((Test-Path (Join-Path $pm 'open-file.txt')) -and (Test-Path (Join-Path $pm 'open-dir/inside.txt')) -and (Test-Path (Join-Path $pm 'normal.txt')) -and @($del.Problems | Where-Object { $_ -match 'can be changed by other accounts' }).Count -eq 2 -and (Test-NotDeleted $del $pm)) "H3 a file and a folder that other accounts may write to are reported and left untouched (the folder with its contents); the ordinary file is left too ($(@($del.Problems) -join ' | '))"
$pr2 = (New-VoidTempFolder); Set-Content (Join-Path $pr2.Path 'x.txt') 'x'; [IO.File]::SetUnixFileMode($pr2.Path, [IO.UnixFileMode]0x1C2)
$del = Remove-VoidTree $pr2.Path -ExpectedIdentity $pr2.Identity
T ((Test-NotDeleted $del $pr2.Path) -and (Test-Path (Join-Path $pr2.Path 'x.txt')) -and (@($del.Problems) -join ' ') -match 'can be changed by other accounts') 'H3 the top folder itself writable by others: nothing deleted'
# (6) New-VoidTempFolder records the identity; Get-VoidPathIdentity refuses a link
$nv = New-VoidTempFolder
T ($nv.Ok -and $nv.Identity -match '^\d+:\d+:\d+$' -and $nv.Identity -eq (Get-VoidPathIdentity $nv.Path) -and $null -eq (Get-VoidPathIdentity $slink)) "H3 New-VoidTempFolder records the folder's identity ($($nv.Identity)); a link has none"

# ---- H3j. Creation never deletes; validation and identity come from ONE handle; substitution is caught and left alone ----
$gtextJ = Get-Content -LiteralPath $guardFile -Raw
$nvt = $script:RealNewVoidTempFolder.ToString()   # the real function (the harness wraps it only to record what it makes)
T ($gtextJ -notmatch '\[IO\.Directory\]::Delete\(' -and $gtextJ -notmatch '\[IO\.File\]::Delete\(' -and $gtextJ -notmatch 'Remove-Item' -and $nvt -cnotmatch '::Delete\(|\.Delete\(|Remove-Item|Remove-VoidTree|unlink|rmdir') 'H3 IsolationGuard.ps1 has no path-based delete at all (the Directory.Delete fallbacks are gone); New-VoidTempFolder deletes nothing'
T ($nvt -match '\$c = Get-VoidFolderCheck \$v\.Full -RequireEmpty -TestHook \$TestHook' -and $nvt -match 'Identity = \$c\.Identity' -and $nvt -notmatch 'Get-VoidPathIdentity') 'H3 New-VoidTempFolder takes the identity from the same one-handle check that verifies the folder (no separate path-based identity read)'
$outsideJ = Join-Path $work 'creation-swap-target'; New-Item -ItemType Directory $outsideJ -Force | Out-Null; Set-Content (Join-Path $outsideJ 'precious.txt') 'keep'
function Test-OutsideJ { return ((Get-Content (Join-Path $outsideJ 'precious.txt')) -eq 'keep' -and @(Get-ChildItem -Force $outsideJ).Count -eq 1) }
function Get-Problem($mk) { return [string]$mk.Problem }
$realNpd = ${function:New-VoidProtectedDirectory}
# (1) creation reports a failure AFTER the folder was made: it is left, and where it is is reported
$attJ = $script:CreateAttempts.Count
Set-Item function:New-VoidProtectedDirectory { param([string]$Path) & $realNpd $Path; throw 'simulated: the folder was made but its permissions could not be confirmed' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:New-VoidProtectedDirectory $realNpd }
$newJ = @($script:CreateAttempts | Select-Object -Skip $attJ)
T (-not $mk.Ok -and $mk.LeftAt -and [IO.Directory]::Exists($mk.LeftAt) -and $newJ.Count -eq 1 -and $mk.LeftAt -eq $newJ[0] -and (Get-Problem $mk).Contains($mk.LeftAt) -and (Get-Problem $mk) -match 'nothing was deleted' -and (Get-Problem $mk) -match 'left in place') "H3 creation fails after the folder was made: NOT deleted; its location is reported ($(Get-Problem $mk))"
# (2) creation fails before anything exists: reported as such
$attJ = $script:CreateAttempts.Count
Set-Item function:New-VoidProtectedDirectory { param([string]$Path) $script:CreateAttempts.Add($Path); Add-HarnessObs $Path 'original' 'intended' 'creation attempt (simulated: access denied)'; throw 'simulated: access denied' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:New-VoidProtectedDirectory $realNpd }
$newJ = @($script:CreateAttempts | Select-Object -Skip $attJ)
T (-not $mk.Ok -and -not $mk.LeftAt -and (Get-Problem $mk) -match 'nothing is at' -and $newJ.Count -eq 1 -and -not (Get-Item -LiteralPath $newJ[0] -Force -ErrorAction SilentlyContinue)) "H3 creation fails before anything exists: nothing is at the one path creation was attempted at; nothing deleted ($(Get-Problem $mk))"
# (3) creation fails and a link to an outside folder now stands at the path: the link and its target are left
Set-Item function:New-VoidProtectedDirectory { param([string]$Path) New-Item -ItemType SymbolicLink -Path $Path -Target $outsideJ | Out-Null; throw 'simulated: replaced while being made' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:New-VoidProtectedDirectory $realNpd }
T (-not $mk.Ok -and $mk.LeftAt -and (Get-Item -LiteralPath $mk.LeftAt -Force).LinkType -and (Test-OutsideJ)) "H3 creation fails and a link now stands at the path: the link is left, nothing behind it touched, location reported ($(Get-Problem $mk))"

# Substitution DURING CREATION: between making the folder and checking it (hook phase 'created')
# (the folder is recorded for L9 with its identity before the swap; afterwards the substitute, the moved original or the
# removal is recorded by Register-AfterSwap)
function Invoke-CreateSwap([scriptblock]$Swap) {
    $script:cs = @{ Path = $null; Swap = $Swap; Before = $null }
    $mk = New-VoidTempFolder -TestHook { param($Phase, $P) if ($Phase -eq 'created') { $script:cs.Path = $P; $script:cs.Before = [HarnessHash]::LStat($P); Add-HarnessObs $P 'original' -Meta $script:cs.Before; & $script:cs.Swap $P; Register-AfterSwap $P $script:cs.Before } }
    return @{ Made = $mk; Path = $script:cs.Path }
}
# (4) the made folder moved aside and a folder holding someone's file put in its place
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); [void][IO.Directory]::CreateDirectory($P); [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1C0); Set-Content (Join-Path $P 'someone-elses.txt') 'keep' }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Problem $x.Made) -match 'not empty' -and (Get-Content (Join-Path $x.Path 'someone-elses.txt')) -eq 'keep' -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 substituted during creation by a folder holding a file: refused; the substitute, its file and the moved original are all left ($(Get-Problem $x.Made))"
# (5) replaced by a link to an outside folder
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); New-Item -ItemType SymbolicLink -Path $P -Target $outsideJ | Out-Null }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Item -LiteralPath $x.Path -Force).LinkType -and (Test-OutsideJ) -and (Get-Problem $x.Made) -match 'link') "H3 substituted during creation by a link: refused, never followed; the link and its target are left ($(Get-Problem $x.Made))"
# (6) replaced by an empty folder other accounts may use
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); [void][IO.Directory]::CreateDirectory($P); [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1ED) }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and [IO.Directory]::Exists($x.Path) -and (Get-Problem $x.Made) -match 'other accounts') "H3 substituted during creation by an empty folder others may use (mode 755): refused and left ($(Get-Problem $x.Made))"
# (7) owned by another account
$x = Invoke-CreateSwap { param($P) & chown 4321 $P }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and [IO.Directory]::Exists($x.Path) -and (Get-Problem $x.Made) -match 'owned by uid 4321') "H3 the folder owned by another account when checked: refused and left ($(Get-Problem $x.Made))"
# (8) replaced by a file
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); Set-Content -LiteralPath $P 'a file' }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and [IO.File]::Exists($x.Path) -and (Get-Content -LiteralPath $x.Path) -eq 'a file') "H3 substituted during creation by a file: refused, the file left unchanged ($(Get-Problem $x.Made))"
# (9) removed before it could be checked
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig") }
T (-not $x.Made.Ok -and -not $x.Made.LeftAt -and (Get-Problem $x.Made) -match 'nothing is at' -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 the folder gone before it could be checked: refused; reported as nothing at that path ($(Get-Problem $x.Made))"

# Substitution DURING VALIDATION: after the check's handle is open (hook phase 'opened'). This is also the window in which the
# old fallback deleted by path: a folder put at the path now must survive.
function Invoke-OpenSwap([scriptblock]$Swap) {
    $script:os = @{ Path = $null; Swap = $Swap; Done = $false; Before = $null }
    $mk = New-VoidTempFolder -TestHook { param($Phase, $P) if ($Phase -eq 'opened' -and -not $script:os.Done) { $script:os.Done = $true; $script:os.Path = $P; $script:os.Before = [HarnessHash]::LStat($P); Add-HarnessObs $P 'original' -Meta $script:os.Before; & $script:os.Swap $P; Register-AfterSwap $P $script:os.Before } }
    return @{ Made = $mk; Path = $script:os.Path; Done = $script:os.Done }
}
# (10) renamed away and a PERFECT look-alike (empty, mode 700, this account) put in its place
$x = Invoke-OpenSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); [void][IO.Directory]::CreateDirectory($P); [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1C0) }
T ($x.Done -and -not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Problem $x.Made) -match 'is really at .*-orig' -and [IO.Directory]::Exists($x.Path) -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 replaced by a perfect look-alike while being checked: the handle still holds the original, whose real place differs - refused; the look-alike (which the old fallback would have deleted) and the original are both left ($(Get-Problem $x.Made))"
# (11) renamed away and a link put in its place
$x = Invoke-OpenSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); New-Item -ItemType SymbolicLink -Path $P -Target $outsideJ | Out-Null }
T ($x.Done -and -not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Item -LiteralPath $x.Path -Force).LinkType -and (Test-OutsideJ) -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 replaced by a link while being checked: refused; link, target and original all left ($(Get-Problem $x.Made))"
# (12) something put inside while it is checked: the emptiness check lists through the same handle
$x = Invoke-OpenSwap { param($P) Set-Content (Join-Path $P 'planted.txt') 'keep' }
T ($x.Done -and -not $x.Made.Ok -and (Get-Problem $x.Made) -match 'not empty' -and (Get-Content (Join-Path $x.Path 'planted.txt')) -eq 'keep') "H3 a file planted inside while it is checked: refused, folder and file left ($(Get-Problem $x.Made))"
# (13) its permissions loosened while it is checked: read through the same handle
$x = Invoke-OpenSwap { param($P) [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1FF) }
T ($x.Done -and -not $x.Made.Ok -and (Get-Problem $x.Made) -match 'other accounts' -and [IO.Directory]::Exists($x.Path)) "H3 permissions loosened while it is checked: refused and left ($(Get-Problem $x.Made))"
# (14) deleted while it is checked
$x = Invoke-OpenSwap { param($P) [IO.Directory]::Delete($P) }
T ($x.Done -and -not $x.Made.Ok -and -not $x.Made.LeftAt -and (Get-Problem $x.Made) -match 'deleted') "H3 the folder deleted while it is checked: refused ($(Get-Problem $x.Made))"
# (15) the identity cannot be captured (native helper unavailable): the folder is left, not deleted
$realInitJ = ${function:Initialize-VoidNative}
Set-Item function:Initialize-VoidNative { 'the safe-delete helper could not be loaded (simulated)' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:Initialize-VoidNative $realInitJ }
T (-not $mk.Ok -and $mk.LeftAt -and [IO.Directory]::Exists($mk.LeftAt) -and (Get-Problem $mk) -match 'could not be loaded' -and (Get-Problem $mk) -match 'nothing was deleted') "H3 the identity cannot be captured: the folder is left in place and reported, not deleted ($(Get-Problem $mk))"
T ((Test-OutsideJ)) 'H3 ... the outside folder is untouched (the substitutes, links and moved originals those tests made are left in place and listed at the end, L9)'

# Get-VoidFolderCheck on its own
$gc = New-VoidTempFolder; $gp = $gc.Path
$c1 = Get-VoidFolderCheck $gp -RequireEmpty
T ($c1.Ok -and $c1.Identity -eq $gc.Identity -and $c1.Identity -eq (Get-VoidPathIdentity $gp)) "H3 Get-VoidFolderCheck: a fresh folder passes and its identity matches the one recorded ($($c1.Identity))"
Set-Content (Join-Path $gp 'f.txt') 'x'
$c2 = Get-VoidFolderCheck $gp -RequireEmpty; $c3 = Get-VoidFolderCheck $gp
T (-not $c2.Ok -and $c2.Problem -match 'not empty' -and $c3.Ok -and $null -eq $c2.Identity) 'H3 Get-VoidFolderCheck: -RequireEmpty refuses a folder with something in it (no identity given); without it, the same folder passes'
[IO.File]::SetUnixFileMode($gp, [IO.UnixFileMode]0x1E8); $c4 = Get-VoidFolderCheck $gp; [IO.File]::SetUnixFileMode($gp, [IO.UnixFileMode]0x1C0)
T (-not $c4.Ok -and $c4.Problem -match 'other accounts \(mode 750\)') "H3 Get-VoidFolderCheck: group-readable (750) is refused - the top folder must be 700 ($($c4.Problem))"
$c5 = Get-VoidFolderCheck $slink
T (-not $c5.Ok -and $c5.Problem -match 'could not be opened safely') "H3 Get-VoidFolderCheck: a link is never opened ($($c5.Problem))"
$tmpLinkJ = Join-Path $work 'temp-via-link'; New-Item -ItemType SymbolicLink -Path $tmpLinkJ -Target $tr | Out-Null
$c6 = Get-VoidFolderCheck (Join-Path $tmpLinkJ ([IO.Path]::GetFileName($gp)))
T (-not $c6.Ok -and $c6.Problem -match 'is really at') "H3 Get-VoidFolderCheck: reached through a linked parent folder, its real location differs - refused ($($c6.Problem))"
# Cleanup's top folder: the same stricter rules, through its handle
[IO.File]::SetUnixFileMode($gp, [IO.UnixFileMode]0x1E8)
$del = Remove-VoidTree $gp -ExpectedIdentity $gc.Identity
T ((Test-NotDeleted $del $gp) -and (@($del.Problems) -join ' ') -match 'can be used by other accounts \(mode 750\); nothing was deleted' -and (Test-Path (Join-Path $gp 'f.txt'))) "H3 cleanup: a top folder others can read (750) is refused before anything below it is inspected ($(@($del.Problems) -join ' | '))"
[IO.File]::SetUnixFileMode($gp, [IO.UnixFileMode]0x1C0)
$del = Remove-VoidTree (Join-Path $tmpLinkJ ([IO.Path]::GetFileName($gp))) -ExpectedIdentity $gc.Identity
T ((Test-NotDeleted $del (Join-Path $tmpLinkJ ([IO.Path]::GetFileName($gp)))) -and (@($del.Problems) -join ' ') -match 'is really at .*; nothing was deleted' -and (Test-Path (Join-Path $gp 'f.txt'))) "H3 cleanup: the right folder reached through a linked parent is refused (its real location differs) ($(@($del.Problems) -join ' | '))"
$del = Remove-VoidTree $gp -ExpectedIdentity $gc.Identity
T ((Test-NotDeleted $del $gp) -and @($del.Problems).Count -eq 2 -and (Test-SummaryAgrees $del 0 1) -and (Test-Path (Join-Path $gp 'f.txt'))) "H3 cleanup: the same folder at its real location, mode 700, passes every check and is still NOT deleted on Linux: it is inspected read-only and reported ($(@($del.Problems) -join ' | '))"

# ---- H3f. Hard links, untrusted owners, special files and anything that cannot be opened: left in place ----
$hl = New-VoidTempFolder; $hp = $hl.Path
$roTarget = Join-Path $work 'hardlink-readonly.txt'; Set-Content $roTarget 'outside, read-only'; [IO.File]::SetAttributes($roTarget, [IO.FileAttributes]::ReadOnly)
$rwTarget = Join-Path $work 'hardlink-normal.txt'; Set-Content $rwTarget 'outside, normal'
$roMode = (Get-Item $roTarget).UnixStat.Mode
New-Item -ItemType HardLink -Path (Join-Path $hp 'ro-link.txt') -Target $roTarget | Out-Null
New-Item -ItemType HardLink -Path (Join-Path $hp 'rw-link.txt') -Target $rwTarget | Out-Null
Set-Content (Join-Path $hp 'plain.txt') 'x'; $ro1 = Join-Path $hp 'readonly-single.txt'; Set-Content $ro1 'x'; [IO.File]::SetAttributes($ro1, [IO.FileAttributes]::ReadOnly)
$del = Remove-TestTree $hp
T (([IO.File]::GetAttributes($roTarget) -band [IO.FileAttributes]::ReadOnly) -and (Get-Item $roTarget).UnixStat.Mode -eq $roMode -and (Get-Content $roTarget) -eq 'outside, read-only') 'H3 a read-only file with another hard link: its read-only flag (shared with the file outside) is NOT changed'
T ((Test-Path (Join-Path $hp 'ro-link.txt')) -and (Test-Path (Join-Path $hp 'rw-link.txt')) -and (Get-Item $rwTarget).UnixStat.HardlinkCount -eq 2 -and (Get-Content $rwTarget) -eq 'outside, normal') 'H3 files with other hard links are left in place (the files outside keep both names and their content)'
T ((Test-NotDeleted $del $hp) -and @($del.Problems | Where-Object { $_ -match 'hard links' }).Count -eq 2 -and (Test-Path (Join-Path $hp 'plain.txt')) -and (Test-Path $ro1)) "H3 ... both reported; the ordinary and the single-link read-only files are left too (Linux never deletes) ($(@($del.Problems) -join ' | '))"
[IO.File]::SetAttributes($roTarget, [IO.FileAttributes]::Normal)
# Ownership is verified through each item's descriptor
$ow = (New-VoidTempFolder).Path; Set-Content (Join-Path $ow 'foreign.txt') 'x'; New-Item -ItemType Directory (Join-Path $ow 'foreign-dir') | Out-Null; Set-Content (Join-Path $ow 'foreign-dir/inner.txt') 'x'; Set-Content (Join-Path $ow 'mine.txt') 'x'
& chown 4321 (Join-Path $ow 'foreign.txt'); & chown 4321 (Join-Path $ow 'foreign-dir')
$del = Remove-TestTree $ow
T ((Test-Path (Join-Path $ow 'foreign.txt')) -and (Test-Path (Join-Path $ow 'foreign-dir/inner.txt')) -and (Test-Path (Join-Path $ow 'mine.txt')) -and @($del.Problems | Where-Object { $_ -match 'owned by uid 4321' }).Count -eq 2 -and (Test-NotDeleted $del $ow)) "H3 a file and a folder owned by another account are left untouched (contents included) and reported; this account's own file is left too ($(@($del.Problems) -join ' | '))"
# A special file (a named pipe) is not a regular file: left
$sf = (New-VoidTempFolder).Path; & mkfifo (Join-Path $sf 'pipe'); Set-Content (Join-Path $sf 'ok.txt') 'x'
$del = Remove-TestTree $sf
T ((Test-Path (Join-Path $sf 'pipe')) -and (Test-Path (Join-Path $sf 'ok.txt')) -and (@($del.Problems) -join ' ') -match 'not a regular file' -and (Test-NotDeleted $del $sf)) "H3 a named pipe is left in place and reported (never opened) ($(@($del.Problems) -join ' | '))"
# Something that vanishes before it can be opened: reported, nothing else affected
$vn = (New-VoidTempFolder).Path; Set-Content (Join-Path $vn 'gone.txt') 'x'; Set-Content (Join-Path $vn 'ok.txt') 'x'
$del = Remove-TestTree $vn -TestHook { param($Phase, $P) if ($Phase -eq 'before-open' -and $P -like '*gone.txt') { [IO.File]::Delete($P) } }
T ((Test-NotDeleted $del $vn) -and (@($del.Problems) -join ' ') -match 'gone\.txt could not be opened safely' -and (Test-Path (Join-Path $vn 'ok.txt'))) "H3 an item that cannot be opened is reported and nothing is assumed about it ($(@($del.Problems) -join ' | '))"
# If the native helper cannot be used, cleanup is REFUSED: nothing is deleted
$nf = (New-VoidTempFolder).Path; Set-Content (Join-Path $nf 'keep.txt') 'x'
$realInit = ${function:Initialize-VoidNative}
Set-Item function:Initialize-VoidNative { 'the safe-delete helper could not be loaded (simulated)' }
try { $del = Remove-TestTree $nf } finally { Set-Item function:Initialize-VoidNative $realInit }
T (-not $del.Ok -and (Test-Path (Join-Path $nf 'keep.txt')) -and (@($del.Problems) -join ' ') -match 'nothing was deleted') "H3 the native helper cannot be loaded: cleanup refused, nothing deleted ($(@($del.Problems) -join ' | '))"
$pr = @([VoidSafeTree]::Delete($nf, [string[]]@([VoidSafeTree]::UnixEuid()), 'Mips', (Get-VoidPathIdentity $nf), $null))
T ((Test-Path (Join-Path $nf 'keep.txt')) -and ($pr -join ' ') -match 'nothing was deleted') "H3 an unsupported processor type: cleanup refused, nothing deleted ($($pr -join ' | '))"
$pr = @([VoidSafeTree]::Delete($nf, [string[]]@('99999'), 'X64', (Get-VoidPathIdentity $nf), $null))
T ((Test-Path (Join-Path $nf 'keep.txt')) -and ($pr -join ' ') -match 'owned by uid' -and ([string]$pr[0]).StartsWith("$nf was not deleted: $script:NoDeleteReason")) "H3 the top folder itself owned by an untrusted account: nothing deleted ($($pr -join ' | '))"

# ---- H3g. The native helper on Windows: opened relative to the parent, identity-checked, owner + DACL checked, C# 5 ----
$ns = $script:VoidNativeSource
$winPart = $ns.Substring($ns.IndexOf('// ---------------- Windows'), $ns.IndexOf('// ---------------- Linux') - $ns.IndexOf('// ---------------- Windows'))
$clearPart = $winPart.Substring($winPart.IndexOf('static bool WinClear('))
T ($winPart -match 'oa\.RootDirectory = parent\.DangerousGetHandle\(\); oa\.ObjectName = us' -and $winPart -match 'NtCreateFile\(out h, Access\(folder\), ref oa' -and $winPart -match 'FILE_OPEN_REPARSE_POINT \| FILE_OPEN_FOR_BACKUP_INTENT' -and $winPart -match 'FILE_SHARE_READ \| FILE_SHARE_WRITE, FILE_OPEN, options' -and $winPart -notmatch 'FILE_SHARE_DELETE \|') 'H3 Windows: every item inside the tree is opened RELATIVE TO ITS PARENT''S OPEN HANDLE (NtCreateFile, RootDirectory), as itself, never created, never shared for deletion'
T ($clearPart -match 'WinOpenRelative\(dir, names\[i\], folder, child\)' -and $clearPart -notmatch 'CreateFileW' -and $clearPart -notmatch 'WinOpen\(') 'H3 Windows: no item inside the tree is opened by a constructed path (only the top folder is opened by path, then checked against its recorded identity)'
T ($clearPart -match 'FileIdBothDirectoryRestartInfoClass' -and $clearPart -match 'BitConverter\.ToUInt64\(buf, off \+ DirFileId\)' -and $winPart -match 'WinId\(info\) != listedId' -and $winPart -match 'listedId\.EndsWith\(":0000000000000000"\)') 'H3 Windows: the listing gives each entry''s file ID; the opened item must have that ID on the same volume (an ID of 0 cannot be verified: refused)'
T ($winPart -match 'if \(WinId\(info\) != expectedId\)' -and $winPart -match 'if \(expectedId\.Length == 0\)') 'H3 Windows: the top folder must have the identity recorded when it was created, and nothing is deleted without one'
T ($winPart -match 'string sec = WinSecurityProblem\(h\)' -and $winPart -match 'OWNER_SECURITY_INFORMATION \| DACL_SECURITY_INFORMATION' -and $winPart -match 'return EvaluateAcl\(acl, trusted\)' -and $winPart -match 'with anything inside it') 'H3 Windows: every item''s owner AND whole access list are read through its handle and checked before it is listed or deleted; a failing folder is left with its contents'
T ($clearPart -match 'SetFileInformationByHandle\(h, FileBasicInfoClass' -and $clearPart -match 'WinDispose\(h, child\)' -and $winPart -match 'FileDispositionInfoClass, new byte\[\] \{ 1 \}' -and $winPart -notmatch 'File\.Delete|Directory\.Delete|DeleteFileW|RemoveDirectoryW|SetAttributes\(') 'H3 Windows: read-only is cleared and the item deleted through the same verified handle (FileDispositionInfo); no delete by name anywhere'
$lx = $ns.Substring($ns.IndexOf('// ---------------- Linux'))
T ($lx -match 'O_NOFOLLOW' -and $lx -match 'inos\.Add\(BitConverter\.ToUInt64\(buf, off\)\)' -and $lx -match 's\.Ino != listedIno' -and $lx -match '\(s\.Mode & 0x12\) != 0' -and $lx -cnotmatch 'unlinkat\s*\(|fchmod\s*\(|AT_REMOVEDIR|SameObject|UnixRemove|UnixClear' -and $lx -notmatch 'File\.Delete|Directory\.Delete') 'H3 Linux: relative to the open parent; the opened item must have the inode the listing named; nobody else may write to it; nothing is ever deleted or changed (no unlinkat, no fchmod)'
function Get-CsMember([string]$Src, [string]$Sig) { $m = [regex]::Match($Src, '(?s)' + [regex]::Escape($Sig) + '.*?\n    \}'); if ($m.Success) { return $m.Value } return '' }
$cfW = Get-CsMember $winPart 'static string WinCheckFolder('
$rsW = Get-CsMember $winPart 'static string WinRootSecurityProblem('
$rdW = Get-CsMember $winPart 'static string WinReadSecurity('
$drW = Get-CsMember $winPart 'static void WinDeleteRoot('
$lsW = Get-CsMember $winPart 'static bool WinList('
T ($cfW -match 'CreateFileW\(want, FILE_LIST_DIRECTORY \| FILE_READ_ATTRIBUTES \| READ_CONTROL \| SYNCHRONIZE, FILE_SHARE_READ \| FILE_SHARE_WRITE, IntPtr\.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS \| FILE_FLAG_OPEN_REPARSE_POINT' -and $cfW -notmatch 'FILE_SHARE_DELETE' -and @([regex]::Matches($cfW, 'CreateFileW\(|NtCreateFile\(')).Count -eq 1) 'H3 Windows check: the folder is opened ONCE, as itself (never following a link), without FILE_SHARE_DELETE (it cannot be renamed, moved or deleted while checked)'
T ($cfW -match 'GetFileInformationByHandle\(h, out info\)' -and $cfW -match 'ATTR_REPARSE' -and $cfW -match 'ATTR_DIRECTORY' -and $cfW -match 'string fp = WinFinalPath\(h\)' -and $cfW -match 'string\.Equals\(fp, want' -and $cfW -match 'string sec = WinRootSecurityProblem\(h\)' -and $cfW -match 'WinList\(h, path, info\.Vol, names, attrs, ids\)' -and $cfW -match 'names\.Count != 0' -and $cfW -match 'return WinId\(info\)') 'H3 Windows check: type, real location, owner and access list, emptiness and identity are all read through that one handle'
T ($rsW -match 'WinReadSecurity\(h,' -and $rsW -match 'IsTrustedIn\(ownerText, trusted\)' -and $rsW -match '\(control & SE_DACL_PROTECTED\) == 0' -and $rsW -match 'return EvaluateRootAcl\(acl, trusted\)' -and $rdW -match 'GetSecurityInfo\(h, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION \| DACL_SECURITY_INFORMATION' -and $rdW -match 'GetSecurityDescriptorControl\(sd, out control' -and $rdW -match 'finally \{ LocalFree\(sd\); \}' -and $ns -match 'SE_DACL_PROTECTED = 0x1000') 'H3 Windows check: the top folder must be owned by Administrators/SYSTEM, have inheritance turned off (SE_DACL_PROTECTED) and pass the strict list - the same rules as Get-VoidFolderProtectionProblem, read through the handle'
T ($drW -match 'string rootSec = WinRootSecurityProblem\(h\)' -and $drW.IndexOf('WinRootSecurityProblem(h)') -lt $drW.IndexOf('Hook("after-check"') -and $drW.IndexOf('WinId(info) != expectedId') -lt $drW.IndexOf('WinRootSecurityProblem(h)')) 'H3 Windows cleanup: the top folder must also pass the strict owner/inheritance/list rules through its handle before anything is listed or deleted'
T ($clearPart -match 'if \(!WinList\(dir, dirPath, vol, names, attrs, ids\)\) return false;' -and $lsW -match 'FileIdBothDirectoryRestartInfoClass' -and $lsW -match 'ReadDirBatches\(delegate' -and $lsW -match 'GetFileInformationByHandleEx\(dir, cls' -and $lsW -notmatch 'Delete|Dispose') 'H3 Windows: cleanup and the check share one listing routine, which reads names, attributes and file IDs through the open handle and changes nothing'
$cfL = Get-CsMember $lx 'static string UnixCheckFolder('
$drL = Get-CsMember $lx 'static bool UnixInspectRoot('
T ($cfL -match 'openat\(pfd, leaf, O_RDONLY \| O_DIRECTORY \| O_NOFOLLOW' -and $cfL -match 'Statx\(fd, "", AT_EMPTY_PATH\)' -and $cfL -match 'string loc = UnixFdPath\(fd\)' -and $cfL -match '\(s\.Mode & 0x3F\) != 0' -and $cfL -match 'UnixList\(fd, full, names, inos\)' -and $cfL -match 'return UnixId\(s\)' -and $cfL -notmatch 'unlinkat|fchmod') 'H3 Linux check: one descriptor (O_NOFOLLOW); type, real location (/proc/self/fd), owner, mode 700, emptiness and identity all through it; nothing changed'
T ($drL -match 'string loc = UnixFdPath\(fd\)' -and $drL -match '\(s\.Mode & 0x3F\) != 0' -and $drL.IndexOf('UnixFdPath(fd)') -lt $drL.IndexOf('Hook("after-check"') -and $drL.IndexOf('Hook("after-check"') -lt $drL.IndexOf('UnixInspect(fd,')) 'H3 Linux cleanup: the top folder''s real location and mode 700 are checked through its descriptor before anything below it is inspected'
$layoutSrc = $ns -replace '\bVoidSafeTree\b', 'VoidSafeTreeLayoutCheck' -replace '\bVoidTokenOwner\b', 'VoidTokenOwnerLayoutCheck'
$lcOk = $false; $lcDetail = ''
try {
    $lcTypes = @(Add-Type -TypeDefinition $layoutSrc -PassThru)
    # R3d's reference for the code under test's types (Get-R3LayoutRef): an immutable record, in a variable that cannot be
    # reassigned or removed, of the assembly, the type names Add-Type returned, and the fingerprints of the exact text compiled
    # and of the guard source it was made from
    New-Variable -Name R3LayoutRef -Scope Script -Option Constant -Value ([System.Tuple]::Create($lcTypes[0].Assembly, (@($lcTypes | ForEach-Object { $_.FullName } | Sort-Object -CaseSensitive) -join '|'), [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($layoutSrc))).ToLowerInvariant(), [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($ns))).ToLowerInvariant()))
    $M_ = [Runtime.InteropServices.Marshal]
    $info = [VoidSafeTreeLayoutCheck].GetNestedType('Info'); $basic = [VoidSafeTreeLayoutCheck].GetNestedType('BasicInfo'); $idb = [VoidSafeTreeLayoutCheck].GetNestedType('IdBothDirInfo')
    $oa = [VoidSafeTreeLayoutCheck].GetNestedType('ObjectAttributes'); $us = [VoidSafeTreeLayoutCheck].GetNestedType('UnicodeString')
    $v = @{ InfoSize = $M_::SizeOf([type]$info); Links = $M_::OffsetOf([type]$info, 'Links').ToInt32(); BasicSize = $M_::SizeOf([type]$basic); BasicAttr = $M_::OffsetOf([type]$basic, 'Attr').ToInt32()
            DirAttr = $M_::OffsetOf([type]$idb, 'Attr').ToInt32(); DirNameLen = $M_::OffsetOf([type]$idb, 'NameLength').ToInt32(); DirFileId = $M_::OffsetOf([type]$idb, 'FileId').ToInt32(); DirName = $M_::SizeOf([type]$idb)
            OaSize = $M_::SizeOf([type]$oa); UsSize = $M_::SizeOf([type]$us) }
    $lcOk = ($v.InfoSize -eq 52 -and $v.Links -eq 40 -and $v.BasicSize -eq 40 -and $v.BasicAttr -eq 32 -and $v.DirAttr -eq [VoidSafeTreeLayoutCheck]::DirAttr -and $v.DirNameLen -eq [VoidSafeTreeLayoutCheck]::DirNameLen -and $v.DirFileId -eq [VoidSafeTreeLayoutCheck]::DirFileId -and $v.DirName -eq [VoidSafeTreeLayoutCheck]::DirName -and $v.DirFileId -eq 96 -and $v.DirName -eq 104 -and $v.OaSize -eq 48 -and $v.UsSize -eq 16)
    $lcDetail = "BY_HANDLE_FILE_INFORMATION $($v.InfoSize)/links@$($v.Links); FILE_BASIC_INFO $($v.BasicSize)/attr@$($v.BasicAttr); FILE_ID_BOTH_DIR_INFO attr@$($v.DirAttr) namelen@$($v.DirNameLen) fileid@$($v.DirFileId) name@$($v.DirName); OBJECT_ATTRIBUTES $($v.OaSize); UNICODE_STRING $($v.UsSize) (64-bit)"
} catch { $lcDetail = $_.Exception.Message }
T $lcOk "H3 the Windows structures match Windows' layouts and the offsets the listing is read with: $lcDetail"
T ($ns -match 'FileIdBothDirectoryInfoClass = 10, FileIdBothDirectoryRestartInfoClass = 11' -and $ns -match 'FileDispositionInfoClass = 4' -and $ns -match 'FILE_OPEN = 1, FILE_DIRECTORY_FILE = 0x1, FILE_SYNCHRONOUS_IO_NONALERT = 0x20, FILE_NON_DIRECTORY_FILE = 0x40, FILE_OPEN_FOR_BACKUP_INTENT = 0x4000, FILE_OPEN_REPARSE_POINT = 0x00200000, OBJ_CASE_INSENSITIVE = 0x40' -and $ns -match 'TokenOwner = 4') 'H3 the Windows constants are the documented ones (info classes 10/11/4/0, NtCreateFile FILE_OPEN and options, TokenOwner 4)'

# ---- H3h. The access-list check (pure code, so it runs here on synthetic Windows DACLs) ----
function ConvertTo-SidBytes([string]$Sid) {
    $p = $Sid.Split('-'); $subs = @($p[3..($p.Count - 1)] | ForEach-Object { [uint32]$_ })
    $b = New-Object System.Collections.Generic.List[byte]; $b.Add(1); $b.Add([byte]$subs.Count)
    $auth = [uint64]$p[2]; for ($i = 5; $i -ge 0; $i--) { $b.Add([byte](($auth -shr (8 * $i)) -band 0xFF)) }
    foreach ($x in $subs) { $b.AddRange([BitConverter]::GetBytes([uint32]$x)) }
    return ,$b.ToArray()
}
function New-TestAce([byte]$Type, [byte]$Flags, [uint32]$Mask, [string]$Sid, [byte[]]$Extra = @()) {
    $sb = [byte[]]@((ConvertTo-SidBytes $Sid) + $Extra); $len = 8 + $sb.Length   # $Extra: bytes after the SID (malformed-entry tests)
    $a = New-Object System.Collections.Generic.List[byte]; $a.Add($Type); $a.Add($Flags); $a.AddRange([BitConverter]::GetBytes([uint16]$len)); $a.AddRange([BitConverter]::GetBytes($Mask)); $a.AddRange($sb)
    return ,$a.ToArray()
}
function New-TestAcl([object[]]$Aces, [int]$CountOverride = -1, [byte]$Revision = 2) {
    $body = New-Object System.Collections.Generic.List[byte]; foreach ($x in $Aces) { $body.AddRange([byte[]]$x) }
    $h = New-Object System.Collections.Generic.List[byte]; $h.Add($Revision); $h.Add(0); $h.AddRange([BitConverter]::GetBytes([uint16](8 + $body.Count)))
    $h.AddRange([BitConverter]::GetBytes([uint16]$(if ($CountOverride -ge 0) { $CountOverride } else { $Aces.Count }))); $h.AddRange([BitConverter]::GetBytes([uint16]0)); $h.AddRange($body)
    return ,$h.ToArray()
}
$trustedW = [string[]]@('S-1-5-32-544', 'S-1-5-18')
$FC = [uint32]0x1F01FF; $RX = [uint32]0x1200A9; $MOD = [uint32]0x1301BF
T ((([VoidSafeTree]::SidToString((ConvertTo-SidBytes 'S-1-5-32-544'), 0)) -eq 'S-1-5-32-544') -and ([VoidSafeTree]::SidToString((ConvertTo-SidBytes "$M-1001"), 0)) -eq "$M-1001" -and ([VoidSafeTree]::SidToString((ConvertTo-SidBytes 'S-1-3-4'), 0)) -eq 'S-1-3-4' -and $null -eq [VoidSafeTree]::SidToString([byte[]]@(1, 5, 0), 0)) 'H3 binary SIDs are read correctly (and a truncated one is rejected)'
T ($null -eq [VoidSafeTree]::SidToString([byte[]]@((ConvertTo-SidBytes 'S-1-5-32-544') + [byte[]]@(0, 0, 0, 0)), 0) -and $null -eq [VoidSafeTree]::SidToString([byte[]]@((ConvertTo-SidBytes 'S-1-3-4') + [byte[]]@(0xFF)), 0)) 'H3 a binary SID followed by extra bytes is rejected (its length must match its sub-authority count exactly)'
$aclCases = @(
    @{ D = "the engine's LioTweaks list (SYSTEM full, Administrators full, Users read)"; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-18'), (New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX 'S-1-5-32-545'))); Ok = $true },
    @{ D = 'the test folder list (Administrators, SYSTEM, OWNER RIGHTS read)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $FC 'S-1-5-18'), (New-TestAce 0 3 ([uint32]0x1200A9) 'S-1-3-4'))); Ok = $true },
    @{ D = 'a deny entry for Users (only takes rights away)'; Acl = (New-TestAcl @((New-TestAce 1 0 $MOD 'S-1-5-32-545'), (New-TestAce 0 3 $FC 'S-1-5-32-544'))); Ok = $true },
    @{ D = 'Users may modify'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $MOD 'S-1-5-32-545'))); Ok = $false; Why = 'S-1-5-32-545' },
    @{ D = 'the person''s own account may write'; Acl = (New-TestAcl (,(New-TestAce 0 0 ([uint32]0x2) "$M-1001"))); Ok = $false; Why = "$M-1001" },
    @{ D = 'Everyone has GENERIC_ALL'; Acl = (New-TestAcl (,(New-TestAce 0 0 ([uint32]0x10000000) 'S-1-1-0'))); Ok = $false; Why = 'S-1-1-0' },
    @{ D = 'CREATOR OWNER full control (inherit-only)'; Acl = (New-TestAcl (,(New-TestAce 0 0x0B $FC 'S-1-3-0'))); Ok = $false; Why = 'S-1-3-0' },
    @{ D = 'OWNER RIGHTS may change permissions (WRITE_DAC)'; Acl = (New-TestAcl (,(New-TestAce 0 3 ([uint32]0x40000) 'S-1-3-4'))); Ok = $false; Why = 'S-1-3-4' },
    @{ D = 'Authenticated Users may delete'; Acl = (New-TestAcl (,(New-TestAce 0 0 ([uint32]0x10000) 'S-1-5-11'))); Ok = $false; Why = 'S-1-5-11' },
    @{ D = 'MAXIMUM_ALLOWED for Users'; Acl = (New-TestAcl (,(New-TestAce 0 0 ([uint32]0x02000000) 'S-1-5-32-545'))); Ok = $false; Why = 'S-1-5-32-545' },
    @{ D = 'an object entry type that cannot be checked'; Acl = (New-TestAcl (,(New-TestAce 5 0 $RX 'S-1-5-32-545'))); Ok = $false; Why = 'type 5' },
    @{ D = 'no access list at all (NULL DACL)'; Acl = $null; Ok = $false; Why = 'no access list' },
    @{ D = 'a list claiming more entries than it holds'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) 3); Ok = $false; Why = 'malformed' },
    @{ D = 'an allow entry whose SID (Administrators) is followed by extra bytes'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544' ([byte[]]@(0, 0, 0, 0))))); Ok = $false; Why = 'malformed access entry' },
    @{ D = 'an allow entry whose SID (Users, read) is followed by extra bytes'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX 'S-1-5-32-545' ([byte[]]@(1, 0, 0, 0))))); Ok = $false; Why = 'malformed access entry' },
    @{ D = 'ACL revision 2 (ACL_REVISION)'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 2); Ok = $true },
    @{ D = 'ACL revision 4 (ACL_REVISION_DS)'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 4); Ok = $true },
    @{ D = 'ACL revision 0'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 0); Ok = $false; Why = 'unsupported revision 0' },
    @{ D = 'ACL revision 1'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 1); Ok = $false; Why = 'unsupported revision 1' },
    @{ D = 'ACL revision 3'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 3); Ok = $false; Why = 'unsupported revision 3' },
    @{ D = 'ACL revision 5'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 5); Ok = $false; Why = 'unsupported revision 5' },
    @{ D = 'ACL revision 255'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) -Revision 255); Ok = $false; Why = 'unsupported revision 255' })
foreach ($c in $aclCases) {
    $res = [VoidSafeTree]::EvaluateAcl([byte[]]$c.Acl, $trustedW)
    $ok = if ($c.Ok) { $null -eq $res } else { $null -ne $res -and $res -match [regex]::Escape($c.Why) }
    T $ok "H3 access list: $($c.D) -> $(if ($c.Ok) { 'accepted' } else { 'REFUSED' }) ($res)"
}
# The stricter rule for the top folder itself (what New-VoidProtectedDirectory makes); used by the creation check and by cleanup
$OR = 'S-1-3-4'
$rootCases = @(
    @{ D = 'the folder New-VoidProtectedDirectory makes (Administrators, SYSTEM full; OWNER RIGHTS read, inherited by folders and files)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $FC 'S-1-5-18'), (New-TestAce 0 3 $RX $OR))); Ok = $true },
    @{ D = 'the same plus a deny entry for Everyone (only takes rights away)'; Acl = (New-TestAcl @((New-TestAce 1 0 $MOD 'S-1-1-0'), (New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX $OR))); Ok = $true },
    @{ D = 'plus Users read (accepted INSIDE the tree, never on the top folder)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX $OR), (New-TestAce 0 3 $RX 'S-1-5-32-545'))); Ok = $false; Why = 'gives S-1-5-32-545 access' },
    @{ D = 'CREATOR OWNER read, inherit-only'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX $OR), (New-TestAce 0 0x0B $RX 'S-1-3-0'))); Ok = $false; Why = 'S-1-3-0' },
    @{ D = 'no OWNER RIGHTS entry'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $FC 'S-1-5-18'))); Ok = $false; Why = 'no inherited OWNER RIGHTS' },
    @{ D = 'OWNER RIGHTS inherited by folders only'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 2 $RX $OR))); Ok = $false; Why = 'no inherited OWNER RIGHTS' },
    @{ D = 'OWNER RIGHTS not inherited'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 0 $RX $OR))); Ok = $false; Why = 'no inherited OWNER RIGHTS' },
    @{ D = 'OWNER RIGHTS may modify'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $MOD $OR))); Ok = $false; Why = 'S-1-3-4' },
    @{ D = 'no access list (NULL DACL)'; Acl = $null; Ok = $false; Why = 'no access list' },
    @{ D = 'an object entry type'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX $OR), (New-TestAce 5 0 $RX 'S-1-5-32-545'))); Ok = $false; Why = 'type 5' },
    @{ D = 'a malformed list'; Acl = (New-TestAcl (,(New-TestAce 0 3 $FC 'S-1-5-32-544')) 4); Ok = $false; Why = 'malformed' },
    @{ D = 'OWNER RIGHTS flags 0x03 (object + container inherit)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 0x03 $RX $OR))); Ok = $true },
    @{ D = 'OWNER RIGHTS flags 0x0B (object + container inherit + INHERIT_ONLY)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 0x0B $RX $OR))); Ok = $false; Why = 'no-propagate or inherit-only (flags 0x0B)' },
    @{ D = 'OWNER RIGHTS flags 0x07 (object + container inherit + NO_PROPAGATE_INHERIT)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 0x07 $RX $OR))); Ok = $false; Why = 'no-propagate or inherit-only (flags 0x07)' },
    @{ D = 'a good OWNER RIGHTS entry (0x03) plus a second, inherit-only one (0x0B)'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 0x03 $RX $OR), (New-TestAce 0 0x0B $RX $OR))); Ok = $false; Why = 'flags 0x0B' },
    @{ D = 'an allow entry whose SID is followed by extra bytes'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544' ([byte[]]@(0, 0, 0, 0))), (New-TestAce 0 3 $RX $OR))); Ok = $false; Why = 'malformed access entry' },
    @{ D = 'ACL revision 3'; Acl = (New-TestAcl @((New-TestAce 0 3 $FC 'S-1-5-32-544'), (New-TestAce 0 3 $RX $OR)) -Revision 3); Ok = $false; Why = 'unsupported revision 3' })
foreach ($c in $rootCases) {
    $res = [VoidSafeTree]::EvaluateRootAcl([byte[]]$c.Acl, $trustedW)
    $ok = if ($c.Ok) { $null -eq $res } else { $null -ne $res -and $res -match [regex]::Escape($c.Why) }
    T $ok "H3 top-folder access list: $($c.D) -> $(if ($c.Ok) { 'accepted' } else { 'REFUSED' }) ($res)"
}
# The directory-listing parser (pure code, so it runs here on synthetic FILE_ID_BOTH_DIR_INFO buffers)
# Record layout: NextEntryOffset @0, FileAttributes @56, FileNameLength (bytes) @60, FileId @96, FileName @104
function New-DirRecord([string]$Name, [uint32]$Attr = 0x20, [uint64]$FileId = 0x1234, [int]$NameLenOverride = -1) {
    $nb = [Text.Encoding]::Unicode.GetBytes($Name)
    $r = New-Object System.Byte[] ([int]([math]::Ceiling((104 + $nb.Length) / 8) * 8))
    [BitConverter]::GetBytes([uint32]$Attr).CopyTo($r, 56)
    [BitConverter]::GetBytes([uint32]$(if ($NameLenOverride -ge 0) { $NameLenOverride } else { $nb.Length })).CopyTo($r, 60)
    [BitConverter]::GetBytes([uint64]$FileId).CopyTo($r, 96)
    [Array]::Copy($nb, 0, $r, 104, $nb.Length)
    return ,$r
}
# Joins records into one buffer: each NextEntryOffset is the record's own length, the last one 0, unless $Next overrides (index -> value)
function New-DirBuffer([object[]]$Records, [hashtable]$Next = @{}) {
    $buf = New-Object System.Collections.Generic.List[byte]
    for ($i = 0; $i -lt $Records.Count; $i++) {
        $r = [byte[]]([byte[]]$Records[$i]).Clone()
        $nx = if ($Next.ContainsKey($i)) { [uint32]$Next[$i] } elseif ($i -lt $Records.Count - 1) { [uint32]$r.Length } else { [uint32]0 }
        [BitConverter]::GetBytes($nx).CopyTo($r, 0); $buf.AddRange($r)
    }
    return ,$buf.ToArray()
}
function Invoke-DirParse([byte[]]$Buf, [int]$Len = -1) {
    $n = New-Object 'System.Collections.Generic.List[string]'; $a = New-Object 'System.Collections.Generic.List[uint32]'; $d = New-Object 'System.Collections.Generic.List[string]'
    $res = @{ Problem = $null; Exception = $null; Names = @(); Attrs = @(); Ids = @() }
    try { $res.Problem = [VoidSafeTree]::ParseDirBuffer($Buf, $(if ($Len -ge 0) { $Len } elseif ($Buf) { $Buf.Length } else { 0 }), [uint32]0xABCD, $n, $a, $d) } catch { $res.Exception = $_.Exception.GetType().Name }
    $res.Names = @($n); $res.Attrs = @($a); $res.Ids = @($d)
    return $res
}
$dot = New-DirRecord '.' 0x10 0x5; $dotdot = New-DirRecord '..' 0x10 0x6
$fa = New-DirRecord 'a.txt' 0x20 0x1111; $fsub = New-DirRecord 'sub' 0x10 0x2222
$okBuf = New-DirBuffer @($dot, $dotdot, $fa, $fsub)
$p = Invoke-DirParse $okBuf
T ($null -eq $p.Problem -and -not $p.Exception -and ($p.Names -join ',') -eq 'a.txt,sub' -and ($p.Attrs -join ',') -eq '32,16' -and ($p.Ids -join ',') -eq '0000ABCD:0000000000001111,0000ABCD:0000000000002222') "H3 listing parser: a valid buffer gives every entry except . and .., with its attributes and volume:file-ID ($($p.Names -join ','); $($p.Ids -join ','))"
$p = Invoke-DirParse (New-DirBuffer @($dot, (New-DirRecord ('n' * 255))))
T ($null -eq $p.Problem -and $p.Names.Count -eq 1 -and $p.Names[0].Length -eq 255) 'H3 listing parser: a 255-character name (510 bytes, the NTFS/ReFS maximum) is accepted'
$dirCases = @(
    @{ D = 'a name length of 0'; B = (New-DirBuffer @($dot, (New-DirRecord 'x' -NameLenOverride 0))); Why = 'invalid name length \(0\)' },
    @{ D = 'an odd name length (3 bytes)'; B = (New-DirBuffer @($dot, (New-DirRecord 'xy' -NameLenOverride 3))); Why = 'invalid name length \(3\)' },
    @{ D = 'a name longer than 255 characters (512 bytes)'; B = (New-DirBuffer @($dot, (New-DirRecord ('n' * 256)))); Why = 'invalid name length \(512\)' },
    @{ D = 'a name length far past the buffer (0x7FFFFFFE)'; B = (New-DirBuffer @($dot, (New-DirRecord 'x' -NameLenOverride 0x7FFFFFFE))); Why = 'invalid name length' },
    @{ D = 'a name running past the end of the buffer (the last name is cut off by 4 bytes)'; B = $okBuf; L = $okBuf.Length - 4; Why = 'name running past the end of the buffer' },
    @{ D = 'a buffer shorter than one record header (50 bytes)'; B = $okBuf; L = 50; Why = 'offset 0 is misaligned or truncated' },
    @{ D = 'an empty buffer'; B = $okBuf; L = 0; Why = 'offset 0 is misaligned or truncated' },
    @{ D = 'a NextEntryOffset that is not a multiple of 8 (118)'; B = (New-DirBuffer @($fa, $fsub) @{ 0 = 118 }); Why = 'invalid next-entry offset \(118\)' },
    @{ D = 'a NextEntryOffset smaller than its own record (104, the name needs 10 more bytes)'; B = (New-DirBuffer @($fa, $fsub) @{ 0 = 104 }); Why = 'invalid next-entry offset \(104\)' },
    @{ D = 'a NextEntryOffset past the end of the buffer (65536)'; B = (New-DirBuffer @($fa, $fsub) @{ 0 = 65536 }); Why = 'invalid next-entry offset \(65536\)' },
    @{ D = 'a NextEntryOffset of 0xFFFFFFF8 (would be negative as a signed number)'; B = (New-DirBuffer @($fa, $fsub) @{ 0 = [uint32]4294967288 }); Why = 'invalid next-entry offset \(4294967288\)' },
    @{ D = 'a last record whose NextEntryOffset points exactly at the end of the buffer'; B = (New-DirBuffer @($fa, $fsub) @{ 1 = 112 }); Why = 'is misaligned or truncated' },
    @{ D = "a name with ':' (a stream name)"; B = (New-DirBuffer @($fa, (New-DirRecord 'b.txt:secret'))); Why = 'character no file name may have' },
    @{ D = "a name with '\'"; B = (New-DirBuffer @($fa, (New-DirRecord 'x\y'))); Why = 'character no file name may have' },
    @{ D = "a name with '/'"; B = (New-DirBuffer @($fa, (New-DirRecord 'x/y'))); Why = 'character no file name may have' },
    @{ D = 'a name with a NUL character'; B = (New-DirBuffer @($fa, (New-DirRecord "x$([char]0)y"))); Why = 'character no file name may have' },
    @{ D = 'a length larger than the buffer itself'; B = $okBuf; L = $okBuf.Length + 8; Why = 'buffer is invalid' })
foreach ($c in $dirCases) {
    $p = if ($c.ContainsKey('L')) { Invoke-DirParse $c.B $c.L } else { Invoke-DirParse $c.B }
    T ($null -ne $p.Problem -and $p.Problem -match $c.Why -and -not $p.Exception -and $p.Names.Count -eq 0 -and $p.Ids.Count -eq 0) "H3 listing parser: $($c.D) -> REFUSED, nothing added, no exception ($(if ($p.Exception) { "exception $($p.Exception)" } else { $p.Problem }))"
}
$p = Invoke-DirParse $null 0
T ($p.Problem -match 'buffer is invalid' -and -not $p.Exception) 'H3 listing parser: no buffer at all -> REFUSED, no exception'
# Fuzzing: random buffers and randomly damaged valid buffers never throw, and anything accepted holds only usable names
$rng = New-Object System.Random 20261207; $fz = @{ Runs = 0; Exceptions = 0; Accepted = 0; BadAccepted = 0 }
for ($i = 0; $i -lt 3000; $i++) {
    if ($i % 2) { $b = New-Object System.Byte[] ($rng.Next(0, 700)); $rng.NextBytes($b) }
    else { $b = [byte[]]$okBuf.Clone(); for ($k = 0; $k -lt $rng.Next(1, 6); $k++) { $b[$rng.Next(0, $b.Length)] = [byte]$rng.Next(0, 256) } }
    $p = Invoke-DirParse $b $rng.Next(0, $b.Length + 1)
    $fz.Runs++; if ($p.Exception) { $fz.Exceptions++ }
    if ($null -eq $p.Problem -and -not $p.Exception) { $fz.Accepted++; if (@($p.Names | Where-Object { $_.Length -eq 0 -or $_.IndexOfAny([char[]]@([char]0, '\', '/', ':')) -ge 0 }).Count) { $fz.BadAccepted++ } }
}
T ($fz.Exceptions -eq 0 -and $fz.BadAccepted -eq 0) "H3 listing parser: $($fz.Runs) random or damaged buffers: $($fz.Exceptions) exceptions, $($fz.Accepted) accepted, $($fz.BadAccepted) accepted with an unusable name"
$pdW = Get-CsMember $ns 'public static string ParseDirBuffer('
$rbW = Get-CsMember $ns 'public static string ReadDirBatches('
T ($lsW -match 'string bad = ReadDirBatches\(delegate\(byte\[\] b\)' -and $lsW -match 'GetFileInformationByHandleEx\(dir, cls, b, \(uint\)b\.Length\)' -and $lsW -match 'MaxDirBatches, names, attrs, ids\)' -and $lsW -match 'if \(bad != null\) \{ Problem\(dirPath \+ " could not be listed safely' -and $lsW -notmatch 'Encoding\.Unicode\.GetString|BitConverter\.|ParseDirBuffer' -and $rbW -match 'problem = ParseDirBuffer\(buf, buf\.Length, vol, n, a, d\)' -and $rbW -match 'if \(err == 18\) break;' -and $rbW -match 'batch >= maxBatches' -and $rbW -match 'try \{ err = fetch\(buf\); \}\s+catch \(Exception e\) \{ problem = "the listing stopped' -and $rbW -match 'if \(problem != null\) return problem;\s+names\.Clear\(\); attrs\.Clear\(\); ids\.Clear\(\);\s+names\.AddRange\(n\); attrs\.AddRange\(a\); ids\.AddRange\(d\);\s+done = true;' -and $rbW -match 'finally \{ if \(!done\) \{ names\.Clear\(\); attrs\.Clear\(\); ids\.Clear\(\); \} \}' -and $pdW -match 'off > len - DirName' -and $pdW -match 'nameLen % 2 != 0' -and $pdW -match 'nameLen > DirMaxNameBytes' -and $pdW -match 'nameLen > \(uint\)\(len - off - DirName\)' -and $pdW -match 'next % DirAlign != 0' -and $pdW -match 'next < \(uint\)DirName \+ nameLen' -and $pdW -match 'next > \(uint\)\(len - off\)' -and $pdW -match 'names\.AddRange\(n\)') 'H3 Windows: WinList reads every buffer through ReadDirBatches and ParseDirBuffer (header, name length, name bounds and NextEntryOffset checked before reading); results reach the caller only when every buffer was valid, and are cleared on any failure'
# ReadDirBatches with stand-in buffers (fetch fills the buffer and returns 0, returns a Windows error (18 = no more files), or throws for a text item)
function Invoke-DirBatches([object[]]$Batches, [int]$Max = 100, [switch]$Stale) {
    $script:dbQueue = [System.Collections.Generic.Queue[object]]::new([object[]]$Batches); $script:dbCalls = 0
    $fetch = [Func[[byte[]], int]] { param($b) $script:dbCalls++; if ($script:dbQueue.Count -eq 0) { return 18 }; $x = $script:dbQueue.Dequeue(); if ($x -is [int]) { return $x }; if ($x -is [string]) { throw "simulated failure inside fetch: $x" }; [Array]::Clear($b, 0, $b.Length); [Array]::Copy([byte[]]$x, $b, ([byte[]]$x).Length); return 0 }
    $n = New-Object 'System.Collections.Generic.List[string]'; $a = New-Object 'System.Collections.Generic.List[uint32]'; $d = New-Object 'System.Collections.Generic.List[string]'
    if ($Stale) { $n.Add('stale-entry'); $a.Add(1); $d.Add('stale-id') }
    $res = @{ Problem = $null; Exception = $null }
    try { $res.Problem = [VoidSafeTree]::ReadDirBatches($fetch, [uint32]0xABCD, $Max, $n, $a, $d) } catch { $res.Exception = $_.Exception.GetType().Name }
    $res.Names = @($n); $res.Attrs = @($a); $res.Ids = @($d); $res.Calls = $script:dbCalls
    return $res
}
$batchA = New-DirBuffer @($dot, $dotdot, $fa); $batchB = New-DirBuffer @($fsub, (New-DirRecord 'c.bin' 0x20 0x3333))
$badBatch = New-DirBuffer @($fa, $fsub) @{ 0 = 118 }
$q = Invoke-DirBatches @($batchA, $batchB)
T ($null -eq $q.Problem -and -not $q.Exception -and ($q.Names -join ',') -eq 'a.txt,sub,c.bin' -and $q.Ids.Count -eq 3 -and $q.Calls -eq 3) "H3 listing batches: two valid buffers then 'no more files' give every entry from both ($($q.Names -join ','))"
$q = Invoke-DirBatches @($batchB, (New-DirBuffer (,(New-DirRecord 'z.txt' 0x20 0x4444))))
T ($null -eq $q.Problem -and ($q.Names -join ',') -eq 'sub,c.bin,z.txt') 'H3 listing batches: a shorter later buffer is read only up to its last record (bytes left over from the earlier buffer are never read)'
$q = Invoke-DirBatches @()
T ($null -eq $q.Problem -and $q.Names.Count -eq 0 -and $q.Calls -eq 1) 'H3 listing batches: an empty folder (no more files at once) gives an empty listing'
$q = Invoke-DirBatches @($batchA, $badBatch) -Stale
T ($q.Problem -match 'invalid next-entry offset \(118\)' -and -not $q.Exception -and $q.Names.Count -eq 0 -and $q.Attrs.Count -eq 0 -and $q.Ids.Count -eq 0) "H3 listing batches: a malformed SECOND buffer after a valid first one -> REFUSED and names, attributes and IDs all left EMPTY (no partial listing, earlier contents cleared) ($($q.Problem))"
$q = Invoke-DirBatches @($batchA, 5) -Stale
T ($q.Problem -eq 'Windows error 5' -and $q.Names.Count -eq 0 -and $q.Attrs.Count -eq 0 -and $q.Ids.Count -eq 0) "H3 listing batches: a Windows error on a LATER call -> REFUSED and all three lists left EMPTY ($($q.Problem))"
$q = Invoke-DirBatches @($batchA, 'second call') -Stale
T ($q.Problem -match 'the listing stopped \(.*simulated failure inside fetch: second call' -and -not $q.Exception -and $q.Calls -eq 2 -and $q.Names.Count -eq 0 -and $q.Attrs.Count -eq 0 -and $q.Ids.Count -eq 0) "H3 listing batches: fetch succeeds once, then THROWS on the next call -> REFUSED (no exception escapes) and names, attributes and IDs all EMPTY, earlier contents cleared ($($q.Problem))"
$q = Invoke-DirBatches @('first call') -Stale
T ($q.Problem -match 'the listing stopped' -and -not $q.Exception -and $q.Names.Count -eq 0 -and $q.Attrs.Count -eq 0 -and $q.Ids.Count -eq 0) 'H3 listing batches: fetch throws on the very first call -> REFUSED and all three lists empty'
$q = Invoke-DirBatches @(-1) -Stale
T ($q.Problem -eq 'Windows error -1' -and $q.Names.Count -eq 0) 'H3 listing batches: a failure with no error code is still a failure (lists empty)'
$q = Invoke-DirBatches @($batchA, $batchA, $batchA, $batchA, $batchA) -Max 3 -Stale
T ($q.Problem -match 'did not end after 3 buffers' -and $q.Calls -eq 3 -and $q.Names.Count -eq 0 -and $q.Ids.Count -eq 0) "H3 listing batches: a listing that never ends is refused after the limit, lists empty ($($q.Problem))"
T ([VoidSafeTree]::MaxDirBatches -eq 65536) 'H3 listing batches: real listings are limited to 65536 buffers per folder'
# Windows PowerShell 5.1 compiles Add-Type code as C# 5: compile the helper at C# 5 and look for newer-language errors
$cs5 = @()
try {
    $po = [Microsoft.CodeAnalysis.CSharp.CSharpParseOptions]::new([Microsoft.CodeAnalysis.CSharp.LanguageVersion]::CSharp5)
    $tree = [Microsoft.CodeAnalysis.CSharp.SyntaxFactory]::ParseSyntaxTree($ns, $po, '', $null)
    $refs = [Microsoft.CodeAnalysis.MetadataReference[]]@([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { -not $_.IsDynamic -and $_.Location } | ForEach-Object { [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($_.Location) })
    $comp = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('cs5check', [Microsoft.CodeAnalysis.SyntaxTree[]]@($tree), $refs, [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary))
    $cs5 = @($comp.GetDiagnostics() | Where-Object { $_.Severity -eq 'Error' } | ForEach-Object { "$($_.Id) $($_.GetMessage())" })
} catch { $cs5 = @("could not check: $($_.Exception.Message)") }
T ($cs5.Count -eq 0) "H3 the native helper compiles as C# 5 (what Windows PowerShell 5.1 uses) with no errors ($($cs5 -join ' | '))"
$probe = 'class P { int X => 1; }'
$pt = [Microsoft.CodeAnalysis.CSharp.SyntaxFactory]::ParseSyntaxTree($probe, $po, '', $null)
$pc = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('cs5probe', [Microsoft.CodeAnalysis.SyntaxTree[]]@($pt), $refs, [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary))
T (@($pc.GetDiagnostics() | Where-Object { $_.Id -eq 'CS8026' }).Count -eq 1) 'H3 ... (that check does catch C# 6 code: a probe using a C# 6 feature is rejected)'

# =====================================================================
$out.Add(''); $out.Add('== H3k. Linux cleanup is fail-closed: it never deletes, renames, moves or changes anything')
# =====================================================================
# ---- L1. Source-level check of the Linux cleanup path: the call graph from the shared Delete()'s Linux branch, and every
#      native declaration and native call it can reach, each compared word for word with an explicit allowlist.
#      LIMITATION: this reads the C# SOURCE TEXT. It is not proof about the compiled code or what it does at run time
#      (for example, a call made through reflection or a delegate under another name would not be seen; none exists). ----
$vstSrc = $ns.Substring(0, $ns.IndexOf('public static class VoidTokenOwner'))
$lxOnly = $ns.Substring($ns.IndexOf('// ---------------- Linux'), $ns.IndexOf('public static class VoidTokenOwner') - $ns.IndexOf('// ---------------- Linux'))
# Code without comments and (unless kept) string literals, so a word in a message or a comment is never taken for code
function Get-CsCode([string]$Src, [switch]$KeepStrings) {
    $c = if ($KeepStrings) { $Src } else { [regex]::Replace($Src, '"(?:\\.|[^"\\\n])*"', '""') }
    return [regex]::Replace($c, '//[^\n]*', '')
}
# The argument text of every call  Name( ... )  in Code, with nested parentheses balanced
function Get-CallArgs([string]$Code, [string]$Name) {
    $res = New-Object System.Collections.Generic.List[string]
    foreach ($cm in [regex]::Matches($Code, '(?<![\w.])' + [regex]::Escape($Name) + '\s*\(')) {
        $d = 1; $k = $cm.Index + $cm.Length
        for ($q = $k; $q -lt $Code.Length; $q++) { if ($Code[$q] -eq '(') { $d++ } elseif ($Code[$q] -eq ')') { $d--; if ($d -eq 0) { break } } }
        $res.Add(($Code.Substring($k, $q - $k) -replace '\s+', ' ').Trim())
    }
    return , $res.ToArray()
}
# Every method of VoidSafeTree by name (overloads together): declaration + body, and body only (from its first brace)
$declRx = '(?m)^    (?:public |private |internal )?static (?!extern\b)(?!class\b)[\w<>\[\], ]+?\s+(\w+)\s*\([^;{]*\)\s*\{'
$csMethods = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal)   # C# names are case-sensitive
$csBodies = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal)
foreach ($dm in [regex]::Matches($vstSrc, $declRx)) {
    $depth = 0; $j = $dm.Index + $dm.Length - 1
    for (; $j -lt $vstSrc.Length; $j++) { if ($vstSrc[$j] -eq '{') { $depth++ } elseif ($vstSrc[$j] -eq '}') { $depth--; if ($depth -eq 0) { break } } }
    $nm = $dm.Groups[1].Value; $ob = $dm.Index + $dm.Length - 1
    $csMethods[$nm] = [string]$csMethods[$nm] + $vstSrc.Substring($dm.Index, $j - $dm.Index + 1) + "`n"
    $csBodies[$nm] = [string]$csBodies[$nm] + $vstSrc.Substring($ob, $j - $ob + 1) + "`n"
}
$externRx = '\[DllImport\([^\]]*\)\]\s*(?:public |private |internal )?static extern [\w\[\]<>]+ (\w+)\s*\('
$csExterns = @([regex]::Matches($vstSrc, $externRx) | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
$winExterns = @([regex]::Matches($winPart, $externRx) | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
$winMethods = @([regex]::Matches($winPart, $declRx) | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
$lxMethods = @([regex]::Matches($lxOnly, $declRx) | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
$delBody = [string]$csMethods['Delete']
$linuxBranch = 'else if (Directory.Exists("/proc/self/fd") && SetUnixArch(unixArch)) UnixDeleteRoot(root, expectedRootIdentity ?? "");'
T ($delBody.Contains($linuxBranch) -and (@([regex]::Matches((Get-CsCode $delBody), '\bUnix\w*') | ForEach-Object { $_.Value } | Select-Object -Unique) -join ',') -ceq 'UnixDeleteRoot') "L1 the shared Delete() reaches Linux code only through: $linuxBranch"
# Breadth-first from what that branch calls (and the Problem() its catch calls), following every identifier that names a method
$reach = New-Object System.Collections.Generic.HashSet[string]; $reachExt = New-Object System.Collections.Generic.HashSet[string]
$todo = New-Object System.Collections.Generic.Queue[string]
foreach ($sn in 'SetUnixArch', 'UnixDeleteRoot', 'Problem') { [void]$reach.Add($sn); $todo.Enqueue($sn) }
while ($todo.Count) {
    $code = Get-CsCode ([string]$csMethods[$todo.Dequeue()])
    foreach ($idn in @([regex]::Matches($code, '\b[A-Za-z_]\w*\b') | ForEach-Object { $_.Value })) {
        if ($csExterns -ccontains $idn) { [void]$reachExt.Add($idn) }
        elseif ($csMethods.ContainsKey($idn) -and $reach.Add($idn)) { $todo.Enqueue($idn) }
    }
}
$reachList = @($reach | Sort-Object); $reachExtList = @($reachExt | Sort-Object)
$reachBodiesRaw = (@($reachList | ForEach-Object { Get-CsCode ([string]$csBodies[$_]) -KeepStrings }) -join "`n")
$reachCode = (@($reachList | ForEach-Object { Get-CsCode ([string]$csMethods[$_]) }) -join "`n")
T (@($reachList | Where-Object { $_ -notin $lxMethods -and $_ -notin 'Problem', 'Hook', 'IsTrustedIn' }).Count -eq 0 -and @($reachList | Where-Object { $_ -in $winMethods }).Count -eq 0 -and @($reachExtList | Where-Object { $_ -in $winExterns }).Count -eq 0) "L1 every method reachable from the Linux branch is in the Linux section or one of the shared Problem/Hook/IsTrustedIn; no Windows method or Windows function is reachable (reached: $($reachList -join ', '))"
# (a) Native DECLARATIONS: the allowlist, word for word. These must be the helper's only libc imports, and the Linux
#     section's only native declarations.
$declAllow = @(
    '[DllImport("libc", SetLastError = true)] static extern int openat(int dirfd, string path, int flags, int mode);'
    '[DllImport("libc", SetLastError = true)] static extern int close(int fd);'
    '[DllImport("libc", SetLastError = true)] static extern int statx(int dirfd, string path, int flags, uint mask, byte[] buf);'
    '[DllImport("libc", SetLastError = true)] static extern long syscall(long number, int fd, byte[] buf, long count);'
    '[DllImport("libc")] static extern uint geteuid();'
    '[DllImport("libc", SetLastError = true)] static extern long readlink(string path, byte[] buf, long size);'
)
$libcDecls = @([regex]::Matches($ns, '(?m)^[ \t]*(\[DllImport\("libc"[^\n]*?)[ \t]*$') | ForEach-Object { $_.Groups[1].Value })
$lxDecls = @([regex]::Matches($lxOnly, '(?m)^[ \t]*(\[DllImport[^\n]*?)[ \t]*$') | ForEach-Object { $_.Groups[1].Value })
$allDll = @([regex]::Matches($ns, '\[DllImport\("([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
T ((@($libcDecls | Sort-Object) -join "`n") -ceq (@($declAllow | Sort-Object) -join "`n") -and (@($lxDecls | Sort-Object) -join "`n") -ceq (@($declAllow | Sort-Object) -join "`n") -and $ns -notmatch 'EntryPoint\s*=') "L1 native declarations: the helper's only libc imports, and the Linux section's only native declarations, are exactly the six on the allowlist, word for word, with no EntryPoint renaming (libraries declared anywhere: $($allDll -join ', '))"
T ($reachExtList.Count -ge 1 -and @($reachExtList | Where-Object { $_ -notin 'openat', 'close', 'statx', 'syscall', 'geteuid', 'readlink' }).Count -eq 0) "L1 every native function reachable from the Linux branch is one of the allowlisted six (reached: $($reachExtList -join ', '))"
# (b) Native CALLS: every call the Linux branch can reach, argument text word for word, must be on the allowlist; so must
#     every call of the Statx wrapper (whose flags decide whether a link is followed)
# (a list, not a hashtable: C# names are case-sensitive, so statx and Statx are different entries)
$callAllow = @(
    @{ Fn = 'openat';   Ok = @('AT_FDCWD, parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0',
                               'pfd, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOATIME, 0',
                               'dirfd, name, folder ? (O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOATIME) : (O_PATH | O_NOFOLLOW | O_CLOEXEC), 0') }
    @{ Fn = 'close';    Ok = @('fd', 'pfd') }
    @{ Fn = 'statx';    Ok = @('dirfd, path, flags, 0x7ff, b') }
    @{ Fn = 'readlink'; Ok = @('"/proc/self/fd/" + fd, b, b.Length') }
    @{ Fn = 'syscall';  Ok = @('SYS_getdents64, fd, buf, buf.Length') }
    @{ Fn = 'geteuid';  Ok = @() }
    @{ Fn = 'Statx';    Ok = @('fd, "", AT_EMPTY_PATH', 'dirfd, name, AT_SYMLINK_NOFOLLOW') }
)
foreach ($ca in $callAllow) {
    $calls = Get-CallArgs $reachBodiesRaw $ca.Fn
    $bad = @($calls | Where-Object { $ca.Ok -cnotcontains $_ })
    $unused = @($ca.Ok | Where-Object { $calls -cnotcontains $_ })
    T ($bad.Count -eq 0 -and $unused.Count -eq 0) "L1 native call allowlist, $($ca.Fn): every reachable call is allowlisted and every allowlisted call is present ($($calls.Count) call(s)$(if ($bad.Count) { '; NOT ALLOWED: ' + ($bad -join ' / ') })$(if ($unused.Count) { '; MISSING: ' + ($unused -join ' / ') }))"
}
$callFns = @($callAllow | ForEach-Object { $_.Fn })
T (@($reachExtList | Where-Object { $callFns -cnotcontains $_ }).Count -eq 0) 'L1 ... and no reachable native function is left out of that call allowlist'
# (c) The values those calls pass: every assignment of an open flag, AT_ flag, EPERM or SYS_ number in the Linux section
$asgWant = @('AT_FDCWD=-100', 'AT_SYMLINK_NOFOLLOW=0x100', 'AT_EMPTY_PATH=0x1000', 'O_RDONLY=0', 'O_NONBLOCK=0x800', 'O_CLOEXEC=0x80000', 'O_PATH=0x200000', 'O_NOATIME=0x40000', 'EPERM=1',
             'O_DIRECTORY=0x10000', 'O_NOFOLLOW=0x20000', 'SYS_getdents64=217', 'O_DIRECTORY=0x4000', 'O_NOFOLLOW=0x8000', 'SYS_getdents64=61')
$asgHave = @([regex]::Matches((Get-CsCode $lxOnly), '\b((?:O|AT|SYS)_\w+|EPERM)\s*=(?!=)\s*(-?\w+)') | ForEach-Object { "$($_.Groups[1].Value)=$($_.Groups[2].Value)" })
$suaBody = [string]$csMethods['SetUnixArch']
T ((@($asgHave | Sort-Object) -join ',') -ceq (@($asgWant | Sort-Object) -join ',') -and $suaBody.Contains('if (arch == "X64") { O_DIRECTORY = 0x10000; O_NOFOLLOW = 0x20000; SYS_getdents64 = 217; return true; }') -and $suaBody.Contains('if (arch == "Arm64") { O_DIRECTORY = 0x4000; O_NOFOLLOW = 0x8000; SYS_getdents64 = 61; return true; }') -and $suaBody -match 'return false;\s*\}\s*$' -and $ns -cnotmatch '\bO_(WRONLY|RDWR|CREAT|TRUNC|APPEND|TMPFILE|EXCL)\b') "L1 flag and number values: exactly $($asgWant.Count) assignments (Linux 6.18.44 headers and tables); getdents64 = 217 on x64 and 61 on Arm64, set only in SetUnixArch; no write, create, truncate or append flag exists anywhere in the helper ($($asgHave -join ', '))"
# (d) O_NOATIME on EVERY folder open that is listed - also in the creation check, which is outside the cleanup path -
#     and a refusal of it (EPERM) is reported, never retried without it
$dirOpens = @((Get-CallArgs (Get-CsCode $lxOnly -KeepStrings) 'openat') | Where-Object { $_ -match 'O_DIRECTORY' -and $_ -notmatch '^AT_FDCWD, parent,' })
T ($dirOpens.Count -eq 3 -and @($dirOpens | Where-Object { @([regex]::Matches($_, 'O_DIRECTORY')).Count -ne @([regex]::Matches($_, 'O_NOATIME')).Count }).Count -eq 0 -and @([regex]::Matches($lxOnly, 'e == EPERM \? UnixNoAtimeRefused')).Count -eq 3 -and @((Get-CallArgs (Get-CsCode $lxOnly -KeepStrings) 'openat') | Where-Object { $_ -notmatch '^int dirfd' }).Count -eq 5) 'L1 every folder that is listed is opened with O_NOATIME (cleanup: the top folder and each folder below it; the creation check: its folder); EPERM is reported as "the kernel refused O_NOATIME" and the folder is not inspected; no open is retried'
# (e) Other operations on the path
$forbidden = @([regex]::Matches($reachCode, '(?<![\w.])(unlinkat|unlink|rmdir|renameat2|renameat|rename|fchmodat|fchmod|chmod|fchownat|fchown|lchown|chown|ftruncate|truncate|linkat|link|symlinkat|symlink|mkdirat|mkdir|mknodat|mknod|write|pwrite|open|creat|ioctl|fcntl|utimensat|futimens|utimes|setxattr|fsetxattr|lsetxattr|removexattr|fremovexattr)\s*\(') | ForEach-Object { $_.Groups[1].Value })
$managed = @([regex]::Matches($reachCode, '\b(File|Directory|FileInfo|DirectoryInfo|FileStream|FileSystemInfo|Process|SafeFileHandle)\b(\s*\.\s*\w+)?') | ForEach-Object { $_.Value -replace '\s', '' } | Select-Object -Unique)
T ($forbidden.Count -eq 0 -and $managed.Count -eq 0) "L1 no call that deletes, renames, links, creates, writes or changes permissions, owners, times or attributes is reachable, and no .NET file API ($(@($forbidden + $managed) -join ', '))"
$hookPhases = @([regex]::Matches($reachBodiesRaw, '\bHook\s*\(\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique | Sort-Object)
$prodCallers = (Get-Content -LiteralPath $helpers -Raw) + "`n" + (Get-Content -LiteralPath $compat -Raw)
T (([string]$csMethods['Hook']).Contains('static void Hook(string phase, string path) { if (hook != null) hook(phase, path); }') -and $delBody.Contains('hook = testHook;') -and $gtext.Contains('$h = if ($TestHook) { [Action[string, string]]$TestHook } else { $null }') -and [regex]::Matches($prodCallers, 'Remove-VoidTree ').Count -eq 2 -and $prodCallers -notmatch 'Remove-VoidTree[^\n]*-TestHook' -and ($hookPhases -join ',') -eq 'after-check,before-open') "L1 the hook runs only code a caller passes: Hook() does nothing without one, Remove-VoidTree passes none without -TestHook, and neither production caller passes -TestHook (Linux phases: $($hookPhases -join ', '))"
# (f) The failed-item counter, in the source: UnixDeleteRoot reports directly only the notice (first, before the try) and
#     the summary (last); its catch counts through Fail(). UnixInspectRoot and UnixInspect report NOTHING directly: every
#     failure goes through Fail() (report + count), and every UnixCheck/UnixList call that fails is followed by failed++.
$udr = Get-CsCode ([string]$csBodies['UnixDeleteRoot']) -KeepStrings
$uiq = (Get-CsCode ([string]$csBodies['UnixInspectRoot'])) + "`n" + (Get-CsCode ([string]$csBodies['UnixInspect']))
$ckCalls = @([regex]::Matches($uiq, '\b(UnixCheck|UnixList)\s*\(')).Count
$ckCounted = @([regex]::Matches($uiq, 'if \(!(UnixCheck|UnixList)\([^;{]*\)\) \{ failed\+\+; (return false|return|continue); \}')).Count
T (@([regex]::Matches($udr, '(?<![\w.])Problem\s*\(')).Count -eq 2 -and $udr.IndexOf('Problem(root + " was not deleted: " + UnixNoDeleteReason') -ge 0 -and $udr.IndexOf('Problem(root + " was not deleted: " + UnixNoDeleteReason') -lt $udr.IndexOf('try {') -and $udr.LastIndexOf('Problem(root + ": left in place; "') -gt $udr.IndexOf('catch (Exception e) { stopped = true; Fail(ref failed,') -and @([regex]::Matches($uiq, '(?<![\w.])Problem\s*\(')).Count -eq 0 -and $ckCalls -eq 3 -and $ckCounted -eq 3 -and ([string]$csMethods['Fail']).Contains('static bool Fail(ref int failed, string message) { Problem(message); failed++; return false; }')) "L1 failed-item counter: the ""was not deleted"" notice is reported once, first, and never counted; every inspection failure (top folder and below, and an exception) is reported and counted exactly once; the summary is last ($ckCounted of $ckCalls UnixCheck/UnixList calls counted)"
$out.Add("INFO  L1 reachable from the Linux branch: methods $($reachList -join ', '); native functions $($reachExtList -join ', '); plus Directory.Exists(""/proc/self/fd"") in the branch condition itself")
$out.Add('INFO  L1 is a check of the SOURCE TEXT against an allowlist. It is not proof about the compiled helper or its behaviour at run time.')

# ---- L2. Everything outside the Linux section of the native helper is the reviewed text, and so are the four packages.
#      The guard is 67aae7e8... (never deletes on Linux) with one reviewed change: Get-VoidAttributes checks an item on
#      Linux without following a link (so refusing a link no longer changes the link's access time; L4). Its shared C#,
#      Windows C# and VoidTokenOwner sections are byte-identical to the working copy f799575a...; its PowerShell outside
#      the native helper is the reviewed text below. The code with every comment removed must match too. ----
function Get-TextSha([string]$Text) { return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text))).ToLowerInvariant() }
function Get-CsNoCommentsSha([string]$Text) { return Get-TextSha ((@(([regex]::Replace($Text, '//[^\n]*', '')) -split "`n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_ -ne '' })) -join "`n") }
function Get-PsNoCommentsSha([string]$Text) { $tk = $null; $pe = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tk, [ref]$pe); return Get-TextSha ((@($tk | Where-Object { $_.Kind -notin 'Comment', 'NewLine', 'LineContinuation', 'EndOfInput' } | ForEach-Object { $_.Text })) -join "`n") }
$iW = $ns.IndexOf('// ---------------- Windows'); $iL = $ns.IndexOf('// ---------------- Linux'); $iT = $ns.IndexOf('public static class VoidTokenOwner')
$psPart = $gtext.Replace($ns, '')
$secs = @(
    @{ D = 'the shared C# (usings and VoidSafeTree up to the Windows section)'; Have = (Get-TextSha $ns.Substring(0, $iW)); Ok = @('dd93afdc5a6b4c6301bcde8730163509f68528054ff6cdc8590374433df9c76d', '1889b22f9ddff4c07255f433aa7999b516fdfe0cdbc06d7cc58a4e2a2ead4438'); Code = (Get-CsNoCommentsSha $ns.Substring(0, $iW)); CodeWant = '77108542ce3cf9e51f107b7cdc32136dfcecd2da7b55ccd8beb0f82c43a0e3b1' }
    @{ D = 'the Windows C# section'; Have = (Get-TextSha $ns.Substring($iW, $iL - $iW)); Ok = @('f24bda3be289031e02f1951fec230bb4bada59a550bba31d397da1182fdeaa51'); Code = ''; CodeWant = '' }
    @{ D = 'the VoidTokenOwner C# class'; Have = (Get-TextSha $ns.Substring($iT)); Ok = @('0dabc4f4778d28cd6776d10a589b35c916175a44dfd71f11b297c58ea435693d'); Code = ''; CodeWant = '' }
    @{ D = 'IsolationGuard.ps1 outside the native helper (all PowerShell)'; Have = (Get-TextSha $psPart); Ok = @('dca55225eea060e91f77c9528cd1c079ea6c524422abe792b4924e503b34e490'); Code = (Get-PsNoCommentsSha $psPart); CodeWant = '8878c3c54d93e5f7cead1b0ddca3fe3b61858f0620f0c1c440f409ad680c1546' }
)
foreach ($sc in $secs) { T ($sc.Ok -ccontains $sc.Have -and $sc.Code -ceq $sc.CodeWant) "L2 $($sc.D) is the reviewed text$(if ($sc.Ok.Count -gt 1) { ' (or differs only by the documentation-only change)' }) (sha256 $($sc.Have)$(if ($sc.Code) { "; without comments $($sc.Code)" }))" }
$pkgs = [ordered]@{
    'Void-Optimizer.zip'    = '877df678531e6c0fbc5ad0b2a50523b4f9487583508e5746e269f16c4cb503e9'
    'Void-FPS-Boost.zip'    = '009ef6644ac75df8b260808222d744d78791e0e5832cf45e31d86edb4bdff6dc'
    'Void-Zero-Delay.zip'   = 'd09400e6f811f906c37059bbee8ae3f2763a6ced79f969a55785979e972b098b'
    'Void-Ping-Reducer.zip' = '99ef1776f3f4d44d7cb6553456fc5137770069a92a22751f38d57f69c0131c68'
}
foreach ($k in $pkgs.Keys) { $pf2 = Join-Path $here "../dist/$k"; $ph = if (Test-Path -LiteralPath $pf2) { (Get-FileHash -LiteralPath $pf2 -Algorithm SHA256).Hash.ToLowerInvariant() } else { 'missing' }; T ($ph -eq $pkgs[$k]) "L2 package $k is unchanged (sha256 $ph)" }

# ---- L3. A real tree with every kind of entry: nothing in it, or behind its links, changes - access times included ----
# Control: does this file system update a folder's access time when it is listed (relatime or strictatime)? If it does
# not (noatime), the access-time part of L3 to L7 cannot detect anything here and is reported NOT TESTED.
$ctl3 = Join-Path $work 'l3-atime-control'; New-Item -ItemType Directory $ctl3 -Force | Out-Null; Set-Content (Join-Path $ctl3 'f') 'x'
[void](Invoke-Tool '/usr/bin/touch' @('-c', '-h', '-a', '-d', '@978307200', '--', $ctl3)); $ctlA0 = [HarnessHash]::LStat($ctl3).ASec
$null = @([IO.Directory]::GetFileSystemEntries($ctl3)); $ctlA1 = [HarnessHash]::LStat($ctl3).ASec
$atimeVisible = ($ctlA0 -ne $ctlA1)
# READING a file, each time after setting its access time: through HarnessHash (O_NOATIME, what the baselines use) and with
# a plain read (no O_NOATIME), to show that the baseline's way of reading leaves access times alone
$ctlF = Join-Path $ctl3 'f'
[void](Invoke-Tool '/usr/bin/touch' @('-c', '-h', '-a', '-d', '@978307200', '--', $ctlF)); $ctlF0 = [HarnessHash]::LStat($ctlF).ASec
$ctlFacts = Get-FileFacts $ctlF; $ctlF1 = [HarnessHash]::LStat($ctlF).ASec
[void](Invoke-Tool '/usr/bin/touch' @('-c', '-h', '-a', '-d', '@978307200', '--', $ctlF)); $null = [IO.File]::ReadAllBytes($ctlF); $ctlF2 = [HarnessHash]::LStat($ctlF).ASec
T ($ctlFacts -notmatch 'unreadable' -and $ctlF0 -eq 978307200 -and $ctlF1 -eq $ctlF0) "L3 control: hashing a file through HarnessHash (O_NOATIME) leaves its access time unchanged ($ctlF0 -> $ctlF1)"
$out.Add("INFO  L3 control: a plain read of the same file after setting its access time $(if ($ctlF0 -ne $ctlF2) { "changed it ($ctlF0 -> $ctlF2)" } else { 'did not change it either' }); the baseline still lists BEFORE setting the sentinel access times, because listing a folder can change its access time")
if ($atimeVisible) { $out.Add("INFO  L3 control: listing a folder WITHOUT O_NOATIME changed its access time here ($ctlA0 -> $ctlA1), so the access-time checks below can detect a listing that changes it") }
else { $out.Add("NOT TESTED  L3-L7 access times: listing a folder without O_NOATIME did not change its access time on this file system (likely mounted noatime); the access-time part of these checks proves nothing here") }
$l3 = New-VoidTempFolder; $l3p = $l3.Path
$l3out = Join-Path $work 'l3-outside'; New-Item -ItemType Directory (Join-Path $l3out 'dir') -Force | Out-Null
Set-Content (Join-Path $l3out 'dir/precious.txt') 'keep'; Set-Content (Join-Path $l3out 'file.txt') 'keep'; Set-Content (Join-Path $l3out 'hard.txt') 'keep'
New-Item -ItemType Directory (Join-Path $l3p 'a/b/c'), (Join-Path $l3p 'empty') -Force | Out-Null
Set-Content (Join-Path $l3p 'a/b/c/deep.txt') 'x'; Set-Content (Join-Path $l3p 'top.txt') 'x'; Set-Content (Join-Path $l3p '.hidden') 'x'
$l3ro = Join-Path $l3p 'a/readonly.txt'; Set-Content $l3ro 'x'; [IO.File]::SetUnixFileMode($l3ro, [IO.UnixFileMode]0x124)
New-Item -ItemType SymbolicLink -Path (Join-Path $l3p 'a/dirlink') -Target (Join-Path $l3out 'dir') | Out-Null
New-Item -ItemType SymbolicLink -Path (Join-Path $l3p 'filelink') -Target (Join-Path $l3out 'file.txt') | Out-Null
New-Item -ItemType HardLink -Path (Join-Path $l3p 'hardlink.txt') -Target (Join-Path $l3out 'hard.txt') | Out-Null
& mkfifo (Join-Path $l3p 'pipe')
Set-Content (Join-Path $l3p 'foreign.txt') 'x'; & chown 4321 (Join-Path $l3p 'foreign.txt')
Set-Content (Join-Path $l3p 'shared.txt') 'x'; [IO.File]::SetUnixFileMode((Join-Path $l3p 'shared.txt'), [IO.UnixFileMode]0x1B6)
$l3base = New-TreeBaseline $l3p, $l3out
$l3del = Remove-VoidTree $l3p -ExpectedIdentity $l3.Identity
$l3same = Test-TreeUnchanged $l3base
$l3j = @($l3del.Problems) -join ' | '
T (Test-NotDeleted $l3del $l3p) "L3 a full tree: Ok = false, and the first problem says the folder was not deleted because deletion is intentionally disabled on Linux ($(@($l3del.Problems)[0]))"
T ($l3same -and $l3base.MetaStable) 'L3 ... every entry in the tree and behind its links is identical before and after: path, type, inode, link count, mode, owner, size, access, modify, change and birth times, and the SHA-256 of every file (no folder''s access time changed although every folder was listed)'
T ($l3j -match 'a/dirlink is a link' -and $l3j -match 'filelink is a link' -and $l3j -match 'hardlink\.txt has 2 hard links' -and $l3j -match 'pipe is not a regular file or folder' -and $l3j -match 'foreign\.txt is owned by uid 4321' -and $l3j -match 'shared\.txt can be changed by other accounts' -and @($l3del.Problems).Count -eq 8 -and (Test-SummaryAgrees $l3del 4 4 'inspected read-only') -and @($l3del.Problems)[-1] -match '; 6 item\(s\) failed a check') "L3 ... every problem is reported once, and the summary agrees: 4 folders and 4 files passed, 6 items failed a check, matching the 6 problems listed ($l3j)"

# ---- L4. Every refusal of the top folder: Ok = false with the reason, nothing changed ----
$l4a = New-VoidTempFolder; Set-Content (Join-Path $l4a.Path 'f.txt') 'x'; [IO.File]::SetUnixFileMode($l4a.Path, [IO.UnixFileMode]0x1E8)
$l4b = New-VoidTempFolder; Set-Content (Join-Path $l4b.Path 'f.txt') 'x'; & chown 4321 $l4b.Path
$l4link = Join-Path $work 'l4-temp-via-link'; New-Item -ItemType SymbolicLink -Path $l4link -Target $tr | Out-Null
$l4top = Join-Path $work 'l4-top-link'; New-Item -ItemType SymbolicLink -Path $l4top -Target $l3p | Out-Null
$realInitL4 = ${function:Initialize-VoidNative}
$l4cases = @(
    @{ D = 'without the recorded identity'; State = 'not inspected'; Root = $l3p; Snap = @($l3p, $l3out); Reason = $true; Want = 'identity recorded when it was created was not given'; Run = { Remove-VoidTree $l3p } },
    @{ D = 'with a different identity'; State = 'not inspected'; Root = $l3p; Snap = @($l3p, $l3out); Reason = $true; Want = 'is not the folder this run created'; Run = { Remove-VoidTree $l3p -ExpectedIdentity '0:0:1' } },
    @{ D = 'reached through a linked parent folder'; State = 'not inspected'; Root = (Join-Path $l4link ([IO.Path]::GetFileName($l3p))); Snap = @($l3p, $l3out); Reason = $true; Want = 'is really at'; Run = { Remove-VoidTree (Join-Path $l4link ([IO.Path]::GetFileName($l3p))) -ExpectedIdentity $l3.Identity } },
    @{ D = 'given as a link to it'; State = 'not inspected'; Root = $l4top; Snap = @($l3p, $l3out, $l4top); Reason = $true; Want = 'could not be opened safely|identity recorded'; Run = { Remove-VoidTree $l4top -ExpectedIdentity $l3.Identity } },
    @{ D = 'readable by others (mode 750)'; State = 'not inspected'; Root = $l4a.Path; Snap = @($l4a.Path); Reason = $true; Want = 'can be used by other accounts \(mode 750\)'; Run = { Remove-VoidTree $l4a.Path -ExpectedIdentity $l4a.Identity } },
    @{ D = 'owned by another account'; State = 'not inspected'; Root = $l4b.Path; Snap = @($l4b.Path); Reason = $true; Want = 'owned by uid 4321'; Run = { Remove-VoidTree $l4b.Path -ExpectedIdentity $l4b.Identity } },
    @{ D = 'with a test hook that throws mid-inspection'; State = 'inspection stopped early'; Root = $l3p; Snap = @($l3p, $l3out); Reason = $true; Want = 'inspection stopped \('; Run = { Remove-VoidTree $l3p -ExpectedIdentity $l3.Identity -TestHook { param($Phase, $P) if ($Phase -eq 'after-check') { throw 'simulated failure during inspection' } } } },
    @{ D = 'on an unsupported processor type'; State = ''; Root = $l3p; Snap = @($l3p, $l3out); Reason = $false; Want = 'only available on Windows and on Linux \(x64 or Arm64\); nothing was deleted'; Run = { @{ Ok = $false; Problems = @([VoidSafeTree]::Delete($l3p, [string[]]@([VoidSafeTree]::UnixEuid()), 'Mips', $l3.Identity, $null)) } } },
    @{ D = 'when the native helper cannot be loaded'; State = ''; Root = $l3p; Snap = @($l3p, $l3out); Reason = $false; Want = 'could not be loaded \(simulated\); nothing was deleted'; Run = { Set-Item function:script:Initialize-VoidNative { 'the safe-delete helper could not be loaded (simulated)' }; try { Remove-VoidTree $l3p -ExpectedIdentity $l3.Identity } finally { Set-Item function:script:Initialize-VoidNative $realInitL4 } } }
)
foreach ($c in $l4cases) {
    $b4 = New-TreeBaseline $c.Snap
    $r4 = & $c.Run
    $same4 = Test-TreeUnchanged $b4
    $pj4 = @($r4.Problems) -join ' | '
    $first4 = if ($c.Reason) { Test-NotDeleted $r4 $c.Root } else { -not $r4.Ok -and @($r4.Problems).Count -ge 1 }
    # Linux code ran: notice, exactly ONE counted failure (the top folder's), summary. No Linux code ran: no notice, no summary.
    $count4 = if ($c.Reason) { $su4 = Get-InspectSummary $r4; (Test-SummaryAgrees $r4 -State $c.State) -and $su4.Failed -eq 1 -and @($r4.Problems).Count -eq 3 } else { -not (Get-InspectSummary $r4) -and @($r4.Problems | Where-Object { ([string]$_).Contains($script:NoDeleteReason) }).Count -eq 0 }
    T ($first4 -and $pj4 -match $c.Want -and $count4 -and $same4) "L4 the top folder $($c.D): Ok = false$(if ($c.Reason) { ", the notice first (not counted), exactly 1 counted failure, summary '$($c.State)'" } else { ', no Linux notice or summary (no Linux code ran)' }), and nothing changed, access times included ($pj4)"
}
T (@($l4cases | Where-Object { -not $_.Reason }).Count -eq 2) 'L4 ... the only two refusals that do not carry the Linux reason are the ones where no Linux code runs at all (unsupported processor; helper not loaded); both say nothing was deleted'

# ---- L5. A Linux folder that exists is never Ok. The ONE explicit exception: a path where nothing exists at all may be
#      Ok = true, because there is nothing to clean up (decided by Remove-VoidTree's unchanged PowerShell). ----
T (([string]$csMethods['UnixDeleteRoot']) -match '\{\s*Problem\(root \+ " was not deleted: " \+ UnixNoDeleteReason \+ "; it is left in place"\);' -and $delBody.Contains('catch (Exception e) { Problem(') -and $gtext.Contains('return @{ Ok = ($p.Count -eq 0); Problems = $p }')) 'L5 UnixDeleteRoot''s first statement adds the "not deleted" problem, before any inspection (so an early return or an exception cannot drop it), and Remove-VoidTree is Ok only with no problems'
$l5 = New-VoidTempFolder
$l5del = Remove-VoidTree $l5.Path -ExpectedIdentity $l5.Identity
T ((Test-NotDeleted $l5del $l5.Path) -and @($l5del.Problems).Count -eq 2 -and (Test-SummaryAgrees $l5del 0 0 'inspected read-only') -and (Get-InspectSummary $l5del).Failed -eq 0 -and [IO.Directory]::Exists($l5.Path)) "L5 even an EMPTY folder that passes every check: Ok = false, the reason first, the folder left ($(@($l5del.Problems) -join ' | '))"
# The notice is NOT an inspection failure: the clean folder above has two lines (notice, summary) and 0 counted failures;
# the same folder with a wrong identity has three (notice, the top folder's failure, summary) and exactly 1
$l5w = Remove-VoidTree $l5.Path -ExpectedIdentity '0:0:1'; $l5ws = Get-InspectSummary $l5w
T ((Test-NotDeleted $l5w $l5.Path) -and (Test-SummaryAgrees $l5w 0 0 'not inspected') -and $l5ws.Failed -eq 1 -and @($l5w.Problems).Count -eq 3 -and @($l5w.Problems)[1] -match 'is not the folder this run created' -and (Get-InspectSummary $l5del).Failed -eq 0) "L5 the ""was not deleted"" notice is not counted as a failure: a clean folder reports 0 failures in 2 lines; a refused top folder reports exactly 1 failure in 3 lines ($(@($l5w.Problems) -join ' | '))"
$l5gone = Join-Path $work ('never-created-' + [guid]::NewGuid())
$l5m = Remove-VoidTree $l5gone -ExpectedIdentity '1:2:3'
T ($l5m.Ok -eq $true -and @($l5m.Problems).Count -eq 0 -and -not (Get-Item -LiteralPath $l5gone -Force -ErrorAction SilentlyContinue)) 'L5 EXPLICIT EXCEPTION (kept on purpose): a path where nothing exists at all returns Ok = true without calling the helper - there is nothing to clean up'
$l5dang = Join-Path $work 'l5-dangling-link'; New-Item -ItemType SymbolicLink -Path $l5dang -Target (Join-Path $work ('nowhere-' + [guid]::NewGuid())) | Out-Null
$l5file = Join-Path $work 'l5-a-file'; Set-Content $l5file 'x'
foreach ($c5 in @(@($l5dang, 'a link whose target does not exist'), @($l5file, 'a regular file'))) {
    $r5 = Remove-VoidTree $c5[0] -ExpectedIdentity '1:2:3'
    T ((Test-NotDeleted $r5 $c5[0]) -and (Get-Item -LiteralPath $c5[0] -Force -ErrorAction SilentlyContinue)) "L5 ... the exception covers ONLY a path where nothing exists: $($c5[1]) at the path is something, so Ok = false with the reason, and it is left ($(@($r5.Problems) -join ' | '))"
}

# ---- L6. A concurrent racer swaps names while cleanup runs: nothing is ever deleted (finite evidence only, not proof) ----
# L6's racer script is held in memory and given to /usr/bin/bash with -c: no file sits between writing it and running it
$racerText = ((@(
    '#!/bin/bash'
    '# racer.sh <tree> <mode> <outside> <log> <rounds>: renames and creates names inside <tree>; never deletes anything'
    't="$1"; mode="$2"; o="$3"; log="$4"; n="$5"'
    'for ((i = 1; i <= n; i++)); do'
    '  case "$mode" in'
    '    file)     mv -T -- "$t/a/f" "$t/a/f-$i" && echo "$t/a/f-$i" >> "$log" && printf "r%s" "$i" > "$t/a/f" ;;'
    '    dirlink)  mv -T -- "$t/a/d" "$t/a/d-$i" && echo "$t/a/d-$i" >> "$log" && if (( i % 2 )); then ln -s -- "$o" "$t/a/d"; else mkdir -- "$t/a/d"; fi ;;'
    '    hardlink) mv -T -- "$t/a/f" "$t/a/f-$i" && echo "$t/a/f-$i" >> "$log" && if (( i % 2 )); then ln -- "$o" "$t/a/f"; else printf "r%s" "$i" > "$t/a/f"; fi ;;'
    '    dirswap)  mv -T -- "$t/a" "$t/a-$i" && echo "$t/a-$i" >> "$log" && mkdir -- "$t/a" && printf "r%s" "$i" > "$t/a/g" ;;'
    '  esac'
    'done'
    'echo done >> "$log"'
) -join "`n") + "`n")
$l6Rounds = 200; $l6Swaps = 1000
foreach ($mode in 'file', 'dirlink', 'hardlink', 'dirswap') {
    $rt6 = New-VoidTempFolder; $rp6 = $rt6.Path
    New-Item -ItemType Directory (Join-Path $rp6 'a/d') -Force | Out-Null; Set-Content (Join-Path $rp6 'a/f') 'start'; Set-Content (Join-Path $rp6 'a/g') 'start'
    $od6 = Join-Path $work "l6-outside-$mode"; New-Item -ItemType Directory $od6 -Force | Out-Null; $of6 = Join-Path $od6 'precious.txt'; Set-Content $of6 'keep'
    $target6 = if ($mode -eq 'dirlink') { $od6 } else { $of6 }
    $log6 = Join-Path $work "l6-$mode.log"; [IO.File]::WriteAllText($log6, '')
    $facts6 = Get-FileFacts $of6; $base6 = if ($mode -ne 'hardlink') { New-TreeBaseline $od6 } else { $null }
    $psi6 = [System.Diagnostics.ProcessStartInfo]::new('/usr/bin/bash'); foreach ($a6 in '-c', $racerText, 'racer.sh', $rp6, $mode, $target6, $log6, [string]$l6Swaps) { $psi6.ArgumentList.Add($a6) }
    $psi6.UseShellExecute = $false
    $proc6 = [Diagnostics.Process]::Start($psi6)
    $res6 = New-Object System.Collections.Generic.List[object]; $during6 = 0
    for ($k6 = 0; $k6 -lt $l6Rounds; $k6++) { $live6 = -not $proc6.HasExited; $res6.Add((Remove-VoidTree $rp6 -ExpectedIdentity $rt6.Identity)); if ($live6) { $during6++ } }
    if (-not $proc6.WaitForExit(300000)) { $proc6.Kill() }
    $log6Lines = @(Get-Content -LiteralPath $log6 | Where-Object { $_ })
    $moved6 = @($log6Lines | Where-Object { $_ -ne 'done' })
    $missing6 = @($moved6 | Where-Object { -not (Get-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue) })
    $finals6 = switch ($mode) { 'file' { @('a/f', 'a/d', 'a/g') } 'dirlink' { @('a/f', 'a/d', 'a/g') } 'hardlink' { @('a/f', 'a/d', 'a/g') } 'dirswap' { @('a', 'a/g') } }
    $finalMissing6 = @($finals6 | Where-Object { -not (Get-Item -LiteralPath (Join-Path $rp6 $_) -Force -ErrorAction SilentlyContinue) })
    $okTrue6 = @($res6 | Where-Object { $_.Ok }).Count; $noReason6 = @($res6 | Where-Object { -not (Test-NotDeleted $_ $rp6) }).Count
    $disagree6 = @($res6 | Where-Object { -not (Test-SummaryAgrees $_) }).Count
    T ($res6.Count -eq $l6Rounds -and $okTrue6 -eq 0 -and $noReason6 -eq 0 -and $disagree6 -eq 0) "L6 racer '$mode': all $($res6.Count) cleanups returned Ok = false with the reason first, and every summary's failed count matched its problems ($okTrue6 Ok, $noReason6 without the reason, $disagree6 disagreeing)"
    T ($log6Lines -contains 'done' -and $moved6.Count -eq $l6Swaps -and $missing6.Count -eq 0 -and $finalMissing6.Count -eq 0) "L6 racer '$mode': the racer finished all $l6Swaps swaps, and every name it moved aside ($($moved6.Count)) and every current name still exists - nothing was deleted ($($missing6.Count + $finalMissing6.Count) missing)"
    $linksMade6 = if ($mode -eq 'hardlink') { [math]::Ceiling($l6Swaps / 2) } else { 0 }
    $nlink6 = [int][HarnessHash]::LStat($of6).Nlink
    T ((Get-FileFacts $of6) -eq $facts6 -and $nlink6 -eq 1 + $linksMade6 -and ($mode -eq 'hardlink' -or (Test-TreeUnchanged $base6))) "L6 racer '$mode': the outside $(if ($mode -eq 'dirlink') { 'folder' } else { 'file' }) is unchanged (inode, mode, owner, size, time, SHA-256; link count $nlink6 = 1 + the $linksMade6 the racer itself made)"
    $kinds6 = [ordered]@{}
    foreach ($pr6 in @($res6 | ForEach-Object { @($_.Problems) | Select-Object -Skip 1 })) {
        $kd6 = switch -Regex ($pr6) { ': left in place; (inspected read-only|not inspected|inspection stopped early); ' { 'summary'; break } 'is not the item its folder listed' { 'not the listed item'; break } 'could not be opened safely' { 'could not be opened'; break } 'is a link' { 'link'; break } 'hard links' { 'hard links'; break } 'could not be checked' { 'could not be checked'; break } 'could not be listed' { 'could not be listed'; break } 'no longer a folder|not a regular file' { 'type changed'; break } 'inspection stopped' { 'inspection stopped'; break } default { 'other' } }
        $kinds6[$kd6] = 1 + [int]$kinds6[$kd6]
    }
    $out.Add("INFO  L6 racer '$mode' (evidence only, not proof): $during6 of $l6Rounds cleanups started while the racer was still running; problems seen: $(@($kinds6.Keys | ForEach-Object { "$_ x$($kinds6[$_])" }) -join ', ')")
}

# ---- L7. Files are opened O_PATH: a file replaced just before it is opened by a named pipe, a link or a hard link to an
#      outside file is never read, written, followed or waited on (a blocking open of the pipe would hang this test) ----
$l7out = Join-Path $work 'l7-outside.txt'; Set-Content $l7out 'keep'
foreach ($kind in 'fifo', 'symlink', 'hardlink') {
    $t7 = (New-VoidTempFolder).Path; $x7 = Join-Path $t7 'x.txt'; Set-Content $x7 'ours'; Set-Content (Join-Path $t7 'y.txt') 'ours'
    $facts7 = Get-FileFacts $l7out; $links7 = [int][HarnessHash]::LStat($l7out).Nlink
    $script:l7 = @{ Kind = $kind; At = $x7; Done = $false; Out = $l7out }
    $del7 = Remove-TestTree $t7 -TestHook { param($Phase, $P) if (-not $script:l7.Done -and $Phase -eq 'before-open' -and $P -eq $script:l7.At) { $script:l7.Done = $true; [IO.File]::Move($P, "$P-orig"); switch ($script:l7.Kind) { 'fifo' { & mkfifo $P } 'symlink' { New-Item -ItemType SymbolicLink -Path $P -Target $script:l7.Out | Out-Null } 'hardlink' { New-Item -ItemType HardLink -Path $P -Target $script:l7.Out | Out-Null } } } }
    $now7 = Get-Item -LiteralPath $x7 -Force -ErrorAction SilentlyContinue
    T ($script:l7.Done -and (Test-NotDeleted $del7 $t7) -and (@($del7.Problems) -join ' ') -match 'x\.txt is not the item its folder listed' -and $now7 -and (Test-Path -LiteralPath "$x7-orig") -and (Test-Path -LiteralPath (Join-Path $t7 'y.txt')) -and (Get-FileFacts $l7out) -eq $facts7 -and [int][HarnessHash]::LStat($l7out).Nlink -eq $links7 + $(if ($kind -eq 'hardlink') { 1 } else { 0 })) "L7 a file replaced by a $kind just before it is opened: the call returned, the replacement is refused and left, the moved original and the other file are left, the outside file is unchanged ($(@($del7.Problems) -join ' | '))"
}

# ---- L8. The compatibility run's report on Linux ----
$r8 = Invoke-Run
$cf8 = @($r8.Results | Where-Object { $_.Check -eq 'CLEANUP temporary folder' })
$lines8 = @(((Get-ReportText $r8 $r8.Files[1]) -split "`n") | Where-Object { $_ -match 'CLEANUP temporary folder' })
T ($cf8.Count -eq 1 -and $cf8[0].Ok -eq $false -and $lines8.Count -eq 1 -and $lines8[0].StartsWith('FAIL  CLEANUP temporary folder  ') -and $lines8[0] -like "*not fully removed: * was not deleted: $script:NoDeleteReason*" -and $lines8[0] -like '*; it is left in place*' -and [IO.Directory]::Exists($r8.Tmp)) "L8 a simulated compatibility run reports exactly ONE CLEANUP temporary folder line: a FAIL naming the folder and saying deletion is intentionally disabled on Linux; the folder is still there ($($lines8 -join ' / '))"

# ---- L10. Wording ----
$reasonWant = 'deletion is intentionally disabled on Linux: Linux has no system call that deletes an object only while a given name still refers to it, so a name could be swapped for another object between checking and deleting; to avoid ever deleting a replacement, nothing is deleted on Linux'
T ([VoidSafeTree]::UnixNoDeleteReason -ceq $reasonWant) "L10 the reason every Linux cleanup reports is exactly: $reasonWant"
T ((Get-CsCode $lxOnly) -cnotmatch 'unlinkat|fchmod|AT_REMOVEDIR|SameObject|UnixRemove|UnixClear|Directory\.Delete|File\.Delete' -and $lxOnly.Contains('On Linux this helper NEVER deletes, renames, moves or changes anything.')) 'L10 the Linux section says it never deletes, and no deleting code or name is left in it'
$docsDone = $gtext.Contains('# ---------------- link-safe cleanup (native helper) ----------------') -and $gtext.Contains('// Cleans up the folder tree at root.') -and $gtext.Contains('# Cleans up a folder tree with the native helper')
if ($docsDone) { T ($gtext -notmatch 'a name is removed only if it still refers to the checked object' -and $gtext -notmatch '// Deletes the folder tree at root\.') 'L10 the documentation-only change is applied: the shared Delete() comment, the Remove-VoidTree comments and the cleanup comment block say Linux never deletes' }
else { $out.Add('INFO  L10 the documentation-only change (docs.diff) is NOT applied: the shared Delete() comment, the Remove-VoidTree comments and the "link-safe delete" comment block still describe deleting on Linux; on Linux nothing is deleted.') }

# =====================================================================
$out.Add(''); $out.Add('== H4. Temporary account removal counts only when Windows confirms the exact SID is gone')
# =====================================================================
foreach ($vm in @(@{ K = 'VerifyFail'; V = 'Access'; D = 'access denied' }, @{ K = 'VerifyFail'; V = 'Module'; D = 'the LocalAccounts module is missing' }, @{ K = 'VerifyFail'; V = 'Rpc'; D = 'an RPC error' },
                 @{ K = 'VerifyFail'; V = 'OtherType'; D = 'the right error id with another exception type' }, @{ K = 'VerifyFail'; V = 'OtherId'; D = 'the right exception with another error id' },
                 @{ K = 'StillThere'; V = $true; D = 'Windows reports success but still lists the account' })) {
    $mode = @{}; $mode[$vm.K] = $vm.V
    $r = Invoke-Run $mode
    $b8 = Get-R $r '^B8 temporary account removed'
    $cl = Get-R $r '^CLEANUP temporary account'
    T ($b8.Count -and -not $b8[0].Ok -and -not (Get-R $r '^B9').Count) "H4 $($vm.D): B8 reported as FAIL, B9 not claimed ($($b8[0].Detail))"
    T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match "Get-LocalUser -SID $M-2001") "H4 $($vm.D): cleanup reports FAIL and tells a person how to check ($($cl[0].Detail))"
    T (@($r.Calls | Where-Object { $_ -like 'Remove-LocalUser*' }).Count -eq 1 -and -not @($r.Calls | Where-Object { $_ -like 'Remove-LocalUser -Name*' }).Count) "H4 $($vm.D): removal asked once, by SID only (never again in cleanup)"
    T (@($r.Results | Where-Object { $_.Ok -eq $true -and $_.Check -match 'removed' }).Count -eq 0 -and (Get-ReportText $r $r.Files[1]) -match 'FAIL  B8') "H4 $($vm.D): no line reports the account as removed; the FAIL is in the written report"
}

# =====================================================================
$out.Add(''); $out.Add('== H5. Tools that change Windows refuse outside an explicitly confirmed isolated machine')
# =====================================================================
$cs = @{ ComputerName = 'SANDBOX-PC'; MachineSid = $M }
$g1 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -Ask { 'SANDBOX' } @cs
$g2 = Confirm-VoidIsolated -Purpose 'x' -Identity $sandboxId -Ask { 'sandbox' } @cs
$g3 = Confirm-VoidIsolated -Purpose 'x' -Identity $sandboxId -Ask { 'SANDBOX' } @cs
$g4 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -Ask { 'SANDBOX' } @cs
$g5 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -Ask { 'THIS-PC-IS-DISPOSABLE' } @cs
$g6 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -ConfirmPhrase 'THIS-PC-IS-DISPOSABLE' @cs
$g7 = Confirm-VoidIsolated -Purpose 'x' -Identity $null -ThrowawayMachine -ConfirmPhrase 'THIS-PC-IS-DISPOSABLE' @cs
$g8 = Confirm-VoidIsolated -Purpose 'x' -Identity ([pscustomobject]@{ Name = 'PC\gamer'; User = [pscustomobject]@{ Value = "$M-1001" } }) -ConfirmPhrase 'SANDBOX' @cs
$g9 = Confirm-VoidIsolated -Purpose 'x' -Identity $sandboxId -Ask { 'SANDBOX' } -ComputerName 'OTHER-PC' -MachineSid $M
$g10 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -Ask { 'this-pc-is-disposable' } @cs
T (-not $g1.Allowed) "H5 everyday PC, no -ThrowawayMachine: refused even if SANDBOX is typed ($($g1.Reason))"
T (-not $g2.Allowed -and $g3.Allowed) 'H5 Sandbox: only the exact phrase SANDBOX (case-sensitive) allows it'
T (-not $g4.Allowed -and $g5.Allowed -and $g6.Allowed -and -not $g10.Allowed) 'H5 -ThrowawayMachine: only THIS-PC-IS-DISPOSABLE (case-sensitive) allows it (typed or passed)'
T (-not $g7.Allowed -and -not $g8.Allowed) 'H5 unknown account, or a phrase without the matching machine type: refused'
T (-not $g9.Allowed) 'H5 the Sandbox account name on another computer name: refused'

# ---- The REAL guard statements of each tool, run with Windows simulated ----
# Each tool's first statements (load the guard, Invoke-VoidIsolationGate, refuse) are copied out of the script unchanged
# and run in a child PowerShell next to an unchanged copy of lib\IsolationGuard.ps1. Only the facts a Linux machine cannot
# provide are replaced (after the guard is loaded): "this is Windows", the process token, the local account list, the
# computer name and what the person types. If the guard lets the run through, the child prints GATE-PASSED and stops -
# nothing after the guard ever runs.
function Get-GuardStatements([string]$Rel) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $here $Rel), [ref]$null, [ref]$null)
    return @{ Param = $ast.ParamBlock.Extent.Text; St = @($ast.EndBlock.Statements) }
}
# -Full runs the WHOLE script after the guard (not just the first statements), from an empty working folder, with
# Get-CimInstance answered and powershell.exe replaced by a stand-in that records the call and stops the run: if the
# guard ever let a refused case through, the report folder (created in the working folder) and the marker would show it.
function Invoke-GateRun([string]$Rel, [string[]]$ScriptArgs, [int]$Count, $Fake, [hashtable]$EnvVars = @{}, [switch]$NoGuardFile, [switch]$Full, [string[]]$Unset = @(), [string[]]$ExtraOverride = @()) {
    if ($Rel -cnotmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$') { throw "test setup: '$Rel' is not a plain relative script path" }
    $g = Get-GuardStatements $Rel
    $box = Join-Path $work ('gate-' + [guid]::NewGuid()); $dst = Join-Path $box ('tests/' + $Rel)
    New-Item -ItemType Directory (Split-Path -Parent $dst), (Join-Path $box 'tests/lib') -Force | Out-Null
    if (-not $NoGuardFile) { Copy-Item -LiteralPath $guardFile -Destination (Join-Path $box 'tests/lib/IsolationGuard.ps1') }
    $lines = @($g.Param, $g.St[0].Extent.Text)
    if ($Fake) {
        $ov = Join-Path $box 'simulate-windows.ps1'
        $users = (@($Fake.Users) | ForEach-Object { "[pscustomobject]@{ Name = 'u'; SID = [pscustomobject]@{ Value = '$_' } }" }) -join ', '
        @(
            'function Test-VoidIsWindows { $true }',
            "function Get-VoidCurrentIdentity { [pscustomobject]@{ Name = '$($Fake.Name)'; User = [pscustomobject]@{ Value = '$($Fake.Sid)' } } }",
            "function Get-LocalUser { [CmdletBinding()] param() @($users) }",
            "function Read-Host { param(`$Prompt) [Console]::Out.WriteLine('ASKED: ' + `$Prompt); return '$($Fake.Typed)' }",
            "`$env:COMPUTERNAME = '$($Fake.Computer)'",
            "function Get-CimInstance { param(`$ClassName) [pscustomobject]@{ BuildNumber = 'SIMULATED' } }",
            "function powershell.exe { Set-Content -LiteralPath '$box/v1-apply-was-reached.txt' 'reached'; throw 'SIMULATION STOP: version 1 Apply would run here' }"
        ) + @($ExtraOverride) | Set-Content -LiteralPath $ov
        $lines += ". '$ov'"
    }
    if ($Full) { $lines += @($g.St[1..($g.St.Count - 1)] | ForEach-Object { $_.Extent.Text }) }
    else { $lines += @($g.St[1..($Count - 1)] | ForEach-Object { $_.Extent.Text }); $lines += "[Console]::Out.WriteLine('GATE-PASSED'); exit 0" }
    $lines | Set-Content -LiteralPath $dst
    $cwd = Join-Path $box 'cwd'; New-Item -ItemType Directory $cwd | Out-Null
    $psi = New-Object System.Diagnostics.ProcessStartInfo($Pwsh)
    foreach ($a in @('-NoProfile', '-NonInteractive', '-File', $dst) + @($ScriptArgs)) { $psi.ArgumentList.Add($a) }
    foreach ($k in $EnvVars.Keys) { $psi.Environment[$k] = $EnvVars[$k] }
    foreach ($k in $Unset) { [void]$psi.Environment.Remove($k) }
    $psi.WorkingDirectory = $cwd
    $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true; $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi); $so = $p.StandardOutput.ReadToEnd(); $se = $p.StandardError.ReadToEnd(); $p.WaitForExit()
    $copyOk = $NoGuardFile -or ((Get-FileHash (Join-Path $box 'tests/lib/IsolationGuard.ps1')).Hash -eq (Get-FileHash $guardFile).Hash)
    return @{ Exit = $p.ExitCode; Out = $so; Err = $se; Passed = ($so -match 'GATE-PASSED'); CwdItems = @(Get-ChildItem -LiteralPath $cwd -Force).Count; ApplyReached = (Test-Path -LiteralPath (Join-Path $box 'v1-apply-was-reached.txt')); Asked = ($so -match 'ASKED:'); AskText = (($so -split "`n") | Where-Object { $_ -like 'ASKED:*' }) -join ' '; CopyOk = $copyOk }
}
$machineUsers = @("$M-500", "$M-504", "$M-1001")
$fkNormal = @{ Name = 'MYPC\gamer'; Sid = "$M-1001"; Computer = 'MYPC'; Users = $machineUsers }
$fkSandbox = @{ Name = 'SANDBOX-PC\WDAGUtilityAccount'; Sid = "$M-504"; Computer = 'SANDBOX-PC'; Users = $machineUsers }
function With($h, $k, $v) { $c = @{} + $h; $c[$k] = $v; return $c }
foreach ($tool in @(@{ Rel = 'test-windows.ps1'; Args = @('-AppDir', 'x'); Count = 3 }, @{ Rel = 'fixtures/v1/capture-on-windows.ps1'; Args = @('-Original', 'x.ps1'); Count = 6 })) {
    $g = Get-GuardStatements $tool.Rel
    $shape = ($g.St[0].Extent.Text -match "^\. \(Join-Path .*IsolationGuard\.ps1'\)$" -and $g.St[1].Extent.Text -match '^\$guard = Invoke-VoidIsolationGate -Purpose .* -ThrowawayMachine:\$ThrowawayMachine -ConfirmPhrase \$ConfirmPhrase ' -and
              $g.St[2].Extent.Text -match '^if \(-not \$guard\.Allowed\) \{.*REFUSED.*exit 2 \}$')
    if ($tool.Count -eq 6) { $shape = $shape -and $g.St[3].Extent.Text -ceq "`$v1Problem = 'the existing-data check did not run'" -and $g.St[4].Extent.Text -match '^try \{ \$v1Problem = Get-VoidV1FolderProblem \$env:LOCALAPPDATA \} catch \{ \$v1Problem = ' -and $g.St[5].Extent.Text -match '^if \(\$v1Problem\) \{.*REFUSED.*exit 2 \}$' }
    T $shape "H5 $($tool.Rel): its first statements are exactly: load the guard, Invoke-VoidIsolationGate, refuse$(if ($tool.Count -eq 6) { ', refuse unless LOCALAPPDATA is valid and holds no version 1 data (starting as a refusal)' }) - nothing runs before them"
    $empty = Join-Path $work ('localappdata-' + [guid]::NewGuid()); New-Item -ItemType Directory $empty | Out-Null
    $ev = @{ LOCALAPPDATA = $empty }
    $cases = @(
        @{ D = 'on this Linux machine (nothing simulated)'; Fake = $null; Args = @(); Pass = $false; Why = 'only runs on Windows' },
        @{ D = 'everyday PC, -ConfirmPhrase without -ThrowawayMachine'; Fake = $fkNormal; Args = @('-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE'); Pass = $false; Why = 'not Windows Sandbox'; NoAsk = $true },
        @{ D = 'everyday PC, SANDBOX typed'; Fake = (With $fkNormal 'Typed' 'SANDBOX'); Args = @(); Pass = $false; Why = 'not Windows Sandbox'; NoAsk = $true },
        @{ D = 'everyday PC with -ThrowawayMachine, phrase typed in lower case'; Fake = (With $fkNormal 'Typed' 'this-pc-is-disposable'); Args = @('-ThrowawayMachine'); Pass = $false; Why = 'case-sensitive' },
        @{ D = 'everyday PC with -ThrowawayMachine, SANDBOX typed'; Fake = (With $fkNormal 'Typed' 'SANDBOX'); Args = @('-ThrowawayMachine'); Pass = $false; Why = 'THIS-PC-IS-DISPOSABLE was not given' },
        @{ D = 'disposable VM: -ThrowawayMachine, THIS-PC-IS-DISPOSABLE typed'; Fake = (With $fkNormal 'Typed' 'THIS-PC-IS-DISPOSABLE'); Args = @('-ThrowawayMachine'); Pass = $true; AskWant = 'THIS-PC-IS-DISPOSABLE' },
        @{ D = 'disposable VM: -ThrowawayMachine -ConfirmPhrase THIS-PC-IS-DISPOSABLE (the GitHub runners)'; Fake = $fkNormal; Args = @('-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE'); Pass = $true; NoAsk = $true },
        @{ D = 'Windows Sandbox, SANDBOX typed'; Fake = (With $fkSandbox 'Typed' 'SANDBOX'); Args = @(); Pass = $true; AskWant = 'SANDBOX' },
        @{ D = 'Windows Sandbox, sandbox typed in lower case'; Fake = (With $fkSandbox 'Typed' 'sandbox'); Args = @(); Pass = $false; Why = 'case-sensitive' },
        @{ D = 'Sandbox account but ANOTHER computer name, SANDBOX typed'; Fake = (With (With $fkSandbox 'Typed' 'SANDBOX') 'Computer' 'OTHER-PC'); Args = @(); Pass = $false; Why = 'not Windows Sandbox'; NoAsk = $true },
        @{ D = 'Sandbox account but the local accounts belong to another machine SID'; Fake = (With (With $fkSandbox 'Typed' 'SANDBOX') 'Users' @('S-1-5-21-9-9-9-500', 'S-1-5-21-9-9-9-1001')); Args = @(); Pass = $false; Why = 'not Windows Sandbox'; NoAsk = $true },
        @{ D = 'Sandbox account, local account list mixes two machine SIDs'; Fake = (With (With $fkSandbox 'Typed' 'SANDBOX') 'Users' ($machineUsers + 'S-1-5-21-9-9-9-1002')); Args = @(); Pass = $false; Why = 'not Windows Sandbox'; NoAsk = $true },
        @{ D = 'Windows Sandbox but -ConfirmPhrase THIS-PC-IS-DISPOSABLE (Sandbox needs SANDBOX)'; Fake = $fkSandbox; Args = @('-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE'); Pass = $false; Why = 'SANDBOX was not given' }
    )
    foreach ($c in $cases) {
        $res = Invoke-GateRun $tool.Rel (@($tool.Args) + @($c.Args)) $tool.Count $c.Fake $ev
        $ok = $res.CopyOk -and ($res.Passed -eq $c.Pass)
        if ($c.Pass) { $ok = $ok -and $res.Exit -eq 0 } else { $ok = $ok -and $res.Exit -eq 2 -and $res.Err -match 'REFUSED' -and $res.Err -match $c.Why }
        if ($c.NoAsk) { $ok = $ok -and -not $res.Asked }
        if ($c.AskWant) { $ok = $ok -and $res.AskText -match "Type $($c.AskWant) to continue" }
        T $ok "H5 $($tool.Rel), $($c.D): $(if ($c.Pass) { 'allowed' } else { 'REFUSED' }) (exit $($res.Exit)$(if ($res.Err) { '; ' + ($res.Err.Trim() -split "`n")[0] }))"
    }
    $res = Invoke-GateRun $tool.Rel @($tool.Args + @('-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE')) $tool.Count $fkNormal $ev -NoGuardFile
    T ($res.Exit -eq 2 -and $res.Err -match 'REFUSED' -and -not $res.Passed) "H5 $($tool.Rel) with lib\IsolationGuard.ps1 missing: REFUSED, even with the confirmation passed"
}
# capture-on-windows.ps1 never erases existing version 1 data: it refuses before touching it
$lad = Join-Path $work ('lad-' + [guid]::NewGuid()); New-Item -ItemType Directory (Join-Path $lad 'LioTweaks') -Force | Out-Null
$realBk = Join-Path $lad 'LioTweaks/backup-fps.json'; Set-Content -LiteralPath $realBk '{"real":"customer v1 backup"}'; $bkHash = (Get-FileHash $realBk).Hash
$res = Invoke-GateRun 'fixtures/v1/capture-on-windows.ps1' @('-Original', 'x.ps1', '-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE') 6 $fkNormal @{ LOCALAPPDATA = $lad } -Full
T ($res.Exit -eq 2 -and $res.Err -match 'already holds 1 item' -and -not $res.ApplyReached -and $res.CwdItems -eq 0 -and (Get-FileHash $realBk).Hash -eq $bkHash -and @(Get-ChildItem (Join-Path $lad 'LioTweaks')).Count -eq 1) "H5 capture-on-windows.ps1 with an existing v1 backup: REFUSED, the backup untouched ($(($res.Err.Trim() -split "`n")[0]))"
$lad2 = Join-Path $work ('lad-' + [guid]::NewGuid()); New-Item -ItemType Directory $lad2 | Out-Null; New-Item -ItemType SymbolicLink -Path (Join-Path $lad2 'LioTweaks') -Target $outside2 | Out-Null
$res = Invoke-GateRun 'fixtures/v1/capture-on-windows.ps1' @('-Original', 'x.ps1', '-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE') 6 $fkNormal @{ LOCALAPPDATA = $lad2 } -Full
T ($res.Exit -eq 2 -and $res.Err -match 'link' -and -not $res.ApplyReached -and $res.CwdItems -eq 0 -and (Test-Path (Join-Path $outside2 'precious.txt'))) 'H5 capture-on-windows.ps1 when its v1 folder is a link: REFUSED, nothing behind it touched'
# Invalid LOCALAPPDATA values, and errors inside the check: the WHOLE script runs, refuses, and creates nothing at all
$capArgs = @('-Original', 'x.ps1', '-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE')
$ladFile = Join-Path $work ('lad-file-' + [guid]::NewGuid()); Set-Content $ladFile 'x'
$ladLink = Join-Path $work ('lad-link-' + [guid]::NewGuid()); New-Item -ItemType SymbolicLink -Path $ladLink -Target $plainDir | Out-Null
$ladOk = Join-Path $work ('lad-ok-' + [guid]::NewGuid()); New-Item -ItemType Directory $ladOk | Out-Null
foreach ($c in @(
        @{ D = 'LOCALAPPDATA not set'; Unset = @('LOCALAPPDATA'); Env = @{}; Why = 'empty or not set' },
        @{ D = 'LOCALAPPDATA empty'; Env = @{ LOCALAPPDATA = '' }; Why = 'empty or not set' },
        @{ D = 'LOCALAPPDATA only spaces'; Env = @{ LOCALAPPDATA = '   ' }; Why = 'empty or not set' },
        @{ D = 'LOCALAPPDATA with a trailing space'; Env = @{ LOCALAPPDATA = "$ladOk " }; Why = 'spaces' },
        @{ D = 'LOCALAPPDATA relative'; Env = @{ LOCALAPPDATA = 'AppData/Local' }; Why = 'not an absolute path' },
        @{ D = 'LOCALAPPDATA a network path'; Env = @{ LOCALAPPDATA = '//server/share/AppData' }; Why = 'network' },
        @{ D = 'LOCALAPPDATA an extended-length path'; Env = @{ LOCALAPPDATA = '//?/C:/Users/x/AppData/Local' }; Why = 'extended-length' },
        @{ D = 'LOCALAPPDATA the drive root'; Env = @{ LOCALAPPDATA = '/' }; Why = 'drive root' },
        @{ D = 'LOCALAPPDATA does not exist'; Env = @{ LOCALAPPDATA = (Join-Path $work 'no-such-appdata') }; Why = 'does not exist' },
        @{ D = 'LOCALAPPDATA is a file'; Env = @{ LOCALAPPDATA = $ladFile }; Why = 'not a folder|link, does not exist' },
        @{ D = 'LOCALAPPDATA is a link'; Env = @{ LOCALAPPDATA = $ladLink }; Why = 'link' },
        @{ D = 'the existing-data check throws'; Env = @{ LOCALAPPDATA = $ladOk }; Why = 'could not be checked'; Extra = @('function Get-VoidExistingDataProblem { throw "simulated failure inside the check" }') },
        @{ D = 'the existing-data check function is missing'; Env = @{ LOCALAPPDATA = $ladOk }; Why = 'existing-data check failed'; Extra = @('Remove-Item function:Get-VoidV1FolderProblem') })) {
    $res = Invoke-GateRun 'fixtures/v1/capture-on-windows.ps1' $capArgs 6 $fkNormal $c.Env -Full -Unset @($c.Unset) -ExtraOverride @($c.Extra)
    T ($res.Exit -eq 2 -and $res.Err -match 'REFUSED' -and $res.Err -match $c.Why -and -not $res.ApplyReached -and $res.CwdItems -eq 0 -and @(Get-ChildItem -LiteralPath $ladOk -Force).Count -eq 0) "H5 capture-on-windows.ps1, $($c.D): REFUSED, no report folder, version 1 Apply never reached ($((($res.Err.Trim()) -split "`n")[0]))"
}
# The control case: a valid, empty LOCALAPPDATA gets past the check (the stand-in stops the run at version 1 Apply)
$res = Invoke-GateRun 'fixtures/v1/capture-on-windows.ps1' $capArgs 6 $fkNormal @{ LOCALAPPDATA = $ladOk } -Full
T ($res.ApplyReached -and $res.CwdItems -eq 1 -and $res.Err -notmatch 'REFUSED') "H5 capture-on-windows.ps1, valid empty LOCALAPPDATA (control case): the run gets to version 1 Apply and creates its report folder, so the cases above would have shown it"
# Get-VoidV1FolderProblem on its own
T ($null -eq (Get-VoidV1FolderProblem $ladOk) -and (Get-VoidV1FolderProblem $null) -match 'empty' -and (Get-VoidV1FolderProblem 'rel/dir') -match 'absolute' -and (Get-VoidV1FolderProblem $lad) -match 'already holds') 'H5 Get-VoidV1FolderProblem: only a valid folder whose LioTweaks is missing or empty passes'
$capText = Get-Content -LiteralPath (Join-Path $here 'fixtures/v1/capture-on-windows.ps1') -Raw
T ($capText -notmatch 'Remove-Item' -and $capText -notmatch '::Delete\(' -and $capText -notmatch 'Remove-VoidTree' -and $capText -notmatch '\brd\b|\brmdir\b') 'H5 capture-on-windows.ps1 contains no delete at all (no recursive Remove-Item that 5.1 could send through a junction)'
# Get-VoidExistingDataProblem on its own
$ed = Join-Path $work ('ed-' + [guid]::NewGuid()); New-Item -ItemType Directory $ed | Out-Null
$edFile = Join-Path $work ('edf-' + [guid]::NewGuid()); Set-Content $edFile 'x'
$edDangling = Join-Path $work ('edl-' + [guid]::NewGuid()); New-Item -ItemType SymbolicLink -Path $edDangling -Target (Join-Path $work 'no-such-target') | Out-Null
T ($null -eq (Get-VoidExistingDataProblem (Join-Path $work 'missing-folder')) -and $null -eq (Get-VoidExistingDataProblem $ed)) 'H5 Get-VoidExistingDataProblem: a missing or empty folder is fine'
Set-Content (Join-Path $ed 'backup-input.json') '{}'
T ((Get-VoidExistingDataProblem $ed) -match 'never erased' -and (Get-VoidExistingDataProblem $edFile) -match 'not a folder' -and (Get-VoidExistingDataProblem $edDangling) -match 'link' -and (Get-VoidExistingDataProblem $slink) -match 'link') 'H5 Get-VoidExistingDataProblem: existing data, a file, a broken link and a link are all refused'
$mg = Join-Path $here 'fixtures/v1/make-genuine-fixtures.ps1'
$a3 = [System.Management.Automation.Language.Parser]::ParseFile($mg, [ref]$null, [ref]$null)
T ($a3.EndBlock.Statements[0] -is [System.Management.Automation.Language.IfStatementAst] -and $a3.EndBlock.Statements[0].Extent.Text -match 'Win32NT' -and $a3.EndBlock.Statements[0].Extent.Text -match 'exit 3') 'H5 make-genuine-fixtures.ps1: refusing Windows is its first statement'
$genDir = Join-Path $here 'fixtures/v1/genuine'; $genBefore = (Get-ChildItem $genDir -Recurse -File | ForEach-Object { (Get-FileHash $_.FullName).Hash }) -join ','
$o = & $Pwsh -NoProfile -File $mg -AssumeWindows 2>&1 | Out-String; $code = $LASTEXITCODE
T ($code -eq 3 -and $o -match 'REFUSED' -and ((Get-ChildItem $genDir -Recurse -File | ForEach-Object { (Get-FileHash $_.FullName).Hash }) -join ',') -eq $genBefore) "H5 make-genuine-fixtures.ps1 -AssumeWindows: refused (exit $code), fixtures untouched"
$wf = Get-Content -LiteralPath (Join-Path $here '../../.github/workflows/windows-test.yml') -Raw
T (@([regex]::Matches($wf, 'test-windows\.ps1 -ThrowawayMachine -ConfirmPhrase THIS-PC-IS-DISPOSABLE')).Count -eq 2 -and @([regex]::Matches($wf, 'test-windows\.ps1')).Count -eq 2) 'H5 the GitHub Actions workflow (throwaway runners) is the only place that passes the confirmation, on both test-windows.ps1 lines'
T ((Get-Content -LiteralPath (Join-Path $here 'fixtures/v1/capture-on-windows.ps1') -Raw) -notmatch '\$env:USERNAME') 'H5 capture-on-windows.ps1 no longer decides Sandbox from USERNAME'


# =====================================================================
$out.Add(''); $out.Add('== H6. GitHub Actions: the disposable-machine confirmation is passed only on GitHub-hosted runners')
# =====================================================================
$wfPath = Join-Path $here '../../.github/workflows/windows-test.yml'
$wlines = Get-Content -LiteralPath $wfPath
# The steps of the job (each '      - ' line starts one) and the text of each step's 'run: |' block
$steps = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $wlines.Count; $i++) {
    if ($wlines[$i] -match '^      - ') { $steps.Add(@{ Start = $i; Lines = New-Object System.Collections.Generic.List[string]; Run = New-Object System.Collections.Generic.List[string] }) }
    elseif ($steps.Count -and $wlines[$i] -notmatch '^\S') { $steps[$steps.Count - 1].Lines.Add($wlines[$i]) }
}
foreach ($stp in $steps) {
    $inRun = $false
    foreach ($l in @($wlines[$stp.Start]) + @($stp.Lines)) {
        if ($inRun) { if ($l -match '^ {10}' -or $l -eq '') { $stp.Run.Add(($l -replace '^ {10}', '')) } else { $inRun = $false } }
        if ($l -match '^ {8}run: \|$') { $inRun = $true }
    }
    $stp.Text = (@($wlines[$stp.Start]) + @($stp.Lines)) -join "`n"
}
function Invoke-RunBlock([string[]]$Run, $RunnerEnv) {
    $f = Join-Path $work ('wf-' + [guid]::NewGuid() + '.ps1'); $Run | Set-Content -LiteralPath $f
    $psi = New-Object System.Diagnostics.ProcessStartInfo($Pwsh)
    foreach ($a in '-NoProfile', '-NonInteractive', '-File', $f) { $psi.ArgumentList.Add($a) }
    if ($null -eq $RunnerEnv) { [void]$psi.Environment.Remove('RUNNER_ENVIRONMENT') } else { $psi.Environment['RUNNER_ENVIRONMENT'] = $RunnerEnv }
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi); $o = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd(); $p.WaitForExit()
    return @{ Exit = $p.ExitCode; Out = $o }
}
$guardIdx = -1; for ($i = 0; $i -lt $steps.Count; $i++) { if ($wlines[$steps[$i].Start] -match 'name: Refuse unless this is a GitHub-hosted throwaway runner') { $guardIdx = $i } }
$flagSteps = @(for ($i = 0; $i -lt $steps.Count; $i++) { if ($steps[$i].Text -match '-ThrowawayMachine|THIS-PC-IS-DISPOSABLE') { $i } })
T ($guardIdx -ge 0 -and $flagSteps.Count -eq 2 -and @($flagSteps | Where-Object { $_ -le $guardIdx }).Count -eq 0) "H6 a runner check step comes before both steps that pass -ThrowawayMachine (check step $guardIdx; flag steps $($flagSteps -join ', '))"
if ($guardIdx -ge 0) {
    $gs = $steps[$guardIdx]
    T ($gs.Text -notmatch 'continue-on-error' -and $gs.Text -notmatch '(?m)^\s+if:') 'H6 the runner check step cannot be skipped or ignored (no if:, no continue-on-error): on any other runner the job stops there'
    foreach ($envCase in @(@('self-hosted', 1), @($null, 1), @('', 1), @('GitHub-Hosted', 1), @('github-hosted ', 1), @('github-hosted', 0))) {
        $res = Invoke-RunBlock $gs.Run $envCase[0]
        $label = if ($null -eq $envCase[0]) { '(not set)' } else { "'$($envCase[0])'" }
        T ($res.Exit -eq $envCase[1] -and (($envCase[1] -eq 1) -eq ($res.Out -match 'REFUSED'))) "H6 runner check with RUNNER_ENVIRONMENT=$label : $(if ($envCase[1]) { 'job stopped' } else { 'continues' }) (exit $($res.Exit))"
    }
}
foreach ($fi in $flagSteps) {
    $run = @($steps[$fi].Run)
    $gl = [array]::FindIndex([string[]]$run, [Predicate[string]] { param($x) $x -match 'RUNNER_ENVIRONMENT' })
    $tl = [array]::FindIndex([string[]]$run, [Predicate[string]] { param($x) $x -match 'test-windows\.ps1 -ThrowawayMachine' })
    T ($gl -ge 0 -and $tl -gt $gl) "H6 step '$(($wlines[$steps[$fi].Start] -replace '^\s+- name:\s*', ''))': its own runner check comes before the line that passes the flags"
    $sim = @($run | ForEach-Object { if ($_ -match 'test-windows\.ps1 -ThrowawayMachine') { "Write-Output 'WOULD-PASS-THROWAWAY-FLAGS'; exit 0" } else { $_ } })
    $self = Invoke-RunBlock $sim 'self-hosted'; $hosted = Invoke-RunBlock $sim 'github-hosted'
    T ($self.Exit -ne 0 -and $self.Out -notmatch 'WOULD-PASS' -and $self.Out -match 'REFUSED' -and $hosted.Exit -eq 0 -and $hosted.Out -match 'WOULD-PASS') "H6 ... run on a self-hosted runner it refuses before passing the flags (exit $($self.Exit)); on a GitHub-hosted runner it would run"
}
$wfText = $wlines -join "`n"
$matrixOs = if ($wfText -match '(?m)^\s+os: \[([^\]]+)\]') { @($Matches[1] -split ',' | ForEach-Object { $_.Trim() }) } else { @() }
T ($wfText -match '(?m)^\s+runs-on: \$\{\{ matrix\.os \}\}\s*$' -and $matrixOs.Count -and @($matrixOs | Where-Object { $_ -notmatch '^windows-(2019|2022|2025|latest)$' }).Count -eq 0 -and -not @($wlines | Where-Object { $_ -match '^\s*(runs-on|os|labels|group):' -and $_ -match 'self-hosted' }).Count -and @([regex]::Matches($wfText, '(?m)^\s+runs-on:')).Count -eq 1) "H6 the job runs only on GitHub-hosted Windows images ($($matrixOs -join ', ')); no self-hosted label anywhere"
T (@([regex]::Matches($wfText, 'THIS-PC-IS-DISPOSABLE')).Count -eq 2 -and $wfText -notmatch '(?m)^\s*(pull_request|pull_request_target|workflow_run)\s*:' -and $wfText -match '(?m)^\s+contents: read\s*$') 'H6 the phrase appears only on the two guarded lines; no pull-request triggers; read-only permissions'

# Every step of the job, evaluated by GitHub's rules for 'if:': a condition without always()/success()/failure()/
# cancelled() is treated as success() && (condition); success() is false and failure() true once a step has failed.
function Convert-GhIf([string]$Cond) {
    $e = if ([string]::IsNullOrWhiteSpace($Cond)) { 'success()' } elseif ($Cond -notmatch '\b(always|success|failure|cancelled)\(\)') { "success() && ($Cond)" } else { $Cond }
    $e = $e -replace '^\$\{\{\s*', '' -replace '\s*\}\}$', ''
    if ($e -notmatch "^[\w\s\.\(\)'&|!=-]+$") { throw "unexpected characters in condition: $e" }
    $e = $e -replace '\balways\(\)', '$true' -replace '\bsuccess\(\)', '$ok' -replace '\bfailure\(\)', '(-not $ok)' -replace '\bcancelled\(\)', '$false'
    $e = $e -replace 'steps\.([A-Za-z0-9_]+)\.outcome', '$o[''$1'']' -replace '\bmatrix\.os\b', '$mx'
    $e = $e -replace '==', ' -eq ' -replace '!=', ' -ne ' -replace '&&', ' -and ' -replace '\|\|', ' -or ' -replace '!', ' -not '
    return [scriptblock]::Create("param(`$ok, `$o, `$mx) $e")
}
function Get-StepIf($stp) { $m = [regex]::Match($stp.Text, '(?m)^        if: (.+)$'); if ($m.Success) { return $m.Groups[1].Value.Trim() } return '' }
function Get-StepId($stp) { $m = [regex]::Match($stp.Text, '(?m)^        id: (\S+)\s*$'); if ($m.Success) { return $m.Groups[1].Value } return $null }
function Get-RunningSteps([string]$GuardOutcome, [string]$Mx) {
    $o = @{}; $ok = $true; $ran = @()
    for ($i = 0; $i -lt $steps.Count; $i++) {
        $id = Get-StepId $steps[$i]
        if ($i -eq $guardIdx) { if ($id) { $o[$id] = $GuardOutcome }; if ($GuardOutcome -ne 'success') { $ok = $false }; continue }
        if ($i -lt $guardIdx) { continue }
        $runs = [bool](& (Convert-GhIf (Get-StepIf $steps[$i])) $ok $o $Mx)
        if ($runs) { $ran += ($wlines[$steps[$i].Start] -replace '^\s+- (name|uses):\s*', ''); if ($id) { $o[$id] = 'success' } }
        elseif ($id) { $o[$id] = 'skipped' }
    }
    return ,$ran
}
$evalOk = $true; $evalDetail = ''
try {
    foreach ($mx in $matrixOs) {
        $ranSelf = Get-RunningSteps 'failure' $mx
        if ($ranSelf.Count) { $evalOk = $false; $evalDetail += "[$($mx): would still run: $($ranSelf -join '; ')] " }
    }
} catch { $evalOk = $false; $evalDetail = $_.Exception.Message }
T ($guardIdx -ge 0 -and $evalOk) "H6 every step evaluated with the runner check FAILED (as on a self-hosted runner): no step after it can run, on any matrix image $evalDetail"
$hostedOk = $true; $hostedDetail = ''
try {
    foreach ($mx in $matrixOs) {
        $ranHosted = Get-RunningSteps 'success' $mx
        $expected = @(for ($i = $guardIdx + 1; $i -lt $steps.Count; $i++) { $c = Get-StepIf $steps[$i]; if ($c -match "outcome == 'failure'") { continue }; if ($c -notmatch "matrix\.os == '([^']+)'" -or $Matches[1] -eq $mx) { 1 } }).Count
        if ($ranHosted.Count -ne $expected) { $hostedOk = $false; $hostedDetail += "[$($mx): $($ranHosted.Count) of $expected steps] " }
    }
} catch { $hostedOk = $false; $hostedDetail = $_.Exception.Message }
T ($hostedOk) "H6 ... and with the runner check PASSED (GitHub-hosted) every step still runs as before (the evaluation is not trivially false) $hostedDetail"
T ($guardIdx -eq 1 -and $wlines[$steps[0].Start] -match '- uses: actions/checkout@v4' -and $steps[0].Text -match 'persist-credentials: false') 'H6 the only step before the runner check is the checkout (read-only token not kept); nothing else can run first'
T ((Get-StepId $steps[$guardIdx]) -eq 'hosted' -and @($steps | Where-Object { (Get-StepIf $_) -match 'always\(\)' -and (Get-StepIf $_) -notmatch "^always\(\) && steps\.hosted\.outcome == 'success'( && .+)?$" }).Count -eq 0 -and $wfText -notmatch 'failure\(\)|cancelled\(\)') "H6 the runner check has id 'hosted', and every always() step starts with always() && steps.hosted.outcome == 'success' (no failure()/cancelled() conditions)"

# =====================================================================
$out.Add(''); $out.Add('== H7. The fake Windows commands behave like Windows PowerShell 5.1')
# =====================================================================
Reset-FakeWin
$gc = Get-Command Get-LocalUser
T ($gc.CommandType -eq 'Cmdlet' -and $gc.ImplementingType.FullName -eq 'Microsoft.PowerShell.Commands.GetLocalUserCommand') 'H7 the fake Get-LocalUser is a compiled cmdlet with the real implementing type name'
$ev = $null; $o = & { $ErrorActionPreference = 'Continue'; Get-LocalUser -SID "$M-9999" -ErrorVariable +script:fakeEv 2>$null; 'continued' }
T ($o -eq 'continued' -and $script:fakeEv.Count -eq 1 -and $script:fakeEv[0].FullyQualifiedErrorId -ceq 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand' -and $script:fakeEv[0].Exception.GetType().FullName -eq 'Microsoft.PowerShell.Commands.UserNotFoundException') "H7 not found WITHOUT -ErrorAction Stop: a non-terminating error, the script carries on (id $($script:fakeEv[0].FullyQualifiedErrorId))"
$caught = $null; try { Get-LocalUser -SID "$M-9999" -ErrorAction Stop } catch { $caught = $_ }
T ($caught -and $caught.FullyQualifiedErrorId -ceq 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand' -and $caught.Exception.GetType().FullName -eq 'Microsoft.PowerShell.Commands.UserNotFoundException' -and (Test-VoidUserNotFoundError $caught)) 'H7 not found WITH -ErrorAction Stop: caught as UserNotFoundException with the id PowerShell builds for the real cmdlet'
$caught2 = $null; try { & { $ErrorActionPreference = 'Stop'; Get-LocalUser -SID "$M-9999" } } catch { $caught2 = $_ }
T ($caught2 -and (Test-VoidUserNotFoundError $caught2)) 'H7 not found under $ErrorActionPreference = Stop: also terminating, same error'
$kinds = @{}
foreach ($k in 'OtherType', 'OtherId', 'Access', 'Rpc', 'Module') { $script:Mode = @{ NameLookupFail = $k }; if ($k -eq 'Module') { $script:Mode = @{ LookupModule = $true } }; $e = $null; try { Get-LocalUser -Name 'nobody' -ErrorAction Stop } catch { $e = $_ }; $kinds[$k] = $e }
$script:Mode = @{}
T (@($kinds.Values | Where-Object { $null -eq $_ -or (Test-VoidUserNotFoundError $_) }).Count -eq 0) "H7 the other answers (wrong type, wrong id, access denied, RPC, module missing) are errors but never Windows' exact not-found ($(($kinds.Keys | Sort-Object | ForEach-Object { "$_=$($kinds[$_].FullyQualifiedErrorId)" }) -join '; '))"
T ((Get-LioLocalUserState "$M-9999") -eq 'Absent' -and (Get-LioLocalUserState "$M-1001") -eq 'Present') 'H7 the engine''s strict Get-LioLocalUserState reads the fake as Absent / Present'
$e49 = $null; try { New-LocalUser -Name 'voidtest1' -NoPassword -Disabled -Description ('d' * 49) -ErrorAction Stop } catch { $e49 = $_ }
$e48 = $null; try { [void](New-LocalUser -Name 'voidtest2' -NoPassword -Disabled -Description ('d' * 48) -ErrorAction Stop) } catch { $e48 = $_ }
$eName = $null; try { New-LocalUser -Name ('n' * 21) -NoPassword -Disabled -ErrorAction Stop } catch { $eName = $_ }
T ($e49 -and $e49.Exception -is [System.Management.Automation.ParameterBindingException] -and -not $e48 -and $eName -and @($script:Calls | Where-Object { $_ -like 'New-LocalUser voidtest1*' }).Count -eq 0) 'H7 the fake New-LocalUser refuses a 49-character description and a 21-character name before creating anything (48 is accepted)'
$re = $null; $script:Mode = @{ RemoveFails = $true }; try { Remove-LocalUser -SID "$M-1001" -ErrorAction Stop } catch { $re = $_ }; $script:Mode = @{}
T ($re -and $re.Exception -is [System.UnauthorizedAccessException]) 'H7 the fake Remove-LocalUser reports failures as errors that -ErrorAction Stop turns into exceptions'
Reset-FakeWin

# =====================================================================
$out.Add(''); $out.Add('== L9. Paths THIS run created (recorded with their identity when made; nothing else is searched for, opened or removed)')
# =====================================================================
# ---- L9-P3b. The PARENT folder of a file is replaced after the hashing helper has pinned the file. The helper may read the
#      pinned original (it never opens the substitute: pin O_PATH -> type check -> reopen /proc/self/fd), but the full checks
#      must fail closed: the ancestor recheck after the hash, the listing after content, and the walk of the next file in
#      that folder. A second case replaces the anchored work folder itself. Everything here is inside the work folder.
#      (That the substitute device is never opened was shown separately with kernel file events and strace; this harness
#      relies on the helper's order: pin, type check, reopen.) ----
function New-P3bTree([string]$Base) {
    $p3r = "$Base/T/work/tree"
    foreach ($d in $Base, "$Base/T", "$Base/T/work", $p3r, "$p3r/p3b", "$p3r/other") { [void][IO.Directory]::CreateDirectory($d) }
    [IO.File]::WriteAllText("$p3r/p3b/file.txt", "p3b original`n"); [IO.File]::WriteAllText("$p3r/p3b/second.txt", "second file`n"); [IO.File]::WriteAllText("$p3r/other/o.txt", "other`n")
    return $p3r
}
function New-P3bSubstitute([string]$Dir) {        # a folder holding a char device named file.txt (a named pipe if mknod is refused)
    [void][IO.Directory]::CreateDirectory($Dir); $node = "$Dir/file.txt"
    $mk = Invoke-Tool '/usr/bin/mknod' @($node, 'c', '1', '3')
    if ($mk.ExitCode -eq 0) { return 'char device 1:3' }
    $mf = Invoke-Tool '/usr/bin/mkfifo' @($node); if ($mf.ExitCode -ne 0) { throw "test setup: no substitute node could be made: $($mk.Err) $($mf.Err)" }
    return 'named pipe (mknod refused)'
}
function New-P3bAnchors([string]$T) { $d = New-Object 'System.Collections.Generic.Dictionary[string,HarnessHash+Meta]'; foreach ($a in $T, "$T/work") { $d[$a] = [HarnessHash]::LStat($a) }; return $d }
# control: nothing changes -> no problems (the checks raise no false alarms)
$p3pb = Join-Path $work ('p3b-ctl-' + [guid]::NewGuid().ToString('N')); $p3root = New-P3bTree $p3pb
$p3bl = New-TreeBaseline @($p3root) "$p3pb/T" (New-P3bAnchors "$p3pb/T")
$p3tr = Get-TreeChanges $p3bl
T ($p3bl.Ok -and $p3tr.Ok -and $p3tr.Problems.Count -eq 0) "L9-P3b control: an unchanged tree passes the full checks ($($p3tr.Problems.Count) problems)"
# order: files are processed in ordinal order of their full paths, not in the order the file system lists them
$p3ord = ConvertTo-OrdinalMap ([ordered]@{ "$p3root/p3b/second.txt" = 1; "$p3root/p3b/file.txt" = 2; "$p3root/p3b-c/x" = 3; "$p3root/other/o.txt" = 4 })
T ((@($p3ord.Keys) -join '|') -ceq "$p3root/other/o.txt|$p3root/p3b-c/x|$p3root/p3b/file.txt|$p3root/p3b/second.txt") 'L9-P3b order: ConvertTo-OrdinalMap sorts by byte value of the whole path (p3b-c before p3b/, since - is 0x2D and / is 0x2F), whatever the insertion order'
# beyond ASCII: U+FF5E (UTF-8 EF BD 9E) sorts before U+1F600 (F0 9F 98 80) in byte order, although .NET ordinal (UTF-16)
# order puts the surrogate pair D83D DE00 first; U+00E9 (C3 A9) sorts after 'z' (7A)
$p3u1 = "$p3root/u-" + [char]0xFF5E; $p3u2 = "$p3root/u-" + [char]::ConvertFromUtf32(0x1F600); $p3u3 = "$p3root/u-z"; $p3u4 = "$p3root/u-" + [char]0xE9
$p3uo = ConvertTo-OrdinalMap ([ordered]@{ $p3u2 = 1; $p3u4 = 2; $p3u1 = 3; $p3u3 = 4 })
T ((@($p3uo.Keys) -join '|') -ceq "$p3u3|$p3u4|$p3u1|$p3u2" -and [StringComparer]::Ordinal.Compare($p3u2, $p3u1) -lt 0) 'L9-P3b order: non-ASCII names follow UTF-8 byte order (u-z, u-U+00E9, u-U+FF5E, u-U+1F600), not UTF-16 ordinal order (which would put U+1F600 before U+FF5E)'
T ((@($p3tr.Hashes.Keys) -join '|') -ceq "$p3root/other/o.txt|$p3root/p3b/file.txt|$p3root/p3b/second.txt") "L9-P3b order: Get-TreeChanges hashed other/o.txt, p3b/file.txt, p3b/second.txt in that order ($(@($p3tr.Hashes.Keys) -join ', '))"
# case 1: the parent folder p3b is replaced between the pin and the reopen
$p3pb = Join-Path $work ('p3b-par-' + [guid]::NewGuid().ToString('N')); $p3root = New-P3bTree $p3pb; $p3f = "$p3root/p3b/file.txt"
$p3kind = New-P3bSubstitute "$p3pb/T/staged"; $p3bl = New-TreeBaseline @($p3root) "$p3pb/T" (New-P3bAnchors "$p3pb/T")
[HarnessHash]::AfterPin = [Action[string]] { param($p) if ($p -eq $p3f) { [IO.Directory]::Move("$p3root/p3b", "$p3root/p3b-old"); [IO.Directory]::Move("$p3pb/T/staged", "$p3root/p3b") } }.GetNewClosure()
try { $p3tr = Get-TreeChanges $p3bl } finally { [HarnessHash]::AfterPin = $null }
$p3h = $p3tr.Hashes[$p3f]; $p3e = [regex]::Escape($p3root); $p3k = @($p3tr.Hashes.Keys)
T ([Array]::IndexOf($p3k, $p3f) -ge 0 -and [Array]::IndexOf($p3k, $p3f) -lt [Array]::IndexOf($p3k, "$p3root/p3b/second.txt")) 'L9-P3b ... file.txt was processed before second.txt (ordinal order, not directory order)'
T ($p3bl.Ok -and $p3h.Ok -and $p3h.SameAsBaseline) "L9-P3b parent replaced after the pin: the helper read the PINNED original (hash = baseline hash), never the substitute ($p3kind)"
T (-not $p3tr.Ok -and @($p3tr.Problems -match "after hash: ancestor $p3e/p3b was REPLACED").Count -eq 1) 'L9-P3b ... the ancestor recheck right after the hash reports the replaced parent'
T (@($p3tr.Problems -match "second\.txt: hash refused: $p3e/p3b is not the listed folder").Count -eq 1) 'L9-P3b ... the next file in that folder is refused by the listed-folder check in the walk (nothing more is read there)'
T ($p3tr.Outcomes["$p3root/p3b"] -match '^substituted \(was d' -and $p3tr.Outcomes[$p3f] -match '^substituted \(was f .*now [cp] ' -and $p3tr.Outcomes["$p3root/p3b/second.txt"] -eq 'missing' -and $p3tr.Outcomes["$p3root/p3b-old"] -match "^moved-original \(the object listed at baseline as $p3e/p3b\)" -and $p3tr.Outcomes["$p3root/other/o.txt"] -eq 'unchanged') 'L9-P3b ... exactly one outcome per path: p3b and file.txt substituted, second.txt missing, p3b-old the moved original, other files unchanged'
# case 2: the anchored work folder is replaced between the pin and the reopen
$p3pb = Join-Path $work ('p3b-anc-' + [guid]::NewGuid().ToString('N')); $p3root = New-P3bTree $p3pb; $p3f = "$p3root/p3b/file.txt"
[void][IO.Directory]::CreateDirectory("$p3pb/T/work-new/tree")
$p3kind = New-P3bSubstitute "$p3pb/T/work-new/tree/p3b"; $p3bl = New-TreeBaseline @($p3root) "$p3pb/T" (New-P3bAnchors "$p3pb/T")
[HarnessHash]::AfterPin = [Action[string]] { param($p) if ($p -eq $p3f) { [IO.Directory]::Move("$p3pb/T/work", "$p3pb/T/work-old"); [IO.Directory]::Move("$p3pb/T/work-new", "$p3pb/T/work") } }.GetNewClosure()
try { $p3tr = Get-TreeChanges $p3bl } finally { [HarnessHash]::AfterPin = $null }
$p3h = $p3tr.Hashes[$p3f]; $p3e = [regex]::Escape("$p3pb/T/work")
T ($p3bl.Ok -and $p3h.Ok -and $p3h.SameAsBaseline -and -not $p3tr.Ok -and @($p3tr.Problems -match "after hash: ancestor $p3e was REPLACED").Count -eq 1 -and @($p3tr.Problems -match "hash refused: $p3e is not the folder recorded at start").Count -ge 1) "L9-P3b anchored work folder replaced after the pin: pinned original read, then the ancestor recheck and the anchor check fail closed ($p3kind)"

# ---- L9 listing: exactly one outcome per recorded path ----
# Each path is reached from "/" without following a link in any component (Get-L9Stat; links: readlinkat relative to the
# parent between two such reads, which must agree), with its ancestors read the same way before and after (the system
# temp folder by identity, folders below it also by change time). A parent that is a link or not a folder stops the read
# there: nothing behind it is inspected. Nothing is opened for reading, listed, searched for or removed. The report
# descriptors the proxy kept are closed first.
Close-HeldReports
function Get-L9Ancestors([string]$P) {
    $res = New-OrdinalMap; $chain = @()
    if ($P -ne $work -and $P.StartsWith($work + '/')) { $q = [IO.Path]::GetDirectoryName($P); while ($q.Length -ge $work.Length) { $chain = , $q + $chain; if ($q -eq $work) { break }; $q = [IO.Path]::GetDirectoryName($q) } }
    foreach ($a in @($script:TempRoot9) + $chain) { $res[$a] = (Get-L9Stat $a).Meta }
    return $res
}
function Test-L9Lexical([string]$P) {
    if (-not $P.StartsWith('/') -or $P.Contains("`0")) { return $false }
    foreach ($part in $P.Substring(1).Split('/')) { if ($part -eq '' -or $part -eq '.' -or $part -eq '..') { return $false } }
    return ($P -eq $work -or $P.StartsWith($work + '/') -or [IO.Path]::GetDirectoryName($P) -eq $script:TempRoot9)
}
$paths9 = @($script:HarnessObs | ForEach-Object { $_.Path } | Select-Object -Unique)
$res9 = New-Object System.Collections.Generic.List[object]
foreach ($p9 in $paths9) {
    $hist9 = @($script:HarnessObs | Where-Object { $_.Path -eq $p9 })
    $anc0 = Get-L9Ancestors $p9
    $st9 = Get-L9Stat $p9; $now9 = $st9.Meta; $err9 = $st9.Errno; $link9 = ''; $linkOk9 = $true
    if ($now9 -and $now9.Type -eq 0xA000) {
        $link9 = [HarnessHash]::ReadLinkAnchored($p9, $script:L9Anchors)
        if ($null -eq $link9) { $link9 = "readlinkat failed (errno $([HarnessHash]::LastErrno) at $([HarnessHash]::LastFailedAt))"; $linkOk9 = $false }
        $now9b = (Get-L9Stat $p9).Meta; if (-not $now9b -or -not [HarnessHash]::SameEverything($now9, $now9b)) { $linkOk9 = $false }
    }
    $anc1 = Get-L9Ancestors $p9
    $ancOk9 = $true
    foreach ($a in $anc0.Keys) { $x0 = $anc0[$a]; $x1 = $anc1[$a]; if (-not $x0 -or -not $x1 -or $x0.Type -ne 0x4000 -or -not ([HarnessHash]::SameIdentity($x0, $x1) -and [HarnessHash]::SameBirth($x0, $x1)) -or ($a -ne $script:TempRoot9 -and ($x0.CSec -ne $x1.CSec -or $x0.CNsec -ne $x1.CNsec))) { $ancOk9 = $false } }
    $made9 = @($hist9 | Where-Object { $_.Kind -in 'created', 'created-by-proxy', 'written' -and $_.Meta })
    $last9 = if ($made9.Count) { $made9[-1] } else { $null }
    $gone9 = @($hist9 | Where-Object { $_.Kind -in 'moved-away', 'removed-by-scenario' -and (-not $last9 -or $_.Seq -gt $last9.Seq) })
    $unexp9 = @($hist9 | Where-Object { $_.Role -eq 'unexpected' -or $_.Kind -eq 'unexpected' })
    $role9 = $hist9[-1].Role; $ok9 = $false
    if (-not $ancOk9) { $what9 = 'AN ANCESTOR CHANGED (or is not a folder) while it was read' }
    elseif (-not $linkOk9) { $what9 = "THE LINK CHANGED between the two reads around readlink, or readlink failed ($link9)" }
    elseif ($unexp9.Count) { $what9 = "UNEXPECTED: $($unexp9[-1].Detail)" }
    elseif (-not $now9) {
        if (-not $st9.Absent) { $what9 = "STAT FAILED: $($st9.State)" }
        elseif ($gone9.Count) { $ok9 = $true; $what9 = "gone, as recorded ($($gone9[-1].Kind)$(if ($gone9[-1].Detail) { ': ' + $gone9[-1].Detail }))" }
        elseif (-not $last9) { $ok9 = $true; $what9 = 'never created (only intended)' }
        else { $what9 = "MISSING: recorded as created (#$($last9.Seq)) and gone without a recorded reason" }
    }
    elseif (-not $last9) { $what9 = 'PRESENT, BUT NEVER RECORDED AS CREATED' }
    elseif ($gone9.Count) { $what9 = "PRESENT AGAIN after it was recorded as $($gone9[-1].Kind)" }
    elseif ([HarnessHash]::SameIdentity($now9, $last9.Meta) -and [HarnessHash]::SameBirth($now9, $last9.Meta)) { $ok9 = $true; $what9 = "present: the $($last9.Role) recorded at #$($last9.Seq)" }
    else { $what9 = "A DIFFERENT OBJECT than the $($last9.Role) recorded at #$($last9.Seq) (a substitution nobody recorded)" }
    $res9.Add([pscustomobject]@{ Path = $p9; Ok = $ok9; Role = $role9; What = $what9; Lexical = (Test-L9Lexical $p9); History = @($hist9 | ForEach-Object { "#$($_.Seq) $($_.Role)/$($_.Kind)/$($_.State)" }) -join ', '; Link = $link9 })
}
foreach ($x9 in $res9) { $out.Add("LEFT  $(if ($x9.Ok) { 'ok     ' } else { 'PROBLEM' })  $($x9.Role)  $($x9.What)  $($x9.Path)$(if ($x9.Link) { "  -> $($x9.Link)" })  [$($x9.History)]") }
T ($res9.Count -eq $paths9.Count -and @($res9 | ForEach-Object { $_.Path } | Select-Object -Unique).Count -eq $paths9.Count) "L9 exactly one outcome per recorded path ($($res9.Count) paths, $($script:HarnessObs.Count) observations kept as history)"
$tNow9 = (Get-L9Stat $script:TempRoot9).Meta; $wNow9 = (Get-L9Stat $work).Meta
T (@($res9 | Where-Object { -not $_.Lexical }).Count -eq 0 -and $script:TempAnchor -and $script:WorkAnchor -and $tNow9 -and $wNow9 -and [HarnessHash]::SameIdentity($tNow9, $script:TempAnchor) -and [HarnessHash]::SameBirth($tNow9, $script:TempAnchor) -and [HarnessHash]::SameIdentity($wNow9, $script:WorkAnchor) -and [HarnessHash]::SameBirth($wNow9, $script:WorkAnchor)) "L9 containment: every recorded path is a plain absolute path that is the work folder ($work), inside it, or directly in the system temp folder ($script:TempRoot9); both anchors are the folders recorded at start ($(@($res9 | Where-Object { -not $_.Lexical } | ForEach-Object { $_.Path }) -join ', '))"
T (@($res9 | Where-Object { -not $_.Ok }).Count -eq 0) "L9 every outcome is explained: present as recorded, gone as recorded, or never created; no unexplained, unexpected or unrecorded object ($(@($res9 | Where-Object { -not $_.Ok }).Count) problems)"
$subs9 = @($script:HarnessObs | Where-Object { $_.Role -like 'substitute-*' })
$subsBad9 = @(foreach ($s9 in $subs9) {
        $orig9 = @($script:HarnessObs | Where-Object { $_.Path -eq $s9.Path -and $_.Seq -lt $s9.Seq -and $_.Kind -in 'moved-away', 'removed-by-scenario' })
        $mo9 = if ($orig9.Count -and $orig9[-1].Kind -eq 'moved-away') { @($script:HarnessObs | Where-Object { $_.Role -eq 'moved-original' -and $_.Meta -and [HarnessHash]::SameIdentity($_.Meta, $orig9[-1].Meta) -and [HarnessHash]::SameBirth($_.Meta, $orig9[-1].Meta) }) } else { @() }
        if (-not $orig9.Count -or ($orig9[-1].Kind -eq 'moved-away' -and -not $mo9.Count)) { $s9.Path } })
T ($subsBad9.Count -eq 0) "L9 originals and substitutes are told apart: each of the $($subs9.Count) substitutes is recorded after the original left its path, and every moved original is recorded where it went, by identity ($($subsBad9 -join ', '))"
# Route checks: every way this run creates something in the system temp folder is recorded (each checked independently)
$rec9 = @($paths9)
$made9All = @($script:HarnessObs | Where-Object { $_.Kind -in 'created', 'created-by-proxy', 'written' } | ForEach-Object { $_.Path } | Select-Object -Unique)
$r1Bad = @($script:R1Results | Where-Object { $made9All -notcontains $_ })
T ($r1Bad.Count -eq 0) "L9 route R1 (New-VoidTempFolder): all $($script:R1Results.Count) folders it returned are recorded as created ($($r1Bad -join ', '))"
$r2Bad = @($script:CreateAttempts | Where-Object { $rec9 -notcontains $_ })
T ($r2Bad.Count -eq 0) "L9 route R2 (folder creation attempts): all $($script:CreateAttempts.Count) attempts were recorded before they were made ($($r2Bad -join ', '))"
$selfAst9 = [System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$null, [ref]$null)
$tempVars9 = @($selfAst9.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Right.Extent.Text -match '^\s*Join-Path \$tr\b' -and $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.Left.VariablePath.UserPath } | Select-Object -Unique)
$obsArgs9 = @($selfAst9.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-HarnessObs' -and $n.CommandElements.Count -ge 2 -and $n.CommandElements[1] -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.CommandElements[1].VariablePath.UserPath } | Select-Object -Unique)
$neverMade9 = @('missing')       # a name made only to show that a folder which does not exist is refused
$r3Bad = @($tempVars9 | Where-Object { $_ -notin $neverMade9 -and $obsArgs9 -notcontains $_ })
T ($tempVars9.Count -ge 1 -and $r3Bad.Count -eq 0) "L9 route R3 (this harness's own items directly in the system temp folder), source-level: every variable assigned a path in the system temp folder ($($tempVars9 -join ', ')) is recorded with Add-HarnessObs, except the never-created $($neverMade9 -join ', ') ($($r3Bad -join ', '))"
# Route R3: creation-route analysis of THIS FILE (source level, conservative).
# Every place in this file that can create, write, move to, link, or change the mode/owner/times of a file-system item is a
# "creation site". Each target path of each site is traced through the code to a PATH CLASS; a site passes only if every
# class it can have is accepted, and anything the tracer cannot follow is UNKNOWN and fails the check.
#
# Path classes (what the target can be) and what each one requires:
#   work-root   the work folder itself ($work)                       accepted (route R6)
#   in-work     strictly inside the work folder                       accepted (route R6)
#   work-any    the work folder or inside it (parent of in-work)      accepted (route R6)
#   r1-root     a folder New-VoidTempFolder returned (.Path)          accepted (route R1: every returned folder is recorded)
#   in-r1       strictly inside such a folder                         accepted (contents are not tracked one by one)
#   in-temp:V   directly in the system temp folder, held by the       accepted only if V is recorded with Add-HarnessObs V
#               variable V (scope-qualified)                          in the same scope
#   below-temp:V  inside the item V names                             accepted only if V is recorded (as above)
#   sib-temp:V:S  V's name plus the suffix S, in the temp folder      accepted only if V is recorded AND S is -orig, -moved
#                                                                     or -old (route R4 reads exactly those names)
#   insib-temp:V:S  inside such a sibling                             the same as sib-temp:V:S
#   sib-r1:S      an R1 folder's name plus suffix S                    accepted only if S is -orig, -moved or -old (R4)
#   hook:K, hookin:K, hooksib:K:S   the path a test hook is handed   accepted: the hook touches only the item it was given,
#               (parameter of a script block), inside it, or its      items inside it, or P-orig/-moved/-old (S checked);
#               sibling                                               where the item lives is checked at run time (R1/R2/R4/R5)
#   discard     $null                                                 accepted only for a redirection (2>$null)
#   absent      a function parameter some caller does not pass        accepted only where a null path throws (Join-Path,
#                                                                     New-Item, Set-Content, .NET methods); a string built
#                                                                     from it ("$P/x", $P + 'x') is UNKNOWN
#   temp-root   the system temp folder itself                         REFUSED
#   abs-unknown an absolute path of unknown location (after a          REFUSED as a target; counts as a path, not an
#               StartsWith('/') guard)                                option, in a tool's argument list
#   unknown:... anything else                                         REFUSED
# Variable values are traced by scope and statement order (the rules are listed above Resolve-R3At): a parameter takes
# every argument its callers pass (and its default); a read sees the assignment that definitely reaches it in its block
# (or the assignments ending every branch of an earlier if/else); otherwise local assignments that come first, and
# otherwise every assignment of that name anywhere in this file (PowerShell's dynamic scoping). Where the rules cannot
# decide, more assignments are included, never fewer. Compound or multiple assignment, Set-Variable / New-Variable,
# -OutVariable/-ErrorVariable/-PipelineVariable/-Variable, [ref] and splatting make the value UNKNOWN.
# Child names (Join-Path's second argument, the text after "$P/" or "$P-") must be relative and contain no "." or ".."
# segment, for every value the name can take (constants, GUIDs, and variables whose values are all such constants).

$script:R3Tools = @{
    'mkdir'    = @{ Mode = 'all';   Short = 'mZ'; ShortArg = 'm'; Long = @('mode=', 'parents', 'verbose', 'context=') }
    'mkfifo'   = @{ Mode = 'all';   Short = 'mZ'; ShortArg = 'm'; Long = @('mode=', 'context=') }
    'mknod'    = @{ Mode = 'first'; Short = 'mZ'; ShortArg = 'm'; Long = @('mode=', 'context=') }
    'touch'    = @{ Mode = 'all';   Short = 'acdfhmrt'; ShortArg = 'drt'; Long = @('no-create', 'date=', 'no-dereference', 'reference=', 'time=') }
    'tee'      = @{ Mode = 'all';   Short = 'aip'; ShortArg = ''; Long = @('append', 'ignore-interrupts', 'output-error') }
    'truncate' = @{ Mode = 'all';   Short = 'cors'; ShortArg = 'rs'; Long = @('no-create', 'io-blocks', 'reference=', 'size=') }
    'cp'       = @{ Mode = 'dest';  Short = 'abdfHilLnPpRrsSTtuvxZ'; ShortArg = 'St'; Long = @('archive', 'attributes-only', 'backup', 'copy-contents', 'dereference', 'force', 'interactive', 'link', 'no-clobber', 'no-dereference', 'preserve', 'no-preserve=', 'parents', 'recursive', 'reflink', 'remove-destination', 'sparse=', 'strip-trailing-slashes', 'symbolic-link', 'suffix=', 'target-directory=', 'no-target-directory', 'update', 'verbose', 'one-file-system', 'context') }
    'mv'       = @{ Mode = 'dest';  Short = 'bfinSTtuvZ'; ShortArg = 'St'; Long = @('backup', 'force', 'interactive', 'no-clobber', 'strip-trailing-slashes', 'suffix=', 'target-directory=', 'no-target-directory', 'update', 'verbose', 'context') }
    'ln'       = @{ Mode = 'dest';  Short = 'bdfFiLnPrsSTtv'; ShortArg = 'St'; Long = @('backup', 'directory', 'force', 'interactive', 'logical', 'no-dereference', 'physical', 'relative', 'symbolic', 'suffix=', 'target-directory=', 'no-target-directory', 'verbose') }
    'install'  = @{ Mode = 'dest';  Short = 'bcCdDgmopsStTvZ'; ShortArg = 'gmoSt'; Long = @('backup', 'compare', 'directory', 'group=', 'mode=', 'owner=', 'preserve-timestamps', 'strip', 'strip-program=', 'suffix=', 'target-directory=', 'no-target-directory', 'verbose', 'preserve-context', 'context') }
    'chown'    = @{ Mode = 'owner'; Short = 'cfvhHLPR'; ShortArg = ''; Long = @('changes', 'dereference', 'no-dereference', 'from=', 'no-preserve-root', 'preserve-root', 'quiet', 'silent', 'reference=', 'recursive', 'verbose') }
    'chgrp'    = @{ Mode = 'owner'; Short = 'cfvhHLPR'; ShortArg = ''; Long = @('changes', 'dereference', 'no-dereference', 'no-preserve-root', 'preserve-root', 'quiet', 'silent', 'reference=', 'recursive', 'verbose') }
    'chmod'    = @{ Mode = 'owner'; Short = 'cfvR'; ShortArg = ''; Long = @('changes', 'no-preserve-root', 'preserve-root', 'quiet', 'silent', 'reference=', 'recursive', 'verbose') }
}
$script:R3Suffixes = @('-orig', '-moved', '-old')
# Built-in cmdlets that create, write or change nothing in the file system (with the parameters that would make them do
# so). Any other built-in cmdlet that is not analyzed as a creation site is listed as an invocation R3 cannot see into.
$script:R3QuietCmdlets = @{
    'ForEach-Object' = @(); 'Where-Object' = @(); 'Select-Object' = @(); 'Sort-Object' = @(); 'Group-Object' = @(); 'Measure-Object' = @()
    'Compare-Object' = @(); 'Get-Unique' = @(); 'Select-String' = @(); 'Out-Null' = @(); 'Out-String' = @(); 'Write-Output' = @(); 'Write-Host' = @()
    'Write-Verbose' = @(); 'Write-Warning' = @(); 'Write-Error' = @(); 'Write-Debug' = @(); 'Write-Information' = @(); 'Get-ChildItem' = @()
    'Get-Command' = @(); 'Get-Content' = @(); 'Get-FileHash' = @(); 'Get-Item' = @(); 'Get-Process' = @(); 'Get-Variable' = @(); 'Get-Date' = @()
    'Get-Random' = @(); 'Get-Location' = @(); 'Get-Member' = @(); 'Join-Path' = @(); 'Split-Path' = @(); 'Test-Path' = @(); 'Resolve-Path' = @()
    'ConvertFrom-Json' = @(); 'ConvertTo-Json' = @(); 'Start-Sleep' = @(); 'Set-StrictMode' = @(); 'Get-PSCallStack' = @()
    'Set-PSBreakpoint' = @(); 'Remove-PSBreakpoint' = @(); 'Add-Type' = @('OutputAssembly', 'OutputType')
}
# Remove-Item counts as quiet only on these providers (it is used to remove a stand-in function)
$script:R3QuietProviders = '^(function|variable|alias|env):'
$script:R3Cmdlets = @{
    'New-Item'      = @{ Val = @('Path', 'Name', 'ItemType', 'Value', 'Target', 'Credential'); Sw = @('Force', 'WhatIf', 'Confirm'); Targets = @('Path'); Pos = @('Path', 'Value') }
    'Set-Content'   = @{ Val = @('Path', 'LiteralPath', 'Value', 'Encoding', 'Stream', 'Filter', 'Include', 'Exclude', 'Credential'); Sw = @('Force', 'NoNewline', 'PassThru', 'AsByteStream', 'WhatIf', 'Confirm'); Targets = @('Path', 'LiteralPath'); Pos = @('Path', 'Value') }
    'Add-Content'   = @{ Val = @('Path', 'LiteralPath', 'Value', 'Encoding', 'Stream', 'Filter', 'Include', 'Exclude', 'Credential'); Sw = @('Force', 'NoNewline', 'PassThru', 'AsByteStream', 'WhatIf', 'Confirm'); Targets = @('Path', 'LiteralPath'); Pos = @('Path', 'Value') }
    'Out-File'      = @{ Val = @('FilePath', 'LiteralPath', 'Encoding', 'Width', 'InputObject'); Sw = @('Append', 'Force', 'NoClobber', 'NoNewline', 'WhatIf', 'Confirm'); Targets = @('FilePath', 'LiteralPath'); Pos = @('FilePath', 'Encoding') }
    'Tee-Object'    = @{ Val = @('FilePath', 'LiteralPath', 'Variable', 'InputObject', 'Encoding'); Sw = @('Append'); Targets = @('FilePath', 'LiteralPath'); Pos = @('FilePath') }
    'Copy-Item'     = @{ Val = @('Path', 'LiteralPath', 'Destination', 'Filter', 'Include', 'Exclude', 'Credential', 'ToSession', 'FromSession'); Sw = @('Container', 'Force', 'Recurse', 'PassThru', 'WhatIf', 'Confirm'); Targets = @('Destination'); Pos = @('Path', 'Destination') }
    'Move-Item'     = @{ Val = @('Path', 'LiteralPath', 'Destination', 'Filter', 'Include', 'Exclude', 'Credential'); Sw = @('Force', 'PassThru', 'WhatIf', 'Confirm'); Targets = @('Destination'); Pos = @('Path', 'Destination') }
    'Rename-Item'   = @{ Val = @('Path', 'LiteralPath', 'NewName', 'Credential'); Sw = @('Force', 'PassThru', 'WhatIf', 'Confirm'); Targets = @('@rename'); Pos = @('Path', 'NewName') }
    'Export-Csv'    = @{ Val = @('Path', 'LiteralPath', 'InputObject', 'Encoding', 'Delimiter'); Sw = @('Append', 'Force', 'NoClobber', 'NoTypeInformation', 'IncludeTypeInformation'); Targets = @('Path', 'LiteralPath'); Pos = @('Path') }
    'Export-Clixml' = @{ Val = @('Path', 'LiteralPath', 'InputObject', 'Encoding', 'Depth'); Sw = @('Force', 'NoClobber'); Targets = @('Path', 'LiteralPath'); Pos = @('Path') }
    'Set-Item'      = @{ Val = @('Path', 'LiteralPath', 'Value', 'Filter', 'Include', 'Exclude', 'Credential'); Sw = @('Force', 'PassThru'); Targets = @('Path', 'LiteralPath'); Pos = @('Path', 'Value') }
    'Clear-Content' = @{ Val = @('Path', 'LiteralPath', 'Filter', 'Include', 'Exclude', 'Stream', 'Credential'); Sw = @('Force'); Targets = @('Path', 'LiteralPath'); Pos = @('Path') }
}
$script:R3StaticMethods = @{
    'CreateDirectory' = 0; 'WriteAllText' = 0; 'WriteAllBytes' = 0; 'WriteAllLines' = 0; 'AppendAllText' = 0; 'AppendAllLines' = 0; 'AppendText' = 0
    'Create' = 0; 'CreateText' = 0; 'CreateSymbolicLink' = 0; 'OpenWrite' = 0; 'Open' = 0; 'SetUnixFileMode' = 0; 'SetAttributes' = 0
    'SetLastAccessTime' = 0; 'SetLastWriteTime' = 0; 'SetCreationTime' = 0; 'SetLastAccessTimeUtc' = 0; 'SetLastWriteTimeUtc' = 0; 'SetCreationTimeUtc' = 0
    'Replace' = @(0, 1, 2); 'Move' = @(0, 1); 'Copy' = 1; 'CreateTempSubdirectory' = -1
    # removing is analyzed like creating: a delete, and the source of a move or replace, must be in the approved scope
    'Delete' = 0
}

function New-R3Context($Ast, [string[]]$ExternalFunctions, [string[]]$ExternalVariables) {
    $c = @{ Ast = $Ast; Sources = @{}; Memo = @{}; VMemo = @{}; Stack = New-Object System.Collections.Generic.HashSet[string]; Ext = @($ExternalFunctions) }
    # aliases this file defines itself (Set-Alias / New-Alias with a constant name): a command of that name is not followed
    $c.UsingNs = @($Ast.UsingStatements | Where-Object { $_.UsingStatementKind -eq 'Namespace' } | ForEach-Object { $_.Name.Value })
    $c.FileAliases = @($Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -match '^(Set-Alias|New-Alias|sal|nal)$' }, $true) | ForEach-Object { $e = @($_.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] })[0]; if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $e.Value.ToLowerInvariant() } else { '*' } })
    $c.Functions = @{}; foreach ($f in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { if ($c.Functions.ContainsKey($f.Name.ToLowerInvariant())) { $c.Functions[$f.Name.ToLowerInvariant()] = $null } else { $c.Functions[$f.Name.ToLowerInvariant()] = $f } }
    $c.Calls = @{}; foreach ($cm in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) { $nm = $cm.GetCommandName(); if ($nm) { $k = $nm.ToLowerInvariant(); if (-not $c.Calls.ContainsKey($k)) { $c.Calls[$k] = New-Object System.Collections.Generic.List[object] }; $c.Calls[$k].Add($cm) } }
    # sources of every variable: assignments, foreach bindings, and everything that sets a variable in a way that is not traced
    foreach ($s in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
        $left = $s.Left; while ($left -is [System.Management.Automation.Language.ConvertExpressionAst] -or $left -is [System.Management.Automation.Language.AttributedExpressionAst]) { $left = $left.Child }
        if ($left -is [System.Management.Automation.Language.VariableExpressionAst]) {
            $rhs = R3-StatementExpr $s.Right
            if ($s.Operator -ne 'Equals') { Add-R3Source $c $left $s 'unknown' "compound assignment ($($s.Operator))" }
            elseif ($null -eq $rhs) { Add-R3Source $c $left $s 'unknown' 'assigned from a statement that is not a single expression' }
            else { Add-R3Source $c $left $s 'expr' $rhs }
        } elseif ($left -is [System.Management.Automation.Language.ArrayLiteralAst]) {
            foreach ($e in $left.Elements) { $v = $e; while ($v -is [System.Management.Automation.Language.ConvertExpressionAst]) { $v = $v.Child }; if ($v -is [System.Management.Automation.Language.VariableExpressionAst]) { Add-R3Source $c $v $s 'unknown' 'multiple assignment' } }
        }
    }
    foreach ($f in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForEachStatementAst] }, $true)) { $ce = R3-StatementExpr $f.Condition; if ($ce) { Add-R3Source $c $f.Variable $f 'expr' $ce } else { Add-R3Source $c $f.Variable $f 'unknown' 'bound by foreach over a statement this analysis does not follow' } }
    # variables set at script level by the files this script dot-sources (the guard, the helpers, the engine): not traced
    foreach ($v in @($ExternalVariables)) { Add-R3NamedUnknown $c $v 'set by a dot-sourced file' 'root' }
    foreach ($cm in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $nm = [string]$cm.GetCommandName()
        foreach ($e in $cm.CommandElements) {
            if ($e -is [System.Management.Automation.Language.CommandParameterAst] -and $e.ParameterName -match '^(OutVariable|ov|ErrorVariable|ev|WarningVariable|wv|InformationVariable|iv|PipelineVariable|pv|OutBuffer)$') {
                $i = [array]::IndexOf($cm.CommandElements, $e); $a = if ($e.Argument) { $e.Argument } elseif ($i + 1 -lt $cm.CommandElements.Count) { $cm.CommandElements[$i + 1] } else { $null }
                $vn = if ($a -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $a.Value.TrimStart('+') } else { '*' }
                Add-R3NamedUnknown $c $vn "set through -$($e.ParameterName)" $(if ($vn -match '^(script|global):') { 'root' } else { (R3-Scope $cm).Key })
            }
        }
        if ($nm -match '^(Set-Variable|New-Variable|sv|Tee-Object|Clear-Variable|Remove-Variable)$') {
            $na = $null; $els = $cm.CommandElements
            for ($i = 1; $i -lt $els.Count; $i++) { if ($els[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $els[$i].ParameterName -match '^(Name|n|Variable)$') { $na = if ($els[$i].Argument) { $els[$i].Argument } elseif ($i + 1 -lt $els.Count) { $els[$i + 1] } } }
            if (-not $na -and $nm -ne 'Tee-Object' -and $els.Count -gt 1 -and $els[1] -isnot [System.Management.Automation.Language.CommandParameterAst]) { $na = $els[1] }
            $hasScope = @($els | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -match '^(Scope|s)$' }).Count -gt 0
            if ($na) { $vn = if ($na -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $na.Value } else { '*' }; Add-R3NamedUnknown $c $vn "set through $nm" $(if ($hasScope) { '*' } elseif ($vn -match '^(script|global):') { 'root' } else { (R3-Scope $cm).Key }) }
        }
    }
    foreach ($r in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ConvertExpressionAst] -and $n.Type.TypeName.Name -eq 'ref' -and $n.Child -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) { $k = R3-VarKey $r.Child; Add-R3NamedUnknown $c $r.Child.VariablePath.UserPath 'passed as [ref]' $(if ($k.Script -or $k.Global) { 'root' } else { (R3-Scope $r).Key }) }
    return $c
}
# the items of a list, one by one (wrap the call in @() to get an array)
function R3-Arr($x) { if ($null -eq $x) { return }; foreach ($i in $x) { , $i } }
function R3-StatementExpr($st) {
    if ($st -is [System.Management.Automation.Language.CommandExpressionAst]) { return $st.Expression }
    if ($st -is [System.Management.Automation.Language.PipelineAst] -and $st.PipelineElements.Count -eq 1) {
        $pe = $st.PipelineElements[0]; if ($pe -is [System.Management.Automation.Language.CommandExpressionAst]) { return $pe.Expression }; if ($pe -is [System.Management.Automation.Language.CommandAst]) { return $pe }
    }
    return $null
}
function R3-VarKey($v) { $p = $v.VariablePath.UserPath; $script = $p -match '^script:'; $n = ($p -replace '^(script|local|private|global):', '').ToLowerInvariant(); return @{ Name = $n; Script = [bool]$script; Global = ($p -match '^global:') } }
function Add-R3Source($c, $varAst, $node, [string]$kind, $expr) {
    $k = R3-VarKey $varAst; $scope = if ($k.Script -or $k.Global) { 'root' } else { (R3-Scope $node).Key }
    if (-not $c.Sources.ContainsKey($k.Name)) { $c.Sources[$k.Name] = New-Object System.Collections.Generic.List[object] }
    $c.Sources[$k.Name].Add(@{ Kind = $kind; Expr = $(if ($kind -eq 'expr') { $expr } else { $null }); Why = $(if ($kind -ne 'expr') { $expr } else { '' }); Node = $node; Scope = $scope; Qualified = ($k.Script -or $k.Global); Offset = $node.Extent.StartOffset })
}
# scope '*': the variable can be set in any scope (a computed name or -Scope), so every read of that name is unknown
function Add-R3NamedUnknown($c, [string]$name, [string]$why, [string]$scope = '*') {
    $n = ($name -replace '^(script|local|private|global):', '').ToLowerInvariant()
    if (-not $c.Sources.ContainsKey($n)) { $c.Sources[$n] = New-Object System.Collections.Generic.List[object] }
    $c.Sources[$n].Add(@{ Kind = 'unknown'; Expr = $null; Why = $why; Node = $null; Scope = $scope; Qualified = ($scope -eq 'root'); Offset = -1 })
}
# The scope a node runs in: its function, or the script block expression it is in (hooks, closures), or the script
function R3-Scope($node) {
    $p = $node.Parent
    while ($p) {
        if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return @{ Key = "fn:$($p.Name):$($p.Extent.StartOffset)"; Node = $p; Kind = 'function'; Body = $p.Body } }
        if ($p -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return @{ Key = "sb:$($p.Extent.StartOffset)"; Node = $p; Kind = 'scriptblock'; Body = $p.ScriptBlock } }
        $p = $p.Parent
    }
    return @{ Key = 'root'; Node = $null; Kind = 'root'; Body = $null }
}
function R3-Params($scope) {
    if ($scope.Kind -eq 'function') { $ps = @(); if ($scope.Node.Parameters) { $ps = @($scope.Node.Parameters) } elseif ($scope.Body.ParamBlock) { $ps = @($scope.Body.ParamBlock.Parameters) }; return $ps }
    if ($scope.Kind -eq 'scriptblock' -and $scope.Body.ParamBlock) { return @($scope.Body.ParamBlock.Parameters) }
    return @()
}
# Where a variable read can get its value from: a list of @{ Kind = expr|hook|absent|class|token|discard|unknown; ... }
# Rules, most specific first (each one is sound for code in this file; see the limitations at the end of R3):
#   1. a parameter of the enclosing function: every caller's argument or the default, plus local assignments
#   2. the variable of an enclosing foreach (same scope) with no other assignment inside that loop: the loop's items
#   3. a guard: an earlier statement `if (<test on $v>) { throw ... }` in the block holding the read or in an enclosing
#      block of the same scope, with no assignment to the name between it and the read and no loop around the read that
#      assigns it; the recognized tests are -not $v.StartsWith($work + '/') (then $v is in the work folder),
#      -not $v.StartsWith('/') (then $v is an absolute path somewhere: enough to rule out an option, never accepted as a
#      creation target) and $v -cnotmatch '<one of the safe-name patterns>' (then $v is a safe name)
#   4. the reaching assignment: going outwards block by block from the read, the nearest earlier statement that assigns
#      the name, if it is an assignment statement or an if/else every branch of which ends by assigning it, and nothing
#      assigns the name inside the statement holding the read; the walk stops at a nested assignment or at a loop that
#      assigns the name (and, at script level, is not used when a function assigns $script:name)
#   5. a script block passed directly as an argument reads what its enclosing scope has at that point
#   6. otherwise local assignments if one comes first (unconditionally, before every read), else EVERY assignment and
#      parameter of that name anywhere in the file (dynamic scoping)
$script:R3SafeNamePatterns = @('^[A-Za-z0-9_][A-Za-z0-9_.-]*$', '^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$')
function Resolve-R3Var($c, $varAst) { $k = R3-VarKey $varAst; return @(Resolve-R3At $c $k.Name ($k.Script -or $k.Global) $varAst $varAst) }
function Resolve-R3At($c, [string]$n, [bool]$qualified, $posNode, $varAst) {
    if ($n -in 'true', 'false') { return @(@{ Kind = 'unknown'; Why = "`$$n is not a path" }) }
    if ($n -eq 'null') { return @(@{ Kind = 'discard' }) }
    $all = @(R3-Arr $c.Sources[$n])
    $star = @($all | Where-Object { $_.Scope -eq '*' }); if ($star.Count) { return @(@{ Kind = 'unknown'; Why = "`$$n is $($star[0].Why)" }) }
    if ($c.Sources.ContainsKey('*')) { return @(@{ Kind = 'unknown'; Why = 'a variable is set by a name the analysis cannot read' }) }
    $scope = if ($qualified) { @{ Key = 'root'; Node = $null; Kind = 'root'; Body = $c.Ast } } else { R3-Scope $posNode }
    if ($scope.Kind -eq 'root') { $scope.Body = $c.Ast }
    $inScope = @($all | Where-Object { $_.Scope -eq $scope.Key -and ($scope.Key -eq 'root' -or -not $_.Qualified) })
    # 1. parameter
    if (-not $qualified) {
        $param = @(R3-Params $scope | Where-Object { $_.Name.VariablePath.UserPath.ToLowerInvariant() -eq $n })
        if ($param.Count) {
            $g = R3-Guard $c $n $scope $posNode $inScope; if ($g) { return @(, $g) }
            $res = if ($scope.Kind -eq 'function') { @(R3-ParamEntries $c $scope.Node $param[0]) } else { @(@{ Kind = 'hook'; Key = "$($scope.Key):$n" }) }
            if ($inScope.Count) { $res = @(@($res) + @(R3-SourcesToEntries $c $inScope $n)) }
            return $res
        }
    }
    # 3 before 2: a guard inside a loop body refers to the current item, so it is checked before the loop's items
    $g = R3-Guard $c $n $scope $posNode $inScope; if ($g) { return @(, $g) }
    # 2. enclosing foreach
    $p = $posNode.Parent
    while ($p -and $p -ne $scope.Body -and $p -isnot [System.Management.Automation.Language.FunctionDefinitionAst] -and $p -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) {
        if ($p -is [System.Management.Automation.Language.ForEachStatementAst] -and $p.Variable.VariablePath.UserPath.ToLowerInvariant() -eq $n -and $posNode.Extent.StartOffset -ge $p.Body.Extent.StartOffset -and $posNode.Extent.EndOffset -le $p.Body.Extent.EndOffset) {
            $inner = @($inScope | Where-Object { $_.Node -ne $p -and $_.Offset -ge $p.Body.Extent.StartOffset -and $_.Offset -lt $p.Body.Extent.EndOffset })
            if (-not $inner.Count) { return @(R3-SourcesToEntries $c @($inScope | Where-Object { $_.Node -eq $p }) $n) }
            break
        }
        $p = $p.Parent
    }
    # 4. reaching assignment
    # walk the statement blocks from the read outwards: in each, the last earlier assignment statement of that block
    $outerFns = ($scope.Kind -eq 'root' -and @($all | Where-Object { $_.Qualified -and $_.Scope -eq 'root' -and $_.Node -and (R3-Scope $_.Node).Kind -ne 'root' }).Count)
    if (-not $outerFns) {
        $x = $posNode
        while ($x -and $x.Parent -and $x -ne $scope.Body) {
            $blk = $x.Parent
            if ($blk -is [System.Management.Automation.Language.FunctionDefinitionAst] -or $blk -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { break }
            if ($blk -is [System.Management.Automation.Language.NamedBlockAst] -or $blk -is [System.Management.Automation.Language.StatementBlockAst]) {
                $stmts = @($blk.Statements); $ix = [array]::IndexOf($stmts, $x)
                $defs = R3-DefsBefore $inScope $stmts $ix
                if ($null -ne $defs) {
                    $hold = @($inScope | Where-Object { $_.Offset -lt 0 -or ($_.Offset -ge $x.Extent.StartOffset -and $_.Offset -lt $x.Extent.EndOffset) })
                    if (-not $hold.Count) { return @($defs | ForEach-Object { @{ Kind = 'expr'; Expr = $_.Expr; Ctx = $_.Node } }) }
                    break
                }
                # an assignment to the name earlier in this block but not as its own statement (nested): stop
                if (@($inScope | Where-Object { $_.Offset -ge $blk.Extent.StartOffset -and $_.Offset -lt $x.Extent.StartOffset }).Count) { break }
                if ($blk -is [System.Management.Automation.Language.NamedBlockAst]) { break }
            }
            # a loop: the read can see values assigned later in the loop body (previous iteration)
            if ($blk -is [System.Management.Automation.Language.LoopStatementAst] -and @($inScope | Where-Object { $_.Node -ne $blk -and $_.Offset -ge $blk.Extent.StartOffset -and $_.Offset -lt $blk.Extent.EndOffset }).Count) { break }
            $x = $blk
        }
    }
    # 5. a script block passed directly as an argument
    if ($scope.Kind -eq 'scriptblock' -and -not $inScope.Count -and ($scope.Node.Parent -is [System.Management.Automation.Language.CommandAst] -or $scope.Node.Parent -is [System.Management.Automation.Language.CommandParameterAst])) { return @(Resolve-R3At $c $n $false $scope.Node $varAst) }
    if ($scope.Kind -eq 'root') { return @(R3-SourcesToEntries $c $inScope $n) }
    # 6. local-first, else everything of that name
    $local = @($inScope)
    if ($local.Count -and (R3-LocalFirst $scope $n $local)) { return @(R3-SourcesToEntries $c $local $n) }
    $others = @($all | Where-Object { $_.Scope -ne $scope.Key -or $_.Qualified })
    $res = @(R3-SourcesToEntries $c (@($local) + @($others)) $n)
    foreach ($sc in @($c.Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.ParameterAst] -and $x.Name.VariablePath.UserPath.ToLowerInvariant() -eq $n }, $true))) {
        $ps = R3-Scope $sc; if ($ps.Key -eq $scope.Key) { continue }
        $owner = $sc.Parent; while ($owner -and $owner -isnot [System.Management.Automation.Language.FunctionDefinitionAst] -and $owner -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) { $owner = $owner.Parent }
        if ($owner -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $res += @(R3-ParamEntries $c $owner $sc) } else { $res += @(@{ Kind = 'hook'; Key = "sb:$($owner.Extent.StartOffset):$n" }) }
    }
    return $res
}
# The assignments that definitely reach the statement at index $ix of a block: the nearest earlier statement that assigns
# the name, if it is an assignment statement, or an if/else in which every branch ends by assigning it; $null otherwise
function R3-DefsBefore($inScope, $stmts, [int]$ix) {
    for ($i = $ix - 1; $i -ge 0; $i--) {
        $st = $stmts[$i]
        $inside = @($inScope | Where-Object { $_.Offset -ge $st.Extent.StartOffset -and $_.Offset -lt $st.Extent.EndOffset })
        if (-not $inside.Count) { continue }
        return (R3-FinalDefs $inScope $st)
    }
    return $null
}
function R3-FinalDefs($inScope, $st) {
    $own = @($inScope | Where-Object { $_.Node -eq $st -and $_.Kind -eq 'expr' })
    if ($own.Count -eq 1 -and $st -is [System.Management.Automation.Language.AssignmentStatementAst]) { return , @($own[0]) }
    if ($st -is [System.Management.Automation.Language.IfStatementAst] -and $st.ElseClause) {
        $acc = @()
        foreach ($b in @($st.Clauses | ForEach-Object { $_.Item2 }) + @($st.ElseClause)) {
            $bs = @($b.Statements); $d = R3-DefsBefore $inScope $bs $bs.Count; if ($null -eq $d) { return $null }; $acc += $d
        }
        # the conditions themselves must not assign the name
        foreach ($cl in $st.Clauses) { if (@($inScope | Where-Object { $_.Offset -ge $cl.Item1.Extent.StartOffset -and $_.Offset -lt $cl.Item1.Extent.EndOffset }).Count) { return $null } }
        return , $acc
    }
    return $null
}
function R3-Guard($c, [string]$n, $scope, $posNode, $inScope) {
    if ($scope.Kind -eq 'root' -and @(R3-Arr $c.Sources[$n] | Where-Object { $_.Qualified -and $_.Node -and (R3-Scope $_.Node).Kind -ne 'root' }).Count) { return $null }
    $x = $posNode
    while ($x -and $x.Parent -and $x -ne $scope.Body) {
        $blk = $x.Parent
        if ($blk -is [System.Management.Automation.Language.FunctionDefinitionAst] -or $blk -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $null }
        if ($blk -is [System.Management.Automation.Language.LoopStatementAst] -and @($inScope | Where-Object { $_.Node -ne $blk -and $_.Offset -ge $blk.Extent.StartOffset -and $_.Offset -lt $blk.Extent.EndOffset }).Count) { return $null }
        if ($blk -is [System.Management.Automation.Language.NamedBlockAst] -or $blk -is [System.Management.Automation.Language.StatementBlockAst]) {
            $stmts = @($blk.Statements); $ix = [array]::IndexOf($stmts, $x)
            for ($i = $ix - 1; $i -ge 0; $i--) {
                $st = $stmts[$i]
                $cls = R3-GuardClass $st $n
                if ($cls) {
                    $between = @($inScope | Where-Object { $_.Offset -lt 0 -or ($_.Offset -gt $st.Extent.StartOffset -and $_.Offset -lt $x.Extent.EndOffset) })
                    if ($between.Count) { return $null }
                    return $cls
                }
                if (@($inScope | Where-Object { $_.Offset -ge $st.Extent.StartOffset -and $_.Offset -lt $st.Extent.EndOffset }).Count) { return $null }
            }
            if ($blk -is [System.Management.Automation.Language.NamedBlockAst]) { return $null }
        }
        $x = $blk
    }
    return $null
}
# `if (<test>) { throw ... }` with one clause, no else, and a throw as its only statement; the recognized tests
function R3-GuardClass($st, [string]$n) {
    if ($st -isnot [System.Management.Automation.Language.IfStatementAst] -or $st.Clauses.Count -ne 1 -or $st.ElseClause) { return $null }
    $body = @($st.Clauses[0].Item2.Statements)
    if ($body.Count -ne 1 -or $body[0] -isnot [System.Management.Automation.Language.ThrowStatementAst]) { return $null }
    $cond = $st.Clauses[0].Item1.Extent.Text.Trim()
    if ($cond -imatch ('^-not \$(script:)?' + [regex]::Escape($n) + '\.StartsWith\(\$work \+ ''/''\)$')) { return @{ Kind = 'class'; Class = 'in-work' } }
    if ($cond -imatch ('^-not \$(script:)?' + [regex]::Escape($n) + '\.StartsWith\(''/''\)$')) { return @{ Kind = 'class'; Class = 'abs-unknown' } }
    foreach ($pat in $script:R3SafeNamePatterns) { if ($cond -ieq ('$' + $n + " -cnotmatch '" + $pat + "'")) { return @{ Kind = 'token'; Multi = ($pat -like '*(/*') } } }
    return $null
}
function R3-SourcesToEntries($c, $sources, [string]$n) {
    if (-not @($sources).Count) { return @(@{ Kind = 'unknown'; Why = "`$$n has no assignment this analysis can see" }) }
    foreach ($s in $sources) { if ($s.Kind -eq 'expr') { @{ Kind = 'expr'; Expr = $s.Expr; Ctx = $s.Node } } else { @{ Kind = 'unknown'; Why = "`$$n is $($s.Why)" } } }
}
# A local assignment hides outer values only if it is an unconditional statement of the scope's own body that comes
# before every read of the name in that scope
function R3-LocalFirst($scope, [string]$n, $local) {
    $top = @($local | Where-Object { $_.Node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Node.Parent -is [System.Management.Automation.Language.NamedBlockAst] -and $_.Node.Parent.Parent -eq $scope.Body })
    if (-not $top.Count) { return $false }
    $first = ($top | ForEach-Object { $_.Node.Extent.StartOffset } | Measure-Object -Minimum).Minimum
    $firstEnd = @($top | Where-Object { $_.Node.Extent.StartOffset -eq $first })[0].Node.Right.Extent.EndOffset
    $reads = @($scope.Body.FindAll({ param($x) $x -is [System.Management.Automation.Language.VariableExpressionAst] -and ($x.VariablePath.UserPath -replace '^(local|private):', '').ToLowerInvariant() -eq $n }, $true) | Where-Object { (R3-Scope $_).Key -eq $scope.Key })
    foreach ($r in $reads) { if ($r.Extent.StartOffset -lt $firstEnd -and -not ($r.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and $r.Parent.Left -eq $r -and $r.Extent.StartOffset -eq $first)) { return $false } }
    return $true
}
# A function parameter takes what each caller passes (named, abbreviated or positional), or its default, or nothing
function R3-ParamEntries($c, $fn, $paramAst) {
    $calls = @(R3-Arr $c.Calls[$fn.Name.ToLowerInvariant()])
    if ($null -eq $c.Functions[$fn.Name.ToLowerInvariant()]) { return @(@{ Kind = 'unknown'; Why = "function $($fn.Name) is defined more than once" }) }
    if (-not $calls.Count) { return @(@{ Kind = 'unknown'; Why = "function $($fn.Name) has no caller in this file" }) }
    $plist = if ($fn.Parameters) { @($fn.Parameters) } else { @($fn.Body.ParamBlock.Parameters) }
    $names = @($plist | ForEach-Object { $_.Name.VariablePath.UserPath })
    $isSw = { param($p) @($p.Attributes | Where-Object { $_.TypeName.Name -match '^(switch|System\.Management\.Automation\.SwitchParameter)$' }).Count -gt 0 }
    $posNames = @($plist | Where-Object { -not (& $isSw $_) } | ForEach-Object { $_.Name.VariablePath.UserPath })
    $want = $paramAst.Name.VariablePath.UserPath
    foreach ($call in $calls) {
        $els = $call.CommandElements; $pos = @(); $bound = $null; $fail = $null
        for ($i = 1; $i -lt $els.Count; $i++) {
            $e = $els[$i]
            if ($e -is [System.Management.Automation.Language.VariableExpressionAst] -and $e.Splatted) { $fail = 'a caller splats its arguments'; break }
            if ($e -is [System.Management.Automation.Language.CommandParameterAst]) {
                $m = @($names | Where-Object { $_ -ieq $e.ParameterName }); if (-not $m.Count) { $m = @($names | Where-Object { $_.StartsWith($e.ParameterName, [StringComparison]::OrdinalIgnoreCase) }) }
                if ($m.Count -ne 1) { $fail = "a caller passes -$($e.ParameterName), which does not match one parameter"; break }
                $pa = @($plist | Where-Object { $_.Name.VariablePath.UserPath -eq $m[0] })[0]
                $val = if ($e.Argument) { $e.Argument } elseif (& $isSw $pa) { $null } elseif ($i + 1 -lt $els.Count) { $i++; $els[$i] } else { $null }
                if ($m[0] -eq $want) { $bound = $val; if ($null -eq $val) { $fail = 'bound without a value' } }
            } else { $pos += $e }
        }
        if ($fail) { @{ Kind = 'unknown'; Why = "parameter `$$want of $($fn.Name): $fail" }; continue }
        if ($null -eq $bound) { $ix = [array]::IndexOf($posNames, $want); if ($ix -ge 0 -and $ix -lt $pos.Count) { $bound = $pos[$ix] } }
        if ($null -ne $bound) { @{ Kind = 'expr'; Expr = $bound; Ctx = $call } }
        elseif ($paramAst.DefaultValue) { @{ Kind = 'expr'; Expr = $paramAst.DefaultValue; Ctx = $paramAst } }
        else { @{ Kind = 'absent' } }
    }
}
function R3-Unwrap($e) {
    while ($true) {
        if ($e -is [System.Management.Automation.Language.ParenExpressionAst]) { $x = R3-StatementExpr $e.Pipeline; if ($null -eq $x) { return $e }; $e = $x; continue }
        if ($e -is [System.Management.Automation.Language.SubExpressionAst] -or $e -is [System.Management.Automation.Language.ArrayExpressionAst]) { $sts = @($e.SubExpression.Statements); if ($sts.Count -ne 1) { return $e }; $x = R3-StatementExpr $sts[0]; if ($null -eq $x) { return $e }; $e = $x; continue }
        if ($e -is [System.Management.Automation.Language.ConvertExpressionAst] -and $e.Type.TypeName.Name -match '^(string|System\.String)$') { $e = $e.Child; continue }
        return $e
    }
}
# ---- possible constant values of a string expression (for child names); $null = not enumerable ----
function Get-R3Values($c, $e, [int]$depth = 0) {
    if ($depth -gt 12) { return $null }
    $e = R3-Unwrap $e
    if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst]) { if ($e.StringConstantType -notin 'SingleQuoted', 'DoubleQuoted', 'BareWord') { return $null }; return , @($e.Value) }
    if ($e -is [System.Management.Automation.Language.ConstantExpressionAst] -and $e.Value -is [int]) { return , @([string]$e.Value) }
    if ($e -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) {
        $t = $e.Expression; $mn = $e.Member.Extent.Text
        if ($e.Static -and $t.Extent.Text -match '^\[(System\.)?guid\]$' -and $mn -eq 'NewGuid' -and $e.Arguments.Count -eq 0) { return , @('g0') }
        if (-not $e.Static -and $mn -eq 'ToString' -and $t -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $t.Static -and $t.Expression.Extent.Text -match '^\[(System\.)?guid\]$' -and $t.Member.Extent.Text -eq 'NewGuid') { return , @('g0') }
        return $null
    }
    if ($e -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -or ($e -is [System.Management.Automation.Language.BinaryExpressionAst] -and $e.Operator -eq 'Plus')) {
        $parts = R3-StringParts $e; if ($null -eq $parts) { return $null }
        $acc = @(''); foreach ($p in $parts) { $vs = if ($p -is [string]) { , @($p) } else { Get-R3Values $c $p ($depth + 1) }; if ($null -eq $vs) { return $null }; $acc = @(foreach ($a in $acc) { foreach ($v in $vs) { $a + $v } }); if ($acc.Count -gt 256) { return $null } }
        return , $acc
    }
    if ($e -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $key = "V:$($e.VariablePath.UserPath):$((R3-Scope $e).Key)"; if ($c.Stack.Contains($key)) { return $null }; [void]$c.Stack.Add($key)
        try { $acc = @(); foreach ($r in (Resolve-R3Var $c $e)) { if ($r.Kind -eq 'token') { $acc += $(if ($r.Multi) { 'n0/n0' } else { 'n0' }); continue }; if ($r.Kind -ne 'expr') { return $null }; $vs = Get-R3Values $c $r.Expr ($depth + 1); if ($null -eq $vs) { return $null }; $acc += $vs }; return , @($acc | Select-Object -Unique) } finally { [void]$c.Stack.Remove($key) }
    }
    if ($e -is [System.Management.Automation.Language.CommandAst] -and -not $e.GetCommandName() -and $e.InvocationOperator -eq 'Ampersand' -and $e.CommandElements.Count -eq 1 -and $e.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $acc = @(); foreach ($r in (Resolve-R3Var $c $e.CommandElements[0])) {
            if ($r.Kind -ne 'expr' -or (R3-Unwrap $r.Expr) -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $null }
            $sb = (R3-Unwrap $r.Expr).ScriptBlock; if ($sb.ParamBlock -or $sb.BeginBlock -or $sb.ProcessBlock) { return $null }; $sts = @($sb.EndBlock.Statements); if ($sts.Count -ne 1) { return $null }
            $x = R3-StatementExpr $sts[0]; if ($null -eq $x) { return $null }; $vs = Get-R3Values $c $x ($depth + 1); if ($null -eq $vs) { return $null }; $acc += $vs }
        return , $acc
    }
    if ($e -is [System.Management.Automation.Language.ArrayLiteralAst]) { $acc = @(); foreach ($x in $e.Elements) { $vs = Get-R3Values $c $x ($depth + 1); if ($null -eq $vs) { return $null }; $acc += $vs }; return , $acc }
    return $null
}
# A string expression as an ordered list of parts: [string] constants and expression ASTs; $null if not a plain string
function R3-StringParts($e) {
    $e = R3-Unwrap $e
    if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst]) { if ($e.StringConstantType -notin 'SingleQuoted', 'DoubleQuoted', 'BareWord') { return $null }; return , @($e.Value) }
    if ($e -is [System.Management.Automation.Language.BinaryExpressionAst] -and $e.Operator -eq 'Plus') { $l = R3-StringParts $e.Left; $r = R3-StringParts $e.Right; if ($null -eq $l -or $null -eq $r) { return $null }; return , @($l + $r) }
    if ($e -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
        if ($e.StringConstantType -ne 'DoubleQuoted') { return $null }
        $txt = $e.Extent.Text; $base = $e.Extent.StartOffset; $pos = 1; $parts = @()
        foreach ($ne in ($e.NestedExpressions | Sort-Object { $_.Extent.StartOffset })) {
            $s = $ne.Extent.StartOffset - $base; $lit = $txt.Substring($pos, $s - $pos); if ($lit.Contains('`')) { return $null }; if ($lit) { $parts += $lit }
            $parts += , $ne; $pos = $ne.Extent.EndOffset - $base
        }
        $lit = $txt.Substring($pos, $txt.Length - 1 - $pos); if ($lit.Contains('`')) { return $null }; if ($lit) { $parts += $lit }
        return , $parts
    }
    return , @(, $e)
}
# A relative name is safe if, for every value it can take, it is not absolute and has no "." or ".." component;
# with -NoSlash it must also contain no "/" (a suffix on a name)
function Test-R3SafeName($c, $parts, [switch]$NoSlash) {
    $acc = @('')
    foreach ($p in $parts) { $vs = if ($p -is [string]) { , @($p) } else { Get-R3Values $c $p }; if ($null -eq $vs) { return $false }; $acc = @(foreach ($a in $acc) { foreach ($v in $vs) { $a + $v } }); if ($acc.Count -gt 256) { return $false } }
    foreach ($v in $acc) {
        if ($v.Length -eq 0 -or $v.StartsWith('/') -or $v.Contains("`0") -or $v.Contains('\')) { return $false }
        if ($NoSlash -and $v.Contains('/')) { return $false }
        foreach ($seg in $v.Split('/')) { if ($seg -eq '.' -or $seg -eq '..') { return $false } }
    }
    return $true
}
# ---- path classes ----
function R3-Child($cls) { switch -Regex ($cls) { '^(work-root|in-work|work-any)$' { 'in-work' } '^temp-root$' { 'in-temp:?' } '^(in-temp|below-temp):(.+)$' { "below-temp:$($Matches[2])" } '^(sib-temp|insib-temp):(.+):([^:]*)$' { "insib-temp:$($Matches[2]):$($Matches[3])" } '^(r1-root|in-r1)$' { 'in-r1' } '^sib-r1:' { 'unknown:inside a sibling of a New-VoidTempFolder folder' } '^(hook|hookin):(.+)$' { "hookin:$($Matches[2])" } '^absent$' { 'absent' } default { if ($cls -like 'unknown:*') { $cls } else { "unknown:a child of $cls" } } } }
function R3-Sibling($cls, [string]$sfx) { if ($sfx.Contains(':')) { $sfx = '?' }; switch -Regex ($cls) { '^insib-temp:' { $cls } '^in-work$' { 'in-work' } '^in-temp:(.+)$' { "sib-temp:$($Matches[1]):$sfx" } '^r1-root$' { "sib-r1:$sfx" } '^below-temp:(.+)$' { "below-temp:$($Matches[1])" } '^in-r1$' { 'in-r1' } '^hook:(.+)$' { "hooksib:$($Matches[1]):$sfx" } '^hookin:(.+)$' { "hookin:$($Matches[1])" } default { if ($cls -like 'unknown:*') { $cls } else { "unknown:$cls with '$sfx' appended (could leave its folder)" } } } }
function R3-Parent($cls) { switch -Regex ($cls) { '^in-work$' { 'work-any' } '^absent$' { 'absent' } default { if ($cls -like 'unknown:*') { $cls } else { "unknown:the parent of $cls" } } } }
# The classes a path expression can have
function Get-R3Classes($c, $e, $ctx) {
    $e = R3-Unwrap $e
    if ($e -is [System.Management.Automation.Language.ArrayLiteralAst]) { return @($e.Elements | ForEach-Object { Get-R3Classes $c $_ $ctx }) }
    if ($e -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $k = R3-VarKey $e
        $fixed = @{ 'work' = 'work-root'; 'tr' = 'temp-root'; 'tempRoot9' = 'temp-root' }
        if ($fixed.ContainsKey($k.Name)) {
            $src = @(R3-Arr $c.Sources[$k.Name])
            if ($src.Count -eq 1 -and $src[0].Scope -eq 'root' -and $src[0].Kind -eq 'expr') { return @($fixed[$k.Name]) }
            return @("unknown:`$$($k.Name) is assigned more than once or not at script level, so it is not the fixed root")
        }
        # memo per read (the rules depend on where the read is); the cycle guard per name and scope
        $key = "C:$($k.Name):$($k.Script):$((R3-Scope $e).Key):$($e.Extent.StartOffset)"; $cyc = "Y:$($k.Name):$($k.Script):$((R3-Scope $e).Key)"
        if ($c.VMemo.ContainsKey($key)) { return @($c.VMemo[$key]) }
        if ($c.Stack.Contains($cyc)) { return @("unknown:`$$($k.Name) depends on itself") }
        [void]$c.Stack.Add($cyc)
        try {
            $res = @(foreach ($r in (Resolve-R3Var $c $e)) {
                    switch ($r.Kind) {
                        'expr' { $cl = @(Get-R3Classes $c $r.Expr $r.Ctx); if ($cl -contains 'absent' -and (R3-TruthyGuarded $r.Expr $r.Ctx)) { $cl = @($cl | Where-Object { $_ -ne 'absent' }) }; if ($cl -contains 'in-temp:?') { $cl = @($cl | ForEach-Object { if ($_ -eq 'in-temp:?') { "in-temp:$($k.Name)@$(if ($k.Script) { 'root' } else { (R3-Scope $r.Ctx).Key })" } else { $_ } }) }; $cl }
                        'hook' { "hook:$($r.Key)" }
                        'class' { $r.Class }
                        'token' { "unknown:`$$($k.Name) is a name, not a path" }
                        'absent' { 'absent' }
                        'discard' { 'discard' }
                        default { "unknown:$($r.Why)" }
                    } })
            $res = @($res | Select-Object -Unique); $c.VMemo[$key] = $res; return $res
        } finally { [void]$c.Stack.Remove($cyc) }
    }
    if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return @($(if ($e.Value.StartsWith('/')) { "unknown:the literal path '$($e.Value)'" } else { "unknown:'$($e.Value)' is relative to the current folder" })) }
    if ($e -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -or ($e -is [System.Management.Automation.Language.BinaryExpressionAst] -and $e.Operator -eq 'Plus')) {
        $parts = R3-StringParts $e
        if ($null -eq $parts -or $parts.Count -lt 1 -or $parts[0] -is [string]) { return @("unknown:a string that does not start with a traced path ($($e.Extent.Text))") }
        $base = @(Get-R3Classes $c $parts[0] $ctx); $rest = @($parts | Select-Object -Skip 1)
        if (-not $rest.Count) { return $base }
        if ($base -contains 'absent') { $base = @($base | ForEach-Object { if ($_ -eq 'absent') { "unknown:a missing parameter inside a string ($($e.Extent.Text)) gives a different path" } else { $_ } }) }
        if ($rest[0] -is [string] -and $rest[0].StartsWith('/')) {
            $r2 = @($rest[0].Substring(1)) + @($rest | Select-Object -Skip 1); if ($r2[0] -eq '') { $r2 = @($r2 | Select-Object -Skip 1) }
            if (-not $r2.Count -or -not (Test-R3SafeName $c $r2)) { return @("unknown:the child name in $($e.Extent.Text) is not a safe relative name") }
            return @($base | ForEach-Object { R3-Child $_ })
        }
        # "$P-moved/x": a suffix on the name, then a child of that sibling
        if ($rest[0] -is [string] -and $rest[0].Contains('/')) {
            $cut = $rest[0].IndexOf('/'); $sfx0 = $rest[0].Substring(0, $cut); $after = @($rest[0].Substring($cut + 1)) + @($rest | Select-Object -Skip 1); if ($after[0] -eq '') { $after = @($after | Select-Object -Skip 1) }
            if (-not (Test-R3SafeName $c @($sfx0) -NoSlash) -or -not $after.Count -or -not (Test-R3SafeName $c $after)) { return @("unknown:the suffix or child name in $($e.Extent.Text) is not safe") }
            return @($base | ForEach-Object { R3-Child (R3-Sibling $_ $sfx0) })
        }
        if (-not (Test-R3SafeName $c $rest -NoSlash)) { return @("unknown:the suffix in $($e.Extent.Text) is not a safe name suffix") }
        $sfx = if ($rest.Count -eq 1 -and $rest[0] -is [string]) { $rest[0] } else { '?' }
        return @($base | ForEach-Object { R3-Sibling $_ $sfx })
    }
    if ($e -is [System.Management.Automation.Language.MemberExpressionAst] -and -not $e.Static -and $e.Member -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        $obj = @(Get-R3Classes $c $e.Expression $ctx); $mn = $e.Member.Value
        return @($obj | ForEach-Object {
                if ($_ -eq 'r1-object' -and $mn -eq 'Path') { 'r1-root' }
                elseif ($_ -match '^gci\{(.+)\}$' -and $mn -eq 'FullName') { R3-Child $Matches[1] }
                elseif ($_ -like 'unknown:*') { $_ } else { "unknown:.$mn of $_" } })
    }
    if ($e -is [System.Management.Automation.Language.IndexExpressionAst]) {
        $t = R3-Unwrap $e.Target
        if ($t -is [System.Management.Automation.Language.CommandAst] -and $t.GetCommandName() -eq 'Get-ChildItem') {
            $lp = $null; $bad = $false; $els = $t.CommandElements
            for ($i = 1; $i -lt $els.Count; $i++) { $x = $els[$i]; if ($x -is [System.Management.Automation.Language.CommandParameterAst]) { if ($x.ParameterName -match '^(LiteralPath|Path)$') { $lp = $els[++$i] } elseif ($x.ParameterName -notmatch '^(File|Directory|Force|Filter)$') { $bad = $true } elseif ($x.ParameterName -eq 'Filter') { $i++ } } else { if (-not $lp) { $lp = $x } else { $bad = $true } } }
            if ($bad -or -not $lp) { return @("unknown:Get-ChildItem with options this analysis does not follow") }
            return @(Get-R3Classes $c $lp $ctx | ForEach-Object { if ($_ -like 'unknown:*') { $_ } else { "gci{$_}" } })
        }
        if ($e.Target -is [System.Management.Automation.Language.ArrayExpressionAst]) {
            $sts = @($e.Target.SubExpression.Statements)
            if ($sts.Count -eq 1 -and $sts[0] -is [System.Management.Automation.Language.PipelineAst] -and $sts[0].PipelineElements[0] -is [System.Management.Automation.Language.CommandAst] -and $sts[0].PipelineElements[0].GetCommandName() -eq 'Get-ChildItem') {
                $rest = @($sts[0].PipelineElements | Select-Object -Skip 1 | ForEach-Object { $_.GetCommandName() })
                if (@($rest | Where-Object { $_ -notin 'Select-Object', 'Where-Object', 'Sort-Object' }).Count) { return @('unknown:a pipeline after Get-ChildItem') }
                $fake = $sts[0].PipelineElements[0]
                $lp = $null; $els = $fake.CommandElements; $bad = $false
                for ($i = 1; $i -lt $els.Count; $i++) { $x = $els[$i]; if ($x -is [System.Management.Automation.Language.CommandParameterAst]) { if ($x.ParameterName -match '^(LiteralPath|Path)$') { $lp = $els[++$i] } elseif ($x.ParameterName -notmatch '^(File|Directory|Force)$') { $bad = $true } } else { if (-not $lp) { $lp = $x } else { $bad = $true } } }
                if ($bad -or -not $lp) { return @("unknown:Get-ChildItem with options this analysis does not follow") }
                return @(Get-R3Classes $c $lp $ctx | ForEach-Object { if ($_ -like 'unknown:*') { $_ } else { "gci{$_}" } })
            }
        }
        return @("unknown:an indexed value ($($e.Extent.Text))")
    }
    if ($e -is [System.Management.Automation.Language.CommandAst]) {
        $nm = $e.GetCommandName(); $els = $e.CommandElements
        if ($nm -eq 'New-VoidTempFolder') { return @('r1-object') }
        if ($nm -and $c.Functions.ContainsKey($nm.ToLowerInvariant()) -and $c.Functions[$nm.ToLowerInvariant()] -and (R3-Canonical $c $nm).Kind -eq 'file') { return @(R3-FunctionReturns $c $c.Functions[$nm.ToLowerInvariant()]) }
        if ($nm -and (R3-Canonical $c $nm).Alias) { return @("unknown:$nm is an alias of $((R3-Canonical $c $nm).Name); what it returns is not traced") }
        if ($nm -eq 'Join-Path') {
            $pa = $null; $ch = $null; $pos = @()
            for ($i = 1; $i -lt $els.Count; $i++) { $x = $els[$i]; if ($x -is [System.Management.Automation.Language.CommandParameterAst]) { if ($x.ParameterName -match '^(Path|ChildPath)$' -and -not $x.Argument -and $i + 1 -lt $els.Count) { if ($x.ParameterName -eq 'Path') { $pa = $els[++$i] } else { $ch = $els[++$i] } } else { return @("unknown:Join-Path with -$($x.ParameterName)") } } else { $pos += $x } }
            if (-not $pa -and $pos.Count) { $pa, $pos = $pos[0], @($pos | Select-Object -Skip 1) }
            if (-not $ch -and $pos.Count) { $ch, $pos = $pos[0], @($pos | Select-Object -Skip 1) }
            if ($pos.Count -or -not $pa -or -not $ch) { return @('unknown:Join-Path with more or fewer than one parent and one child (extra child paths are not followed)') }
            $chParts = R3-StringParts $ch
            if ($null -eq $chParts -or -not (Test-R3SafeName $c $chParts)) { return @("unknown:the child name $($ch.Extent.Text) is not a safe relative name") }
            return @(Get-R3Classes $c $pa $ctx | ForEach-Object { R3-Child $_ })
        }
        if ($nm -eq 'Split-Path') {
            $tgt = $null; for ($i = 1; $i -lt $els.Count; $i++) { $x = $els[$i]; if ($x -is [System.Management.Automation.Language.CommandParameterAst]) { if ($x.ParameterName -eq 'Parent') { continue } elseif ($x.ParameterName -match '^(Path|LiteralPath)$') { $tgt = $els[++$i] } else { return @("unknown:Split-Path -$($x.ParameterName)") } } elseif (-not $tgt) { $tgt = $x } else { return @('unknown:Split-Path with more than one path') } }
            if (-not $tgt) { return @('unknown:Split-Path without a path') }
            return @(Get-R3Classes $c $tgt $ctx | ForEach-Object { R3-Parent $_ })
        }
        return @("unknown:the output of $(if ($nm) { $nm } else { 'a dynamic command' })")
    }
    if ($e -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $e.Static -and $e.Expression.Extent.Text -match '^\[(System\.)?IO\.Path\]$' -and $e.Member.Extent.Text -eq 'GetDirectoryName' -and $e.Arguments.Count -eq 1) {
        return @(Get-R3Classes $c $e.Arguments[0] $ctx | ForEach-Object { R3-Parent $_ })
    }
    return @("unknown:$($e.GetType().Name -replace 'Ast$', '') ($($e.Extent.Text.Substring(0, [math]::Min(60, $e.Extent.Text.Length))))")
}
# `$v = $X` inside `if ($X) { ... }`: $X is not null there
function R3-TruthyGuarded($rhs, $assign) {
    $x = R3-Unwrap $rhs; if ($x -isnot [System.Management.Automation.Language.VariableExpressionAst]) { return $false }
    $p = $assign.Parent
    while ($p) { if ($p -is [System.Management.Automation.Language.IfStatementAst]) { foreach ($cl in $p.Clauses) { if ($cl.Item1.Extent.Text.Trim() -eq $x.Extent.Text -and $assign.Extent.StartOffset -ge $cl.Item2.Extent.StartOffset -and $assign.Extent.EndOffset -le $cl.Item2.Extent.EndOffset) { return $true } } }; if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { break }; $p = $p.Parent }
    return $false
}
# What a function in this file returns, when every top-level statement of its body either assigns, writes nothing
# (anything piped to Out-Null, a [void] cast, Set-Content/Add-Content without -PassThru, a void [IO.File] method, a foreach
# whose statements are all [void] casts) or is `return <expression>`; anything else makes the result unknown
function R3-FunctionReturns($c, $fn) {
    $key = "F:$($fn.Name)"; if ($c.VMemo.ContainsKey($key)) { return @($c.VMemo[$key]) }; if ($c.Stack.Contains($key)) { return @("unknown:$($fn.Name) calls itself") }
    [void]$c.Stack.Add($key)
    try {
        $b = $fn.Body; if ($b.BeginBlock -or $b.ProcessBlock -or -not $b.EndBlock) { return @("unknown:$($fn.Name) has begin/process blocks") }
        $res = @()
        foreach ($st in $b.EndBlock.Statements) {
            if ($st -is [System.Management.Automation.Language.AssignmentStatementAst]) { continue }
            if ($st -is [System.Management.Automation.Language.ReturnStatementAst]) { $x = if ($st.Pipeline) { R3-StatementExpr $st.Pipeline } else { $null }; if ($null -eq $x) { $res += "unknown:$($fn.Name) returns something this analysis does not follow" } else { $res += @(Get-R3Classes $c $x $st) }; continue }
            if ($st -is [System.Management.Automation.Language.PipelineAst] -and $st.PipelineElements.Count -ge 2 -and $st.PipelineElements[-1] -is [System.Management.Automation.Language.CommandAst] -and $st.PipelineElements[-1].GetCommandName() -eq 'Out-Null') { continue }
            if ($st -is [System.Management.Automation.Language.PipelineAst] -and $st.PipelineElements.Count -eq 1 -and $st.PipelineElements[0] -is [System.Management.Automation.Language.CommandAst] -and $st.PipelineElements[0].GetCommandName() -in 'Set-Content', 'Add-Content' -and $st.PipelineElements[0].Extent.Text -notmatch '-PassThru') { continue }
            if ($st -is [System.Management.Automation.Language.PipelineAst] -and $st.PipelineElements.Count -eq 1 -and $st.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst] -and $st.PipelineElements[0].Expression -is [System.Management.Automation.Language.ConvertExpressionAst] -and $st.PipelineElements[0].Expression.Type.TypeName.Name -eq 'void') { continue }
            if ($st -is [System.Management.Automation.Language.PipelineAst] -and $st.PipelineElements.Count -eq 1 -and $st.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst] -and $st.PipelineElements[0].Expression -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $st.PipelineElements[0].Expression.Static -and $st.PipelineElements[0].Expression.Expression.Extent.Text -match '^\[(System\.)?IO\.File\]$' -and $st.PipelineElements[0].Expression.Member.Extent.Text -in 'WriteAllText', 'WriteAllBytes', 'WriteAllLines', 'AppendAllText', 'SetUnixFileMode', 'SetAttributes', 'Move', 'Copy', 'Delete') { continue }    # void methods
            if ($st -is [System.Management.Automation.Language.ForEachStatementAst] -and -not @($st.Body.FindAll({ param($q) $q -is [System.Management.Automation.Language.PipelineAst] -and $q.Parent -is [System.Management.Automation.Language.StatementBlockAst] -and -not ($q.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst] -and $q.PipelineElements[0].Expression -is [System.Management.Automation.Language.ConvertExpressionAst] -and $q.PipelineElements[0].Expression.Type.TypeName.Name -eq 'void') }, $true)).Count) { continue }
            $res += "unknown:$($fn.Name) may output something besides its return value ($($st.Extent.Text.Substring(0, [math]::Min(50, $st.Extent.Text.Length))))"
        }
        if (-not $res.Count) { $res = @("unknown:$($fn.Name) returns nothing this analysis can see") }
        $res = @($res | Select-Object -Unique); $c.VMemo[$key] = $res; return $res
    } finally { [void]$c.Stack.Remove($key) }
}
# The command a name runs, before matching, in PowerShell's own order (an alias runs before a function of the same name,
# a function before a cmdlet): a module-qualified name (Module\Name) loses its module and is not looked up as an alias
# (PowerShell does not resolve aliases through a module name); an alias this file defines is not followed; a session
# alias is resolved to the command it stands for, even when this file also defines a function of that name (the function
# is then never run by that name); otherwise a function this file defines. Kind: file (a function defined in this file),
# alias-file (an alias this file defines, not followed), or name (anything else, looked up by its resolved name)
function R3-Canonical($c, [string]$nm) {
    if ($nm -match '\\') { return @{ Name = ($nm -replace '^.*\\', ''); Kind = 'name'; Qualified = $true } }
    if ($c.FileAliases -contains $nm.ToLowerInvariant() -or $c.FileAliases -contains '*') { return @{ Name = $nm; Kind = 'alias-file'; Qualified = $false } }
    $g = Get-Command -Name $nm -CommandType Alias -ErrorAction Ignore | Select-Object -First 1
    # Definition, not ResolvedCommandName: the latter stays empty until the alias's module has been loaded in this session
    if ($g -and $g.Definition) { $tgt = [string]$g.Definition; if ($tgt -match '\\') { $tgt = $tgt -replace '^.*\\', '' }; return @{ Name = $tgt; Kind = 'name'; Qualified = $false; Alias = $nm } }
    if ($c.Functions.ContainsKey($nm.ToLowerInvariant())) { return @{ Name = $nm; Kind = 'file'; Qualified = $false } }
    return @{ Name = $nm; Kind = 'name'; Qualified = $false }
}
# A bare tool name (mkfifo, chown, ...) is analyzed as the coreutils program only if it runs that program: not a function
# or alias of this file, not a PowerShell alias, function or cmdlet, and found as an application
function Test-R3BareTool($c, [string]$nm) {
    if ($c.FileAliases -contains $nm.ToLowerInvariant() -or $c.FileAliases -contains '*' -or $c.Functions.ContainsKey($nm.ToLowerInvariant())) { return "$nm is defined in this file as a function or alias" }
    $g = Get-Command -Name $nm -ErrorAction Ignore | Select-Object -First 1
    if (-not $g) { return "$nm is not found as a program" }
    if ($g.CommandType -ne 'Application') { return "$nm runs a PowerShell $($g.CommandType), not the program" }
    return $null
}
$script:R3ShortTypes = '^\[(File|Directory|FileInfo|DirectoryInfo|FileSystemInfo|FileStream|StreamWriter|Path)\]$'
# New-Object: every call is a creation site. The type must be a constant full name beginning with System. (a name relative
# to System, such as IO.MemoryStream, resolves first to a type of that name that loaded code defines, which can do anything
# when constructed; checked in scratch on PowerShell 7.4). Then:
#   - System.IO.FileStream / System.IO.StreamWriter: the path (first constructor argument) is analyzed like any target
#   - a type below whose constructors create, write and change nothing: accepted (generic type arguments only name types;
#     constructing the collection constructs none of them)
#   - a type this file compiles with Add-Type: accepted only while its C# declaration is exactly the reviewed text (hash)
#   - anything else, a type given by an expression or variable, -ComObject, splatting or an unknown parameter: REFUSED
$script:R3NewObjectSpec = @{ Val = @('TypeName', 'ArgumentList', 'Property', 'ComObject'); Sw = @('Strict'); Pos = @('TypeName', 'ArgumentList') }
$script:R3NewObjectQuiet = @(
    '^System\.Collections\.Generic\.(List|Dictionary|HashSet|Queue)(`\d)?\[(?:[A-Za-z0-9_.+, ]|\[(?:[A-Za-z0-9_.+, ]|\[[A-Za-z0-9_.+, ]*\])*\])+\]$'   # type arguments may nest two levels inside the outer list; List`1[...] form too
    '^System\.Collections\.(Hashtable|Specialized\.OrderedDictionary)$'
    '^System\.(Random|IO\.MemoryStream|Text\.UTF8Encoding|Diagnostics\.ProcessStartInfo|Security\.Principal\.NTAccount)$'
    '^System\.(InvalidOperationException|UnauthorizedAccessException|IO\.IOException|Management\.Automation\.ErrorRecord)$'
    '^System\.Byte(\[,*\])+$'                                                                    # byte arrays, jagged or multi-dimensional
    '^System\.Management\.Automation\.CommandMetadata$'
    '^Microsoft\.CodeAnalysis\.CSharp\.(CSharpCompilationOptions|CSharpParseOptions)$'
)
# types this file compiles itself: the class declaration (from "class <Name>" to its closing brace) must occur exactly once
# in the constant Add-Type sources of this file, after the declaration <Within> names (its enclosing class or namespace),
# with this SHA-256 (reviewed: Listed has fields only; UserNotFoundException's one constructor passes its message to
# Exception; neither has a field initializer or a static constructor)
$script:R3NewObjectFileTypes = @{
    'HarnessHash+Listed'                                  = @{ Class = 'Listed'; Within = 'class\s+HarnessHash'; Sha = '62ee5b325b19fb563803a0cb1351424e8b158122ffd421d2c23a350962ba9e04' }
    'Microsoft.PowerShell.Commands.UserNotFoundException' = @{ Class = 'UserNotFoundException'; Within = 'namespace\s+Microsoft\.PowerShell\.Commands'; Sha = '23f419fe53799a8b920f533f8210456c4c6c9bc3b096a4053531d12e3ee54e1c' }
}
# The C# declaration of a class in this file's constant Add-Type sources, or the reason it cannot be read
function Get-R3ClassText($c, [string]$class, [string]$within) {
    # the constant Add-Type sources of the file, found once per analysis (walking the whole file is slow)
    if ($null -eq $c.AddTypeSrcs) { $c.AddTypeSrcs = @($c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -and (R3-Canonical $c $n.GetCommandName()).Name -eq 'Add-Type' }, $true) | ForEach-Object { $_.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $_.Value -match '\bclass\s' } | ForEach-Object Value }) }
    $srcs = $c.AddTypeSrcs
    $hits = @(foreach ($src in $srcs) { foreach ($m in [regex]::Matches($src, '\bclass\s+' + [regex]::Escape($class) + '\b')) { @{ Src = $src; At = $m.Index } } })
    if ($hits.Count -ne 1) { return @{ Why = "class $class is declared $($hits.Count) times in this file's constant Add-Type sources (exactly one is required)" } }
    $src = $hits[0].Src; $at = $hits[0].At
    if ($within -and $src.Substring(0, $at) -notmatch ('\b' + $within + '\b')) { return @{ Why = "class $class is not declared after $($within -replace '\\s\+', ' ' -replace '\\', '')" } }
    $open = $src.IndexOf('{', $at); if ($open -lt 0) { return @{ Why = "class $class has no body" } }
    $depth = 0; for ($i = $open; $i -lt $src.Length; $i++) { if ($src[$i] -eq '{') { $depth++ } elseif ($src[$i] -eq '}') { $depth--; if ($depth -eq 0) { return @{ Text = $src.Substring($at, $i + 1 - $at) } } } }
    return @{ Why = "class $class is not closed" }
}
# What a New-Object call does: @{ Quiet = $true }, @{ Type; Path = <expression> } or @{ Type; Why }
function Get-R3NewObject($c, $cm) {
    $b = R3-BindCmdlet $cm $script:R3NewObjectSpec
    if ($b.Error) { return @{ Type = '?'; Why = "New-Object with $($b.Error), so this analysis cannot tell what it constructs" } }
    if ($b.Named.ContainsKey('ComObject')) { return @{ Type = '-ComObject'; Why = 'a COM object, whose behaviour this analysis cannot know' } }
    $tn = $b.Named['TypeName']
    if ($null -eq $tn) { return @{ Type = '?'; Why = 'New-Object without a type name' } }
    if ($tn -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { return @{ Type = $tn.Extent.Text; Why = "the type is given by $($tn.Extent.Text), so this analysis cannot tell what it constructs" } }
    $al = $b.Named['ArgumentList']; $first = $null
    if ($null -ne $al) { $u = R3-Unwrap $al; $first = if ($u -is [System.Management.Automation.Language.ArrayLiteralAst]) { $u.Elements[0] } else { $al } }
    return (Get-R3TypePolicy $c $tn.Value.Trim() $first $cm)
}
# ---- r30: static members, constructor calls, conversions and run-time type identity ----
# A type name as written, normalized for the tables below: lower case, a leading "System." removed (PowerShell also finds
# a System. type without it). The run-time check (R3d) then decides which type the name really is.
function R3-NormType([string]$n) { $x = $n.Trim().ToLowerInvariant(); if ($x.StartsWith('system.')) { $x = $x.Substring(7) }; return $x }
# static IO methods that only read or test; the methods in R3StaticMethods (which create, change or remove) are analyzed
# instance members that create, change or remove when called on an object the analysis does not trace
$script:R3MutatingMembers = @('Delete', 'Create', 'CreateSubdirectory', 'MoveTo', 'CreateAsSymbolicLink', 'OpenWrite', 'AppendText', 'CreateText', 'Replace', 'Encrypt', 'Decrypt', 'Open', 'set_IsReadOnly', 'set_Attributes', 'set_UnixFileMode', 'set_CreationTime', 'set_CreationTimeUtc', 'set_LastAccessTime', 'set_LastAccessTimeUtc', 'set_LastWriteTime', 'set_LastWriteTimeUtc')
# Properties whose SETTER changes the file or folder an object names (FileInfo, DirectoryInfo, FileSystemInfo). Assigning one
# is a change: accepted only as (Get-Item <path>).<property> = ..., where <path> is classified like any other target;
# on any other object (a variable from Get-Item, Get-ChildItem or a constructor, a dynamic member name) it is REFUSED.
$script:R3FileSetters = @('IsReadOnly', 'Attributes', 'UnixFileMode', 'CreationTime', 'CreationTimeUtc', 'LastAccessTime', 'LastAccessTimeUtc', 'LastWriteTime', 'LastWriteTimeUtc')
$script:R3IoRead = @{
    'io.file'      = @('Exists', 'GetAttributes', 'ReadAllBytes', 'ReadAllLines', 'ReadAllText')
    'io.directory' = @('Exists', 'GetFileSystemEntries')
    'io.path'      = @('GetDirectoryName', 'GetFileName', 'GetFullPath', 'GetPathRoot', 'GetTempPath', 'Combine', 'GetExtension', 'GetFileNameWithoutExtension', 'Join')   # Join: string concatenation with separators only, like Combine
}
# Types whose static members have been reviewed. Kind: framework (R3d: the name must resolve to Full, from a trusted
# framework assembly), file (a type this file compiles with Add-Type: defined once, not a framework type), cut (a type of the
# code under test, compiled by the guard or from its source: like its functions, its members are not analyzed here).
# Members: the static methods that may be called ([T]::new is decided by the constructor rules); Props: the static
# properties or fields that may be read or set ('*' = any: enums and constants). Any other static member is REFUSED.
$script:R3StaticTypes = @{
    'array'                                            = @{ Full = 'System.Array'; Kind = 'framework'; Members = @('Clear', 'Copy', 'FindIndex', 'IndexOf', 'Sort') }
    'bitconverter'                                     = @{ Full = 'System.BitConverter'; Kind = 'framework'; Members = @('GetBytes', 'ToInt32', 'ToUInt32', 'ToUInt16', 'ToInt64') }
    'char'                                             = @{ Full = 'System.Char'; Kind = 'framework'; Members = @('ConvertFromUtf32') }
    'convert'                                          = @{ Full = 'System.Convert'; Kind = 'framework'; Members = @('ToHexString', 'ToString', 'ToUInt64') }
    'diagnostics.process'                              = @{ Full = 'System.Diagnostics.Process'; Kind = 'framework'; Members = @('Start') }   # child processes: listed by R3b
    'environment'                                      = @{ Full = 'System.Environment'; Kind = 'framework'; Members = @('GetFolderPath'); Props = @('OSVersion', 'ProcessPath') }   # ProcessPath: get-only, the running executable's path
    'guid'                                             = @{ Full = 'System.Guid'; Kind = 'framework'; Members = @('NewGuid') }
    'math'                                             = @{ Full = 'System.Math'; Kind = 'framework'; Members = @('Ceiling', 'Max', 'Min') }
    'object'                                           = @{ Full = 'System.Object'; Kind = 'framework'; Members = @('ReferenceEquals') }
    'regex'                                            = @{ Full = 'System.Text.RegularExpressions.Regex'; Kind = 'framework'; Members = @('Escape', 'Match', 'Matches', 'Replace') }
    'string'                                           = @{ Full = 'System.String'; Kind = 'framework'; Members = @('IsNullOrEmpty', 'IsNullOrWhiteSpace') }
    'scriptblock'                                      = @{ Full = 'System.Management.Automation.ScriptBlock'; Kind = 'framework'; Members = @('Create') }   # running one: R3b
    'security.cryptography.sha256'                     = @{ Full = 'System.Security.Cryptography.SHA256'; Kind = 'framework'; Members = @('HashData') }
    'management.automation.language.parser'            = @{ Full = 'System.Management.Automation.Language.Parser'; Kind = 'framework'; Members = @('ParseFile', 'ParseInput') }
    'management.automation.proxycommand'               = @{ Full = 'System.Management.Automation.ProxyCommand'; Kind = 'framework'; Members = @('Create') }
    'microsoft.codeanalysis.csharp.csharpcompilation'  = @{ Full = 'Microsoft.CodeAnalysis.CSharp.CSharpCompilation'; Kind = 'framework'; Members = @('Create') }
    'microsoft.codeanalysis.csharp.syntaxfactory'      = @{ Full = 'Microsoft.CodeAnalysis.CSharp.SyntaxFactory'; Kind = 'framework'; Members = @('ParseSyntaxTree') }
    'microsoft.codeanalysis.metadatareference'         = @{ Full = 'Microsoft.CodeAnalysis.MetadataReference'; Kind = 'framework'; Members = @('CreateFromFile') }
    'microsoft.codeanalysis.csharp.languageversion'    = @{ Full = 'Microsoft.CodeAnalysis.CSharp.LanguageVersion'; Kind = 'framework'; Props = @('*') }
    'microsoft.codeanalysis.outputkind'                = @{ Full = 'Microsoft.CodeAnalysis.OutputKind'; Kind = 'framework'; Props = @('*') }
    'runtime.interopservices.marshal'                  = @{ Full = 'System.Runtime.InteropServices.Marshal'; Kind = 'framework'; Members = @('OffsetOf', 'SizeOf') }
    'runtime.interopservices.runtimeinformation'       = @{ Full = 'System.Runtime.InteropServices.RuntimeInformation'; Kind = 'framework'; Props = @('OSArchitecture') }
    'appdomain'                                        = @{ Full = 'System.AppDomain'; Kind = 'framework'; Props = @('CurrentDomain') }
    'appcontext'                                       = @{ Full = 'System.AppContext'; Kind = 'framework'; Members = @('GetData') }
    'runtime.loader.assemblyloadcontext'               = @{ Full = 'System.Runtime.Loader.AssemblyLoadContext'; Kind = 'framework'; Members = @('GetLoadContext'); Props = @('All', 'Default') }
    'stringcomparer'                                   = @{ Full = 'System.StringComparer'; Kind = 'framework'; Props = @('Ordinal') }
    'stringcomparison'                                 = @{ Full = 'System.StringComparison'; Kind = 'framework'; Props = @('*') }
    'io.fileattributes'                                = @{ Full = 'System.IO.FileAttributes'; Kind = 'framework'; Props = @('*') }
    'text.encoding'                                    = @{ Full = 'System.Text.Encoding'; Kind = 'framework'; Props = @('UTF8', 'Unicode') }
    'tuple'                                            = @{ Full = 'System.Tuple'; Kind = 'framework'; Members = @('Create') }   # the layout check's immutable record
    'io.file'                                          = @{ Full = 'System.IO.File'; Kind = 'framework'; Io = $true; Members = @(@($script:R3StaticMethods.Keys) + $script:R3IoRead['io.file']) }
    'io.directory'                                     = @{ Full = 'System.IO.Directory'; Kind = 'framework'; Io = $true; Members = @(@($script:R3StaticMethods.Keys) + $script:R3IoRead['io.directory']) }
    'io.path'                                          = @{ Full = 'System.IO.Path'; Kind = 'framework'; Io = $true; Members = @($script:R3IoRead['io.path']); Props = @('PathSeparator') }
    'harnesshash'                                      = @{ Full = 'HarnessHash'; Kind = 'file'; Members = @('Close', 'ListedFrom', 'ListTree', 'LStat', 'LStatAnchored', 'Probe', 'ReadHeld', 'ReadLinkAnchored', 'SameBirth', 'SameEverything', 'SameIdentity', 'Sha256NoFollow'); Props = @('AfterPin', 'LastErrno', 'LastFailedAt') }
    'harnesshash+utf8order'                            = @{ Full = 'HarnessHash+Utf8Order'; Kind = 'file'; Props = @('Instance') }
    'microsoft.powershell.commands.getlocalusercommand' = @{ Full = 'Microsoft.PowerShell.Commands.GetLocalUserCommand'; Kind = 'file'; Props = @('Handler') }
    'voidsafetree'                                     = @{ Full = 'VoidSafeTree'; Kind = 'cut'; Paths = @{ 'Delete' = 0 }; Members = @('Delete', 'EvaluateAcl', 'EvaluateRootAcl', 'ParseDirBuffer', 'ReadDirBatches', 'SidToString', 'UnixEuid'); Props = @('MaxDirBatches', 'UnixNoDeleteReason') }
    'voidsafetreelayoutcheck'                          = @{ Full = 'VoidSafeTreeLayoutCheck'; Kind = 'cut'; Props = @('DirAttr', 'DirFileId', 'DirName', 'DirNameLen') }
}
# Members that construct objects, load code, or find types and members by name at run time (reflection). Every use is
# listed by R3b as an invocation R3 cannot see into (so it must be on the pinned list), as is GetType with an argument.
$script:R3ReflectionNames = @('CreateInstance', 'CreateInstanceFrom', 'CreateInstanceAndUnwrap', 'CreateInstanceFromAndUnwrap', 'GetUninitializedObject', 'GetSafeUninitializedObject', 'InvokeMember', 'GetConstructor', 'GetConstructors', 'DeclaredConstructors', 'TypeInitializer', 'GetMethod', 'GetMethods', 'DeclaredMethods', 'GetMember', 'GetMembers', 'GetProperty', 'GetProperties', 'GetField', 'GetFields', 'ResolveMethod', 'ResolveMember', 'DefineDynamicAssembly', 'DefineType', 'Load', 'LoadFrom', 'LoadFile', 'UnsafeLoadFrom', 'LoadFromAssemblyPath', 'LoadFromAssemblyName', 'LoadFromStream', 'CreateDelegate', 'MakeGenericMethod', 'Invoke', 'InvokeReturnAsIs', 'InvokeWithContext', 'DynamicInvoke', 'Methods', 'PSBase', 'PSAdapted', 'InvokeScript', 'NewScriptBlock', 'ExpandString', 'InvokeCommand', 'AddScript', 'AddCommand', 'BeginInvoke', 'InvokeAsync')
# The type a static member is taken from: a type literal, or a variable whose every value is one and the same type literal
function R3-StaticTypeName($c, $expr) {
    if ($expr -is [System.Management.Automation.Language.TypeExpressionAst]) { return @{ Name = $expr.TypeName.FullName } }
    if ($expr -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $rs = @(Resolve-R3Var $c $expr)
        $names = @($rs | ForEach-Object { $u = if ($_.Kind -eq 'expr') { R3-Unwrap $_.Expr } else { $null }; if ($u -is [System.Management.Automation.Language.TypeExpressionAst]) { $u.TypeName.FullName } else { '?' } } | Select-Object -Unique)
        if ($rs.Count -and $names.Count -eq 1 -and $names[0] -ne '?') { return @{ Name = $names[0] } }
        return @{ Why = "a static member of $($expr.Extent.Text), whose value is not one type written in this file" }
    }
    return @{ Why = "a static member of the computed type $($expr.Extent.Text)" }
}
# Every type the file names where it constructs, converts or uses a type is recorded for R3d (run time)
function Add-R3TypeRef($c, [string]$name, [string]$use, [string]$kind, [string]$expect, $node) { $c.TypeRefs.Add([pscustomobject]@{ Name = $name; Use = $use; Kind = $kind; Expect = $expect; Line = $node.Extent.StartLineNumber; Node = $node }) }
# What a constructor call does, for New-Object and [T]::new: @{ Quiet = $true }, @{ Type; Path = <expression> } or @{ Type; Why }
function Get-R3TypePolicy($c, [string]$t, $firstArg, $node) {
    if ($t -imatch '^System\.IO\.(FileStream|StreamWriter)$') {
        if ($null -eq $firstArg) { return @{ Type = $t; Why = 'no path' } }
        Add-R3TypeRef $c $t 'new' 'framework' $t $node
        return @{ Type = $t; Path = $firstArg }
    }
    foreach ($q in $script:R3NewObjectQuiet) { if ($t -imatch $q) { Add-R3TypeRef $c $t 'new' 'framework' $t $node; return @{ Quiet = $true } } }
    if ($script:R3NewObjectFileTypes.ContainsKey($t)) {
        $ft = $script:R3NewObjectFileTypes[$t]; $ct = Get-R3ClassText $c $ft.Class $ft.Within
        if ($ct.Why) { return @{ Type = $t; Why = $ct.Why } }
        $h = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($ct.Text))).ToLowerInvariant()
        if ($h -ne $ft.Sha) { return @{ Type = $t; Why = "the C# declaration of $t is not the reviewed text (sha256 $h)" } }
        Add-R3TypeRef $c $t 'new' 'filector' $t $node
        return @{ Quiet = $true }
    }
    # FileInfo and DirectoryInfo only describe a path: their one-argument constructor reads, creates, changes and removes
    # nothing (it only validates the string). Accepted ONLY as [System.IO.FileInfo]::new(<one argument>) or
    # [System.IO.DirectoryInfo]::new(<one argument>), the type written exactly so in the call itself: not New-Object, not a
    # short or differently cased name, not a type held in a variable. Their members that create, change or remove stay
    # refused by R3MutatingMembers.
    if ($t -cin 'System.IO.FileInfo', 'System.IO.DirectoryInfo' -and $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Static -and
        $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $node.Member.Value -ceq 'new' -and @($node.Arguments).Count -eq 1 -and
        $node.Expression -is [System.Management.Automation.Language.TypeExpressionAst] -and $node.Expression.Extent.Text -ceq "[$t]") {
        Add-R3TypeRef $c $t 'new' 'framework' $t $node; return @{ Quiet = $true }
    }
    return @{ Type = $t; Why = "the type $t is not one whose constructors this analysis knows to create nothing (only listed types written with their full name are accepted)" }
}

# ---- R3d, run time: which type each recorded name really is in this process ----
# For each name: every way PowerShell could read it must give the same type - as written, after each `using namespace` of
# the file, and with System. explicitly, each looked up both through PowerShell (which caches names it has resolved, so a
# type loaded later may not show) and in a table of every type of every loaded assembly (GetTypes), plus the current
# type accelerator; no other loaded assembly,
# in any load context, may define a type of that full name; its full name must be the one expected (R3-ExpectedNames: the
# analysis's own expectation, a built-in accelerator's type, or the name as written / System. + it), for every kind; and
# the type must be of the kind the analysis assumed:
#   framework  the named type (Full), from an assembly on the runtime's trusted platform list, in the default load context
#   file       a type this file compiles (not a framework assembly; declared once in this file's constant Add-Type sources)
#   filector   as file, and its constructors are exactly the reviewed IL (R3FileTypeIL) with no static constructor
#   cut        a type of the code under test (not a framework assembly), compiled from the guard's own source
#              (Test-R3CutIdentity: compared type by type, member by member and IL by IL with the layout check's copy)
#   convert    a framework type a conversion cannot use to create anything: primitive, enum, delegate, abstract or interface
#              type, or one of R3ConvertTypes (arrays of these too)
#   attribute  a framework attribute from System.Management.Automation
#   value      a framework type passed as a value: convert-safe, a static class, or one of R3ValueTypes
# A name that cannot be resolved here, resolves two ways, is defined twice, or is not of its kind is REFUSED.
$script:R3ConvertTypes = @('System.String', 'System.Decimal', 'System.Object', 'System.Type', 'System.Version', 'System.DateTime', 'System.TimeSpan', 'System.Guid', 'System.Void', 'System.Collections.Hashtable', 'System.Management.Automation.PSObject', 'System.Management.Automation.PSReference', 'System.Management.Automation.ScriptBlock', 'System.Management.Automation.SwitchParameter')
$script:R3ValueTypes = @('System.Security.Principal.SecurityIdentifier', 'System.Reflection.Emit.OpCodes')
$script:R3FileTypeIL = @{
    'HarnessHash+Listed'                                  = @(@{ Params = ''; IL = '02 28 ?? ?? ?? ?? 00 2a'; Calls = 'System.Object::.ctor()' })
    'Microsoft.PowerShell.Commands.UserNotFoundException' = @(@{ Params = 'System.String'; IL = '02 03 28 ?? ?? ?? ?? 00 00 2a'; Calls = 'System.Exception::.ctor(System.String)' })
}
# The type that identifies a written type: the element type of an array, the definition of a generic type
function R3-BaseType($t) { while ($t.IsArray -or $t.IsByRef) { $t = $t.GetElementType() }; if ($t.IsGenericType -and -not $t.IsGenericTypeDefinition) { $t = $t.GetGenericTypeDefinition() }; return $t }
function Test-R3ConvertSafe($t) {
    while ($t.IsArray) { $t = $t.GetElementType() }
    if ($t.IsPrimitive -or $t.IsEnum -or $t.IsAbstract -or $t.IsInterface -or $t.IsSubclassOf([System.Delegate])) { return $true }
    return ($script:R3ConvertTypes -contains $t.FullName)
}
function Test-R3TrustedAssembly($asm, $tpa) {
    if ($asm.IsDynamic -or -not $asm.Location) { return $false }
    if (-not $tpa.Contains($asm.Location)) { return $false }
    return [object]::ReferenceEquals([System.Runtime.Loader.AssemblyLoadContext]::GetLoadContext($asm), [System.Runtime.Loader.AssemblyLoadContext]::Default)
}
# The constructors of a file type, compared with the reviewed IL (call tokens resolved, not compared as numbers)
function Test-R3FileTypeIL($t, $want) {
    $ctors = @($t.GetConstructors([System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static'))
    if (@($ctors | Where-Object { $_.IsStatic }).Count) { return "$($t.FullName) has a static constructor" }
    if ($ctors.Count -ne $want.Count) { return "$($t.FullName) has $($ctors.Count) constructors, $($want.Count) reviewed" }
    foreach ($k in $ctors) {
        $ps = @($k.GetParameters() | ForEach-Object { $_.ParameterType.FullName }) -join ','
        $w = @($want | Where-Object { $_.Params -eq $ps }); if ($w.Count -ne 1) { return "$($t.FullName) has an unreviewed constructor ($ps)" }
        $il = $k.GetMethodBody().GetILAsByteArray(); $hex = @(); $calls = @()
        for ($i = 0; $i -lt $il.Length; $i++) {
            if ($il[$i] -eq 0x28 -and $i + 4 -lt $il.Length) { $mb = $t.Module.ResolveMethod([BitConverter]::ToInt32($il, $i + 1)); $calls += "$($mb.DeclaringType.FullName)::$($mb.Name)($(@($mb.GetParameters() | ForEach-Object { $_.ParameterType.FullName }) -join ','))"; $hex += '28', '??', '??', '??', '??'; $i += 4 }
            else { $hex += $il[$i].ToString('x2') }
        }
        if (($hex -join ' ') -ne $w[0].IL -or ($calls -join '; ') -ne $w[0].Calls) { return "the constructor $($t.FullName)($ps) is not the reviewed IL ($($hex -join ' '); calls $($calls -join '; '))" }
    }
    return $null
}
# ---- R3d: identity of the code under test's types ----
# A `cut` type must be the one compiled from the guard's own C#, and that C# must be the reviewed text:
#   1. The guard's source ($script:VoidNativeSource) must be exactly the reviewed text: its SHA-256 must be R3GuardSourceSha.
#      This fingerprint is written here, apart from the guard file, so any change to the guard's C# is REFUSED until the new
#      text is reviewed and its fingerprint written here.
#   2. The reference is the layout check's copy: this file compiles that source under renamed types (VoidSafeTreeLayoutCheck,
#      VoidTokenOwnerLayoutCheck) and keeps, in the CONSTANT script variable R3LayoutRef (it cannot be reassigned or removed),
#      an immutable record (System.Tuple): the assembly, the names of the types Add-Type returned, and the SHA-256 of the
#      exact text compiled and of the guard source it was made from. Get-R3LayoutRef checks that record: a constant variable
#      holding a Tuple of those four; both fingerprints the reviewed ones, and the guard source still the reviewed text; the
#      declared types exactly R3LayoutDeclared (any other type of the assembly compiler-generated); each declared type defined
#      once in the process, in that assembly; an in-memory assembly in the default load context.
#   3. VoidSafeTree and VoidTokenOwner: their assembly must hold the same types as the reference (names mapped back), each of
#      the same shape (R3-TypeShape): base type, interfaces, generic parameters and constraints, layout, custom attributes with
#      every constructor and named argument, fields (type, modifiers, constant values), properties, events, and methods and
#      constructors with their parameter and return metadata, locals, exception clauses and IL (every operand decoded; tokens
#      shown as the members, types, strings and signatures they name).
# No reference, a type of another name, or any difference: REFUSED.
$script:R3GuardSourceSha = '1e99824837657384bb364a879c0dcedff3b816c505b915b03e2149edc0f316be'    # $script:VoidNativeSource of IsolationGuard.ps1, reviewed
$script:R3LayoutSourceSha = 'a0345b0d6c11f6fc1368df2970141444ff9d7152e94bff9570b3cbd8e67221f5'   # the same text with the two type renames
$script:R3LayoutDeclared = @('VoidSafeTreeLayoutCheck', 'VoidSafeTreeLayoutCheck+BasicInfo', 'VoidSafeTreeLayoutCheck+FolderCheck', 'VoidSafeTreeLayoutCheck+IdBothDirInfo', 'VoidSafeTreeLayoutCheck+Info', 'VoidSafeTreeLayoutCheck+IoStatusBlock', 'VoidSafeTreeLayoutCheck+ObjectAttributes', 'VoidSafeTreeLayoutCheck+St', 'VoidSafeTreeLayoutCheck+UnicodeString', 'VoidTokenOwnerLayoutCheck')
$script:R3CutMap = { param($s) $s -creplace '\bVoidSafeTreeLayoutCheck\b', 'VoidSafeTree' -creplace '\bVoidTokenOwnerLayoutCheck\b', 'VoidTokenOwner' }
function R3-SortedText($names) { return (@($names | Sort-Object -CaseSensitive) -join '|') }
# The C# compiler PowerShell 7.3.12 uses (Roslyn 4.4 on .NET 7) adds exactly two types of its own to EVERY assembly it builds
# from the guard's source: Microsoft.CodeAnalysis.EmbeddedAttribute and System.Runtime.CompilerServices.RefSafetyRulesAttribute
# (.NET 7 has no RefSafetyRulesAttribute, so the compiler embeds one; PowerShell 7.4.6 on .NET 8 adds none). They are
# accepted ONLY on PowerShell 7.3.12, only both together, each exactly once, and only with the exact shape that compiler
# emits: internal, sealed, derived from System.Attribute, these custom attributes and no others, no methods, properties,
# events, nested types, interfaces or generic parameters, these fields and this one constructor, whose IL is exactly the
# compiler's (any token aside, and each token must name System.Attribute's constructor or the type's own Version field).
# Everything else the assembly declares must still be exactly the reviewed set. Returns @{ Rest = the other names } or @{ Why }.
$script:R3KnownCompilerTypes = [ordered]@{
    'Microsoft.CodeAnalysis.EmbeddedAttribute'                 = @{ Attrs = 'Microsoft.CodeAnalysis.EmbeddedAttribute()|System.Runtime.CompilerServices.CompilerGeneratedAttribute()'; Fields = ''; Ctor = ''; IL = '0228........002A'; FieldTok = -1 }
    'System.Runtime.CompilerServices.RefSafetyRulesAttribute' = @{ Attrs = 'Microsoft.CodeAnalysis.EmbeddedAttribute()|System.AttributeUsageAttribute(2){AllowMultiple=False,Inherited=False}|System.Runtime.CompilerServices.CompilerGeneratedAttribute()'; Fields = 'System.Int32 Version Public, InitOnly'; Ctor = 'System.Int32'; IL = '0228........0002037D........2A'; FieldTok = 10 }
}
function Test-R3CompilerTypeShape([string]$n, $t) {    # $t: the System.Type to check (untyped: the launcher allows no [type] constraint)
    $all = [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
    $k = $script:R3KnownCompilerTypes[$n]
    if (-not $k -or $null -eq $t -or $t.FullName -cne $n) { return "$n is not one of the known compiler types" }
    if ($t.IsPublic -or $t.IsNested -or -not $t.IsSealed -or -not $t.IsClass -or $t.IsGenericTypeDefinition -or $t.BaseType -ne [System.Attribute] -or @($t.GetInterfaces()).Count -or
        @($t.GetMethods($all)).Count -or @($t.GetProperties($all)).Count -or @($t.GetEvents($all)).Count -or @($t.GetNestedTypes($all)).Count) { return ("$n does not have the shape the compiler emits (visibility, base type, members)" ) }
    $at = R3-SortedText @($t.CustomAttributes | ForEach-Object { "$($_.AttributeType.FullName)(" + (@($_.ConstructorArguments | ForEach-Object { [string]$_.Value }) -join ',') + ')' + $(if (@($_.NamedArguments).Count) { '{' + ((@($_.NamedArguments | ForEach-Object { "$($_.MemberName)=$($_.TypedValue.Value)" })) -join ',') + '}' }) })
    if ($at -cne $k.Attrs) { return ("$n has the custom attributes [$at], expected [$($k.Attrs)]" ) }
    $fs = (@($t.GetFields($all) | ForEach-Object { "$($_.FieldType.FullName) $($_.Name) $($_.Attributes)" })) -join '|'
    if ($fs -cne $k.Fields) { return ("$n has the fields [$fs], expected [$($k.Fields)]" ) }
    $cs = @($t.GetConstructors($all))
    if ($cs.Count -ne 1 -or $cs[0].IsStatic -or -not $cs[0].IsPublic -or ((@($cs[0].GetParameters() | ForEach-Object { $_.ParameterType.FullName })) -join ',') -cne $k.Ctor) { return ("$n does not have exactly the one constructor the compiler emits" ) }
    $b = $cs[0].GetMethodBody(); $il = $b.GetILAsByteArray(); $hex = [Convert]::ToHexString($il)
    if ($hex -cnotmatch "^$($k.IL)$" -or $b.LocalVariables.Count -or $b.ExceptionHandlingClauses.Count) { return ("the constructor of $n is not the compiler's IL ($hex)" ) }
    try {
        $m1 = $t.Module.ResolveMethod([BitConverter]::ToInt32($il, 2))
        if (-not ($m1 -is [System.Reflection.ConstructorInfo] -and $m1.DeclaringType -eq [System.Attribute] -and @($m1.GetParameters()).Count -eq 0)) { return ("the constructor of $n does not call System.Attribute's constructor" ) }
        if ($k.FieldTok -ge 0) { $f1 = $t.Module.ResolveField([BitConverter]::ToInt32($il, $k.FieldTok)); if (-not ($f1.DeclaringType -eq $t -and $f1.Name -ceq 'Version')) { return ("the constructor of $n does not set its own Version field" ) } }
    } catch { return ("the constructor of $n names something that could not be resolved ($($_.Exception.GetType().Name))" ) }
    return $null
}
function Test-R3CompilerTypes([string[]]$Declared, $Asm, [version]$PsVersion) {    # $Asm: the reference assembly
    $names = @($script:R3KnownCompilerTypes.Keys)
    $hits = @($Declared | Where-Object { $names -ccontains $_ })
    $rest = @($Declared | Where-Object { $names -cnotcontains $_ })
    if ($hits.Count -eq 0) { return @{ Rest = $rest } }
    if ($PsVersion -ne [version]'7.3.12') { return @{ Why = "the assembly declares the compiler type(s) [$(R3-SortedText $hits)], which are accepted only on PowerShell 7.3.12 (this is $PsVersion)" } }
    if ((R3-SortedText $hits) -cne (R3-SortedText $names)) { return @{ Why = "the assembly declares the compiler types [$(R3-SortedText $hits)]; accepted only as exactly [$(R3-SortedText $names)], each once" } }
    $all = [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
    foreach ($n in $names) {
        $k = $script:R3KnownCompilerTypes[$n]
        $ts = @($Asm.GetTypes() | Where-Object { $_.FullName -ceq $n })
        if ($ts.Count -ne 1) { return @{ Why = "$n is declared $($ts.Count) times in the assembly" } }
        $why = Test-R3CompilerTypeShape $n $ts[0]; if ($why) { return @{ Why = $why } }
    }
    return @{ Rest = $rest }
}
# $null when the assembly declares exactly the reviewed set $Want (plus, on PowerShell 7.3.12 only, the two known compiler
# types, checked as above); otherwise why not.
function Test-R3DeclaredSet([string[]]$Declared, $Asm, [version]$PsVersion, [string]$Want) {
    $kc = Test-R3CompilerTypes @($Declared) $Asm $PsVersion
    if ($kc.Why) { return "the reference assembly: $($kc.Why)" }
    if ((R3-SortedText $kc.Rest) -cne $Want) { return "the reference assembly declares the types [$(R3-SortedText $Declared)], expected exactly [$Want]$(if (@($kc.Rest).Count -ne @($Declared).Count) { ' (plus, on PowerShell 7.3.12 only, the two known compiler types)' })" }
    return $null
}
# The layout check's record, checked; @{ Asm = the reference assembly } or @{ Why = why it cannot be used }
function Get-R3LayoutRef {
    $v = Get-Variable -Name R3LayoutRef -Scope Script -ErrorAction Ignore
    if ($null -eq $v) { return @{ Why = "the reference compiled from the guard's source (the constant `$script:R3LayoutRef the layout check keeps) is not available" } }
    if ($v.GetType().FullName -cne 'System.Management.Automation.PSVariable' -or @("$($v.Options)" -split ',\s*') -notcontains 'Constant') { return @{ Why = "`$script:R3LayoutRef is not a constant variable (options: $($v.Options)), so the reference could have been replaced" } }
    $r = $v.Value
    if ($null -eq $r -or -not $r.GetType().IsGenericType -or $r.GetType().GetGenericTypeDefinition().FullName -cne 'System.Tuple`4' -or $r.Item1 -isnot [System.Reflection.Assembly] -or $r.Item2 -isnot [string] -or $r.Item3 -isnot [string] -or $r.Item4 -isnot [string]) { return @{ Why = "`$script:R3LayoutRef is not the record the layout check keeps (a Tuple of the assembly, the type names and two fingerprints)" } }
    if ($r.Item4 -cne $script:R3GuardSourceSha) { return @{ Why = "the reference was compiled from a guard source that is not the reviewed text (sha256 $($r.Item4); reviewed $script:R3GuardSourceSha)" } }
    $now = R3-Sha256Text ([string]$script:VoidNativeSource)
    if ($now -cne $script:R3GuardSourceSha) { return @{ Why = "the guard's source (`$script:VoidNativeSource) is not the reviewed text (sha256 $now; reviewed $script:R3GuardSourceSha)" } }
    if ($r.Item3 -cne $script:R3LayoutSourceSha) { return @{ Why = "the text the layout check compiled is not the reviewed source with the two renames (sha256 $($r.Item3); reviewed $script:R3LayoutSourceSha)" } }
    $asm = $r.Item1
    if ($asm.IsDynamic -or $asm.Location -or -not [object]::ReferenceEquals([System.Runtime.Loader.AssemblyLoadContext]::GetLoadContext($asm), [System.Runtime.Loader.AssemblyLoadContext]::Default)) { return @{ Why = "the reference assembly is not an in-memory assembly in the default load context (dynamic: $($asm.IsDynamic), location '$($asm.Location)')" } }
    $want = R3-SortedText $script:R3LayoutDeclared
    if ($r.Item2 -cne $want) { return @{ Why = "the layout check's Add-Type returned the types [$($r.Item2)], expected [$want]" } }
    $decl = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($t in $asm.GetTypes()) {
            $cg = $t.FullName.Contains('<') -and @($t.CustomAttributes | Where-Object { $_.AttributeType.FullName -ceq 'System.Runtime.CompilerServices.CompilerGeneratedAttribute' }).Count
            if (-not $cg) { $decl.Add($t.FullName) }
        }
    } catch { return @{ Why = "the types of the reference assembly could not all be listed ($($_.Exception.GetType().Name))" } }
    $dw = Test-R3DeclaredSet @($decl) $asm $PSVersionTable.PSVersion $want
    if ($dw) { return @{ Why = $dw } }
    $idx = Get-R3TypeIndex (Get-R3LoadedAssemblies)
    if ($idx.Fails.Count) { return @{ Why = "a second definition of a reference type could be missed: $($idx.Fails[0])" } }
    foreach ($n in $script:R3LayoutDeclared) {
        $l = $idx.Index[$n]
        if ($null -eq $l -or $l.Count -ne 1 -or -not [object]::ReferenceEquals($l[0].Assembly, $asm)) { return @{ Why = "the reference type $n is defined $(if ($l) { $l.Count } else { 0 }) time(s) in this process$(if ($l -and $l.Count -eq 1) { ', not in the recorded assembly' })" } }
    }
    return @{ Asm = $asm }
}
function Get-R3OpCodes {
    if ($script:R3OpCodes) { return $script:R3OpCodes }
    $one = @{}; $two = @{}
    foreach ($f in [System.Reflection.Emit.OpCodes].GetFields([System.Reflection.BindingFlags]'Public,Static')) { $op = $f.GetValue($null); $v = ([int]$op.Value) -band 0xFFFF; if ($op.Size -eq 1) { $one[$v -band 0xFF] = $op } else { $two[$v -band 0xFF] = $op } }
    $script:R3OpCodes = @{ One = $one; Two = $two }; return $script:R3OpCodes
}
function R3-TypeText($t) { if ($null -eq $t) { return '-' }; if ($t.FullName) { return $t.FullName }; return $t.ToString() }
function R3-MemberText($m) {
    if ($null -eq $m) { return '-' }
    if ($m -is [System.Type]) { return "type $(R3-TypeText $m)" }
    if ($m -is [System.Reflection.FieldInfo]) { return "field $(R3-TypeText $m.DeclaringType)::$($m.Name):$(R3-TypeText $m.FieldType)" }
    if ($m -is [System.Reflection.MethodBase]) { return "method $(R3-TypeText $m.DeclaringType)::$($m.Name)($(@($m.GetParameters() | ForEach-Object { R3-TypeText $_.ParameterType }) -join ','))$(if ($m -is [System.Reflection.MethodInfo]) { ':' + (R3-TypeText $m.ReturnType) })" }
    return "member $m"
}
# A signature blob (ECMA-335 II.23.2) decoded: calling convention, generic arity, return and parameter types, with every type
# token shown as the type it names. A blob this cannot read is marked "undecoded" and its first 64 bytes shown. Refused as malformed:
# a method header with the reserved bit 0x80, explicitthis without hasthis, or a generic flag with no parameters; a generic flag
# on a stand-alone (calli) signature (a function-pointer type inside it may carry one: its grammar is MethodDefSig); a type marked
# valuetype (0x11) that resolves to a reference type, or class (0x12) that resolves to a value type, wherever it occurs; a generic
# instantiation whose kind is not 0x11/0x12 or does not match the resolved type (0x11 a value type, 0x12 a reference type),
# that has no type arguments, or whose argument count is not the arity the resolved type declares (a non-generic type:
# arity 0); an array whose rank is not 1-32 or that has more sizes or lower bounds than rank; a TypeSpec token in any type
# position (CLASS, VALUETYPE, GENERICINST, custom modifier); a parameter or type-argument count larger than the bytes left
# (each parameter, return type and type argument takes at least one byte), refused before any of them is read; and, where
# the enclosing method is known (a calli signature), a type parameter !n or method type parameter !!n beyond the parameters
# in scope. A bare !n or !!n claims no kind, so it needs no resolved type and is not kind-checked.
function R3-SigByte($st) { if ($st.I -ge $st.B.Length) { throw 'the signature ends early' }; $v = [int]$st.B[$st.I]; $st.I++; return $v }
function R3-SigUInt($st) {
    $b0 = R3-SigByte $st
    if (($b0 -band 0x80) -eq 0) { return $b0 }
    if (($b0 -band 0xC0) -eq 0x80) { $v = (($b0 -band 0x3F) -shl 8) -bor (R3-SigByte $st); if ($v -lt 0x80) { throw "a non-canonical compressed integer ($v in 2 bytes)" }; return $v }
    if (($b0 -band 0xE0) -eq 0xC0) { $v = $b0 -band 0x1F; for ($k = 0; $k -lt 3; $k++) { $v = ($v -shl 8) -bor (R3-SigByte $st) }; if ($v -lt 0x4000) { throw "a non-canonical compressed integer ($v in 4 bytes)" }; return $v }
    throw "a bad compressed integer (0x$($b0.ToString('x2')))"
}
# A signed compressed integer (array lower bounds): the value, rotated so its sign is the lowest bit, in 7, 14 or 29 bits.
# Both decoders accept only the shortest (canonical) form; a longer form, a bad prefix or a cut-off value throws.
function R3-SigInt($st) {
    $b0 = R3-SigByte $st
    if (($b0 -band 0x80) -eq 0) { $v = $b0; $bits = 7 }
    elseif (($b0 -band 0xC0) -eq 0x80) { $v = (($b0 -band 0x3F) -shl 8) -bor (R3-SigByte $st); $bits = 14 }
    elseif (($b0 -band 0xE0) -eq 0xC0) { $v = $b0 -band 0x1F; for ($k = 0; $k -lt 3; $k++) { $v = ($v -shl 8) -bor (R3-SigByte $st) }; $bits = 29 }
    else { throw "a bad compressed integer (0x$($b0.ToString('x2')))" }
    $r = if ($v -band 1) { ($v -shr 1) - (1 -shl ($bits - 1)) } else { $v -shr 1 }
    if (($bits -eq 14 -and $r -ge -64 -and $r -le 63) -or ($bits -eq 29 -and $r -ge -8192 -and $r -le 8191)) { throw "a non-canonical signed compressed integer ($r in $(if ($bits -eq 14) { 2 } else { 4 }) bytes)" }
    return $r
}
function R3-SigTokenType($st) { $v = R3-SigUInt $st; $tab = @(0x02, 0x01, 0x1B, -1)[$v -band 3]; if ($tab -lt 0) { throw 'a bad TypeDefOrRef tag' }; if ($tab -eq 0x1B) { throw 'a TypeSpec token in a signature type position (only a TypeDef or TypeRef: a TypeSpec can name a generic parameter, whose kind cannot be established)' }; return $st.Mod.ResolveType((($tab -shl 24) -bor ($v -shr 2)), $st.Ta, $st.Ma) }
function R3-SigToken($st) { return R3-TypeText (R3-SigTokenType $st) }
function R3-SigType($st) {
    $e = R3-SigByte $st
    switch ($e) {
        0x01 { return 'void' } 0x02 { return 'bool' } 0x03 { return 'char' } 0x04 { return 'int8' } 0x05 { return 'uint8' } 0x06 { return 'int16' }
        0x07 { return 'uint16' } 0x08 { return 'int32' } 0x09 { return 'uint32' } 0x0A { return 'int64' } 0x0B { return 'uint64' } 0x0C { return 'float32' }
        0x0D { return 'float64' } 0x0E { return 'string' } 0x16 { return 'typedref' } 0x18 { return 'native int' } 0x19 { return 'native uint' } 0x1C { return 'object' }
        0x0F { return (R3-SigType $st) + '*' } 0x10 { return (R3-SigType $st) + '&' } 0x1D { return (R3-SigType $st) + '[]' }
        0x45 { return 'pinned ' + (R3-SigType $st) } 0x41 { return '... ' + (R3-SigType $st) }
        0x11 { $vt = R3-SigTokenType $st; if (-not $vt.IsValueType) { throw "a type marked valuetype (0x11) that is a reference type: $(R3-TypeText $vt)" }; return 'valuetype ' + (R3-TypeText $vt) }
        0x12 { $vt = R3-SigTokenType $st; if ($vt.IsValueType) { throw "a type marked class (0x12) that is a value type: $(R3-TypeText $vt)" }; return 'class ' + (R3-TypeText $vt) }
        0x13 { $gi = R3-SigUInt $st; if ($st.Ctx) { $gc = if ($null -eq $st.Ta) { 0 } else { @($st.Ta).Count }; if ($gi -ge $gc) { throw "the type parameter !$gi, where the enclosing type has $gc" } }; return "!$gi" }
        0x1E { $gi = R3-SigUInt $st; if ($st.Ctx) { $gc = if ($null -eq $st.Ma) { 0 } else { @($st.Ma).Count }; if ($gi -ge $gc) { throw "the method type parameter !!$gi, where the enclosing method has $gc" } }; return "!!$gi" }
        0x1F { $md = R3-SigToken $st; return (R3-SigType $st) + " modreq($md)" } 0x20 { $md = R3-SigToken $st; return (R3-SigType $st) + " modopt($md)" }
        0x1B { return 'method ' + (R3-SigMethod $st) }
        0x15 {
            $k = R3-SigByte $st; if ($k -ne 0x11 -and $k -ne 0x12) { throw "a generic instantiation of kind 0x$($k.ToString('x2')) (only 0x11 valuetype or 0x12 class)" }
            $gt = R3-SigTokenType $st; $g = R3-TypeText $gt
            if ($k -eq 0x11 -and -not $gt.IsValueType) { throw "a generic instantiation marked valuetype (0x11) of $g, which is a reference type" }
            if ($k -eq 0x12 -and $gt.IsValueType) { throw "a generic instantiation marked class (0x12) of $g, which is a value type" }
            $n = R3-SigUInt $st
            if ($n -lt 1) { throw "a generic instantiation of $g with no type arguments" }
            $left = $st.B.Length - $st.I; if ($n -gt $left) { throw "a generic instantiation of $g declaring $n type argument(s), with $left byte(s) left (each takes at least one)" }
            $ar = if ($gt.IsGenericTypeDefinition) { @($gt.GetGenericArguments()).Count } else { 0 }
            if ($ar -ne $n) { throw "a generic instantiation of $g with $n type argument(s); the type declares $ar" }
            return "$(if ($k -eq 0x11) { 'valuetype' } else { 'class' }) $g<$(@(for ($q = 0; $q -lt $n; $q++) { R3-SigType $st }) -join ',')>" }
        0x14 { $el = R3-SigType $st; $rank = R3-SigUInt $st; if ($rank -lt 1 -or $rank -gt 32) { throw "an array of rank $rank (1 to 32)" }; $nsz = R3-SigUInt $st; if ($nsz -gt $rank) { throw "an array of rank $rank with $nsz sizes" }; $sz = @(for ($q = 0; $q -lt $nsz; $q++) { R3-SigUInt $st }); $nlo = R3-SigUInt $st; if ($nlo -gt $rank) { throw "an array of rank $rank with $nlo lower bounds" }; $lo = @(for ($q = 0; $q -lt $nlo; $q++) { R3-SigInt $st }); return "$el[rank $rank sizes $($sz -join ',') lower $($lo -join ',')]" }
        default { throw "an unknown element type (0x$($e.ToString('x2')))" }
    }
}
function R3-SigMethod($st, [switch]$StandAlone) {
    $h = R3-SigByte $st
    $cc = @{ 0 = 'default'; 1 = 'cdecl'; 2 = 'stdcall'; 3 = 'thiscall'; 4 = 'fastcall'; 5 = 'vararg'; 9 = 'unmanaged' }[$h -band 0x0F]
    if (-not $cc) { throw "not a method signature (0x$($h.ToString('x2')))" }
    if ($h -band 0x80) { throw "a method signature with the reserved header bit 0x80 set (0x$($h.ToString('x2')))" }
    if (($h -band 0x40) -and -not ($h -band 0x20)) { throw "a method signature with explicitthis but not hasthis (0x$($h.ToString('x2')))" }
    if ($StandAlone -and ($h -band 0x10)) { throw "a stand-alone (calli) signature with the GENERIC flag 0x10 (ECMA-335 II.23.2.3: only HASTHIS, EXPLICITTHIS and a calling convention)" }
    $fl = @(); if ($h -band 0x20) { $fl += 'hasthis' }; if ($h -band 0x40) { $fl += 'explicitthis' }
    $gen = if ($h -band 0x10) { R3-SigUInt $st } else { 0 }
    if (($h -band 0x10) -and $gen -lt 1) { throw 'a generic method signature with no generic parameters' }
    $n = R3-SigUInt $st
    $left = $st.B.Length - $st.I; if ($n + 1 -gt $left) { throw "a method signature declaring $n parameter(s), with $left byte(s) left for the return type and parameters (each takes at least one)" }
    $ret = R3-SigType $st
    $ps = @(for ($k = 0; $k -lt $n; $k++) { R3-SigType $st })
    return "$cc$(if ($fl.Count) { ' ' + ($fl -join ' ') })$(if ($gen) { " generic($gen)" }) $ret($($ps -join ','))"
}
function Get-R3SigText($mod, [int]$token, $ta, $ma) {
    $blob = $mod.ResolveSignature($token)
    $st = @{ B = $blob; I = 0; Mod = $mod; Ta = $ta; Ma = $ma; Ctx = $true }   # Ctx: the enclosing method's generic parameters are known
    try { $txt = R3-SigMethod $st -StandAlone; if ($st.I -ne $blob.Length) { throw "$($blob.Length - $st.I) bytes after the signature" }; return "sig $txt" }
    catch { $script:R3Undecoded++; $shown = [Math]::Min(64, $blob.Length); return "sig undecoded [$(@(for ($q = 0; $q -lt $shown; $q++) { $blob[$q].ToString('x2') }) -join ' ')$(if ($blob.Length -gt $shown) { " ... $($blob.Length) bytes" })] ($($_.Exception.Message))" }
}
# The IL of a method body, decoded instruction by instruction. A body that is not well-formed IL (an unknown opcode, a 0xFE
# prefix with nothing after it, an operand cut off by the end of the body, a switch whose count is negative or larger than
# the body, a calli whose token is not a stand-alone signature) is counted as undecodable (R3Undecoded), which REFUSES.
function Get-R3ILText($m) {
    $body = $m.GetMethodBody(); if (-not $body) { return 'no body' }
    $il = $body.GetILAsByteArray(); $oc = Get-R3OpCodes; $mod = $m.Module
    $ta = if ($m.DeclaringType -and $m.DeclaringType.IsGenericType) { $m.DeclaringType.GetGenericArguments() } else { $null }
    $ma = if ($m.IsGenericMethod) { $m.GetGenericArguments() } else { $null }
    $out = New-Object System.Collections.Generic.List[string]; $i = 0
    while ($i -lt $il.Length) {
        $b = $il[$i]; $i++
        if ($b -eq 0xFE) { if ($i -ge $il.Length) { $script:R3Undecoded++; return "undecodable IL: a 0xFE prefix ends the body" }; $op = $oc.Two[[int]$il[$i]]; $i++ } else { $op = $oc.One[[int]$b] }
        if (-not $op) { $script:R3Undecoded++; return "undecodable IL at offset $i" }
        $ot = $op.OperandType.ToString()
        $size = switch ($ot) { 'InlineNone' { 0 } { $_ -in 'ShortInlineBrTarget', 'ShortInlineI', 'ShortInlineVar' } { 1 } 'InlineVar' { 2 } { $_ -in 'InlineI8', 'InlineR' } { 8 } default { 4 } }
        if ($i + $size -gt $il.Length) { $script:R3Undecoded++; return "undecodable IL: the operand of $($op.Name) at offset $i is cut off by the end of the body" }
        $arg = ''
        switch ($ot) {
            'InlineNone' { }
            { $_ -in 'ShortInlineBrTarget', 'ShortInlineI', 'ShortInlineVar' } { $arg = [string]$il[$i]; $i += 1 }
            'InlineVar' { $arg = [string][BitConverter]::ToUInt16($il, $i); $i += 2 }
            { $_ -in 'InlineBrTarget', 'InlineI', 'ShortInlineR' } { $arg = [string][BitConverter]::ToInt32($il, $i); $i += 4 }
            { $_ -in 'InlineI8', 'InlineR' } { $arg = [string][BitConverter]::ToInt64($il, $i); $i += 8 }
            'InlineSwitch' { $n = [BitConverter]::ToInt32($il, $i); $i += 4; if ($n -lt 0 -or $i + 4 * [long]$n -gt $il.Length) { $script:R3Undecoded++; return "undecodable IL: a switch with $n targets at offset $i does not fit in the body" }; $arg = 'switch ' + (@(for ($k = 0; $k -lt $n; $k++) { [BitConverter]::ToInt32($il, $i + 4 * $k) }) -join ','); $i += 4 * $n }
            'InlineString' { $arg = '"' + $mod.ResolveString([BitConverter]::ToInt32($il, $i)) + '"'; $i += 4 }
            'InlineSig' { $tk = [BitConverter]::ToInt32($il, $i); if ((($tk -shr 24) -band 0xFF) -ne 0x11) { $script:R3Undecoded++; return "undecodable IL: calli with the token 0x$($tk.ToString('x8')), which is not a stand-alone signature" }; $arg = Get-R3SigText $mod $tk $ta $ma; $i += 4 }
            default { $arg = R3-MemberText ($mod.ResolveMember([BitConverter]::ToInt32($il, $i), $ta, $ma)); $i += 4 }
        }
        $out.Add("$($op.Name) $arg")
    }
    return ($out -join '; ')
}
# Metadata as text: custom-attribute arguments, attributes, custom modifiers, parameters, generic parameters, method bodies
function R3-ArgText($a) {
    $ty = R3-TypeText $a.ArgumentType; $v = $a.Value
    if ($null -eq $v) { return "($ty) null" }
    if ($a.ArgumentType.IsArray) { return "($ty) [" + (@(foreach ($x in $v) { R3-ArgText $x }) -join ', ') + ']' }
    if ($v -is [System.Type]) { return "typeof($(R3-TypeText $v))" }
    if ($v -is [string]) { return "($ty) '" + ($v -replace "'", "''") + "'" }
    return "($ty) $v"
}
function R3-AttrText($d) {
    $named = @($d.NamedArguments | ForEach-Object { "$(if ($_.IsField) { 'field' } else { 'property' }) $($_.MemberName) = $(R3-ArgText $_.TypedValue)" })
    return "@$(R3-TypeText $d.AttributeType)::.ctor($(@($d.Constructor.GetParameters() | ForEach-Object { R3-TypeText $_.ParameterType }) -join ','))($(@($d.ConstructorArguments | ForEach-Object { R3-ArgText $_ }) -join ', ')){$($named -join ', ')}"
}
function R3-AttrsText($x) {
    $d = @(try { $x.GetCustomAttributesData() } catch { "unreadable attributes ($($_.Exception.GetType().Name))" })
    return 'attrs{' + (@($d | ForEach-Object { if ($_ -is [string]) { $_ } else { R3-AttrText $_ } } | Sort-Object -CaseSensitive) -join '; ') + '}'
}
function R3-ModsText($x) { return "modreq($(@($x.GetRequiredCustomModifiers() | ForEach-Object { R3-TypeText $_ }) -join ',')) modopt($(@($x.GetOptionalCustomModifiers() | ForEach-Object { R3-TypeText $_ }) -join ','))" }
function R3-ConstText($v) { if ($null -eq $v) { return 'null' }; if ($v -is [string]) { return "'" + ($v -replace "'", "''") + "'" }; return "($(R3-TypeText $v.GetType())) $v" }
function R3-ParamText($p) {
    $def = try { if ($p.HasDefaultValue) { R3-ConstText $p.RawDefaultValue } else { 'none' } } catch { "unreadable ($($_.Exception.GetType().Name))" }
    return "[$($p.Position)] $($p.Name) [$($p.Attributes)] $(R3-TypeText $p.ParameterType) $(R3-ModsText $p) default=$def $(R3-AttrsText $p)"
}
function R3-GenericText($gs) {
    if (-not $gs) { return 'generic<>' }
    return 'generic<' + (@(foreach ($g in $gs) { "$($g.Name) [$($g.GenericParameterAttributes)] : $(@($g.GetGenericParameterConstraints() | ForEach-Object { R3-TypeText $_ }) -join ',') $(R3-AttrsText $g)" }) -join '; ') + '>'
}
function R3-BodyText($m) {
    $b = $m.GetMethodBody(); if (-not $b) { return 'no body' }
    $loc = @($b.LocalVariables | Sort-Object LocalIndex | ForEach-Object { "$($_.LocalIndex):$(R3-TypeText $_.LocalType)$(if ($_.IsPinned) { ' pinned' })" }) -join ','
    $eh = @($b.ExceptionHandlingClauses | ForEach-Object {
            $f = "$($_.Flags)"; $x = "$f try $($_.TryOffset)+$($_.TryLength) handler $($_.HandlerOffset)+$($_.HandlerLength)"
            if ($f -eq 'Clause') { $x += " catch $(R3-TypeText $_.CatchType)" } elseif ($f -eq 'Filter') { $x += " filter $($_.FilterOffset)" }; $x }) -join '; '
    return "initlocals=$($b.InitLocals) maxstack=$($b.MaxStackSize) locals($loc) handlers($eh) IL: $(Get-R3ILText $m)"
}
# Everything about a type that decides what its code can do
function R3-TypeShape($t) {
    $bf = [System.Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
    $lines = New-Object System.Collections.Generic.List[string]
    $sl = $t.StructLayoutAttribute; $slt = if ($sl) { "$($sl.Value) pack=$($sl.Pack) size=$($sl.Size) charset=$($sl.CharSet)" } else { '-' }
    $lines.Add("type $(R3-TypeText $t) : $(R3-TypeText $t.BaseType) [$($t.Attributes)] layout($slt) interfaces($(@($t.GetInterfaces() | ForEach-Object { R3-TypeText $_ } | Sort-Object -CaseSensitive) -join ',')) $(R3-GenericText $(if ($t.IsGenericTypeDefinition) { $t.GetGenericArguments() })) $(R3-AttrsText $t)")
    foreach ($f in @($t.GetFields($bf) | Sort-Object Name)) { $lines.Add("field $($f.Name) [$($f.Attributes)] $(R3-TypeText $f.FieldType) $(R3-ModsText $f) $(if ($f.IsLiteral) { '= ' + (R3-ConstText $f.GetRawConstantValue()) }) $(R3-AttrsText $f)") }
    foreach ($p in @($t.GetProperties($bf) | Sort-Object { "$($_.Name)($(@($_.GetIndexParameters() | ForEach-Object { R3-TypeText $_.ParameterType }) -join ','))" })) {
        $lines.Add("property $($p.Name) [$($p.Attributes)] $(R3-TypeText $p.PropertyType) $(R3-ModsText $p) index($(@($p.GetIndexParameters() | ForEach-Object { R3-ParamText $_ }) -join ' | ')) get=$(R3-MemberText $p.GetGetMethod($true)) set=$(R3-MemberText $p.GetSetMethod($true)) $(R3-AttrsText $p)")
    }
    foreach ($e in @($t.GetEvents($bf) | Sort-Object Name)) {
        $lines.Add("event $($e.Name) [$($e.Attributes)] $(R3-TypeText $e.EventHandlerType) add=$(R3-MemberText $e.GetAddMethod($true)) remove=$(R3-MemberText $e.GetRemoveMethod($true)) raise=$(R3-MemberText $e.GetRaiseMethod($true)) other=$(@($e.GetOtherMethods($true) | ForEach-Object { R3-MemberText $_ }) -join ',') $(R3-AttrsText $e)")
    }
    $ms = @(@($t.GetMethods($bf)) + @($t.GetConstructors($bf)) | ForEach-Object { [pscustomobject]@{ M = $_; K = "$($_.Name)``$(if ($_.IsGenericMethodDefinition) { @($_.GetGenericArguments()).Count } else { 0 })($(@($_.GetParameters() | ForEach-Object { R3-TypeText $_.ParameterType }) -join ','))$(if ($_ -is [System.Reflection.MethodInfo]) { ':' + (R3-TypeText $_.ReturnType) })" } })
    foreach ($m in @($ms | Sort-Object K)) {
        $lines.Add("method $($m.K) [$($m.M.Attributes)] [$($m.M.MethodImplementationFlags)] [$($m.M.CallingConvention)] $(R3-GenericText $(if ($m.M.IsGenericMethodDefinition) { $m.M.GetGenericArguments() })) $(R3-AttrsText $m.M) params($(@($m.M.GetParameters() | ForEach-Object { R3-ParamText $_ }) -join ' | ')) $(if ($m.M -is [System.Reflection.MethodInfo]) { 'return ' + (R3-ParamText $m.M.ReturnParameter) }) $(R3-BodyText $m.M)")
    }
    return ($lines -join "`n")
}
# The types of the code under test's assembly compared with the reference compiled from the guard's source. Results are
# cached by object identity (ReferenceEquals on both assemblies), never by hash code; each entry holds both assemblies, so
# neither can be unloaded and its identity reused while the cache exists.
function Test-R3CutAgainstRef($asm, $refAsm) {
    if ($null -eq $script:R3CutMemo) { $script:R3CutMemo = New-Object System.Collections.Generic.List[object] }
    foreach ($e in $script:R3CutMemo) { if ([object]::ReferenceEquals($e.Asm, $asm) -and [object]::ReferenceEquals($e.Ref, $refAsm)) { return $e.Why } }
    $why = $null
    try {
        $script:R3Undecoded = 0   # counted by Get-R3SigText and Get-R3ILText: any undecodable signature or IL REFUSES
        $lt = @($asm.GetTypes() | Sort-Object FullName); $rt = @($refAsm.GetTypes() | Sort-Object { & $script:R3CutMap $_.FullName })
        $ln = @($lt | ForEach-Object { $_.FullName }); $rn = @($rt | ForEach-Object { & $script:R3CutMap $_.FullName })
        if (($ln -join '|') -cne ($rn -join '|')) { $why = "its assembly holds the types [$($ln -join ', ')], the guard's source compiles [$($rn -join ', ')]" }
        else {
            for ($k = 0; $k -lt $lt.Count -and -not $why; $k++) {
                $a = (R3-TypeShape $lt[$k]) -split "`n"; $r = (& $script:R3CutMap (R3-TypeShape $rt[$k])) -split "`n"
                if (($a -join "`n") -cne ($r -join "`n")) {
                    $d = 0; while ($d -lt [Math]::Min($a.Count, $r.Count) -and $a[$d] -ceq $r[$d]) { $d++ }
                    $sa = if ($d -lt $a.Count) { $a[$d] } else { '(nothing)' }; $sr = if ($d -lt $r.Count) { $r[$d] } else { '(nothing)' }
                    $c0 = 0; while ($c0 -lt [Math]::Min($sa.Length, $sr.Length) -and $sa[$c0] -ceq $sr[$c0]) { $c0++ }; $c0 = [Math]::Max(0, $c0 - 60)
                    $why = "the type $($ln[$k]) is not what the guard's source compiles: loaded '...$($sa.Substring($c0, [Math]::Min(200, $sa.Length - $c0)))' / guard '...$($sr.Substring($c0, [Math]::Min(200, $sr.Length - $c0)))'"
                }
            }
            if (-not $why -and $script:R3Undecoded) { $why = "$($script:R3Undecoded) signature(s) or method bodies could not be decoded (bad, cut-off or non-canonical encoding), so the code cannot be compared" }
        }
    } catch { $why = "its identity could not be compared with the guard's source ($($_.Exception.Message))" }
    $script:R3CutMemo.Add([pscustomobject]@{ Asm = $asm; Ref = $refAsm; Why = $why }); return $why
}
function Test-R3CutIdentity($b) {
    $lr = Get-R3LayoutRef
    if ($lr.Why) { return "[$($b.FullName)] is a type of the code under test, but its identity cannot be checked: $($lr.Why)" }
    $refAsm = $lr.Asm
    switch -CaseSensitive ($b.FullName) {
        { $_ -in 'VoidSafeTreeLayoutCheck', 'VoidTokenOwnerLayoutCheck' } { if (-not [object]::ReferenceEquals($b.Assembly, $refAsm)) { return "[$($b.FullName)] is not from the assembly the layout check compiled" }; return $null }
        { $_ -in 'VoidSafeTree', 'VoidTokenOwner' } { if ([object]::ReferenceEquals($b.Assembly, $refAsm)) { return "[$($b.FullName)] comes from the layout check's own assembly" }; $w = Test-R3CutAgainstRef $b.Assembly $refAsm; if ($w) { return "[$($b.FullName)]: $w" }; return $null }
        default { return "[$($b.FullName)] has no identity rule for code-under-test types" }
    }
}
# Add-Type sources accepted only by exact fingerprint: every constant string Add-Type is given (the -TypeDefinition text,
# whatever it declares or contains) is hashed (SHA-256 of the text, UTF-8) and must be one of these. R3 does not analyze C#;
# each source below was reviewed.
$script:R3ApprovedCSharp = @{
    'a1b77facc9d66ae410312f4205eb45e7e6e166f204de32aaaeb9dd2044042dba' = 'HarnessHash, the test-only native helper: reads (openat O_RDONLY/O_PATH, statx, pread, readlinkat, getdents64); its one creating call is CreateExclusive (O_CREAT|O_EXCL|O_NOFOLLOW), which this file calls only from the generated report proxy (route R5)'
    '60afa49adaad3c3938558f15e7305b0cf1e78db861fe8b4181c7d3d98b5a9314' = 'the fake Get-LocalUser cmdlet (GetLocalUserCommand) and UserNotFoundException: no file-system access; the cmdlet calls the Handler script block of this file'
}
# An Add-Type argument: @{ Text = <string> } when it is one constant text, written plainly or inside parentheses, $( ) or a
# [string] conversion (any depth); @{ Dynamic = $true } when it holds a variable, a command, or a member access or call (R3b
# lists those); otherwise @{} - built from constants in a way this analysis does not evaluate (refused by R3a)
function R3-AddTypeArg($e) {
    while ($true) {
        if ($e -is [System.Management.Automation.Language.ParenExpressionAst]) { $e = $e.Pipeline; continue }
        if ($e -is [System.Management.Automation.Language.SubExpressionAst] -and @($e.SubExpression.Statements).Count -eq 1 -and -not $e.SubExpression.Traps) { $e = $e.SubExpression.Statements[0]; continue }
        if ($e -is [System.Management.Automation.Language.PipelineAst] -and $e.PipelineElements.Count -eq 1 -and $e.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst] -and -not $e.PipelineElements[0].Redirections.Count) { $e = $e.PipelineElements[0].Expression; continue }
        if ($e -is [System.Management.Automation.Language.ConvertExpressionAst] -and $e.Type.TypeName.FullName -in 'string', 'System.String') { $e = $e.Child; continue }
        break
    }
    if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return @{ Text = $e.Value } }
    $dyn = @($e.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -or $n -is [System.Management.Automation.Language.CommandAst] -or $n -is [System.Management.Automation.Language.MemberExpressionAst] }, $true)).Count
    if ($dyn) { return @{ Dynamic = $true } }
    return @{}
}
function R3-Sha256Text([string]$s) { return [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($s))).ToLowerInvariant() }
# Built-in type accelerators the file may write, with the type each one names (PowerShell 7.4; built-in accelerators cannot
# be replaced at run time, user-added ones can, and R3d compares both). A name not listed here must name its type directly:
# its full name is the name as written, or System. + the name as written (attributes may also drop "Attribute").
$script:R3Accelerators = @{
    'bool' = 'System.Boolean'; 'byte' = 'System.Byte'; 'char' = 'System.Char'; 'datetime' = 'System.DateTime'; 'decimal' = 'System.Decimal'
    'double' = 'System.Double'; 'float' = 'System.Single'; 'single' = 'System.Single'; 'guid' = 'System.Guid'; 'hashtable' = 'System.Collections.Hashtable'
    'int' = 'System.Int32'; 'int16' = 'System.Int16'; 'int32' = 'System.Int32'; 'int64' = 'System.Int64'; 'long' = 'System.Int64'; 'sbyte' = 'System.SByte'
    'uint16' = 'System.UInt16'; 'uint32' = 'System.UInt32'; 'uint64' = 'System.UInt64'; 'ushort' = 'System.UInt16'; 'uint' = 'System.UInt32'; 'ulong' = 'System.UInt64'
    'object' = 'System.Object'; 'string' = 'System.String'; 'type' = 'System.Type'; 'version' = 'System.Version'; 'void' = 'System.Void'; 'array' = 'System.Array'
    'psobject' = 'System.Management.Automation.PSObject'; 'pscustomobject' = 'System.Management.Automation.PSObject'; 'ref' = 'System.Management.Automation.PSReference'
    'regex' = 'System.Text.RegularExpressions.Regex'; 'scriptblock' = 'System.Management.Automation.ScriptBlock'; 'switch' = 'System.Management.Automation.SwitchParameter'
    'cmdletbinding' = 'System.Management.Automation.CmdletBindingAttribute'; 'parameter' = 'System.Management.Automation.ParameterAttribute'
    'validatelength' = 'System.Management.Automation.ValidateLengthAttribute'; 'validateset' = 'System.Management.Automation.ValidateSetAttribute'
    'validatenotnull' = 'System.Management.Automation.ValidateNotNullAttribute'; 'validatenotnullorempty' = 'System.Management.Automation.ValidateNotNullOrEmptyAttribute'
    'validatescript' = 'System.Management.Automation.ValidateScriptAttribute'; 'validaterange' = 'System.Management.Automation.ValidateRangeAttribute'
    'alias' = 'System.Management.Automation.AliasAttribute'; 'outputtype' = 'System.Management.Automation.OutputTypeAttribute'
}
# The full name of the type a written name identifies: no array suffix, and a generic name as Name`arity
function R3-WrittenBase([string]$w) {
    $s = $w.Trim()
    while ($s -match '^(.*)\[,*\]$') { $s = $Matches[1] }
    if ($s -match '^([^\[]+)\[(.+)\]$') {
        $head = $Matches[1]; $inner = $Matches[2]; $depth = 0; $n = 1
        foreach ($ch in $inner.ToCharArray()) { if ($ch -eq '[') { $depth++ } elseif ($ch -eq ']') { $depth-- } elseif ($ch -eq ',' -and $depth -eq 0) { $n++ } }
        if ($head -match '`\d+$') { return $head }
        return "$head``$n"
    }
    return $s
}
# The full names a recorded type may have: the analysis's own expectation if it has one, else what the written name names
function R3-ExpectedNames($r) {
    if ($r.Expect) { return @(R3-WrittenBase $r.Expect) }
    $wb = R3-WrittenBase $r.Name; $lk = $wb.ToLowerInvariant()
    if ($script:R3Accelerators.ContainsKey($lk)) { return @($script:R3Accelerators[$lk]) }
    $names = @($wb, "System.$wb")
    if ($r.Kind -eq 'attribute' -and $wb -notmatch 'Attribute$') { $names += "$($wb)Attribute", "System.$($wb)Attribute" }
    return $names
}
# Every loaded assembly, in every load context
function Get-R3LoadedAssemblies {
    $asms = New-Object System.Collections.Generic.List[object]; $seen = New-Object System.Collections.Generic.HashSet[object]
    foreach ($ctx in [System.Runtime.Loader.AssemblyLoadContext]::All) { foreach ($asm in $ctx.Assemblies) { if ($seen.Add($asm)) { $asms.Add($asm) } } }
    foreach ($asm in [System.AppDomain]::CurrentDomain.GetAssemblies()) { if ($seen.Add($asm)) { $asms.Add($asm) } }
    return @{ List = $asms; Set = $seen }
}
# Every type of those assemblies by full name (case-insensitive, as PowerShell's type names are). FAILS CLOSED: an assembly
# whose types cannot all be listed (any exception, including a partial ReflectionTypeLoadException) is reported.
function Get-R3TypeIndex($loaded) {
    if ($script:R3IndexAsms -and $script:R3IndexAsms.SetEquals($loaded.Set)) { return $script:R3IndexState }
    $index = @{}; $fails = New-Object System.Collections.Generic.List[string]
    foreach ($asm in $loaded.List) {
        $ts = $null
        try { $ts = $asm.GetTypes() } catch { $fails.Add("the types of the assembly $($asm.GetName().Name) ('$($asm.Location)') could not all be listed ($($_.Exception.GetType().Name)), so a second definition could be missed"); continue }
        foreach ($t0 in $ts) { $fn = $t0.FullName; if (-not $fn) { continue }; if (-not $index.ContainsKey($fn)) { $index[$fn] = New-Object System.Collections.Generic.List[object] }; $index[$fn].Add($t0) }
    }
    $script:R3IndexState = @{ Index = $index; Fails = $fails }
    $script:R3IndexAsms = New-Object System.Collections.Generic.HashSet[object] (, $loaded.Set)
    return $script:R3IndexState
}
# PowerShell's current type accelerator table (it can be changed at run time). Throws if it cannot be read.
function Get-R3AcceleratorMap {
    $m = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators').GetProperty('Get').GetValue($null)
    if ($null -eq $m) { throw 'the type accelerator table is empty or unreadable' }
    return $m
}
# A generic type name with each generic argument in its own brackets (Func[byte[],int] -> Func[[byte[]],[int]]): the same type
# in PowerShell's type-name syntax, but PowerShell 7.3.12 cannot read an array type as an unbracketed generic argument, so
# R3d also tries this form. $null when the name is not generic.
function ConvertTo-R3BracketedGeneric([string]$n) {
    $i = $n.IndexOf('['); if ($i -lt 1 -or -not $n.EndsWith(']') -or $n.Substring($i) -match '^\[\]') { return $null }
    $inner = $n.Substring($i + 1, $n.Length - $i - 2); if ($inner -eq '' -or $inner -match '^,*$') { return $null }
    $ga = New-Object System.Collections.Generic.List[string]; $d = 0; $st = 0
    for ($k = 0; $k -lt $inner.Length; $k++) { $ch = $inner[$k]; if ($ch -eq '[') { $d++ } elseif ($ch -eq ']') { $d--; if ($d -lt 0) { return $null } } elseif ($ch -eq ',' -and $d -eq 0) { $ga.Add($inner.Substring($st, $k - $st).Trim()); $st = $k + 1 } }
    if ($d -ne 0) { return $null }; $ga.Add($inner.Substring($st).Trim())
    $parts = foreach ($a in $ga) { $w = ConvertTo-R3BracketedGeneric $a; $a2 = if ($w) { $w } else { $a }; if ($a2.StartsWith('[')) { $a2 } else { "[$a2]" } }
    return $n.Substring(0, $i) + '[' + ($parts -join ',') + ']'
}
# One pass of R3d over the recorded names, against one set of loaded assemblies
function Test-R3TypeIdentityOnce($c, $refs, $loaded, $idx, $accMap, $tpa) {
    $index = $idx.Index; $memo = @{}; $out = New-Object System.Collections.Generic.List[string]
    foreach ($r in $refs) {
        $k = "$($r.Name)|$($r.Kind)|$($r.Expect)"
        if (-not $memo.ContainsKey($k)) {
            $why = $null
            $forms = @($r.Name) + @($c.UsingNs | ForEach-Object { "$_.$($r.Name)" }) + $(if ($r.Name -notmatch '^System\.') { @("System.$($r.Name)") } else { @() })
            $forms = @(foreach ($f0 in $forms) { $f0; $fb = ConvertTo-R3BracketedGeneric $f0; if ($fb -and $fb -cne $f0) { $fb } })
            $found = New-Object System.Collections.Generic.List[object]; $cand = New-Object System.Collections.Generic.List[object]
            foreach ($f in $forms) {
                $cand.Add(($f -as [type]))
                if ($f -notmatch '[\[\]]' -and $index.ContainsKey($f)) { foreach ($y in $index[$f]) { $cand.Add($y) } }
            }
            if ($r.Name -notmatch '[\[\]]' -and $accMap.ContainsKey($r.Name)) { $cand.Add($accMap[$r.Name]) }
            foreach ($x in $cand) { if ($x -and -not @($found | Where-Object { [object]::ReferenceEquals($_, $x) }).Count) { $found.Add($x) } }
            if ($found.Count -eq 0) { $why = "the type [$($r.Name)] is not found in this session, so its identity cannot be checked" }
            elseif ($found.Count -gt 1) { $why = "[$($r.Name)] can be read as $(@($found | ForEach-Object { "$($_.FullName) ($($_.Assembly.GetName().Name))" }) -join ' or ')" }
            else {
                $t = $found[0]; $b = R3-BaseType $t; $exp = @(R3-ExpectedNames $r)
                $defs = New-Object System.Collections.Generic.List[object]
                if ($index.ContainsKey($b.FullName)) { foreach ($y in $index[$b.FullName]) { if (-not @($defs | Where-Object { [object]::ReferenceEquals($_, $y) }).Count) { $defs.Add($y) } } }
                if ($exp -notcontains $b.FullName) { $why = "[$($r.Name)] is $($b.FullName) ($($b.Assembly.GetName().Name)), but the analysis expects $($exp -join ' or ')" }
                elseif ($defs.Count -ne 1) { $why = "$($defs.Count) types named $($b.FullName) are loaded ($(@($defs | ForEach-Object { "$($_.Assembly.GetName().Name) at '$($_.Assembly.Location)'" }) -join ', '))" }
                else {
                    $trusted = Test-R3TrustedAssembly $b.Assembly $tpa
                    switch ($r.Kind) {
                        'framework' { if (-not $trusted) { $why = "[$($r.Name)] is $($b.FullName) from '$($b.Assembly.Location)', not a trusted framework assembly" } }
                        { $_ -in 'file', 'filector', 'cut' } {
                            if ($trusted) { $why = "[$($r.Name)] is a framework type, not the type this file or the code under test compiles" }
                            elseif ($r.Kind -ne 'cut' -and (Get-R3ClassText $c (($b.FullName -split '[+.]')[-1]) '').Why) { $why = "[$($r.Name)]: $((Get-R3ClassText $c (($b.FullName -split '[+.]')[-1]) '').Why)" }
                            elseif ($r.Kind -eq 'filector') { $why = Test-R3FileTypeIL $b $script:R3FileTypeIL[$b.FullName] }
                            elseif ($r.Kind -eq 'cut') { $why = Test-R3CutIdentity $b }
                        }
                        'convert' { if (-not $trusted) { $why = "a conversion to [$($r.Name)], which is not a trusted framework type" } elseif (-not (Test-R3ConvertSafe $t)) { $why = "a conversion to [$($r.Name)] ($($t.FullName)) can construct it from the value (constructor, Parse or conversion operator)" } }
                        'attribute' { if (-not $trusted -or $b.Namespace -ne 'System.Management.Automation' -or -not $b.IsSubclassOf([System.Attribute])) { $why = "the attribute [$($r.Name)] is not a System.Management.Automation attribute from a trusted framework assembly" } }
                        'value' { if (-not $trusted) { $why = "the type value [$($r.Name)] is not a trusted framework type" } elseif (-not ((Test-R3ConvertSafe $t) -or ($b.IsAbstract -and $b.IsSealed) -or $script:R3ValueTypes -contains $b.FullName)) { $why = "the type [$($r.Name)] is passed as a value, and the receiver could construct it" } }
                        default { $why = "unknown kind $($r.Kind)" }
                    }
                }
            }
            $memo[$k] = $why
        }
        if ($memo[$k]) { $out.Add("line $($r.Line) $($r.Use): $($memo[$k])") }
    }
    return $out
}
# R3d. FAILS CLOSED: a failure to list an assembly's types or to read the accelerator table is a failure, and so is a set of
# loaded assemblies that is not the same before and after a pass (resolving a name can load an assembly): the pass is
# repeated against the new set, at most 3 times. $script:R3dRounds records how many passes were made.
function Test-R3TypeIdentity($c, $refs) {
    $tpa = New-Object System.Collections.Generic.HashSet[string]; foreach ($p in ([string][System.AppContext]::GetData('TRUSTED_PLATFORM_ASSEMBLIES')).Split([System.IO.Path]::PathSeparator)) { if ($p) { [void]$tpa.Add($p) } }
    for ($round = 1; $round -le 3; $round++) {
        $script:R3dRounds = $round
        $loaded = Get-R3LoadedAssemblies
        $out = New-Object System.Collections.Generic.List[string]
        $idx = Get-R3TypeIndex $loaded
        foreach ($f in $idx.Fails) { $out.Add("R3d: $f") }
        $accMap = $null; try { $accMap = Get-R3AcceleratorMap } catch { $out.Add("R3d: the type accelerator table could not be read ($($_.Exception.Message)), so an accelerator could hide a type") }
        if ($null -ne $accMap) { foreach ($x in @(Test-R3TypeIdentityOnce $c $refs $loaded $idx $accMap $tpa)) { $out.Add($x) } }
        $after = Get-R3LoadedAssemblies
        if ($after.Set.SetEquals($loaded.Set)) { return $out }
    }
    return @("R3d: the set of loaded assemblies changed during each of 3 passes, so no pass saw a stable set of types")
}
# ---- creation sites ----
function R3-BindCmdlet($cmd, $spec) {
    $els = $cmd.CommandElements; $all = @($spec.Val + $spec.Sw); $named = @{}; $pos = @()
    for ($i = 1; $i -lt $els.Count; $i++) {
        $x = $els[$i]
        if ($x -is [System.Management.Automation.Language.VariableExpressionAst] -and $x.Splatted) { return @{ Error = 'splatted arguments' } }
        if ($x -is [System.Management.Automation.Language.CommandParameterAst]) {
            $m = @($all | Where-Object { $_ -ieq $x.ParameterName }); if (-not $m.Count) { $m = @($all | Where-Object { $_.StartsWith($x.ParameterName, [StringComparison]::OrdinalIgnoreCase) }) }
            if ($m.Count -ne 1) { return @{ Error = "-$($x.ParameterName) is not a parameter this analysis knows for $($cmd.GetCommandName())" } }
            if ($spec.Sw -contains $m[0]) { continue }
            $named[$m[0]] = if ($x.Argument) { $x.Argument } elseif ($i + 1 -lt $els.Count) { $els[++$i] } else { $null }
        } else { $pos += $x }
    }
    for ($j = 0; $j -lt $pos.Count; $j++) { if ($j -ge $spec.Pos.Count) { return @{ Error = 'more positional arguments than this analysis knows' } }; $pn = $spec.Pos[$j]; if ($named.ContainsKey($pn)) { return @{ Error = "-$pn given twice" } }; $named[$pn] = $pos[$j] }
    return @{ Named = $named }
}
function Get-R3ToolElements($c, $exprList, $ctx) {
    # each element: @{ Const = string }, @{ Expr = ast; Classes = [...]; Abs = bool } or @{ Unknown = text }
    foreach ($x in $exprList) {
        $u = R3-Unwrap $x
        if ($u -is [System.Management.Automation.Language.ArrayLiteralAst]) { Get-R3ToolElements $c @($u.Elements) $ctx; continue }
        if ($u -is [System.Management.Automation.Language.BinaryExpressionAst] -and $u.Operator -eq 'Plus' -and ((R3-Unwrap $u.Left) -is [System.Management.Automation.Language.ArrayLiteralAst] -or (R3-Unwrap $u.Left) -is [System.Management.Automation.Language.ArrayExpressionAst] -or (R3-Unwrap $u.Left) -is [System.Management.Automation.Language.ParenExpressionAst])) { Get-R3ToolElements $c @($u.Left, $u.Right) $ctx; continue }
        if ($u -is [System.Management.Automation.Language.StringConstantExpressionAst]) { @{ Const = $u.Value }; continue }
        if ($u -is [System.Management.Automation.Language.ConstantExpressionAst] -and ($u.Value -is [int] -or $u.Value -is [long])) { @{ Const = [string]$u.Value }; continue }
        if ($u -is [System.Management.Automation.Language.CommandParameterAst]) { if ($u.Argument) { @{ Unknown = $u.Extent.Text } } else { @{ Const = '-' + $u.ParameterName } }; continue }
        if ($u -is [System.Management.Automation.Language.VariableExpressionAst] -and $u.Splatted) { @{ Unknown = $u.Extent.Text }; continue }
        $cl = @(Get-R3Classes $c $u $ctx)
        $abs = $cl.Count -gt 0 -and @($cl | Where-Object { $_ -like 'unknown:*' -or $_ -in 'absent', 'discard', 'temp-root' }).Count -eq 0
        @{ Expr = $u; Classes = $cl; Abs = $abs }
    }
}
# Which elements of an external command are paths it creates or changes, per GNU coreutils argument rules
function Get-R3ToolTargets($c, [string]$tool, $elements) {
    $spec = $script:R3Tools[$tool]; $opts = @{}; $ops = New-Object System.Collections.Generic.List[object]; $tdir = $null; $dd = $false
    $longs = @($spec.Long | ForEach-Object { $_.TrimEnd('=') })
    for ($i = 0; $i -lt $elements.Count; $i++) {
        $el = $elements[$i]
        if ($el.ContainsKey('Unknown')) { return @{ Error = "the argument $($el.Unknown) cannot be read" } }
        if (-not $dd -and $el.ContainsKey('Expr') -and -not $el.Abs) { return @{ Error = "the argument $($el.Expr.Extent.Text) is not a traced absolute path, so it could be an option" } }
        if (-not $dd -and $el.ContainsKey('Const') -and $el.Const -eq '--') { $dd = $true; continue }
        if (-not $dd -and $el.ContainsKey('Const') -and $el.Const.StartsWith('--')) {
            $nm, $att = $el.Const.Substring(2).Split('=', 2); $m = @($longs | Where-Object { $_ -eq $nm }); if (-not $m.Count) { $m = @($longs | Where-Object { $_.StartsWith($nm) }) }
            if ($m.Count -ne 1) { return @{ Error = "--$nm is not one option this analysis knows for $tool" } }
            $takes = $spec.Long -contains ($m[0] + '=')
            $val = $null; if ($null -ne $att) { $val = @{ Const = $att } } elseif ($takes) { if ($i + 1 -ge $elements.Count) { return @{ Error = "--$($m[0]) without its value" } }; $val = $elements[++$i] }
            $opts[$m[0]] = $true; if ($m[0] -eq 'target-directory') { $tdir = $val }
            continue
        }
        if (-not $dd -and $el.ContainsKey('Const') -and $el.Const.Length -gt 1 -and $el.Const.StartsWith('-')) {
            $cl = $el.Const.Substring(1)
            for ($j = 0; $j -lt $cl.Length; $j++) {
                $ch = $cl[$j]; if ($spec.Short.IndexOf($ch) -lt 0) { return @{ Error = "-$ch is not an option this analysis knows for $tool" } }
                $opts[[string]$ch] = $true
                if ($spec.ShortArg.IndexOf($ch) -ge 0) { $val = if ($j + 1 -lt $cl.Length) { @{ Const = $cl.Substring($j + 1) } } elseif ($i + 1 -lt $elements.Count) { $elements[++$i] } else { return @{ Error = "-$ch without its value" } }; if ($ch -eq 't' -and $spec.Mode -eq 'dest') { $tdir = $val }; break }
            }
            continue
        }
        $ops.Add($el)
    }
    $targets = @()
    switch ($spec.Mode) {
        'all' { $targets = $ops.ToArray() }
        'first' { if (-not $ops.Count) { return @{ Error = 'no operand' } }; $targets = @(, $ops[0]) }
        'owner' { $skip = if ($opts['reference']) { 0 } else { 1 }; $targets = @($ops.ToArray() | Select-Object -Skip $skip) }
        'dest' {
            if ($tool -eq 'install' -and ($opts['d'] -or $opts['directory'])) { $targets = $ops.ToArray() }
            elseif ($tdir) { $targets = @(, $tdir) }
            elseif ($ops.Count -ge 2) { $targets = @(, $ops[$ops.Count - 1]) }
            else { return @{ Error = "$tool with fewer than two operands creates its item in the current folder (or does nothing)" } }
        }
    }
    $noCreate = ($tool -eq 'touch' -and ($opts['c'] -or $opts['no-create']))
    return @{ Targets = $targets; NoCreate = $noCreate }
}
function Get-R3Sites($c) {
    $sites = New-Object System.Collections.Generic.List[object]; $c.TypeRefs = New-Object System.Collections.Generic.List[object]
    function Add-Site($node, [string]$op, $classes, [string]$note = '', $target = $null) { $sites.Add([pscustomobject]@{ Line = $node.Extent.StartLineNumber; Op = $op; Classes = @($classes); Note = $note; Node = $node; Target = $(if ($target) { R3-Unwrap $target } else { $null }); Text = $node.Extent.Text }) }
    foreach ($cm in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $nm = [string]$cm.GetCommandName(); $base = ($nm -replace '^.*/', '')
        if (-not $nm) { continue }
        $cn = R3-Canonical $c $nm
        if ($cn.Kind -eq 'alias-file') { if ($script:R3Cmdlets.ContainsKey($nm) -or $script:R3Tools.ContainsKey($base) -or $nm -eq 'Invoke-Tool') { Add-Site $cm $nm @("unknown:$nm is an alias this file defines; what it runs is not followed") }; continue }
        if ($cn.Kind -eq 'name' -and $cn.Name -ne $nm) { if ($script:R3Cmdlets.ContainsKey($cn.Name)) { $nm = $cn.Name } elseif ($cn.Name -in 'New-TemporaryFile', 'New-Object') { $nm = $cn.Name } }
        if ($script:R3Cmdlets.ContainsKey($nm) -and $cn.Kind -ne 'file') {
            $spec = $script:R3Cmdlets[$nm]; $b = R3-BindCmdlet $cm $spec
            if ($b.Error) { Add-Site $cm $nm @("unknown:$($b.Error)"); continue }
            if ($nm -in 'Set-Item', 'Clear-Content') { $p0 = if ($b.Named['Path']) { $b.Named['Path'] } else { $b.Named['LiteralPath'] }; if ($p0 -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $p0.Value -match '^(function|variable|env|alias):') { continue }; if ($p0 -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -and $p0.Value -match '^(function|variable|env|alias):') { continue } }
            if ($nm -eq 'New-Item' -and $b.Named['Name']) { $np = R3-StringParts $b.Named['Name']; $cls = if (-not $b.Named['Path']) { @('unknown:New-Item -Name without -Path creates in the current folder') } elseif ($null -eq $np -or -not (Test-R3SafeName $c $np)) { @('unknown:New-Item -Name is not a safe relative name') } else { @(Get-R3Classes $c $b.Named['Path'] $cm | ForEach-Object { R3-Child $_ }) }; Add-Site $cm $nm $cls; continue }
            if ($spec.Targets[0] -eq '@rename') { $nn = $b.Named['NewName']; $np = if ($nn) { R3-StringParts $nn } else { $null }; $p0 = if ($b.Named['Path']) { $b.Named['Path'] } else { $b.Named['LiteralPath'] }; $cls = if (-not $p0 -or $null -eq $np -or -not (Test-R3SafeName $c $np -NoSlash)) { @('unknown:Rename-Item with a path or new name this analysis cannot follow') } else { @(Get-R3Classes $c $p0 $cm | ForEach-Object { if ($_ -in 'in-work', 'in-r1') { $_ } elseif ($_ -like 'below-temp:*' -or $_ -like 'hookin:*') { $_ } else { "unknown:renaming $_ gives a name outside what is checked" } }) }; Add-Site $cm $nm $cls; continue }
            $t = $null; foreach ($tn in $spec.Targets) { if ($b.Named.ContainsKey($tn)) { $t = $b.Named[$tn] } }
            if (-not $t) { Add-Site $cm $nm @("unknown:$nm without a target path (the current folder or pipeline input)"); continue }
            Add-Site $cm $nm (Get-R3Classes $c $t $cm) '' $t; continue
        }
        $tool = $null; $elsIn = $null
        # a function of this file is followed through its body, except Invoke-Tool, whose callers are analyzed as sites
        if ($cn.Kind -eq 'file' -and $nm -ne 'Invoke-Tool') { continue }
        if ($script:R3Tools.ContainsKey($base) -and ($nm -eq $base -or $nm -match '^/(usr/)?s?bin/[a-z]+$')) {
            if ($nm -eq $base) { $why = Test-R3BareTool $c $nm; if ($why) { Add-Site $cm $nm @("unknown:$why") '' $null; continue } }
            $tool = $base; $elsIn = @($cm.CommandElements | Select-Object -Skip 1)
        }
        elseif ($nm -eq 'Invoke-Tool') {
            $ex = R3-Unwrap $cm.CommandElements[1]; $al = if ($cm.CommandElements.Count -gt 2) { $cm.CommandElements[2] } else { $null }
            if ($cm.CommandElements.Count -ne 3) { Add-Site $cm 'Invoke-Tool' @('unknown:Invoke-Tool with other than an executable and one argument list'); continue }
            if ($ex -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $eb = $ex.Value -replace '^.*/', ''
                if ($script:R3Tools.ContainsKey($eb) -and $ex.Value -match '^/(usr/)?s?bin/[a-z]+$') { $tool = $eb; $elsIn = @($al) }
                else { Add-Site $cm "Invoke-Tool $($ex.Value)" @("unknown:Invoke-Tool runs $($ex.Value), which this analysis does not know"); continue }
            } elseif ($ex -is [System.Management.Automation.Language.VariableExpressionAst] -and (R3-VarKey $ex).Name -eq 'findexe') {
                $why = Test-R3FindCall $c $cm $al; if ($why) { Add-Site $cm 'Invoke-Tool find' @("unknown:$why") } ; continue
            } else { Add-Site $cm 'Invoke-Tool' @("unknown:Invoke-Tool runs $($ex.Extent.Text), not a constant program"); continue }
        }
        if ($tool) {
            $els = @(Get-R3ToolElements $c $elsIn $cm); $r = Get-R3ToolTargets $c $tool $els
            if ($r.Error) { Add-Site $cm $tool @("unknown:$($r.Error)"); continue }
            if ($r.NoCreate) { Add-Site $cm $tool @('no-create') 'touch -c: changes times of existing items only'; continue }
            foreach ($tg in $r.Targets) {
                if ($tg.ContainsKey('Const')) { Add-Site $cm $tool @($(if ($tg.Const.StartsWith('/')) { "unknown:the literal path '$($tg.Const)'" } else { "unknown:'$($tg.Const)' is relative to the current folder" })) }
                elseif ($tg.ContainsKey('Expr')) { Add-Site $cm $tool $tg.Classes '' $tg.Expr }
                else { Add-Site $cm $tool @('unknown:an operand this analysis cannot read') }
            }
            continue
        }
    }
    # member assignments: $x.<file setter> = ... changes the file or folder $x names
    foreach ($as in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.MemberExpressionAst] }, $true)) {
        $lm = $as.Left; $ln = if ($lm.Member -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $lm.Member.Value } else { $null }
        if ($null -eq $ln) { Add-Site $as '.<computed member> =' @('unknown:assigns a member whose name is computed, so this analysis cannot tell whether it changes a file'); continue }
        # through PowerShell's own view of the object ($x.psobject.Properties['IsReadOnly'].Value = ..., .PSObject.Members ...)
        # the property set cannot be told from its name: any assignment through .psobject is REFUSED
        if (@($lm.Expression.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] -and $n.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Member.Value -eq 'psobject' }, $true)).Count) { Add-Site $as ".$ln =" @('unknown:assigns a member through .psobject, so this analysis cannot tell whether it changes a file'); continue }
        if ($script:R3FileSetters -notcontains $ln) { continue }
        $ob = R3-Unwrap $lm.Expression
        $gi = $null; $gc = $null
        if ($ob -is [System.Management.Automation.Language.CommandAst]) { $gc = $ob }
        elseif ($ob -is [System.Management.Automation.Language.ParenExpressionAst] -and $ob.Pipeline -is [System.Management.Automation.Language.PipelineAst] -and @($ob.Pipeline.PipelineElements).Count -eq 1) { $gc = $ob.Pipeline.PipelineElements[0] }
        if ($gc -is [System.Management.Automation.Language.CommandAst] -and $gc.GetCommandName() -ceq 'Get-Item' -and @($gc.CommandElements).Count -eq 2 -and $gc.CommandElements[1] -isnot [System.Management.Automation.Language.CommandParameterAst]) { $gi = $gc.CommandElements[1] }
        if ($lm.Static -or -not $gi) { Add-Site $as ".$ln =" @("unknown:sets .$ln (which changes the file or folder) on an object this analysis does not trace"); continue }
        Add-Site $as ".$ln =" (Get-R3Classes $c $gi $as) '' $gi
    }
    foreach ($m in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
        $mn = $m.Member.Extent.Text
        if ($m.Static) {
            $op0 = "$($m.Expression.Extent.Text)::$mn"
            if ($m.Member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { Add-Site $m $op0 @('unknown:a static method whose name is computed'); continue }
            $tn = R3-StaticTypeName $c $m.Expression
            if (-not $tn.Name) { Add-Site $m $op0 @("unknown:$($tn.Why)"); continue }
            if ($mn -eq 'new') {
                $no = Get-R3TypePolicy $c $tn.Name $(if ($m.Arguments.Count) { $m.Arguments[0] } else { $null }) $m
                if ($no.Quiet) { continue }
                if ($no.Path) { Add-Site $m "[$($no.Type)]::new" (Get-R3Classes $c $no.Path $m) '' $no.Path; continue }
                Add-Site $m "[$($tn.Name)]::new" @("unknown:$($no.Why)"); continue
            }
            $e = $script:R3StaticTypes[(R3-NormType $tn.Name)]
            if (-not $e) { Add-Site $m $op0 @("unknown:[$($tn.Name)] is not a type whose static members this analysis has reviewed"); continue }
            if (@($e.Members) -notcontains $mn) { Add-Site $m $op0 @("unknown:[$($tn.Name)]::$mn is not a static method this analysis has reviewed"); continue }
            Add-R3TypeRef $c $tn.Name 'static' $e.Kind $e.Full $m
            # the path arguments: IO methods that create, change or remove, and the code under test's own delete (its target
            # must be in the approved scope too, whatever the code under test then decides)
            $ixs = if ($e.Io -and $script:R3StaticMethods.ContainsKey($mn)) { @($script:R3StaticMethods[$mn]) } elseif ($e.Paths -and $e.Paths.ContainsKey($mn)) { @($e.Paths[$mn]) } else { @() }
            foreach ($ix in $ixs) {
                if ($ix -lt 0) { Add-Site $m $op0 @('unknown:creates a new folder in the system temp folder'); continue }
                $a = if ($m.Arguments.Count -gt $ix) { $m.Arguments[$ix] } else { $null }
                if (-not $a) { Add-Site $m $op0 @('unknown:no target argument'); continue }
                if ($mn -eq 'Replace' -and $ix -eq 2 -and (R3-Unwrap $a) -is [System.Management.Automation.Language.VariableExpressionAst] -and (R3-Unwrap $a).VariablePath.UserPath -eq 'null') { continue }   # no backup
                Add-Site $m $op0 (Get-R3Classes $c $a $m) '' $a
            }
            continue
        }
        if ($mn -eq 'Replace' -and (R3-IsString $c $m.Expression)) { continue }
        if ($script:R3MutatingMembers -contains $mn) { Add-Site $m ".$mn()" @("unknown:.$mn() on an object this analysis does not trace"); continue }
        if ($mn -eq 'CopyTo') {
            $a0 = if ($m.Arguments.Count) { R3-Unwrap $m.Arguments[0] } else { $null }
            $isBuf = $false
            if ($a0 -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $rs = @(Resolve-R3Var $c $a0)
                $isBuf = $rs.Count -gt 0 -and @($rs | Where-Object { -not ($_.Kind -eq 'expr' -and ((((R3-Unwrap $_.Expr) -is [System.Management.Automation.Language.CommandAst]) -and (R3-Unwrap $_.Expr).GetCommandName() -eq 'New-Object' -and (R3-Unwrap $_.Expr).CommandElements[1].Extent.Text -match '^(IO\.MemoryStream|System\.IO\.MemoryStream|byte\[\])$') -or (((R3-Unwrap $_.Expr) -is [System.Management.Automation.Language.ConvertExpressionAst]) -and (R3-Unwrap $_.Expr).Type.TypeName.FullName -eq 'byte[]'))) }).Count -eq 0
            }
            # Array.CopyTo(array, int) and Stream.CopyTo(stream, int): FileInfo.CopyTo has no (x, int) overload
            if (-not $isBuf -and $m.Arguments.Count -eq 2 -and (R3-Unwrap $m.Arguments[1]) -is [System.Management.Automation.Language.ConstantExpressionAst] -and (R3-Unwrap $m.Arguments[1]).Value -is [int]) { $isBuf = $true }
            if (-not $isBuf) { Add-Site $m '.CopyTo()' @('unknown:.CopyTo() to something that is not a memory stream or byte array') }
            continue
        }
    }
    # static properties and fields (reading one runs the type's static constructor)
    foreach ($m in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] -and $n.Static -and $n -isnot [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
        $mn = $m.Member.Extent.Text; $op0 = "$($m.Expression.Extent.Text)::$mn"
        if ($m.Member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { Add-Site $m $op0 @('unknown:a static member whose name is computed'); continue }
        $tn = R3-StaticTypeName $c $m.Expression
        if (-not $tn.Name) { Add-Site $m $op0 @("unknown:$($tn.Why)"); continue }
        $e = $script:R3StaticTypes[(R3-NormType $tn.Name)]
        if (-not $e) { Add-Site $m $op0 @("unknown:[$($tn.Name)] is not a type whose static members this analysis has reviewed"); continue }
        if (@($e.Props) -notcontains '*' -and @($e.Props) -notcontains $mn) { Add-Site $m $op0 @("unknown:[$($tn.Name)]::$mn is not a static property this analysis has reviewed"); continue }
        Add-R3TypeRef $c $tn.Name 'static' $e.Kind $e.Full $m
    }
    # conversions can construct the target type from the value: [T]x, a [T] constraint, x -as [T]; checked by R3d (the type
    # of a catch or trap clause only matches an exception and constructs nothing)
    foreach ($n2 in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ConvertExpressionAst] -or ($n -is [System.Management.Automation.Language.TypeConstraintAst] -and $n.Parent -isnot [System.Management.Automation.Language.ConvertExpressionAst] -and $n.Parent -isnot [System.Management.Automation.Language.CatchClauseAst] -and $n.Parent -isnot [System.Management.Automation.Language.TrapStatementAst]) }, $true)) {
        $tn = if ($n2 -is [System.Management.Automation.Language.ConvertExpressionAst]) { $n2.Type.TypeName } else { $n2.TypeName }
        if ($tn.FullName -ieq 'ordered') { continue }      # [ordered]@{ } is syntax, not a conversion
        Add-R3TypeRef $c $tn.FullName 'conversion' 'convert' '' $n2
    }
    foreach ($b2 in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.BinaryExpressionAst] -and $n.Operator -eq 'As' }, $true)) {
        if ($b2.Right -is [System.Management.Automation.Language.TypeExpressionAst]) { Add-R3TypeRef $c $b2.Right.TypeName.FullName 'conversion' 'convert' '' $b2 }
        else { Add-Site $b2 '-as' @("unknown:a conversion to the type given by $($b2.Right.Extent.Text), which this analysis cannot know") }
    }
    foreach ($at in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AttributeAst] }, $true)) { Add-R3TypeRef $c $at.TypeName.FullName 'attribute' 'attribute' '' $at }
    # a type passed as a value (an argument or an assignment) could be constructed by whatever receives it
    foreach ($te in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TypeExpressionAst] -and -not ($n.Parent -is [System.Management.Automation.Language.MemberExpressionAst] -and [object]::ReferenceEquals($n.Parent.Expression, $n)) -and -not ($n.Parent -is [System.Management.Automation.Language.BinaryExpressionAst] -and $n.Parent.Operator -in 'Is', 'IsNot', 'As' -and [object]::ReferenceEquals($n.Parent.Right, $n)) }, $true)) {
        Add-R3TypeRef $c $te.TypeName.FullName 'type value' 'value' '' $te
    }
    # Add-Type compiles C#: every constant string it is given (the -TypeDefinition text, positional or named, and any other
    # constant argument) is fingerprinted, whatever it declares or contains, and accepted only if it is a reviewed source
    foreach ($cm in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -and (R3-Canonical $c $n.GetCommandName()).Name -eq 'Add-Type' -and (R3-Canonical $c $n.GetCommandName()).Kind -eq 'name' }, $true)) {
        foreach ($el in @($cm.CommandElements | Select-Object -Skip 1)) {
            $sv = if ($el -is [System.Management.Automation.Language.CommandParameterAst]) { $el.Argument } else { $el }
            if ($null -eq $sv) { continue }
            $av = R3-AddTypeArg $sv
            if ($av.Dynamic) { continue }   # holds a variable, command or member access: listed by R3b (computed argument)
            if ($null -eq $av.Text) { Add-Site $cm 'Add-Type' @("unknown:an Add-Type argument computed from constants ($($sv.Extent.Text.Substring(0, [Math]::Min(60, $sv.Extent.Text.Length)))) that is not one constant text; R3 does not evaluate it, so it cannot be fingerprinted"); continue }
            $h = R3-Sha256Text $av.Text
            if (-not $script:R3ApprovedCSharp.ContainsKey($h)) { Add-Site $cm 'Add-Type' @("unknown:a constant Add-Type argument (sha256 $h) that is not one of the reviewed C# sources; R3 does not analyze C#, so only reviewed sources (R3ApprovedCSharp) are accepted") }
        }
    }
    foreach ($cm in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -and (R3-Canonical $c $n.GetCommandName()).Name -eq 'New-Object' -and (R3-Canonical $c $n.GetCommandName()).Kind -eq 'name' }, $true)) {
        $no = Get-R3NewObject $c $cm
        if ($no.Quiet) { continue }
        if ($no.Path) { Add-Site $cm "New-Object $($no.Type)" (Get-R3Classes $c $no.Path $cm) '' $no.Path; continue }
        Add-Site $cm "New-Object $($no.Type)" @("unknown:$($no.Why)")
    }
    foreach ($m in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and $n.Expression.Extent.Text -match '^\[(System\.)?IO\.Path\]$' -and $n.Member.Extent.Text -eq 'GetTempFileName' }, $true)) { Add-Site $m '[IO.Path]::GetTempFileName' @('unknown:creates a file in the system temp folder that is not recorded') }
    foreach ($cm in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -and (R3-Canonical $c $n.GetCommandName()).Name -eq 'New-TemporaryFile' }, $true)) { Add-Site $cm 'New-TemporaryFile' @('unknown:creates a file in the system temp folder that is not recorded') }
    foreach ($r in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FileRedirectionAst] }, $true)) { Add-Site $r 'redirection' @(Get-R3Classes $c $r.Location $r) '' $r.Location }
    return $sites
}
# A string value (so .Replace() is String.Replace): a string literal, [string], Get-Content -Raw, ReadAllText, or a
# variable all of whose sources are such
function R3-IsString($c, $e) {
    $e = R3-Unwrap $e
    if ($e -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $e -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { return $true }
    if ($e -is [System.Management.Automation.Language.CommandAst] -and $e.GetCommandName() -eq 'Get-Content' -and $e.Extent.Text -match '\s-Raw\b') { return $true }
    if ($e -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $e.Static -and $e.Expression.Extent.Text -match '^\[(System\.)?IO\.File\]$' -and $e.Member.Extent.Text -eq 'ReadAllText') { return $true }
    if ($e -is [System.Management.Automation.Language.VariableExpressionAst]) { $rs = @(Resolve-R3Var $c $e); return ($rs.Count -gt 0 -and @($rs | Where-Object { -not ($_.Kind -eq 'expr' -and (R3-IsString $c $_.Expr)) }).Count -eq 0) }
    return $false
}
# find through Invoke-Tool reads only: the executable variable is set only from Get-Command find (or ''), and the argument
# list holds no action that writes or runs something
function Test-R3FindCall($c, $cm, $al) {
    $fs = @(R3-Arr $c.Sources['findexe']); if (-not $fs.Count) { return 'FindExe is never set' }
    foreach ($s in $fs) { if (-not $s.Node -or $s.Node -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { return 'FindExe is set in a way this analysis cannot read' }; $t = $s.Node.Right.Extent.Text; if ($t -notmatch '^\s*if \(\$findCmd\) \{ \[string\]\$findCmd\.Source \} else \{ '''' \}\s*$') { return "FindExe is set from $t" } }
    foreach ($s in (R3-Arr $c.Sources['findcmd'])) { if ($s.Kind -ne 'expr' -or $s.Expr.Extent.Text -notmatch "^@\(Get-Command -Name 'find' -CommandType Application -ErrorAction SilentlyContinue\)\[0\]$") { return 'findCmd is set from something other than Get-Command find' } }
    $els = @(Get-R3ToolElements $c @($al) $cm)
    foreach ($e in $els) {
        if ($e.ContainsKey('Const') -and $e.Const -match '^-(delete|exec|execdir|ok|okdir|fprint|fprint0|fprintf|fls)$') { return "find with $($e.Const)" }
        if ($e.ContainsKey('Unknown')) { return 'find with an argument this analysis cannot read' }
        # a value that is not a traced absolute path could be an action such as -delete or -exec at run time
        if ($e.ContainsKey('Expr') -and -not $e.Abs) { return "find with the argument $($e.Expr.Extent.Text), which is not a traced absolute path (it could be an action such as -delete)" }
    }
    return $null
}
# A class is accepted if its requirement holds (see the table at the top)
function Test-R3Class($c, [string]$cls, [string]$op, $recorded) {
    switch -Regex ($cls) {
        '^(work-root|in-work|work-any|r1-root|in-r1)$' { return $null }
        '^no-create$' { return $null }
        '^discard$' { if ($op -eq 'redirection') { return $null }; return '$null as a path' }
        '^absent$' { if ($op -match '^(redirection)$') { return 'a missing parameter as a redirection target' }; return $null }
        '^(in-temp|below-temp):(.+)$' { if ($Matches[2] -eq '?') { return 'directly in the system temp folder without a variable that is recorded' }; if ($recorded -contains $Matches[2]) { return $null }; return "in the system temp folder, but `$$($Matches[2] -replace '@.*$', '') is never recorded with Add-HarnessObs in that scope" }
        '^(sib-temp|insib-temp):(.+):([^:]*)$' { $sv = $Matches[2]; $ss = $Matches[3]; if ($script:R3Suffixes -notcontains $ss) { return "a sibling (or something inside one) named with '$ss', which route R4 does not read" }; if ($recorded -contains $sv) { return $null }; return "a sibling of `$$($sv -replace '@.*$', ''), which is never recorded" }
        '^sib-r1:(.*)$' { if ($script:R3Suffixes -contains $Matches[1]) { return $null }; return "a sibling of a New-VoidTempFolder folder named with '$($Matches[1])', which route R4 does not read" }
        '^(hook|hookin):' { return $null }
        '^hooksib:.+:([^:]*)$' { if ($script:R3Suffixes -contains $Matches[1]) { return $null }; return "a hook moves its item to a name with '$($Matches[1])', which route R4 does not read" }
        '^temp-root$' { return 'the system temp folder itself' }
        '^abs-unknown$' { return 'an absolute path whose location is not known' }
        '^r1-object$' { return 'a New-VoidTempFolder result object used as a path' }
        default { return $(if ($cls -like 'unknown:*') { $cls.Substring(8) } else { "class $cls" }) }
    }
}
# Variables recorded with Add-HarnessObs <variable>, as name@scope (the same keys in-temp classes use)
function Get-R3Recorded($c) {
    @($c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-HarnessObs' -and $n.CommandElements.Count -ge 2 -and $n.CommandElements[1] -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object {
            $k = R3-VarKey $_.CommandElements[1]
            $sc = if ($k.Script) { 'root' } else { (R3-Scope $_).Key }
            # only the scope of the call counts: inside a function that does not assign the name itself, the name may be a
            # caller's local variable at run time (dynamic scoping), so it is not taken to be the script's variable
            "$($k.Name)@$sc"
        })
}
# Command invocations whose effect this analysis cannot see: dynamic calls, child processes, code loaded from other files.
# Script block literals called with & (and variables that only ever hold script block literals) are not opaque: their
# bodies are part of this file and are analyzed in place.
function Get-R3Opaque($c) {
    $res = New-Object System.Collections.Generic.List[object]
    # `using assembly` / `using module` and #Requires -Assembly / -Modules load code before the script runs
    foreach ($u in @($c.Ast.UsingStatements | Where-Object { $_.UsingStatementKind -in 'Assembly', 'Module' })) { $res.Add([pscustomobject]@{ Line = $u.Extent.StartLineNumber; Key = "root | using $($u.UsingStatementKind.ToString().ToLowerInvariant()) $($u.Name.Value)"; Text = $u.Extent.Text }) }
    if ($c.Ast.ScriptRequirements) { foreach ($ra in @($c.Ast.ScriptRequirements.RequiredAssemblies) + @($c.Ast.ScriptRequirements.RequiredModules | ForEach-Object { $_.Name })) { if ($ra) { $res.Add([pscustomobject]@{ Line = 1; Key = "root | #Requires $ra"; Text = "#Requires $ra" }) } } }
    # reflection: members that construct objects, load code or find types and members by name at run time
    foreach ($m in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.MemberExpressionAst] }, $true)) {
        $mn = $m.Member.Extent.Text
        $hit = ($m.Member -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -and $m -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) -or $script:R3ReflectionNames -contains $mn -or ($mn -eq 'GetType' -and $m -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $m.Arguments.Count)
        if ($hit) { $res.Add([pscustomobject]@{ Line = $m.Extent.StartLineNumber; Key = "$((R3-Scope $m).Key -replace ':\d+$', '') | reflection .$mn"; Text = $m.Extent.Text }) }
    }
    foreach ($cm in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $nm = $cm.GetCommandName()
        if (-not $nm) {
            $h = R3-Unwrap $cm.CommandElements[0]
            if ($h -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { continue }
            if ($h -is [System.Management.Automation.Language.VariableExpressionAst]) { $rs = @(Resolve-R3Var $c $h); if ($rs.Count -and @($rs | Where-Object { -not ($_.Kind -eq 'expr' -and (R3-Unwrap $_.Expr) -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) }).Count -eq 0) { continue } }
            $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | $($cm.InvocationOperator) $($h.Extent.Text)"; Text = $cm.Extent.Text }); continue
        }
        $cn = R3-Canonical $c $nm
        if ($cn.Kind -eq 'file') { continue }                          # a function of this file: its body is analyzed
        if ($cn.Kind -eq 'alias-file') { $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | alias $nm"; Text = $cm.Extent.Text }); continue }
        $rn = $cn.Name
        if ($rn -match '^(Start-Process|Start-Job|Start-ThreadJob|Invoke-Expression|Invoke-Command)$') { $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | $nm"; Text = $cm.Extent.Text }); continue }
        if ($script:R3Cmdlets.ContainsKey($rn) -or $rn -in 'New-TemporaryFile', 'New-Object' -or ($rn -eq 'Invoke-Tool' -and -not $cn.Qualified) -or ($script:R3Tools.ContainsKey(($nm -replace '^.*/', '')) -and -not $cn.Qualified -and -not $cn.Alias)) { continue }   # analyzed as creation sites
        if (-not $cn.Qualified -and -not $cn.Alias -and $c.Ext -contains $nm) { continue }  # functions of the dot-sourced files (code under test)
        # a cmdlet compiled from this file's own constant C# ([Cmdlet(Verb, "Noun")]): a stand-in of this file, listed with a
        # key that does not depend on whether the module is loaded at the time of the check
        if ($null -eq $c.FileCmdlets) { $null = Get-R3ClassText $c '' ''; $c.FileCmdlets = @(foreach ($src in $c.AddTypeSrcs) { foreach ($mm in [regex]::Matches($src, '\[Cmdlet\(\s*(?:Verbs\w+\.)?(\w+)\s*,\s*"(\w+)"')) { "$($mm.Groups[1].Value)-$($mm.Groups[2].Value)" } }) }
        if ($c.FileCmdlets -contains $rn) { $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | command $rn (a cmdlet compiled from this file's C#)"; Text = $cm.Extent.Text }); continue }
        # Add-Type loads or compiles code: it is quiet only as `Add-Type -TypeDefinition '<constant source>'` (that source is
        # the C# this file reviews; R3 does not analyze C#), optionally with -IgnoreWarnings (which only hides compiler
        # warnings); a computed source, an assembly path or name, referenced
        # assemblies or any other parameter is listed here
        if ($rn -eq 'Add-Type') { $ae = @($cm.CommandElements | Where-Object { -not ($_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'IgnoreWarnings' -and -not $_.Argument) }); if (-not ($ae.Count -eq 3 -and $ae[1] -is [System.Management.Automation.Language.CommandParameterAst] -and $ae[1].ParameterName -eq 'TypeDefinition' -and -not $ae[1].Argument -and $ae[2] -is [System.Management.Automation.Language.StringConstantExpressionAst])) { $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | command Add-Type (not a constant -TypeDefinition)"; Text = $cm.Extent.Text }) }; continue }
        # ForEach-Object <name> / -MemberName <name> calls that member on each input: listed when the name is computed, or is a
        # member that creates, changes, removes or invokes
        if ($rn -eq 'ForEach-Object') {
            $fe = @($cm.CommandElements | Select-Object -Skip 1); $mem = $null
            for ($q = 0; $q -lt $fe.Count; $q++) { if ($fe[$q] -is [System.Management.Automation.Language.CommandParameterAst] -and 'MemberName'.StartsWith($fe[$q].ParameterName, [StringComparison]::OrdinalIgnoreCase) -and $fe[$q].ParameterName.Length -ge 1) { $mem = if ($fe[$q].Argument) { $fe[$q].Argument } elseif ($q + 1 -lt $fe.Count) { $fe[$q + 1] } else { $null }; break } }
            if (-not $mem -and $fe.Count -and $fe[0] -isnot [System.Management.Automation.Language.CommandParameterAst] -and $fe[0] -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) { $mem = $fe[0] }
            if ($mem) { $mv = if ($mem -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $mem.Value } else { $null }; if ($null -eq $mv -or $script:R3MutatingMembers -contains $mv -or $script:R3ReflectionNames -contains $mv) { $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | ForEach-Object -MemberName $($mem.Extent.Text)"; Text = $cm.Extent.Text }); continue } }
        }
        if ($script:R3QuietCmdlets.ContainsKey($rn)) {
            $bad = @($cm.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | Where-Object { $pn = $_.ParameterName; @($script:R3QuietCmdlets[$rn] | Where-Object { $_.StartsWith($pn, [StringComparison]::OrdinalIgnoreCase) }).Count })
            $splat = @($cm.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.VariableExpressionAst] -and $_.Splatted })
            if (-not $bad.Count -and (-not $splat.Count -or -not $script:R3QuietCmdlets[$rn].Count)) { continue }
        }
        if ($rn -eq 'Remove-Item') { $p0 = @($cm.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] })[0]; if ($p0 -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $p0.Value -match $script:R3QuietProviders) { continue } }
        $gc = Get-Command -Name $rn -ErrorAction Ignore | Select-Object -First 1
        $res.Add([pscustomobject]@{ Line = $cm.Extent.StartLineNumber; Key = "$((R3-Scope $cm).Key -replace ':\d+$', '') | command $nm ($(if ($gc) { $gc.CommandType } else { 'not found' }))"; Text = $cm.Extent.Text })
    }
    foreach ($m in $c.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and $n.Expression.Extent.Text -match '^\[(System\.)?Diagnostics\.Process\]$' -and $n.Member.Extent.Text -eq 'Start' }, $true)) {
        $res.Add([pscustomobject]@{ Line = $m.Extent.StartLineNumber; Key = "$((R3-Scope $m).Key -replace ':\d+$', '') | Process.Start($($m.Arguments[0].Extent.Text))"; Text = $m.Extent.Text })
    }
    return $res
}
# The files this script dot-sources (code under test): their functions are called but not analyzed here, and the
# variables they set at script level are treated as unknown.
$r3ExtFiles = @((Join-Path $here '../app/LioEngine.ps1'), $helpers, $guardFile) | Where-Object { $_ -and [IO.File]::Exists($_) }
# only functions defined in those files, or in other files under the same source folder that they load; functions of
# installed modules are not code under test and are listed as invocations R3 cannot see into
$r3SrcRoot = [IO.Path]::GetFullPath((Join-Path $here '..')).TrimEnd('/')
$r3ExtFns = @(Get-Command -CommandType Function | Where-Object { $f = $_.ScriptBlock.File; $f -and $f -ne $PSCommandPath -and ($r3ExtFiles -contains $f -or $f.StartsWith($r3SrcRoot + '/')) } | ForEach-Object Name)
$r3ExtVars = @(foreach ($f in $r3ExtFiles) { [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$null).FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | Where-Object { (R3-Scope $_).Kind -eq 'root' -or $_.Left.VariablePath.UserPath -match '^(script|global):' } | ForEach-Object { $_.Left.VariablePath.UserPath -replace '^(script|global):', '' } }) | Select-Object -Unique
$r3c = New-R3Context $selfAst9 $r3ExtFns $r3ExtVars
$r3Sites = @(Get-R3Sites $r3c); $r3Rec = @(Get-R3Recorded $r3c)
$r3SiteBad = @(foreach ($s in $r3Sites) {
        $why = if (-not $s.Classes.Count) { @('no class') } else { @($s.Classes | ForEach-Object { Test-R3Class $r3c $_ $s.Op $r3Rec } | Where-Object { $_ } | Select-Object -Unique) }
        if ($why.Count) { "line $($s.Line) $($s.Op): $($why -join '; ')" } })
T ($r3Sites.Count -ge 150 -and $r3SiteBad.Count -eq 0) "L9 route R3a (creation-route analysis of this file): all $($r3Sites.Count) creation sites trace to accepted path classes - nothing unclassified, every temp-folder item recorded, every sibling name one route R4 reads ($($r3SiteBad -join ' || '))"
$out.Add("INFO  L9 R3 classes: $(@($r3Sites | ForEach-Object { $_.Classes } | ForEach-Object { $_ -replace ':.*$', '' } | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', ')")
# Invocations whose effects this analysis cannot see. The list is exact: a new one, or a missing one, fails the check.
$r3OpaqueWant = [ordered]@{
    'fn:Invoke-Tool | Process.Start($psi)'                                         = @(1, "Invoke-Tool's own process start; every call of Invoke-Tool is analyzed as a creation site (a known coreutils tool and its arguments, or read-only find)")
    'root | Dot Join-Path $here ''../app/LioEngine.ps1'''                          = @(1, 'the engine (code under test): routes R1, R2, R5 and R6 cover what it creates at run time')
    'root | Dot $helpers'                                                          = @(1, 'the helpers and the guard (code under test): routes R1, R2, R5 and R6')
    'fn:New-VoidTempFolder | Ampersand $script:RealNewVoidTempFolder'              = @(1, 'the real New-VoidTempFolder (code under test): route R1 records every folder it returns')
    'fn:New-VoidProtectedDirectory | Ampersand $script:RealNewVoidProtectedDirectory' = @(1, 'the real New-VoidProtectedDirectory (code under test): route R2 records every attempt before it is made')
    'sb | Ampersand $realAttr'                                                     = @(2, 'the saved original of a guard function (code under test)')
    'sb | Ampersand $realGetLioLocalUserState'                                     = @(2, 'the saved original of an engine function (code under test)')
    'sb | Ampersand $realNpd'                                                      = @(1, 'the saved original of New-VoidProtectedDirectory (code under test): route R2')
    'sb | Ampersand $script:cs.Swap'                                               = @(1, 'a test hook script block written in this file (its body is analyzed where it is written)')
    'sb | Ampersand $script:os.Swap'                                               = @(1, 'a test hook script block written in this file (its body is analyzed where it is written)')
    'root | Ampersand $c.Run'                                                      = @(1, 'script blocks written in this file in the L4 case table (their bodies are analyzed where they are written)')
    'fn:Invoke-Run | Dot [scriptblock]::Create($script:VoidProxyText)'             = @(1, 'the generated report proxy: route R5')
    'fn:Get-RunningSteps | Ampersand Convert-GhIf (Get-StepIf $steps[$i])'         = @(1, 'a workflow condition compiled to a script block (characters restricted by Convert-GhIf): NOT analyzed')
    'root | command Import-Module (Cmdlet)'                                        = @(1, 'loads the LocalAccounts cmdlets from their (already loaded) assembly: NOT analyzed')
    'root | Ampersand $Pwsh'                                                       = @(3, 'a child PowerShell process: NOT analyzed by R3')
    'root | Process.Start($psi)'                                                   = @(1, 'a child PowerShell process: NOT analyzed by R3')
    'fn:Invoke-GateRun | Process.Start($psi)'                                      = @(1, 'a child PowerShell process: NOT analyzed by R3')
    'fn:Invoke-RunBlock | Process.Start($psi)'                                     = @(1, 'a child PowerShell process: NOT analyzed by R3')
    'root | Process.Start($psi6)'                                                  = @(1, 'the L6 bash racer: NOT analyzed by R3')
    'fn:Get-R3AcceleratorMap | reflection .GetType'                                = @(1, 'R3d finds the type accelerator table (to read it); constructs nothing')
    'fn:Get-R3AcceleratorMap | reflection .GetProperty'                            = @(1, 'R3d reads the current type accelerator table; constructs nothing')
    'root | command Add-Type (not a constant -TypeDefinition)'                      = @(1, 'the layout check compiles the guard''s own C# under other type names (code under test): NOT analyzed')
    'root | command Get-LocalUser (a cmdlet compiled from this file''s C#)'          = @(2, 'the fake Get-LocalUser of H2/H7 (GetLocalUserCommand, this file''s C#; R3 does not analyze C#): NOT analyzed')
    'sb | command Get-LocalUser (a cmdlet compiled from this file''s C#)'            = @(2, 'the same fake Get-LocalUser, called from script blocks of this file: NOT analyzed')
    'fn:Test-R3FileTypeIL | reflection .GetConstructors'                           = @(1, 'R3d reads the constructors of the reviewed file types to compare their IL; constructs nothing')
    'fn:Test-R3FileTypeIL | reflection .ResolveMethod'                             = @(1, 'R3d resolves the methods those constructors call (to compare with the review); invokes nothing')
    'fn:Get-R3OpCodes | reflection .GetFields'                                     = @(1, 'R3d reads the IL opcode table (to decode the code under test''s IL); constructs nothing')
    'fn:Get-R3ILText | reflection .ResolveMember'                                  = @(1, 'R3d names the members an IL instruction refers to (to compare with the guard''s source); invokes nothing')
    'fn:R3-TypeShape | reflection .GetFields'                                      = @(1, 'R3d lists the fields of the code under test''s types (to compare with the guard''s source); constructs nothing')
    'fn:R3-TypeShape | reflection .GetMethods'                                     = @(1, 'R3d lists the methods of the code under test''s types (to compare with the guard''s source); invokes nothing')
    'fn:R3-TypeShape | reflection .GetConstructors'                                = @(1, 'R3d lists the constructors of the code under test''s types (to compare with the guard''s source); constructs nothing')
    'fn:R3-TypeShape | reflection .GetProperties'                                  = @(1, 'R3d lists the properties of the code under test''s types (to compare with the guard''s source); invokes nothing')
    'fn:Test-R3CompilerTypeShape | reflection .GetFields'                          = @(1, 'R3d lists the fields of a compiler-added type (7.3.12 exception; to compare with the known shape); constructs nothing')
    'fn:Test-R3CompilerTypeShape | reflection .GetMethods'                         = @(1, 'R3d lists the methods of a compiler-added type (to confirm it has none); invokes nothing')
    'fn:Test-R3CompilerTypeShape | reflection .GetProperties'                      = @(1, 'R3d lists the properties of a compiler-added type (to confirm it has none); invokes nothing')
    'fn:Test-R3CompilerTypeShape | reflection .GetConstructors'                    = @(1, 'R3d reads the one constructor of a compiler-added type to compare its IL; constructs nothing')
    'fn:Test-R3CompilerTypeShape | reflection .ResolveMethod'                      = @(1, 'R3d resolves the method that constructor calls (must be System.Attribute''s constructor); invokes nothing')
    'root | command New-Variable (Cmdlet)'                                         = @(1, 'the layout check makes the constant variable R3LayoutRef (R3d''s reference record); creates no file')
}
$r3OpaqueHave = @{}; foreach ($o in @(Get-R3Opaque $r3c)) { $r3OpaqueHave[$o.Key] = 1 + [int]$r3OpaqueHave[$o.Key] }
$r3OpaqueDiff = @(foreach ($k in @($r3OpaqueWant.Keys) + @($r3OpaqueHave.Keys) | Select-Object -Unique) { $w = if ($r3OpaqueWant.Contains($k)) { $r3OpaqueWant[$k][0] } else { 0 }; $h = [int]$r3OpaqueHave[$k]; if ($w -ne $h) { "$k (expected $w, found $h)" } })
T ($r3OpaqueDiff.Count -eq 0) "L9 route R3b: apart from creation sites, functions of this file and of the dot-sourced files, and built-in cmdlets on the quiet list, the invocations in this file are exactly the $(@($r3OpaqueWant.Values | ForEach-Object { $_[0] } | Measure-Object -Sum).Sum) listed ones (code under test, generated proxy, child processes, one module load) - nothing new and nothing missing ($($r3OpaqueDiff -join '; '))"
foreach ($k in $r3OpaqueWant.Keys) { if ($r3OpaqueWant[$k][1] -match 'NOT analyzed') { $out.Add("INFO  L9 R3 not analyzed: $k - $($r3OpaqueWant[$k][1])") } }
# R3c, run time, supplementary only: for a site whose target is a plain variable read at script level with exactly one
# static class, the value that variable holds NOW must be of that class. It sees only the last value of script-level
# variables; locals, parameters, earlier values and values passed to functions are not seen, so it can find a mistake
# in the static analysis but never makes a site pass - R3a decides.
function Test-R3Runtime($Sites, [scriptblock]$GetValue, [string]$Work, [string]$TempRoot, $R1, $Recorded) {
    foreach ($s in $Sites) {
        $t = $s.Target
        if ($t -isnot [System.Management.Automation.Language.VariableExpressionAst] -or (R3-Scope $t).Kind -ne 'root' -or @($s.Classes).Count -ne 1) { continue }
        $cls = @($s.Classes)[0]; $v = & $GetValue ($t.VariablePath.UserPath -replace '^script:', '')
        if ($v -isnot [string] -or -not $v.StartsWith('/')) { continue }
        $ok = switch -Regex ($cls) {
            '^work-root$' { $v -eq $Work } '^in-work$' { $v.StartsWith($Work + '/') } '^work-any$' { $v -eq $Work -or $v.StartsWith($Work + '/') }
            '^r1-root$' { @($R1) -contains $v } '^in-r1$' { @($R1 | Where-Object { $v.StartsWith($_ + '/') }).Count -gt 0 }
            '^in-temp:' { [IO.Path]::GetDirectoryName($v) -eq $TempRoot -and @($Recorded) -contains $v }
            default { $true } }
        if (-not $ok) { "line $($s.Line): `$$($t.VariablePath.UserPath) = $v, but the analysis says $cls" }
    }
}
$r3Rt = @(Test-R3Runtime @($r3Sites | Where-Object { $_.Op -ne 'redirection' }) { param($n) Get-Variable -Scope Script -Name $n -ValueOnly -ErrorAction Ignore } $work $script:TempRoot9 @($script:R1Results) $rec9)
T ($r3Rt.Count -eq 0) "L9 route R3c (run time, supplementary): every script-level variable a site uses still holds a path of the class the analysis gave it ($($r3Rt -join '; '))"
# R3d, run time: the types the file names (constructor calls, static members, conversions, attributes, type values) are
# the types the analysis assumed - one definition each, from a trusted framework assembly, or a reviewed type this file or
# the code under test compiles. Checked in this process now, after the code under test and this file's Add-Type types
# are loaded.
# R3d's bracketed generic form (PowerShell 7.3.12 cannot read Func[byte[],int]): exact results, and it never names another type
$bgCases = [ordered]@{ 'Func[byte[],int]' = 'Func[[byte[]],[int]]'; 'System.Collections.Generic.List[string]' = 'System.Collections.Generic.List[[string]]'; 'byte[]' = $null; 'int' = $null; 'string[,]' = $null; 'System.Collections.Generic.List[string][]' = $null; 'A[B[C[]],D]' = 'A[[B[[C[]]]],[D]]'; 'X[' = $null }
$bgBad = @(foreach ($k in $bgCases.Keys) { $g = ConvertTo-R3BracketedGeneric $k; if ("$g" -cne "$($bgCases[$k])") { "$k -> $g (expected $($bgCases[$k]))" } })
T ($bgBad.Count -eq 0) "R3d-G1 the bracketed generic form is exact, and is not produced for arrays of generics, non-generic names or malformed names ($($bgBad -join '; '))"
# R3d's exception for the two types PowerShell 7.3.12's compiler adds: positive and negative cases (nothing is compiled here)
$kcE = 'Microsoft.CodeAnalysis.EmbeddedAttribute'; $kcR = 'System.Runtime.CompilerServices.RefSafetyRulesAttribute'
$kcWantList = @($script:R3LayoutDeclared); $kcWant = R3-SortedText $kcWantList
$kcRef = Get-Variable -Name R3LayoutRef -Scope Script -ValueOnly -ErrorAction Ignore
$kcAsm = if ($kcRef) { $kcRef.Item1 } else { $null }
$kcV73 = [version]'7.3.12'; $kcV74 = [version]'7.4.6'
$kcCore = [System.Attribute].Assembly; $kcPub = @($kcCore.GetTypes() | Where-Object { $_.FullName -ceq $kcR })[0]; $kcFlags = @($kcCore.GetTypes() | Where-Object { $_.FullName -ceq 'System.FlagsAttribute' })[0]
$kcNo = { param($d, $a, $v) [bool](Test-R3DeclaredSet @($d) $a $v $kcWant) }
T (-not (& $kcNo $kcWantList $kcAsm $PSVersionTable.PSVersion)) 'R3d-K0 the reviewed set alone is accepted (no compiler types)'
if ($PSVersionTable.PSVersion -eq $kcV73 -and $kcAsm) {
    $kcReal = @($kcAsm.GetTypes() | Where-Object { -not ($_.FullName.Contains('<')) } | ForEach-Object FullName)
    T (@($kcReal) -ccontains $kcE -and @($kcReal) -ccontains $kcR -and -not (& $kcNo $kcReal $kcAsm $kcV73)) "R3d-K1 on PowerShell 7.3.12 the reference assembly's real $kcE and $kcR (shape, attributes, fields, constructor and IL checked) are accepted with the reviewed set"
    T ((& $kcNo $kcReal $kcAsm $kcV74)) 'R3d-K2 the same two real types are refused when the version is not 7.3.12'
    T ((& $kcNo @($kcWantList + $kcE) $kcAsm $kcV73)) "R3d-K3 only $kcE (missing $kcR) is refused"
    T ((& $kcNo @($kcWantList + $kcR) $kcAsm $kcV73)) "R3d-K4 only $kcR (missing $kcE) is refused"
} else { $out.Add("NOTE  R3d-K1..K4 need the real compiler types, which only PowerShell 7.3.12 adds; this is $($PSVersionTable.PSVersion), whose compiler adds none") }
T ((& $kcNo @($kcWantList + $kcE + $kcR) $kcAsm $kcV74)) 'R3d-K5 the two names on PowerShell 7.4.6 are refused (the exception is for 7.3.12 only)'
T ((& $kcNo @($kcWantList + $kcE + $kcR + 'Contoso.Extra') $kcAsm $kcV73)) 'R3d-K6 an unexpected extra type with the two compiler types is refused'
T ((& $kcNo @($kcWantList + 'Contoso.Extra') $kcAsm $kcV73)) 'R3d-K7 an unexpected extra type alone is refused'
T ((& $kcNo @($kcWantList | Select-Object -Skip 1) $kcAsm $kcV73) -and (& $kcNo @(@($kcWantList | Select-Object -Skip 1) + $kcE + $kcR) $kcAsm $kcV73)) 'R3d-K8 a reviewed type missing is refused (with or without the compiler types)'
T ((& $kcNo @($kcWantList + $kcE + $kcE + $kcR) $kcAsm $kcV73) -and (& $kcNo @($kcWantList + $kcE + $kcR + $kcR) $kcAsm $kcV73) -and (& $kcNo @($kcWantList + $kcWantList[0]) $kcAsm $kcV73)) 'R3d-K9 a duplicate (either compiler type twice, or a reviewed type twice) is refused'
T ((& $kcNo @($kcWantList + $kcE + $kcR + 'Microsoft.CodeAnalysis.NullableAttribute') $kcAsm $kcV73) -and (& $kcNo @($kcWantList + $kcE + $kcR + 'System.Runtime.CompilerServices.IsReadOnlyAttribute') $kcAsm $kcV73) -and (& $kcNo @($kcWantList + 'System.Runtime.CompilerServices.NullableContextAttribute') $kcAsm $kcV73)) 'R3d-K10 unrelated compiler-generated types (NullableAttribute, IsReadOnlyAttribute, NullableContextAttribute) are refused'
T ($kcFlags -and [bool](Test-R3CompilerTypeShape $kcE $kcFlags) -and [bool](Test-R3CompilerTypeShape 'Contoso.Other' $kcFlags)) 'R3d-K13 a type of another name or shape (System.FlagsAttribute: public, not compiler-generated) is refused by the shape check'
if ($PSVersionTable.PSVersion -eq $kcV73 -and $kcAsm) { $kcRT = @($kcAsm.GetTypes() | Where-Object { $_.FullName -ceq $kcR })[0]; $kcET = @($kcAsm.GetTypes() | Where-Object { $_.FullName -ceq $kcE })[0]
    T (-not (Test-R3CompilerTypeShape $kcE $kcET) -and -not (Test-R3CompilerTypeShape $kcR $kcRT)) "R3d-K14 each real compiler type passes its own shape check on 7.3.12 ($kcE; $kcR)"
    T ([bool](Test-R3CompilerTypeShape $kcE $kcRT) -and [bool](Test-R3CompilerTypeShape $kcR $kcET)) 'R3d-K15 each real compiler type is refused under the other one''s expected shape' }
T ((& $kcNo @($kcWantList + $kcE + $kcR) $kcCore $kcV73)) 'R3d-K11 the two names in an assembly that does not declare them are refused'
if ($kcPub -and $kcPub.IsPublic) {
    T ([bool](Test-R3CompilerTypeShape $kcR $kcPub)) "R3d-K12 a public framework $kcR (wrong shape, other assembly) is refused even on 7.3.12"
} else { $out.Add("NOTE  R3d-K12 needs the framework's public RefSafetyRulesAttribute (.NET 8, PowerShell 7.4); not present on $($PSVersionTable.PSVersion)") }
$r3Ids = @(Test-R3TypeIdentity $r3c $r3c.TypeRefs)
T ($r3Ids.Count -eq 0) "L9 route R3d (run time): each of the $(@($r3c.TypeRefs | ForEach-Object { "$($_.Name)|$($_.Kind)" } | Select-Object -Unique).Count) recorded type names resolves one way only, to one loaded definition with the expected full name, of the kind the analysis assumed; every loaded assembly's types and the accelerator table were read, and the set of loaded assemblies was the same before and after the check (passes: $script:R3dRounds) ($($r3Ids -join '; '))"
$out.Add('INFO  L9 R3 limits: only this file is analyzed; calls to functions of the dot-sourced files are not followed (their script-level variables count as unknown); child processes, generated script blocks and the module load are listed above, not followed; the quiet-cmdlet list, the reviewed static members and the reviewed constructor and conversion types are judgements written into this file; R3d checks type identity at this point of the run only (an assembly loaded later, or a collectible load context already unloaded, is not seen); every constant Add-Type argument is accepted by reviewed fingerprint only (R3 does not analyze C#); the code under test''s types are compared with the layout check''s copy of the guard''s source, and that source must match the reviewed fingerprint written in this file (a change to the guard''s C# is refused until reviewed); the compiler-generated types of the reference (names with <) are compared by shape, not pinned by name; aliases are resolved as this PowerShell session defines them; a hook script block handed to code in another file may see that code''s local variables (dynamic scoping), which this analysis cannot know; the contents of a recorded item or R1 folder are not tracked one by one; where a site is reached at run time (flow) is not checked, only what it can create')
$r4Bad = @(foreach ($p9 in $rec9) { if ([IO.Path]::GetDirectoryName($p9) -ne $script:TempRoot9) { continue }; foreach ($s9 in "$p9-orig", "$p9-moved", "$p9-old") { if ($rec9 -notcontains $s9) { $st4 = Get-L9Stat $s9; if ($st4.Meta) { $s9 } elseif (-not $st4.Absent) { "$s9 ($($st4.State))" } } } })
T ($r4Bad.Count -eq 0) "L9 route R4 (test hooks that move or replace a recorded item): no name P-orig, P-moved or P-old next to a recorded item exists unrecorded (each read by that exact name; nothing listed) ($($r4Bad -join ', '))"
$r5Want = @(@($script:ProxyObs | Where-Object { $_.Kind -eq 'created-by-proxy' } | ForEach-Object { $_.Path }) + @($script:RunFiles) | Where-Object { $_ -and -not ($_ -eq $work -or $_.StartsWith($work + '/')) } | Select-Object -Unique)
$r5Bad = @($r5Want | Where-Object { $rf9 = $_; @($script:HarnessObs | Where-Object { $_.Path -eq $rf9 -and $_.Role -eq 'report-file' }).Count -eq 0 })
T ($r5Bad.Count -eq 0) "L9 route R5 (compatibility reports): all $($r5Want.Count) report files written outside the work folder are recorded as report-file ($($r5Bad -join ', '))"
T ($script:HarnessObs.Count -ge 1 -and $script:HarnessObs[0].Path -eq $work -and $script:HarnessObs[0].Role -eq 'work-folder') "L9 route R6 (everything else): the work folder is the first recorded path, and everything else this run makes is inside it ($work)"
$out.Add('NOTE  L9 the harness deletes nothing it made. Before removing any path listed above, check it by hand.')
$out | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:hPasses passed, $script:hFails failed"
if ($script:hFails) { exit 1 }
exit 0
