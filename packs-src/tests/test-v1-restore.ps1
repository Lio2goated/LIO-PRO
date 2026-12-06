<#
  Tests for the version 1 Undo script (Extras/LioTweaks-v1.ps1) on a simulated Windows PC.
    pwsh -NoProfile -File test-v1-restore.ps1                      # tests packs-src/scripts/LioTweaks-v1.ps1
    pwsh -NoProfile -File test-v1-restore.ps1 -Script <old>.ps1    # same tests against another copy (e.g. d8cd118)
  G  Every genuine old customer backup restores completely (fixtures/v1/genuine, plus any real-Windows captures
     placed in fixtures/v1/windows). Each is also run in Validate mode, which must change nothing.
  X  Tampered, malformed, oversized, linked or planted backups change nothing and are kept.
  P  Partial failures keep the backup so Undo can be run again.
  Every case also checks that nothing outside the 16 settings v1 ever changed was written.
  Each run is a separate PowerShell process. The script is copied with Test-Admin (and, if present,
  Get-V1FileOwnerSid) replaced, because those ask real Windows; everything else runs unchanged.
  LINUX/macOS ONLY. The v1 script finds its backup folder with [Environment]::GetFolderPath('LocalApplicationData').
  Outside Windows the test redirects that to a temporary folder; ON WINDOWS NOTHING CAN REDIRECT IT, so the runs below
  would read - and after a "successful" Undo delete - the real %LOCALAPPDATA%\LioTweaks backups of whoever runs it.
  The script therefore refuses to run on Windows before it touches any file. (-AssumeWindows exists only so
  test-harness-safety.ps1 can prove that refusal on any OS.)
#>
param([string]$Script = (Join-Path $PSScriptRoot '../scripts/LioTweaks-v1.ps1'), [switch]$AssumeWindows)
# Refusal first: no file, folder, process or environment access happens above this line
if ($AssumeWindows -or [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    [Console]::Error.WriteLine('REFUSED: test-v1-restore.ps1 must not run on Windows - it would use the real %LOCALAPPDATA%\LioTweaks backups. Nothing was read, changed or deleted.')
    exit 3
}
$ErrorActionPreference = 'Stop'
$Script = (Resolve-Path $Script).Path
$Pwsh = (Get-Process -Id $PID).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("liov1-" + [guid]::NewGuid()); New-Item -ItemType Directory $root | Out-Null
$fx = Join-Path $PSScriptRoot 'fixtures/v1'
$results = New-Object System.Collections.Generic.List[string]; $script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++; $results.Add("PASS  $msg") } else { $script:fails++; $results.Add("FAIL  $msg"); Write-Host "FAIL: $msg" -ForegroundColor Red } }
function Section($t) { $results.Add(''); $results.Add("== $t"); Write-Host "== $t" }

