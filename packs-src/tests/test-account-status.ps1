<#
  Unit tests for the REAL account-status and owner-list functions in LioEngine.ps1 (any OS, PowerShell 7).
  Only the Windows sources are replaced: Get-LocalUser (with the exact error record Windows PowerShell 5.1's
  LocalAccounts module throws) and the profile-list reader. Get-LioMachineSid, Get-LioLocalUserState,
  Get-LioAccountStatus, Test-LioOwnerList and Test-LioJsonList run unchanged.
  The same questions are asked of real Windows by windows-compat/Test-VoidWindowsCompat.ps1 (NOT RUN here).
    pwsh -NoProfile -File test-account-status.ps1 [-Engine <file>]
#>
param([string]$Engine = (Join-Path $PSScriptRoot '../app/LioEngine.ps1'))
$ErrorActionPreference = 'Stop'
$env:ProgramData = Join-Path ([IO.Path]::GetTempPath()) ("lioacct-" + [guid]::NewGuid())
. (Resolve-Path $Engine).Path
$ErrorActionPreference = 'Stop'
$results = New-Object System.Collections.Generic.List[string]; $script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++; $results.Add("PASS  $msg") } else { $script:fails++; $results.Add("FAIL  $msg") } }

# Stand-in for the LocalAccounts module's exception type (it does not exist outside Windows)
if (-not ('Microsoft.PowerShell.Commands.UserNotFoundException' -as [type])) {
    Add-Type -TypeDefinition 'namespace Microsoft.PowerShell.Commands { public class UserNotFoundException : System.Exception { public UserNotFoundException(string m) : base(m) {} } }'
}
if (-not ('LioTest.OtherException' -as [type])) { Add-Type -TypeDefinition 'namespace LioTest { public class OtherException : System.Exception { public OtherException(string m) : base(m) {} } }' }
function New-Sid([string]$v) { $d = $v -replace '-\d+$', ''; [pscustomobject]@{ Value = $v; AccountDomainSid = [pscustomobject]@{ Value = $d } } }
function New-User([string]$Name, [string]$Sid) { [pscustomobject]@{ Name = $Name; SID = (New-Sid $Sid) } }
$M = 'S-1-5-21-1004336348-1177238915-682003330'
$script:Users = @((New-User 'Administrator' "$M-500"), (New-User 'Guest' "$M-501"), (New-User 'DefaultAccount' "$M-503"), (New-User 'WDAGUtilityAccount' "$M-504"), (New-User 'gamer' "$M-1001"))
$script:LookupMode = 'normal'   # normal | throw-list | access-denied | not-found-other-type | not-found-other-id | wrong-sid | empty | missing-module
function Get-LocalUser {
    param($SID, $Name, $ErrorAction)
    switch ($script:LookupMode) {
        'missing-module' { throw (New-Object System.Management.Automation.ErrorRecord((New-Object System.Management.Automation.CommandNotFoundException('Get-LocalUser')), 'CommandNotFoundException', 'ObjectNotFound', 'Get-LocalUser')) }
        'throw-list' { if (-not $SID) { throw 'RPC server is unavailable' } }
        'access-denied' { if ($SID) { throw (New-Object System.Management.Automation.ErrorRecord((New-Object System.UnauthorizedAccessException('Access denied.')), 'AccessDenied,Microsoft.PowerShell.Commands.GetLocalUserCommand', 'PermissionDenied', $SID)) } }
    }
    if (-not $SID) { return $script:Users }
    $hit = @($script:Users | Where-Object { $_.SID.Value -eq [string]$SID })
    if ($script:LookupMode -eq 'wrong-sid') { return $script:Users[0] }
    if ($script:LookupMode -eq 'empty') { return }
    if ($hit.Count) { return $hit[0] }
    $id = 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand'; $ex = New-Object Microsoft.PowerShell.Commands.UserNotFoundException("User $SID was not found.")
    if ($script:LookupMode -eq 'not-found-other-type') { $ex = New-Object LioTest.OtherException("User $SID was not found.") }
    if ($script:LookupMode -eq 'not-found-other-id') { $id = 'UserNotFound' }
    throw (New-Object System.Management.Automation.ErrorRecord($ex, $id, 'ObjectNotFound', $SID))
}
$script:Profiles = @{}   # SID -> 'Present' | 'Absent' | 'Error'
function Get-LioProfileListState([string]$Sid) { if ($script:Profiles.ContainsKey($Sid)) { return $script:Profiles[$Sid] }; return 'Absent' }

# ---------------- this PC's account-domain SID ----------------
Check ((Get-LioMachineSid) -eq $M) "machine SID taken from the built-in Administrator (RID 500): $(Get-LioMachineSid)"
$script:Users[0].Name = 'LocalBoss'
Check ((Get-LioMachineSid) -eq $M) 'built-in Administrator renamed: still found by its RID'
$keep = $script:Users; $script:Users = @($keep | Where-Object { $_.SID.Value -notmatch '-500$' })
Check ($null -eq (Get-LioMachineSid)) 'no account with RID 500 listed: machine SID unknown (nothing is ever pruned)'
$script:Users = @($keep) + @(New-User 'odd' 'S-1-5-21-9-9-9-1002')
Check ($null -eq (Get-LioMachineSid)) 'a listed account from another account domain: inconsistent, machine SID unknown'
$script:Users = @($keep) + @(New-User 'Administrator2' "S-1-5-21-7-7-7-500")
Check ($null -eq (Get-LioMachineSid)) 'two accounts with RID 500: inconsistent, machine SID unknown'
$script:Users = @($keep) + @([pscustomobject]@{ Name = 'nosid'; SID = $null })
Check ($null -eq (Get-LioMachineSid)) 'an account listed without a SID: machine SID unknown'
$script:Users = $keep
foreach ($mode in 'throw-list', 'missing-module') { $script:LookupMode = $mode; Check ($null -eq (Get-LioMachineSid)) "Get-LocalUser fails ($mode): machine SID unknown"; $script:LookupMode = 'normal' }
$script:Users = @((New-User 'Administrator' "$M-500"))
Check ((Get-LioMachineSid) -eq $M) 'only the built-in Administrator listed (every other account removed): still found'
$script:Users = $keep

