<#
  Safety tests for the 2026-12-06 remediation (runs on any OS with PowerShell 7; no real Windows settings are touched).
    pwsh -NoProfile -File test-safety.ps1                       # tests the engine in ../app
    pwsh -NoProfile -File test-safety.ps1 -Engine <old>.ps1     # runs the same tests against another engine (e.g. d8cd118)
  L  One copy per Windows account: real child processes, a race of 8 processes, crashes, stale-backup detection,
     every entry point refusing without the lock, mutex ownership and release on the right thread.
  S  Settings shared by every account on the PC: the true original is never overwritten or lost.
  M  Backup folder protection: icacls failures, real permissions, owners, links and planted backup files.
  N  The restore-point frequency setting is never changed.
#>
param([string]$Engine = (Join-Path $PSScriptRoot '../app/LioEngine.ps1'))
$ErrorActionPreference = 'Stop'
$script:EnginePath = (Resolve-Path $Engine).Path
$script:LibPath = Join-Path $PSScriptRoot 'lib/fake-windows.ps1'
$script:Pwsh = (Get-Process -Id $PID).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("liosafety-" + [guid]::NewGuid())
New-Item -ItemType Directory $root | Out-Null
$env:ProgramData = Join-Path $root 'ProgramData'; New-Item -ItemType Directory $env:ProgramData | Out-Null
$script:Work = Join-Path $root 'work'; New-Item -ItemType Directory $script:Work | Out-Null
. $script:EnginePath
$script:RealSetLioReg = ${function:Set-LioReg}
. $script:LibPath
$ErrorActionPreference = 'Stop'

$script:Results = New-Object System.Collections.Generic.List[string]; $script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++; $script:Results.Add("PASS  $msg") } else { $script:fails++; $script:Results.Add("FAIL  $msg"); Write-Host "FAIL: $msg" -ForegroundColor Red } }
function Section($t) { $script:Results.Add(''); $script:Results.Add("== $t"); Write-Host "== $t" }

$A = 'S-1-5-21-111-1001'; $B = 'S-1-5-21-111-1002'
$script:Sig = Join-Path $root 'signals'; New-Item -ItemType Directory $script:Sig | Out-Null
function Get-Entries($Path) { $r = Read-LioBackupFile $Path -StructureOnly; if ($r.State -ne 'Ok') { return @("<$($r.State)>") }; return @($r.Entries.Keys | Where-Object { $_ -ne '_createdKeys' } | Sort-Object) }
function Get-Bytes($Path) { if (Test-Path -LiteralPath $Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash } '<none>' }
function Reset-Lab {
    Close-TestSession
    if (Test-Path -LiteralPath $script:LioRoot) { $it = Get-Item -LiteralPath $script:LioRoot -Force; if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { $it.Delete() } else { Remove-Item -LiteralPath $script:LioRoot -Recurse -Force } }
    New-Item -ItemType Directory $script:LioRoot -Force | Out-Null
    Get-ChildItem $script:Sig -File | Remove-Item -Force
    $script:REG = @{}; $script:RegLog.Clear(); $script:Acl = @{}; $script:IcaclsExit = 0; $script:IcaclsFailAt = 0; $script:IcaclsCalls.Clear(); $script:GoneAccounts = @(); $script:LookupErrors = @(); $script:NameErrors = @(); $script:ProfileGone = @(); $script:DomainOffline = @(); $script:MachineSid = 'S-1-5-21-111'; $script:RP = 'ok'; $script:RPMade = 0
    $script:PC.Plans = [ordered]@{ '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Balanced'; '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'High performance' }; $script:PC.Active = '381b4222-f694-41f0-9685-ff5bb260df2e'; $script:PC.Usb = @{}
    if (Get-Command Reset-LioStores -ErrorAction SilentlyContinue) { Reset-LioStores }
    Use-FakeAccount $A
}
function Get-T($Id) { $t = Get-LioTweaks @('fps', 'input', 'network') | Where-Object Id -eq $Id; Invoke-LioScan @($t); $t.Selected = $true; return $t }
function Switch-Account($Sid) { Close-TestSession; Use-FakeAccount $Sid; return (Open-TestSession) }
$NT = (Get-LioMachinePath 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile') + '|NetworkThrottlingIndex'
function Get-NT { if ($script:REG.ContainsKey($NT)) { return [int64]$script:REG[$NT].Value }; return $null }
function Set-NT($v) { $script:REG[$NT] = @{ Kind = 'DWord'; Value = [int32]([int64]$v) } }

# ---------------- child processes (real, separate PowerShell processes) ----------------
function Start-Child([string]$Name, [string]$Sid, [string]$Body) {
    $f = Join-Path $script:Work "$Name.ps1"
    $pre = @"
`$ErrorActionPreference = 'Stop'
`$env:ProgramData = '$($env:ProgramData)'
. '$script:EnginePath'
. '$script:LibPath'
Use-FakeAccount '$Sid'
`$sig = '$script:Sig'
function Wait-For(`$n, `$sec = 45) { `$t = [DateTime]::Now.AddSeconds(`$sec); while (-not (Test-Path (Join-Path `$sig `$n))) { if ([DateTime]::Now -gt `$t) { throw "timeout waiting for `$n" }; Start-Sleep -Milliseconds 100 } }
function Signal(`$n) { New-Item -ItemType File (Join-Path `$sig `$n) -Force | Out-Null }
"@
    Set-Content -LiteralPath $f -Value ($pre + "`n" + $Body)
    $out = Join-Path $script:Work "$Name.out"
    $p = Start-Process -FilePath $script:Pwsh -ArgumentList @('-NoProfile', '-File', $f) -RedirectStandardOutput $out -RedirectStandardError "$out.err" -PassThru
    return @{ P = $p; Out = $out; Name = $Name }
}
function Wait-Child($c, [int]$Sec = 150) {
    if (-not $c.P.WaitForExit($Sec * 1000)) { try { $c.P.Kill() } catch { }; return "TIMEOUT" }
    $o = ''; foreach ($f in @($c.Out, "$($c.Out).err")) { if (Test-Path $f) { $o += (Get-Content -LiteralPath $f -Raw) } }
    return [string]$o
}
function Hold-Mutex([string]$Name, [string]$Signal) {
    # A separate process that holds a named mutex until it sees "<Signal>-release" (simulates another copy or another program)
    return Start-Child "hold-$Signal" $A @"
`$m = New-Object System.Threading.Mutex(`$false, '$Name'); [void]`$m.WaitOne(); Signal '$Signal'
Wait-For '$Signal-release' 90; `$m.ReleaseMutex(); 'released'
"@
}
function Wait-Signal($n, $sec = 45) { $t = [DateTime]::Now.AddSeconds($sec); while (-not (Test-Path (Join-Path $script:Sig $n))) { if ([DateTime]::Now -gt $t) { return $false }; Start-Sleep -Milliseconds 100 }; return $true }
function Send-Signal($n) { New-Item -ItemType File (Join-Path $script:Sig $n) -Force | Out-Null }
$rec = '@{ Type = ''reg''; Values = @() }'
function New-ValidBackup($Path) {
    $entries = '{"game-mode":{"Type":"reg","Values":[]}}'
    $doc = [ordered]@{ _format = 2; sha256 = (Get-LioTextHash $entries); entries = $entries; saved = '2026-12-01T00:00:00Z' }
    [IO.File]::WriteAllText($Path, (ConvertTo-Json $doc -Compress), (New-Object Text.UTF8Encoding($false)))
}

