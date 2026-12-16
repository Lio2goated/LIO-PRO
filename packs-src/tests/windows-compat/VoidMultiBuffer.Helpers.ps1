# Helpers for Test-VoidMultiBuffer.ps1 (Windows) and test-multibuffer-logic.ps1 (any system). Loading this file changes
# nothing: it only defines the test-only C# source and functions. Requires lib/IsolationGuard.ps1 to be loaded first
# (the listing code under test is [VoidSafeTree]::ReadDirBatches and ParseDirBuffer from the guard, unchanged).
#
# What is tested, and how. WinList (private, in the guard) lists a folder by calling ReadDirBatches with a fetch that
# calls GetFileInformationByHandleEx on the folder's open handle: the first call with FileIdBothDirectoryRestartInfo,
# every later call with FileIdBothDirectoryInfo. This test builds the SAME fetch over its own handle (Source) and calls
# the guard's public ReadDirBatches with it, so real Windows buffers go through the real parser. A wrapper (Fetcher)
# counts the buffers and, when asked, fails after a given number of good buffers. WinList itself is then exercised by
# the cleanup (Remove-VoidTree lists the 2,000-file folder through WinList and must remove all of it).

$script:VoidMultiBufferSource = @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

// Test-only helper for windows-compat/Test-VoidMultiBuffer.ps1; never part of IsolationGuard.ps1. C# 5 (Windows PowerShell 5.1).
public static class VoidMultiBufferTest
{
    const uint FILE_LIST_DIRECTORY = 0x1, FILE_READ_ATTRIBUTES = 0x80, SYNCHRONIZE = 0x100000;
    const uint FILE_SHARE_READ = 0x1, FILE_SHARE_WRITE = 0x2, FILE_SHARE_DELETE = 0x4, OPEN_EXISTING = 3;
    const uint FILE_FLAG_BACKUP_SEMANTICS = 0x02000000, FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;
    // The same information classes WinList uses
    public const int FileIdBothDirectoryInfoClass = 10, FileIdBothDirectoryRestartInfoClass = 11;
    // Offset of FileNameLength in a FILE_ID_BOTH_DIR_INFO record (the guard's DirNameLen; checked by the logic test)
    public const int NameLengthOffset = 60;

    [StructLayout(LayoutKind.Sequential)]
    public struct Info { public uint Attr; public uint C1, C2, A1, A2, W1, W2; public uint Vol, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info info);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetFileInformationByHandleEx(SafeFileHandle h, int cls, byte[] buf, uint size);

    // The folder opened as itself (a link is never followed), for listing only. Without FILE_SHARE_DELETE it cannot be
    // deleted, renamed or moved while this handle is open.
    public static SafeFileHandle OpenFolder(string path)
    {
        SafeFileHandle h = CreateFileW(path, FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES | SYNCHRONIZE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero);
        int e = Marshal.GetLastWin32Error();
        if (h.IsInvalid) { h.Dispose(); throw new IOException(path + " could not be opened (Windows error " + e + ")"); }
        return h;
    }
    public static Info InfoOf(SafeFileHandle h)
    {
        Info i;
        if (!GetFileInformationByHandle(h, out i)) throw new IOException("GetFileInformationByHandle failed (Windows error " + Marshal.GetLastWin32Error() + ")");
        return i;
    }
    // The separate route: one file opened by its own path (as itself, never followed, read attributes only), its volume
    // serial and file index read with GetFileInformationByHandle, in ParseDirBuffer's format <volume X8>:<file ID X16>.
    public static string IdOfPath(string path, out uint attr)
    {
        using (SafeFileHandle h = CreateFileW(path, FILE_READ_ATTRIBUTES | SYNCHRONIZE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero))
        {
            int e = Marshal.GetLastWin32Error();
            if (h.IsInvalid) throw new IOException(path + " could not be opened (Windows error " + e + ")");
            Info i = InfoOf(h);
            attr = i.Attr;
            return i.Vol.ToString("X8") + ":" + ((((ulong)i.IndexHigh) << 32) | i.IndexLow).ToString("X16");
        }
    }

    // WinList's fetch, over this test's own handle: the first call restarts the listing, later calls continue it.
    // Returns 0, or the Windows error code (18 = no more files; -1 when Windows gave none).
    public sealed class Source
    {
        readonly SafeFileHandle h;
        int cls = FileIdBothDirectoryRestartInfoClass;
        public Source(SafeFileHandle handle) { h = handle; }
        public int Fetch(byte[] b)
        {
            bool ok = GetFileInformationByHandleEx(h, cls, b, (uint)b.Length);
            int err = ok ? 0 : Marshal.GetLastWin32Error();
            cls = FileIdBothDirectoryInfoClass;
            return ok ? 0 : (err == 0 ? -1 : err);
        }
        public Func<byte[], int> AsFunc() { return new Func<byte[], int>(Fetch); }
    }

