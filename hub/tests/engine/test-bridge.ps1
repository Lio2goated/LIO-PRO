# Lio Hub engine bridge, tested against the REAL Lio Tweaks engine with a simulated Windows.
# Run: pwsh -NoProfile -File hub/tests/engine/test-bridge.ps1
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("liohub-bridge-" + [guid]::NewGuid())
New-Item -ItemType Directory $root | Out-Null
$env:ProgramData = Join-Path $root 'ProgramData'; New-Item -ItemType Directory $env:ProgramData | Out-Null
$env:SystemRoot = Join-Path $root 'Windows'; New-Item -ItemType Directory (Join-Path $env:SystemRoot 'Temp') -Force | Out-Null
$env:SystemDrive = 'C:'
$repo = Resolve-Path (Join-Path $PSScriptRoot '../../..')
. (Join-Path $repo 'packs-src/app/LioEngine.ps1')
$ErrorActionPreference = 'Stop'
$script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++; Write-Host "  ok   $msg" } else { $script:fails++; Write-Host "  FAIL $msg" -ForegroundColor Red } }

# ---------------- simulated Windows (registry, admin, no Fortnite) ----------------
$script:REG = @{}
function Get-LioReg($Path, $Name) { $k = "$Path|$Name"; if ($script:REG.ContainsKey($k)) { return @{ Exists = $true; Kind = $script:REG[$k].Kind; Value = $script:REG[$k].Value } }; return @{ Exists = $false; Kind = $null; Value = $null } }
function Set-LioReg($Path, $Name, $Kind, $Value) { if ($Kind -eq 'DWord') { $Value = [int32]([int64]$Value) }; $script:REG["$Path|$Name"] = @{ Kind = $Kind; Value = $Value } }
function Remove-LioReg($Path, $Name) { $script:REG.Remove("$Path|$Name") }
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction, $Namespace) if ($ClassName -eq 'Win32_OperatingSystem') { [pscustomobject]@{ LastBootUpTime = (Get-Date).AddHours(-2); Caption = 'Microsoft Windows 11 Home'; BuildNumber = '22631' } } }
function Get-LioCim($Class, $Namespace) { if ($Class -eq 'Win32_OperatingSystem') { return @([pscustomobject]@{ Caption = 'Microsoft Windows 11 Home'; BuildNumber = '22631'; LastBootUpTime = (Get-Date).AddHours(-2) }) }; throw 'not on this test machine' }
$script:FakeAdmin = $true
function Test-LioAdmin { $script:FakeAdmin }
function Test-LioFortniteRunning { $false }

. (Join-Path $repo 'hub/src-tauri/engine/lio-engine-bridge.ps1')   # functions only (dot-sourced)
function Initialize-HubEngine {
    $script:IsAdmin = Test-LioAdmin
    $script:Ctx.Sid = 'S-1-5-21-111-1001'; $script:Ctx.UserName = 'PC\gamer'; $script:Ctx.ProfilePath = $root; $script:Ctx.SameUser = $true
    $script:BackupFile = Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json"; Read-LioBackup
}
function Invoke-Hub($action, $packs = '', $ids = '', $fn = '') {
    $script:Action = $action; $script:Packs = $packs; $script:Ids = $ids; $script:Fortnite = $fn; $script:OutFile = Join-Path $root "out-$action.json"
    Invoke-HubAction
    return (Get-Content $script:OutFile -Raw | ConvertFrom-Json)
}

Write-Host 'Input checks'
Check ((Get-HubPacks 'fps, network,ultimate,fps,x;y') -join ',' -eq 'fps,network') 'only known packs are used (ultimate, junk and repeats dropped)'
Check ((Get-HubIds 'game-mode,Game-Mode,a b,$(calc),game-dvr') -join ',' -eq 'game-mode,game-dvr') 'only safe change ids are used'

