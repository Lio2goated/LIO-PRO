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
      link checks) and the link-safe, hard-link-safe delete.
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
$work = Join-Path ([IO.Path]::GetTempPath()) ("lioharness-" + [guid]::NewGuid()); New-Item -ItemType Directory $work | Out-Null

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
    if ($script:Mode.ReplaceRoot -and -not $script:RootReplaced) { [IO.Directory]::Move($script:CurTmp, "$($script:CurTmp)-orig"); [void][IO.Directory]::CreateDirectory($script:CurTmp); [IO.File]::SetUnixFileMode($script:CurTmp, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute'); Set-Content -LiteralPath (Join-Path $script:CurTmp 'look-alike.txt') 'decoy'; $script:RootReplaced = $true }
    # OpenPerms: while the run is going, a file the engine wrote in LioTweaks is made writable by other accounts
    if ($script:Mode.OpenPerms -and -not $script:Opened) { $f = @(Get-ChildItem -LiteralPath (Join-Path $script:CurTmp 'LioTweaks') -File -Force | Select-Object -First 1)[0]; [IO.File]::SetUnixFileMode($f.FullName, [IO.UnixFileMode]0x1B6); $script:OpenedFile = $f.FullName; $script:Opened = $true }
    if ($script:Mode.PlantLink -and -not $script:Planted) { New-Item -ItemType SymbolicLink -Path (Join-Path $script:CurTmp 'LioTweaks/planted-link') -Target $script:Outside | Out-Null; $script:Planted = $true }
    @{ Exit = 0; Out = '{"file":"x","pack":"' + $Pack + '","state":"Ok"}' }
}
$realGetLioLocalUserState = ${function:Get-LioLocalUserState}
$sandboxId = [pscustomobject]@{ Name = 'SANDBOX-PC\WDAGUtilityAccount'; User = [pscustomobject]@{ Value = "$M-504" } }
$normalId = [pscustomobject]@{ Name = 'MYPC\gamer'; User = [pscustomobject]@{ Value = "$M-1001" } }

function Invoke-Run([hashtable]$Mode = @{}, $Identity = $sandboxId, [string]$EnvUser = 'WDAGUtilityAccount', [switch]$NoTempUser, [switch]$ThrowawayMachine, [string]$Answer = 'SANDBOX', [string]$OutDir, [switch]$LioRootOutside, [string]$Tmp, [string]$ComputerName = 'SANDBOX-PC', [string]$MachineSid = $M, [switch]$NoIdentity) {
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
    $res = $script:VoidCompatResults.ToArray()
    return @{ Files = @($files); Results = $res; Tmp = $t; Calls = @($script:Calls); Users = $script:Users; Asked = $asked.N; Want = $asked.Want; Descriptions = @($script:Descriptions)
              Line = { param($pat) @($res | Where-Object { $_.Check -match $pat }) } }
}
function Get-R($run, $pat) { return ,@($run.Results | Where-Object { $_.Check -match $pat }) }   # always a list (one result would otherwise unroll into the dictionary itself)

# Test cleanups: delete a folder made by New-VoidTempFolder, giving its identity as read now
function Remove-TestTree([string]$P, [scriptblock]$TestHook) { $id = Get-VoidPathIdentity $P; return (Remove-VoidTree $P -ExpectedIdentity $id -TestHook $TestHook) }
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

# 1. Normal Sandbox run: disabled account, removed once by its SID; report written; temporary folder gone; save checks pass
$r = Invoke-Run
T (@($r.Calls | Where-Object { $_ -match '^New-LocalUser voidtest\d+ NoPassword=True Disabled=True$' }).Count -eq 1) "H2 normal run: exactly one account created, with -Disabled ($(@($r.Calls | Where-Object { $_ -like 'New-*' }) -join '; '))"
$created = @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' })
T (@($r.Calls | Where-Object { $_ -like 'Remove-LocalUser*' }).Count -eq 1 -and @($r.Calls | Where-Object { $_ -match "^Remove-LocalUser -SID $M-2001$" }).Count -eq 1) "H2 normal run: removed exactly once, by the SID it was created with ($(@($r.Calls | Where-Object { $_ -like 'Remove-*' }) -join '; '))"
T (@($r.Users.Values) -contains 'gamer' -and @($r.Users.Values | Where-Object { $_ -like 'voidtest*' }).Count -eq 0) 'H2 normal run: the other accounts are still there, no temporary account left'
T ((Get-R $r '^B8 the same user').Count -and (Get-R $r '^B8 the same user')[0].Ok -and (Get-R $r '^B9').Count -and (Get-R $r '^B9')[0].Ok) 'H2 normal run: B8/B9 (removed -> Absent -> Deleted) pass'
T ($r.Files.Count -eq 2 -and (Test-Path $r.Files[0]) -and (Test-Path $r.Files[1]) -and -not (Test-Path $r.Tmp)) 'H2 normal run: JSON and text report written, temporary folder removed'
foreach ($c in 'D1 ', 'D2 ', 'D3 ', 'D4 ', 'D5 ', 'C5 .*\(1 owner', 'C5 .*\(2 owner') { $x = Get-R $r "^$c"; T ($x.Count -and @($x | Where-Object { -not $_.Ok }).Count -eq 0) "H2 normal run: $($c.Trim()) passes on the real engine ($(@($x | ForEach-Object { $_.Detail }) -join ' | '))" }
T ((Get-R $r '^D6').Count -and $null -eq (Get-R $r '^D6')[0].Ok) 'H2 normal run: D6 (Windows file locking) reported as skipped outside Windows'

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
T ($r.Files.Count -eq 2 -and -not (Test-Path $r.Tmp)) 'H2 crash after creation: report written, temporary folder removed'
# 5b. The cleanup step itself crashes: reported as a CLEANUP failure; the temporary folder is still cleaned and the report written
$r = Invoke-Run @{ CleanupThrows = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match 'cleanup stopped' -and $cl[0].Detail -match "Get-LocalUser -SID $M-2001" -and $r.Files.Count -eq 2 -and -not (Test-Path $r.Tmp)) "H2 cleanup itself crashes: visible CLEANUP failure, folder still cleaned, report written ($($cl[0].Detail))"
# 6. Removal fails: a visible CLEANUP failure with the exact command to run
$r = Invoke-Run @{ RemoveFails = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match "-SID $M-2001") "H2 removal fails: reported as a CLEANUP failure naming the SID ($($cl[0].Detail))"
T ($r.Files.Count -eq 2 -and (Get-Content $r.Files[1] -Raw) -match 'FAIL  CLEANUP temporary account' -and -not (Test-Path $r.Tmp)) 'H2 removal fails: the failure is in the written report; the temporary folder is still removed'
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
T ($r.Files.Count -eq 2 -and (Test-Path $r.Files[1]) -and $r.Files[1].StartsWith([IO.Path]::GetTempPath())) "H2 report folder unwritable: report written to the temporary folder instead ($($r.Files -join ', '))"
foreach ($f in $r.Files) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
# 9. A link appears inside the temporary folder during the run: cleanup never follows it; what it points to is untouched
$script:Outside = Join-Path $work 'outside-target'; New-Item -ItemType Directory $script:Outside -Force | Out-Null
Set-Content -LiteralPath (Join-Path $script:Outside 'precious.txt') 'must survive'
$r = Invoke-Run @{ PlantLink = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:Planted -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'link' -and (Get-Content $r.Files[1] -Raw) -match 'FAIL  CLEANUP temporary folder') "H2 link planted inside: reported as a CLEANUP failure ($($cf[0].Detail))"
T ((Test-Path (Join-Path $script:Outside 'precious.txt')) -and (Get-Content (Join-Path $script:Outside 'precious.txt')) -eq 'must survive') 'H2 link planted inside: the folder it points to and its file are untouched'
T ((Test-Path -LiteralPath (Join-Path $r.Tmp 'LioTweaks/planted-link')) -and @(Get-ChildItem -LiteralPath (Join-Path $r.Tmp 'LioTweaks') -Force | Where-Object { $_.Name -ne 'planted-link' }).Count -eq 0) 'H2 link planted inside: the link (and the folders holding it) left in place, every other file deleted'
[IO.File]::Delete((Join-Path $r.Tmp 'LioTweaks/planted-link')); [void](Remove-TestTree $r.Tmp)
# 10b. The compatibility run deletes only the exact folder it created
$r = Invoke-Run -NoIdentity
$cf = Get-R $r '^CLEANUP temporary folder'
T ($cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'identity recorded when the folder was created was not given' -and (Test-Path -LiteralPath $r.Tmp)) "H2 compatibility run without the folder's recorded identity: cleanup refused, folder kept ($($cf[0].Detail))"
[void](Remove-TestTree $r.Tmp)
$r = Invoke-Run @{ ReplaceRoot = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:RootReplaced -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'not the folder this run created' -and (Test-Path -LiteralPath (Join-Path $r.Tmp 'look-alike.txt')) -and (Test-Path -LiteralPath "$($r.Tmp)-orig")) "H2 the temporary folder replaced by a look-alike during the run: cleanup refuses and deletes nothing ($($cf[0].Detail))"
[void](Remove-TestTree $r.Tmp); [void](Remove-TestTree "$($r.Tmp)-orig")
$r = Invoke-Run @{ OpenPerms = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:Opened -and (Test-Path -LiteralPath $script:OpenedFile) -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'can be changed by other accounts') "H2 a file in the engine's LioTweaks tree that other accounts could change: the compatibility cleanup leaves it untouched and reports it ($($cf[0].Detail))"
[IO.File]::SetUnixFileMode($script:OpenedFile, [IO.UnixFileMode]0x1A4); [void](Remove-TestTree $r.Tmp)
# 10. The engine is not pointed at the temporary folder: stop before any check or account, delete nothing
$r = Invoke-Run -LioRootOutside
T ((Get-R $r '^SAFETY').Count -and -not (Get-R $r '^SAFETY')[0].Ok -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count -and -not (Get-R $r '^A1').Count -and -not (Get-R $r '^D').Count) 'H2 engine not in the temporary folder: stopped before every check, no account, no save'
T ($r.Files.Count -eq 2 -and -not (Test-Path (Join-Path $work 'elsewhere')) -and (Test-Path -LiteralPath $r.Tmp)) 'H2 engine not in the temporary folder: report written, nothing created outside, nothing deleted'
[void](Remove-TestTree $r.Tmp)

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
$env:TMPDIR = $linkTemp + '/'
$madeL = New-VoidTempFolder
$env:TMPDIR = $realTmpEnv
T (-not $madeL.Ok -and $madeL.Problem -match 'link') "H3 the system temp folder is a link: refused ($($madeL.Problem))"
$env:TMPDIR = '/'; $madeR = New-VoidTempFolder; $env:TMPDIR = $realTmpEnv
T (-not $madeR.Ok -and $madeR.Problem -match 'drive root|system folder') "H3 the system temp folder is the drive root: refused ($($madeR.Problem))"
$env:TMPDIR = [Environment]::GetFolderPath('UserProfile'); $madeU = New-VoidTempFolder; $env:TMPDIR = $realTmpEnv
T (-not $madeU.Ok) "H3 the system temp folder is the user profile: refused ($($madeU.Problem))"
T (-not @(Get-ChildItem -LiteralPath ([Environment]::GetFolderPath('UserProfile')) -Filter 'void-compat-*' -Force).Count -and -not @(Get-ChildItem -LiteralPath '/' -Filter 'void-compat-*' -Force -ErrorAction SilentlyContinue).Count) 'H3 ... and no folder was left behind in those places'
$good = New-VoidTempFolder
T ($good.Ok -and (Test-VoidTempFolder $good.Path -RequireEmpty).Ok -and [IO.Path]::GetFileName($good.Path) -match '^void-compat-[0-9a-f-]{36}$') "H3 a fresh folder made by New-VoidTempFolder passes ($($good.Path))"
[void](Remove-TestTree $good.Path)
[IO.Directory]::Delete($linkDir); Remove-Item -LiteralPath $nonEmpty -Recurse -Force; Remove-Item -LiteralPath $fileNamed -Force; [IO.Directory]::Delete($linkTemp)
# Remove-VoidTree on its own: nested folders and files go; links (to a folder and to a file) are left; targets untouched
$tree = New-VoidTempFolder; $tp = $tree.Path
New-Item -ItemType Directory (Join-Path $tp 'a/b/c') -Force | Out-Null; Set-Content (Join-Path $tp 'a/b/c/f.txt') 'x'; Set-Content (Join-Path $tp 'top.txt') 'x'
$ro = Join-Path $tp 'a/readonly.txt'; Set-Content $ro 'x'; (Get-Item $ro).Attributes = 'ReadOnly'
$tgtFile = Join-Path $work 'target-file.txt'; Set-Content $tgtFile 'keep'
New-Item -ItemType SymbolicLink -Path (Join-Path $tp 'a/dirlink') -Target $linkTarget | Out-Null
New-Item -ItemType SymbolicLink -Path (Join-Path $tp 'filelink') -Target $tgtFile | Out-Null
$del = Remove-TestTree $tp
T (-not $del.Ok -and @($del.Problems).Count -eq 2 -and (Test-Path -LiteralPath (Join-Path $tp 'a/dirlink')) -and (Test-Path -LiteralPath (Join-Path $tp 'filelink'))) "H3 Remove-VoidTree leaves both links in place and reports them ($(@($del.Problems).Count) problems)"
T (-not (Test-Path (Join-Path $tp 'a/b')) -and -not (Test-Path (Join-Path $tp 'top.txt')) -and -not (Test-Path $ro)) 'H3 Remove-VoidTree deletes the ordinary files and folders (including a read-only file)'
T ((Get-Content (Join-Path $linkTarget 'precious.txt')) -eq 'keep' -and (Get-Content $tgtFile) -eq 'keep') 'H3 Remove-VoidTree never touches what a link points to'
[IO.Directory]::Delete((Join-Path $tp 'a/dirlink')); [IO.File]::Delete((Join-Path $tp 'filelink')); $del2 = Remove-TestTree $tp
T ($del2.Ok -and -not (Test-Path $tp)) 'H3 with the links gone, Remove-VoidTree removes the whole folder'
$topLink = Join-Path $work 'top-link'; New-Item -ItemType SymbolicLink -Path $topLink -Target $linkTarget | Out-Null
$del3 = Remove-TestTree $topLink
T (-not $del3.Ok -and (Test-Path (Join-Path $linkTarget 'precious.txt'))) 'H3 Remove-VoidTree given a link itself: refuses, nothing behind it deleted'
T ((Get-Content -LiteralPath $helpers -Raw) -notmatch 'Remove-Item' -and (Get-Content -LiteralPath $compat -Raw) -notmatch 'Remove-Item') 'H3 the compatibility script and its helpers never call Remove-Item (no recursive delete that could follow links)'

# ---- H3b. Dangerous system temp folders and path forms (TMPDIR decides GetTempPath() here) ----
$guardFile = Join-Path $here 'lib/IsolationGuard.ps1'; $gtext = Get-Content -LiteralPath $guardFile -Raw
function Test-RootRefused([string]$TempDir, [string]$Want, [string]$D) {
    $before = if ([IO.Directory]::Exists($TempDir)) { @([IO.Directory]::GetFileSystemEntries($TempDir)).Count } else { -1 }
    $env:TMPDIR = $TempDir
    try { $mk = New-VoidTempFolder; $v = Test-VoidTempFolder ($TempDir.TrimEnd('/', '\') + '/void-compat-' + [guid]::NewGuid()) } finally { $env:TMPDIR = $realTmpEnv }
    $after = if ([IO.Directory]::Exists($TempDir)) { @([IO.Directory]::GetFileSystemEntries($TempDir)).Count } else { -1 }
    T (-not $mk.Ok -and -not $v.Ok -and $mk.Problem -match $Want -and $before -eq $after) "H3 system temp folder $D ($TempDir): refused, nothing created ($($mk.Problem))"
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
    if ($sm.Ok) { [void](Remove-TestTree $sm.Path) }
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
if ($pf.Ok) { [void](Remove-TestTree $pf.Path) }
foreach ($bad in 0x1FF, 0x1ED, 0x1C8) {
    $loose = Join-Path $tr (& $guidName); [void][IO.Directory]::CreateDirectory($loose); [IO.File]::SetUnixFileMode($loose, [IO.UnixFileMode]$bad)
    $v = Test-VoidTempFolder $loose -RequireEmpty -RequireProtected
    T (-not $v.Ok -and $v.Problem -match 'other accounts') ("H3 a correctly named empty folder others can use (mode {0}) is refused - {1}" -f [Convert]::ToString($bad, 8), $v.Problem)
    if ($bad -eq 0x1ED) {
        $r = Invoke-Run -Tmp $loose
        T ((Get-R $r '^SAFETY temporary folder').Count -and -not (Get-R $r '^SAFETY temporary folder')[0].Ok -and (Test-NoAccount $r) -and [IO.Directory]::Exists($loose)) 'H3 a full run on an unprotected folder stops before any check and deletes nothing'
    }
    [IO.Directory]::Delete($loose)
}
$npd = (Get-Command New-VoidProtectedDirectory).Definition; $fpp = (Get-Command Get-VoidFolderProtectionProblem).Definition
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
$vcBefore = @(Get-ChildItem -LiteralPath $tr -Filter 'void-compat-*' -Force | ForEach-Object Name)
try { $mk = New-VoidTempFolder } finally { Set-Item function:Get-VoidAttributes $realAttr }
$vcAfter = @(Get-ChildItem -LiteralPath $tr -Filter 'void-compat-*' -Force | ForEach-Object Name)
T (-not $mk.Ok -and $mk.Problem -match 'could not be read' -and -not @($vcAfter | Where-Object { $_ -notin $vcBefore }).Count) "H3 the system temp folder's attributes cannot be read (access denied): refused, nothing created ($($mk.Problem))"
$ok1 = New-VoidTempFolder; $deny = $ok1.Path
Set-Item function:Get-VoidAttributes { param([string]$Path) if ((Get-VoidTrimmedPath $Path) -eq $deny) { throw (New-Object System.IO.IOException('The device is not ready.')) }; & $realAttr $Path }
try { $v = Test-VoidTempFolder $ok1.Path -RequireEmpty -RequireProtected; T (-not $v.Ok) "H3 the folder's own attributes cannot be read: refused ($($v.Problem))" } finally { Set-Item function:Get-VoidAttributes $realAttr }
[void](Remove-TestTree $ok1.Path)

# ---- H3e. Cleanup through ONE safe handle per item: swaps at every step are caught; nothing outside is touched ----
$outside2 = Join-Path $work 'swap-target'; New-Item -ItemType Directory $outside2 -Force | Out-Null; Set-Content (Join-Path $outside2 'precious.txt') 'keep'
function New-SwapTree { $t = (New-VoidTempFolder).Path; New-Item -ItemType Directory (Join-Path $t 'a/b') -Force | Out-Null; Set-Content (Join-Path $t 'a/b/inner.txt') 'x'; Set-Content (Join-Path $t 'a/other.txt') 'x'; return $t }
function Test-OutsideIntact { return ((Test-Path (Join-Path $outside2 'precious.txt')) -and (Get-Content (Join-Path $outside2 'precious.txt')) -eq 'keep' -and @(Get-ChildItem $outside2).Count -eq 1) }
function Clear-SwapTree([string]$t) { foreach ($l in @(Get-ChildItem -LiteralPath $t -Recurse -Force | Where-Object { $_.LinkType })) { [IO.File]::Delete($l.FullName) }; [void](Remove-TestTree $t) }
# (1) THE window from the review: the folder has been opened and checked, and is about to be listed
$sp = New-SwapTree; $swapAt = Join-Path $sp 'a/b'; $sw = @{ Done = $false; Phases = @() }
$del = Remove-TestTree $sp -TestHook {
    param($Phase, $P)
    $sw.Phases += $Phase
    if (-not $sw.Done -and $Phase -eq 'after-check' -and $P -eq $swapAt) { [IO.Directory]::Move($swapAt, $swapAt + '-moved'); New-Item -ItemType SymbolicLink -Path $swapAt -Target $outside2 | Out-Null; $sw.Done = $true }
}
T ($sw.Done -and (Test-OutsideIntact)) 'H3 a folder swapped for a link AFTER it was re-checked and BEFORE it is listed: nothing behind the link is listed or deleted'
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'was replaced after it was checked' -and (Test-Path -LiteralPath $swapAt) -and ((Get-Item -LiteralPath $swapAt).LinkType)) "H3 ... the folder is listed through the handle opened before the swap; the swapped-in link is left in place and reported ($(@($del.Problems) -join ' | '))"
Clear-SwapTree $sp
# (2) before a folder is opened
$sp = New-SwapTree; $swapAt = Join-Path $sp 'a/b'; $sw = @{ Done = $false }
$del = Remove-TestTree $sp -TestHook { param($Phase, $P) if (-not $sw.Done -and $Phase -eq 'before-open' -and $P -eq $swapAt) { [IO.Directory]::Move($swapAt, $swapAt + '-moved'); New-Item -ItemType SymbolicLink -Path $swapAt -Target $outside2 | Out-Null; $sw.Done = $true } }
T ($sw.Done -and (Test-OutsideIntact) -and -not $del.Ok -and (@($del.Problems) -join ' ') -match 'could not be opened safely') "H3 a folder swapped for a link just before it is opened: the link is never opened or followed ($(@($del.Problems) -join ' | '))"
Clear-SwapTree $sp
# (3) a file swapped for a hard link to a file OUTSIDE between its check and its deletion
$sp = New-SwapTree; $fileAt = Join-Path $sp 'a/other.txt'; $sw = @{ Done = $false }
$outFile = Join-Path $outside2 'precious.txt'; $outMode = (Get-Item $outFile).UnixStat.Mode
$del = Remove-TestTree $sp -TestHook { param($Phase, $P) if (-not $sw.Done -and $Phase -eq 'before-delete' -and $P -eq $fileAt) { [IO.File]::Move($fileAt, $fileAt + '-moved'); New-Item -ItemType HardLink -Path $fileAt -Target $outFile | Out-Null; $sw.Done = $true } }
T ($sw.Done -and (Test-Path -LiteralPath $fileAt) -and (Get-Item $outFile).UnixStat.HardlinkCount -eq 2 -and (Get-Item $outFile).UnixStat.Mode -eq $outMode -and (Get-Content $outFile) -eq 'keep' -and (@($del.Problems) -join ' ') -match 'was replaced after it was checked') "H3 a file swapped for a hard link to an outside file between check and delete: the new name is left, the outside file unchanged ($(@($del.Problems) -join ' | '))"
[IO.File]::Delete($fileAt); Clear-SwapTree $sp
T ($sw.Done -and @(Get-ChildItem $outside2).Count -eq 1) 'H3 ... (cleanup of that test touched nothing outside either)'

# ---- H3i. Identity: the exact folder that was created, the exact child each listing named; permissions others can write ----
# (1) The top folder is replaced (renamed away, a look-alike put in its place) after it was created
$rf = New-VoidTempFolder; $rp0 = $rf.Path
Set-Content (Join-Path $rp0 'original.txt') 'o'
[IO.Directory]::Move($rp0, "$rp0-moved"); [void][IO.Directory]::CreateDirectory($rp0); [IO.File]::SetUnixFileMode($rp0, [IO.UnixFileMode]'UserRead, UserWrite, UserExecute'); Set-Content (Join-Path $rp0 'look-alike.txt') 'decoy'
$del = Remove-VoidTree $rp0 -ExpectedIdentity $rf.Identity
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'not the folder this run created' -and (Test-Path (Join-Path $rp0 'look-alike.txt')) -and (Test-Path "$rp0-moved/original.txt")) "H3 the top folder replaced by a look-alike after creation: NOTHING deleted (identity differs) ($(@($del.Problems) -join ' | '))"
$del = Remove-VoidTree $rp0
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'identity recorded when it was created was not given' -and (Test-Path (Join-Path $rp0 'look-alike.txt'))) 'H3 without the recorded identity nothing is deleted at all'
[void](Remove-TestTree $rp0); [void](Remove-TestTree "$rp0-moved")
# (2) A file is substituted (the original moved aside, a different object put under its name) between listing and opening.
#     (Linux identifies objects by inode number, which a just-deleted file can hand straight to a new one; the original is
#     therefore kept alive by moving it, as a real substitution would. Windows file IDs include NTFS's sequence number.)
$sb = (New-VoidTempFolder).Path; Set-Content (Join-Path $sb 'swap.txt') 'original'; Set-Content (Join-Path $sb 'keep-going.txt') 'x'
$del = Remove-TestTree $sb -TestHook { param($Phase, $P) if ($Phase -eq 'before-open' -and $P -like '*/swap.txt') { [IO.File]::Move($P, "$P-moved"); Set-Content -LiteralPath $P 'substitute' } }
T ((Test-Path (Join-Path $sb 'swap.txt')) -and (Get-Content (Join-Path $sb 'swap.txt')) -eq 'substitute' -and (@($del.Problems) -join ' ') -match 'swap\.txt is not the item its folder listed' -and -not (Test-Path (Join-Path $sb 'keep-going.txt'))) "H3 a file substituted between listing and opening: refused, the substitute untouched ($(@($del.Problems) -join ' | '))"
[void](Remove-TestTree $sb)
# (3) A folder is substituted between listing and opening
$sb = (New-VoidTempFolder).Path; New-Item -ItemType Directory (Join-Path $sb 'd') | Out-Null; Set-Content (Join-Path $sb 'd/in-original.txt') 'x'
$del = Remove-TestTree $sb -TestHook { param($Phase, $P) if ($Phase -eq 'before-open' -and $P -like '*/d') { [IO.Directory]::Move($P, "$P-old"); [void][IO.Directory]::CreateDirectory($P); Set-Content -LiteralPath (Join-Path $P 'in-substitute.txt') 'decoy' } }
T ((Test-Path (Join-Path $sb 'd/in-substitute.txt')) -and (Test-Path (Join-Path $sb 'd-old/in-original.txt')) -and (@($del.Problems) -join ' ') -match '/d is not the item its folder listed') "H3 a folder substituted between listing and opening: refused, the substitute and its contents untouched ($(@($del.Problems) -join ' | '))"
[void](Remove-TestTree $sb)
# (4) A PARENT folder is replaced by a link to an outside folder with the same layout while its contents are being deleted
$outside3 = Join-Path $work 'parent-swap-target'; New-Item -ItemType Directory (Join-Path $outside3 'b') -Force | Out-Null; Set-Content (Join-Path $outside3 'b/inner.txt') 'precious'
$pp = (New-VoidTempFolder).Path; New-Item -ItemType Directory (Join-Path $pp 'a/b') -Force | Out-Null; Set-Content (Join-Path $pp 'a/b/inner.txt') 'ours'
$aPath = Join-Path $pp 'a'; $sw = @{ Done = $false }
$del = Remove-TestTree $pp -TestHook { param($Phase, $P) if (-not $sw.Done -and $Phase -eq 'before-open' -and $P -like '*/a/b/inner.txt') { [IO.Directory]::Move($aPath, "$aPath-moved"); New-Item -ItemType SymbolicLink -Path $aPath -Target $outside3 | Out-Null; $sw.Done = $true } }
T ($sw.Done -and (Get-Content (Join-Path $outside3 'b/inner.txt')) -eq 'precious' -and @(Get-ChildItem -Recurse $outside3).Count -eq 2 -and -not (Test-Path "$aPath-moved/b/inner.txt") -and (@($del.Problems) -join ' ') -match 'was replaced after it was checked') "H3 a parent folder replaced by a link to an outside folder with the same names mid-cleanup: the outside file is untouched, our own file (now under the moved parent) is the one deleted ($(@($del.Problems) -join ' | '))"
[IO.File]::Delete($aPath); [void](Remove-TestTree $pp)
# (5) Permissions: anything another account could change is left untouched, with its contents
$pm = (New-VoidTempFolder).Path; Set-Content (Join-Path $pm 'open-file.txt') 'x'; New-Item -ItemType Directory (Join-Path $pm 'open-dir') | Out-Null; Set-Content (Join-Path $pm 'open-dir/inside.txt') 'x'; Set-Content (Join-Path $pm 'normal.txt') 'x'
[IO.File]::SetUnixFileMode((Join-Path $pm 'open-file.txt'), [IO.UnixFileMode]0x1B6); [IO.File]::SetUnixFileMode((Join-Path $pm 'open-dir'), [IO.UnixFileMode]0x1FF)
$del = Remove-TestTree $pm
T ((Test-Path (Join-Path $pm 'open-file.txt')) -and (Test-Path (Join-Path $pm 'open-dir/inside.txt')) -and -not (Test-Path (Join-Path $pm 'normal.txt')) -and @($del.Problems | Where-Object { $_ -match 'can be changed by other accounts' }).Count -eq 2) "H3 a file and a folder that other accounts may write to are left untouched (the folder with its contents) ($(@($del.Problems) -join ' | '))"
[IO.File]::SetUnixFileMode((Join-Path $pm 'open-file.txt'), [IO.UnixFileMode]0x1A4); [IO.File]::SetUnixFileMode((Join-Path $pm 'open-dir'), [IO.UnixFileMode]0x1ED); [void](Remove-TestTree $pm)
$pr2 = (New-VoidTempFolder); Set-Content (Join-Path $pr2.Path 'x.txt') 'x'; [IO.File]::SetUnixFileMode($pr2.Path, [IO.UnixFileMode]0x1C2)
$del = Remove-VoidTree $pr2.Path -ExpectedIdentity $pr2.Identity
T (-not $del.Ok -and (Test-Path (Join-Path $pr2.Path 'x.txt')) -and (@($del.Problems) -join ' ') -match 'can be changed by other accounts') 'H3 the top folder itself writable by others: nothing deleted'
[IO.File]::SetUnixFileMode($pr2.Path, [IO.UnixFileMode]0x1C0); [void](Remove-TestTree $pr2.Path)
# (6) New-VoidTempFolder records the identity; Get-VoidPathIdentity refuses a link
$nv = New-VoidTempFolder
T ($nv.Ok -and $nv.Identity -match '^\d+:\d+:\d+$' -and $nv.Identity -eq (Get-VoidPathIdentity $nv.Path) -and $null -eq (Get-VoidPathIdentity $slink)) "H3 New-VoidTempFolder records the folder's identity ($($nv.Identity)); a link has none"
[void](Remove-TestTree $nv.Path)

# ---- H3j. Creation never deletes; validation and identity come from ONE handle; substitution is caught and left alone ----
$gtextJ = Get-Content -LiteralPath $guardFile -Raw
$nvt = (Get-Command New-VoidTempFolder).Definition
T ($gtextJ -notmatch '\[IO\.Directory\]::Delete\(' -and $gtextJ -notmatch '\[IO\.File\]::Delete\(' -and $gtextJ -notmatch 'Remove-Item' -and $nvt -cnotmatch '::Delete\(|\.Delete\(|Remove-Item|Remove-VoidTree|unlink|rmdir') 'H3 IsolationGuard.ps1 has no path-based delete at all (the Directory.Delete fallbacks are gone); New-VoidTempFolder deletes nothing'
T ($nvt -match '\$c = Get-VoidFolderCheck \$v\.Full -RequireEmpty -TestHook \$TestHook' -and $nvt -match 'Identity = \$c\.Identity' -and $nvt -notmatch 'Get-VoidPathIdentity') 'H3 New-VoidTempFolder takes the identity from the same one-handle check that verifies the folder (no separate path-based identity read)'
$outsideJ = Join-Path $work 'creation-swap-target'; New-Item -ItemType Directory $outsideJ -Force | Out-Null; Set-Content (Join-Path $outsideJ 'precious.txt') 'keep'
function Test-OutsideJ { return ((Get-Content (Join-Path $outsideJ 'precious.txt')) -eq 'keep' -and @(Get-ChildItem -Force $outsideJ).Count -eq 1) }
function Get-VcNames { return @(Get-ChildItem -LiteralPath $tr -Filter 'void-compat-*' -Force | ForEach-Object Name) }
function Get-Problem($mk) { return [string]$mk.Problem }
$realNpd = ${function:New-VoidProtectedDirectory}
# (1) creation reports a failure AFTER the folder was made: it is left, and where it is is reported
$before = Get-VcNames
Set-Item function:New-VoidProtectedDirectory { param([string]$Path) & $realNpd $Path; throw 'simulated: the folder was made but its permissions could not be confirmed' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:New-VoidProtectedDirectory $realNpd }
$newJ = @(Get-VcNames | Where-Object { $_ -notin $before })
T (-not $mk.Ok -and $mk.LeftAt -and [IO.Directory]::Exists($mk.LeftAt) -and $newJ.Count -eq 1 -and $mk.LeftAt -eq (Join-Path $tr $newJ[0]) -and (Get-Problem $mk).Contains($mk.LeftAt) -and (Get-Problem $mk) -match 'nothing was deleted' -and (Get-Problem $mk) -match 'left in place') "H3 creation fails after the folder was made: NOT deleted; its location is reported ($(Get-Problem $mk))"
if ($mk.LeftAt) { [IO.Directory]::Delete($mk.LeftAt) }
# (2) creation fails before anything exists: reported as such
$before = Get-VcNames
Set-Item function:New-VoidProtectedDirectory { param([string]$Path) throw 'simulated: access denied' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:New-VoidProtectedDirectory $realNpd }
T (-not $mk.Ok -and -not $mk.LeftAt -and (Get-Problem $mk) -match 'nothing is at' -and (Get-VcNames).Count -eq $before.Count) "H3 creation fails before anything exists: nothing created, nothing deleted ($(Get-Problem $mk))"
# (3) creation fails and a link to an outside folder now stands at the path: the link and its target are left
Set-Item function:New-VoidProtectedDirectory { param([string]$Path) New-Item -ItemType SymbolicLink -Path $Path -Target $outsideJ | Out-Null; throw 'simulated: replaced while being made' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:New-VoidProtectedDirectory $realNpd }
T (-not $mk.Ok -and $mk.LeftAt -and (Get-Item -LiteralPath $mk.LeftAt -Force).LinkType -and (Test-OutsideJ)) "H3 creation fails and a link now stands at the path: the link is left, nothing behind it touched, location reported ($(Get-Problem $mk))"
if ($mk.LeftAt) { [IO.Directory]::Delete($mk.LeftAt) }

# Substitution DURING CREATION: between making the folder and checking it (hook phase 'created')
function Invoke-CreateSwap([scriptblock]$Swap) {
    $script:cs = @{ Path = $null; Swap = $Swap }
    $mk = New-VoidTempFolder -TestHook { param($Phase, $P) if ($Phase -eq 'created') { $script:cs.Path = $P; & $script:cs.Swap $P } }
    return @{ Made = $mk; Path = $script:cs.Path }
}
# (4) the made folder moved aside and a folder holding someone's file put in its place
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); [void][IO.Directory]::CreateDirectory($P); [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1C0); Set-Content (Join-Path $P 'someone-elses.txt') 'keep' }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Problem $x.Made) -match 'not empty' -and (Get-Content (Join-Path $x.Path 'someone-elses.txt')) -eq 'keep' -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 substituted during creation by a folder holding a file: refused; the substitute, its file and the moved original are all left ($(Get-Problem $x.Made))"
[IO.File]::Delete((Join-Path $x.Path 'someone-elses.txt')); [IO.Directory]::Delete($x.Path); [IO.Directory]::Delete("$($x.Path)-orig")
# (5) replaced by a link to an outside folder
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); New-Item -ItemType SymbolicLink -Path $P -Target $outsideJ | Out-Null }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Item -LiteralPath $x.Path -Force).LinkType -and (Test-OutsideJ) -and (Get-Problem $x.Made) -match 'link') "H3 substituted during creation by a link: refused, never followed; the link and its target are left ($(Get-Problem $x.Made))"
[IO.Directory]::Delete($x.Path); [IO.Directory]::Delete("$($x.Path)-orig")
# (6) replaced by an empty folder other accounts may use
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); [void][IO.Directory]::CreateDirectory($P); [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1ED) }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and [IO.Directory]::Exists($x.Path) -and (Get-Problem $x.Made) -match 'other accounts') "H3 substituted during creation by an empty folder others may use (mode 755): refused and left ($(Get-Problem $x.Made))"
[IO.Directory]::Delete($x.Path); [IO.Directory]::Delete("$($x.Path)-orig")
# (7) owned by another account
$x = Invoke-CreateSwap { param($P) & chown 4321 $P }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and [IO.Directory]::Exists($x.Path) -and (Get-Problem $x.Made) -match 'owned by uid 4321') "H3 the folder owned by another account when checked: refused and left ($(Get-Problem $x.Made))"
[IO.Directory]::Delete($x.Path)
# (8) replaced by a file
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); Set-Content -LiteralPath $P 'a file' }
T (-not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and [IO.File]::Exists($x.Path) -and (Get-Content -LiteralPath $x.Path) -eq 'a file') "H3 substituted during creation by a file: refused, the file left unchanged ($(Get-Problem $x.Made))"
[IO.File]::Delete($x.Path); [IO.Directory]::Delete("$($x.Path)-orig")
# (9) removed before it could be checked
$x = Invoke-CreateSwap { param($P) [IO.Directory]::Move($P, "$P-orig") }
T (-not $x.Made.Ok -and -not $x.Made.LeftAt -and (Get-Problem $x.Made) -match 'nothing is at' -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 the folder gone before it could be checked: refused; reported as nothing at that path ($(Get-Problem $x.Made))"
[IO.Directory]::Delete("$($x.Path)-orig")

# Substitution DURING VALIDATION: after the check's handle is open (hook phase 'opened'). This is also the window in which the
# old fallback deleted by path: a folder put at the path now must survive.
function Invoke-OpenSwap([scriptblock]$Swap) {
    $script:os = @{ Path = $null; Swap = $Swap; Done = $false }
    $mk = New-VoidTempFolder -TestHook { param($Phase, $P) if ($Phase -eq 'opened' -and -not $script:os.Done) { $script:os.Done = $true; $script:os.Path = $P; & $script:os.Swap $P } }
    return @{ Made = $mk; Path = $script:os.Path; Done = $script:os.Done }
}
# (10) renamed away and a PERFECT look-alike (empty, mode 700, this account) put in its place
$x = Invoke-OpenSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); [void][IO.Directory]::CreateDirectory($P); [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1C0) }
T ($x.Done -and -not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Problem $x.Made) -match 'is really at .*-orig' -and [IO.Directory]::Exists($x.Path) -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 replaced by a perfect look-alike while being checked: the handle still holds the original, whose real place differs - refused; the look-alike (which the old fallback would have deleted) and the original are both left ($(Get-Problem $x.Made))"
[IO.Directory]::Delete($x.Path); [IO.Directory]::Delete("$($x.Path)-orig")
# (11) renamed away and a link put in its place
$x = Invoke-OpenSwap { param($P) [IO.Directory]::Move($P, "$P-orig"); New-Item -ItemType SymbolicLink -Path $P -Target $outsideJ | Out-Null }
T ($x.Done -and -not $x.Made.Ok -and $x.Made.LeftAt -eq $x.Path -and (Get-Item -LiteralPath $x.Path -Force).LinkType -and (Test-OutsideJ) -and [IO.Directory]::Exists("$($x.Path)-orig")) "H3 replaced by a link while being checked: refused; link, target and original all left ($(Get-Problem $x.Made))"
[IO.Directory]::Delete($x.Path); [IO.Directory]::Delete("$($x.Path)-orig")
# (12) something put inside while it is checked: the emptiness check lists through the same handle
$x = Invoke-OpenSwap { param($P) Set-Content (Join-Path $P 'planted.txt') 'keep' }
T ($x.Done -and -not $x.Made.Ok -and (Get-Problem $x.Made) -match 'not empty' -and (Get-Content (Join-Path $x.Path 'planted.txt')) -eq 'keep') "H3 a file planted inside while it is checked: refused, folder and file left ($(Get-Problem $x.Made))"
[IO.File]::Delete((Join-Path $x.Path 'planted.txt')); [IO.Directory]::Delete($x.Path)
# (13) its permissions loosened while it is checked: read through the same handle
$x = Invoke-OpenSwap { param($P) [IO.File]::SetUnixFileMode($P, [IO.UnixFileMode]0x1FF) }
T ($x.Done -and -not $x.Made.Ok -and (Get-Problem $x.Made) -match 'other accounts' -and [IO.Directory]::Exists($x.Path)) "H3 permissions loosened while it is checked: refused and left ($(Get-Problem $x.Made))"
[IO.Directory]::Delete($x.Path)
# (14) deleted while it is checked
$x = Invoke-OpenSwap { param($P) [IO.Directory]::Delete($P) }
T ($x.Done -and -not $x.Made.Ok -and -not $x.Made.LeftAt -and (Get-Problem $x.Made) -match 'deleted') "H3 the folder deleted while it is checked: refused ($(Get-Problem $x.Made))"
# (15) the identity cannot be captured (native helper unavailable): the folder is left, not deleted
$realInitJ = ${function:Initialize-VoidNative}
Set-Item function:Initialize-VoidNative { 'the safe-delete helper could not be loaded (simulated)' }
try { $mk = New-VoidTempFolder } finally { Set-Item function:Initialize-VoidNative $realInitJ }
T (-not $mk.Ok -and $mk.LeftAt -and [IO.Directory]::Exists($mk.LeftAt) -and (Get-Problem $mk) -match 'could not be loaded' -and (Get-Problem $mk) -match 'nothing was deleted') "H3 the identity cannot be captured: the folder is left in place and reported, not deleted ($(Get-Problem $mk))"
if ($mk.LeftAt) { [IO.Directory]::Delete($mk.LeftAt) }
T (@(Get-VcNames | Where-Object { $_ -match '-orig$' }).Count -eq 0 -and (Test-OutsideJ)) 'H3 ... (those tests cleaned up only what they made; the outside folder is untouched)'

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
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'can be used by other accounts \(mode 750\); nothing was deleted' -and (Test-Path (Join-Path $gp 'f.txt'))) "H3 cleanup: a top folder others can read (750) is refused before anything is deleted ($(@($del.Problems) -join ' | '))"
[IO.File]::SetUnixFileMode($gp, [IO.UnixFileMode]0x1C0)
$del = Remove-VoidTree (Join-Path $tmpLinkJ ([IO.Path]::GetFileName($gp))) -ExpectedIdentity $gc.Identity
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'is really at .*; nothing was deleted' -and (Test-Path (Join-Path $gp 'f.txt'))) "H3 cleanup: the right folder reached through a linked parent is refused (its real location differs) ($(@($del.Problems) -join ' | '))"
$del = Remove-VoidTree $gp -ExpectedIdentity $gc.Identity
T ($del.Ok -and -not (Test-Path $gp)) 'H3 cleanup: the same folder at its real location, mode 700, is deleted'
[IO.Directory]::Delete($tmpLinkJ)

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
T (-not $del.Ok -and @($del.Problems | Where-Object { $_ -match 'hard links' }).Count -eq 2 -and -not (Test-Path (Join-Path $hp 'plain.txt')) -and -not (Test-Path $ro1)) "H3 ... both reported; ordinary and single-link read-only files are still deleted ($(@($del.Problems) -join ' | '))"
[IO.File]::Delete((Join-Path $hp 'ro-link.txt')); [IO.File]::Delete((Join-Path $hp 'rw-link.txt')); [void](Remove-TestTree $hp)
[IO.File]::SetAttributes($roTarget, [IO.FileAttributes]::Normal)
# Ownership is verified through each item's handle before anything is deleted
$ow = (New-VoidTempFolder).Path; Set-Content (Join-Path $ow 'foreign.txt') 'x'; New-Item -ItemType Directory (Join-Path $ow 'foreign-dir') | Out-Null; Set-Content (Join-Path $ow 'foreign-dir/inner.txt') 'x'; Set-Content (Join-Path $ow 'mine.txt') 'x'
& chown 4321 (Join-Path $ow 'foreign.txt'); & chown 4321 (Join-Path $ow 'foreign-dir')
$del = Remove-TestTree $ow
T ((Test-Path (Join-Path $ow 'foreign.txt')) -and (Test-Path (Join-Path $ow 'foreign-dir/inner.txt')) -and -not (Test-Path (Join-Path $ow 'mine.txt')) -and @($del.Problems | Where-Object { $_ -match 'owned by uid 4321' }).Count -eq 2) "H3 a file and a folder owned by another account are left untouched (contents included) and reported ($(@($del.Problems) -join ' | '))"
& chown -R 0 $ow; [void](Remove-TestTree $ow)
# A special file (a named pipe) is not a regular file: left
$sf = (New-VoidTempFolder).Path; & mkfifo (Join-Path $sf 'pipe'); Set-Content (Join-Path $sf 'ok.txt') 'x'
$del = Remove-TestTree $sf
T ((Test-Path (Join-Path $sf 'pipe')) -and -not (Test-Path (Join-Path $sf 'ok.txt')) -and (@($del.Problems) -join ' ') -match 'not a regular file') "H3 a named pipe is left in place and reported (never opened for reading) ($(@($del.Problems) -join ' | '))"
[IO.File]::Delete((Join-Path $sf 'pipe')); [void](Remove-TestTree $sf)
# Something that vanishes before it can be opened: reported, nothing else affected
$vn = (New-VoidTempFolder).Path; Set-Content (Join-Path $vn 'gone.txt') 'x'; Set-Content (Join-Path $vn 'ok.txt') 'x'
$del = Remove-TestTree $vn -TestHook { param($Phase, $P) if ($Phase -eq 'before-open' -and $P -like '*gone.txt') { [IO.File]::Delete($P) } }
T (-not $del.Ok -and (@($del.Problems) -join ' ') -match 'gone\.txt could not be opened safely' -and -not (Test-Path (Join-Path $vn 'ok.txt'))) "H3 an item that cannot be opened is reported and nothing is assumed about it ($(@($del.Problems) -join ' | '))"
[void](Remove-TestTree $vn)
# If the native helper cannot be used, cleanup is REFUSED: nothing is deleted
$nf = (New-VoidTempFolder).Path; Set-Content (Join-Path $nf 'keep.txt') 'x'
$realInit = ${function:Initialize-VoidNative}
Set-Item function:Initialize-VoidNative { 'the safe-delete helper could not be loaded (simulated)' }
try { $del = Remove-TestTree $nf } finally { Set-Item function:Initialize-VoidNative $realInit }
T (-not $del.Ok -and (Test-Path (Join-Path $nf 'keep.txt')) -and (@($del.Problems) -join ' ') -match 'nothing was deleted') "H3 the native helper cannot be loaded: cleanup refused, nothing deleted ($(@($del.Problems) -join ' | '))"
$pr = @([VoidSafeTree]::Delete($nf, [string[]]@([VoidSafeTree]::UnixEuid()), 'Mips', (Get-VoidPathIdentity $nf), $null))
T ((Test-Path (Join-Path $nf 'keep.txt')) -and ($pr -join ' ') -match 'nothing was deleted') "H3 an unsupported processor type: cleanup refused, nothing deleted ($($pr -join ' | '))"
$pr = @([VoidSafeTree]::Delete($nf, [string[]]@('99999'), 'X64', (Get-VoidPathIdentity $nf), $null))
T ((Test-Path (Join-Path $nf 'keep.txt')) -and ($pr -join ' ') -match 'owned by uid') "H3 the top folder itself owned by an untrusted account: nothing deleted ($($pr -join ' | '))"
[void](Remove-TestTree $nf)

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
T ($lx -match 'O_NOFOLLOW' -and $lx -match 'inos\.Add\(BitConverter\.ToUInt64\(buf, off\)\)' -and $lx -match 's\.Ino != listedIno' -and $lx -match 'SameObject\(now, checkedObj\)' -and $lx -match '\(s\.Mode & 0x12\) != 0' -and $lx -notmatch 'File\.Delete|Directory\.Delete') 'H3 Linux: relative to the open parent; the opened item must have the inode the listing named; nobody else may write to it; a name is removed only if still the checked object'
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
T ($clearPart -match 'if \(!WinList\(dir, dirPath, vol, names, attrs, ids\)\) return false;' -and $lsW -match 'FileIdBothDirectoryRestartInfoClass' -and $lsW -match 'BitConverter\.ToUInt64\(buf, off \+ DirFileId\)' -and $lsW -match 'GetFileInformationByHandleEx\(dir, cls' -and $lsW -notmatch 'Delete|Dispose') 'H3 Windows: cleanup and the check share one listing routine, which reads names, attributes and file IDs through the open handle and changes nothing'
$cfL = Get-CsMember $lx 'static string UnixCheckFolder('
$drL = Get-CsMember $lx 'static void UnixDeleteRoot('
T ($cfL -match 'openat\(pfd, leaf, O_RDONLY \| O_DIRECTORY \| O_NOFOLLOW' -and $cfL -match 'Statx\(fd, "", AT_EMPTY_PATH\)' -and $cfL -match 'string loc = UnixFdPath\(fd\)' -and $cfL -match '\(s\.Mode & 0x3F\) != 0' -and $cfL -match 'UnixList\(fd, full, names, inos\)' -and $cfL -match 'return UnixId\(s\)' -and $cfL -notmatch 'unlinkat|fchmod') 'H3 Linux check: one descriptor (O_NOFOLLOW); type, real location (/proc/self/fd), owner, mode 700, emptiness and identity all through it; nothing changed'
T ($drL -match 'string loc = UnixFdPath\(fd\)' -and $drL -match '\(s\.Mode & 0x3F\) != 0' -and $drL.IndexOf('UnixFdPath(fd)') -lt $drL.IndexOf('Hook("after-check"')) 'H3 Linux cleanup: the top folder''s real location and mode 700 are checked through its descriptor before anything is deleted'
$layoutSrc = $ns -replace '\bVoidSafeTree\b', 'VoidSafeTreeLayoutCheck' -replace '\bVoidTokenOwner\b', 'VoidTokenOwnerLayoutCheck'
$lcOk = $false; $lcDetail = ''
try {
    Add-Type -TypeDefinition $layoutSrc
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
    T (@($r.Results | Where-Object { $_.Ok -eq $true -and $_.Check -match 'removed' }).Count -eq 0 -and (Get-Content $r.Files[1] -Raw) -match 'FAIL  B8') "H4 $($vm.D): no line reports the account as removed; the FAIL is in the written report"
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

Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
$out | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:hPasses passed, $script:hFails failed"
if ($script:hFails) { exit 1 }