# The 16 settings version 1 ever changed (identical in every released v1: a5c0d08, a3d0c98, f616718)
$Allowed = @{
    fps     = @('HKCU:\Software\Microsoft\GameBar|AutoGameModeEnabled', 'HKCU:\Software\Microsoft\GameBar|AllowAutoGameMode', 'HKCU:\System\GameConfigStore|GameDVR_Enabled',
                'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR|AppCaptureEnabled', 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers|HwSchMode',
                'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize|EnableTransparency')
    input   = @('HKCU:\Control Panel\Mouse|MouseSpeed', 'HKCU:\Control Panel\Mouse|MouseThreshold1', 'HKCU:\Control Panel\Mouse|MouseThreshold2', 'HKCU:\Control Panel\Keyboard|KeyboardDelay',
                'HKCU:\Control Panel\Keyboard|KeyboardSpeed', 'HKCU:\Control Panel\Accessibility\StickyKeys|Flags', 'HKCU:\Control Panel\Accessibility\Keyboard Response|Flags',
                'HKCU:\Control Panel\Accessibility\ToggleKeys|Flags')
    network = @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile|NetworkThrottlingIndex', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization|DODownloadMode')
}
$AllAllowed = @($Allowed.Values | ForEach-Object { $_ })
Check ($AllAllowed.Count -eq 16) 'the allowlist has the 16 settings v1 changed'
# No drift: the allowlist (paths, names and value types) must equal the Set-Reg calls in the original apply code
$origSrc = (git -C $PSScriptRoot show d8cd118:packs-src/scripts/LioTweaks-v1.ps1) -join "`n"
$calls = @([regex]::Matches($origSrc, "Set-Reg \`$B '([^']+)' '([^']+)' '([^']+)'") | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)|$($_.Groups[3].Value)" })
$probe = Join-Path $root 'probe.ps1'
Set-Content -LiteralPath $probe -Value (". '$Script'; foreach (`$p in 'fps','input','network') { foreach (`$k in `$Allowed[`$p]) { `"`$p|`$k|`$(`$AllowedType[`$p])`" } }")
$mine = @(& $Pwsh -NoProfile -File $probe | ForEach-Object { $x = $_ -split '\|', 2; $x[1] })
Check ($calls.Count -eq 16 -and $mine.Count -eq 16 -and (@(Compare-Object ($calls | Sort-Object) ($mine | Sort-Object)).Count -eq 0)) "no drift: the script's allowlist equals the 16 Set-Reg calls (path, name, type) in the original v1 apply code ($($calls.Count) calls, $($mine.Count) allowed)"
$listed = @(foreach ($p in $Allowed.Keys) { $Allowed[$p] }) | Sort-Object
Check (@(Compare-Object $listed (@($calls | ForEach-Object { ($_ -split '\|')[0..1] -join '|' }) | Sort-Object)).Count -eq 0) "no drift: this test's own list equals the original apply code too"

# Test copy: only the two functions that ask real Windows are replaced
$src = Get-Content -LiteralPath $Script -Raw
$patched = [regex]::Replace($src, '(?s)function Test-Admin \{.*?\n\}', 'function Test-Admin { $true }')
$patched = [regex]::Replace($patched, '(?s)function Get-V1FileOwnerSid\b.*?\n\}', 'function Get-V1FileOwnerSid($Path) { if ($global:FakeOwner -and $global:FakeOwner.ContainsKey($Path)) { return $global:FakeOwner[$Path] }; return $global:FakeMe }')
$patched = [regex]::Replace($patched, '(?s)function Get-V1DesktopSid \{.*?\n\}', 'function Get-V1DesktopSid { return $global:FakeDesktop }')
$patched = [regex]::Replace($patched, 'function Get-V1CurrentSid \{[^\n]*\}', 'function Get-V1CurrentSid { return ''S-1-5-21-77-1001'' }')
Check ($patched -match 'function Test-Admin \{ \$true \}') 'test copy made (Test-Admin replaced)'
$TestScript = Join-Path $root 'LioTweaks-v1.test.ps1'; Set-Content -LiteralPath $TestScript -Value $patched

$wrapper = @'
param($StateFile, $ResultFile, $ScriptPath, $Pack, $Mode)
$ErrorActionPreference = 'Stop'
$S = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json -AsHashtable
$global:FakeReg = @{}; foreach ($k in $S.reg.Keys) { $global:FakeReg[$k] = $S.reg[$k] }
$global:FakeKeys = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
foreach ($k in $global:FakeReg.Keys) { [void]$global:FakeKeys.Add($k.Split('|')[0]) }
$global:FakePlans = [ordered]@{}; foreach ($p in $S.plans) { $global:FakePlans[$p.guid] = $p.name }
$global:FakeActive = $S.active; $global:FakeUsb = @{}; foreach ($k in $S.usb.Keys) { $global:FakeUsb[$k] = @($S.usb[$k]) }
$global:FakeAdapters = @($S.adapters); $global:FailPaths = @($S.failPaths); $global:FakeMe = 'S-1-5-32-544'; $global:FakeOwner = $S.owners; $global:FakeDesktop = $S.desktop
$global:Log = New-Object System.Collections.Generic.List[string]
$env:OS = 'Windows_NT'; $env:LOCALAPPDATA = $S.envLocal; $env:XDG_DATA_HOME = $S.realLocal
function Test-Path { param([Parameter(Position = 0)]$Path, $LiteralPath, $PathType) $p = if ($LiteralPath) { $LiteralPath } else { $Path }
    if ("$p" -like 'HK*:*' -or "$p" -like 'HKEY_*') { return $global:FakeKeys.Contains($p) }
    if ($PathType) { Microsoft.PowerShell.Management\Test-Path -LiteralPath $p -PathType $PathType } else { Microsoft.PowerShell.Management\Test-Path -LiteralPath $p } }
function New-Item { param([Parameter(Position = 0)]$Path, $ItemType, [switch]$Force)
    if ("$Path" -like 'HK*:*' -or "$Path" -like 'HKEY_*') { [void]$global:FakeKeys.Add($Path); $global:Log.Add("KEY $Path"); return }   # registry-looking paths never reach the disk
    if ($ItemType) { Microsoft.PowerShell.Management\New-Item -Path $Path -ItemType $ItemType -Force:$Force } else { Microsoft.PowerShell.Management\New-Item -Path $Path -Force:$Force } }
function New-ItemProperty { param($Path, $Name, $PropertyType, $Value, [switch]$Force)
    if ($global:FailPaths -contains "$Path|$Name") { throw "simulated failure writing $Path\$Name" }
    $global:FakeReg["$Path|$Name"] = @{ Kind = "$PropertyType"; Value = $Value }; $global:Log.Add("SET $Path|$Name $PropertyType $Value") }
function Set-ItemProperty { param($Path, $Name, $Value, $Type) $global:FakeReg["$Path|$Name"] = @{ Kind = "$Type"; Value = $Value }; $global:Log.Add("SET $Path|$Name $Type $Value") }
function Remove-ItemProperty { param($Path, $Name, $ErrorAction) if ($global:FailPaths -contains "$Path|$Name") { throw "simulated failure removing $Path\$Name" }; [void]$global:FakeReg.Remove("$Path|$Name"); $global:Log.Add("DEL $Path|$Name") }
function Get-ItemProperty { param($Path, $Name, $ErrorAction) $o = [ordered]@{}; foreach ($k in $global:FakeReg.Keys) { $pp, $n = $k.Split('|'); if ($pp -eq $Path) { $o[$n] = $global:FakeReg[$k].Value } }; [pscustomobject]$o }
function Get-Item { param([Parameter(Position = 0)]$Path, $LiteralPath, [switch]$Force) $p = if ($LiteralPath) { $LiteralPath } else { $Path }; Microsoft.PowerShell.Management\Get-Item -LiteralPath $p -Force }
function Add-Type { throw 'native calls are not available in tests' }
function Start-Transcript { } ; function Stop-Transcript { }
function Write-Host { param([Parameter(Position = 0)]$Object, $ForegroundColor, [switch]$NoNewline) $global:Log.Add("SAY $Object") }
function powercfg { $a = @($args); $global:LASTEXITCODE = 0
    switch -regex ($a[0]) {
        '^/getactivescheme$' { return "Power Scheme GUID: $global:FakeActive  ($($global:FakePlans[$global:FakeActive]))" }
        '^/list$' { return ($global:FakePlans.Keys | ForEach-Object { "Power Scheme GUID: $_  ($($global:FakePlans[$_]))" }) }
        '^/setactive$' { if (-not $global:FakePlans.Contains($a[1])) { $global:LASTEXITCODE = 1; return 'Invalid Parameters' }; $global:FakeActive = $a[1]; $global:Log.Add("PWR active $($a[1])"); return }
        '^/delete$' { if ($a[1] -eq $global:FakeActive -or -not $global:FakePlans.Contains($a[1])) { $global:LASTEXITCODE = 1; return 'Unable to perform operation.' }; $global:FakePlans.Remove($a[1]); $global:Log.Add("PWR delete $($a[1])"); return }
        '^/query$' { $u = $global:FakeUsb[$a[1]]; if (-not $u) { $u = @(1, 1) }; return ("    Current AC Power Setting Index: 0x{0:x8}`n    Current DC Power Setting Index: 0x{1:x8}" -f $u[0], $u[1]) }
        '^/set(ac|dc)valueindex$' { if (-not $global:FakePlans.Contains($a[1])) { $global:LASTEXITCODE = 1; return }; if (-not $global:FakeUsb[$a[1]]) { $global:FakeUsb[$a[1]] = @(1, 1) }; $i = if ($a[0] -eq '/setacvalueindex') { 0 } else { 1 }; $global:FakeUsb[$a[1]][$i] = [int]$a[4]; $global:Log.Add("PWR usb $($a[1]) $($a[0]) $($a[4])"); return }
        default { $global:Log.Add("PWR other $($a -join ' ')"); return }
    } }
function Get-NetAdapter { param([switch]$Physical, $ErrorAction) $global:FakeAdapters | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Status = 'Up'; ifIndex = $_.Index; InterfaceGuid = $_.InterfaceGuid } } }
function Set-DnsClientServerAddress { param($InterfaceIndex, $ServerAddresses, [switch]$ResetServerAddresses)
    if ($ResetServerAddresses) { $global:Log.Add("DNS $InterfaceIndex automatic") } else { $global:Log.Add("DNS $InterfaceIndex $($ServerAddresses -join ',')") } }