# =====================================================================
Section 'L. One copy per Windows account'
# =====================================================================
Reset-Lab
$bf = Join-Path $script:LioRoot "backup-$A.json"
$ca = Start-Child 'L1-A' $A @"
`$s = Open-TestSession; if (-not `$s.Ok) { "A-refused `$(`$s.State)"; exit 1 }
Set-LioBackupEntry 'game-mode' $rec; Signal 'a1'
Wait-For 'b1'
Set-LioBackupEntry 'mouse-accel' $rec; 'A-done'; Close-TestSession
"@
$cb = Start-Child 'L1-B' $A @"
Wait-For 'a1'
`$s = Open-TestSession; if (-not `$s.Ok) { "B-refused `$(`$s.State)"; Signal 'b1'; exit 0 }
Set-LioBackupEntry 'keyboard-repeat' $rec; 'B-saved'; Signal 'b1'
"@
[void](Wait-Signal 'a1'); $hashBeforeB = Get-Bytes $bf
$ob = Wait-Child $cb; $oa = Wait-Child $ca
$bRefused = $ob -match 'B-refused'
Check $bRefused "L1 a second copy for the same account is refused while the first is open ($($ob.Trim()))"
Check ($bRefused -and $oa -match 'A-done') 'L1 the first copy carries on normally'
if ($bRefused) {
    Check ((Get-Bytes $bf) -ne '<none>') 'L1 the refused copy left the backup alone'
    # The refused job is done again once the first copy has closed
    $cc = Start-Child 'L1-C' $A @"
`$s = Open-TestSession -WaitSeconds 20; if (-not `$s.Ok) { "C-refused `$(`$s.State)"; exit 1 }
Set-LioBackupEntry 'keyboard-repeat' $rec; 'C-saved'; Close-TestSession
"@
    $oc = Wait-Child $cc; Check ($oc -match 'C-saved') "L1 after the first copy closes, another copy can open ($($oc.Trim()))"
}
$e = Get-Entries $bf
Check (($e -join ',') -eq 'game-mode,keyboard-repeat,mouse-accel') "L1 both copies' records survive: $($e -join ', ')"
Check ((Read-LioBackupFile "$bf.bak" -StructureOnly).State -eq 'Ok') 'L1 the previous version (.bak) reads correctly'

# L2: a real race - 8 processes start together, each adds its own record
Reset-Lab
$kids = @(foreach ($i in 1..8) {
    Start-Child "L2-$i" $A @"
Wait-For 'go'
`$s = Open-TestSession -WaitSeconds 90; if (-not `$s.Ok) { "refused `$(`$s.State)"; exit 1 }
Start-Sleep -Milliseconds 1200
Set-LioBackupEntry 'race-$i' $rec; 'saved'; Close-TestSession
"@
})
Start-Sleep -Seconds 3; Send-Signal 'go'
$outs = @($kids | ForEach-Object { Wait-Child $_ 240 })
$script:Results.Add("INFO  L2 child output: " + (($outs | ForEach-Object { ($_ -split "`n" | Where-Object { $_ } | Select-Object -Last 1) }) -join ' / '))
$e = Get-Entries $bf
Check (@($outs | Where-Object { $_ -match 'saved' }).Count -eq 8) "L2 all 8 processes saved ($(@($outs | Where-Object { $_ -match 'saved' }).Count) of 8)"
Check ($e.Count -eq 8 -and @(1..8 | Where-Object { "race-$_" -notin $e }).Count -eq 0) "L2 all 8 records survive the race: $($e -join ', ')"
Check ((Read-LioBackupFile $bf).State -eq 'Ok') 'L2 the backup passes its checksum after the race'

