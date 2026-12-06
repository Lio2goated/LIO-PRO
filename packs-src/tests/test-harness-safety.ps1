<#
  Regression tests for the test tools themselves (any OS, PowerShell 7). Nothing here touches Windows or real backups.
  H1  test-v1-restore.ps1 refuses to run on Windows BEFORE it touches any file (proved with -AssumeWindows).
  H2  windows-compat/Test-VoidWindowsCompat.ps1 (its functions in VoidCompat.Helpers.ps1), with every Windows command
      replaced: the temporary account is created DISABLED, removed only if THIS run created it and only by its SID,
      never after a failed creation or a name collision; cleanup always runs and its failures are reported; the report
      is always written; the run stops before any check if the engine is not pointed at the temporary folder; the
      Sandbox decision comes from the process token, not from USERNAME.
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
$helpers = Join-Path $here 'windows-compat/VoidCompat.Helpers.ps1'
$htext = Get-Content -LiteralPath $helpers -Raw
T ($htext -match 'New-LocalUser -Name \$Name -NoPassword -Disabled') 'H2 the temporary account is created with -Disabled'
T ($htext -notmatch 'Remove-LocalUser -Name') 'H2 no code removes a local account by name'

# The engine and the helpers, with the Windows commands replaced
$tmp0 = Join-Path $work 'pd0'; New-Item -ItemType Directory $tmp0 | Out-Null
$env:ProgramData = $tmp0
. (Join-Path $here '../app/LioEngine.ps1')
. $helpers
$ErrorActionPreference = 'Stop'
if (-not ('Microsoft.PowerShell.Commands.UserNotFoundException' -as [type])) { Add-Type -TypeDefinition 'namespace Microsoft.PowerShell.Commands { public class UserNotFoundException : System.Exception { public UserNotFoundException(string m) : base(m) {} } }' }
$M = 'S-1-5-21-1004336348-1177238915-682003330'
function New-Sid([string]$v) { [pscustomobject]@{ Value = $v; AccountDomainSid = [pscustomobject]@{ Value = ($v -replace '-\d+$', '') } } }
function Reset-FakeWin {
    $script:Users = [ordered]@{ "$M-500" = 'Administrator'; "$M-504" = 'WDAGUtilityAccount'; "$M-1001" = 'gamer' }
    $script:Calls = New-Object System.Collections.Generic.List[string]
    $script:Mode = @{}   # CollideAll, CreateThrows, CreateNoSid, RemoveFails, ThrowInB6, RemoveItemFails
    $script:NextRid = 2001
}
function New-NotFound($what) { New-Object System.Management.Automation.ErrorRecord((New-Object Microsoft.PowerShell.Commands.UserNotFoundException("User $what was not found.")), 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand', 'ObjectNotFound', $what) }
function Get-LocalUser {
    param($Name, $SID, $ErrorAction)
    if ($Name) {
        $script:Calls.Add("Get-LocalUser -Name $Name")
        if ($script:Mode.CollideAll -and $Name -like 'voidtest*') { return [pscustomobject]@{ Name = $Name; SID = (New-Sid "$M-1500") } }
        $hit = @($script:Users.Keys | Where-Object { $script:Users[$_] -eq $Name })
        if ($hit.Count) { return [pscustomobject]@{ Name = $Name; SID = (New-Sid $hit[0]) } }
        throw (New-NotFound $Name)
    }
    if ($SID) {
        if ($script:Users.Contains([string]$SID)) { return [pscustomobject]@{ Name = $script:Users[[string]$SID]; SID = (New-Sid ([string]$SID)) } }
        throw (New-NotFound $SID)
    }
    foreach ($k in $script:Users.Keys) { [pscustomobject]@{ Name = $script:Users[$k]; SID = (New-Sid $k); PrincipalSource = 'Local'; Enabled = $true } }
}
function New-LocalUser {
    param($Name, [switch]$NoPassword, [switch]$Disabled, $Description, $ErrorAction)
    $script:Calls.Add("New-LocalUser $Name NoPassword=$NoPassword Disabled=$Disabled")
    if ($script:Mode.CreateThrows) { $script:Users["$M-1777"] = $Name; throw 'The account could not be created (simulated, after partly creating it)' }
    $sid = "$M-$($script:NextRid)"; $script:NextRid++
    $script:Users[$sid] = $Name
    if ($script:Mode.CreateNoSid) { return [pscustomobject]@{ Name = $Name } }
    return [pscustomobject]@{ Name = $Name; SID = (New-Sid $sid) }
}
function Remove-LocalUser {
    param($SID, $Name, $ErrorAction)
    if ($Name) { $script:Calls.Add("Remove-LocalUser -Name $Name"); throw 'removing by name is not allowed in this test' }
    $script:Calls.Add("Remove-LocalUser -SID $SID")
    if ($script:Mode.RemoveFails) { throw 'Access is denied (simulated)' }
    if (-not $script:Users.Contains([string]$SID)) { throw (New-NotFound $SID) }
    $script:Users.Remove([string]$SID)
}
function Get-CimInstance { param($ClassName, $Filter) if ($ClassName -eq 'Win32_UserAccount') { foreach ($k in $script:Users.Keys) { [pscustomobject]@{ SID = $k } } } }
function Get-LioProfileListState([string]$Sid) { if ($Sid -in @("$M-1001", "$M-504")) { 'Present' } else { 'Absent' } }
function Get-LioAclInfo([string]$Path) { @{ OwnerSid = 'S-1-5-32-544'; Protected = $true; Rules = @(); IsLink = $false } }
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) { @{ Output = @(); ExitCode = 0 } }
function Test-LioAdmin { $true }
function Invoke-VoidV1Validate([string]$V1, [string]$Pack, [string]$Path) { @{ Exit = 0; Out = '{"file":"x","pack":"' + $Pack + '","state":"Ok"}' } }
$realGetLioLocalUserState = ${function:Get-LioLocalUserState}
$sandboxId = [pscustomobject]@{ Name = 'SANDBOX-PC\WDAGUtilityAccount'; User = [pscustomobject]@{ Value = "$M-504" } }
$normalId = [pscustomobject]@{ Name = 'MYPC\gamer'; User = [pscustomobject]@{ Value = "$M-1001" } }

function Invoke-Run([hashtable]$Mode = @{}, $Identity = $sandboxId, [string]$EnvUser = 'WDAGUtilityAccount', [switch]$NoTempUser, [string]$Answer = '', [string]$OutDir, [switch]$LioRootOutside) {
    Reset-FakeWin; $script:Mode = $Mode
    $t = Join-Path $work ("pd-" + [guid]::NewGuid()); New-Item -ItemType Directory $t | Out-Null
    $script:LioRoot = if ($LioRootOutside) { Join-Path $work 'elsewhere/LioTweaks' } else { Join-Path $t 'LioTweaks' }
    $script:BackupFile = Join-Path $script:LioRoot 'backup.json'
    if (-not $OutDir) { $OutDir = Join-Path $work ("out-" + [guid]::NewGuid()); New-Item -ItemType Directory $OutDir | Out-Null }
    if ($Mode.ThrowInB6) { Set-Item function:Get-LioLocalUserState { param($Sid) if ($Sid -like "$M-20*") { throw 'simulated crash in B6' }; & $realGetLioLocalUserState $Sid } }
    else { Set-Item function:Get-LioLocalUserState $realGetLioLocalUserState }
    $asked = @{ N = 0 }
    $files = Invoke-VoidCompat -Repo (Join-Path $here '../..') -Tmp $t -OutDir $OutDir -NoTempUser:$NoTempUser -Identity $Identity -EnvUserName $EnvUser -Ask { $asked.N++; $Answer }
    Set-Item function:Get-LioLocalUserState $realGetLioLocalUserState
    $res = $script:VoidCompatResults.ToArray()
    return @{ Files = @($files); Results = $res; Tmp = $t; Calls = @($script:Calls); Users = $script:Users; Asked = $asked.N
              Line = { param($pat) @($res | Where-Object { $_.Check -match $pat }) } }
}
function Get-R($run, $pat) { return ,@($run.Results | Where-Object { $_.Check -match $pat }) }   # always a list (one result would otherwise unroll into the dictionary itself)

# Sandbox evidence: the token decides, USERNAME alone never does
$e1 = Get-VoidSandboxEvidence $sandboxId 'WDAGUtilityAccount'
$e2 = Get-VoidSandboxEvidence $normalId 'WDAGUtilityAccount'
$e3 = Get-VoidSandboxEvidence ([pscustomobject]@{ Name = 'PC\WDAGUtilityAccount'; User = [pscustomobject]@{ Value = "$M-1001" } }) 'WDAGUtilityAccount'
$e4 = Get-VoidSandboxEvidence ([pscustomobject]@{ Name = 'PC\gamer'; User = [pscustomobject]@{ Value = "$M-504" } }) 'gamer'
T ($e1.IsSandbox -and -not $e2.IsSandbox -and -not $e3.IsSandbox -and -not $e4.IsSandbox) 'H2 Sandbox only when the token is WDAGUtilityAccount AND has RID 504; USERNAME=WDAGUtilityAccount alone is not Sandbox'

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
# 4. Created but Windows returned no SID: never removed (it cannot be matched by SID)
$r = Invoke-Run @{ CreateNoSid = $true }
T (-not @($r.Calls | Where-Object { $_ -like 'Remove-LocalUser*' }).Count -and (Get-R $r '^B6 temporary account created')[0].Detail -match 'did not return the SID') 'H2 no SID returned: never removed, and the report tells a person to check'
# 5. A check crashes after the account was created: the outer cleanup removes it by its SID, the crash is reported
$r = Invoke-Run @{ ThrowInB6 = $true }
T ((Get-R $r '^B stopped').Count -and -not (Get-R $r '^B stopped')[0].Ok) 'H2 crash after creation: reported as a failure (B stopped)'
T (@($r.Calls | Where-Object { $_ -match "^Remove-LocalUser -SID $M-2001$" }).Count -eq 1 -and -not @($r.Users.Values | Where-Object { $_ -like 'voidtest*' }).Count) 'H2 crash after creation: the account is still removed, by its SID'
T ((Get-R $r '^CLEANUP temporary account').Count -and $null -eq (Get-R $r '^CLEANUP temporary account')[0].Ok -and (Get-R $r '^E1').Count) 'H2 crash after creation: cleanup reported, and the later sections still ran'
T ($r.Files.Count -eq 2 -and -not (Test-Path $r.Tmp)) 'H2 crash after creation: report written, temporary folder removed'
# 6. Removal fails: a visible CLEANUP failure with the exact command to run
$r = Invoke-Run @{ RemoveFails = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match "Remove-LocalUser -SID $M-2001") "H2 removal fails: reported as a CLEANUP failure naming the SID ($($cl[0].Detail))"
T ($r.Files.Count -eq 2 -and (Get-Content $r.Files[1] -Raw) -match 'FAIL  CLEANUP temporary account' -and -not (Test-Path $r.Tmp)) 'H2 removal fails: the failure is in the written report; the temporary folder is still removed'
# 7. Not Sandbox: asks; without SANDBOX no account; -NoTempUser does not ask at all
$r = Invoke-Run -Identity $normalId -EnvUser 'WDAGUtilityAccount'
T ($r.Asked -eq 1 -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count) 'H2 USERNAME says Sandbox but the token does not: asked, and without SANDBOX no account is created'
$r = Invoke-Run -Identity $normalId -NoTempUser
T ($r.Asked -eq 0 -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count) 'H2 -NoTempUser: no question, no account'
$r = Invoke-Run -Identity $normalId -Answer 'SANDBOX'
T (@($r.Calls | Where-Object { $_ -like 'New-LocalUser*Disabled=True' }).Count -eq 1 -and @($r.Calls | Where-Object { $_ -like 'Remove-LocalUser -SID*' }).Count -eq 1) 'H2 typed SANDBOX: the disabled account is created and removed by its SID'
# 8. The report folder cannot be written: the report goes to the system temporary folder instead
$r = Invoke-Run -OutDir (Join-Path $work 'no/such/folder')
T ($r.Files.Count -eq 2 -and (Test-Path $r.Files[1]) -and $r.Files[1].StartsWith([IO.Path]::GetTempPath())) "H2 report folder unwritable: report written to the temporary folder instead ($($r.Files -join ', '))"
foreach ($f in $r.Files) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
# 9. The temporary folder cannot be removed: a visible CLEANUP failure
$realRemoveItem = Get-Command Remove-Item -CommandType Cmdlet
function Remove-Item { param([string]$LiteralPath, [switch]$Recurse, [switch]$Force, $ErrorAction) if ($LiteralPath -like (Join-Path $work 'pd-*')) { throw 'The process cannot access the file (simulated)' }; & $realRemoveItem -LiteralPath $LiteralPath -Recurse:$Recurse -Force:$Force }
$r = Invoke-Run
Remove-Item function:Remove-Item
$cf = Get-R $r '^CLEANUP temporary folder'
T ($cf.Count -and -not $cf[0].Ok -and (Get-Content $r.Files[1] -Raw) -match 'FAIL  CLEANUP temporary folder') "H2 temporary folder not removable: reported as a CLEANUP failure in the written report ($($cf[0].Detail))"
& $realRemoveItem -LiteralPath $r.Tmp -Recurse -Force -ErrorAction SilentlyContinue
# 10. The engine is not pointed at the temporary folder: stop before any check or account
$r = Invoke-Run -LioRootOutside
T ((Get-R $r '^SAFETY').Count -and -not (Get-R $r '^SAFETY')[0].Ok -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count -and -not (Get-R $r '^A1').Count -and -not (Get-R $r '^D').Count) 'H2 engine not in the temporary folder: stopped before every check, no account, no save'
T ($r.Files.Count -eq 2 -and -not (Test-Path (Join-Path $work 'elsewhere'))) 'H2 engine not in the temporary folder: report written, nothing created outside'

Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
$out | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:hPasses passed, $script:hFails failed"
if ($script:hFails) { exit 1 }
