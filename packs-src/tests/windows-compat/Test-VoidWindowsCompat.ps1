<#
  Windows compatibility checks for the 2026-12-06 safety remediation. Run on REAL Windows 10 or 11 in
  Windows PowerShell 5.1 (powershell.exe), as administrator, inside Windows Sandbox or a throwaway virtual machine.

  What it checks (answers the open questions from the 4cd4d83 review):
    A. Get-LioMachineSid finds this PC's account-domain SID; compared with two independent Windows sources.
    B. The exact error Get-LocalUser -SID throws in Windows PowerShell 5.1 for an absent local account, a foreign SID,
       an Entra ID SID and a system SID, and how Get-LioLocalUserState / Get-LioAccountStatus classify each.
       A real temporary local user is created, checked (Exists), deleted, and checked again (Deleted).
    C. How Windows PowerShell 5.1 reads and writes Owners lists: {"Owners":[]}, one owner, two owners, and a full
       shared-backup file written and read back the way the engine does.
    D. The version 1 Undo script validates every genuine fixture under Windows PowerShell 5.1 (-Mode Validate only:
       nothing is restored, nothing is changed).
  It never reads or changes C:\ProgramData\LioTweaks or anyone's %LOCALAPPDATA%\LioTweaks: the engine is pointed at a
  temporary folder. The only system change is section B's temporary local user, which is removed again.
  If Windows shows a security warning, stop and record it. Do not bypass it.

    powershell -ExecutionPolicy Bypass -File Test-VoidWindowsCompat.ps1 -Repo C:\VoidSrc
  Results: windows-compat-<computer>-<time>.json and .txt in the current folder.
