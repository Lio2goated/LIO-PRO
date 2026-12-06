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
    $script:Mode = @{}   # CollideAll, CreateThrows, CreateNoSid, RemoveFails, ThrowInB6, StillThere, VerifyFail, PlantLink
    $script:NextRid = 2001; $script:RemovedSids = @()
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
        if ($script:Mode.VerifyFail -and [string]$SID -in $script:RemovedSids) {
            # What Windows might answer instead of "not found" when the removal is checked
            switch ($script:Mode.VerifyFail) {
                'access' { throw (New-Object System.Management.Automation.ErrorRecord((New-Object System.UnauthorizedAccessException('Access is denied.')), 'AccessDenied,Microsoft.PowerShell.Commands.GetLocalUserCommand', 'PermissionDenied', $SID)) }
                'module' { throw (New-Object System.Management.Automation.ErrorRecord((New-Object System.Management.Automation.CommandNotFoundException('Get-LocalUser')), 'CommandNotFoundException', 'ObjectNotFound', 'Get-LocalUser')) }
                'rpc' { throw (New-Object System.Management.Automation.ErrorRecord((New-Object System.Runtime.InteropServices.COMException('The RPC server is unavailable.', -2147023174)), 'RpcServerUnavailable,Microsoft.PowerShell.Commands.GetLocalUserCommand', 'ResourceUnavailable', $SID)) }
                'othertype' { throw (New-Object System.Management.Automation.ErrorRecord((New-Object System.Exception("User $SID was not found.")), 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand', 'ObjectNotFound', $SID)) }
                'otherid' { throw (New-Object System.Management.Automation.ErrorRecord((New-Object Microsoft.PowerShell.Commands.UserNotFoundException("User $SID was not found.")), 'UserNotFound', 'ObjectNotFound', $SID)) }
            }
        }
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
    if ($script:Mode.PlantLink -and -not $script:Planted) { New-Item -ItemType SymbolicLink -Path (Join-Path $script:CurTmp 'LioTweaks/planted-link') -Target $script:Outside | Out-Null; $script:Planted = $true }
    @{ Exit = 0; Out = '{"file":"x","pack":"' + $Pack + '","state":"Ok"}' }
}
$realGetLioLocalUserState = ${function:Get-LioLocalUserState}
$sandboxId = [pscustomobject]@{ Name = 'SANDBOX-PC\WDAGUtilityAccount'; User = [pscustomobject]@{ Value = "$M-504" } }
$normalId = [pscustomobject]@{ Name = 'MYPC\gamer'; User = [pscustomobject]@{ Value = "$M-1001" } }

function Invoke-Run([hashtable]$Mode = @{}, $Identity = $sandboxId, [string]$EnvUser = 'WDAGUtilityAccount', [switch]$NoTempUser, [string]$Answer = '', [string]$OutDir, [switch]$LioRootOutside, [string]$Tmp) {
    Reset-FakeWin; $script:Mode = $Mode; $script:Planted = $false
    if ($Tmp) { $t = $Tmp } else { $made = New-VoidTempFolder; if (-not $made.Ok) { throw "test setup: $($made.Problem)" }; $t = $made.Path }
    $script:CurTmp = $t
    $script:LioRoot = if ($LioRootOutside) { Join-Path $work 'elsewhere/LioTweaks' } else { Join-Path $t 'LioTweaks' }
    $script:BackupFile = Join-Path $script:LioRoot 'backup.json'
    if (-not $OutDir) { $OutDir = Join-Path $work ("out-" + [guid]::NewGuid()); New-Item -ItemType Directory $OutDir | Out-Null }
    if ($Mode.CleanupThrows) { Set-Item function:Get-LioLocalUserState { param($Sid) if ($Sid -like "$M-20*") { throw (New-Object System.InvalidOperationException('simulated crash inside cleanup')) }; & $realGetLioLocalUserState $Sid } }
    elseif ($Mode.ThrowInB6) { Set-Item function:Get-LioLocalUserState { param($Sid) if ($Sid -like "$M-20*" -and $script:Users.Contains([string]$Sid)) { throw 'simulated crash in B6' }; & $realGetLioLocalUserState $Sid } }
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
# 5b. The cleanup step itself crashes: reported as a CLEANUP failure; the temporary folder is still cleaned and the report written
$r = Invoke-Run @{ CleanupThrows = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match 'cleanup stopped' -and $cl[0].Detail -match "Get-LocalUser -SID $M-2001" -and $r.Files.Count -eq 2 -and -not (Test-Path $r.Tmp)) "H2 cleanup itself crashes: visible CLEANUP failure, folder still cleaned, report written ($($cl[0].Detail))"
# 6. Removal fails: a visible CLEANUP failure with the exact command to run
$r = Invoke-Run @{ RemoveFails = $true }
$cl = Get-R $r '^CLEANUP temporary account'
T ($cl.Count -and -not $cl[0].Ok -and $cl[0].Detail -match "-SID $M-2001") "H2 removal fails: reported as a CLEANUP failure naming the SID ($($cl[0].Detail))"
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
# 9. A link appears inside the temporary folder during the run: cleanup never follows it; what it points to is untouched
$script:Outside = Join-Path $work 'outside-target'; New-Item -ItemType Directory $script:Outside -Force | Out-Null
Set-Content -LiteralPath (Join-Path $script:Outside 'precious.txt') 'must survive'
$r = Invoke-Run @{ PlantLink = $true }
$cf = Get-R $r '^CLEANUP temporary folder'
T ($script:Planted -and $cf.Count -and -not $cf[0].Ok -and $cf[0].Detail -match 'link' -and (Get-Content $r.Files[1] -Raw) -match 'FAIL  CLEANUP temporary folder') "H2 link planted inside: reported as a CLEANUP failure ($($cf[0].Detail))"
T ((Test-Path (Join-Path $script:Outside 'precious.txt')) -and (Get-Content (Join-Path $script:Outside 'precious.txt')) -eq 'must survive') 'H2 link planted inside: the folder it points to and its file are untouched'
T ((Test-Path -LiteralPath (Join-Path $r.Tmp 'LioTweaks/planted-link')) -and @(Get-ChildItem -LiteralPath (Join-Path $r.Tmp 'LioTweaks') -Force | Where-Object { $_.Name -ne 'planted-link' }).Count -eq 0) 'H2 link planted inside: the link (and the folders holding it) left in place, every other file deleted'
[IO.File]::Delete((Join-Path $r.Tmp 'LioTweaks/planted-link')); [void](Remove-VoidTree $r.Tmp)
# 10. The engine is not pointed at the temporary folder: stop before any check or account, delete nothing
$r = Invoke-Run -LioRootOutside
T ((Get-R $r '^SAFETY').Count -and -not (Get-R $r '^SAFETY')[0].Ok -and -not @($r.Calls | Where-Object { $_ -like 'New-LocalUser*' }).Count -and -not (Get-R $r '^A1').Count -and -not (Get-R $r '^D').Count) 'H2 engine not in the temporary folder: stopped before every check, no account, no save'
T ($r.Files.Count -eq 2 -and -not (Test-Path (Join-Path $work 'elsewhere')) -and (Test-Path -LiteralPath $r.Tmp)) 'H2 engine not in the temporary folder: report written, nothing created outside, nothing deleted'
[void](Remove-VoidTree $r.Tmp)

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
[void](Remove-VoidTree $good.Path)
[IO.Directory]::Delete($linkDir); Remove-Item -LiteralPath $nonEmpty -Recurse -Force; Remove-Item -LiteralPath $fileNamed -Force; [IO.Directory]::Delete($linkTemp)
# Remove-VoidTree on its own: nested folders and files go; links (to a folder and to a file) are left; targets untouched
$tree = New-VoidTempFolder; $tp = $tree.Path
New-Item -ItemType Directory (Join-Path $tp 'a/b/c') -Force | Out-Null; Set-Content (Join-Path $tp 'a/b/c/f.txt') 'x'; Set-Content (Join-Path $tp 'top.txt') 'x'
$ro = Join-Path $tp 'a/readonly.txt'; Set-Content $ro 'x'; (Get-Item $ro).Attributes = 'ReadOnly'
$tgtFile = Join-Path $work 'target-file.txt'; Set-Content $tgtFile 'keep'
New-Item -ItemType SymbolicLink -Path (Join-Path $tp 'a/dirlink') -Target $linkTarget | Out-Null
New-Item -ItemType SymbolicLink -Path (Join-Path $tp 'filelink') -Target $tgtFile | Out-Null
$del = Remove-VoidTree $tp
T (-not $del.Ok -and @($del.Problems).Count -eq 2 -and (Test-Path -LiteralPath (Join-Path $tp 'a/dirlink')) -and (Test-Path -LiteralPath (Join-Path $tp 'filelink'))) "H3 Remove-VoidTree leaves both links in place and reports them ($(@($del.Problems).Count) problems)"
T (-not (Test-Path (Join-Path $tp 'a/b')) -and -not (Test-Path (Join-Path $tp 'top.txt')) -and -not (Test-Path $ro)) 'H3 Remove-VoidTree deletes the ordinary files and folders (including a read-only file)'
T ((Get-Content (Join-Path $linkTarget 'precious.txt')) -eq 'keep' -and (Get-Content $tgtFile) -eq 'keep') 'H3 Remove-VoidTree never touches what a link points to'
[IO.Directory]::Delete((Join-Path $tp 'a/dirlink')); [IO.File]::Delete((Join-Path $tp 'filelink')); $del2 = Remove-VoidTree $tp
T ($del2.Ok -and -not (Test-Path $tp)) 'H3 with the links gone, Remove-VoidTree removes the whole folder'
$topLink = Join-Path $work 'top-link'; New-Item -ItemType SymbolicLink -Path $topLink -Target $linkTarget | Out-Null
$del3 = Remove-VoidTree $topLink
T (-not $del3.Ok -and (Test-Path (Join-Path $linkTarget 'precious.txt'))) 'H3 Remove-VoidTree given a link itself: refuses, nothing behind it deleted'
T ((Get-Content -LiteralPath $helpers -Raw) -notmatch 'Remove-Item' -and (Get-Content -LiteralPath $compat -Raw) -notmatch 'Remove-Item') 'H3 the compatibility script and its helpers never call Remove-Item (no recursive delete that could follow links)'

# =====================================================================
$out.Add(''); $out.Add('== H4. Temporary account removal counts only when Windows confirms the exact SID is gone')
# =====================================================================
foreach ($vm in @(@{ K = 'VerifyFail'; V = 'access'; D = 'access denied' }, @{ K = 'VerifyFail'; V = 'module'; D = 'the LocalAccounts module is missing' }, @{ K = 'VerifyFail'; V = 'rpc'; D = 'an RPC error' },
                 @{ K = 'VerifyFail'; V = 'othertype'; D = 'the right error id with another exception type' }, @{ K = 'VerifyFail'; V = 'otherid'; D = 'the right exception with another error id' },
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
$g1 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -Ask { 'SANDBOX' }
$g2 = Confirm-VoidIsolated -Purpose 'x' -Identity $sandboxId -Ask { 'sandbox' }
$g3 = Confirm-VoidIsolated -Purpose 'x' -Identity $sandboxId -Ask { 'SANDBOX' }
$g4 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -Ask { 'SANDBOX' }
$g5 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -Ask { 'THIS-PC-IS-DISPOSABLE' }
$g6 = Confirm-VoidIsolated -Purpose 'x' -Identity $normalId -ThrowawayMachine -ConfirmPhrase 'THIS-PC-IS-DISPOSABLE'
$g7 = Confirm-VoidIsolated -Purpose 'x' -Identity $null -ThrowawayMachine -ConfirmPhrase 'THIS-PC-IS-DISPOSABLE'
$g8 = Confirm-VoidIsolated -Purpose 'x' -Identity ([pscustomobject]@{ Name = 'PC\gamer'; User = [pscustomobject]@{ Value = "$M-1001" } }) -ConfirmPhrase 'SANDBOX'
T (-not $g1.Allowed) "H5 everyday PC, no -ThrowawayMachine: refused even if SANDBOX is typed ($($g1.Reason))"
T (-not $g2.Allowed -and $g3.Allowed) 'H5 Sandbox: only the exact phrase SANDBOX (case-sensitive) allows it'
T (-not $g4.Allowed -and $g5.Allowed -and $g6.Allowed) 'H5 -ThrowawayMachine: only THIS-PC-IS-DISPOSABLE allows it (typed or passed)'
T (-not $g7.Allowed -and -not $g8.Allowed) 'H5 unknown account, or a phrase without the matching machine type: refused'
foreach ($sc in @(@{ P = 'fixtures/v1/capture-on-windows.ps1'; Args = @('-Original', 'x.ps1'); Exit = 2 }, @{ P = 'test-windows.ps1'; Args = @('-AppDir', 'x'); Exit = 2 }, @{ P = 'test-windows.ps1'; Args = @('-AppDir', 'x', '-ThrowawayMachine', '-ConfirmPhrase', 'THIS-PC-IS-DISPOSABLE'); Exit = 2 })) {
    $f = Join-Path $here $sc.P
    $a2 = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$null)
    $st = @($a2.EndBlock.Statements)
    $ok = ($st[0].Extent.Text -match 'IsolationGuard\.ps1' -and $st[1].Extent.Text -match 'Test-VoidIsWindows' -and $st[1].Extent.Text -match 'exit 2' -and $st[2].Extent.Text -match 'Confirm-VoidIsolated' -and $st[3].Extent.Text -match 'Allowed' -and $st[3].Extent.Text -match 'exit 2')
    T $ok "H5 $($sc.P): the first statements load the guard, refuse non-Windows, ask for confirmation and refuse without it - before anything else"
    $before = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Force | ForEach-Object Name)
    $o = & $Pwsh -NoProfile -File $f @($sc.Args) 2>&1 | Out-String; $code = $LASTEXITCODE
    $after = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Force | ForEach-Object Name)
    T ($code -eq $sc.Exit -and $o -match 'REFUSED' -and @($after | Where-Object { $_ -notin $before }).Count -eq 0) "H5 $($sc.P) $($sc.Args -join ' '): refused here (not Windows), exit $code, nothing created"
}
$mg = Join-Path $here 'fixtures/v1/make-genuine-fixtures.ps1'
$a3 = [System.Management.Automation.Language.Parser]::ParseFile($mg, [ref]$null, [ref]$null)
T ($a3.EndBlock.Statements[0] -is [System.Management.Automation.Language.IfStatementAst] -and $a3.EndBlock.Statements[0].Extent.Text -match 'Win32NT' -and $a3.EndBlock.Statements[0].Extent.Text -match 'exit 3') 'H5 make-genuine-fixtures.ps1: refusing Windows is its first statement'
$genDir = Join-Path $here 'fixtures/v1/genuine'; $genBefore = (Get-ChildItem $genDir -Recurse -File | ForEach-Object { (Get-FileHash $_.FullName).Hash }) -join ','
$o = & $Pwsh -NoProfile -File $mg -AssumeWindows 2>&1 | Out-String; $code = $LASTEXITCODE
T ($code -eq 3 -and $o -match 'REFUSED' -and ((Get-ChildItem $genDir -Recurse -File | ForEach-Object { (Get-FileHash $_.FullName).Hash }) -join ',') -eq $genBefore) "H5 make-genuine-fixtures.ps1 -AssumeWindows: refused (exit $code), fixtures untouched"
$wf = Get-Content -LiteralPath (Join-Path $here '../../.github/workflows/windows-test.yml') -Raw
T (@([regex]::Matches($wf, 'test-windows\.ps1 -ThrowawayMachine -ConfirmPhrase THIS-PC-IS-DISPOSABLE')).Count -eq 2 -and @([regex]::Matches($wf, 'test-windows\.ps1')).Count -eq 2) 'H5 the GitHub Actions workflow (throwaway runners) is the only place that passes the confirmation, on both test-windows.ps1 lines'
T ((Get-Content -LiteralPath (Join-Path $here 'fixtures/v1/capture-on-windows.ps1') -Raw) -notmatch '\$env:USERNAME') 'H5 capture-on-windows.ps1 no longer decides Sandbox from USERNAME'

Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
$out | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:hPasses passed, $script:hFails failed"
if ($script:hFails) { exit 1 }
