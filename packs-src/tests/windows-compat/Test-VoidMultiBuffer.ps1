<#
  The multi-buffer listing test for lib/IsolationGuard.ps1 (ReadDirBatches, ParseDirBuffer and WinList) on REAL Windows
  10 or 11, in Windows PowerShell 5.1 (powershell.exe), as administrator, inside Windows Sandbox or a throwaway virtual
  machine. NOT for an everyday PC: it stops before creating anything unless this is Windows Sandbox (then type SANDBOX)
  or it was started with -ThrowawayMachine (then type THIS-PC-IS-DISPOSABLE). Both phrases are case-sensitive.

  Checks (details in VoidMultiBuffer.Helpers.ps1):
    MB1  2,000 empty files with 100-character names are created in the protected temporary folder.
    MB2  Listing it through the guard's ReadDirBatches with WinList's fetch takes several 64 KB buffers and succeeds.
    MB3  The names, attributes and file IDs match a separate route (GetFileSystemEntries, then each file opened on its own).
    MB4  A second listing on the same handle (the restart class) gives exactly the same result.
    MB5  Partial failures after at least one good buffer: a Windows error after 1 buffer and after all but the last
         buffer, an exception after 1 buffer, a malformed buffer after 1 buffer, and the buffer limit. Each is refused,
         the names, attributes and file-ID lists are EMPTY afterwards, and the folder and its files are left in place.
    MB6  Cleanup (Remove-VoidTree, which lists through WinList) removes the whole folder.

  Possible system changes, and nothing else:
    - a NEW void-compat-<GUID> folder directly inside the system temp folder, created with permissions for Administrators
      and SYSTEM only, holding the 2,000 empty test files. It is checked before any test and again before it is deleted;
      the delete never follows a link and never removes a file with other hard links. If a check fails, nothing is
      deleted and the folder is reported;
    - this process's default owner is Administrators while it runs (read back), and is restored at the end;
    - two report files (the -OutDir folder, or %TEMP% if that fails).
  No account, registry value, service, power, network or other setting is created or changed.
  If Windows shows a security warning, stop and record it. Do not bypass it.

    powershell -ExecutionPolicy Bypass -File Test-VoidMultiBuffer.ps1 [-ThrowawayMachine] [-OutDir <folder>]
#>
param([switch]$ThrowawayMachine, [string]$OutDir = (Get-Location).Path)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5) { Write-Host 'Run this in Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.'; exit 1 }
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host 'Run as administrator.'; exit 1 }

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/IsolationGuard.ps1')
. (Join-Path $PSScriptRoot 'VoidMultiBuffer.Helpers.ps1')
# Isolation first: nothing is created anywhere unless this is Windows Sandbox or a declared disposable machine
$gate = Invoke-VoidIsolationGate -Purpose 'The multi-buffer listing test (2,000 files in a new protected temporary folder)' -ThrowawayMachine:$ThrowawayMachine -Warning 'This test creates 2,000 files in a new protected temporary folder and removes them.'
if (-not $gate.Allowed) { Write-Host "Stopped before anything was created: $($gate.Reason)"; exit 1 }

$script:MbResults = New-Object System.Collections.Generic.List[object]
function Add-MbResult($Ok, [string]$Name, $Detail) { $script:MbResults.Add([pscustomobject]@{ Ok = $Ok; Check = $Name; Detail = [string]$Detail }) }
function MbCheck($ok, $name, $detail) { Add-MbResult ([bool]$ok) $name $detail }
function MbNote($name, $detail) { Add-MbResult $null $name $detail }