# L3: stale backup - the file on disk changed after this copy read it
Reset-Lab
$s = Open-TestSession; Set-LioBackupEntry 'game-mode' (Invoke-Expression $rec)
$other = '{"game-mode":{"Type":"reg","Values":[]},"keyboard-repeat":{"Type":"reg","Values":[]}}'
$doc = [ordered]@{ _format = 2; sha256 = (Get-LioTextHash $other); entries = $other; saved = '2026-12-06T00:00:00Z' }
[IO.File]::WriteAllText($bf, (ConvertTo-Json $doc -Compress), (New-Object Text.UTF8Encoding($false)))
$before = Get-Bytes $bf; $threw = $null
try { Set-LioBackupEntry 'mouse-accel' (Invoke-Expression $rec) } catch { $threw = $_.Exception.Message }
Check ($threw -and $threw -match 'changed') "L3 saving over a backup that changed on disk is refused ($threw)"
Check ((Get-Bytes $bf) -eq $before) 'L3 the other record (keyboard-repeat) is still in the file, unchanged'
$sum = Invoke-LioApply @(Get-T 'game-dvr') $null
Check ($sum.Blocked) 'L3 after that, changes stay blocked until the backup is read again'
$s = Switch-Account $A
Check ($s.Ok -and ((Get-Entries $bf) -join ',') -eq 'game-mode,keyboard-repeat') 'L3 reading it again picks up the other record'

