<#
  Logic tests for the Windows multi-buffer listing test (windows-compat/Test-VoidMultiBuffer.ps1 and
  VoidMultiBuffer.Helpers.ps1). PowerShell 7.3 or later, any system; nothing on Windows is touched or simulated beyond
  synthetic listing buffers held in memory. It proves the TEST's own logic; whether real Windows behaves the same is
  only shown by running Test-VoidMultiBuffer.ps1 on Windows 10 and 11 (NOT TESTED until then).

    pwsh -NoProfile -File packs-src/tests/test-multibuffer-logic.ps1

  Creates nothing on disk except what Add-Type needs to compile in memory.
#>
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
. (Join-Path $here 'lib/IsolationGuard.ps1')
. (Join-Path $here 'windows-compat/VoidMultiBuffer.Helpers.ps1')
$pass = 0; $fail = 0
function T($ok, [string]$msg) { if ($ok) { $script:pass++; "PASS  $msg" } else { $script:fail++; "FAIL  $msg" } }

$n0 = Initialize-VoidNative
T (-not $n0) "the guard's native helper loads on this system ($n0)"
$h0 = Initialize-VoidMultiBufferHelper
T (-not $h0) "the test helper compiles ($h0)"

# ---- the test helper is C# 5 (what Windows PowerShell 5.1 compiles), as the harness checks the guard's helper
$cs5 = @()
try {
    $po = [Microsoft.CodeAnalysis.CSharp.CSharpParseOptions]::new([Microsoft.CodeAnalysis.CSharp.LanguageVersion]::CSharp5)
    $tree = [Microsoft.CodeAnalysis.CSharp.SyntaxFactory]::ParseSyntaxTree($script:VoidMultiBufferSource, $po, '', $null)
    $refs = [Microsoft.CodeAnalysis.MetadataReference[]]@([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { -not $_.IsDynamic -and $_.Location } | ForEach-Object { [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($_.Location) })
    $comp = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('mbcs5', [Microsoft.CodeAnalysis.SyntaxTree[]]@($tree), $refs, [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary))
    $cs5 = @($comp.GetDiagnostics() | Where-Object { $_.Severity -eq 'Error' } | ForEach-Object { "$($_.Id) $($_.GetMessage())" })
} catch { $cs5 = @("could not check: $($_.Exception.Message)") }
T ($cs5.Count -eq 0) "the test helper compiles as C# 5 with no errors ($($cs5 -join ' | '))"

# ---- the test's fetch is WinList's fetch, and its constants are the guard's
$gsrc = $script:VoidNativeSource
T ($gsrc.Contains('FileIdBothDirectoryInfoClass = 10, FileIdBothDirectoryRestartInfoClass = 11') -and [VoidMultiBufferTest]::FileIdBothDirectoryInfoClass -eq 10 -and [VoidMultiBufferTest]::FileIdBothDirectoryRestartInfoClass -eq 11) 'the information classes are the guard''s (restart 11 first, then 10)'
T ([VoidMultiBufferTest]::NameLengthOffset -eq [VoidSafeTree]::DirNameLen) "the corrupted field is the guard's name-length field (offset $([VoidSafeTree]::DirNameLen))"
$i = $gsrc.IndexOf('string bad = ReadDirBatches(delegate(byte[] b)'); $winFetch = if ($i -ge 0) { $gsrc.Substring($i, $gsrc.IndexOf('}, vol, MaxDirBatches', $i) - $i) } else { '' }
$j = $script:VoidMultiBufferSource.IndexOf('public int Fetch(byte[] b)'); $myFetch = $script:VoidMultiBufferSource.Substring($j, $script:VoidMultiBufferSource.IndexOf('public Func<byte[], int> AsFunc', $j) - $j)
$norm = { param($s) ($s -replace '\s+', ' ').Trim() }
$wantLines = @('bool ok = GetFileInformationByHandleEx(dir, cls, b, (uint)b.Length);', 'int err = ok ? 0 : Marshal.GetLastWin32Error();', 'cls = FileIdBothDirectoryInfoClass;', 'return ok ? 0 : (err == 0 ? -1 : err);')
T (@($wantLines | Where-Object { -not (& $norm $winFetch).Contains($_) }).Count -eq 0 -and @($wantLines | Where-Object { -not (& $norm $myFetch).Contains($_.Replace('(dir,', '(h,')) }).Count -eq 0) 'the test''s Source.Fetch makes exactly WinList''s calls (same call, class order and error mapping)'
T ($gsrc.Contains('int cls = FileIdBothDirectoryRestartInfoClass;') -and $script:VoidMultiBufferSource.Contains('int cls = FileIdBothDirectoryRestartInfoClass;')) 'both start with the restart class'

# ---- synthetic FILE_ID_BOTH_DIR_INFO buffers (64 KB, as ReadDirBatches hands out)
function New-Buf([object[]]$Recs) {
    $b = New-Object byte[] 65536; $off = 0
    for ($k = 0; $k -lt $Recs.Count; $k++) {
        $nb = [Text.Encoding]::Unicode.GetBytes($Recs[$k].Name); $size = [VoidSafeTree]::DirName + $nb.Length; $size += (8 - $size % 8) % 8
        $next = if ($k -lt $Recs.Count - 1) { $size } else { 0 }
        [BitConverter]::GetBytes([uint32]$next).CopyTo($b, $off + [VoidSafeTree]::DirNext)
        [BitConverter]::GetBytes([uint32]$Recs[$k].Attr).CopyTo($b, $off + [VoidSafeTree]::DirAttr)
        [BitConverter]::GetBytes([uint32]$nb.Length).CopyTo($b, $off + [VoidSafeTree]::DirNameLen)
        [BitConverter]::GetBytes([uint64]$Recs[$k].Id).CopyTo($b, $off + [VoidSafeTree]::DirFileId)
        $nb.CopyTo($b, $off + [VoidSafeTree]::DirName); $off += $size
    }
    return , $b
}
$bufs = @(
    (New-Buf @(@{ Name = '.'; Attr = 0x10; Id = 1 }, @{ Name = '..'; Attr = 0x10; Id = 2 }, @{ Name = 'a1.txt'; Attr = 0x20; Id = 11 }, @{ Name = 'a2.txt'; Attr = 0x20; Id = 12 })),
    (New-Buf @(@{ Name = 'b1.txt'; Attr = 0x20; Id = 21 }, @{ Name = 'b2.txt'; Attr = 0x21; Id = 22 })),
    (New-Buf @(@{ Name = 'c1.txt'; Attr = 0x20; Id = 31 }))
)
# A fake source over those buffers: each call copies the next one in, then 18 (no more files). Restarts on a new object.
function New-FakeSource { $st = @{ I = 0 }; $src = $script:bufs; return [Func[[byte[]], int]]{ param($b) if ($st.I -ge $src.Count) { return 18 }; [Array]::Copy($src[$st.I], $b, $b.Length); $st.I++; return 0 }.GetNewClosure() }
$vol = [uint32]2882343476   # 0xABCD1234
$ok1 = Invoke-VoidListing (New-FakeSource) $vol
$m1 = ConvertTo-VoidListingMap $ok1
T ($null -eq $ok1.Problem -and -not $ok1.Exception -and $ok1.Good -eq 3 -and $ok1.Names.Count -eq 5 -and -not ($ok1.Names -contains 'sentinel-not-cleared') -and -not ($ok1.Names -contains '.')) "F1 three buffers: success, 3 good buffers, 5 names, '.' and '..' skipped, the sentinel replaced ($($ok1.Problem))"
T ($m1['b2.txt'] -ceq '33|ABCD1234:0000000000000016' -and $m1['a1.txt'] -ceq '32|ABCD1234:000000000000000B') "F1 ... attribute and ID format <vol X8>:<id X16>, as the separate route writes it ($($m1['b2.txt']))"
$cases = @(
    @{ Id = 'F2'; What = 'a Windows error after 1 good buffer'; A = @{ FailAfter = 1; FailCode = 5 }; Want = '^Windows error 5$'; Good = 1 }
    @{ Id = 'F3'; What = 'a Windows error after 2 good buffers (all but the last)'; A = @{ FailAfter = 2; FailCode = 5 }; Want = '^Windows error 5$'; Good = 2 }
    @{ Id = 'F4'; What = 'an exception after 1 good buffer'; A = @{ FailAfter = 1; Throw = $true }; Want = '^the listing stopped \(IOException: simulated failure after 1 good buffer\(s\)\)$'; Good = 1 }
    @{ Id = 'F5'; What = 'a malformed buffer after 1 good buffer'; A = @{ FailAfter = 1; Corrupt = $true }; Want = 'invalid name length \(3\)'; Good = 1 }
    @{ Id = 'F6'; What = 'the buffer limit (2 for a listing that needs 3)'; A = @{ Max = 2 }; Want = '^the listing did not end after 2 buffers$'; Good = 2 }
    @{ Id = 'F7'; What = 'a failure before any buffer (control)'; A = @{ FailAfter = 0; FailCode = 6 }; Want = '^Windows error 6$'; Good = 0 }
)
foreach ($c in $cases) {
    $a = $c.A; $r = Invoke-VoidListing (New-FakeSource) $vol @a
    $okc = (-not $r.Exception) -and ([string]$r.Problem -match $c.Want) -and $r.Good -eq $c.Good -and (Test-VoidListingEmpty $r)
    if ($c.Id -ne 'F6') { $okc = $okc -and $r.Failed }
    T $okc "$($c.Id) $($c.What): refused, names, attributes and file IDs empty, $($c.Good) good buffer(s) before it ($($r.Problem)$($r.Exception))"
}
$x = Invoke-VoidListing (New-FakeSource) $vol -FailAfter 1 -Corrupt
T (-not ($bufs[1][[VoidSafeTree]::DirNameLen] -eq 3)) 'F5 ... the corruption is made in the listing''s own buffer, never in the source data'
$again = Invoke-VoidListing (New-FakeSource) $vol
T ((Compare-VoidListingMap $m1 (ConvertTo-VoidListingMap $again)).Count -eq 0) 'F8 a second listing from a fresh source gives the same result'
$m2 = @{} + $m1; $m2['b2.txt'] = '32|ABCD1234:0000000000000016'; $m3 = @{} + $m1; $m3.Remove('c1.txt'); $m4 = @{} + $m1; $m4['extra.txt'] = '32|x'
T ((Compare-VoidListingMap $m1 $m2).Count -eq 1 -and (Compare-VoidListingMap $m1 $m3).Count -eq 1 -and (Compare-VoidListingMap $m1 $m4).Count -eq 1 -and (Compare-VoidListingMap $m1 $m1).Count -eq 0) 'F9 the comparison reports a changed attribute or ID, a missing name and an extra name, and nothing for identical maps'
$names = Get-VoidMultiBufferNames 2000
T ($names.Count -eq 2000 -and @($names | Where-Object { $_.Length -ne 100 }).Count -eq 0 -and @($names | Sort-Object -Unique).Count -eq 2000 -and @($names | Where-Object { $_ -notmatch '^mb-\d{4}-x+$' }).Count -eq 0) 'F10 2,000 different test names of exactly 100 characters'
$per = [Math]::Floor(65536 / ([VoidSafeTree]::DirName + 200))
T ([Math]::Ceiling(2000 / $per) -ge 2) "F10 ... at about $per records per 64 KB buffer, 2,000 files need about $([Math]::Ceiling(2000 / $per)) buffers"

# ---- the Windows script, statically: order of the first statements and what it may call
$sp = Join-Path $here 'windows-compat/Test-VoidMultiBuffer.ps1'; $pe = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($sp, [ref]$null, [ref]$pe)
T ($pe.Count -eq 0) "the Windows script parses ($($pe.Count) errors)"
$st = @($ast.EndBlock.Statements | ForEach-Object { ($_.Extent.Text -split "`n")[0].Trim() })
$want = @(
    '$ErrorActionPreference = ''Stop''',
    'if ($PSVersionTable.PSVersion.Major -ne 5) { Write-Host ''Run this in Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.''; exit 1 }',
    '$me = [Security.Principal.WindowsIdentity]::GetCurrent()',
    'if (-not (New-Object Security.Principal.WindowsPrincipal($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host ''Run as administrator.''; exit 1 }',
    '. (Join-Path (Split-Path -Parent $PSScriptRoot) ''lib/IsolationGuard.ps1'')',
    '. (Join-Path $PSScriptRoot ''VoidMultiBuffer.Helpers.ps1'')')
T ((@($st | Select-Object -First 6) -join "`n") -ceq ($want -join "`n") -and $st[6] -like '$gate = Invoke-VoidIsolationGate *' -and $st[7] -ceq 'if (-not $gate.Allowed) { Write-Host "Stopped before anything was created: $($gate.Reason)"; exit 1 }') 'the Windows script starts: version 5.1, administrator, the two loads, then the isolation gate, before anything else'
$cmds = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Sort-Object -Unique)
$allowedCmds = @('ConvertTo-Json', 'Enter-VoidAdminDefaultOwner', 'Exit-VoidAdminDefaultOwner', 'ForEach-Object', 'Get-CimInstance', 'Get-Date', 'Get-Location', 'Get-VoidMultiBufferNames', 'Get-VoidSeparateListing', 'Initialize-VoidMultiBufferHelper', 'Invoke-VoidIsolationGate', 'Invoke-VoidListing', 'Join-Path', 'MbCheck', 'MbNote', 'Add-MbResult', 'Measure-Object', 'New-Object', 'New-VoidTempFolder', 'Remove-VoidTree', 'Set-Content', 'Split-Path', 'Test-VoidListingEmpty', 'Test-VoidTempFolder', 'Where-Object', 'Write-Host', 'Compare-VoidListingMap', 'ConvertTo-VoidListingMap')
T (@($cmds | Where-Object { $_ -and $allowedCmds -notcontains $_ }).Count -eq 0) "the Windows script calls only reviewed commands (unexpected: $(@($cmds | Where-Object { $_ -and $allowedCmds -notcontains $_ }) -join ', '))"
$sc = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Set-Content' }, $true))
T ($sc.Count -eq 2 -and @($sc | Where-Object { $_.Extent.Text -notmatch '-LiteralPath \(Join-Path \$dir "\$base\.(json|txt)"\)' }).Count -eq 0) 'the Windows script writes only its two report files with Set-Content'
$creates = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and $n.Member.Value -in 'Create', 'Delete', 'Move', 'WriteAllText', 'WriteAllBytes', 'SetAttributes', 'CreateDirectory' }, $true))
T ($creates.Count -eq 1 -and $creates[0].Extent.Text -ceq '[IO.File]::Create((Join-Path $tmp $n))') 'the Windows script creates files only as [IO.File]::Create((Join-Path $tmp $n)) inside the new temporary folder, and deletes nothing itself'
$hs = Join-Path $here 'windows-compat/VoidMultiBuffer.Helpers.ps1'; $hast = [System.Management.Automation.Language.Parser]::ParseFile($hs, [ref]$null, [ref]$pe)
$hstmt = @($hast.EndBlock.Statements | Where-Object { $_ -isnot [System.Management.Automation.Language.FunctionDefinitionAst] })
T ($pe.Count -eq 0 -and $hstmt.Count -eq 1 -and $hstmt[0].Extent.Text.StartsWith('$script:VoidMultiBufferSource = @''')) 'loading the helpers only defines the C# source and functions (no other statement runs)'
T (-not $script:VoidMultiBufferSource.Contains('DeleteFile') -and -not $script:VoidMultiBufferSource.Contains('SetFileInformationByHandle') -and -not $script:VoidMultiBufferSource.Contains('GENERIC_WRITE') -and @([regex]::Matches($script:VoidMultiBufferSource, 'DllImport')).Count -eq 3) 'the test C# declares only CreateFileW, GetFileInformationByHandle and GetFileInformationByHandleEx, opens for reading attributes or listing only, and deletes nothing'

# ---- outside Windows PowerShell 5.1 the Windows script stops before anything (run here with this PowerShell)
$before = @([IO.Directory]::GetDirectories([IO.Path]::GetTempPath(), 'void-compat-*')).Count
$o = & ([Environment]::ProcessPath) -NoProfile -File $sp 2>&1 | Out-String; $c0 = $LASTEXITCODE
$after = @([IO.Directory]::GetDirectories([IO.Path]::GetTempPath(), 'void-compat-*')).Count
T ($c0 -eq 1 -and $o -match 'Run this in Windows PowerShell 5\.1' -and $after -eq $before) "the Windows script, run in PowerShell $($PSVersionTable.PSVersion), stops at once (exit $c0) and creates nothing"

''
"$pass passed, $fail failed"
if ($fail) { exit 1 }
exit 0
