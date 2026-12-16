<#
  Tests for run-harness-safety.ps1 (the trusted launcher). PowerShell 7.3 or later.

    pwsh -NoProfile -File packs-src/tests/test-run-harness-safety.ps1

  Each case copies the five files the launcher reads (the launcher, the harness, the helpers, the engine and the guard)
  into a NEW folder in the system temp folder, changes one thing, and runs the launcher there in a child PowerShell with
  -CheckOnly (or, for the privacy case, without it). Nothing outside those new folders is changed; the folders are left
  in place and listed at the end (nothing is deleted).
#>
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$pwshPath = [Environment]::ProcessPath
$src = [ordered]@{
    'tests/run-harness-safety.ps1'                  = Join-Path $here 'run-harness-safety.ps1'
    'tests/test-harness-safety.ps1'                 = Join-Path $here 'test-harness-safety.ps1'
    'tests/windows-compat/VoidCompat.Helpers.ps1'   = Join-Path $here 'windows-compat/VoidCompat.Helpers.ps1'
    'tests/lib/IsolationGuard.ps1'                  = Join-Path $here 'lib/IsolationGuard.ps1'
    'app/LioEngine.ps1'                             = Join-Path $here '../app/LioEngine.ps1'
}
$made = [System.Collections.Generic.List[string]]::new(); $pass = 0; $fail = 0
function New-Copy {
    $root = Join-Path ([IO.Path]::GetTempPath()) "void-launcher-test-$([guid]::NewGuid())"
    [void][IO.Directory]::CreateDirectory($root); $made.Add($root)
    foreach ($k in $src.Keys) { $d = Join-Path $root $k; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $d)); [IO.File]::WriteAllText($d, [IO.File]::ReadAllText($src[$k])) }
    return $root
}
function Edit-Copy([string]$Root, [string]$Rel, [scriptblock]$Change) {
    $p = Join-Path $Root $Rel; $t = [IO.File]::ReadAllText($p); $n = & $Change $t
    if ($n -ceq $t) { throw "the change to $Rel did nothing" }
    [IO.File]::WriteAllText($p, $n)
}
function Invoke-Launcher([string]$Root, [switch]$Run) {
    $a = @('-NoProfile', '-File', (Join-Path $Root 'tests/run-harness-safety.ps1')); if (-not $Run) { $a += '-CheckOnly' }
    $o = & $pwshPath @a 2>&1 | Out-String
    return @{ Code = $LASTEXITCODE; Text = $o }
}
function Case([string]$Id, [string]$What, [int]$WantCode, [string]$WantText, [scriptblock]$Setup) {
    try {
        $r = New-Copy; & $Setup $r; $x = Invoke-Launcher $r
        $ok = ($x.Code -eq $WantCode) -and ($x.Text -match $WantText)
        if ($WantCode -eq 3) { $ok = $ok -and $x.Text -match 'REFUSED - nothing was run' -and $x.Text -notmatch 'ACCEPTED' }
    } catch { $ok = $false; $x = @{ Code = 'error'; Text = "$_" } }
    if ($ok) { $script:pass++; "PASS  $Id $What" } else { $script:fail++; "FAIL  $Id $What (exit $($x.Code)): $(($x.Text -split "`n" | Where-Object { $_ -match 'REFUSED|ACCEPTED|error' } | Select-Object -First 3) -join ' / ')" }
}
$H = 'tests/test-harness-safety.ps1'; $G = 'tests/lib/IsolationGuard.ps1'; $V = 'tests/windows-compat/VoidCompat.Helpers.ps1'; $E = 'app/LioEngine.ps1'
Case 'A0' 'the reviewed files unchanged: accepted' 0 'ACCEPTED - 27 reviewed exceptions' { param($r) }
Case 'M1' 'Invoke-Expression added to the harness' 3 'prohibited command Invoke-Expression' { param($r) Edit-Copy $r $H { param($t) $t + "`nInvoke-Expression 'Get-Date'`n" } }
Case 'M2' 'an alias of Invoke-Expression (iex) added' 3 'prohibited command Invoke-Expression' { param($r) Edit-Copy $r $H { param($t) $t + "`niex 'Get-Date'`n" } }
Case 'M3' 'one character changed inside a reviewed exception statement (X13)' 3 'X13 .*matched 0 time' { param($r) Edit-Copy $r $H { param($t) $t.Replace('. ([scriptblock]::Create($script:VoidProxyText))', '. ([scriptblock]::Create($script:VoidProxyText ))') } }
Case 'M4' 'a reviewed statement duplicated (X7 twice)' 3 'X7 .*matched 2 time' { param($r) Edit-Copy $r $H { param($t) $i = $t.IndexOf('    $m = [psobject].Assembly.GetType('); $j = $t.IndexOf("`n", $i); $t.Insert($j + 1, $t.Substring($i, $j - $i + 1)) } }
Case 'M5' 'a reviewed statement moved into another function' 3 'is not a reviewed exception' { param($r) Edit-Copy $r $H { param($t) $t + "`nfunction Other-Fn { `$psi = New-Object System.Diagnostics.ProcessStartInfo(`$Pwsh) }`n" } }
Case 'M6' 'Invoke-Tool changed (a comment added inside it)' 3 'C1: Invoke-Tool is not the reviewed function' { param($r) Edit-Copy $r $H { param($t) $i = $t.IndexOf('function Invoke-Tool'); $j = $t.IndexOf('{', $i); $t.Insert($j + 1, ' # changed') } }
Case 'M7' 'the racer argument loop changed (C2)' 3 'C2: the statement after P2a' { param($r) Edit-Copy $r $H { param($t) $t.Replace("foreach (`$a6 in '-c', `$racerText,", "foreach (`$a6 in '-c', `$racerText, 'x',") } }
Case 'M8' 'the racer text changed (C3)' 3 'C3: \$racerText' { param($r) Edit-Copy $r $H { param($t) $t.Replace("    '#!/bin/bash'", "    '#!/bin/bash -x'") } }
Case 'M9' 'a new dot-source added to the harness' 3 'a dot-source that is not reviewed' { param($r) Edit-Copy $r $H { param($t) $t + "`n. (Join-Path `$here 'other.ps1')`n" } }
Case 'M10' 'Start-Process added to the helpers' 3 'VoidCompat.Helpers.ps1 .*prohibited command Start-Process' { param($r) Edit-Copy $r $V { param($t) $t + "`nStart-Process /bin/true`n" } }
Case 'M11' '[scriptblock]::Create added to the guard' 3 'IsolationGuard.ps1 .*P-11' { param($r) Edit-Copy $r $G { param($t) $t + "`n`$sb = [scriptblock]::Create('Get-Date')`n" } }
Case 'M12' 'New-Module added to the engine' 3 'LioEngine.ps1 .*prohibited command New-Module' { param($r) Edit-Copy $r $E { param($t) $t + "`nNew-Module -ScriptBlock { }`n" } }
Case 'M13' 'a parse error in the guard' 3 'IsolationGuard.ps1: .*parse error' { param($r) Edit-Copy $r $G { param($t) $t + "`nfunction Broken {`n" } }
Case 'M14' 'the helpers file missing' 3 'VoidCompat.Helpers.ps1: .*does not exist' { param($r) $p = Join-Path $r $V; [IO.File]::Move($p, "$p.moved") }
Case 'M15' 'a class definition added to the harness' 3 'P-2b' { param($r) Edit-Copy $r $H { param($t) $t + "`nclass Sneaky { }`n" } }
Case 'M16' 'Get-Command of a protected command (Invoke-Expression) added' 3 'P-5r' { param($r) Edit-Copy $r $H { param($t) $t + "`n`$c = Get-Command -Name Invoke-Expression`n" } }
Case 'M17' 'a static member of a computed type added' 3 'K1' { param($r) Edit-Copy $r $H { param($t) $t + "`n`$x = (`$t)::Parse('1')`n" } }
Case 'M18' 'a .Module member added outside the reviewed statements' 3 'P-8 .*member \.Module' { param($r) Edit-Copy $r $H { param($t) $t + "`n`$mm = (Get-Command Get-Date).Module`n" } }
Case 'M19' 'pwsh by name added to the engine' 3 'P-12' { param($r) Edit-Copy $r $E { param($t) $t + "`npwsh -NoProfile -Command 1`n" } }
Case 'M20' 'a string naming a PowerShell API type added' 3 'P-10' { param($r) Edit-Copy $r $G { param($t) $t + "`n`$n = 'System.Management.Automation.PowerShell'`n" } }
# privacy and exit-code pass-through: statements added at the very top of the harness (constant Get-Command names, so
# no rule fires for them, and no pin covers them) reports what it can see of the launcher, then exits 7
$probe = @'
$launcherSeen = @(foreach ($n in 'launchResult', 'launchExceptions', 'launchDotSources', 'launchFiles', 'launchHere', 'launchCheckOnly', 'launchInfo', 'CheckOnly') { if (Get-Variable -Name $n -ErrorAction Ignore) { $n } }) + @(if (Get-Command -Name Get-P0Findings -CommandType Function -ErrorAction Ignore) { 'Get-P0Findings' }) + @(if (Get-Command -Name Test-P0GetCommand -CommandType Function -ErrorAction Ignore) { 'Test-P0GetCommand' }) + @(if (Get-Command -Name Resolve-P0Name -CommandType Function -ErrorAction Ignore) { 'Resolve-P0Name' })
Write-Output "PRIVACY-SEEN=[$($launcherSeen -join ',')]"; exit 7
'@
try {
    $r = New-Copy; Edit-Copy $r $H { param($t) $i = $t.IndexOf("`$ErrorActionPreference = 'Stop'"); $t.Insert($i, $probe + "`n") }
    $x = Invoke-Launcher $r -Run
    if ($x.Code -eq 7 -and $x.Text -match 'PRIVACY-SEEN=\[\]' -and $x.Text -match 'ACCEPTED') { $pass++; 'PASS  V1 the harness sees none of the launcher''s variables or rule functions, and its exit code (7) is passed through' }
    else { $fail++; "FAIL  V1 privacy / exit code (exit $($x.Code)): $(($x.Text -split "`n" | Where-Object { $_ -match 'PRIVACY|REFUSED' }) -join ' / ')" }
} catch { $fail++; "FAIL  V1 privacy / exit code: $_" }
foreach ($m in $made) { "NOTE  left in place (nothing is deleted): $m" }
''
"$pass passed, $fail failed"
if ($fail) { exit 1 }
exit 0