# L4: crash - a copy dies while holding the lock; the next copy gets it and sees the saved record
Reset-Lab
$c1 = Start-Child 'L4-A' $A @"
`$s = Open-TestSession; Set-LioBackupEntry 'game-mode' $rec; 'A-saved'; [Environment]::Exit(3)
"@
$o1 = Wait-Child $c1
$c2 = Start-Child 'L4-B' $A @"
`$s = Open-TestSession -WaitSeconds 15; if (-not `$s.Ok) { "B-refused `$(`$s.State)"; exit 1 }
"seen=" + ((`$script:Backup.Keys | Where-Object { `$_ -ne '_createdKeys' } | Sort-Object) -join ',')
Set-LioBackupEntry 'mouse-accel' $rec; 'B-saved'; Close-TestSession
"@
$o2 = Wait-Child $c2
Check ($o1 -match 'A-saved' -and $c1.P.ExitCode -eq 3) 'L4 the first copy saved and then crashed without releasing'
Check ($o2 -match 'seen=game-mode' -and $o2 -match 'B-saved') "L4 the next copy got the lock and saw the crashed copy's record ($($o2.Trim() -replace '\s+', ' '))"
Check (((Get-Entries $bf) -join ',') -eq 'game-mode,mouse-accel') 'L4 both records are in the backup'

# L5: nothing changes without the lock
Reset-Lab
$s = Open-TestSession; Close-TestSession
$m = $null; try { Save-LioBackup } catch { $m = $_.Exception.Message }
Check ($m -match 'lock|open') "L5 saving without the lock is refused ($m)"
$sum = Invoke-LioApply @(Get-T 'game-dvr') $null
Check ($sum.Blocked) 'L5 Apply without the lock changes nothing'
$sum = Invoke-LioUndo @(Get-T 'game-dvr') $null
Check ($sum.Blocked) 'L5 Undo without the lock changes nothing'
$m = $null; try { & $script:RealSetLioReg "Registry::HKEY_USERS\$A\Software\VoidTest" 'x' 'DWord' 1 } catch { $m = $_.Exception.Message }
Check ($m -match 'lock|open') "L5 the real registry writer refuses without the lock ($m)"
Check (-not (Test-Path -LiteralPath $bf)) 'L5 no backup file was written'

# L6: different accounts never block each other
Reset-Lab
$h = Start-Child 'L6-A' $A @"
`$s = Open-TestSession; if (-not `$s.Ok) { 'A-refused'; exit 1 }; Signal 'L6a'; Wait-For 'L6done' 60; Close-TestSession; 'A-closed'
"@
[void](Wait-Signal 'L6a'); Use-FakeAccount $B; $s = Open-TestSession
Check ($s.Ok) "L6 another Windows account can open while the first account's copy is open ($($s.State))"
Close-TestSession; Send-Signal 'L6done'; [void](Wait-Child $h)

# L7: the lock name is held by another program
Reset-Lab
New-ValidBackup $bf
$h = Hold-Mutex "Global\VoidGamingTweaks-Backup-$A" 'L7'
[void](Wait-Signal 'L7'); $before = Get-Bytes $bf
$s = Open-TestSession
Check (-not $s.Ok -and $s.State -eq 'Locked') "L7 when another program holds the lock, the app refuses (state $($s.State))"
$sum = Invoke-LioApply @(Get-T 'game-dvr') $null
Check ($sum.Blocked -and (Get-Bytes $bf) -eq $before) 'L7 nothing is applied or saved'
Send-Signal 'L7-release'; [void](Wait-Child $h)

# L8: the lock belongs to the thread that took it
Reset-Lab
$s = Open-TestSession
$lk = $null; if (Get-Variable -Name Locks -Scope Script -ErrorAction SilentlyContinue) { $lk = @($script:Locks.Values | Where-Object { $_.Name -like '*Backup*' })[0] }
Check ($lk -and $lk.ThreadId -eq [Threading.Thread]::CurrentThread.ManagedThreadId) 'L8 the lock records the thread that took it'
if ($lk) {
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({ param($mx) try { $mx.ReleaseMutex(); 'released' } catch { 'refused' } }).AddArgument($lk.Mutex)
    $r = @($ps.Invoke())[0]; $ps.Dispose(); $rs.Dispose()
    Check ($r -eq 'refused') "L8 another thread cannot release it (Windows refuses: $r)"
    $saved = $lk.ThreadId; $lk.ThreadId = $saved + 100000; $m = $null
    try { Close-LioSession } catch { $m = $_.Exception.Message }
    Check ($m -match 'thread') "L8 the engine refuses to release it from a different thread ($m)"
    $lk.ThreadId = $saved
    $c = Start-Child 'L8-B' $A "`$s = Open-TestSession; if (`$s.Ok) { 'B-open'; Close-TestSession } else { 'B-refused' }"
    Check ((Wait-Child $c) -match 'B-refused') 'L8 the lock is still held after the refused releases'
    Close-LioSession
    $c = Start-Child 'L8-C' $A "`$s = Open-TestSession; if (`$s.Ok) { 'C-open'; Close-TestSession } else { 'C-refused' }"
    Check ((Wait-Child $c) -match 'C-open') 'L8 released on its own thread, the next copy can open'
}
$app = Get-Content (Join-Path (Split-Path $script:EnginePath) 'LioApp.ps1') -Raw -ErrorAction SilentlyContinue
Check ($app -match 'Open-LioSession' -and $app -match 'Add_FormClosed\(\{[^}]*Close-LioSession' -and $app -match 'finally\s*\{[^}]*Close-LioSession') 'L8 the app takes the lock at start and releases it when the window closes and in finally (same thread as the window)'

# =====================================================================
Section 'S. Settings shared by every Windows account on this PC'
# =====================================================================
function Undo-One($Id, [switch]$All) { $t = Get-T $Id; if ($All) { $s = Invoke-LioUndo @($t) $null -ForAllAccounts } else { $s = Invoke-LioUndo @($t) $null }; return @{ Sum = $s; T = $t } }
# S1: account B applies after something else changed the value: the true original (A's) is what comes back
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
Set-NT 20   # changed outside Void Gaming Tweaks (for example by a Windows update)
$s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$s = Switch-Account $A; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq -1 -and $u.T.Result -eq 'Shared') "S1 A's Undo leaves the shared setting alone while B still uses it (value $(Get-NT), result $($u.T.Result))"
$s = Switch-Account $B; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq 10) "S1 the last account's Undo restores the TRUE original 10 (got $(Get-NT))"
Check ($u.T.Result -eq 'Restored') 'S1 reported as Restored'

# S2: B selected a change that A had already made: B now relies on it too
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$s = Switch-Account $B; $sb = Invoke-LioApply @(Get-T 'network-throttling') $null
$s = Switch-Account $A; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq -1) "S2 A's Undo keeps a shared change B also selected (value $(Get-NT))"
$s = Switch-Account $B; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq 10) "S2 B's Undo then restores the original 10 (got $(Get-NT))"

# S3: an account that was deleted from the PC does not keep a setting changed forever
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$script:GoneAccounts = @($B)
$s = Switch-Account $A; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq 10) "S3 with the other account deleted from Windows, Undo restores the original (got $(Get-NT))"

# S4: recovery - restore a shared setting for every account (explicit choice)
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$s = Switch-Account $A; $u = $null; try { $u = Undo-One 'network-throttling' -All } catch { }
Check ((Get-NT) -eq 10 -and $u -and $u.T.Result -eq 'Restored') "S4 'restore for every account' puts the original back now (got $(Get-NT))"
$s = Switch-Account $B; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq 10 -and -not $u.T.Result) "S4 the other account then has nothing left to undo, and the original stays (got $(Get-NT))"

# S5: the shared power plan
Reset-Lab
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'power-plan') $null); $plan = $script:PC.Active
$s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'power-plan') $null)
$s = Switch-Account $A; [void](Undo-One 'power-plan')
Check ($script:PC.Active -eq $plan -and $script:PC.Plans.Contains($plan)) "S5 A's Undo keeps the shared power plan while B uses it (active $($script:PC.Active))"
$s = Switch-Account $B; [void](Undo-One 'power-plan')
Check ($script:PC.Active -eq '381b4222-f694-41f0-9685-ff5bb260df2e' -and -not $script:PC.Plans.Contains($plan)) "S5 the last Undo returns to Balanced and removes the plan (active $($script:PC.Active))"

# S6: backups from before this fix kept shared settings in each account's own file; B's 'original' is A's change
function Write-AccountFile($Sid, $Orig) {
    $entries = ConvertTo-Json -Compress -Depth 8 -InputObject @{ 'network-throttling' = @{ Type = 'reg'; Values = @(@{ Scope = 'Machine'; Sub = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'; Name = 'NetworkThrottlingIndex'; Existed = $true; Kind = 'DWord'; Value = $Orig }) } }
    $doc = [ordered]@{ _format = 2; sha256 = (Get-LioTextHash $entries); entries = $entries; saved = '2026-12-01T00:00:00Z' }
    [IO.File]::WriteAllText((Join-Path $script:LioRoot "backup-$Sid.json"), (ConvertTo-Json $doc -Compress), (New-Object Text.UTF8Encoding($false)))
}
foreach ($order in @(@($A, $B), @($B, $A))) {
    Reset-Lab; Set-NT -1
    Write-AccountFile $A 10; Write-AccountFile $B -1
    foreach ($sid in $order) { $s = Switch-Account $sid; [void](Invoke-LioScan @(Get-T 'network-throttling')) }
    foreach ($sid in $order) { $s = Switch-Account $sid; [void](Undo-One 'network-throttling') }
    Check ((Get-NT) -eq 10) "S6 older per-account records ($($order -join ' then ')) still end with the true original 10 (got $(Get-NT))"
}

# S7: a damaged shared backup blocks every change for every account and is kept as it is
Reset-Lab; Set-NT 10
$mf = Join-Path $script:LioRoot 'backup-machine.json'; [IO.File]::WriteAllText($mf, '{"_format":2,"sha256":"00","entries":"{}"}')
$before = Get-Bytes $mf
$s = Switch-Account $A; $sum = Invoke-LioApply @((Get-T 'network-throttling'), (Get-T 'game-dvr')) $null
Check ($sum.Blocked -and (Get-NT) -eq 10) 'S7 a damaged shared backup blocks every change'
Check ((Get-Bytes $mf) -eq $before) 'S7 the damaged shared backup is left exactly as it is'

# S8: another account is changing shared settings right now
Reset-Lab; Set-NT 10
$h = Hold-Mutex 'Global\VoidGamingTweaks-Machine' 'S8'
[void](Wait-Signal 'S8')
$s = Switch-Account $A; $sum = Invoke-LioApply @(Get-T 'network-throttling') $null
Check ((Get-NT) -eq 10 -and ($sum.Blocked -or $sum.Failed -ge 1)) "S8 while another copy holds the shared lock, shared settings are not changed (value $(Get-NT))"
Send-Signal 'S8-release'; [void](Wait-Child $h)

# S10: a copy crashes while holding the shared lock: the next account still gets it, and the shared record is intact
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null); Close-TestSession
$c = Start-Child 'S10-crash' $B "if (-not (Enter-LioMachineLock 10)) { 'no-lock'; exit 1 }; 'holding'; [Environment]::Exit(9)"
$o = Wait-Child $c
$s = Switch-Account $B; $sum = Invoke-LioApply @(Get-T 'network-throttling') $null
$own = if (Get-Command Use-LioStore -ErrorAction SilentlyContinue) { @(Get-LioEntryOwners (Use-LioStore 'Machine' { Get-LioBackupEntry 'network-throttling' })) } else { @('<no shared backup in this engine>') }
Check ($o -match 'holding' -and $c.P.ExitCode -eq 9 -and -not $sum.Blocked -and $sum.Failed -eq 0 -and ($own -join ',') -eq "$A,$B") "S10 after a copy crashed holding the shared lock, another account gets it and is added to the record (owners $($own -join ', '))"
$s = Switch-Account $A; [void](Undo-One 'network-throttling'); $s = Switch-Account $B; [void](Undo-One 'network-throttling')
Check ((Get-NT) -eq 10) "S10 the true original still comes back at the end (got $(Get-NT))"

# S11: an older per-account record, and the shared lock was busy when the app opened: the record is still moved before
# the shared setting is used, so Undo restores the true original instead of leaving it behind in the account's file
Reset-Lab; Set-NT -1; Write-AccountFile $A 10
$h = Hold-Mutex 'Global\VoidGamingTweaks-Machine' 'S11'; [void](Wait-Signal 'S11')
$oldWait = $script:MachineLockWait; $script:MachineLockWait = 2
$s = Switch-Account $A
Send-Signal 'S11-release'; [void](Wait-Child $h); $script:MachineLockWait = $oldWait
$u = Undo-One 'network-throttling'
Check ((Get-NT) -eq 10 -and $u.T.Result -eq 'Restored') "S11 shared lock busy at start: the older record is moved when needed and Undo restores the original 10 (got $(Get-NT), $($u.T.Result))"

# ---- 2026-12-06 review, issue 3: owners are only removed when Windows confirms the account was deleted ----
$mf = Join-Path $script:LioRoot 'backup-machine.json'
function Get-MachineOwners($Id) { $r = Read-LioBackupFile $mf; if ($r.State -ne 'Ok' -or -not $r.Entries.ContainsKey($Id)) { return "<$($r.State)>" }; return (@($r.Entries[$Id].Owners) -join ',') }
function Test-MachineFileReadable { $ok = $false; if (Get-Command Use-LioStore -ErrorAction SilentlyContinue) { $ok = (Use-LioStore 'Machine' { (Read-LioBackupFile $mf).State }) -eq 'Ok' } else { $ok = (Read-LioBackupFile $mf).State -eq 'Ok' }; return $ok }
# S12: the other owner's account cannot be looked up (three kinds of lookup trouble): it is NOT treated as deleted
foreach ($kind in @('LookupErrors', 'NameErrors', 'ProfileGone')) {
    Reset-Lab; Set-NT 10
    $s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
    $s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
    Set-Variable -Scope Script -Name $kind -Value @($B)
    $s = Switch-Account $A; $u = Undo-One 'network-throttling'
    $what = @{ LookupErrors = 'the profile list cannot be read'; NameErrors = 'no profile and the account lookup fails'; ProfileGone = 'no profile but the account still exists' }[$kind]
    Check ((Get-NT) -eq -1 -and $u.T.Result -eq 'Shared' -and (Use-LioStore 'Machine' { (Get-LioEntryOwners (Get-LioBackupEntry 'network-throttling')) -join ',' }) -eq $B) "S12 $what for the other account: it is kept as an owner and the setting stays (value $(Get-NT), result $($u.T.Result))"
    Set-Variable -Scope Script -Name $kind -Value @()
    $s = Switch-Account $B; [void](Undo-One 'network-throttling')
    Check ((Get-NT) -eq 10) "S12 $what - the other account's own Undo later restores the original (got $(Get-NT))"
}
# S13: the account-status rules themselves
$cases = @(@('S-1-5-21-111-2001', 'Exists', 'local account, profile present'), @('S-1-5-21-111-2002', 'Deleted', 'local account, no profile, and this PC''s account database has no such user'),
           @('S-1-5-21-111-2003', 'Unknown', 'profile list unreadable'), @('S-1-5-21-111-2004', 'Unknown', 'local account, no profile, account database cannot be asked'),
           @('S-1-5-21-111-2005', 'Exists', 'local account, no profile, account still exists'), @('not-a-sid', 'Unknown', 'malformed SID'),
           @('S-1-5-21-777-1103', 'Unknown', 'DOMAIN account, no profile, domain controller out of reach (name lookup says not mapped)'),
           @('S-1-12-1-11-22-33-44', 'Unknown', 'Microsoft Entra ID account, no profile'),
           @('S-1-5-21-111-2006', 'Unknown', 'this PC''s own account-domain SID cannot be read'))
$script:GoneAccounts = @('S-1-5-21-111-2002', 'S-1-5-21-111-2006'); $script:LookupErrors = @('S-1-5-21-111-2003'); $script:NameErrors = @('S-1-5-21-111-2004'); $script:ProfileGone = @('S-1-5-21-111-2005'); $script:DomainOffline = @('S-1-5-21-777-1103', 'S-1-12-1-11-22-33-44')
foreach ($c in $cases) {
    if ($c[0] -eq 'S-1-5-21-111-2006') { $script:MachineSid = $null }
    $got = if (Get-Command Get-LioAccountStatus -ErrorAction SilentlyContinue) { Get-LioAccountStatus $c[0] } else { '<no status function>' }
    $script:MachineSid = 'S-1-5-21-111'
    Check ($got -eq $c[1]) "S13 $($c[2]) -> $($c[1]) (got $got)"
}
$script:GoneAccounts = @(); $script:LookupErrors = @(); $script:NameErrors = @(); $script:ProfileGone = @(); $script:DomainOffline = @()
# S12b: a DOMAIN owner while the domain controller is out of reach is never pruned, even though a name lookup says "not mapped"
$D = 'S-1-5-21-777-1103'
Reset-Lab; Set-NT 10
$s = Switch-Account $D; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$script:DomainOffline = @($D)
$u = Undo-One 'network-throttling'
Check ((Get-NT) -eq -1 -and $u.T.Result -eq 'Shared' -and (Use-LioStore 'Machine' { (Get-LioEntryOwners (Get-LioBackupEntry 'network-throttling')) -join ',' }) -eq $D) "S12b domain owner, domain controller out of reach: kept as an owner, the setting stays (value $(Get-NT), result $($u.T.Result))"
$script:DomainOffline = @()
$s = Switch-Account $D; [void](Undo-One 'network-throttling')
Check ((Get-NT) -eq 10) "S12b the domain account's own Undo later restores the original (got $(Get-NT))"
# S14: every owner was deleted and another account undoes: no empty list is saved; that account adopts and restores
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$script:GoneAccounts = @($A)
$s = Switch-Account $B; $u = Undo-One 'network-throttling'
Check ((Get-NT) -eq 10 -and $u.T.Result -eq 'Restored') "S14 all owners deleted: the next account's Undo restores the true original (got $(Get-NT), $($u.T.Result))"
$s = Switch-Account $B
Check ((Test-MachineFileReadable) -and $s.Ok) "S14 the shared backup still reads correctly afterwards (session $($s.State))"
# S15: same, but the next account APPLIES: it adopts the record (no empty list), the true original is kept
Reset-Lab; Set-NT 10
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$script:GoneAccounts = @($A)
$s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'network-throttling') $null)
$own = Get-MachineOwners 'network-throttling'
$s = Switch-Account $B
Check ($own -eq $B -and $s.Ok) "S15 all owners deleted, another account applies: it adopts the record, file stays readable (owners '$own', session $($s.State))"
[void](Undo-One 'network-throttling'); Check ((Get-NT) -eq 10) "S15 its Undo restores the true original (got $(Get-NT))"
# S16: an orphaned record on disk (empty Owners) never blocks anyone; a broken Owners list still does
function Write-MachineFile($EntryJson) {
    $doc = [ordered]@{ _format = 2; sha256 = (Get-LioTextHash $EntryJson); entries = $EntryJson; saved = '2026-12-06T00:00:00Z' }
    [IO.File]::WriteAllText($mf, (ConvertTo-Json $doc -Compress), (New-Object Text.UTF8Encoding($false)))
}
$ntJson = '{"Type":"reg","Values":[{"Scope":"Machine","Sub":"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile","Name":"NetworkThrottlingIndex","Existed":true,"Kind":"DWord","Value":10}]'
Reset-Lab; Set-NT -1; Write-MachineFile ('{"network-throttling":' + $ntJson + ',"Owners":[]}}')
$s = Switch-Account $B; $u = Undo-One 'network-throttling'
Check ($s.Ok -and (Get-NT) -eq 10 -and $u.T.Result -eq 'Restored' -and (Test-MachineFileReadable)) "S16 orphaned record on disk: the app opens normally and any account's Undo restores the original (session $($s.State), got $(Get-NT))"
foreach ($bad in @(@(',"Owners":["not a sid"]', 'an owner that is not a SID'), @('', 'no Owners list at all'), @(',"Owners":"S-1-5-21-1-1"', 'Owners that is not a list'), @(',"Owners":null', 'Owners:null'), @(',"Owners":[null]', 'Owners:[null]'), @(',"Owners":{}', 'Owners that is an object'))) {
    Reset-Lab; Set-NT -1; Write-MachineFile ('{"network-throttling":' + $ntJson + $bad[0] + '}}'); $h0 = Get-Bytes $mf
    $s = Switch-Account $B; $sum = Invoke-LioApply @(Get-T 'network-throttling') $null
    Check (-not $s.Ok -and $sum.Blocked -and (Get-NT) -eq -1 -and (Get-Bytes $mf) -eq $h0) "S16 $($bad[1]): still refused as unreadable, nothing changed, file kept (session $($s.State))"
}

# S17: the Owners rule itself (what the reader accepts)
if (Get-Command Test-LioOwnerList -ErrorAction SilentlyContinue) {
    $rules = @(@('{"Type":"reg","Owners":[]}', $true, 'an empty array (orphaned record)'), @('{"Type":"reg","Owners":["S-1-5-21-111-1001"]}', $true, 'one SID'),
               @('{"Type":"reg","Owners":null}', $false, 'Owners:null'), @('{"Type":"reg"}', $false, 'no Owners'), @('{"Type":"reg","Owners":"S-1-5-21-111-1001"}', $false, 'a single string'),
               @('{"Type":"reg","Owners":[null]}', $false, 'an array holding null'), @('{"Type":"reg","Owners":[5]}', $false, 'an array holding a number'))
    foreach ($x in $rules) { $got = Test-LioOwnerList ($x[0] | ConvertFrom-Json); Check ($got -eq $x[1]) "S17 Owners as $($x[2]): $(if ($x[1]) { 'accepted' } else { 'rejected' }) (got $got)" }
    Check (-not (Test-LioOwnerList @{ Type = 'reg'; Owners = $null }) -and (Test-LioOwnerList @{ Type = 'reg'; Owners = @() })) 'S17 the same rule for records in memory (null rejected, empty array accepted)'
}

# S9: per-account settings stay per account
Reset-Lab
$gm = 'Software\Microsoft\GameBar'
foreach ($sid in @($A, $B)) { $script:REG["Registry::HKEY_USERS\$sid\$gm|AutoGameModeEnabled"] = @{ Kind = 'DWord'; Value = 0 } }
$s = Switch-Account $A; [void](Invoke-LioApply @(Get-T 'game-mode') $null)
$s = Switch-Account $B; [void](Invoke-LioApply @(Get-T 'game-mode') $null)
$s = Switch-Account $A; [void](Undo-One 'game-mode')
Check ($script:REG["Registry::HKEY_USERS\$A\$gm|AutoGameModeEnabled"].Value -eq 0 -and $script:REG["Registry::HKEY_USERS\$B\$gm|AutoGameModeEnabled"].Value -eq 1) "S9 A's Undo restores only A's own settings"

# =====================================================================
Section 'M. Backup folder protection'
# =====================================================================
# A fake icacls that really "protects" (resets the fake permissions) when it succeeds
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) {
    if ($Exe -ne 'icacls.exe') { return @{ Output = @(); ExitCode = 0 } }
    $script:IcaclsCalls.Add(($ArgList -join ' ')); $n = $script:IcaclsCalls.Count
    $code = if ($script:IcaclsFailAt -and $n -eq $script:IcaclsFailAt) { 5 } else { $script:IcaclsExit }
    if ($code -eq 0 -and -not $script:IcaclsSticky) { foreach ($k in @($script:Acl.Keys)) { if ($k.StartsWith([IO.Path]::GetFullPath($script:LioRoot))) { $script:Acl.Remove($k) } } }
    return @{ Output = @("fake icacls exit $code"); ExitCode = $code }
}
function Invoke-LioNative($Exe, [object[]]$ArgList) { $r = Invoke-LioNativeChecked $Exe $ArgList; $global:LASTEXITCODE = $r.ExitCode; return $r.Output }
$script:IcaclsSticky = $false
$open = { $s = Open-TestSession; $s }
foreach ($at in 1..3) {
    Reset-Lab; New-ValidBackup $bf; $before = Get-Bytes $bf; $script:IcaclsFailAt = $at
    $s = & $open; $sum = Invoke-LioApply @(Get-T 'game-dvr') $null
    Check (-not $s.Ok -and $s.State -eq 'Unprotected' -and $sum.Blocked -and (Get-Bytes $bf) -eq $before) "M1 icacls step $at failing: folder not trusted, nothing changed (state $($s.State))"
}
Reset-Lab; New-ValidBackup $bf; $script:IcaclsSticky = $true
Set-FakeAcl $script:LioRoot (New-FakeAcl -Extra @(@{ Sid = 'S-1-5-32-545'; Allow = $true; Rights = 0x2 }))
$s = & $open
Check (-not $s.Ok -and $s.State -eq 'Unprotected') "M2 icacls says it worked but Users can still write: not trusted (state $($s.State))"
$script:IcaclsSticky = $false

Reset-Lab
$sids = @('S-1-1-0', 'S-1-5-32-545', 'S-1-5-11', 'S-1-3-0', 'S-1-3-4', $B)
$rights = @(0x2, 0x4, 0x10, 0x40, 0x100, 0x10000, 0x40000, 0x80000, 0x10000000, 0x40000000)
$missed = @()
foreach ($sid in $sids) { foreach ($r in $rights) {
    Set-FakeAcl $script:LioRoot (New-FakeAcl -Extra @(@{ Sid = $sid; Allow = $true; Rights = $r }))
    $t = Test-LioFolderProtected; if (-not ($t -is [hashtable] -and $t.Ok -eq $false)) { $missed += ('{0}:0x{1:x}' -f $sid, $r) }
} }
Check ($missed.Count -eq 0) "M3 every write, delete, permission and ownership right for every other account is caught ($($sids.Count * $rights.Count) cases; missed: $($missed -join ' '))"
Set-FakeAcl $script:LioRoot (New-FakeAcl -Extra @(@{ Sid = 'S-1-1-0'; Allow = $false; Rights = 0x1F01FF }))
$t = Test-LioFolderProtected; Check ($t -is [hashtable] -and $t.Ok) 'M3 read-only access for Users and a deny rule are fine'
Set-FakeAcl $script:LioRoot (New-FakeAcl -Protected $false)
$t = Test-LioFolderProtected; Check ($t -is [hashtable] -and -not $t.Ok) 'M3 inherited permissions (inheritance still on) are not trusted'
Set-FakeAcl $script:LioRoot (New-FakeAcl -Owner $B)
$t = Test-LioFolderProtected; Check ($t -is [hashtable] -and -not $t.Ok -and $t.Problem -match 'owner') "M4 a folder owned by a standard user is not trusted ($($t.Problem))"
Set-FakeAcl $script:LioRoot (New-FakeAcl -Owner 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
$t = Test-LioFolderProtected; Check ($t -is [hashtable] -and $t.Ok) 'M4 owned by TrustedInstaller is fine'
New-ValidBackup $bf; Set-FakeAcl $script:LioRoot (New-FakeAcl); Set-FakeAcl $bf (New-FakeAcl -Owner $B)
$t = Test-LioFolderProtected; Check ($t -is [hashtable] -and -not $t.Ok) 'M4 a backup file owned by a standard user is not trusted'

# M5: links
Reset-Lab
$elsewhere = Join-Path $root 'elsewhere'; New-Item -ItemType Directory $elsewhere -Force | Out-Null
Remove-Item -LiteralPath $script:LioRoot -Recurse -Force; New-Item -ItemType SymbolicLink -Path $script:LioRoot -Target $elsewhere | Out-Null
$s = & $open; $sum = Invoke-LioApply @(Get-T 'game-dvr') $null
Check (-not $s.Ok -and $sum.Blocked) "M5 the backup folder is a link: refused (state $($s.State))"
Check (@(Get-ChildItem $elsewhere -Force).Count -eq 0) 'M5 nothing was written through the link'
Reset-Lab
$target = Join-Path $root 'elsewhere-file.json'; New-ValidBackup $target; $tb = Get-Bytes $target
New-Item -ItemType SymbolicLink -Path $bf -Target $target | Out-Null
$s = & $open; $sum = Invoke-LioApply @(Get-T 'game-dvr') $null
Check (-not $s.Ok -and $sum.Blocked -and (Get-Bytes $target) -eq $tb) "M5 the backup file is a link: refused, the file it points to is unchanged (state $($s.State))"

# M6: a backup planted by a standard user before the folder was protected
Reset-Lab
New-ValidBackup $bf; $before = Get-Bytes $bf
Set-FakeAcl $script:LioRoot (New-FakeAcl -Protected $false -Extra @(@{ Sid = 'S-1-5-32-545'; Allow = $true; Rights = 0x6 }))
Set-FakeAcl $bf (New-FakeAcl -Owner $B)
$s = & $open; $sum = Invoke-LioApply @(Get-T 'game-dvr') $null
Check (-not $s.Ok -and $s.State -eq 'Untrusted' -and $sum.Blocked) "M6 a backup owned by a standard user in an unprotected folder is not read or used (state $($s.State))"
Check ((Get-Bytes $bf) -eq $before -and -not $script:Backup.ContainsKey('game-mode')) 'M6 the planted file is kept, unchanged and not loaded'
Close-TestSession; Use-FakeAccount $A; $s = & $open
Check (-not $s.Ok -and $s.State -eq 'Untrusted') "M6 it stays untrusted on the next start, even though the folder is now protected (state $($s.State))"

# M7: an admin-owned backup from a 2.x test build in an unprotected folder is trusted after protection
Reset-Lab
New-ValidBackup $bf
Set-FakeAcl $script:LioRoot (New-FakeAcl -Protected $false -Extra @(@{ Sid = 'S-1-5-32-545'; Allow = $true; Rights = 0x6 }))
$s = & $open
Check ($s.Ok -and ((Get-Entries $bf) -join ',') -eq 'game-mode') "M7 a genuine admin-owned backup is trusted after the folder is protected (state $($s.State))"

# M9 + M10: protected folder works; the check runs again before every save
Reset-Lab
$s = & $open
Check ($s.Ok) 'M9 a protected folder: normal use'
$sum = Invoke-LioApply @(Get-T 'game-dvr') $null; $before = Get-Bytes $bf
Check (-not $sum.Blocked -and $sum.Applied -eq 1) 'M9 a change is applied and saved'
Set-FakeAcl $bf (New-FakeAcl -Extra @(@{ Sid = 'S-1-5-32-545'; Allow = $true; Rights = 0x2 }))
$m = $null; try { Set-LioBackupEntry 'mouse-accel' (Invoke-Expression $rec) } catch { $m = $_.Exception.Message }
Check ($m -and (Get-Bytes $bf) -eq $before) "M10 permissions loosened while the app is open: the next save is refused ($m)"

# =====================================================================
Section 'N. The restore-point frequency setting is never changed'
# =====================================================================
$freq = (Get-LioMachinePath 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore') + '|SystemRestorePointCreationFrequency'
foreach ($case in @(@{ Have = $null; RP = 'ok' }, @{ Have = 1440; RP = 'ok' }, @{ Have = 1440; RP = 'throw' }, @{ Have = $null; RP = 'daily' })) {
    Reset-Lab; $s = Open-TestSession
    if ($null -ne $case.Have) { $script:REG[$freq] = @{ Kind = 'DWord'; Value = $case.Have } }
    $script:RP = $case.RP; $script:RegLog.Clear()
    $r = New-LioRestorePoint
    $touched = @($script:RegLog | Where-Object { $_ -match 'SystemRestorePointCreationFrequency' })
    $now = if ($script:REG.ContainsKey($freq)) { $script:REG[$freq].Value } else { $null }
    Check ($touched.Count -eq 0 -and $now -eq $case.Have) "N value $(if ($null -eq $case.Have) { 'missing' } else { $case.Have }), restore point '$($case.RP)': the setting was not written ($($touched -join '; '))"
    if ($case.RP -eq 'daily') { Check ($r.Detail -match 'already made a restore point') "N the 24-hour case is explained ($($r.Detail))" }
}

# ---------------- summary ----------------
Close-TestSession
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
$script:Results | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:passes passed, $script:fails failed"
if ($script:fails) { exit 1 }