$owner = Enter-VoidAdminDefaultOwner
if (-not $owner.Ok) {
    Write-Host "Stopped before any check: $($owner.Problem). Nothing was created or deleted."
    if ($owner.RestoreProblem) { Write-Host "FAIL  CLEANUP default owner  $($owner.RestoreProblem)" }
    exit 1
}
$code = 1
try {
    $os = Get-CimInstance Win32_OperatingSystem
    MbNote 'system' "$($os.Caption) build $($os.BuildNumber); PowerShell $($PSVersionTable.PSVersion); 64-bit process $([Environment]::Is64BitProcess); isolation: $($gate.Mode)"
    $made = New-VoidTempFolder
    if (-not $made.Ok) { MbCheck $false 'SAFETY temporary folder' "$($made.Problem)$(if ($made.LeftAt) { " Left in place: $($made.LeftAt)" })" }
    else {
        $tmp = $made.Path
        MbNote 'temporary folder' "$tmp (identity $($made.Identity))"
        try { & {   # its own block, so 'return' ends the checks but never skips the cleanup below
            $h = Initialize-VoidMultiBufferHelper
            if ($h) { MbCheck $false 'MB0 test helper compiles (C# 5)' $h; return }
            MbCheck $true 'MB0 test helper compiles (C# 5)' ''
            $names = Get-VoidMultiBufferNames 2000
            $longest = ($names | ForEach-Object { (Join-Path $tmp $_).Length } | Measure-Object -Maximum).Maximum
            if ($longest -ge 248) { MbCheck $false 'MB1 test file paths fit in 247 characters' "longest is $longest characters (the temp folder path is too long for this test)"; return }
            foreach ($n in $names) { [IO.File]::Create((Join-Path $tmp $n)).Dispose() }
            $onDisk = @([IO.Directory]::GetFileSystemEntries($tmp))
            MbCheck ($onDisk.Count -eq 2000) 'MB1 2,000 files with 100-character names created in the protected temporary folder' "$($onDisk.Count) entries; longest path $longest characters"
            if ($onDisk.Count -ne 2000) { return }

            $fh = [VoidMultiBufferTest]::OpenFolder($tmp)
            try {
                $vol = [VoidMultiBufferTest]::InfoOf($fh).Vol
                $full = Invoke-VoidListing ([VoidMultiBufferTest+Source]::new($fh).AsFunc()) $vol
                MbCheck ($null -eq $full.Problem -and -not $full.Exception -and $full.Good -ge 2 -and $full.Names.Count -eq 2000) 'MB2 the listing takes several 64 KB buffers and succeeds' "$($full.Good) buffer(s), $($full.Names.Count) names, problem: $($full.Problem)$($full.Exception)"
                if ($full.Problem -or $full.Exception -or $full.Good -lt 2) { return }
                $sep = Get-VoidSeparateListing $tmp
                $diff = Compare-VoidListingMap (ConvertTo-VoidListingMap $full) $sep
                MbCheck ($diff.Count -eq 0 -and $sep.Count -eq 2000) 'MB3 names, attributes and file IDs equal the separate route (GetFileSystemEntries, then each file opened on its own)' "$($sep.Count) by the separate route; $(if ($diff.Count) { $diff -join ' | ' } else { 'identical' })"
                $again = Invoke-VoidListing ([VoidMultiBufferTest+Source]::new($fh).AsFunc()) $vol
                $diff2 = Compare-VoidListingMap (ConvertTo-VoidListingMap $full) (ConvertTo-VoidListingMap $again)
                MbCheck ($null -eq $again.Problem -and $again.Good -eq $full.Good -and $again.Names.Count -eq 2000 -and $diff2.Count -eq 0) 'MB4 a second listing on the same handle (restart) gives the same result' "$($again.Good) buffer(s); $(if ($diff2.Count) { $diff2 -join ' | ' } else { 'identical' })"
                $cases = @(
                    @{ Id = 'MB5a'; What = 'a Windows error (5) after 1 good buffer'; Args = @{ FailAfter = 1; FailCode = 5 }; Want = '^Windows error 5$' }
                    @{ Id = 'MB5b'; What = "a Windows error (5) after $($full.Good - 1) good buffers (all but the last)"; Args = @{ FailAfter = ($full.Good - 1); FailCode = 5 }; Want = '^Windows error 5$' }
                    @{ Id = 'MB5c'; What = 'an exception after 1 good buffer'; Args = @{ FailAfter = 1; Throw = $true }; Want = '^the listing stopped \(IOException: simulated failure after 1 good buffer\(s\)\)$' }
                    @{ Id = 'MB5d'; What = 'a malformed buffer after 1 good buffer'; Args = @{ FailAfter = 1; Corrupt = $true }; Want = 'invalid name length \(3\)' }
                    @{ Id = 'MB5e'; What = "the buffer limit ($($full.Good - 1) buffers for a listing that needs $($full.Good))"; Args = @{ Max = ($full.Good - 1) }; Want = "^the listing did not end after $($full.Good - 1) buffers$" }
                )
                foreach ($c in $cases) {
                    $a = $c.Args
                    $r = Invoke-VoidListing ([VoidMultiBufferTest+Source]::new($fh).AsFunc()) $vol @a
                    $left = @([IO.Directory]::GetFileSystemEntries($tmp)).Count
                    $ok = (-not $r.Exception) -and ([string]$r.Problem -match $c.Want) -and $r.Good -ge 1 -and (Test-VoidListingEmpty $r) -and $left -eq 2000
                    if ($c.Id -ne 'MB5e') { $ok = $ok -and $r.Failed }
                    MbCheck $ok "$($c.Id) refused: $($c.What); names, attributes and file IDs empty; folder and files left in place" "problem: $($r.Problem)$($r.Exception); good buffers before it: $($r.Good); lists $($r.Names.Count)/$($r.Attrs.Count)/$($r.Ids.Count); files left $left"
                }
            } finally { $fh.Dispose() }
        } } finally {
            # Cleanup always runs: checked again, then removed by the guard (which lists every folder through WinList)
            try {
                $v2 = Test-VoidTempFolder $tmp -RequireProtected
                if (-not $v2.Ok) { MbCheck $false 'CLEANUP temporary folder' "not deleted: $($v2.Problem)" }
                else {
                    $del = Remove-VoidTree $v2.Full -ExpectedIdentity $made.Identity
                    MbCheck ($del.Ok -and -not [IO.Directory]::Exists($v2.Full)) 'MB6 cleanup (Remove-VoidTree, listing through WinList) removes the whole folder' "$(if ($del.Ok) { "removed $($v2.Full)" } else { "$($v2.Full) not fully removed: $(@($del.Problems) -join ' | ')" })"
                }
            } catch { MbCheck $false 'CLEANUP temporary folder' "cleanup stopped: $($_.Exception.Message)" }
        }
    }
} catch { MbCheck $false 'stopped' $_.Exception.Message
} finally {
    $rp = Exit-VoidAdminDefaultOwner $owner
    if ($rp -or -not $owner.Restored) { MbCheck $false 'CLEANUP default owner' $(if ($rp) { $rp } else { $owner.RestoreProblem }) }
    else { MbNote 'CLEANUP default owner' "restored to $($owner.Original) (read back as $($owner.ReadBack))" }
    $fails = @($script:MbResults | Where-Object { $_.Ok -eq $false }).Count; $passes = @($script:MbResults | Where-Object { $_.Ok -eq $true }).Count
    $lines = @($script:MbResults | ForEach-Object { "{0}  {1}  {2}" -f $(if ($null -eq $_.Ok) { 'NOTE' } elseif ($_.Ok) { 'PASS' } else { 'FAIL' }), $_.Check, $_.Detail }) + @('', "$passes passed, $fails failed")
    $lines | ForEach-Object { Write-Host $_ }
    $base = "windows-multibuffer-$env:COMPUTERNAME-$(Get-Date -Format 'yyyyMMdd-HHmmss')"; $written = $false
    foreach ($dir in @($OutDir, [IO.Path]::GetTempPath())) {
        if ($written -or -not $dir) { continue }
        try {
            ConvertTo-Json -InputObject $script:MbResults.ToArray() -Depth 4 | Set-Content -LiteralPath (Join-Path $dir "$base.json") -Encoding UTF8 -ErrorAction Stop
            $lines | Set-Content -LiteralPath (Join-Path $dir "$base.txt") -Encoding UTF8 -ErrorAction Stop
            Write-Host "Results: $(Join-Path $dir "$base.txt") ($passes passed, $fails failed)"; $written = $true
        } catch { Write-Host "Could not write the report to ${dir}: $($_.Exception.Message)" }
    }
    # 11 checks must pass (MB0-MB4, MB5a-MB5e, MB6): a check that never ran is a failure too
    $code = if ($fails -eq 0 -and $passes -eq 11 -and $written) { 0 } else { 1 }
}
exit $code