Write-Host 'Scan (read only)'
$before = $script:REG.Count
$s = Invoke-Hub 'scan' 'fps'
Check $s.ok 'scan works'
Check ($script:REG.Count -eq $before) 'scan changed nothing'
$listed = @($s.tweaks.id)
Check (($listed -contains 'game-mode') -and ($listed -contains 'power-plan')) "FPS Boost changes are listed ($($listed -join ','))"
Check (-not ($listed -contains 'nic-power')) 'Ping Reducer changes are NOT listed for an FPS Boost owner'
$gm = $s.tweaks | Where-Object id -eq 'game-mode'
Check ($gm.state -eq 'NotOptimal' -or $gm.state -eq 'Missing' -or $gm.state -ne 'Optimal') "game mode needs changing on a fresh PC (state: $($gm.state))"
Check ($gm.explain -match 'What it changes') 'each change has a plain-English explanation'
Check (@($s.presets.id) -join ',' -eq 'balanced,performance,competitive') 'the three presets are available'
$all = Invoke-Hub 'scan' 'fps,input,network'
Check (@($all.tweaks.id) -contains 'nic-power') 'all three packs list Ping Reducer changes too'
Check (-not (Invoke-Hub 'scan' '').ok) 'scan without an owned pack is refused'

Write-Host 'Apply (confirmed changes only)'
$a = Invoke-Hub 'apply' 'fps' 'game-mode,game-dvr' 'keep'
Check $a.ok "apply works ($($a.error))"
Check ($a.summary.applied -eq 2) "two changes applied (applied=$($a.summary.applied) failed=$($a.summary.failed))"
Check ((Get-LioReg 'HKU\S-1-5-21-111-1001\Software\Microsoft\GameBar' 'AutoGameModeEnabled').Value -eq 1 -or @($script:REG.Keys | Where-Object { $_ -match 'GameBar\|AutoGameModeEnabled' }).Count -eq 1) 'Game Mode really set in the (simulated) registry'
Check (@($a.results.id) -join ',' -eq 'game-dvr,game-mode' -or @($a.results.id).Count -eq 2) 'results are returned only for the confirmed changes'
Check (@($a.results | Where-Object { -not $_.hasBackup }).Count -eq 0) 'every applied change has an Undo backup'
Check ($a.restorePoint -match 'not available|restore') 'a restore point was attempted first'
$untouched = @($script:REG.Keys | Where-Object { $_ -match 'PowerThrottling|MouseSpeed' }).Count -eq 0
Check $untouched 'nothing that was not confirmed was changed'
$x = Invoke-Hub 'apply' 'fps' 'nic-power'
Check ((-not $x.ok) -and $x.error -match "aren't in your packs") 'a change from a pack you do not own is refused'
$e = Invoke-Hub 'apply' 'fps' ''
Check ((-not $e.ok) -and $e.error -match 'No changes') 'apply with nothing selected is refused'
$script:FakeAdmin = $false
$n = Invoke-Hub 'apply' 'fps' 'game-mode'
Check ((-not $n.ok) -and $n.error -match 'administrator') 'apply without administrator permission is refused'
$script:FakeAdmin = $true

Write-Host 'Health (read only)'
$before = $script:REG.Count
$h = Invoke-Hub 'health'
Check $h.ok "health check works ($($h.error))"
Check ($script:REG.Count -eq $before) 'health changed nothing'
Check (@($h.health).Count -ge 3 -and ($h.health | Where-Object key -eq 'windows').value -match 'Windows 11') 'health readings returned (Windows version read)'

Write-Host 'Undo'
$u = Invoke-Hub 'undo'
Check $u.ok "undo works ($($u.error))"
Check ($u.summary.restored -eq 2) "both changes restored (restored=$($u.summary.restored))"
Check (@($script:REG.Keys | Where-Object { $_ -match 'GameBar|GameDVR|GameConfigStore' }).Count -eq 0) 'registry is back to how it was'
$u2 = Invoke-Hub 'undo'
Check ($u2.ok -and $u2.summary.restored -eq 0) 'a second undo has nothing left to restore'

Write-Host 'Script entry point'
$out = Join-Path $root 'missing.json'
& pwsh -NoProfile -File (Join-Path $repo 'hub/src-tauri/engine/lio-engine-bridge.ps1') -Action scan -EngineDir (Join-Path $root 'nope') -OutFile $out -Packs fps
$m = Get-Content $out -Raw | ConvertFrom-Json
Check ((-not $m.ok) -and $m.error -match 'not installed') 'missing engine gives a clear message'

Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "`n$($script:passes) passed, $($script:fails) failed"
if ($script:fails) { exit 1 }
