<#
  Functions for Test-VoidWindowsCompat.ps1. Kept in their own file so test-harness-safety.ps1 can run the whole
  compatibility run on any OS with the Windows commands replaced, and check the account handling, cleanup and report.
  Load ORDER: this file first (it also loads ..\lib\IsolationGuard.ps1), then create the temporary folder with
  New-VoidTempFolder, point $env:ProgramData at it, and only then load the engine (LioEngine.ps1).
#>
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/IsolationGuard.ps1')

# ---------------- report ----------------
$script:VoidCompatResults = New-Object System.Collections.Generic.List[object]
function Add-VoidResult($Ok, [string]$Name, $Detail) {
    $script:VoidCompatResults.Add([ordered]@{ Ok = $Ok; Check = $Name; Detail = [string]$Detail })
    $tag = if ($null -eq $Ok) { 'NOTE' } elseif ($Ok) { 'PASS' } else { 'FAIL' }
    Write-Host ("{0}  {1}  {2}" -f $tag, $Name, $Detail)
}
function Check($ok, $name, $detail) { Add-VoidResult ([bool]$ok) $name $detail }
function Note($name, $detail) { Add-VoidResult $null $name $detail }
# A section that throws is reported as a failure; the run carries on with the next section
function Invoke-VoidSection([string]$Name, [scriptblock]$Body) {
    try { & $Body } catch { Add-VoidResult $false "$Name stopped" "$($_.Exception.GetType().FullName): $($_.Exception.Message)" }
}

# Windows Sandbox evidence, the temporary-folder checks and the link-safe delete are in ..\lib\IsolationGuard.ps1

