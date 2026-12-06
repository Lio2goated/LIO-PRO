<#
  LIO TWEAKS - BACKUP SAFETY TEST (simulated Windows, any PowerShell 5.1 or 7)
    pwsh -File packs-src/tests/test-backup.ps1                 # everything
    pwsh -File packs-src/tests/test-backup.ps1 -RegressionOnly # parts A and C-K only (also run on older engines)

  The backup file holds the user's ORIGINAL Windows settings. Undo depends on it.
  Rule under test: a backup that cannot be read and verified is never deleted, overwritten,
  moved or cleaned up, and no setting is changed while it is in that state.

  Part A = regression tests. They describe bugs found in the 4ede609 engine and must FAIL there.
  Part C = regression tests for review findings on commit 91e3e3d (recovery to an empty backup,
           missing main backup next to a .bak, failed file replacement). They must FAIL on 91e3e3d.
  Part D = regression tests for commit 25555bb: a damaged .bak is copied before it is replaced, or the save
           is blocked. They must FAIL on 25555bb.
  Part E = regression tests for commit 5012eaa: a refused backup save never leaves an unrecorded power plan
           (only the plan created by that run is removed; plans that existed before are never deleted).
  Part F = regression tests for commit 5012eaa: Undo reports a restored setting as Restored even when the
           backup record cannot be updated, keeps the entry, and always returns its summary.
           Parts E and F must FAIL on 5012eaa.
  Part G = regression tests for commit 28969ba: a real child process is killed at each step of creating the power
           plan; afterwards the plan is always recorded (or does not exist) and Undo removes exactly it.
  Part H = regression tests for commit 28969ba: registry folders are recorded before they are created, never
           created if that fails, and folders that already existed are never removed.
           Parts G and H must FAIL on 28969ba.
  H8/H8b and part I = regression tests for commit 53ba081: a registry folder another program creates in the
           meantime keeps its values and is not Lio's; power-plan cleanup never deletes a built-in, pre-existing or
           absent plan, and a plan Windows made despite an error is removed (or stays recorded). They FAIL on 53ba081.
  Part J = regression tests for commit 2eb34ae: after a stale power-plan record (I6, G4), Optimize records power mode
           under its own entry so Undo puts it back; a record that still holds a restorable previous plan is kept and
           power mode is left alone. They FAIL on 2eb34ae.
  Part K = regression tests for commit 9c4edb3 (Step 2): Lio never changes the refresh rate; an existing refresh
           entry (format 2 or old format) gives guidance only and is kept until the user confirms; confirm is refused
           when the backup is unreadable, cannot be saved, or the entry is invalid. They FAIL on 9c4edb3.
  Part B = the full behaviour of the fixed engine.
  -RegressionOnly runs parts A and C-K.
#>
param([switch]$RegressionOnly)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("liobackup-" + [guid]::NewGuid())
New-Item -ItemType Directory $root | Out-Null
$env:ProgramData = Join-Path $root 'ProgramData'; New-Item -ItemType Directory $env:ProgramData | Out-Null
$script:OrigSystemRoot = $env:SystemRoot
$env:SystemRoot = Join-Path $root 'Windows'; New-Item -ItemType Directory (Join-Path $env:SystemRoot 'Temp') -Force | Out-Null
$env:SystemDrive = 'C:'
. (Join-Path $PSScriptRoot "../app/LioEngine.ps1")
$ErrorActionPreference = 'Stop'
$script:RealSetLioReg = ${function:Set-LioReg}   # the engine's own registry writer, before the fakes replace it
$script:RealRemoveLioReg = ${function:Remove-LioReg}

$script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++; Write-Host "  PASS  $msg" } else { $script:fails++; Write-Host "  FAIL  $msg" -ForegroundColor Red } }
function Section($t) { Write-Host ''; Write-Host "== $t" }

# ---------------- fake Windows (registry only; enough for plain registry tweaks) ----------------
$script:REG = @{}; $script:RegWrites = 0
function Get-LioReg($Path, $Name) { $k = "$Path|$Name"; if ($script:REG.ContainsKey($k)) { return @{ Exists = $true; Kind = $script:REG[$k].Kind; Value = $script:REG[$k].Value } }; return @{ Exists = $false; Kind = $null; Value = $null } }
function Set-LioReg($Path, $Name, $Kind, $Value) {
    if (Get-Command Assert-LioRegistryWritable -ErrorAction SilentlyContinue) { Assert-LioRegistryWritable }   # same guard as the real writer
    $script:RegWrites++
    if ($Kind -eq 'DWord') { $Value = [int32]([int64]$Value) }
    $script:REG["$Path|$Name"] = @{ Kind = $Kind; Value = $Value }
}
function Remove-LioReg($Path, $Name) { $script:RegWrites++; $script:REG.Remove("$Path|$Name") }
function Test-LioFortniteRunning { return $false }
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) if ($ClassName -eq 'Win32_OperatingSystem') { [pscustomobject]@{ LastBootUpTime = (Get-Date).AddHours(-3) } } }

$profile = Join-Path $root 'Users\gamer'
$cfgDir = Join-Path $profile 'AppData\Local\FortniteGame\Saved\Config\WindowsClient'; New-Item -ItemType Directory $cfgDir -Force | Out-Null
$cfg = Join-Path $cfgDir 'GameUserSettings.ini'
$origIni = "[/Script/FortniteGame.FortGameUserSettings]`r`nbUseVSync=True`r`nbMotionBlur=True`r`nFrameRateLimit=60.000000`r`n[ScalabilityGroups]`r`nsg.ShadowQuality=3`r`n"
New-Item -ItemType Directory $script:LioRoot -Force | Out-Null
$script:Ctx.Sid = 'S-1-5-21-111-1001'; $script:Ctx.UserName = 'PC\gamer'; $script:Ctx.ProfilePath = $profile; $script:Ctx.SameUser = $true
$script:BackupFile = Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json"
# Since 2026-12-06 the engine saves, applies and undoes only while it holds this account's lock, and checks the folder
# permissions before every save (both covered by test-safety.ps1). Here the folder counts as protected and the lock is
# taken once. Older engines have none of these functions, so nothing changes when they are tested.
$lockSrc = @'
function Get-LioAclInfo([string]$Path) { @{ OwnerSid = 'S-1-5-32-544'; Protected = $true; Rules = @(); IsLink = $false } }
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) { @{ Output = @(); ExitCode = 0 } }
function Get-LioAccountStatus([string]$Sid) { 'Exists' }
if (Get-Command Enter-LioBackupLock -ErrorAction SilentlyContinue) { function Test-LioAdmin { $true }; if (-not (Enter-LioBackupLock 30)) { throw 'could not take the account lock' } }
'@
. ([scriptblock]::Create($lockSrc))
# Since 2026-12-06 the power plan is a setting shared by every account, so its record lives in the shared machine backup
# (backup-machine.json). On older engines it is still in the account's own file. These helpers pick the right one.
$script:HasMachineStore = [bool](Get-Command Get-LioMachineFile -ErrorAction SilentlyContinue)
function Get-PlanFile { if ($script:HasMachineStore) { return (Get-LioMachineFile) }; return $script:BackupFile }
function Get-PlanEntryInMemory { if ($script:HasMachineStore) { return (Use-LioStore 'Machine' { Get-LioBackupEntry 'power-plan' }) }; return (Get-LioBackupEntry 'power-plan') }
function Set-PlanRecord($Entry) {
    if (-not $script:HasMachineStore) { $script:Backup['power-plan'] = $Entry; Save-LioBackup; return }
    if (-not (Enter-LioMachineLock 30)) { throw 'could not take the shared lock' }
    try { Use-LioStore 'Machine' { Read-LioBackupStore; $h = $Entry.Clone(); $h['Owners'] = @($script:Ctx.Sid); $script:Backup['power-plan'] = $h; Save-LioBackup } } finally { Exit-LioMachineLock }
}
function New-MachineFile {   # an empty, valid shared backup (so a later save replaces it and keeps a .bak)
    if (-not $script:HasMachineStore) { return }
    if (-not (Enter-LioMachineLock 30)) { throw 'could not take the shared lock' }
    try { Use-LioStore 'Machine' { Read-LioBackupStore; Save-LioBackup } } finally { Exit-LioMachineLock }
}
$copyName = "Fortnite-GameUserSettings-$($script:Ctx.Sid).backup.ini"
$copyPath = Join-Path $script:LioRoot $copyName

function Get-Hash($p) { if (Test-Path -LiteralPath $p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash } else { '<missing>' } }
function Reset-Lab {
    # a fresh PC: written straight into the fake registry (not through the engine's guarded writer)
    $script:REG = @{}; $script:RegWrites = 0
    $script:REG["$(Get-LioUserPath 'System\GameConfigStore')|GameDVR_Enabled"] = @{ Kind = 'DWord'; Value = 1 }
    $script:REG["$(Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\GameDVR')|AppCaptureEnabled"] = @{ Kind = 'DWord'; Value = 1 }
    Get-ChildItem -LiteralPath $script:LioRoot -File -Force -ErrorAction SilentlyContinue | Remove-Item -Force
    if ($script:HasMachineStore) { Use-LioStore 'Machine' { $script:Backup = @{}; $script:BackupState = 'NotLoaded'; $script:BackupHash = $null } }
    Set-Content -LiteralPath $cfg -Value $origIni -NoNewline
}
function Get-Tweak($id) { $t = Get-LioTweaks @('fps', 'input', 'network') | Where-Object Id -eq $id; Invoke-LioScan @($t); $t.Selected = $true; return $t }
# A real backup made by the engine itself: Game DVR applied once, originals saved
function New-GoodBackup {
    Reset-Lab
    Read-LioBackup
    [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null)
}
# The user's backup becomes unreadable (disk error, crash while saving, a tool that "cleaned" it ...)
function Break-Backup([string]$How) {
    $b = [IO.File]::ReadAllBytes($script:BackupFile)
    switch ($How) {
        'truncate' { [IO.File]::WriteAllBytes($script:BackupFile, $b[0..([math]::Floor($b.Length / 2))]) }
        'empty'    { [IO.File]::WriteAllBytes($script:BackupFile, [byte[]]@()) }
        'binary'   { [IO.File]::WriteAllBytes($script:BackupFile, [byte[]](0, 159, 146, 150, 255, 0, 7, 1)) }
        'array'    { Set-Content -LiteralPath $script:BackupFile -Value '[1,2,3]' -NoNewline }
        default    { throw "unknown $How" }
    }
}

# =====================================================================
Section 'A. Regression tests (each describes a bug in the 4ede609 engine)'
# =====================================================================

# A1: an unreadable backup, then the user clicks Undo All
New-GoodBackup; Break-Backup 'truncate'; $h0 = Get-Hash $script:BackupFile
Read-LioBackup
try { [void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null) } catch { }
Check ((Get-Hash $script:BackupFile) -eq $h0) "A1 unreadable backup + Undo All: backup file unchanged (now $(Get-Hash $script:BackupFile))"

# A2: an unreadable backup, then the user clicks Optimize
New-GoodBackup; Break-Backup 'truncate'; $h0 = Get-Hash $script:BackupFile
# Windows (or the user) later turned Game DVR back on, so Optimize has something to change
$script:REG["$(Get-LioUserPath 'System\GameConfigStore')|GameDVR_Enabled"] = @{ Kind = 'DWord'; Value = 1 }
Read-LioBackup; $script:RegWrites = 0
try { [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null) } catch { }
Check ((Get-Hash $script:BackupFile) -eq $h0) 'A2 unreadable backup + Optimize: backup file unchanged'
Check ($script:RegWrites -eq 0) "A2 unreadable backup + Optimize: no Windows setting changed ($script:RegWrites writes)"

# A3: the engine's registry writer creates a new key while the backup is unreadable
New-GoodBackup; Break-Backup 'truncate'; $h0 = Get-Hash $script:BackupFile
Read-LioBackup
$calls = New-Object System.Collections.Generic.List[string]
$threw = $false
try {
    & {
        function Test-Path { $calls.Add('Test-Path'); return $false }
        function New-Item { $calls.Add('New-Item') }
        function New-ItemProperty { $calls.Add('New-ItemProperty') }
        & $script:RealSetLioReg 'Registry::HKEY_USERS\S-1-5-21-111-1001\Software\LioNewKey' 'Value' 'DWord' 1
    }
} catch { $threw = $true }
Check ($threw -and -not ($calls -contains 'New-Item') -and -not ($calls -contains 'New-ItemProperty')) "A3 registry write refused while the backup is unreadable (calls: $($calls -join ', '))"
Check ((Get-Hash $script:BackupFile) -eq $h0) 'A3 backup file unchanged by the registry writer'

# A4: backup file lost, but the original Fortnite settings copy is still there -> must never be overwritten
Reset-Lab
Set-Content -LiteralPath $copyPath -Value 'ORIGINAL settings from before Lio Tweaks' -NoNewline; $hc = Get-Hash $copyPath
Set-Content -LiteralPath $cfg -Value ($origIni -replace 'bUseVSync=True', 'bUseVSync=False') -NoNewline   # the game file is already tweaked
Read-LioBackup
try { [void](& $script:FortniteSettingsTweak.Apply) } catch { }
Check ((Get-Hash $copyPath) -eq $hc) 'A4 existing Fortnite original copy is never overwritten'

# A5: cleanup while the backup is unreadable must not delete the Fortnite copy it may still need
New-GoodBackup
Set-Content -LiteralPath $copyPath -Value 'ORIGINAL settings' -NoNewline
Set-Content -LiteralPath $script:BackupFile -Value '{"fortnite-settings":{"Type":"file","File":"x' -NoNewline   # cut off before the copy name
Read-LioBackup
$found = @(Get-LioCleanupFiles | Where-Object { $_.File.Name -eq $copyName })
Check ($found.Count -eq 0) 'A5 cleanup never offers to delete a Fortnite copy while a backup is unreadable'