    // Wraps a fetch: counts calls and good buffers and, once FailAfter good buffers have been delivered (FailAfter >= 0),
    // fails: Throw -> an exception; Corrupt -> the next buffer is read for real, then its first record gets an odd name
    // length; otherwise -> FailCode (a Windows error) is returned without reading.
    public sealed class Fetcher
    {
        readonly Func<byte[], int> inner;
        public int Calls, Good, FailAfter = -1, FailCode = 5;
        public bool Throw, Corrupt, Failed;
        public Fetcher(Func<byte[], int> source) { inner = source; }
        public int Fetch(byte[] b)
        {
            Calls++;
            bool fail = FailAfter >= 0 && Good >= FailAfter;
            if (fail && Throw) { Failed = true; throw new IOException("simulated failure after " + Good + " good buffer(s)"); }
            if (fail && !Corrupt) { Failed = true; return FailCode; }
            int r = inner(b);
            if (r != 0) return r;
            if (fail && Corrupt) { Failed = true; BitConverter.GetBytes((uint)3).CopyTo(b, NameLengthOffset); return 0; }
            Good++;
            return 0;
        }
        public Func<byte[], int> AsFunc() { return new Func<byte[], int>(Fetch); }
    }
}
'@

function Initialize-VoidMultiBufferHelper {
    try { if (-not ('VoidMultiBufferTest' -as [type])) { Add-Type -TypeDefinition $script:VoidMultiBufferSource -ErrorAction Stop }; return $null }
    catch { return "the test helper could not be compiled ($($_.Exception.Message))" }
}

# Lists through the guard's ReadDirBatches with $Source (a Func[byte[],int]) wrapped in a Fetcher. The three lists are
# filled with a sentinel first, so an emptied list proves ReadDirBatches cleared it. Returns what happened.
function Invoke-VoidListing($Source, [uint32]$Vol, [int]$Max = -1, [int]$FailAfter = -1, [int]$FailCode = 5, [switch]$Throw, [switch]$Corrupt) {
    if ($Max -lt 0) { $Max = [VoidSafeTree]::MaxDirBatches }
    $f = [VoidMultiBufferTest+Fetcher]::new($Source)
    $f.FailAfter = $FailAfter; $f.FailCode = $FailCode; $f.Throw = [bool]$Throw; $f.Corrupt = [bool]$Corrupt
    $n = New-Object 'System.Collections.Generic.List[string]'; $a = New-Object 'System.Collections.Generic.List[uint32]'; $d = New-Object 'System.Collections.Generic.List[string]'
    $n.Add('sentinel-not-cleared'); $a.Add([uint32]::MaxValue); $d.Add('sentinel-not-cleared')
    $r = @{ Problem = $null; Exception = $null }
    try { $r.Problem = [VoidSafeTree]::ReadDirBatches($f.AsFunc(), $Vol, $Max, $n, $a, $d) } catch { $r.Exception = $_.Exception.GetType().Name + ': ' + $_.Exception.Message }
    $r.Names = @($n); $r.Attrs = @($a); $r.Ids = @($d); $r.Calls = $f.Calls; $r.Good = $f.Good; $r.Failed = $f.Failed
    return $r
}

# True when every list is empty (no sentinel left, no partial result)
function Test-VoidListingEmpty($R) { return ($R.Names.Count -eq 0 -and $R.Attrs.Count -eq 0 -and $R.Ids.Count -eq 0) }

# name -> "attr|id" for a listing result
function ConvertTo-VoidListingMap($R) {
    $m = @{}
    for ($i = 0; $i -lt $R.Names.Count; $i++) { $m[$R.Names[$i]] = "$($R.Attrs[$i])|$($R.Ids[$i])" }
    return $m
}

# The separate route on Windows: names from [IO.Directory]::GetFileSystemEntries (FindFirstFileEx), then each item
# opened on its own (VoidMultiBufferTest::IdOfPath) for its attributes and file ID. name -> "attr|id".
function Get-VoidSeparateListing([string]$Folder) {
    $m = @{}
    foreach ($p in [IO.Directory]::GetFileSystemEntries($Folder)) {
        $attr = [uint32]0
        $id = [VoidMultiBufferTest]::IdOfPath($p, [ref]$attr)
        $m[[IO.Path]::GetFileName($p)] = "$attr|$id"
    }
    return $m
}

# Differences between two name -> value maps (at most 5 shown); empty when they are identical
function Compare-VoidListingMap($A, $B) {
    $diff = @()
    foreach ($k in $A.Keys) { if (-not $B.ContainsKey($k)) { $diff += "only in the listing: $k" } elseif ($A[$k] -cne $B[$k]) { $diff += "${k}: listing $($A[$k]), separate route $($B[$k])" } }
    foreach ($k in $B.Keys) { if (-not $A.ContainsKey($k)) { $diff += "only in the separate route: $k" } }
    return @($diff | Select-Object -First 5)
}

# The 2,000 test file names: exactly 100 characters each, all different
function Get-VoidMultiBufferNames([int]$Count = 2000) {
    return @(for ($i = 1; $i -le $Count; $i++) { $s = 'mb-{0:D4}-' -f $i; $s + ('x' * (100 - $s.Length)) })
}