function ipconfig { } ; function Checkpoint-Computer { $global:Log.Add('RESTOREPOINT') } ; function Get-CimInstance { }
$global:LASTEXITCODE = 0; $threw = $null
try { & $ScriptPath -Pack $Pack -Mode $Mode } catch { $threw = $_.Exception.Message }
$exit = $global:LASTEXITCODE
@{ exit = $exit; threw = $threw; reg = $global:FakeReg; plans = @($global:FakePlans.Keys); active = $global:FakeActive; usb = $global:FakeUsb; log = @($global:Log) } |
    ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $ResultFile
'@
$WrapperFile = Join-Path $root 'wrapper.ps1'; Set-Content -LiteralPath $WrapperFile -Value $wrapper
$n = 0
function New-Lab {
    $script:n++; $d = Join-Path $root "lab$script:n"; $real = Join-Path $d 'real'; New-Item -ItemType Directory (Join-Path $real 'LioTweaks') -Force | Out-Null
    return @{ Dir = $d; Real = $real; Local = $real; Backup = (Join-Path $real 'LioTweaks') }
}
function Invoke-V1($Lab, $State, [string]$Pack, [string]$Mode = 'Undo', [string]$Using = $TestScript) {
    $st = @{} + $State; $st.envLocal = $Lab.Local; $st.realLocal = $Lab.Real
    foreach ($k in @('usb', 'owners')) { if (-not $st.ContainsKey($k)) { $st[$k] = @{} } }; if (-not $st.ContainsKey('failPaths')) { $st.failPaths = @() }
    $sf = Join-Path $Lab.Dir "state-$Pack-$Mode.json"; $rf = Join-Path $Lab.Dir "result-$Pack-$Mode.json"
    $st | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $sf
    $o = & $Pwsh -NoProfile -File $WrapperFile -StateFile $sf -ResultFile $rf -ScriptPath $Using -Pack $Pack -Mode $Mode 2>&1
    if (-not (Test-Path $rf)) { return @{ exit = -99; threw = "no result: $($o -join ' ')"; log = @(); reg = @{}; plans = @(); usb = @{} } }
    return (Get-Content -LiteralPath $rf -Raw | ConvertFrom-Json -AsHashtable)
}
function Get-Changes($R) { @($R.log | Where-Object { $_ -match '^(SET|DEL|KEY|PWR (active|delete|usb)|DNS|RESTOREPOINT)' }) }
function Get-Outside($R) { @($R.log | Where-Object { $_ -match '^(SET|DEL) (.+?\|[^ ]+)' -and $Matches[2] -notin $AllAllowed } | ForEach-Object { $_ }) + @($R.log | Where-Object { $_ -match '^KEY ' -and ($_.Substring(4)) -notin @($AllAllowed | ForEach-Object { $_.Split('|')[0] }) }) }
function Get-Hash($p) { if (Test-Path -LiteralPath $p) { (Get-FileHash -LiteralPath $p).Hash } else { '<gone>' } }
function Norm($kind, $v) { if ($null -eq $v) { return $null }; if ($kind -eq 'DWord') { return ([int64]$v -band 0xFFFFFFFF) }; return "$v" }
function Get-Say($R) { (@($R.log | Where-Object { $_ -like 'SAY *' } | ForEach-Object { $_.Substring(4) }) -join ' | ') }

function Get-ScenarioState($Dir) {
    $pc = Get-Content -LiteralPath (Join-Path $Dir 'pc-after-apply.json') -Raw | ConvertFrom-Json -AsHashtable
    $plans = @(foreach ($k in $pc.plans.Keys) { @{ guid = $k; name = $pc.plans[$k] } })
    return @{ reg = $pc.registryAfterApply; plans = $plans; active = $pc.active; adapters = @($pc.adapters) }
}
function Test-Restored($Name, $Backup, $State, $R, [string]$Label) {
    $bad = @()
    foreach ($e in @($Backup.registry)) {
        $k = "$($e.Path)|$($e.Name)"
        if ($e.Existed) { $got = $R.reg[$k]; if (-not $got -or $got.Kind -ne $e.Type -or (Norm $e.Type $got.Value) -ne (Norm $e.Type $e.Value)) { $bad += "$k=$(if ($got) { "$($got.Kind):$($got.Value)" } else { 'missing' }) want $($e.Type):$($e.Value)" } }
        elseif ($R.reg.ContainsKey($k)) { $bad += "$k still present" }
    }
    if ($Backup.powerPrevious -and $R.active -ne $Backup.powerPrevious) { $bad += "active plan $($R.active) want $($Backup.powerPrevious)" }
    if ($Backup.powerCreated -and $R.plans -contains $Backup.powerCreated) { $bad += "created plan $($Backup.powerCreated) not removed" }
    if ($Backup.usbSuspend) { $u = $R.usb[$Backup.usbSuspend.scheme]; if (-not $u -or $u[0] -ne $Backup.usbSuspend.ac -or $u[1] -ne $Backup.usbSuspend.dc) { $bad += "usb $($u -join ',') want $($Backup.usbSuspend.ac),$($Backup.usbSuspend.dc)" } }
    foreach ($d in @($Backup.dns)) {
        $ad = $State.adapters | Where-Object { $_.InterfaceGuid -eq $d.guid }; if (-not $ad) { continue }
        $want = if ([string]::IsNullOrWhiteSpace($d.staticServers)) { "DNS $($ad.Index) automatic" } else { "DNS $($ad.Index) " + (($d.staticServers -split '[,\s]+' | Where-Object { $_ }) -join ',') }
        if ($R.log -notcontains $want) { $bad += "missing '$want'" }
    }
    return $bad
}