# =====================================================================
Section 'C. Regression tests for commit 91e3e3d (review findings R1-R3)'
# =====================================================================
function Get-BackupFiles { $h = @{}; foreach ($f in @(Get-ChildItem -LiteralPath $script:LioRoot -File -Force -ErrorAction SilentlyContinue)) { $h[$f.Name] = Get-Hash $f.FullName }; return $h }
function Test-NothingLost($before, $label) {
    $lost = @(foreach ($n in $before.Keys) { $p = Join-Path $script:LioRoot $n; if ((Get-Hash $p) -ne $before[$n]) { "$n $(if (Test-Path -LiteralPath $p) { 'changed' } else { 'deleted' })" } })
    Check ($lost.Count -eq 0) "$label (lost or changed: $(if ($lost.Count) { $lost -join '; ' } else { 'none' }))"
}
$engineText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../app/LioEngine.ps1') -Raw
$appText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../app/LioApp.ps1') -Raw

# C1 (R1): the previous version is EMPTY (full undo, then one new change) and the main backup becomes unreadable.
#     Even if the user would say yes, nothing may replace the backup: no recovery feature exists at all.
Reset-Lab; Read-LioBackup
[void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null)
[void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null)   # main = empty backup
[void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)                   # main = mouse-accel, .bak = empty
Break-Backup 'truncate'
$bak = "$($script:BackupFile).bak"; $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
Read-LioBackup
if (Get-Command Restore-LioBackupFromPrevious -ErrorAction SilentlyContinue) { [void](Restore-LioBackupFromPrevious) }   # what "Yes" did in 91e3e3d
Read-LioBackup
Check ($script:BackupState -eq 'Unreadable') "C1 empty previous version: backup stays blocked (state $script:BackupState)"
Check ((Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak) 'C1 empty previous version: unreadable backup and .bak both unchanged'
Check ($engineText -notmatch 'Restore-LioBackupFromPrevious|Get-LioBackupRecovery' -and $appText -notmatch 'Restore-LioBackupFromPrevious|Get-LioBackupRecovery') 'C1 no recovery feature exists in the engine or the app'

# C2 (R2): the main backup is missing but a valid .bak is still there -> not a first run
Reset-Lab; Read-LioBackup
[void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null); [void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)   # .bak holds game-dvr
Remove-Item -LiteralPath $script:BackupFile -Force          # deleted by hand or by another program
$script:REG["$(Get-LioUserPath 'System\GameConfigStore')|GameDVR_Enabled"] = @{ Kind = 'DWord'; Value = 1 }
$before = Get-BackupFiles
Read-LioBackup; $script:RegWrites = 0
Check ($script:BackupState -eq 'Unreadable') "C2 main missing + .bak present: blocked, not a first run ($script:BackupState; $script:BackupProblem)"
$sa = Invoke-LioApply @((Get-Tweak 'game-dvr'), (Get-Tweak 'game-mode')) $null
$su = Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null
$saveThrew = $false; try { Save-LioBackup } catch { $saveThrew = $true }
Check ($script:RegWrites -eq 0 -and $saveThrew -and -not (Test-Path -LiteralPath $script:BackupFile)) "C2 main missing + .bak present: no setting changed, nothing saved, no new main file ($script:RegWrites writes)"
Test-NothingLost $before 'C2 main missing + .bak present: .bak preserved byte for byte'
foreach ($leftover in 'tmp', 'unreadable') {
    Reset-Lab
    $name = if ($leftover -eq 'tmp') { "backup-$($script:Ctx.Sid).json.tmp" } else { "backup-$($script:Ctx.Sid).unreadable-20260101-000000.json" }
    Set-Content -LiteralPath (Join-Path $script:LioRoot $name) 'left over' -NoNewline
    Read-LioBackup
    Check ($script:BackupState -eq 'Unreadable') "C2 main missing + only a .$leftover file left: blocked too"
}

# C3 (R3): file replacement fails
# (a) a real failure: something occupies the .bak name, so File.Replace cannot keep the previous version
New-GoodBackup; $hMain = Get-Hash $script:BackupFile
New-Item -ItemType Directory $bak | Out-Null; Set-Content (Join-Path $bak 'keep.txt') 'x'
$script:Backup['extra'] = @{ Type = 'reg'; Values = @() }
$threw = $false; try { Save-LioBackup } catch { $threw = $true }
Check ($threw -and (Get-Hash $script:BackupFile) -eq $hMain -and -not (Test-Path -LiteralPath "$($script:BackupFile).tmp") -and (Test-Path -LiteralPath (Join-Path $bak 'keep.txt'))) 'C3a folder at the .bak name: save fails, main backup unchanged, temp file removed, nothing else touched'
Remove-Item -LiteralPath $bak -Recurse -Force
# (b) the outcome Windows documents for a partial ReplaceFile failure: the old backup ends up under the .bak
#     name, the new data is still in .tmp, and the main name is empty
Reset-Lab; Read-LioBackup
[void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null); [void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)
Move-Item -LiteralPath $script:BackupFile -Destination $bak -Force
Set-Content -LiteralPath "$($script:BackupFile).tmp" 'new data that was being saved' -NoNewline
$before = Get-BackupFiles
Read-LioBackup; $script:RegWrites = 0
[void](Invoke-LioApply @(Get-Tweak 'game-mode') $null); [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null)
[void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null)
Check ($script:BackupState -eq 'Unreadable' -and $script:RegWrites -eq 0) "C3b after a partial replace failure: blocked, no setting changed ($script:BackupState, $script:RegWrites writes)"
Test-NothingLost $before 'C3b after a partial replace failure: .bak and .tmp preserved byte for byte'

# C4: no unreadable or original backup is ever deleted or overwritten, whatever the user does
foreach ($case in 'unreadable', 'main-missing') {
    Reset-Lab; Read-LioBackup
    [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null); [void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)
    Set-Content -LiteralPath $copyPath -Value 'ORIGINAL Fortnite settings' -NoNewline
    Set-Content -LiteralPath (Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).unreadable-20250101-000000.json") 'an older support copy' -NoNewline
    if ($case -eq 'unreadable') { Break-Backup 'truncate' } else { Remove-Item -LiteralPath $script:BackupFile -Force }
    $script:REG["$(Get-LioUserPath 'System\GameConfigStore')|GameDVR_Enabled"] = @{ Kind = 'DWord'; Value = 1 }
    $before = Get-BackupFiles
    Read-LioBackup; Read-LioBackup                                                  # app opened twice
    $all = Get-LioTweaks @('fps', 'input', 'network'); Invoke-LioScan $all; foreach ($t in $all) { $t.Selected = $true }
    [void](Invoke-LioApply $all $null)                                              # Optimize everything
    [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null); [void](Invoke-LioApply @(Get-Tweak 'game-mode') $null)   # one at a time
    [void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null)       # Undo All
    try { Save-LioBackup } catch { }
    try { Set-LioBackupEntry 'test' @{ Type = 'reg'; Values = @() } } catch { }
    try { Remove-LioBackupEntry 'game-dvr' } catch { }
    try { [void](& $script:FortniteSettingsTweak.Apply) } catch { }
    $tc = Get-Tweak 'temp-clean'; [void](& $tc.Custom.Apply)                        # cleanup
    try { [void](New-LioSupportReport (Join-Path $script:LioRoot 'logs') @('fps') $root) } catch { }
    try { & { function Test-Path { return $true }; function New-Item { }; function New-ItemProperty { }; & $script:RealSetLioReg 'Registry::HKEY_USERS\S-1-5-21-111-1001\Software\X' 'V' 'DWord' 1 } } catch { }
    $removeCalls = New-Object System.Collections.Generic.List[string]
    $removeThrew = $false
    try { & { function Test-Path { return $true }; function Remove-ItemProperty { $removeCalls.Add('Remove-ItemProperty') }; & $script:RealRemoveLioReg 'Registry::HKEY_USERS\S-1-5-21-111-1001\Software\X' 'V' } } catch { $removeThrew = $true }
    Check ($removeThrew -and $removeCalls.Count -eq 0) "C4 [$case] the engine's real Remove-LioReg refuses before touching the registry"
    Test-NothingLost $before "C4 [$case] every backup file, older support copy and Fortnite original copy kept byte for byte"
}

# =====================================================================
Section 'D. Regression tests for commit 25555bb: the previous version (.bak) is checked before it is replaced'
# =====================================================================
# Lab: the main backup reads correctly and a .bak (the version before it) sits next to it
function New-BakLab {
    Reset-Lab; Read-LioBackup
    [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null)       # first save: main only
    [void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)    # second save: .bak = first save
    $script:RegWrites = 0
}
function Get-SupportCopies { @(Get-ChildItem -LiteralPath $script:LioRoot -Filter "backup-$($script:Ctx.Sid).unreadable-*.json" -File -ErrorAction SilentlyContinue) }
$bak = "$($script:BackupFile).bak"; $tmpFile = "$($script:BackupFile).tmp"
$gameModeKey = "$(Get-LioUserPath 'Software\Microsoft\GameBar')|AutoGameModeEnabled"
$script:LogLines = New-Object System.Collections.Generic.List[string]
function Write-Log($t) { $script:LogLines.Add([string]$t) }   # stands in for the app's log, which the engine writes to when it exists

# D1: a valid .bak is replaced as normal (it becomes the version before the new save); no support copy
New-BakLab; $hMain = Get-Hash $script:BackupFile
[void](Invoke-LioApply @(Get-Tweak 'game-mode') $null); Read-LioBackup
Check ($script:BackupState -eq 'Ok' -and $script:Backup.ContainsKey('game-mode') -and (Get-Hash $bak) -eq $hMain -and (Get-SupportCopies).Count -eq 0) 'D1 valid .bak: save goes ahead, .bak becomes the previous main backup, no support copy needed'

# D2: a corrupted .bak is kept as an exact support copy BEFORE it is replaced, and the save is logged
foreach ($kind in 'garbage', 'truncated', 'empty') {
    New-BakLab; $hMain = Get-Hash $script:BackupFile
    $good = [IO.File]::ReadAllBytes($bak)
    switch ($kind) { 'garbage' { [IO.File]::WriteAllBytes($bak, [byte[]](0, 159, 146, 150, 255)) } 'truncated' { [IO.File]::WriteAllBytes($bak, $good[0..([math]::Floor($good.Length / 2))]) } 'empty' { [IO.File]::WriteAllBytes($bak, [byte[]]@()) } }
    $hBak = Get-Hash $bak; $script:LogLines.Clear()
    [void](Invoke-LioApply @(Get-Tweak 'game-mode') $null); Read-LioBackup
    $kept = @(Get-SupportCopies | Where-Object { (Get-Hash $_.FullName) -eq $hBak })
    Check ($kept.Count -eq 1) "D2 [$kind] corrupted .bak: an exact support copy was kept ($(@($kept | ForEach-Object Name) -join ', '))"
    Check ($script:BackupState -eq 'Ok' -and $script:Backup.ContainsKey('game-mode') -and (Get-Hash $bak) -eq $hMain) "D2 [$kind] corrupted .bak: the save then went ahead normally"
    Check (@($script:LogLines | Where-Object { $_ -match '\.bak' -and $_ -match 'copy' }).Count -ge 1) "D2 [$kind] corrupted .bak: not silent - the log says it was copied ($($script:LogLines -join ' | '))"
}

# D3: an unreadable .bak (held open by another program) cannot be copied -> save blocked, nothing changed
New-BakLab; $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
$lock = [IO.File]::Open($bak, 'Open', 'ReadWrite', 'None')
try {
    $lockEnforced = $true; try { [void][IO.File]::ReadAllBytes($bak) ; $lockEnforced = $false } catch { }
    if ($lockEnforced) {
        $t = Get-Tweak 'game-mode'; [void](Invoke-LioApply @($t) $null)
        $mainSame = (Get-Hash $script:BackupFile) -eq $hMain
    }
} finally { $lock.Dispose() }
if ($lockEnforced) {
    Check ($t.Result -eq 'Failed' -and $script:RegWrites -eq 0 -and -not $script:REG.ContainsKey($gameModeKey)) "D3 unreadable (locked) .bak: the change is refused and nothing in Windows is changed ($($t.Result))"
    Check ($t.Detail -match [regex]::Escape([IO.Path]::GetFileName($bak)) -and $t.Detail -match 'exact copy of it could not be kept') "D3 unreadable (locked) .bak: the refusal names the .bak as the cause ($($t.Detail))"
    Check ($mainSame -and (Get-Hash $bak) -eq $hBak -and -not (Test-Path -LiteralPath $tmpFile)) 'D3 unreadable (locked) .bak: main backup and .bak byte-identical, no temp file left'
} else { Write-Host '  SKIP  D3 this operating system does not enforce file locks between handles in one process (checked on Windows)' }

# D4: something that is not a file holds the .bak name (cannot be copied) -> save blocked
New-BakLab; $hMain = Get-Hash $script:BackupFile
Remove-Item -LiteralPath $bak -Force; New-Item -ItemType Directory $bak | Out-Null; Set-Content (Join-Path $bak 'keep.txt') 'x'
$t = Get-Tweak 'game-mode'; [void](Invoke-LioApply @($t) $null)
Check ($t.Result -eq 'Failed' -and $script:RegWrites -eq 0 -and (Get-Hash $script:BackupFile) -eq $hMain -and (Test-Path -LiteralPath (Join-Path $bak 'keep.txt')) -and -not (Test-Path -LiteralPath $tmpFile)) 'D4 folder at the .bak name: change refused, main backup byte-identical, folder untouched'
Remove-Item -LiteralPath $bak -Recurse -Force

# D5: a corrupted .bak whose support copy cannot be made (copy step fails) -> save blocked
New-BakLab; [IO.File]::WriteAllBytes($bak, [byte[]](0, 159, 146, 150, 255)); $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
$script:saveThrew = $false; $t = Get-Tweak 'game-mode'
& {
    function Save-LioBackupSupportCopy { return $null }   # the copy step fails (replaced only inside this block)
    try { Save-LioBackup } catch { $script:saveThrew = $true }
    [void](Invoke-LioApply @($t) $null)
}
Check ($script:saveThrew -and $t.Result -eq 'Failed' -and $script:RegWrites -eq 0) "D5 corrupted .bak, copy fails: save refused and the change is not made ($($t.Result))"
Check ((Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak -and -not (Test-Path -LiteralPath $tmpFile) -and (Get-SupportCopies).Count -eq 0) 'D5 corrupted .bak, copy fails: main backup and .bak byte-identical, no temp file left'
# ... and an Undo that cannot save keeps the backup too
$hMain = Get-Hash $script:BackupFile
& { function Save-LioBackupSupportCopy { return $null }; try { [void](Invoke-LioUndo @(Get-Tweak 'game-dvr') $null) } catch { } }
Check ((Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak) 'D5 corrupted .bak, copy fails: Undo cannot remove the entry, main backup and .bak byte-identical'

# D6: no .bak yet (first save after the first change) -> nothing to check, .bak is created normally
Reset-Lab; Read-LioBackup
[void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null); $hMain = Get-Hash $script:BackupFile
Check (-not (Test-Path -LiteralPath $bak)) 'D6 missing .bak: none after the first save'
[void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)
Check ((Get-Hash $bak) -eq $hMain -and (Get-SupportCopies).Count -eq 0) 'D6 missing .bak: the next save creates it from the previous main backup, no support copy'
Remove-Item function:Write-Log

# =====================================================================
Section 'E. Regression tests for commit 5012eaa: a refused save never leaves an unrecorded power plan'
# =====================================================================
# Fake powercfg (same behaviour as test-engine.ps1's), only for this part; the engine's own wrapper is put back after
$realPowercfg = ${function:Invoke-Powercfg}; $realOnBattery = ${function:Test-LioOnBattery}
$script:PlanDeleteWorks = $true
function Invoke-Powercfg {
    $a = @($args)
    switch ($a[0]) {
        '/getactivescheme' { return "Power Scheme GUID: $($script:PC.Active)  ($($script:PC.Plans[$script:PC.Active]))" }
        '/list' { return ($script:PC.Plans.Keys | ForEach-Object { "Power Scheme GUID: $_  ($($script:PC.Plans[$_]))" }) }
        '/a' { return 'Standby (S3)' }
        '-duplicatescheme' {
            if ($a[1] -eq 'e9a42b02-d5df-448d-aa00-03f14749eb61') { return 'Unable to perform operation. An internal error occurred.' }
            if (-not $script:PC.Plans.Contains($a[1])) { return 'Unable to perform operation. The power scheme does not exist.' }
            $g = if ($a.Count -ge 3 -and $a[2]) { ([string]$a[2]).ToLower() } else { [guid]::NewGuid().ToString() }   # optional destination GUID, as real powercfg
            if ($script:PC.Plans.Contains($g)) { return 'Unable to perform operation. Cannot create a file when that file already exists.' }
            $script:PC.Plans[$g] = 'copy'; return "Power Scheme GUID: $g  (copy)"
        }
        '/changename' { $script:PC.Plans[$a[1]] = $a[2]; return }
        '/setactive' { if ($script:PC.Plans.Contains($a[1])) { $script:PC.Active = $a[1] }; return }
        '/delete' { if ($script:PlanDeleteWorks) { $script:PC.Plans.Remove($a[1]) }; return }
    }
}
function Test-LioOnBattery { return $false }
$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'; $highPerf = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; $userPlan = '11111111-2222-3333-4444-555555555555'
$pf = Get-PlanFile; $pbak = "$pf.bak"
function New-PlanLab {
    $script:PC = @{ Plans = [ordered]@{ $balanced = 'Balanced'; $highPerf = 'High performance'; $userPlan = 'My own plan' }; Active = $balanced }
    $script:PlanDeleteWorks = $true
    New-BakLab; New-MachineFile
    [IO.File]::WriteAllBytes($pbak, [byte[]](0, 159, 146, 150, 255))   # damaged .bak whose copy will fail -> every save is refused
}
function Get-PlanState { return (@($script:PC.Plans.Keys | Sort-Object | ForEach-Object { "$_=$($script:PC.Plans[$_])" }) -join '; ') }

# E1: no power-plan entry yet; the backup save is refused after the plan would be created
New-PlanLab; $plans0 = Get-PlanState; $hMain = Get-Hash $pf; $hBak = Get-Hash $pbak
$t = Get-Tweak 'power-plan'
& { function Save-LioBackupSupportCopy { return $null }; [void](Invoke-LioApply @($t) $null) }
Check ((Get-PlanState) -eq $plans0) "E1 refused save: no new power plan left behind ($($script:PC.Plans.Count) plans: $(@($script:PC.Plans.Values) -join ', '))"
Check ($script:PC.Active -eq $balanced -and $t.Result -eq 'Failed' -and (Get-Hash $pf) -eq $hMain -and (Get-Hash $pbak) -eq $hBak) "E1 refused save: active plan, main backup and .bak unchanged; reported as failed ($($t.Result))"
Check ($t.Detail -match '(?i)no power plan was created|removed again') "E1 refused save: the message says no plan was left behind ($($t.Detail))"

# E2: a power-plan entry already exists but its plan was deleted (so a new one is made); the save is refused
New-PlanLab
Set-PlanRecord @{ Type = 'plan'; Previous = $balanced; Created = '99999999-8888-7777-6666-555555555555' }   # that plan no longer exists; saved normally: the damaged .bak is copied first, then replaced
[IO.File]::WriteAllBytes($pbak, [byte[]](0, 159, 146, 150, 255))
$plans0 = Get-PlanState; $hMain = Get-Hash $pf
$t = Get-Tweak 'power-plan'
& { function Save-LioBackupSupportCopy { return $null }; [void](Invoke-LioApply @($t) $null) }
Check ((Get-PlanState) -eq $plans0 -and (Get-Hash $pf) -eq $hMain) "E2 existing entry, refused save: no new plan left behind, main backup unchanged ($(@($script:PC.Plans.Values) -join ', '))"
Check ([string](Get-PlanEntryInMemory).Created -eq '99999999-8888-7777-6666-555555555555') 'E2 existing entry, refused save: the entry in memory is put back as it was'

# E3: the new plan cannot be deleted either -> reported plainly, and pre-existing plans are never deleted
New-PlanLab; $script:PlanDeleteWorks = $false
$t = Get-Tweak 'power-plan'
& { function Save-LioBackupSupportCopy { return $null }; [void](Invoke-LioApply @($t) $null) }
Check ($t.Result -eq 'Failed' -and ($script:PC.Plans.Count -eq 3 -or ($t.Detail -match 'could not be removed' -and $t.Detail -match 'Void Gaming Tweaks Performance'))) "E3 delete not possible: no plan is left behind, or the user is told exactly which one to remove ($($t.Detail))"
Check ($script:PC.Plans.Contains($balanced) -and $script:PC.Plans.Contains($highPerf) -and $script:PC.Plans.Contains($userPlan)) 'E3 every power plan that existed before is still there'

# E4: normal case still works - plan created, recorded and active; Undo removes only that plan
New-PlanLab; Remove-Item -LiteralPath $pbak -Force   # healthy again
$t = Get-Tweak 'power-plan'; [void](Invoke-LioApply @($t) $null); Read-LioBackup
$created = [string](Get-PlanEntryInMemory).Created
Check ($t.Result -eq 'Applied' -and $created -and $script:PC.Active -eq $created -and $script:PC.Plans[$created] -eq 'Void Gaming Tweaks Performance') "E4 normal save: plan created, recorded and active ($($t.Result))"
[void](Invoke-LioUndo @(Get-Tweak 'power-plan') $null)
Check ($script:PC.Active -eq $balanced -and -not $script:PC.Plans.Contains($created) -and $script:PC.Plans.Contains($userPlan) -and $script:PC.Plans.Contains($highPerf)) 'E4 Undo removes only the plan Lio created and switches back'

Set-Item function:Invoke-Powercfg $realPowercfg; Set-Item function:Test-LioOnBattery $realOnBattery

# =====================================================================
Section 'F. Regression tests for commit 5012eaa: Undo says what really happened'
# =====================================================================
$dvrKey = "$(Get-LioUserPath 'System\GameConfigStore')|GameDVR_Enabled"
# F1: the Windows setting is restored, but the backup record cannot be updated (damaged .bak, copy fails)
New-BakLab; [IO.File]::WriteAllBytes($bak, [byte[]](0, 159, 146, 150, 255)); $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
$t = Get-Tweak 'game-dvr'; $script:undoSum = $null; $script:undoEscaped = $null
& { function Save-LioBackupSupportCopy { return $null }; try { $script:undoSum = Invoke-LioUndo @($t) $null } catch { $script:undoEscaped = $_.Exception.Message } }
Check (-not $script:undoEscaped -and $script:undoSum) "F1 restored + record not updated: Undo returns its summary, no error escapes ($script:undoEscaped)"
Check ($t.Result -eq 'Restored' -and $script:REG[$dvrKey].Value -eq 1) "F1 restored + record not updated: item shown as Restored, and the Windows setting really is back ($($t.Result))"
Check ($t.Detail -match 'backup record could not be updated' -and $t.Detail -match '(?i)kept' -and $t.Detail -notmatch 'nothing was changed') "F1 restored + record not updated: the message says so plainly ($($t.Detail))"
Check ($script:undoSum.Restored -eq 1 -and $script:undoSum.Failed -eq 0 -and $script:undoSum.RecordNotUpdated -eq 1) "F1 restored + record not updated: summary counts it as restored, record not updated ($(if ($script:undoSum) { 'Restored=' + $script:undoSum.Restored + ' Failed=' + $script:undoSum.Failed + ' RecordNotUpdated=' + $script:undoSum.RecordNotUpdated }))"
Check ((Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak -and (Read-LioBackupFile $script:BackupFile).Entries.ContainsKey('game-dvr')) 'F1 restored + record not updated: main backup and .bak byte-identical, the entry with the original values is kept'
# F2: safe to retry - once the .bak can be copied, Undo again finishes the job with the same original values
$orig = (Read-LioBackupFile $script:BackupFile).Entries['game-dvr']
$t2 = Get-Tweak 'game-dvr'; $s2 = Invoke-LioUndo @($t2) $null; Read-LioBackup
Check ($t2.Result -eq 'Restored' -and $s2.RecordNotUpdated -eq 0 -and -not $script:Backup.ContainsKey('game-dvr') -and $script:REG[$dvrKey].Value -eq 1 -and @($orig.Values | Where-Object { $_.Name -eq 'GameDVR_Enabled' })[0].Value -eq 1) 'F2 retry: Undo completes, entry removed, original value (1) was the one kept and restored'
# F3: nothing could be restored (the registry write for the restore fails); backup fine
New-BakLab; $hMain = Get-Hash $script:BackupFile
$t = Get-Tweak 'game-dvr'; $script:undoSum = $null; $script:undoEscaped = $null
& {
    function Set-LioReg($Path, $Name, $Kind, $Value) { throw 'Access is denied' }
    function Remove-LioReg($Path, $Name) { throw 'Access is denied' }
    try { $script:undoSum = Invoke-LioUndo @($t) $null } catch { $script:undoEscaped = $_.Exception.Message }
}
Check (-not $script:undoEscaped -and $t.Result -eq 'Failed' -and $t.Detail -match 'Could not restore' -and $script:REG[$dvrKey].Value -eq 0) "F3 nothing restored: shown as Failed with the reason, setting unchanged ($($t.Detail))"
Check ($script:undoSum.Restored -eq 0 -and $script:undoSum.Failed -eq 1 -and (Read-LioBackupFile $script:BackupFile).Entries.ContainsKey('game-dvr')) 'F3 nothing restored: summary Restored=0 Failed=1, entry kept for a later try'

# =====================================================================
Section 'G. Regression tests for commit 28969ba: the power plan survives a crash (a real child process is killed)'
# =====================================================================
# A thrown error is not a crash (catch/finally still run), so these tests start a separate PowerShell process and kill
# it at an exact step. The fake powercfg keeps its plans in a file so the state outlives the killed process.
$enginePath = (Resolve-Path (Join-Path $PSScriptRoot '../app/LioEngine.ps1')).Path
$hostExe = (Get-Process -Id $PID).Path
$env:LIO_FAKE_PC = Join-Path $root 'fake-power.json'; $env:LIO_FAKE_REG = Join-Path $root 'fake-registry.json'
$fakeStateSrc = @'
function Get-FakePC { $j = [IO.File]::ReadAllText($env:LIO_FAKE_PC) | ConvertFrom-Json; $p = [ordered]@{}; foreach ($x in @($j.Plans)) { $p[[string]$x.Id] = [string]$x.Name }; return @{ Plans = $p; Active = [string]$j.Active; Overlay = [string]$j.Overlay; NoDelete = [bool]$j.NoDelete; IgnoreDest = [bool]$j.IgnoreDest; Quirk = [string]$j.Quirk; Deleted = @($j.Deleted | Where-Object { $_ }) } }
function Set-FakePC($s) { $o = [ordered]@{ Plans = @($s.Plans.Keys | ForEach-Object { [ordered]@{ Id = $_; Name = $s.Plans[$_] } }); Active = $s.Active; Overlay = $s.Overlay; NoDelete = [bool]$s.NoDelete; IgnoreDest = [bool]$s.IgnoreDest; Quirk = [string]$s.Quirk; Deleted = @($s.Deleted | Where-Object { $_ }) }; [IO.File]::WriteAllText($env:LIO_FAKE_PC, ($o | ConvertTo-Json -Depth 5)) }
function Get-FakeReg { $j = [IO.File]::ReadAllText($env:LIO_FAKE_REG) | ConvertFrom-Json; return @{ Keys = @($j.Keys | Where-Object { $_ }); Values = @($j.Values | Where-Object { $_ }) } }
function Set-FakeReg($s) { [IO.File]::WriteAllText($env:LIO_FAKE_REG, (@{ Keys = @($s.Keys); Values = @($s.Values) } | ConvertTo-Json -Depth 4)) }
function Stop-LioTestProcess($At) { if ($env:LIO_KILL -and $env:LIO_KILL -eq $At) { Stop-Process -Id $PID -Force } }
'@
$fakePowerSrc = @'
function Invoke-Powercfg {
    $a = @($args); $cmd = [string]$a[0]; Stop-LioTestProcess "before:$cmd"
    $s = Get-FakePC; $out = $null; $created = $false
    switch ($cmd) {
        '/getactivescheme' { $out = "Power Scheme GUID: $($s.Active)  ($($s.Plans[$s.Active]))" }
        '/list' { $out = @($s.Plans.Keys | ForEach-Object { "Power Scheme GUID: $_  ($($s.Plans[$_]))" }) }
        '/a' { $out = 'Standby (S3)' }
        '-duplicatescheme' {
            # Quirks for unusual Windows answers: an error that names a hidden built-in plan, an ID with no plan behind
            # it, the ID of a plan that already existed, or a plan created under the requested ID with an error printed
            if ($s.Quirk -eq 'echo-builtin') { $out = 'Unable to perform operation. The power scheme e9a42b02-d5df-448d-aa00-03f14749eb61 could not be copied.' }
            elseif ($s.Quirk -eq 'ghost-id') { $out = 'Power Scheme GUID: 0badc0de-0000-4000-8000-000000000001  (copy)' }
            elseif ($s.Quirk -eq 'echo-user') { $out = 'Power Scheme GUID: 11111111-2222-3333-4444-555555555555  (copy)' }
            elseif ([string]$a[1] -eq 'e9a42b02-d5df-448d-aa00-03f14749eb61') { $out = 'Unable to perform operation. An internal error occurred.' }
            elseif (-not $s.Plans.Contains([string]$a[1])) { $out = 'Unable to perform operation. The power scheme does not exist.' }
            else {
                $g = if ($a.Count -ge 3 -and $a[2] -and -not $s.IgnoreDest) { ([string]$a[2]).ToLower() } else { [guid]::NewGuid().ToString() }
                if ($s.Plans.Contains($g)) { $out = 'Unable to perform operation. Cannot create a file when that file already exists.' }
                else {
                    $s.Plans[$g] = $s.Plans[[string]$a[1]]; $created = $true; $out = "Power Scheme GUID: $g  ($($s.Plans[$g]))"
                    if ($s.Quirk -eq 'create-but-fail') { $out = 'Unable to perform operation. An internal error occurred.' }
                }
            }
        }
        '/changename' { if ($s.Plans.Contains([string]$a[1])) { $s.Plans[[string]$a[1]] = [string]$a[2] } }
        '/setactive' { if ($s.Plans.Contains([string]$a[1])) { $s.Active = [string]$a[1] } }
        '/delete' { $s.Deleted = @($s.Deleted) + [string]$a[1]; if (-not $s.NoDelete -and [string]$a[1] -ne $s.Active) { $s.Plans.Remove([string]$a[1]) } }   # every delete is logged; Windows never deletes the active plan
    }
    Set-FakePC $s
    if ($created) { Stop-LioTestProcess 'after:create' }
    Stop-LioTestProcess "after:$cmd"
    return $out
}
function Test-LioOnBattery { return $false }
function Get-LioPowerOverlay { return (Get-FakePC).Overlay }
function Set-LioPowerOverlay($g) { $s = Get-FakePC; $s.Overlay = $g; Set-FakePC $s; return $true }
function Get-LioUserPowerMode { return $null }
function Set-LioUserPowerMode($g) { return $false }
$script:RealReadBackupFile = ${function:Read-LioBackupFile}
function Read-LioBackupFile($Path, [switch]$StructureOnly) { if ([string]$Path -like '*.tmp') { $script:LioReadbacks++; Stop-LioTestProcess 'save-readback'; Stop-LioTestProcess "save-readback:$script:LioReadbacks" }; & $script:RealReadBackupFile $Path -StructureOnly:$StructureOnly }
'@
$fakeRegSrc = @'
function Test-LioFakeRegPath($p) { return ([string]$p) -like 'Registry::*' }
# Another program creates folders (and a value) right before Lio's Nth attempt to create one
function Invoke-LioFakeRace {
    if (-not $env:LIO_RACE_KEYS) { return }
    $script:LioCreateCalls++
    $at = if ($env:LIO_RACE_AT) { [int]$env:LIO_RACE_AT } else { 1 }
    if ($script:LioCreateCalls -ne $at) { return }
    $s = Get-FakeReg
    foreach ($k in ($env:LIO_RACE_KEYS -split ';')) { if (-not @($s.Keys | Where-Object { $_ -ieq $k }).Count) { $s.Keys += $k } }
    $s.Values = @($s.Values) + $env:LIO_RACE_VALUE; Set-FakeReg $s
}
# One folder level, like the engine's New-LioRegKey on Windows: opens an existing folder untouched, reports what happened
function New-LioRegKey($Path) {
    Invoke-LioFakeRace
    Stop-LioTestProcess 'before:New-Item'
    $s = Get-FakeReg
    if (@($s.Keys | Where-Object { $_ -ieq $Path }).Count) { return 'Existed' }
    $parent = $Path.Substring(0, $Path.LastIndexOf('\'))
    if (($parent -match '\\') -and -not @($s.Keys | Where-Object { $_ -ieq $parent }).Count) { throw "parent folder missing: $parent" }
    $s.Keys += $Path; Set-FakeReg $s
    Stop-LioTestProcess 'after:New-Item'
    return 'Created'
}
function Test-Path {
    [CmdletBinding()] param([Parameter(Position = 0)][string]$Path, [string]$LiteralPath, $PathType)
    $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    if (Test-LioFakeRegPath $p) { return (@((Get-FakeReg).Keys | Where-Object { $_ -ieq $p }).Count -gt 0) }
    Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
}
function New-Item {
    [CmdletBinding()] param([Parameter(Position = 0)][string]$Path, $ItemType, [switch]$Force, $Value)
    if (Test-LioFakeRegPath $Path) {
        Invoke-LioFakeRace
        Stop-LioTestProcess 'before:New-Item'
        $s = Get-FakeReg; $p = $Path
        if ($Force -and @($s.Keys | Where-Object { $_ -ieq $Path }).Count) { $s.Values = @($s.Values | Where-Object { $_ -notlike "$Path|*" }) }   # -Force recreates an existing registry key: its values are lost
        while ($p -match '\\') { if (-not @($s.Keys | Where-Object { $_ -ieq $p }).Count) { $s.Keys += $p }; $p = $p.Substring(0, $p.LastIndexOf('\')) }   # -Force makes every missing parent too
        Set-FakeReg $s; Stop-LioTestProcess 'after:New-Item'; return
    }
    Microsoft.PowerShell.Management\New-Item @PSBoundParameters
}
function New-ItemProperty {
    [CmdletBinding()] param([string]$LiteralPath, [string]$Path, $Name, $PropertyType, $Value, [switch]$Force)
    $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    $s = Get-FakeReg
    if (-not @($s.Keys | Where-Object { $_ -ieq $p }).Count) { throw "registry key not found: $p" }
    $s.Values = @($s.Values | Where-Object { $_ -ne "$p|$Name" }) + "$p|$Name"; Set-FakeReg $s
}
function Remove-ItemProperty { [CmdletBinding()] param([string]$LiteralPath, [string]$Path, $Name) $p = if ($LiteralPath) { $LiteralPath } else { $Path }; $s = Get-FakeReg; $s.Values = @($s.Values | Where-Object { $_ -ne "$p|$Name" }); Set-FakeReg $s }
function Get-Item {
    [CmdletBinding()] param([Parameter(Position = 0)][string]$Path, [string]$LiteralPath, [switch]$Force)
    $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    if (Test-LioFakeRegPath $p) { $s = Get-FakeReg; return [pscustomobject]@{ ValueCount = @($s.Values | Where-Object { $_ -like "$p|*" }).Count; SubKeyCount = @($s.Keys | Where-Object { $_ -like "$p\*" }).Count } }
    Microsoft.PowerShell.Management\Get-Item @PSBoundParameters
}
function Remove-Item {
    [CmdletBinding()] param([Parameter(Position = 0)][string]$Path, [string]$LiteralPath, [switch]$Force, [switch]$Recurse)
    $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    if (Test-LioFakeRegPath $p) { $s = Get-FakeReg; $s.Keys = @($s.Keys | Where-Object { $_ -ine $p }); Set-FakeReg $s; return }
    Microsoft.PowerShell.Management\Remove-Item @PSBoundParameters
}
'@
. ([scriptblock]::Create($fakeStateSrc))
$fakePowerSb = [scriptblock]::Create($fakePowerSrc); $fakeRegSb = [scriptblock]::Create($fakeRegSrc)
function Invoke-LioChild([string]$Code, [string]$KillAt, [switch]$Registry) {
    $f = Join-Path $root ("child-" + [guid]::NewGuid() + '.ps1')
    $pre = "`$ErrorActionPreference = 'Stop'`n`$env:SystemRoot = '$env:SystemRoot'`n. '$enginePath'`n" +
           "`$script:Ctx.Sid = '$($script:Ctx.Sid)'; `$script:Ctx.UserName = 'PC\gamer'; `$script:Ctx.ProfilePath = '$profile'; `$script:Ctx.SameUser = `$true`n" +
           "`$script:BackupFile = '$($script:BackupFile)'`nfunction Test-LioFortniteRunning { return `$false }`n"
    $body = $pre + $lockSrc + "`n" + $fakeStateSrc + "`n" + $fakePowerSrc + "`n" + $(if ($Registry) { $fakeRegSrc + "`n" } else { '' }) + "Read-LioBackup`n" + $Code
    [IO.File]::WriteAllText($f, $body)
    $fakeRoot = $env:SystemRoot; $env:SystemRoot = $script:OrigSystemRoot; $env:LIO_KILL = $KillAt
    $lock = [bool](Get-Command Exit-LioLock -ErrorAction SilentlyContinue)
    if ($lock) { Exit-LioLock (Get-LioBackupLockName) -All }   # the child is another copy of the app for the same account: it needs the account's lock
    try { $o = & $hostExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $f 2>&1 | Out-String; $code = $LASTEXITCODE }
    finally {
        $env:SystemRoot = $fakeRoot; Remove-Item env:LIO_KILL -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        if ($lock -and -not (Enter-LioBackupLock 30)) { throw 'could not take the account lock back after the child process' }
    }
    return @{ Out = $o; Exit = $code; Killed = ($o -notmatch 'CHILD-END') }
}
$applyCode = "`$t = Get-LioTweaks @('fps', 'input', 'network') | Where-Object Id -eq 'power-plan'; Invoke-LioScan @(`$t); `$t.Selected = `$true; [void](Invoke-LioApply @(`$t) `$null); 'RESULT=' + `$t.Result + ' DETAIL=' + `$t.Detail; 'CHILD-END'"
$undoCode = "`$t = Get-LioTweaks @('fps', 'input', 'network') | Where-Object Id -eq 'power-plan'; `$u = Invoke-LioUndo @(`$t) `$null; 'RESTORED=' + `$u.Restored + ' FAILED=' + `$u.Failed + ' DETAIL=' + `$t.Detail; 'CHILD-END'"
$lioPlan2 = '22222222-3333-4444-5555-666666666666'
function New-PlanCrashLab([switch]$NoHigh, [switch]$IgnoreDest, [switch]$NoDelete, [switch]$UserLioNamedPlan) {
    New-BakLab
    $p = [ordered]@{ $balanced = 'Balanced' }; if (-not $NoHigh) { $p[$highPerf] = 'High performance' }; $p[$userPlan] = 'My own plan'
    if ($UserLioNamedPlan) { $p[$lioPlan2] = 'Lio Tweaks Performance' }   # the user's own plan that happens to have the same name
    Set-FakePC @{ Plans = $p; Active = $balanced; Overlay = '00000000-0000-0000-0000-000000000000'; NoDelete = [bool]$NoDelete; IgnoreDest = [bool]$IgnoreDest }
    $script:PlansAtStart = @($p.Keys)
}
function Get-NewPlans { return @((Get-FakePC).Plans.Keys | Where-Object { $_ -notin $script:PlansAtStart }) }
function Test-StartPlansKept { $s = Get-FakePC; return (@($script:PlansAtStart | Where-Object { -not $s.Plans.Contains($_) }).Count -eq 0) }
function Get-DiskPlanEntry { $r = Read-LioBackupFile (Get-PlanFile); if ($r.Entries.ContainsKey('power-plan')) { return $r.Entries['power-plan'] }; return $null }

# G1: killed right after Windows created the plan (before it was renamed or switched to)
New-PlanCrashLab; $c = Invoke-LioChild $applyCode 'after:create'
$new = @(Get-NewPlans); $e = Get-DiskPlanEntry
Check ($c.Killed -and $new.Count -eq 1) "G1 the app process was really killed right after the plan was created ($($new.Count) new plan)"
Check ($e -and [string]$e.Created -eq $new[0]) "G1 after the crash the plan is already recorded under its exact ID (plan $($new -join ','), recorded '$($e.Created)')"
Check ((Get-FakePC).Active -eq $balanced) 'G1 the active plan is unchanged by the interrupted run'
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and @(Get-NewPlans).Count -eq 0 -and (Test-StartPlansKept) -and (Get-FakePC).Active -eq $balanced) "G1 Undo in a new session removes exactly that plan; every earlier plan kept ($(($u.Out -split "`n" | Select-String 'RESTORED=') -join ''))"

# G2: killed after the plan was renamed, before it was made active
New-PlanCrashLab; $c = Invoke-LioChild $applyCode 'after:/changename'
$new = @(Get-NewPlans); $e = Get-DiskPlanEntry
Check ($c.Killed -and $new.Count -eq 1 -and (Get-FakePC).Plans[$new[0]] -eq 'Void Gaming Tweaks Performance' -and $e -and [string]$e.Created -eq $new[0]) "G2 killed after the rename: 'Void Gaming Tweaks Performance' is recorded under its exact ID (recorded '$($e.Created)')"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and @(Get-NewPlans).Count -eq 0 -and (Test-StartPlansKept)) 'G2 Undo in a new session removes it and keeps every earlier plan'

# G3: killed in the middle of the first backup save (temp file written, not yet put in place)
New-PlanCrashLab; $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
$c = Invoke-LioChild $applyCode 'save-readback'
Check ($c.Killed -and @(Get-NewPlans).Count -eq 0) "G3 killed while saving the backup: no power plan exists yet ($(@(Get-NewPlans).Count) new)"
Check ((Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak -and (Read-LioBackupFile $script:BackupFile).State -eq 'Ok') 'G3 main backup and .bak byte-identical and still readable'

# G4: killed after the ID was saved but before Windows was asked to create the plan
New-PlanCrashLab; $c = Invoke-LioChild $applyCode 'before:-duplicatescheme'
$e = Get-DiskPlanEntry
Check ($c.Killed -and @(Get-NewPlans).Count -eq 0 -and $e -and [string]$e.Created -match $script:GuidOnly -and [string]$e.Created -notin $script:PlansAtStart) "G4 killed before the plan was created: the chosen ID is recorded, no plan exists (recorded '$($e.Created)')"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and $u.Out -match 'FAILED=0' -and (Test-StartPlansKept) -and @(Get-NewPlans).Count -eq 0 -and (Get-FakePC).Active -eq $balanced -and -not (Get-DiskPlanEntry)) "G4 Undo in a new session handles the missing plan: nothing deleted, entry cleared ($(($u.Out -split "`n" | Select-String 'RESTORED=') -join ''))"
$c = Invoke-LioChild $applyCode; $new = @(Get-NewPlans); $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Applied' -and $new.Count -eq 1 -and [string]$e.Created -eq $new[0] -and (Get-FakePC).Active -eq $new[0]) 'G4 Optimize afterwards creates exactly one plan, recorded and active'

# G5: Optimize again after a crash reuses the recorded plan instead of making another one
New-PlanCrashLab; [void](Invoke-LioChild $applyCode 'after:create')
$c = Invoke-LioChild $applyCode; $new = @(Get-NewPlans); $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Applied' -and $new.Count -eq 1 -and [string]$e.Created -eq $new[0] -and (Get-FakePC).Active -eq $new[0]) "G5 Optimize after the crash: still exactly one Lio plan ($($new.Count)), recorded and active"

# G6: an entry already exists but its plan was deleted; killed right after the replacement plan was created
New-PlanCrashLab
Set-PlanRecord @{ Type = 'plan'; Previous = $balanced; Created = '99999999-8888-7777-6666-555555555555' }
$c = Invoke-LioChild $applyCode 'after:create'; $new = @(Get-NewPlans); $e = Get-DiskPlanEntry
Check ($c.Killed -and $new.Count -eq 1 -and [string]$e.Created -eq $new[0]) "G6 existing entry: after the crash the entry already holds the new plan's ID (recorded '$($e.Created)')"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and @(Get-NewPlans).Count -eq 0 -and (Test-StartPlansKept)) 'G6 Undo removes it and keeps every earlier plan'

# G7: no performance plan to copy -> Windows power mode is used instead (unchanged behaviour)
New-PlanCrashLab -NoHigh; $c = Invoke-LioChild $applyCode; $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Applied' -and $e.Type -eq 'overlay' -and (Get-FakePC).Overlay -eq $script:OverlayBest -and @(Get-NewPlans).Count -eq 0) "G7 no plan to copy: power mode fallback still works, recorded as power mode ($($e.Type))"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and (Get-FakePC).Overlay -eq '00000000-0000-0000-0000-000000000000' -and -not (Get-DiskPlanEntry)) 'G7 Undo puts the power mode back'
# G7b: the ID was saved first, and taking it out again cannot be saved -> power mode is not touched at all
New-PlanCrashLab -NoHigh
$c = Invoke-LioChild ("`$script:SaveCalls = 0; `$script:RealSave = `${function:Save-LioBackup}; function Save-LioBackup { `$script:SaveCalls++; if (`$script:SaveCalls -ge 2) { throw 'disk full (test)' }; & `$script:RealSave }`n" + $applyCode)
Check ($c.Out -match 'RESULT=Failed' -and (Get-FakePC).Overlay -eq '00000000-0000-0000-0000-000000000000' -and @(Get-NewPlans).Count -eq 0) "G7b record could not be taken back: refused, power mode unchanged, no plan ($(($c.Out -split "`n" | Select-String 'RESULT=') -join ''))"

# G8: Windows creates the plan under a different ID than requested -> only that new plan is removed again
New-PlanCrashLab -IgnoreDest; $c = Invoke-LioChild $applyCode
Check ($c.Out -match 'RESULT=Failed' -and $c.Out -match 'different (power plan )?ID' -and @(Get-NewPlans).Count -eq 0 -and (Test-StartPlansKept) -and (Get-FakePC).Active -eq $balanced) "G8 ID mismatch: refused, the unexpected plan removed, earlier plans kept ($(($c.Out -split "`n" | Select-String 'RESULT=') -join ''))"
New-PlanCrashLab -IgnoreDest -NoDelete; $c = Invoke-LioChild $applyCode; $new = @(Get-NewPlans)
Check ($c.Out -match 'RESULT=Failed' -and $new.Count -eq 1 -and $c.Out -match [regex]::Escape($new[0]) -and $c.Out -match 'Power Options' -and (Test-StartPlansKept)) 'G8b mismatch and the plan cannot be removed: the user is told its exact ID; earlier plans kept'

# G9: the random ID happens to match a plan that already exists -> a different one is used
New-PlanCrashLab
$c = Invoke-LioChild ("`$script:Picks = @('$userPlan', 'abcdef01-2345-6789-abcd-ef0123456789'); `$script:PickN = 0; function New-LioRandomGuid { `$g = `$script:Picks[[math]::Min(`$script:PickN, 1)]; `$script:PickN++; return `$g }`n" + $applyCode)
$new = @(Get-NewPlans)
Check ($c.Out -match 'RESULT=Applied' -and $new.Count -eq 1 -and $new[0] -ne $userPlan -and (Get-FakePC).Plans[$userPlan] -eq 'My own plan' -and (Test-StartPlansKept)) "G9 an ID already in use is never used: the user's plan is untouched (new plan $($new -join ','))"

# G10: the user has their own plan called 'Lio Tweaks Performance' -> never deleted, by crash recovery or Undo
New-PlanCrashLab -UserLioNamedPlan; [void](Invoke-LioChild $applyCode 'after:create'); $u = Invoke-LioChild $undoCode
Check ((Get-FakePC).Plans.Contains($lioPlan2) -and (Test-StartPlansKept) -and @(Get-NewPlans).Count -eq 0) "G10 the user's own 'Lio Tweaks Performance' plan is kept; only Lio's recorded plan was removed"
Remove-Item env:LIO_FAKE_PC -ErrorAction SilentlyContinue

# =====================================================================
Section 'H. Regression tests for commit 28969ba: registry folders are recorded before they are created'
# =====================================================================
$dxLeaf = Get-LioUserPath 'Software\Microsoft\DirectX\UserGpuPreferences'; $dxParent = Get-LioUserPath 'Software\Microsoft\DirectX'
$regStart = @("Registry::HKEY_USERS\$($script:Ctx.Sid)", (Get-LioUserPath 'Software'), (Get-LioUserPath 'Software\Microsoft'))
function New-RegLab([string[]]$ExtraKeys) { New-BakLab; Set-FakeReg @{ Keys = @($regStart) + @($ExtraKeys | Where-Object { $_ }); Values = @() } }
function Get-DiskCreatedKeys { return @((Read-LioBackupFile $script:BackupFile).Entries['_createdKeys'] | Where-Object { $_ }) }
function Test-FakeKey($k) { return (@((Get-FakeReg).Keys | Where-Object { $_ -ieq $k }).Count -gt 0) }
$regWrite = "try { Set-LioReg '$dxLeaf' 'DirectXUserGlobalSettings' 'String' 'SwapEffectUpgradeEnable=1;'; 'WROTE' } catch { 'REFUSED: ' + `$_.Exception.Message }; 'CHILD-END'"

# H1: the backup cannot be saved -> the missing folder is not created
New-RegLab; [IO.File]::WriteAllBytes($bak, [byte[]](0, 159, 146, 150, 255)); $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
$script:h1 = $null
& { . $fakeRegSb; function Save-LioBackupSupportCopy { return $null }; try { & $script:RealSetLioReg $dxLeaf 'DirectXUserGlobalSettings' 'String' 'x'; $script:h1 = 'WROTE' } catch { $script:h1 = 'REFUSED: ' + $_.Exception.Message } }
Check ($script:h1 -like 'REFUSED*' -and -not (Test-FakeKey $dxParent) -and -not (Test-FakeKey $dxLeaf)) "H1 save refused: the registry folder was NOT created ($script:h1)"
Check ((Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak -and @($script:Backup['_createdKeys'] | Where-Object { $_ -ieq $dxLeaf }).Count -eq 0) 'H1 save refused: backup files unchanged and nothing left recorded in memory'

# H2: normal write: every folder about to be created (the leaf and its missing parent) is recorded first
New-RegLab
& { . $fakeRegSb; & $script:RealSetLioReg $dxLeaf 'DirectXUserGlobalSettings' 'String' 'x' }
$ck = @(Get-DiskCreatedKeys)
Check (($ck -contains $dxLeaf) -and ($ck -contains $dxParent) -and -not ($ck -contains $regStart[2]) -and (Test-FakeKey $dxLeaf)) "H2 both new folders recorded (parent and leaf), the existing one not ($($ck.Count) recorded)"
# H3: after the value is taken back, Undo removes both folders it created, deepest first, and keeps the existing parent
& { . $fakeRegSb; Remove-ItemProperty -LiteralPath $dxLeaf -Name 'DirectXUserGlobalSettings'; Read-LioBackup; [void](Invoke-LioUndo @() $null) }
Check (-not (Test-FakeKey $dxLeaf) -and -not (Test-FakeKey $dxParent) -and (Test-FakeKey $regStart[2]) -and @(Get-DiskCreatedKeys).Count -eq 0) 'H3 Undo removes both created folders and keeps the folder that was already there'

# H4: the folders already existed -> nothing recorded, and Undo never removes them (even when empty)
New-RegLab @($dxParent, $dxLeaf)
& { . $fakeRegSb; & $script:RealSetLioReg $dxLeaf 'DirectXUserGlobalSettings' 'String' 'x'; Remove-ItemProperty -LiteralPath $dxLeaf -Name 'DirectXUserGlobalSettings'; Read-LioBackup; [void](Invoke-LioUndo @() $null) }
Check ((Test-FakeKey $dxLeaf) -and (Test-FakeKey $dxParent) -and @(Get-DiskCreatedKeys).Count -eq 0) 'H4 folders that already existed are never recorded or removed'

# H5: killed after the folders were recorded, before they were created
New-RegLab; $c = Invoke-LioChild $regWrite 'before:New-Item' -Registry
$ck = @(Get-DiskCreatedKeys)
Check ($c.Killed -and ($ck -contains $dxLeaf) -and -not (Test-FakeKey $dxLeaf)) "H5 killed before creating: the folders are recorded, none exists ($($ck.Count) recorded)"
& { . $fakeRegSb; Read-LioBackup; [void](Invoke-LioUndo @() $null) }
Check (-not (Test-FakeKey $dxLeaf) -and (Test-FakeKey $regStart[2]) -and @(Get-DiskCreatedKeys).Count -eq 0) 'H5 Undo in a new session: nothing removed that existed, record cleared'

# H6: killed after the folders were created, before the value was written
New-RegLab; $c = Invoke-LioChild $regWrite 'after:New-Item' -Registry
$ck = @(Get-DiskCreatedKeys)
Check ($c.Killed -and (Test-FakeKey $dxParent) -and ($ck -contains $dxLeaf) -and ($ck -contains $dxParent)) "H6 killed after creating: every folder that exists is recorded ($($ck.Count) recorded)"
& { . $fakeRegSb; Read-LioBackup; [void](Invoke-LioUndo @() $null) }
Check (-not (Test-FakeKey $dxLeaf) -and -not (Test-FakeKey $dxParent) -and (Test-FakeKey $regStart[2])) 'H6 Undo in a new session removes exactly the folders Lio created'

# H7: a missing folder Undo would not be allowed to remove is never created
New-RegLab; $odd = Get-LioUserPath 'Software\LioUnknownVendor\Settings'; $script:h7 = $null
& { . $fakeRegSb; try { & $script:RealSetLioReg $odd 'V' 'DWord' 1; $script:h7 = 'WROTE' } catch { $script:h7 = 'REFUSED: ' + $_.Exception.Message } }
Check ($script:h7 -like 'REFUSED*' -and -not (Test-FakeKey $odd) -and @(Get-DiskCreatedKeys).Count -eq 0) "H7 a folder Undo could not remove is not created ($script:h7)"

# H8: another program creates the folders (with its own value) between Lio's check and Lio's create
New-RegLab; $script:LioCreateCalls = 0
$env:LIO_RACE_KEYS = "$dxParent;$dxLeaf"; $env:LIO_RACE_VALUE = "$dxLeaf|OtherAppSetting"; $env:LIO_RACE_AT = '1'
& { . $fakeRegSb; & $script:RealSetLioReg $dxLeaf 'DirectXUserGlobalSettings' 'String' 'x' }
$rs = Get-FakeReg; $ck = @(Get-DiskCreatedKeys)
Check (@($rs.Values) -contains "$dxLeaf|OtherAppSetting") "H8 race: the other program's value in the folder is kept ($(@($rs.Values) -join ', '))"
Check (-not ($ck -contains $dxLeaf) -and -not ($ck -contains $dxParent)) "H8 race: folders Lio did not create are taken off its record ($($ck.Count) recorded)"
Check (@($rs.Values) -contains "$dxLeaf|DirectXUserGlobalSettings") "H8 race: Lio's own value is still written"
& { . $fakeRegSb; Remove-ItemProperty -LiteralPath $dxLeaf -Name 'DirectXUserGlobalSettings'; Read-LioBackup; [void](Invoke-LioUndo @() $null) }
Check ((Test-FakeKey $dxLeaf) -and (Test-FakeKey $dxParent) -and @((Get-FakeReg).Values) -contains "$dxLeaf|OtherAppSetting") 'H8 race: Undo never removes the other program''s folders or values'
# H8b: Lio creates the parent, then the other program creates the leaf before Lio does
New-RegLab; $script:LioCreateCalls = 0
$env:LIO_RACE_KEYS = $dxLeaf; $env:LIO_RACE_VALUE = "$dxLeaf|OtherAppSetting"; $env:LIO_RACE_AT = '2'
& { . $fakeRegSb; & $script:RealSetLioReg $dxLeaf 'DirectXUserGlobalSettings' 'String' 'x' }
$ck = @(Get-DiskCreatedKeys)
Check (($ck -contains $dxParent) -and -not ($ck -contains $dxLeaf) -and @((Get-FakeReg).Values) -contains "$dxLeaf|OtherAppSetting") "H8b race on the second level: only the folder Lio created stays recorded, the other value is kept ($($ck.Count) recorded)"
& { . $fakeRegSb; Remove-ItemProperty -LiteralPath $dxLeaf -Name 'DirectXUserGlobalSettings'; Read-LioBackup; [void](Invoke-LioUndo @() $null) }
Check ((Test-FakeKey $dxLeaf) -and (Test-FakeKey $dxParent)) 'H8b race: Undo keeps both (the parent still holds the other program''s folder)'
Remove-Item env:LIO_RACE_KEYS, env:LIO_RACE_VALUE, env:LIO_RACE_AT -ErrorAction SilentlyContinue
Remove-Item env:LIO_FAKE_REG -ErrorAction SilentlyContinue

# =====================================================================
Section 'I. Regression tests for commit 53ba081: power-plan cleanup only ever removes the exact new plan'
# =====================================================================
$env:LIO_FAKE_PC = Join-Path $root 'fake-power.json'
function Set-PlanQuirk([string]$Quirk, [switch]$NoDelete) { $q = Get-FakePC; $q.Quirk = $Quirk; $q.NoDelete = [bool]$NoDelete; Set-FakePC $q }
function Get-ChildLine($c, $Key) { return (($c.Out -split "`n" | Select-String $Key) -join '') }
# I1: an error message that names a hidden Windows built-in plan never leads to deleting it
New-PlanCrashLab; Set-PlanQuirk 'echo-builtin'; $c = Invoke-LioChild $applyCode; $q = Get-FakePC
Check ($c.Out -match 'RESULT=Failed' -and @($q.Deleted).Count -eq 0 -and @(Get-NewPlans).Count -eq 0 -and -not (Get-DiskPlanEntry)) "I1 built-in plan named in an error: nothing deleted, record cleared (deleted: $(@($q.Deleted) -join ',') | $(Get-ChildLine $c 'RESULT='))"
# I2: Windows reports an ID that has no plan behind it -> no delete is even attempted
New-PlanCrashLab; Set-PlanQuirk 'ghost-id'; $c = Invoke-LioChild $applyCode; $q = Get-FakePC
Check ($c.Out -match 'RESULT=Failed' -and @($q.Deleted).Count -eq 0 -and (Test-StartPlansKept) -and -not (Get-DiskPlanEntry)) "I2 reported ID does not exist: no delete attempted, earlier plans kept (deleted: $(@($q.Deleted) -join ','))"
# I3: Windows reports the ID of a plan that already existed -> never deleted
New-PlanCrashLab; Set-PlanQuirk 'echo-user'; $c = Invoke-LioChild $applyCode; $q = Get-FakePC
Check ($c.Out -match 'RESULT=Failed' -and @($q.Deleted).Count -eq 0 -and $q.Plans[$userPlan] -eq 'My own plan' -and $c.Out -notmatch 'Power Options') "I3 reported ID is the user's own plan: never deleted, user not told to delete it (deleted: $(@($q.Deleted) -join ','))"
# I4: Windows created the plan under Lio's ID but reported an error -> exactly that plan is removed, then power mode is used
New-PlanCrashLab; Set-PlanQuirk 'create-but-fail'; $c = Invoke-LioChild $applyCode; $q = Get-FakePC; $e = Get-DiskPlanEntry
Check (@(Get-NewPlans).Count -eq 0 -and @($q.Deleted).Count -eq 1 -and @($q.Deleted)[0] -notin $script:PlansAtStart -and (Test-StartPlansKept)) "I4 plan created despite the error: only that new plan removed (deleted: $(@($q.Deleted) -join ','); new left: $(@(Get-NewPlans).Count))"
Check ($c.Out -match 'RESULT=Applied' -and $e.Type -eq 'overlay' -and $q.Overlay -eq $script:OverlayBest) "I4 then the power-mode fallback runs as before ($(Get-ChildLine $c 'RESULT='))"
# I5: ... and that plan cannot be removed -> the record is kept so Undo can remove it later; the problem is reported
New-PlanCrashLab; Set-PlanQuirk 'create-but-fail' -NoDelete; $c = Invoke-LioChild $applyCode; $new = @(Get-NewPlans); $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Failed' -and $new.Count -eq 1 -and $e -and [string]$e.Created -eq $new[0] -and $c.Out -match [regex]::Escape($new[0]) -and (Get-FakePC).Overlay -eq '00000000-0000-0000-0000-000000000000') "I5 cannot remove it: recovery record kept, problem reported, power mode untouched (recorded '$($e.Created)')"
Set-PlanQuirk ''; $u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and @(Get-NewPlans).Count -eq 0 -and (Test-StartPlansKept)) 'I5 Undo later removes exactly that plan'
# I6: ... removed, but taking the record back cannot be saved -> reported, power mode untouched, no plan left
New-PlanCrashLab; Set-PlanQuirk 'create-but-fail'
$c = Invoke-LioChild ("`$script:SaveCalls = 0; `$script:RealSave = `${function:Save-LioBackup}; function Save-LioBackup { `$script:SaveCalls++; if (`$script:SaveCalls -ge 2) { throw 'disk full (test)' }; & `$script:RealSave }`n" + $applyCode)
Check ($c.Out -match 'RESULT=Failed' -and @(Get-NewPlans).Count -eq 0 -and (Test-StartPlansKept) -and (Get-FakePC).Overlay -eq '00000000-0000-0000-0000-000000000000') "I6 record cannot be taken back: reported, no plan left, power mode untouched ($(Get-ChildLine $c 'RESULT='))"
Remove-Item env:LIO_FAKE_PC -ErrorAction SilentlyContinue

# =====================================================================
Section 'J. Regression tests for commit 2eb34ae: Undo never leaves power mode changed after a stale plan record'
# =====================================================================
$env:LIO_FAKE_PC = Join-Path $root 'fake-power.json'
$overlayStart = '00000000-0000-0000-0000-000000000000'
function Get-SaveFailCode([int]$N) { return "`$script:SaveCalls = 0; `$script:RealSave = `${function:Save-LioBackup}; function Save-LioBackup { `$script:SaveCalls++; if (`$script:SaveCalls -eq $N) { throw 'disk full (test)' }; & `$script:RealSave }`n" }
function Test-NoUnrelatedDelete { $q = Get-FakePC; return (@($q.Deleted | Where-Object { $_ -in $script:PlansAtStart -or $_ -in @($balanced, $highPerf, $userPlan, 'e9a42b02-d5df-448d-aa00-03f14749eb61', 'a1841308-3541-4fab-bc81-f71556f20b4a') }).Count -eq 0) }
function New-I6State {   # a plan created despite an error, removed, and the record could not be taken back
    New-PlanCrashLab; Set-PlanQuirk 'create-but-fail'
    [void](Invoke-LioChild ((Get-SaveFailCode 2) + $applyCode))
    $script:StaleId = [string](Get-DiskPlanEntry).Created
}
function New-G4State {   # killed after the chosen ID was saved, before Windows was asked to make the plan; no plan to copy
    New-PlanCrashLab -NoHigh; [void](Invoke-LioChild $applyCode 'before:-duplicatescheme')
    $script:StaleId = [string](Get-DiskPlanEntry).Created
}
# J1: I6 state, then Optimize (power-mode fallback), then Undo
New-I6State
Check ($script:StaleId -and (Get-DiskPlanEntry).Type -eq 'plan' -and @(Get-NewPlans).Count -eq 0) "J1 setup: I6 left a stale plan record with no plan behind it ('$script:StaleId')"
$c = Invoke-LioChild $applyCode; $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Applied' -and $e.Type -eq 'overlay' -and [string]$e.Previous -eq $overlayStart -and (Get-FakePC).Overlay -eq $script:OverlayBest) "J1 Optimize after I6: power mode changed AND recorded as power mode (entry type '$($e.Type)')"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and (Get-FakePC).Overlay -eq $overlayStart -and -not (Get-DiskPlanEntry)) "J1 Undo puts the original power mode back (power mode now $((Get-FakePC).Overlay))"
Check ((Test-StartPlansKept) -and (Test-NoUnrelatedDelete) -and @(Get-NewPlans).Count -eq 0) "J1 no earlier or built-in plan was deleted (deleted: $(@((Get-FakePC).Deleted) -join ','))"
# J2: G4 state, then Optimize (no plan to copy -> power mode), then Undo
New-G4State
Check ($script:StaleId -and @(Get-NewPlans).Count -eq 0) "J2 setup: G4 left a stale plan record ('$script:StaleId')"
$c = Invoke-LioChild $applyCode; $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Applied' -and $e.Type -eq 'overlay' -and (Get-FakePC).Overlay -eq $script:OverlayBest) "J2 Optimize after G4: power mode recorded as power mode (entry type '$($e.Type)')"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and (Get-FakePC).Overlay -eq $overlayStart -and (Test-StartPlansKept) -and (Test-NoUnrelatedDelete)) "J2 Undo puts the original power mode back; no plan deleted (power mode now $((Get-FakePC).Overlay))"
# J3: the stale record still holds a real restore target (previous plan exists and is not the active one) -> kept, power mode untouched
New-PlanCrashLab -NoHigh
Set-PlanRecord @{ Type = 'plan'; Previous = $userPlan; Created = '99999999-8888-7777-6666-555555555555' }
$c = Invoke-LioChild $applyCode; $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Failed' -and (Get-FakePC).Overlay -eq $overlayStart -and $c.Out -match 'Undo' -and $e.Type -eq 'plan' -and [string]$e.Previous -eq $userPlan -and [string]$e.Created -eq '99999999-8888-7777-6666-555555555555') "J3 previous plan still restorable: record kept with the same data, power mode NOT changed, user told to Undo first ($(Get-ChildLine $c 'RESULT='))"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and (Get-FakePC).Active -eq $userPlan -and -not (Get-DiskPlanEntry) -and (Test-StartPlansKept)) 'J3 Undo still switches back to the previous plan and clears the record'
$c = Invoke-LioChild $applyCode; $u = Invoke-LioChild $undoCode
Check ($c.Out -match 'RESULT=Applied' -and (Get-FakePC).Overlay -eq $overlayStart -and $u.Out -match 'RESTORED=1') 'J3 then Optimize and Undo of power mode work normally'
# J4: clearing the stale record cannot be saved -> power mode untouched, the stale record (with its data) still on disk
New-G4State
$c = Invoke-LioChild ((Get-SaveFailCode 3) + $applyCode); $e = Get-DiskPlanEntry
Check ($c.Out -match 'RESULT=Failed' -and (Get-FakePC).Overlay -eq $overlayStart -and $e.Type -eq 'plan' -and [string]$e.Created -eq $script:StaleId -and [string]$e.Previous -eq $balanced) "J4 record cannot be cleared: power mode untouched, the stale record kept as it was ($(Get-ChildLine $c 'RESULT='))"
Check ((Test-StartPlansKept) -and (Test-NoUnrelatedDelete) -and @(Get-NewPlans).Count -eq 0) 'J4 no plan left behind and none deleted that was there before'
# J5: killed in the middle of the save that clears the stale record -> afterwards the record is either the old one or gone, never half; power mode untouched; Undo works
New-G4State
$c = Invoke-LioChild $applyCode 'save-readback:3'; $e = Get-DiskPlanEntry; $st = (Read-LioBackupFile (Get-PlanFile)).State
Check ($c.Killed -and $st -eq 'Ok' -and (Get-FakePC).Overlay -eq $overlayStart -and $e.Type -eq 'plan' -and [string]$e.Created -eq $script:StaleId) "J5 killed while clearing the stale record: backup readable, old record intact, power mode untouched (state $st)"
$u = Invoke-LioChild $undoCode
Check ($u.Out -match 'RESTORED=1' -and (Get-FakePC).Overlay -eq $overlayStart -and (Test-StartPlansKept) -and (Test-NoUnrelatedDelete) -and -not (Get-DiskPlanEntry)) 'J5 Undo in a new session clears it; nothing deleted, power mode as at the start'
# J6: power mode is never changed while another kind of power record is in the backup (guard in the power-mode code itself)
New-PlanCrashLab -NoHigh
Set-PlanRecord @{ Type = 'plan'; Previous = $balanced; Created = '99999999-8888-7777-6666-555555555555' }
# (since 2026-12-06 the power record is in the shared machine backup, so the power-mode code runs with it selected, as Apply does)
$c = Invoke-LioChild "if (Get-Command Open-LioMachineStore -ErrorAction SilentlyContinue) { [void](Open-LioMachineStore); `$o = Use-LioStore 'Machine' { Invoke-LioOverlayApply } } else { `$o = Invoke-LioOverlayApply }; 'OVERLAY=' + `$o.Ok + ' ' + `$o.Detail; 'CHILD-END'"
Check ($c.Out -match 'OVERLAY=False' -and (Get-FakePC).Overlay -eq $overlayStart -and (Get-DiskPlanEntry).Type -eq 'plan') "J6 power-mode code refuses to run without its own record ($(Get-ChildLine $c 'OVERLAY='))"
Remove-Item env:LIO_FAKE_PC -ErrorAction SilentlyContinue

# =====================================================================
Section 'K. Regression tests for commit 9c4edb3 (Step 2): the refresh rate is never changed; old entries are guidance-only'
# =====================================================================
# Fake displays: every attempt to change a display mode is counted - Lio must never make one
$script:DISP = @(@{ Device = '\\.\DISPLAY1'; Width = 2560; Height = 1440; CurrentHz = 144; MaxHz = 144 })
$script:DispSets = 0
function Get-LioDisplays { foreach ($d in $script:DISP) { [pscustomobject]$d } }
function Set-LioDisplayHz($Device, $Hz) { $script:DispSets++; foreach ($d in $script:DISP) { if ($d.Device -eq $Device) { $d.CurrentHz = [int]$Hz } }; return 0 }
$refreshEntry = @{ Type = 'refresh'; Displays = @(@{ Device = '\\.\DISPLAY1'; Hz = 60 }) }
function Get-DiskRefresh { $r = Read-LioBackupFile $script:BackupFile; if ($r.Entries.ContainsKey('refresh-rate')) { return $r.Entries['refresh-rate'] }; return $null }
function Test-RefreshKept { $e = Get-DiskRefresh; return ($e -and $e.Type -eq 'refresh' -and @($e.Displays).Count -eq 1 -and [string]@($e.Displays)[0].Device -eq '\\.\DISPLAY1' -and [int]@($e.Displays)[0].Hz -eq 60) }
function Invoke-Confirm($Id) { try { return (Confirm-LioManualUndo $Id) } catch { return @{ Ok = $false; Detail = "ERROR: $($_.Exception.Message)" } } }
function New-RefreshLab {   # a healthy backup (with .bak) that also holds an entry written by an older version
    New-BakLab; $script:Backup['refresh-rate'] = $refreshEntry; Save-LioBackup
    $script:DISP[0].CurrentHz = 144; $script:DispSets = 0
}
# K1: an existing format-2 entry -> Undo gives guidance only: nothing changed, the entry kept with its data
New-RefreshLab
$t = Get-Tweak 'refresh-rate'; $s = Invoke-LioUndo @($t) $null
Check ($t.Result -eq 'Manual' -and $s.Manual -eq 1 -and $s.Restored -eq 0 -and $s.Failed -eq 0) "K1 existing entry: Undo result is 'needs you', not restored ($($t.Result); manual=$($s.Manual) restored=$($s.Restored))"
Check ($script:DispSets -eq 0 -and $script:DISP[0].CurrentHz -eq 144 -and (Test-RefreshKept)) "K1 no display change, entry kept with the saved rate ($script:DispSets change(s))"
Check ($t.Detail -match '60 Hz' -and $t.Detail -match 'Advanced display' -and $t.Detail -match '144 Hz' -and $t.Detail -match '(?i)confirm') "K1 the steps name the saved rate, the current rate and the Settings page ($($t.Detail))"
# K2: Undo again (and Undo All) -> still only guidance, entry still kept
$t = Get-Tweak 'refresh-rate'; [void](Invoke-LioUndo @($t) $null)
$all = Get-LioTweaks @('fps', 'input', 'network'); $sa = Invoke-LioUndo $all $null
Check ($sa.Manual -eq 1 -and $script:DispSets -eq 0 -and (Test-RefreshKept) -and -not (Read-LioBackupFile $script:BackupFile).Entries.ContainsKey('game-dvr')) 'K2 repeated Undo and Undo All: still needs you, entry kept; the other items were really undone'
# K3: an entry inside an old-format (legacy) backup -> same guidance, data preserved
Reset-Lab
[IO.File]::WriteAllText($script:BackupFile, ([ordered]@{ 'refresh-rate' = $refreshEntry } | ConvertTo-Json -Depth 8)); $hLegacy = Get-Hash $script:BackupFile
Read-LioBackup; $script:DispSets = 0
Check ($script:BackupState -eq 'Ok' -and $script:BackupLegacy -and $script:Backup.ContainsKey('refresh-rate')) 'K3 old-format backup with a refresh entry is read'
$t = Get-Tweak 'refresh-rate'; [void](Invoke-LioUndo @($t) $null)
Check ($t.Result -eq 'Manual' -and $script:DispSets -eq 0 -and (Test-RefreshKept) -and (Get-Hash "$($script:BackupFile).bak") -eq $hLegacy) "K3 legacy entry: guidance only, entry kept, the original legacy file kept as .bak ($($t.Result))"
# K4: the user confirms -> only that entry is removed (through the guarded save)
New-RefreshLab
$r = Invoke-Confirm 'refresh-rate'
$ent = (Read-LioBackupFile $script:BackupFile).Entries
Check ($r.Ok -and -not $ent.ContainsKey('refresh-rate') -and $ent.ContainsKey('game-dvr') -and $ent.ContainsKey('mouse-accel') -and $script:DispSets -eq 0) "K4 confirm: only the refresh entry is cleared, everything else kept, no display change ($($r.Detail))"
# K5: confirming when the backup cannot be saved -> the entry is kept (memory and file) and the problem reported
New-RefreshLab; [IO.File]::WriteAllBytes($bak, [byte[]](0, 159, 146, 150, 255)); $hMain = Get-Hash $script:BackupFile
$script:k5 = $null; & { function Save-LioBackupSupportCopy { return $null }; $script:k5 = Invoke-Confirm 'refresh-rate' }
Check (-not $script:k5.Ok -and $script:k5.Detail -match '(?i)could not' -and $script:k5.Detail -notmatch '^ERROR' -and (Get-Hash $script:BackupFile) -eq $hMain -and $script:Backup.ContainsKey('refresh-rate')) "K5 save fails: entry kept on disk and in memory, reported ($($script:k5.Detail))"
# K6: confirming while the backup is unreadable -> refused, files untouched
New-RefreshLab; Break-Backup 'truncate'; Read-LioBackup; $hMain = Get-Hash $script:BackupFile; $hBak = Get-Hash $bak
$r = Invoke-Confirm 'refresh-rate'
Check (-not $r.Ok -and $r.Detail -match '(?i)backup' -and $r.Detail -notmatch '^ERROR' -and (Get-Hash $script:BackupFile) -eq $hMain -and (Get-Hash $bak) -eq $hBak) "K6 unreadable backup: refused, both files byte-identical ($($r.Detail))"
# K7: confirm is only for guidance-only items - a normal item's entry is never cleared this way
New-RefreshLab
$r = Invoke-Confirm 'game-dvr'
Check (-not $r.Ok -and $r.Detail -notmatch '^ERROR' -and (Read-LioBackupFile $script:BackupFile).Entries.ContainsKey('game-dvr')) "K7 confirm for a normal item: refused, its entry kept ($($r.Detail))"
# K8: an entry that fails validation is never shown as steps and never cleared by confirm
New-RefreshLab; $script:Backup['refresh-rate'] = @{ Type = 'refresh'; Displays = @(@{ Device = 'C:\Windows\x'; Hz = 60 }) }; Save-LioBackup
$t = Get-Tweak 'refresh-rate'; [void](Invoke-LioUndo @($t) $null); $r = Invoke-Confirm 'refresh-rate'
Check ($t.Result -eq 'Failed' -and -not $r.Ok -and $r.Detail -notmatch '^ERROR' -and (Read-LioBackupFile $script:BackupFile).Entries.ContainsKey('refresh-rate') -and $script:DispSets -eq 0) "K8 invalid entry: Undo refuses, confirm refuses, entry kept ($($t.Result); $($r.Detail))"
# K9: Optimize never writes a refresh entry, even when the item is selected
Reset-Lab; Read-LioBackup; $script:DISP[0].CurrentHz = 60; $script:DispSets = 0
$t = Get-Tweak 'refresh-rate'; [void](Invoke-LioApply @($t) $null)
Check ($t.Result -eq 'Skipped' -and $script:DispSets -eq 0 -and $script:DISP[0].CurrentHz -eq 60 -and -not $script:Backup.ContainsKey('refresh-rate')) "K9 Optimize with the item selected: skipped, no display change, nothing recorded ($($t.Result))"
# K10: killed in the middle of the confirm save -> backup readable, entry still there (old file), never half
New-RefreshLab
$c = Invoke-LioChild "`$r = Confirm-LioManualUndo 'refresh-rate'; 'CONFIRM=' + `$r.Ok; 'CHILD-END'" 'save-readback'
Check ($c.Killed -and (Read-LioBackupFile $script:BackupFile).State -eq 'Ok' -and (Test-RefreshKept)) "K10 killed while saving the confirm: backup readable, entry still there ($((Read-LioBackupFile $script:BackupFile).State))"

if ($RegressionOnly) {
    Write-Host ''; Write-Host "PASSED $script:passes  FAILED $script:fails"
    Remove-Item $root -Recurse -Force; if ($script:fails) { exit 1 }; exit 0
}

# =====================================================================
Section 'B1. Every kind of unreadable backup stops everything and keeps the file'
# =====================================================================
foreach ($how in 'truncate', 'empty', 'binary', 'array', 'oversize', 'badhash', 'unknownformat', 'badentry', 'directory') {
    New-GoodBackup
    switch ($how) {
        'oversize'      { [IO.File]::WriteAllText($script:BackupFile, ('{"pad":"' + ('x' * 1100000) + '"}')) }
        'badhash'       { $j = Get-Content -LiteralPath $script:BackupFile -Raw | ConvertFrom-Json; $j.entries = $j.entries -replace '"Value":1', '"Value":0'; [IO.File]::WriteAllText($script:BackupFile, ($j | ConvertTo-Json -Compress)) }
        'unknownformat' { $j = Get-Content -LiteralPath $script:BackupFile -Raw | ConvertFrom-Json; $j._format = 99; [IO.File]::WriteAllText($script:BackupFile, ($j | ConvertTo-Json -Compress)) }
        'badentry'      { $e = '{"game-dvr":"not an object"}'; [IO.File]::WriteAllText($script:BackupFile, ('{"_format":2,"sha256":"' + (Get-LioTextHash $e) + '","entries":' + (ConvertTo-Json $e) + '}')) }
        'directory'     { Remove-Item -LiteralPath $script:BackupFile -Force; New-Item -ItemType Directory $script:BackupFile | Out-Null; Set-Content (Join-Path $script:BackupFile 'inside.txt') 'x' }
        default         { Break-Backup $how }
    }
    $isDir = Test-Path -LiteralPath $script:BackupFile -PathType Container
    $h0 = if ($isDir) { 'dir' } else { Get-Hash $script:BackupFile }
    Read-LioBackup
    $script:RegWrites = 0
    $sa = Invoke-LioApply @(Get-Tweak 'game-dvr') $null
    $su = Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null
    $saveThrew = $false; try { Save-LioBackup } catch { $saveThrew = $true }
    $h1 = if ($isDir) { if (Test-Path -LiteralPath $script:BackupFile -PathType Container) { 'dir' } else { 'gone' } } else { Get-Hash $script:BackupFile }
    $q = @(Get-ChildItem -LiteralPath $script:LioRoot -Filter "backup-$($script:Ctx.Sid).unreadable-*.json" -File)
    $qOk = $isDir -or ($q.Count -eq 1 -and (Get-Hash $q[0].FullName) -eq $h0)
    Check ($script:BackupState -eq 'Unreadable' -and $script:BackupProblem) "B1 [$how] detected as unreadable ($script:BackupProblem)"
    Check ($sa.Blocked -and $su.Blocked -and $saveThrew -and $script:RegWrites -eq 0) "B1 [$how] Apply, Undo and Save all refused; no setting changed"
    Check ($h1 -eq $h0) "B1 [$how] backup left exactly as it was"
    Check $qOk "B1 [$how] an identical copy is kept for support ($($q.Count) copy)"
    if ($isDir) { Remove-Item -LiteralPath $script:BackupFile -Recurse -Force }
}

# B1b: opening the app again does not pile up copies
New-GoodBackup; Break-Backup 'truncate'; Read-LioBackup; Read-LioBackup; Read-LioBackup
Check (@(Get-ChildItem -LiteralPath $script:LioRoot -Filter "backup-$($script:Ctx.Sid).unreadable-*.json").Count -eq 1) 'B1b reopening the app keeps one support copy, not one per launch'

# B1c: a backup another program holds open (locked)
New-GoodBackup; $h0 = Get-Hash $script:BackupFile
$lock = [IO.File]::Open($script:BackupFile, 'Open', 'ReadWrite', 'None')
try {
    Read-LioBackup
    $lockedSeen = $script:BackupState -eq 'Unreadable'
    $sa = Invoke-LioApply @(Get-Tweak 'game-dvr') $null
} finally { $lock.Dispose() }
if ($lockedSeen) { Check ($sa.Blocked -and (Get-Hash $script:BackupFile) -eq $h0) 'B1c locked backup: blocked, file unchanged' }
else { Write-Host '  SKIP  B1c this operating system does not enforce file locks between handles in one process (checked on Windows by test-windows.ps1)' }

# =====================================================================
Section 'B2. Saving is atomic: a failed save never damages the existing backup'
# =====================================================================
# Each failure is real, caused from outside the engine (the engine has no test-only switches):
#  write    - a folder sits where the temporary file must be written, so writing it fails
#  readback - the read-back check of the temporary file reports it unreadable (replaced only inside this test)
#  replace  - a folder holds the .bak name, so File.Replace cannot keep the previous version. The .bak check
#             (which would refuse first, see part D) is told the .bak is fine, so the real File.Replace runs.
$realReadBackupFile = ${function:Read-LioBackupFile}
foreach ($stage in 'write', 'readback', 'replace') {
    New-GoodBackup; $h0 = Get-Hash $script:BackupFile
    $tmpPath = "$($script:BackupFile).tmp"; $bakPath = "$($script:BackupFile).bak"
    $script:Backup['extra'] = @{ Type = 'reg'; Values = @() }
    $threw = $false
    switch ($stage) {
        'write'    { New-Item -ItemType Directory $tmpPath | Out-Null; try { Save-LioBackup } catch { $threw = $true } }
        'readback' {
            try {
                & {
                    function Read-LioBackupFile($Path, [switch]$StructureOnly) {
                        if ([string]$Path -like '*.tmp') { return @{ State = 'Unreadable'; Entries = @{}; Problem = 'test: read-back reported unreadable'; Legacy = $false } }
                        & $realReadBackupFile $Path -StructureOnly:$StructureOnly
                    }
                    Save-LioBackup
                }
            } catch { $threw = $true }
        }
        'replace'  {
            New-Item -ItemType Directory $bakPath | Out-Null; Set-Content (Join-Path $bakPath 'keep.txt') 'x'
            try {
                & {
                    function Read-LioBackupFile($Path, [switch]$StructureOnly) {
                        if ([string]$Path -like '*.bak') { return @{ State = 'Ok'; Entries = @{}; Problem = $null; Legacy = $false } }
                        & $realReadBackupFile $Path -StructureOnly:$StructureOnly
                    }
                    Save-LioBackup
                }
            } catch { $threw = $true; $replaceError = $_.Exception.Message }
        }
    }
    $obstacleOk = if ($stage -eq 'replace') { Test-Path -LiteralPath (Join-Path $bakPath 'keep.txt') } else { $true }
    Check ($threw -and (Get-Hash $script:BackupFile) -eq $h0 -and -not (Test-Path -LiteralPath $tmpPath) -and $obstacleOk) "B2 real failure at '$stage': save reported as failed, backup unchanged, temp file removed, nothing else touched"
    if ($stage -eq 'replace') { Check ($replaceError -notmatch 'previous version') "B2 the replace failure came from File.Replace itself, not the .bak check ($replaceError)" }
    if (Test-Path -LiteralPath $bakPath -PathType Container) { Remove-Item -LiteralPath $bakPath -Recurse -Force }
}
Check ($engineText -notmatch 'LioSaveFault' -and $engineText -notmatch '(?i)tests only') 'B2 the engine has no test-only switches'
New-GoodBackup; $h0 = Get-Hash $script:BackupFile
$script:Backup['extra'] = @{ Type = 'reg'; Values = @() }; Save-LioBackup
Check ((Get-Hash "$($script:BackupFile).bak") -eq $h0) 'B2 a good save keeps the previous version as .bak'

# =====================================================================
Section 'B3. Normal use still works'
# =====================================================================
Reset-Lab; Read-LioBackup
Check ($script:BackupState -eq 'Missing') 'B3 first run: no backup yet'
[void](Invoke-LioApply @((Get-Tweak 'game-dvr'), (Get-Tweak 'game-mode'), (Get-Tweak 'mouse-accel')) $null)
Read-LioBackup
Check ($script:BackupState -eq 'Ok' -and $script:Backup.ContainsKey('game-dvr') -and $script:Backup.ContainsKey('game-mode') -and $script:Backup.ContainsKey('mouse-accel')) 'B3 three changes saved and read back (format 2, checksum OK)'
[void](Invoke-LioUndo @(Get-Tweak 'game-mode') $null); Read-LioBackup
Check (-not $script:Backup.ContainsKey('game-mode') -and $script:Backup.ContainsKey('game-dvr')) 'B3 undo one: only that entry removed'
[void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null); Read-LioBackup
Check ((Get-LioReg (Get-LioUserPath 'System\GameConfigStore') 'GameDVR_Enabled').Value -eq 1) 'B3 undo all: original Windows value back'
Check ($script:BackupState -eq 'Ok' -and $script:Backup.Count -eq 0) 'B3 after a full undo the file stays, as a valid empty backup (never deleted)'
Check (Test-Path -LiteralPath "$($script:BackupFile).bak") 'B3 previous version kept as .bak after a full undo'

# =====================================================================
Section 'B4. Fortnite original copy'
# =====================================================================
Reset-Lab
Set-Content -LiteralPath $copyPath -Value 'ORIGINAL' -NoNewline; $hc = Get-Hash $copyPath
Read-LioBackup
$r = & $script:FortniteSettingsTweak.Apply
$e = Get-LioBackupEntry 'fortnite-settings'
Check ((Get-Hash $copyPath) -eq $hc) 'B4 the old copy is untouched'
Check ($r.Ok -and $e -and $e.Copy -ne $copyPath -and (Test-Path -LiteralPath $e.Copy) -and ((Get-Content -LiteralPath $e.Copy -Raw) -eq $origIni)) "B4 a new, separate copy holds the current file ($([IO.Path]::GetFileName([string]$e.Copy)))"
Check (-not (Test-LioSafeUndo (Get-Tweak 'fortnite-settings') $e)) 'B4 the new copy name passes the Undo safety check'
$ru = & $script:FortniteSettingsTweak.Undo $e
Check ($ru.Ok -and (Get-Content -LiteralPath $cfg -Raw) -eq $origIni) 'B4 Undo restores the Fortnite file from the new copy'

# =====================================================================
Section 'B5. Cleanup never touches backups'
# =====================================================================
New-GoodBackup
$script:Backup['extra'] = @{ Type = 'reg'; Values = @() }; Save-LioBackup   # creates .bak
Set-Content -LiteralPath (Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).unreadable-20260101-000000.json") 'x'
Set-Content -LiteralPath (Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json.tmp") 'x'
Set-Content -LiteralPath (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-999-1002.backup.ini') 'orphan'
$names = @(Get-LioCleanupFiles | ForEach-Object { $_.File.Name })
Check (-not ($names | Where-Object { $_ -like 'backup-*' })) "B5 no backup, .bak, .tmp or support copy is ever offered for cleanup ($($names -join ', '))"
Check (-not ($names | Where-Object { $_ -like 'Fortnite-GameUserSettings-*' })) 'B5 Fortnite original copies are never offered for cleanup, even ones no backup mentions'
$t = Get-Tweak 'temp-clean'; [void](& $t.Custom.Apply)
Check ((Test-Path -LiteralPath (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-999-1002.backup.ini')) -and (Test-Path -LiteralPath "$($script:BackupFile).bak")) 'B5 running cleanup leaves every backup and Fortnite copy in place'
Get-ChildItem -LiteralPath (Join-Path $script:LioRoot 'logs') -File -ErrorAction SilentlyContinue | Remove-Item -Force
$tcState = Get-Tweak 'temp-clean'
Check ($tcState.State -eq 'Optimal' -and $tcState.Detail -match 'never deletes a backup' -and $tcState.Detail -notmatch 'backup files') "B5 the 'nothing to clean' message no longer claims cleanup removes backup files ($($tcState.Detail))"
$cleanupTexts = @([regex]::Matches($engineText, "Detail = [^\r\n]*(?:Nothing to clean|old Void Gaming Tweaks file)[^\r\n]*") | ForEach-Object Value) + @($script:LioExplain['temp-clean'].What)
Check ($cleanupTexts.Count -ge 3 -and -not ($cleanupTexts | Where-Object { $_ -match '(?i)(removes|deletes)[^.]*backup (files|copies)' })) "B5 no cleanup text says it removes backup files ($($cleanupTexts.Count) texts checked)"

# =====================================================================
Section 'B6. No recovery is offered or done: a readable .bak is left alone and changes stay blocked'
# =====================================================================
Reset-Lab; Read-LioBackup
[void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null)            # save 1
[void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)         # save 2 -> .bak = save 1 (has an entry)
Break-Backup 'truncate'; $hBroken = Get-Hash $script:BackupFile; $hBak = Get-Hash "$($script:BackupFile).bak"
Read-LioBackup; Read-LioBackup
Check ($script:BackupState -eq 'Unreadable' -and -not (Get-Command Get-LioBackupRecovery -ErrorAction SilentlyContinue) -and -not (Get-Command Restore-LioBackupFromPrevious -ErrorAction SilentlyContinue)) 'B6 a readable .bak does not unblock anything, and no recovery command exists'
Check ((Get-Hash $script:BackupFile) -eq $hBroken -and (Get-Hash "$($script:BackupFile).bak") -eq $hBak) 'B6 the unreadable backup and the .bak are both left byte for byte'

# =====================================================================
Section 'B7. Backups from the current shipped version (no format marker)'
# =====================================================================
Reset-Lab
$old = [ordered]@{ 'game-dvr' = @{ Type = 'reg'; Values = @(@{ Scope = 'User'; Sub = 'System\GameConfigStore'; Name = 'GameDVR_Enabled'; Existed = $true; Kind = 'DWord'; Value = 1 }) } }
[IO.File]::WriteAllText($script:BackupFile, ($old | ConvertTo-Json -Depth 8)); $hOld = Get-Hash $script:BackupFile
Read-LioBackup
Check ($script:BackupState -eq 'Ok' -and $script:BackupLegacy -and $script:Backup.ContainsKey('game-dvr')) 'B7 a valid old-format backup is read'
[void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)
Check ((Get-Content -LiteralPath $script:BackupFile -Raw) -match '"_format":2' -and (Get-Hash "$($script:BackupFile).bak") -eq $hOld) 'B7 first save upgrades it to format 2 and keeps the old file as .bak'
Reset-Lab
$bad = [ordered]@{ 'fortnite-settings' = @{ Type = 'file'; File = 'C:\Windows\win.ini'; Copy = 'C:\Windows\Temp\x.ini' } }
[IO.File]::WriteAllText($script:BackupFile, ($bad | ConvertTo-Json -Depth 8)); $h0 = Get-Hash $script:BackupFile
Read-LioBackup
Check ($script:BackupState -eq 'Unreadable' -and (Get-Hash $script:BackupFile) -eq $h0) "B7 an old-format backup that fails the Undo safety check is blocked, file kept ($script:BackupProblem)"
Reset-Lab
[IO.File]::WriteAllText($script:BackupFile, '{"some-future-tweak":{"Type":"reg","Values":[]}}')
Read-LioBackup
Check ($script:BackupState -eq 'Unreadable') 'B7 an old-format backup with an unknown change is blocked'

# =====================================================================
Section 'B8. The support report says what is wrong with the backup'
# =====================================================================
Reset-Lab; Read-LioBackup; [void](Invoke-LioApply @(Get-Tweak 'game-dvr') $null); [void](Invoke-LioApply @(Get-Tweak 'mouse-accel') $null)
Break-Backup 'truncate'; Read-LioBackup
$rd = Join-Path $root 'report'; New-Item -ItemType Directory $rd -Force | Out-Null
$lg = Join-Path $script:LioRoot 'logs'; New-Item -ItemType Directory $lg -Force | Out-Null
$rep = New-LioSupportReport $lg @('input') $rd
$rt = Get-Content -LiteralPath $rep -Raw
Check ($rt -match 'State: Unreadable' -and $rt -match 'Problem: ' -and $rt -match 'Support copy: backup-') 'B8 report lists the backup state, problem and support copy'
Check ($rt -notmatch 'previous version available') 'B8 report offers no recovery'
Check ($rt -match 'Support copies kept: backup-') 'B8 report lists every support copy kept'
Check ($rt -notmatch 'S-1-5-21-111-1001') 'B8 report still has no account ID'

Write-Host ''
Write-Host "PASSED $script:passes  FAILED $script:fails"
Remove-Item $root -Recurse -Force
if ($script:fails) { exit 1 }