# ---------------- one local account: Present / Absent / Error ----------------
Check ((Get-LioLocalUserState "$M-1001") -eq 'Present') 'an existing local account: Present'
Check ((Get-LioLocalUserState "$M-1099") -eq 'Absent') "no such local account (UserNotFoundException + error ID UserNotFound,...GetLocalUserCommand): Absent"
$cases = @(@('not-found-other-type', 'the right error ID with a different exception type'), @('not-found-other-id', 'the right exception type with a different error ID'),
           @('access-denied', 'access denied'), @('missing-module', 'the LocalAccounts module is missing (e.g. 32-bit PowerShell)'),
           @('wrong-sid', 'Windows returns a user with a different SID'), @('empty', 'Windows returns nothing and no error'))
foreach ($c in $cases) { $script:LookupMode = $c[0]; $got = Get-LioLocalUserState "$M-1099"; $script:LookupMode = 'normal'; Check ($got -eq 'Error') "$($c[1]): Error, never Absent (got $got)" }

# ---------------- the whole decision ----------------
$script:Profiles = @{ "$M-1001" = 'Present'; "$M-1002" = 'Error' }
$rules = @(@("$M-1001", 'Exists', 'local account with a profile'), @("$M-1099", 'Deleted', 'local account: no profile, and this PC''s account database has no such user'),
           @("$M-500", 'Exists', 'local account without a profile that still exists'), @("$M-1002", 'Unknown', 'profile list unreadable'),
           @('S-1-5-21-111-222-333-1105', 'Unknown', 'a domain account (other account domain)'), @('S-1-12-1-1-2-3-4', 'Unknown', 'a Microsoft Entra ID account'),
           @('S-1-5-18', 'Unknown', 'a well-known system SID'), @("$M-1099-7", 'Unknown', 'a SID that only starts with this PC''s domain'), @('S-1-5-21-1004336348-1177238915-68200333-1099', 'Unknown', 'a SID whose domain differs in one digit'),
           @('garbage', 'Unknown', 'not a SID'))
foreach ($r in $rules) { $got = Get-LioAccountStatus $r[0]; Check ($got -eq $r[1]) "$($r[2]): $($r[1]) (got $got)" }
foreach ($mode in 'access-denied', 'missing-module', 'not-found-other-type', 'throw-list') { $script:LookupMode = $mode; $got = Get-LioAccountStatus "$M-1099"; $script:LookupMode = 'normal'; Check ($got -eq 'Unknown') "no profile and Get-LocalUser fails ($mode): Unknown (got $got)" }

# ---------------- Owners lists ----------------
$owner = @(@('{"Owners":[]}', $true, 'empty array'), @('{"Owners":["S-1-5-21-1-2-3-1001"]}', $true, 'one SID'), @('{"Owners":["S-1-5-21-1-2-3-1001","S-1-5-21-1-2-3-1002"]}', $true, 'two SIDs'),
           @('{"Owners":null}', $false, 'null'), @('{}', $false, 'missing'), @('{"Owners":"S-1-5-21-1-2-3-1001"}', $false, 'a plain string'), @('{"Owners":{}}', $false, 'an object'),
           @('{"Owners":[null]}', $false, '[null]'), @('{"Owners":[""]}', $false, '[""]'), @('{"Owners":[1]}', $false, '[1]'))
foreach ($o in $owner) { $got = Test-LioOwnerList ($o[0] | ConvertFrom-Json); Check ($got -eq $o[1]) "Owners as $($o[2]): $(if ($o[1]) { 'accepted' } else { 'rejected' }) (got $got)" }
$al = New-Object System.Collections.ArrayList; [void]$al.Add('S-1-5-21-1-2-3-1001')
Check ((Test-LioOwnerList @{ Owners = $al }) -and (Test-LioOwnerList @{ Owners = (New-Object System.Collections.ArrayList) })) 'Owners as an ArrayList (another list type a JSON reader may return): accepted'
Check (-not (Test-LioOwnerList @{ Owners = @{ a = 1 } }) -and -not (Test-LioOwnerList @{ Owners = 'x' })) 'Owners as a dictionary or a string in memory: rejected'
# A one-owner list written by the engine reads back as a list (the read-back after every save now checks it too)
$b = @{ 'power-plan' = @{ Type = 'plan'; Owners = @('S-1-5-21-1-2-3-1001') } }
$json = ConvertTo-Json -InputObject $b -Depth 8 -Compress
Check ($json -match '"Owners":\["S-1-5-21-1-2-3-1001"\]') "a one-owner list is written as a JSON array: $json"
Check (Test-LioOwnerList (($json | ConvertFrom-Json).'power-plan')) 'and reads back as a valid list'

Remove-Item -LiteralPath $env:ProgramData -Recurse -Force -ErrorAction SilentlyContinue
$results | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:passes passed, $script:fails failed"
if ($script:fails) { exit 1 }