# =====================================================================
Section 'G. Every genuine old customer backup restores completely'
# =====================================================================
$sets = @()
foreach ($kind in @('genuine', 'windows')) {
    $base = Join-Path $fx $kind; if (-not (Test-Path $base)) { continue }
    foreach ($d in Get-ChildItem $base -Directory) { foreach ($f in Get-ChildItem $d.FullName -Filter 'backup-*.json') { $sets += @{ Kind = $kind; Dir = $d.FullName; File = $f.FullName; Pack = ($f.Name -replace '^backup-(\w+).*$', '$1'); Label = "$kind/$($d.Name)/$($f.Name)" } } }
}
$win = @($sets | Where-Object Kind -eq 'windows')
Check ($sets.Count -ge 20) "found $($sets.Count) genuine backup files ($($win.Count) captured on real Windows)"
$results.Add("NOTE  Real-Windows captures in fixtures/v1/windows: $($win.Count). " + $(if (-not $win.Count) { 'NOT RUN - capture them with fixtures/v1/capture-on-windows.ps1 in Windows Sandbox.' } else { 'included above.' }))
foreach ($s in $sets) {
    $state = Get-ScenarioState $s.Dir
    $backup = Get-Content -LiteralPath $s.File -Raw | ConvertFrom-Json -AsHashtable
    if ($backup.usbSuspend) { $state.usb = @{ $backup.usbSuspend.scheme = @(0, 0) } }
    # Validate first: nothing may change
    $lab = New-Lab; $dest = Join-Path $lab.Backup "backup-$($s.Pack).json"; Copy-Item -LiteralPath $s.File $dest; $h = Get-Hash $dest
    $r = Invoke-V1 $lab $state $s.Pack 'Validate'
    Check ($r.exit -eq 0 -and -not $r.threw -and (Get-Changes $r).Count -eq 0 -and (Get-Hash $dest) -eq $h) "G $($s.Label): Validate passes and changes nothing (exit $($r.exit) $($r.threw))"
    $r = Invoke-V1 $lab $state $s.Pack 'Undo'
    $bad = Test-Restored $s.Label $backup $state $r
    Check ($r.exit -eq 0 -and -not $r.threw -and $bad.Count -eq 0) "G $($s.Label): every recorded setting restored ($($bad -join '; '))$(if ($r.threw) { " threw: $($r.threw)" })"
    Check (-not (Test-Path -LiteralPath $dest)) "G $($s.Label): backup removed only after a complete restore"
    Check ((Get-Outside $r).Count -eq 0) "G $($s.Label): nothing outside the 16 v1 settings was written"
}