# ---------------- the temporary local account ----------------
# Returns @{ Created; Name; Sid; Problem }. Created is $true ONLY when this call created the account and Windows
# returned its SID. An existing account with that name, a failed creation, or a creation without a SID is never
# 'created by this run', so it is never removed by this run.
# New-LocalUser accepts a description of at most 48 characters (longer ones fail before any account is made)
$script:VoidTempUserDescription = 'Void Gaming Tweaks compat test (temporary)'
# Exactly Windows PowerShell 5.1's "no such local user": exception UserNotFoundException AND error id
# UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand (the same strict test as the engine's Get-LioLocalUserState)
function Test-VoidUserNotFoundError($ErrorRecord) {
    try {
        return ($ErrorRecord -and $ErrorRecord.Exception -and $ErrorRecord.Exception.GetType().FullName -ceq 'Microsoft.PowerShell.Commands.UserNotFoundException' -and
                [string]$ErrorRecord.FullyQualifiedErrorId -ceq 'UserNotFound,Microsoft.PowerShell.Commands.GetLocalUserCommand')
    } catch { return $false }
}
function New-VoidTempUser([string]$Name) {
    $r = [ordered]@{ Created = $false; Name = $Name; Sid = $null; Problem = $null }
    # Only Windows' exact "no such user" lets the run go ahead; any other answer (an existing account, any error) means: create nothing
    try { [void](Get-LocalUser -Name $Name -ErrorAction Stop); $r.Problem = "an account named $Name already exists; it was not touched"; return $r }
    catch { if (-not (Test-VoidUserNotFoundError $_)) { $r.Problem = "could not confirm that no account named $Name exists ($($_.FullyQualifiedErrorId): $($_.Exception.Message)); no account created"; return $r } }
    try { $u = New-LocalUser -Name $Name -NoPassword -Disabled -Description $script:VoidTempUserDescription -ErrorAction Stop }
    catch {
        $why = $_.Exception.Message
        # A creation that failed part-way could still have left an account: say what Windows reports, never remove it
        $left = $null
        try { [void](Get-LocalUser -Name $Name -ErrorAction Stop); $left = $true } catch { if (Test-VoidUserNotFoundError $_) { $left = $false } }
        $state = if ($left -eq $true) { "an account named $Name exists anyway - it was NOT removed automatically; check Computer Management > Local Users" } elseif ($left -eq $false) { "Windows confirms no account named $Name exists" } else { "Windows could not say whether an account named $Name exists - check Computer Management > Local Users" }
        $r.Problem = "creating $Name failed ($why); nothing will be removed; $state"; return $r
    }
    $sid = $null; try { $sid = [string]$u.SID.Value } catch { }
    if ($sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$') { $r.Problem = "Windows did not return the SID of $Name; it is not removed automatically - check Computer Management > Local Users"; return $r }
    $r.Created = $true; $r.Sid = $sid
    return $r
}
# Removes the account recorded by New-VoidTempUser, matching ONLY by its SID. Returns @{ Removed; Attempted; Skipped; Problem }.
function Remove-VoidTempUser($Rec) {
    $r = [ordered]@{ Removed = $false; Attempted = $false; Skipped = $false; Problem = $null }
    if (-not $Rec -or -not $Rec.Created -or -not $Rec.Sid) { $r.Skipped = $true; return $r }
    $r.Attempted = $true
    try { Remove-LocalUser -SID $Rec.Sid -ErrorAction Stop }
    catch { $r.Problem = "removing $($Rec.Name) ($($Rec.Sid)) failed: $($_.Exception.Message)"; return $r }
    $v = Confirm-VoidUserGone $Rec.Sid
    if (-not $v.Gone) { $r.Problem = "$($Rec.Name) ($($Rec.Sid)): $($v.Problem)"; return $r }
    $r.Removed = $true
    return $r
}
# Removal counts as done ONLY when Windows answers, for this exact SID, "no such local user" (the engine's strict
# Get-LioLocalUserState: UserNotFoundException with id UserNotFound,...GetLocalUserCommand). An account still returned,
# access denied, a missing module, an RPC error or any other answer is reported as a failure.
function Confirm-VoidUserGone([string]$Sid) {
    $st = Get-LioLocalUserState $Sid
    if ($st -eq 'Absent') { return @{ Gone = $true; Problem = $null } }
    if ($st -eq 'Present') { return @{ Gone = $false; Problem = 'Windows still lists this account after removal' } }
    return @{ Gone = $false; Problem = "Windows could not confirm the account is gone ($(Get-VoidRawLookup $Sid))" }
}

# ---------------- version 1 script runner (replaced in tests) ----------------
function Invoke-VoidV1Validate([string]$V1, [string]$Pack, [string]$Path) {
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $V1 -Pack $Pack -Mode Validate -BackupPath $Path 2>&1 | Out-String
    return @{ Exit = $LASTEXITCODE; Out = $out }
}

# ---------------- the whole run ----------------
# $Tmp is the temporary folder $env:ProgramData pointed at when the engine was loaded. Everything that writes goes there.
# B6-B9 (the temporary local account) run only when Confirm-VoidIsolated allows it: Windows Sandbox (token, computer
# name and machine SID) after typing SANDBOX, or -ThrowawayMachine after typing THIS-PC-IS-DISPOSABLE. Case-sensitive.
# $Ask is called as & $Ask <phrase>.
# $TmpIdentity: what New-VoidTempFolder recorded for $Tmp; without it the folder is never deleted.
# $BeforeReport: called once at the very end, after cleanup and just before the report is written (it may add results).
function Invoke-VoidCompat([string]$Repo, [string]$Tmp, [string]$TmpIdentity, [scriptblock]$BeforeReport, [string]$OutDir, [switch]$NoTempUser, [switch]$ThrowawayMachine, $Identity, [string]$EnvUserName, [scriptblock]$Ask, [string]$ComputerName = $env:COMPUTERNAME, [string]$MachineSid) {
    $script:VoidCompatResults.Clear()
    if (-not $PSBoundParameters.ContainsKey('MachineSid')) { $MachineSid = Get-VoidLocalMachineSid }
    $state = @{ TempUser = $null; Removed = $false; RemoveAttempted = $false; TmpTrusted = $false }   # shared with the sections below (child scopes)
    $outFiles = @()
    try { & {   # a block of its own, so 'return' below ends the checks but never skips the cleanup and the report
        # Safety, before anything else: the folder must be a fresh, EMPTY void-compat-<GUID> folder directly inside the
        # system temp folder (not a link), and the engine's backup folder must be exactly <that folder>\LioTweaks.
        # Otherwise no check runs and nothing at all is deleted.
        $v = Test-VoidTempFolder $Tmp -RequireEmpty -RequireProtected
        if (-not $v.Ok) { Check $false 'SAFETY temporary folder' "$($v.Problem) - stopped before any check; nothing will be deleted"; return }
        $want = Get-VoidTrimmedPath (Join-Path $v.Full 'LioTweaks')
        $root = Get-VoidTrimmedPath $script:LioRoot
        if (-not [string]::Equals($root, $want, [StringComparison]::OrdinalIgnoreCase)) { Check $false 'SAFETY the engine works only in the temporary folder' "engine backup folder is $root, not $want - stopped before any check; nothing will be deleted"; return }
        $state.TmpTrusted = $true
        Note 'safety' "engine backup folder: $root (temporary); real C:\ProgramData\LioTweaks and %LOCALAPPDATA%\LioTweaks are never used"
        # Test-only lock names, so a real Void Gaming Tweaks window on this PC is never blocked or confused
        $script:MachineLockName = 'Global\VoidGamingTweaks-CompatTest-' + [guid]::NewGuid().ToString('N')

        $sb = Get-VoidSandboxEvidence $Identity $EnvUserName -ComputerName $ComputerName -MachineSid $MachineSid
        Note 'sandbox evidence' "token $($sb.TokenName) ($($sb.TokenSid)); computer $($sb.ComputerName); machine SID $($sb.MachineSid); <computer>\WDAGUtilityAccount: $($sb.NameIsWdagOnThisPc); RID 504: $($sb.RidIs504); SID of this machine: $($sb.SidIsThisMachine); USERNAME variable: $($sb.EnvUserName); treated as Sandbox: $($sb.IsSandbox)"
        $allowUser = $false
        if ($NoTempUser) { Note 'temporary account' '-NoTempUser: no account will be created (B6-B9 skipped)' }
        else {
            $iso = Confirm-VoidIsolated -Purpose 'Section B6-B9 (creates and removes a temporary local account)' -Identity $Identity -ThrowawayMachine:$ThrowawayMachine -Ask $Ask -ComputerName $ComputerName -MachineSid $MachineSid
            if ($iso.Allowed) { $allowUser = $true; Note 'temporary account' "allowed ($($iso.Reason))" }
            else { Note 'temporary account' "no account will be created: $($iso.Reason) (B6-B9 skipped)" }
        }

        Invoke-VoidSection 'A' {
            $ms = Get-LioMachineSid
            $users = @(Get-LocalUser)
            Note 'local accounts' (($users | ForEach-Object { "$($_.Name)=$($_.SID.Value) [$($_.PrincipalSource)] enabled=$($_.Enabled)" }) -join '; ')
            $wmi = @(Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True' | Where-Object { $_.SID -match '-500$' } | ForEach-Object { $_.SID -replace '-500$', '' })
            $sam = $null; try { $sam = (New-Object Security.Principal.NTAccount("$env:COMPUTERNAME\$((@($users | Where-Object { $_.SID.Value -match '-500$' }))[0].Name)")).Translate([Security.Principal.SecurityIdentifier]).AccountDomainSid.Value } catch { }
            Check ($ms -match '^S-1-5-21-\d+-\d+-\d+$') 'A1 Get-LioMachineSid returns an account-domain SID' $ms
            Check ($wmi.Count -eq 1 -and $wmi[0] -eq $ms) 'A2 same as WMI Win32_UserAccount (LocalAccount, RID 500)' ($wmi -join ',')
            Check ($sam -eq $ms) 'A3 same as resolving the built-in Administrator by name' $sam
        }

        Invoke-VoidSection 'B' {
            $ms = Get-LioMachineSid
            $ghost = "$ms-987654"
            $raw = Get-VoidRawLookup $ghost
            Check ($raw -match "^error id 'UserNotFound,Microsoft\.PowerShell\.Commands\.GetLocalUserCommand' exception Microsoft\.PowerShell\.Commands\.UserNotFoundException:") 'B1 absent local RID: exactly UserNotFoundException with id UserNotFound,...GetLocalUserCommand' $raw
            Check ((Get-LioLocalUserState $ghost) -eq 'Absent') 'B2 ... Get-LioLocalUserState says Absent' (Get-LioLocalUserState $ghost)
            Check ((Get-LioAccountStatus $ghost) -eq 'Deleted') 'B3 ... Get-LioAccountStatus says Deleted' (Get-LioAccountStatus $ghost)
            foreach ($c in @(@('S-1-5-21-1111111111-2222222222-3333333333-1105', 'a SID from another account domain'), @('S-1-12-1-111-222-333-444', 'a Microsoft Entra ID SID'), @('S-1-5-18', 'the SYSTEM SID'))) {
                Note "B4 raw Get-LocalUser for $($c[1])" (Get-VoidRawLookup $c[0])
                $st = Get-LioAccountStatus $c[0]; Check ($st -ne 'Deleted') "B4 $($c[1]) is never Deleted" $st
            }
            $meSid = [string]$Identity.User.Value
            Check ((Get-LioAccountStatus $meSid) -ne 'Deleted') 'B5 the account running this test is not Deleted' (Get-LioAccountStatus $meSid)
            if ($allowUser) {
                $name = 'voidtest' + (Get-Random -Minimum 10000 -Maximum 99999)
                $tempUser = New-VoidTempUser $name
                $state.TempUser = $tempUser   # the outer finally must see it
                if (-not $tempUser.Created) { Check $false 'B6 temporary account created (disabled)' $tempUser.Problem; return }
                Note 'temporary account' "created $name ($($tempUser.Sid)), disabled, no password, no groups added by this script"
                Check ((Get-LioLocalUserState $tempUser.Sid) -eq 'Present') 'B6 a real local user that exists: Present' "$name $($tempUser.Sid)"
                Check ((Get-LioAccountStatus $tempUser.Sid) -eq 'Exists') 'B7 ... Exists (no profile yet)' (Get-LioAccountStatus $tempUser.Sid)
                $rm = Remove-VoidTempUser $tempUser
                $state.Removed = [bool]$rm.Removed; $state.RemoveAttempted = [bool]$rm.Attempted
                if (-not $rm.Removed) { Check $false 'B8 temporary account removed by its SID' $rm.Problem; return }
                Check ((Get-LioLocalUserState $tempUser.Sid) -eq 'Absent') 'B8 the same user after removal: Absent' (Get-VoidRawLookup $tempUser.Sid)
                Check ((Get-LioAccountStatus $tempUser.Sid) -eq 'Deleted') 'B9 ... Deleted' (Get-LioAccountStatus $tempUser.Sid)
            } else { Note 'B6-B9' 'skipped (no temporary account in this run)' }
        }

        Invoke-VoidSection 'C' {
            foreach ($j in @(@('{"Owners":[]}', 0), @('{"Owners":["S-1-5-21-1-2-3-1001"]}', 1), @('{"Owners":["S-1-5-21-1-2-3-1001","S-1-5-21-1-2-3-1002"]}', 2))) {
                $o = $j[0] | ConvertFrom-Json; $v = $o.Owners
                $type = if ($null -eq $v) { 'null' } else { $v.GetType().FullName }
                Check ((Test-LioOwnerList $o) -and $null -ne $v -and @($v).Count -eq $j[1]) "C1 $($j[0]) reads as a valid list of $($j[1])" "type $type, count $(@($v).Count)"
            }
            Check (-not (Test-LioOwnerList ('{"Owners":null}' | ConvertFrom-Json))) 'C2 {"Owners":null} is rejected' ''
            $one = ConvertTo-Json -InputObject @{ 'power-plan' = @{ Type = 'plan'; Owners = @('S-1-5-21-1-2-3-1001') } } -Depth 8 -Compress
            Check ($one -match '"Owners":\["S-1-5-21-1-2-3-1001"\]') 'C3 a one-owner list in a new record is written as a JSON array' $one
            $zero = ConvertTo-Json -InputObject @{ 'power-plan' = @{ Type = 'plan'; Owners = @() } } -Depth 8 -Compress
            Check ($zero -match '"Owners":\[\]') 'C4 an empty list is written as []' $zero
            # C5: the Add-Member path the engine uses on a record READ FROM DISK (Set-LioEntryOwners on a PSCustomObject)
            foreach ($n in 1, 2) {
                $rec = '{"compat":{"Type":"reg","Values":[],"Owners":["S-1-5-21-1-2-3-1001"]}}' | ConvertFrom-Json
                $owners = @('S-1-5-21-1-2-3-1001', 'S-1-5-21-1-2-3-1002')[0..($n - 1)]
                Set-LioEntryOwners $rec.compat $owners
                $h = @{}; $h['compat'] = $rec.compat
                $js = ConvertTo-Json -InputObject $h -Depth 8 -Compress
                $back = ($js | ConvertFrom-Json).compat
                Check (($js -match '"Owners":\[') -and (Test-LioOwnerList $back) -and @($back.Owners).Count -eq $n) "C5 Add-Member Owners update on a record read from disk ($n owner(s)) writes and reads back a list" $js
            }
        }

        Invoke-VoidSection 'D' { Invoke-VoidSaveChecks -LioRoot $want }

        Invoke-VoidSection 'E' {
            $v1 = Join-Path $Repo 'packs-src\scripts\LioTweaks-v1.ps1'
            $fixtures = @(Get-ChildItem (Join-Path $Repo 'packs-src\tests\fixtures\v1') -Recurse -Filter 'backup-*.json')
            if (-not $fixtures.Count) { Check $false 'E1 genuine v1 fixtures found' 'none found under packs-src\tests\fixtures\v1' }
            foreach ($fx in $fixtures) {
                $pack = ($fx.Name -replace '^backup-(\w+).*$', '$1'); $h = (Get-FileHash $fx.FullName).Hash
                $res = Invoke-VoidV1Validate $v1 $pack $fx.FullName
                $verdict = ($res.Out -split "`r?`n" | Where-Object { $_ -match '^\{"file"' } | Select-Object -First 1)
                Check ($res.Exit -eq 0 -and $verdict -match '"state":"Ok"' -and (Get-FileHash $fx.FullName).Hash -eq $h) "E1 v1 Validate accepts $($fx.Directory.Name)\$($fx.Name) (file unchanged)" "exit $($res.Exit) $verdict"
            }
            Note 'E2 real-Windows v1 fixtures' $(if (Test-Path (Join-Path $Repo 'packs-src\tests\fixtures\v1\windows')) { 'present and included above' } else { 'none yet - capture them with fixtures\v1\capture-on-windows.ps1 in Windows Sandbox' })
        }
    } } finally {
        # Cleanup always runs, and every problem is reported as a FAIL line
        try { Close-LioSession } catch { Add-VoidResult $false 'CLEANUP locks' $_.Exception.Message }
        $tempUser = $state.TempUser
        try {
        if ($tempUser -and $tempUser.Created -and -not $state.Removed) {
            if ($state.RemoveAttempted) {
                # Removal was already asked for but not confirmed: ask Windows again; do not remove a second time
                $g = Confirm-VoidUserGone $tempUser.Sid
                if ($g.Gone) { Note 'CLEANUP temporary account' "Windows now confirms $($tempUser.Name) ($($tempUser.Sid)) is gone" }
                else { Add-VoidResult $false 'CLEANUP temporary account' "$($tempUser.Name) ($($tempUser.Sid)): $($g.Problem) - check it by hand: Get-LocalUser -SID $($tempUser.Sid)" }
            } else {
                $rm = Remove-VoidTempUser $tempUser
                if ($rm.Removed) { Note 'CLEANUP temporary account' "removed $($tempUser.Name) ($($tempUser.Sid)) by its SID (Windows confirmed it is gone)" }
                else { Add-VoidResult $false 'CLEANUP temporary account' "$($rm.Problem) - check or remove it by hand: Get-LocalUser -SID $($tempUser.Sid)" }
            }
        } elseif ($tempUser -and -not $tempUser.Created) { Note 'CLEANUP temporary account' "nothing removed: this run did not create an account ($($tempUser.Problem))" }
        } catch { Add-VoidResult $false 'CLEANUP temporary account' "cleanup stopped: $($_.Exception.Message)$(if ($tempUser.Sid) { " - check it by hand: Get-LocalUser -SID $($tempUser.Sid)" })" }
        try {
        if (-not $state.TmpTrusted) { Note 'CLEANUP temporary folder' "nothing deleted: the folder given ($Tmp) did not pass the safety check" }
        else {
            # Checked again just before deleting (still void-compat-<GUID> directly in the temp folder, still not a link);
            # the delete never follows a link, junction or other reparse point inside it
            $v2 = Test-VoidTempFolder $Tmp -RequireProtected
            if (-not $v2.Ok) { Add-VoidResult $false 'CLEANUP temporary folder' "not deleted: $($v2.Problem)" }
            else {
                $del = if ($TmpIdentity) { Remove-VoidTree $v2.Full -ExpectedIdentity $TmpIdentity } else { @{ Ok = $false; Problems = @('the identity recorded when the folder was created was not given, so it is not deleted') } }
                if ($del.Ok -and -not [IO.Directory]::Exists($v2.Full)) { Note 'CLEANUP temporary folder' "removed $($v2.Full)" }
                else { Add-VoidResult $false 'CLEANUP temporary folder' "$($v2.Full) not fully removed: $(@($del.Problems) -join ' | ')" }
            }
        }
        } catch { Add-VoidResult $false 'CLEANUP temporary folder' "cleanup stopped: $($_.Exception.Message)" }
        if ($BeforeReport) { try { & $BeforeReport } catch { Add-VoidResult $false 'CLEANUP final steps' "stopped: $($_.Exception.Message)" } }
        $outFiles = Write-VoidReport $OutDir
    }
    return $outFiles
}
function Get-VoidRawLookup([string]$Sid) {
    try { $u = @(Get-LocalUser -SID $Sid -ErrorAction Stop); return "returned $($u.Count): $(($u | ForEach-Object { "$($_.Name)=$($_.SID.Value)" }) -join ',')" }
    catch { return "error id '$($_.FullyQualifiedErrorId)' exception $($_.Exception.GetType().FullName): $($_.Exception.Message)" }
}
# Writes the report to $OutDir, or to the system temporary folder if that fails. Returns the files written.
function Write-VoidReport([string]$OutDir) {
    $base = "windows-compat-$env:COMPUTERNAME-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    foreach ($dir in @($OutDir, [IO.Path]::GetTempPath())) {
        if (-not $dir) { continue }
        try {
            $json = Join-Path $dir "$base.json"; $txt = Join-Path $dir "$base.txt"
            $fails = @($script:VoidCompatResults | Where-Object { $_.Ok -eq $false }).Count
            $passes = @($script:VoidCompatResults | Where-Object { $_.Ok -eq $true }).Count
            $lines = @($script:VoidCompatResults | ForEach-Object { "{0}  {1}  {2}" -f $(if ($null -eq $_.Ok) { 'NOTE' } elseif ($_.Ok) { 'PASS' } else { 'FAIL' }), $_.Check, $_.Detail }) + @('', "$passes passed, $fails failed")
            ConvertTo-Json -InputObject $script:VoidCompatResults.ToArray() -Depth 4 | Set-Content -LiteralPath $json -Encoding UTF8 -ErrorAction Stop
            $lines | Set-Content -LiteralPath $txt -Encoding UTF8 -ErrorAction Stop
            Write-Host "Results: $txt ($passes passed, $fails failed)"
            return @($json, $txt)
        } catch { Write-Host "Could not write the report to ${dir}: $($_.Exception.Message)" }
    }
    return @()
}

# ---------------- D: real Save-LioBackup round trips, only inside the temporary folder ----------------
function Invoke-VoidSaveChecks([string]$LioRoot) {
    $s1 = 'S-1-5-21-1000000001-1000000002-1000000003-1991'; $s2 = 'S-1-5-21-1000000001-1000000002-1000000003-1992'   # test SIDs, never real accounts
    $script:Ctx.Sid = $s1
    $open = Open-LioSession
    Check ($open.Ok) 'D1 a session opens on the temporary folder (folder protected, test lock taken)' "$($open.State) $($open.Problem)"
    if (-not $open.Ok) { return }
    $mf = Get-LioMachineFile
    if (-not [string]::Equals((Get-VoidTrimmedPath ([IO.Path]::GetDirectoryName($mf))), $LioRoot, [StringComparison]::OrdinalIgnoreCase)) { Check $false 'D SAFETY shared backup is in the temporary folder' "$mf is not in $LioRoot"; return }
    $read = { (Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json).entries | ConvertFrom-Json }
    # D2: a new record (hashtable) saved by the real Save-LioBackup, with its read-back check
    if (-not (Enter-LioMachineLock 5)) { Check $false 'D2 test shared lock' 'could not be taken'; return }
    try {
        Use-LioStore 'Machine' { Read-LioBackupStore; Set-LioBackupEntry 'compat-test' @{ Type = 'reg'; Values = @() } }
        $e = (& $read).'compat-test'
        Check ((Test-LioOwnerList $e) -and (@($e.Owners) -join ',') -eq $s1 -and ((Get-Content -LiteralPath $mf -Raw) -match '\\"Owners\\":\[\\"')) 'D2 Save-LioBackup writes a one-owner list as a JSON array and it reads back' (@($e.Owners) -join ',')
        # D3: the record read back from disk (PSCustomObject) -> Add-Member path with two owners, then one owner
        Use-LioStore 'Machine' { Read-LioBackupStore }
        $type = (Use-LioStore 'Machine' { Get-LioBackupEntry 'compat-test' }).GetType().Name
        $script:Ctx.Sid = $s2
        if (-not (Enter-LioBackupLock 5)) { Check $false 'D3 second test account lock' 'could not be taken'; return }
        Use-LioStore 'Machine' { [void](Add-LioSharedOwner 'compat-test') }
        $e = (& $read).'compat-test'
        Check ($type -eq 'PSCustomObject' -and (Test-LioOwnerList $e) -and (@($e.Owners) -join ',') -eq "$s1,$s2") 'D3 Add-Member update of a record read from disk (two owners) saves and reads back' "record type $type; owners $(@($e.Owners) -join ',')"
        Exit-LioLock (Get-LioBackupLockName) -All
        $script:Ctx.Sid = $s1
        Use-LioStore 'Machine' { [void](Remove-LioSharedOwner 'compat-test') }
        $e = (& $read).'compat-test'
        Check ((Test-LioOwnerList $e) -and (@($e.Owners) -join ',') -eq $s2) 'D4 Add-Member update down to ONE owner saves as a list and reads back' (@($e.Owners) -join ',')
        # D5: the read-back check fails (an Owners value that is not a list) -> nothing on disk changes
        $hMain = (Get-FileHash -LiteralPath $mf).Hash; $hBak = if (Test-Path -LiteralPath "$mf.bak") { (Get-FileHash -LiteralPath "$mf.bak").Hash } else { '<none>' }
        $err = @{ Message = $null }
        Use-LioStore 'Machine' {
            $x = Get-LioBackupEntry 'compat-test'; $x | Add-Member -NotePropertyName Owners -NotePropertyValue $s2 -Force   # a plain string
            try { Save-LioBackup } catch { $err.Message = $_.Exception.Message }
        }
        $threw = $err.Message
        $hBak2 = if (Test-Path -LiteralPath "$mf.bak") { (Get-FileHash -LiteralPath "$mf.bak").Hash } else { '<none>' }
        Check ($threw -and (Get-FileHash -LiteralPath $mf).Hash -eq $hMain -and $hBak2 -eq $hBak -and -not (Test-Path -LiteralPath "$mf.tmp")) 'D5 read-back validation fails: save refused, shared backup and .bak unchanged, no .tmp left' "$threw"
        Use-LioStore 'Machine' { Read-LioBackupStore }   # memory matches the file again
        # D6: the save itself fails (the file is held open by another program) -> nothing on disk changes (Windows file locking)
        if (Test-VoidIsWindows) {
            $hMain = (Get-FileHash -LiteralPath $mf).Hash; $err = @{ Message = $null }
            $fs = [IO.File]::Open($mf, 'Open', 'Read', 'Read')   # others may read it, nobody may replace or delete it
            try {
                Use-LioStore 'Machine' { try { Set-LioBackupEntry 'compat-test-2' @{ Type = 'reg'; Values = @() } } catch { $err.Message = $_.Exception.Message } }
            } finally { $fs.Dispose() }
            $threw = $err.Message
            Check ($threw -and (Get-FileHash -LiteralPath $mf).Hash -eq $hMain -and -not (Test-Path -LiteralPath "$mf.tmp") -and -not ((& $read).PSObject.Properties.Name -contains 'compat-test-2')) 'D6 saving fails (file held open): refused, shared backup unchanged, no .tmp left' "$threw"
            Use-LioStore 'Machine' { Read-LioBackupStore }
        } else { Note 'D6' 'skipped: holding a file open blocks replacing it only on Windows' }
    } finally { try { Exit-LioMachineLock } catch { } }
}