#>
param([Parameter(Mandatory = $true)][string]$Repo, [switch]$NoTempUser)
$ErrorActionPreference = 'Stop'
$results = New-Object System.Collections.Generic.List[object]; $fails = 0
function Check($ok, $name, $detail) { $script:results.Add([ordered]@{ Ok = [bool]$ok; Check = $name; Detail = [string]$detail }); if (-not $ok) { $script:fails++ }; Write-Host ("{0}  {1}  {2}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $detail) }
function Note($name, $detail) { $script:results.Add([ordered]@{ Ok = $null; Check = $name; Detail = [string]$detail }); Write-Host "NOTE  $name  $detail" }

if ($PSVersionTable.PSVersion.Major -ne 5) { Write-Host 'Run this in Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.'; exit 1 }
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host 'Run as administrator.'; exit 1 }
$sandbox = ($env:USERNAME -eq 'WDAGUtilityAccount')
if (-not $sandbox -and -not $NoTempUser) {
    $a = Read-Host 'This does not look like Windows Sandbox. Section B creates and deletes a temporary local user. Type SANDBOX to continue (or rerun with -NoTempUser)'
    if ($a -ne 'SANDBOX') { Write-Host 'Stopped. Nothing was changed.'; exit 1 }
}
$os = Get-CimInstance Win32_OperatingSystem; $cs = Get-CimInstance Win32_ComputerSystem
Note 'environment' "$($os.Caption) build $($os.BuildNumber); PowerShell $($PSVersionTable.PSVersion); 64-bit process $([Environment]::Is64BitProcess); domain joined $($cs.PartOfDomain); sandbox $sandbox"

# The engine works in a temporary folder only
$tmp = Join-Path $env:TEMP ("void-compat-" + [guid]::NewGuid()); New-Item -ItemType Directory $tmp | Out-Null
$env:ProgramData = $tmp
. (Join-Path $Repo 'packs-src\app\LioEngine.ps1')
$ErrorActionPreference = 'Stop'

# ---------------- A. this PC's account-domain SID ----------------
$ms = Get-LioMachineSid
$users = @(Get-LocalUser)
Note 'local accounts' (($users | ForEach-Object { "$($_.Name)=$($_.SID.Value) [$($_.PrincipalSource)] enabled=$($_.Enabled)" }) -join '; ')
$wmi = @(Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True' | Where-Object { $_.SID -match '-500$' } | ForEach-Object { $_.SID -replace '-500$', '' })
$sam = $null; try { $sam = (New-Object Security.Principal.NTAccount("$env:COMPUTERNAME\$((@($users | Where-Object { $_.SID.Value -match '-500$' }))[0].Name)")).Translate([Security.Principal.SecurityIdentifier]).AccountDomainSid.Value } catch { }
Check ($ms -match '^S-1-5-21-\d+-\d+-\d+$') 'A1 Get-LioMachineSid returns an account-domain SID' $ms
Check ($wmi.Count -eq 1 -and $wmi[0] -eq $ms) 'A2 same as WMI Win32_UserAccount (LocalAccount, RID 500)' ($wmi -join ',')
Check ($sam -eq $ms) 'A3 same as resolving the built-in Administrator by name' $sam
if ($me.User.AccountDomainSid -and $me.User.Value -match '^S-1-5-21-') {
    $local = ($me.User.AccountDomainSid.Value -eq $ms)
    Note 'A4 the account running this test' "$($me.Name) $($me.User.Value) - $(if ($local) { 'a local account of this PC' } else { 'not a local account (domain / Microsoft Entra ID)' })"
}

# ---------------- B. Get-LocalUser -SID errors and the decision ----------------
function Get-RawLookup([string]$Sid) {
    try { $u = @(Get-LocalUser -SID $Sid -ErrorAction Stop); return "returned $($u.Count): $(($u | ForEach-Object { "$($_.Name)=$($_.SID.Value)" }) -join ',')" }
    catch { return "error id '$($_.FullyQualifiedErrorId)' exception $($_.Exception.GetType().FullName): $($_.Exception.Message)" }
}
$ghost = "$ms-987654"
$raw = Get-RawLookup $ghost
Check ($raw -match "^error id 'UserNotFound,Microsoft\.PowerShell\.Commands\.GetLocalUserCommand' exception Microsoft\.PowerShell\.Commands\.UserNotFoundException:") 'B1 absent local RID: Windows PowerShell 5.1 throws exactly UserNotFoundException with id UserNotFound,...GetLocalUserCommand' $raw
Check ((Get-LioLocalUserState $ghost) -eq 'Absent') 'B2 ... and Get-LioLocalUserState says Absent' (Get-LioLocalUserState $ghost)
Check ((Get-LioAccountStatus $ghost) -eq 'Deleted') 'B3 ... and Get-LioAccountStatus says Deleted (no profile, local, absent)' (Get-LioAccountStatus $ghost)
foreach ($c in @(@('S-1-5-21-1111111111-2222222222-3333333333-1105', 'a SID from another account domain'), @('S-1-12-1-111-222-333-444', 'a Microsoft Entra ID SID'), @('S-1-5-18', 'the SYSTEM SID'))) {
    $st = Get-LioAccountStatus $c[0]
    Note "B4 raw Get-LocalUser for $($c[1])" (Get-RawLookup $c[0])
    Check ($st -ne 'Deleted') "B4 $($c[1]) is never Deleted" $st
}
Check ((Get-LioAccountStatus $me.User.Value) -eq 'Exists' -or ($me.User.AccountDomainSid.Value -ne $ms -and (Get-LioAccountStatus $me.User.Value) -ne 'Deleted')) 'B5 the account running this test is not Deleted' (Get-LioAccountStatus $me.User.Value)
if (-not $NoTempUser) {
    $name = 'voidtest' + (Get-Random -Maximum 99999)
    try {
        $nu = New-LocalUser -Name $name -NoPassword -Description 'Void Gaming Tweaks compatibility test (temporary)'
        $sid = $nu.SID.Value
        Check ((Get-LioLocalUserState $sid) -eq 'Present') 'B6 a real local user that exists: Present' "$name $sid"
        Check ((Get-LioAccountStatus $sid) -eq 'Exists') 'B7 ... Exists (it has no profile yet)' (Get-LioAccountStatus $sid)
        Remove-LocalUser -SID $sid
        $raw2 = Get-RawLookup $sid
        Check ((Get-LioLocalUserState $sid) -eq 'Absent') 'B8 the same user after it was deleted: Absent' $raw2
        Check ((Get-LioAccountStatus $sid) -eq 'Deleted') 'B9 ... Deleted' (Get-LioAccountStatus $sid)
    } finally { try { Remove-LocalUser -Name $name -ErrorAction SilentlyContinue } catch { } }
} else { Note 'B6-B9' 'skipped (-NoTempUser)' }

# ---------------- C. Owners lists in Windows PowerShell 5.1 ----------------
foreach ($j in @(@('{"Owners":[]}', 0), @('{"Owners":["S-1-5-21-1-2-3-1001"]}', 1), @('{"Owners":["S-1-5-21-1-2-3-1001","S-1-5-21-1-2-3-1002"]}', 2))) {
    $o = $j[0] | ConvertFrom-Json; $v = $o.Owners
    $type = if ($null -eq $v) { 'null' } else { $v.GetType().FullName }
    Check ((Test-LioOwnerList $o) -and $null -ne $v -and @($v).Count -eq $j[1]) "C1 $($j[0]) reads as a valid list of $($j[1])" "type $type, count $(@($v).Count)"
}
Check (-not (Test-LioOwnerList ('{"Owners":null}' | ConvertFrom-Json))) 'C2 {"Owners":null} is rejected' ''
$one = ConvertTo-Json -InputObject @{ 'power-plan' = @{ Type = 'plan'; Owners = @('S-1-5-21-1-2-3-1001') } } -Depth 8 -Compress
Check ($one -match '"Owners":\["S-1-5-21-1-2-3-1001"\]') 'C3 Windows PowerShell 5.1 writes a one-owner list as a JSON array (the engine''s save path)' $one
$zero = ConvertTo-Json -InputObject @{ 'power-plan' = @{ Type = 'plan'; Owners = @() } } -Depth 8 -Compress
Check ($zero -match '"Owners":\[\]') 'C4 ... and an empty list as []' $zero
foreach ($case in @(@($one, 'one owner'), @($zero, 'an orphaned record'))) {
    $f = Join-Path $tmp 'backup-machine.json'
    $doc = [ordered]@{ _format = 2; sha256 = (Get-LioTextHash $case[0]); entries = $case[0]; saved = '2026-12-06T00:00:00Z' }
    [IO.File]::WriteAllText($f, (ConvertTo-Json $doc -Compress), (New-Object Text.UTF8Encoding($false)))
    $r = Use-LioStore 'Machine' { Read-LioBackupFile $f }
    $r2 = Use-LioStore 'Machine' { Read-LioBackupFile $f -StructureOnly }
    Check ($r.State -eq 'Ok' -and $r2.State -eq 'Ok') "C5 a shared backup with $($case[1]) reads back (full and save read-back)" "$($r.State)/$($r2.State) $($r.Problem)"
}

# ---------------- D. version 1 Undo script: genuine fixtures under Windows PowerShell 5.1 (Validate only) ----------------
$v1 = Join-Path $Repo 'packs-src\scripts\LioTweaks-v1.ps1'
$fixtures = @(Get-ChildItem (Join-Path $Repo 'packs-src\tests\fixtures\v1') -Recurse -Filter 'backup-*.json')
foreach ($fx in $fixtures) {
    $pack = ($fx.Name -replace '^backup-(\w+).*$', '$1')
    $h = (Get-FileHash $fx.FullName).Hash
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $v1 -Pack $pack -Mode Validate -BackupPath $fx.FullName 2>&1 | Out-String; $code = $LASTEXITCODE
    $verdict = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"file"' } | Select-Object -First 1)
    Check ($code -eq 0 -and $verdict -match '"state":"Ok"' -and (Get-FileHash $fx.FullName).Hash -eq $h) "D1 v1 Validate accepts $($fx.Directory.Name)\$($fx.Name)" "exit $code $verdict"
}
Note 'D2 real-Windows v1 fixtures' $(if (Test-Path (Join-Path $Repo 'packs-src\tests\fixtures\v1\windows')) { 'present and included above' } else { 'none yet - capture them with fixtures\v1\capture-on-windows.ps1 in Windows Sandbox' })

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$base = "windows-compat-$env:COMPUTERNAME-$stamp"
$results | ConvertTo-Json -Depth 4 | Set-Content "$base.json" -Encoding UTF8
$results | ForEach-Object { "{0}  {1}  {2}" -f $(if ($null -eq $_.Ok) { 'NOTE' } elseif ($_.Ok) { 'PASS' } else { 'FAIL' }), $_.Check, $_.Detail } | Set-Content "$base.txt" -Encoding UTF8
Write-Host ''
Write-Host "$(@($results | Where-Object { $_.Ok -eq $true }).Count) passed, $fails failed. Results: $base.txt"
if ($fails) { exit 1 }