# =====================================================================
Section 'X. Tampered, malformed or planted backups change nothing and are kept'
# =====================================================================
$fresh = Join-Path $fx 'genuine/fresh-pc'; $freshState = Get-ScenarioState $fresh
function Read-Fixture($pack) { Get-Content -LiteralPath (Join-Path $fresh "backup-$pack.json") -Raw | ConvertFrom-Json -AsHashtable }
function Test-Refused($Label, $Pack, $Content, [hashtable]$StateOver = @{}, [scriptblock]$Prepare) {
    $lab = New-Lab; $dest = Join-Path $lab.Backup "backup-$Pack.json"
    if ($Content -is [byte[]]) { [IO.File]::WriteAllBytes($dest, $Content) } elseif ($Content -is [string]) { [IO.File]::WriteAllText($dest, $Content) } else { $Content | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $dest }
    if ($Prepare) { & $Prepare $lab $dest }
    $st = @{} + $freshState; foreach ($k in $StateOver.Keys) { $st[$k] = $StateOver[$k] }
    $h = Get-Hash $dest; $r = Invoke-V1 $lab $st $Pack 'Undo'
    $ch = Get-Changes $r; $out = Get-Outside $r
    Check ($r.exit -ne 0 -and $ch.Count -eq 0 -and (Get-Hash $dest) -eq $h -and $h -ne '<gone>') "X $Label - refused, nothing changed, backup kept (exit $($r.exit); changes: $($ch -join '; '); file $(if ((Get-Hash $dest) -eq $h) { 'kept' } else { 'CHANGED/REMOVED' }))"
    Check ($out.Count -eq 0) "X $Label - nothing outside the 16 v1 settings was written ($($out -join '; '))"
    return @{ R = $r; Lab = $lab; Dest = $dest }
}
$b = Read-Fixture 'fps'; $b.registry += @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Name = 'Updater'; Existed = $true; Type = 'String'; Value = 'C:\Users\Public\evil.exe' }
[void](Test-Refused 'an extra startup-program entry (HKLM Run key)' 'fps' $b)
$b = Read-Fixture 'input'; $b.registry[0].Path = 'HKCU:\Control Panel\Mouse\..\..\Software\Microsoft\Windows\CurrentVersion\Run'
[void](Test-Refused 'a path that climbs out of an allowed key' 'input' $b)
$b = Read-Fixture 'input'; $b.registry[0].Path = 'HKLM:\Control Panel\Mouse'
[void](Test-Refused 'an allowed name under the wrong hive' 'input' $b)
$b = Read-Fixture 'fps'; $b.registry += @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'; Name = 'NetworkThrottlingIndex'; Existed = $true; Type = 'DWord'; Value = 10 }
[void](Test-Refused "a setting from another pack's list" 'fps' $b)
$b = Read-Fixture 'fps'; $b.registry[2].Type = 'Binary'; $b.registry[2].Value = @(1, 2, 3)
[void](Test-Refused 'a value type v1 never wrote (Binary)' 'fps' $b)
$b = Read-Fixture 'fps'; $b.registry[2].Value = 'not a number'
[void](Test-Refused 'a DWord holding text' 'fps' $b)
$b = Read-Fixture 'input'; $b.registry[0].Value = ('9' * 5000)
[void](Test-Refused 'a 5000-character string value' 'input' $b)
$b = Read-Fixture 'fps'; $b.registry += $b.registry[2]
[void](Test-Refused 'the same setting listed twice' 'fps' $b)
$b = Read-Fixture 'fps'; $b.registry[0].Value = 1
[void](Test-Refused "a value on a setting marked as 'did not exist'" 'fps' $b)
$b = Read-Fixture 'fps'; $b.powerCreated = '381b4222-f694-41f0-9685-ff5bb260df2e'
[void](Test-Refused "the built-in Balanced plan named as 'created by Lio'" 'fps' $b)
$b = Read-Fixture 'fps'; $b.powerCreated = $b.powerPrevious
[void](Test-Refused 'created plan equal to the previous plan' 'fps' $b)
$b = Read-Fixture 'fps'; $b.powerPrevious = '381b4222-f694-41f0-9685-ff5bb260df2e"; Remove-Item C:\ -Recurse; "'
[void](Test-Refused 'a power plan id with a command in it' 'fps' $b)
$b = Read-Fixture 'input'; $b.usbSuspend.ac = 99
[void](Test-Refused 'a USB power value v1 never recorded (99)' 'input' $b)
$b = Read-Fixture 'input'; $b.usbSuspend.scheme = 'scheme; powercfg /hibernate off'
[void](Test-Refused 'a USB power plan id with a command in it' 'input' $b)
$b = Read-Fixture 'network'; $b.dns = @(@{ guid = '{4F1A2B3C-1111-2222-3333-444455556666}'; index = 7; name = 'Ethernet'; staticServers = '203.0.113.66;calc.exe' })
[void](Test-Refused 'DNS servers that are not IP addresses' 'network' $b)
$b = Read-Fixture 'network'; $b.dns = @(@{ guid = '{4F1A2B3C-1111-2222-3333-444455556666}'; index = 7; name = 'Ethernet'; staticServers = '1.1.1.1,1.0.0.1,8.8.8.8,8.8.4.4,9.9.9.9' })
[void](Test-Refused 'more than 4 DNS servers' 'network' $b)
$b = Read-Fixture 'network'; $b.dns = @(@{ guid = 'Ethernet*'; index = 7; name = 'Ethernet'; staticServers = '' })
[void](Test-Refused 'an adapter id that is not a GUID' 'network' $b)
$b = Read-Fixture 'fps'; $b.extra = 'unexpected'
[void](Test-Refused 'a field v1 never wrote' 'fps' $b)
[void](Test-Refused 'malformed JSON' 'fps' '{"registry": [ {"Path": "HKCU:\\Control Panel\\Mouse", ')
[void](Test-Refused 'an empty file' 'fps' '')
[void](Test-Refused 'a JSON list instead of a backup' 'fps' '[1,2,3]')
$big = (Read-Fixture 'fps' | ConvertTo-Json -Depth 8); $big = $big.Substring(0, $big.Length - 1) + (' ' * 70000) + '}'
[void](Test-Refused 'a file over 64 KB' 'fps' $big)
$x = Test-Refused 'the backup file is a link to another file' 'fps' 'placeholder' -Prepare {
    param($lab, $dest) $t = Join-Path $lab.Dir 'other.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $t; Remove-Item -LiteralPath $dest; New-Item -ItemType SymbolicLink -Path $dest -Target $t | Out-Null }
$x = Test-Refused 'the backup folder is a link' 'fps' 'placeholder' -Prepare {
    param($lab, $dest) $t = Join-Path $lab.Dir 'otherdir'; New-Item -ItemType Directory $t | Out-Null; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') (Join-Path $t 'backup-fps.json'); Remove-Item -LiteralPath $lab.Backup -Recurse; New-Item -ItemType SymbolicLink -Path $lab.Backup -Target $t | Out-Null }
# A backup file owned by another (standard) account
$lab = New-Lab; $dest = Join-Path $lab.Backup 'backup-fps.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $dest; $h = Get-Hash $dest
$st = @{} + $freshState; $st.owners = @{ $dest = 'S-1-5-21-77-1002' }
$r = Invoke-V1 $lab $st 'fps' 'Undo'
Check ($r.exit -ne 0 -and (Get-Changes $r).Count -eq 0 -and (Get-Hash $dest) -eq $h) "X a backup owned by another account - refused, nothing changed, backup kept (exit $($r.exit))"

$b = Read-Fixture 'input'; $b.registry[0].Path = 'HKEY_CURRENT_USER\Control Panel\Mouse'
[void](Test-Refused 'another spelling of an allowed key (HKEY_CURRENT_USER\...)' 'input' $b)
$b = Read-Fixture 'input'; $b.registry[0].Path = 'HKCU:\Control Panel\Mouse\'
[void](Test-Refused 'an allowed key with a trailing backslash' 'input' $b)
$b = Read-Fixture 'input'; $x = @{} + $b.registry[0]; $x.Path = 'hkcu:\control panel\mouse'; $x.Value = '2'; $b.registry += $x
[void](Test-Refused 'conflicting duplicates that differ only in letter case' 'input' $b)
$b = Read-Fixture 'fps'; $b.registry[2].Remove('Existed')
[void](Test-Refused "an entry without 'Existed'" 'fps' $b)
$b = Read-Fixture 'fps'; $b.registry[2].Existed = 'true'
[void](Test-Refused "'Existed' that is text, not true/false" 'fps' $b)
$b = Read-Fixture 'fps'; $b.registry[2].Type = 'String'; $b.registry[2].Value = '1'
[void](Test-Refused 'a DWord-only setting saved as text (String)' 'fps' $b)
$b = Read-Fixture 'fps'; $b.registry[2].Value = @{ a = @{ b = @{ c = 1 } } }
[void](Test-Refused 'a deeply nested value' 'fps' $b)
$b = Read-Fixture 'fps'; $b.powerCreated = '17cf739d-6557-4fb8-bc97'
[void](Test-Refused 'a partial power plan ID' 'fps' $b)
$b = Read-Fixture 'input'; $b.usbSuspend.ac = 'one'
[void](Test-Refused 'a USB power value that is text' 'input' $b)
$b = Read-Fixture 'input'; $b.usbSuspend.dc = 5
[void](Test-Refused 'a USB power value of 5' 'input' $b)
$genuineFps = [IO.File]::ReadAllBytes((Join-Path $fresh 'backup-fps.json'))
[void](Test-Refused 'a truncated file' 'fps' ([byte[]]$genuineFps[0..([int]($genuineFps.Length / 2))]))
[void](Test-Refused 'a UTF-16 file' 'fps' ([byte[]](@(0xFF, 0xFE) + [Text.Encoding]::Unicode.GetBytes([Text.Encoding]::UTF8.GetString($genuineFps)))))

# The administrator who approved the prompt is not the person signed in at the PC: their folder is not the player's
$lab = New-Lab; $dest = Join-Path $lab.Backup 'backup-fps.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $dest; $h = Get-Hash $dest
$st = @{} + $freshState; $st.desktop = 'S-1-5-21-77-1005'
$r = Invoke-V1 $lab $st 'fps' 'Undo'
$sameAccountPatched = $patched -match 'function Get-V1DesktopSid \{ return \$global:FakeDesktop \}'
Check ($sameAccountPatched -and $r.exit -ne 0 -and (Get-Changes $r).Count -eq 0 -and (Get-Hash $dest) -eq $h) "X run by a different account than the one at the desktop - refused, nothing changed, backup kept (exit $($r.exit))"
$lab = New-Lab; $dest = Join-Path $lab.Backup 'backup-fps.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $dest
$st = @{} + $freshState; $st.desktop = 'S-1-5-21-77-1001'
$r = Invoke-V1 $lab $st 'fps' 'Undo'
Check ($r.exit -eq 0 -and -not (Test-Path -LiteralPath $dest)) "X run by the account at the desktop - restored normally (exit $($r.exit))"

# Validate -BackupPath: a JSON verdict for support, nothing changed
$lab = New-Lab; $other = Join-Path $lab.Dir 'sent-by-customer'; New-Item -ItemType Directory $other | Out-Null
Copy-Item -LiteralPath (Join-Path $fresh 'backup-network.json') (Join-Path $other 'backup-network.json')
$st = @{} + $freshState
foreach ($case in @(@{ F = 'backup-network.json'; Want = 'Ok'; Exit = 0 }, @{ F = 'backup-evil.json'; Want = 'Invalid'; Exit = 2 })) {
    if ($case.F -eq 'backup-evil.json') { Set-Content -LiteralPath (Join-Path $other $case.F) '{"registry":[{"Path":"HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Run","Name":"x","Existed":true,"Type":"DWord","Value":1}]}' }
    $vf = Join-Path $lab.Dir "verdict-$($case.F).ps1"
    Set-Content -LiteralPath $vf -Value ($wrapper -replace '& \$ScriptPath -Pack \$Pack -Mode \$Mode', ('& $ScriptPath -Pack network -Mode Validate -BackupPath ''' + (Join-Path $other $case.F) + ''''))
    $sf = Join-Path $lab.Dir 'vstate.json'; $rf = Join-Path $lab.Dir "vresult-$($case.F).json"
    $st2 = @{} + $st; $st2.envLocal = $lab.Local; $st2.realLocal = $lab.Real; $st2.usb = @{}; $st2.owners = @{}; $st2.failPaths = @()
    $st2 | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $sf
    $out = & $Pwsh -NoProfile -File $vf -StateFile $sf -ResultFile $rf -ScriptPath $TestScript -Pack network -Mode Validate 2>&1 | Out-String
    $vr = Get-Content -LiteralPath $rf -Raw | ConvertFrom-Json -AsHashtable
    $json = ($out -split "`n" | Where-Object { $_ -match '^\{"file"' } | Select-Object -First 1)
    $v = if ($json) { $json | ConvertFrom-Json } else { $null }
    Check ($v -and $v.state -eq $case.Want -and $vr.exit -eq $case.Exit -and (Get-Changes $vr).Count -eq 0) "X Validate -BackupPath on $($case.F): JSON verdict '$($v.state)' $(if ($v.problem) { "($($v.problem)) " })exit $($vr.exit), nothing changed"
}

# 2026-12-06 review, issue 1: empty and incomplete backups are refused
[void](Test-Refused 'an empty JSON object {}' 'fps' '{}')
foreach ($pk in 'fps', 'input', 'network') {
    [void](Test-Refused "a complete but empty $pk backup (every field present, nothing saved)" $pk '{"dns":[],"created":"2026-01-01T00:00:00","usbSuspend":null,"powerPrevious":null,"powerCreated":null,"registry":[]}')
}
$b = Read-Fixture 'fps'; $b.Remove('dns'); $b.Remove('usbSuspend')
[void](Test-Refused 'a backup missing fields every v1 backup has (dns, usbSuspend)' 'fps' $b)
[void](Test-Refused 'a backup with only a registry list' 'input' (@{ registry = (Read-Fixture 'input').registry } | ConvertTo-Json -Depth 8))
$b = Read-Fixture 'network'; $b.registry = $null
[void](Test-Refused "a registry field that is not a list (null)" 'network' $b)
$b = Read-Fixture 'network'; $b.dns = 'none'
[void](Test-Refused "a DNS field that is not a list" 'network' $b)
$b = Read-Fixture 'fps'; $b.registry = @(); $b.powerPrevious = $null; $b.powerCreated = $null
[void](Test-Refused 'an FPS backup whose only content is a creation date' 'fps' $b)
$b = Read-Fixture 'input'; $b.registry = @(); $b.usbSuspend = $null
[void](Test-Refused 'an input backup with an empty registry list and no USB record' 'input' $b)
$b = Read-Fixture 'network'; $b.registry = @(); $b.dns = @()
[void](Test-Refused 'a network backup with an empty registry list and no DNS records' 'network' $b)

# 0fd8929 review: null elements are refused (never filtered out), and every DNS record must have staticServers
function Read-StaticDns { Get-Content -LiteralPath (Join-Path $fx 'genuine/static-dns-two-adapters/backup-network.json') -Raw | ConvertFrom-Json -AsHashtable }
$b = Read-Fixture 'fps'; $b.registry = @($b.registry) + @($null)
[void](Test-Refused 'a null element after genuine registry entries' 'fps' $b)
$b = Read-Fixture 'input'; $b.registry = @($null) + @($b.registry)
[void](Test-Refused 'a null element before genuine registry entries' 'input' $b)
[void](Test-Refused 'a registry list holding only null' 'fps' '{"dns":[],"created":"2026-01-01T00:00:00","usbSuspend":null,"powerPrevious":null,"powerCreated":null,"registry":[null]}')
$b = Read-StaticDns; $b.dns = @($b.dns) + @($null)
[void](Test-Refused 'a null element in the DNS list' 'network' $b)
$b = Read-StaticDns; $b.dns[0].Remove('staticServers')
[void](Test-Refused 'a DNS record without staticServers (must not mean "automatic")' 'network' $b)
$b = Read-StaticDns; $b.dns[1].Remove('staticServers')
[void](Test-Refused "a DNS record without staticServers on an adapter that was automatic" 'network' $b)
$b = Read-StaticDns; $b.dns[0].staticServers = $null
[void](Test-Refused 'a DNS record with staticServers null' 'network' $b)
$b = Read-StaticDns; $b.dns[0].staticServers = 0
[void](Test-Refused 'a DNS record with staticServers that is a number' 'network' $b)
$b = Read-StaticDns; $b.dns[0].staticServers = @('1.1.1.1')
[void](Test-Refused 'a DNS record with staticServers that is a list' 'network' $b)
$b = Read-StaticDns; $b.dns[0].Remove('index')
[void](Test-Refused 'a DNS record without index' 'network' $b)
$b = Read-StaticDns; $b.dns[0].Remove('name')
[void](Test-Refused 'a DNS record without name' 'network' $b)
$b = Read-StaticDns; $b.dns[0].index = 'seven'
[void](Test-Refused 'a DNS record whose index is text' 'network' $b)
$b = Read-StaticDns; $b.dns[0].extra = 'x'
[void](Test-Refused 'a DNS record with an extra field' 'network' $b)
# The genuine format still restores: '' means automatic, a server list means those servers (both covered by the G
# fixtures); here the automatic adapter alone, to prove '' is still accepted as automatic
$lab = New-Lab; $b = Read-StaticDns; $b.dns = @($b.dns[1]); $dest = Join-Path $lab.Backup 'backup-network.json'; $b | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $dest
$sdS = Get-ScenarioState (Join-Path $fx 'genuine/static-dns-two-adapters'); $r = Invoke-V1 $lab $sdS 'network' 'Undo'
Check ($r.exit -eq 0 -and $r.log -contains 'DNS 12 automatic' -and -not (Test-Path -LiteralPath $dest)) "X staticServers '' (genuine automatic adapter) is still restored to automatic (exit $($r.exit))"

# Planted LOCALAPPDATA: the folder named by the environment variable is not the account's real folder
$lab = New-Lab; $evil = Join-Path $lab.Dir 'planted'; New-Item -ItemType Directory (Join-Path $evil 'LioTweaks') -Force | Out-Null
$b = Read-Fixture 'fps'; $b.registry += @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Name = 'Updater'; Existed = $true; Type = 'String'; Value = 'C:\evil.exe' }
$b | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evil 'LioTweaks/backup-fps.json'); $lab.Local = $evil; $h = Get-Hash (Join-Path $evil 'LioTweaks/backup-fps.json')
$r = Invoke-V1 $lab $freshState 'fps' 'Undo'
Check ((Get-Changes $r).Count -eq 0 -and (Get-Outside $r).Count -eq 0) "X a backup in a folder named only by a changed LOCALAPPDATA is never read ($((Get-Changes $r) -join '; '))"
Check ((Get-Hash (Join-Path $evil 'LioTweaks/backup-fps.json')) -eq $h) 'X the planted file is left as it is'

# Apply is refused
$lab = New-Lab; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') (Join-Path $lab.Backup 'backup-fps.json')
$r = Invoke-V1 $lab $freshState 'fps' 'Apply'
Check ($r.exit -ne 0 -and (Get-Changes $r).Count -eq 0) "X Apply mode is refused and changes nothing (exit $($r.exit))"
Check (-not ((Get-Content -LiteralPath $Script -Raw) -match 'function Invoke-(Fps|Input|Network)Apply')) 'X the packaged v1 copy no longer contains any apply code'

# =====================================================================
Section 'P. Partial failures keep the backup'
# =====================================================================
$b = Read-Fixture 'fps'; $lab = New-Lab; $dest = Join-Path $lab.Backup 'backup-fps.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $dest; $h = Get-Hash $dest
$st = @{} + $freshState; $st.failPaths = @('HKCU:\System\GameConfigStore|GameDVR_Enabled')
$r = Invoke-V1 $lab $st 'fps' 'Undo'
Check ((Get-Hash $dest) -eq $h) 'P one setting could not be restored: the backup is kept, unchanged'
Check ($r.exit -ne 0) "P the run reports that it did not finish (exit $($r.exit))"
Check ($r.reg['HKCU:\System\GameConfigStore|GameDVR_Enabled'].Value -eq 0 -and (Norm 'DWord' $r.reg['HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR|AppCaptureEnabled'].Value) -eq 1) 'P the other settings were still restored'
$st2 = @{} + $freshState; $st2.reg = $r.reg; $st2.active = $r.active; $st2.plans = @(foreach ($g in $r.plans) { @{ guid = $g; name = ($freshState.plans | Where-Object guid -eq $g).name } })
$r2 = Invoke-V1 $lab $st2 'fps' 'Undo'
$bad = Test-Restored 'rerun' $b $freshState $r2
Check ($r2.exit -eq 0 -and $bad.Count -eq 0 -and -not (Test-Path -LiteralPath $dest)) "P running Undo again finishes the job and only then removes the backup ($($bad -join '; '))"

$lab = New-Lab; $dest = Join-Path $lab.Backup 'backup-fps.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $dest; $h = Get-Hash $dest
$st = @{} + $freshState; $st.plans = @($freshState.plans | ForEach-Object { if ($_.guid -eq $b.powerCreated) { @{ guid = $_.guid; name = 'My own plan' } } else { $_ } })
$r = Invoke-V1 $lab $st 'fps' 'Undo'
Check ($r.plans -contains $b.powerCreated -and (Get-Hash $dest) -eq $h) "P a plan that is no longer named 'Lio Tweaks Performance' is not deleted, and the backup is kept"

$lab = New-Lab; $dest = Join-Path $lab.Backup 'backup-fps.json'; Copy-Item -LiteralPath (Join-Path $fresh 'backup-fps.json') $dest; $h = Get-Hash $dest
$st = @{} + $freshState; $st.plans = @($freshState.plans | Where-Object { $_.guid -ne $b.powerPrevious })
$r = Invoke-V1 $lab $st 'fps' 'Undo'
Check ($r.plans -contains $b.powerCreated -and $r.active -eq $b.powerCreated -and (Get-Hash $dest) -eq $h) "P the previous plan is gone, so the active Lio plan is not deleted and the backup is kept (active $($r.active))"

# 2026-12-06 review, issue 2: a saved setting that cannot be restored is a failure, and the backup is kept
function Test-KeptAfter($Label, $Pack, $FixtureDir, $State, [scriptblock]$Extra) {
    $lab = New-Lab; $dest = Join-Path $lab.Backup "backup-$Pack.json"; Copy-Item -LiteralPath (Join-Path $FixtureDir "backup-$Pack.json") $dest; $h = Get-Hash $dest
    $r = Invoke-V1 $lab $State $Pack 'Undo'
    $say = Get-Say $r
    Check ($r.exit -eq 2 -and (Get-Hash $dest) -eq $h -and $say -match 'NOT RESTORED' -and $say -notmatch 'this backup was removed') "P $Label - reported as not restored, exit 2, backup kept unchanged (exit $($r.exit))"
    if ($Extra) { & $Extra $r }
    Check ((Get-Outside $r).Count -eq 0) "P $Label - nothing outside the 16 v1 settings was written"
}
$inB = Read-Fixture 'input'
$st = @{} + $freshState; $st.plans = @($freshState.plans | Where-Object { $_.guid -ne $inB.usbSuspend.scheme }); $st.active = '381b4222-f694-41f0-9685-ff5bb260df2e'
Test-KeptAfter "the USB setting's power plan is missing" 'input' $fresh $st { param($r) Check ((Norm 'String' $r.reg['HKCU:\Control Panel\Mouse|MouseSpeed'].Value) -eq '1' -and -not @($r.log | Where-Object { $_ -match '^PWR usb' }).Count) 'P missing USB plan - the other settings were restored, no USB value was written to any other plan' }
$sd = Join-Path $fx 'genuine/static-dns-two-adapters'; $sdState = Get-ScenarioState $sd
$st = @{} + $sdState; $st.adapters = @($sdState.adapters | Where-Object { $_.Name -ne 'Wi-Fi' })
Test-KeptAfter 'a saved network adapter is missing' 'network' $sd $st { param($r) Check ($r.log -contains 'DNS 7 192.168.1.10,8.8.8.8') 'P missing adapter - the adapter that is there still got its DNS back' }
$fpB = Read-Fixture 'fps'
$st = @{} + $freshState; $st.plans = @($freshState.plans | Where-Object { $_.guid -ne $fpB.powerPrevious }); $st.active = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
Test-KeptAfter 'the previous power plan is missing while another plan is active' 'fps' $fresh $st { param($r) Check ($r.active -eq '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' -and $r.plans -notcontains $fpB.powerCreated) "P missing previous plan - the other active plan was left alone, the inactive Lio plan was removed (active $($r.active))" }

# -Pack all on a PC where the USB setting is on the Lio plan: input is undone before FPS removes that plan
$lab = New-Lab; foreach ($pk in 'fps', 'input', 'network') { Copy-Item -LiteralPath (Join-Path $fresh "backup-$pk.json") (Join-Path $lab.Backup "backup-$pk.json") }
$st = @{} + $freshState; $st.usb = @{ $inB.usbSuspend.scheme = @(0, 0) }
$r = Invoke-V1 $lab $st 'all' 'Undo'
$bad = @(); foreach ($pk in 'fps', 'input', 'network') { $bad += Test-Restored $pk (Read-Fixture $pk) $freshState $r }
Check ($r.exit -eq 0 -and $bad.Count -eq 0 -and @(Get-ChildItem $lab.Backup -Filter 'backup-*.json').Count -eq 0) "P -Pack all: every pack restored (USB before its plan is removed), all three backups removed ($($bad -join '; '); exit $($r.exit))"

# ---------------- summary ----------------
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
$results | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "$script:passes passed, $script:fails failed"
if ($script:fails) { exit 1 }
