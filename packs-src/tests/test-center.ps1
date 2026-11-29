# Simulated tests for the Optimization Center (FPS Boost, Network Boost, PC Health Check).
# Runs on any computer with PowerShell 7:  pwsh -File packs-src/tests/test-center.ps1
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("liocenter-" + [guid]::NewGuid())
New-Item -ItemType Directory $root | Out-Null
$env:ProgramData = Join-Path $root 'ProgramData'; New-Item -ItemType Directory $env:ProgramData | Out-Null
. (Join-Path $PSScriptRoot "../app/LioEngine.ps1")
$ErrorActionPreference = 'Stop'
$script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++ } else { $script:fails++; Write-Host "FAIL: $msg" -ForegroundColor Red } }

# ---------------- explanations ----------------
foreach ($t in Get-LioCatalog) {
    $x = Get-LioExplanation ([pscustomobject]$t)
    Check ($x) "explanation exists for $($t.Id)"
    Check ($x -match 'What it changes:' -and $x -match 'Risk:' -and $x -match 'Undo:' -and $x -match 'Restart:') "explanation for $($t.Id) says what, risk, restart and undo"
    Check ($x -match 'Never touched: antivirus, Windows Defender, firewall') "explanation for $($t.Id) states security is never touched"
    if ($t.Restart) { Check ($x -match 'Restart: needed') "$($t.Id) explanation says restart needed" }
}
Check (@($script:LioExplain.Keys | Where-Object { $_ -notin @(Get-LioCatalog | ForEach-Object { $_.Id }) }).Count -eq 0) 'no explanation for an optimization that does not exist'

# ---------------- presets ----------------
$pr = Get-LioPresets
$ids = @(Get-LioCatalog | ForEach-Object { $_.Id })
Check (@($pr.Keys) -join ',' -eq 'balanced,performance,competitive') 'three presets in order'
foreach ($k in $pr.Keys) { Check (@($pr[$k].Ids | Where-Object { $ids -notcontains $_ }).Count -eq 0) "preset $k only uses real optimizations" }
Check (@($pr.balanced.Ids | Where-Object { $pr.performance.Ids -notcontains $_ }).Count -eq 0) 'Performance includes everything in Balanced'
Check (@($pr.performance.Ids | Where-Object { $pr.competitive.Ids -notcontains $_ }).Count -eq 0) 'Competitive includes everything in Performance'
Check ($pr.balanced.Ids -notcontains 'power-plan' -and $pr.balanced.Fortnite -eq 'keep') 'Balanced keeps power plan and Fortnite graphics'
Check (-not ($pr.Values | ForEach-Object { $_.Ids } | Where-Object { $_ -eq 'dns-cloudflare' })) 'no preset changes DNS (it stays optional)'
Check (-not ($pr.Values | ForEach-Object { $_.Text } | Where-Object { $_ -match '\d+\s*(%|FPS)|more FPS|boost' })) 'preset descriptions promise no FPS numbers'
$tw = Get-LioTweaks @('fps')
foreach ($t in $tw) { $t.State = 'NotApplied' }
($tw | Where-Object Id -eq 'gpu-scheduling').State = 'Unsupported'
$sel = Select-LioPreset $tw 'competitive'
Check ($sel.Selected -notcontains 'gpu-scheduling') 'preset never selects something unsupported on this PC'
Check ($sel.NotInPack -contains 'mouse-accel' -and $sel.NotInPack -contains 'nic-power') "FPS pack: input/network items reported as not in pack ($($sel.NotInPack -join ','))"
Check ($sel.Fortnite -eq 'maxfps') 'Competitive uses Max FPS Fortnite preset'
$sel = Select-LioPreset $tw 'balanced'
Check (@($tw | Where-Object Selected).Count -eq $sel.Selected.Count -and $sel.Selected -notcontains 'power-plan') 'switching preset replaces the selection'
$threw = $false; try { [void](Select-LioPreset $tw 'turbo') } catch { $threw = $true }; Check $threw 'unknown preset refused'

# ---------------- PC Health (fake Windows) ----------------
$script:FAKE = @{}
function Reset-Fake {
    $script:FAKE = @{
        'Win32_OperatingSystem' = @([pscustomobject]@{ Caption = 'Microsoft Windows 11 Home'; BuildNumber = '22631'; TotalVisibleMemorySize = 16GB / 1KB; FreePhysicalMemory = 6GB / 1KB })
        'Win32_Processor' = @([pscustomobject]@{ Name = 'AMD Ryzen 5 5600X 6-Core Processor   ' })
        'Win32_PerfFormattedData_PerfOS_Processor' = @([pscustomobject]@{ Name = '_Total'; PercentProcessorTime = 12 }, [pscustomobject]@{ Name = '0'; PercentProcessorTime = 30 })
        'Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine' = @([pscustomobject]@{ Name = 'pid_1_luid_0x00000000_0x0000D1A2_phys_0_eng_0_engtype_3D'; UtilizationPercentage = 7 }, [pscustomobject]@{ Name = 'pid_2_luid_0x00000000_0x0000D1A2_phys_0_eng_0_engtype_3D'; UtilizationPercentage = 4 }, [pscustomobject]@{ Name = 'pid_2_luid_0x00000000_0x0000D1A2_phys_0_eng_1_engtype_Copy'; UtilizationPercentage = 50 })
        'Win32_VideoController' = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3060' })
        'Win32_LogicalDisk' = @([pscustomobject]@{ DeviceID = 'C:'; DriveType = 3; Size = 500GB; FreeSpace = 40GB }, [pscustomobject]@{ DeviceID = 'D:'; DriveType = 3; Size = 1000GB; FreeSpace = 600GB }, [pscustomobject]@{ DeviceID = 'E:'; DriveType = 2; Size = 32GB; FreeSpace = 1GB })
        'Win32_StartupCommand' = @('Discord', 'Steam', 'OneDrive', 'Spotify' | ForEach-Object { [pscustomobject]@{ Name = $_ } })
    }
}
function Get-LioCim($Class, $Namespace = 'root/cimv2') { if ($script:FAKE.ContainsKey($Class)) { return @($script:FAKE[$Class]) }; throw "Invalid class $Class" }
function Get-LioProcessList { @([pscustomobject]@{ ProcessName = 'chrome'; WorkingSet64 = 1500MB }, [pscustomobject]@{ ProcessName = 'Discord'; WorkingSet64 = 400MB }, [pscustomobject]@{ ProcessName = 'svchost'; WorkingSet64 = 3000MB }, [pscustomobject]@{ ProcessName = 'MsMpEng'; WorkingSet64 = 300MB }) }
function Test-LioOnBattery { $false }
function Start-Sleep { param($Milliseconds, $Seconds) }
Reset-Fake
$h = @(Get-LioHealth)
$by = @{}; foreach ($x in $h) { $by[$x.Key] = $x }
Check ($by['windows'].Value -eq 'Microsoft Windows 11 Home (build 22631)' -and $by['windows'].Status -eq 'ok') "Windows version read: $($by['windows'].Value)"
Check ($by['cpu'].Value -eq '12% (AMD Ryzen 5 5600X 6-Core Processor)') "CPU reading: $($by['cpu'].Value)"
Check ($by['gpu'].Value -match '^11% \(NVIDIA GeForce RTX 3060\)$') "GPU = sum of 3D engine use, copy engine ignored: $($by['gpu'].Value)"
Check ($by['ram'].Value -eq '62% of 16 GB' -and $by['ram'].Status -eq 'ok') "RAM reading: $($by['ram'].Value)"
Check ($by['disk-C:'].Value -match '40 GB free of 500 GB \(8% free\)' -and $by['disk-C:'].Status -eq 'warn') "low C: drive warned: $($by['disk-C:'].Value)"
Check ($by['disk-D:'].Status -eq 'ok' -and -not $by.ContainsKey('disk-E:')) 'only fixed drives listed (USB stick skipped)'
Check ($by['temp'].Status -eq 'unavailable' -and $by['temp'].Value -eq 'Not available on this PC') 'no thermal sensor -> clearly unavailable, nothing invented'
Check ($by['startup'].Value -match '^4: Discord, OneDrive, Spotify, Steam$' -and $by['startup'].Note -match 'does not turn them off') "startup apps listed read-only: $($by['startup'].Value)"
Check ($by['processes'].Value -match 'chrome \(1500 MB\)' -and $by['processes'].Value -notmatch 'svchost|MsMpEng' -and $by['processes'].Note -match 'never closes') "processes: $($by['processes'].Value)"
Check (-not $by.ContainsKey('battery')) 'no battery warning on a desktop'

# temperatures: real zone reported with honest wording; impossible values rejected
$script:FAKE['Win32_PerfFormattedData_Counters_ThermalZoneInformation'] = @([pscustomobject]@{ HighPrecisionTemperature = 3231; Temperature = 323 }, [pscustomobject]@{ HighPrecisionTemperature = 0; Temperature = 0 })
$t = (@(Get-LioHealth) | Where-Object Key -eq 'temp')
Check ($t.Value -match '^50 C' -and $t.Note -match 'not the exact CPU core') "thermal zone 3231 (tenths of Kelvin) -> $($t.Value)"
$script:FAKE['Win32_PerfFormattedData_Counters_ThermalZoneInformation'] = @([pscustomobject]@{ HighPrecisionTemperature = 0; Temperature = 0 })
$script:FAKE['MSAcpi_ThermalZoneTemperature'] = @([pscustomobject]@{ CurrentTemperature = 2732 })
$t = (@(Get-LioHealth) | Where-Object Key -eq 'temp')
Check ($t.Status -eq 'unavailable') "0 C / placeholder sensor values are not shown as a reading ($($t.Value))"

# unavailable readings
Reset-Fake
foreach ($c in 'Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine', 'Win32_PerfFormattedData_PerfOS_Processor', 'Win32_StartupCommand') { $script:FAKE.Remove($c) }
$h2 = @(Get-LioHealth); $b2 = @{}; foreach ($x in $h2) { $b2[$x.Key] = $x }
Check ($b2['gpu'].Status -eq 'unavailable' -and $b2['cpu'].Status -eq 'unavailable' -and $b2['startup'].Status -eq 'unavailable') 'missing counters show as unavailable'
Check (@($h2 | Where-Object { $_.Status -eq 'unavailable' -and $_.Value -ne 'Not available on this PC' }).Count -eq 0) 'every unavailable reading uses the same clear label'

# warnings
Reset-Fake
$script:FAKE['Win32_OperatingSystem'] = @([pscustomobject]@{ Caption = 'Microsoft Windows 10 Pro'; BuildNumber = '19045'; TotalVisibleMemorySize = 8GB / 1KB; FreePhysicalMemory = 0.5GB / 1KB })
$script:FAKE['Win32_StartupCommand'] = @(1..14 | ForEach-Object { [pscustomobject]@{ Name = "App$_" } })
$script:FAKE['Win32_PerfFormattedData_PerfOS_Processor'] = @([pscustomobject]@{ Name = '_Total'; PercentProcessorTime = 91 })
function Test-LioOnBattery { $true }
$h3 = @(Get-LioHealth); $b3 = @{}; foreach ($x in $h3) { $b3[$x.Key] = $x }
Check ($b3['windows'].Status -eq 'warn' -and $b3['ram'].Status -eq 'warn' -and $b3['startup'].Status -eq 'warn' -and $b3['cpu'].Status -eq 'warn' -and $b3['battery'].Status -eq 'warn') 'Windows 10, full RAM, 14 startup apps, busy CPU and battery are warned'
Check ($b3['startup'].Value -match '14: .*, \.\.\.$') 'long startup list is shortened'
$bn = @(Get-LioBottlenecks $h3 @(@{ Level = 'warn'; Text = 'Fortnite frame cap: 60 FPS.' }, @{ Level = 'ok'; Text = 'fine' }))
Check ($bn.Count -eq 7 -and ($bn -join ' ') -match 'frame cap' -and ($bn -join ' ') -notmatch 'fine') "bottlenecks combine health and FPS warnings ($($bn.Count))"
function Test-LioOnBattery { $false }

# ---------------- network ----------------
$script:ADAPTERS = @()
function Get-NetAdapter { param([switch]$Physical, $ErrorAction) $script:ADAPTERS }
function Get-LioGateway { '192.168.1.1' }
$script:WIFI = @"
    Name                   : Wi-Fi
    Description            : Intel(R) Wi-Fi 6 AX201 160MHz
    State                  : connected
    Radio type             : 802.11ax
    Band                   : 2.4 GHz
    Channel                : 6
    Signal                 : 48%
"@
function Get-LioWifiText { $script:WIFI -split "`n" }
$script:ADAPTERS = @([pscustomobject]@{ Status = 'Up'; MediaType = 'Native 802.11'; InterfaceDescription = 'Intel(R) Wi-Fi 6 AX201 160MHz'; LinkSpeed = '286.8 Mbps' })
$ni = Get-LioNetworkInfo
Check ($ni.Type -eq 'Wi-Fi' -and $ni.Signal -eq 48 -and $ni.Band -eq '2.4 GHz' -and $ni.Radio -eq '802.11ax' -and $ni.Gateway -eq '192.168.1.1') "Wi-Fi read: $($ni.Type) $($ni.Signal)% $($ni.Band)"
$script:WIFI = "    Channel                : 44`n    Signal                 : 90%"
Check ((Get-LioNetworkInfo).Band -eq '5 GHz') 'band worked out from channel on older Windows'
$script:ADAPTERS += [pscustomobject]@{ Status = 'Up'; MediaType = '802.3'; InterfaceDescription = 'Realtek PCIe GbE'; LinkSpeed = '100 Mbps' }
$ne = Get-LioNetworkInfo
Check ($ne.Type -eq 'Ethernet' -and $ne.Signal -eq $null -and $ne.LinkSpeed -eq '100 Mbps') 'Ethernet wins when both are connected'
$script:ADAPTERS = @()
Check ((Get-LioNetworkInfo).Type -eq 'None') 'no connected adapter reported as None'

$script:PINGS = New-Object System.Collections.Queue
function Test-LioPing($Target) { if ($script:PINGS.Count) { $v = $script:PINGS.Dequeue(); if ($v -lt 0) { return $null }; return $v }; return $null }
foreach ($v in 20, 30, -1, 20, 30) { $script:PINGS.Enqueue($v) }
$m = Measure-LioLink '1.1.1.1' 5
Check ($m.Ok -and $m.Avg -eq 25 -and $m.Jitter -eq 10 -and $m.Loss -eq 20) "ping/jitter/loss: $($m.Avg) ms, $($m.Jitter) ms, $($m.Loss)%"
$m0 = Measure-LioLink '1.1.1.1' 3
Check (-not $m0.Ok -and $m0.Loss -eq 100) 'no replies -> not OK, 100% loss'

$wifiInfo = [pscustomobject]@{ Type = 'Wi-Fi'; Signal = 48; Band = '2.4 GHz'; LinkSpeed = '286 Mbps' }
$d = Get-LioNetworkDiagnosis $wifiInfo ([pscustomobject]@{ Ok = $true; Avg = 95; Jitter = 22; Loss = 5 }) ([pscustomobject]@{ Ok = $true; Avg = 14; Jitter = 18; Loss = 3 })
$pt = $d.Problems -join ' '; $ft = $d.Fixes -join ' '
Check ($pt -match 'High ping' -and $pt -match 'jitter 22' -and $pt -match 'Packet loss' -and $pt -match 'home network itself' -and $pt -match 'Weak Wi-Fi' -and $pt -match '2\.4 GHz') "diagnosis finds every problem: $pt"
Check ($ft -match 'Ethernet' -and $ft -match '5 GHz') 'diagnosis recommends Ethernet and 5 GHz'
$d2 = Get-LioNetworkDiagnosis ([pscustomobject]@{ Type = 'Ethernet'; LinkSpeed = '1 Gbps' }) ([pscustomobject]@{ Ok = $true; Avg = 30; Jitter = 20; Loss = 2 }) ([pscustomobject]@{ Ok = $true; Avg = 1; Jitter = 0; Loss = 0 })
Check (($d2.Problems -join ' ') -match 'past your router') 'router fine + internet loss -> blames the internet side'
$d3 = Get-LioNetworkDiagnosis ([pscustomobject]@{ Type = 'Ethernet'; LinkSpeed = '1 Gbps' }) ([pscustomobject]@{ Ok = $true; Avg = 18; Jitter = 2; Loss = 0 }) $null
Check ($d3.Problems -eq 'No connection problems found in this test.') 'healthy connection: no invented problems'
Check (-not (($d.Fixes + $d2.Fixes + $d.Problems) -join ' ' -match 'firewall|antivirus|Defender')) 'network advice never mentions turning off security'

# ---------------- update check ----------------
$script:WEB = $null; $script:WEBURL = $null
function Get-LioWebJson($Url) { $script:WEBURL = $Url; if ($script:WEB -is [scriptblock]) { & $script:WEB } else { $script:WEB } }
$okJson = { [pscustomobject]@{ app = 'Lio Tweaks Optimizer'; downloadPage = 'https://liostweaks.netlify.app/#/download'; latest = [pscustomobject]@{ version = '2.3.0'; tested = $true; released = '2026-12-01'; whatsNew = @('Faster scan', ('x' * 400)) } } }
$script:WEB = & $okJson
$u = Get-LioUpdateInfo
Check ($u.Ok -and $u.Current -eq $script:LioVersion -and $u.Latest -eq '2.3.0' -and $u.Newer -and $u.Released -eq '2026-12-01') "update found: $($u.Current) -> $($u.Latest)"
Check ($script:WEBURL -eq 'https://liostweaks.netlify.app/app-version.json') 'reads the Lio Tweaks website only'
Check ($u.WhatsNew.Count -eq 2 -and $u.WhatsNew[1].Length -eq 300) "what's new read and long lines cut"
$j = & $okJson; $j.latest.version = $script:LioVersion; $script:WEB = $j
Check (-not (Get-LioUpdateInfo).Newer) 'same version: up to date'
$j = & $okJson; $j.latest.version = '1.0.0'; $script:WEB = $j
Check ((Get-LioUpdateInfo).Ok -and -not (Get-LioUpdateInfo).Newer) 'older release on the site: not offered'
$j = & $okJson; $j.latest.tested = $false; $script:WEB = $j
Check (-not (Get-LioUpdateInfo).Ok) 'an untested release is never offered'
$j = & $okJson; $j.downloadPage = 'https://evil.example/download'; $script:WEB = $j
Check ((Get-LioUpdateInfo).Page -eq 'https://liostweaks.netlify.app/#/download') 'only ever opens a page on the Lio Tweaks website'
foreach ($bad in @($null, [pscustomobject]@{ app = 'Other'; latest = [pscustomobject]@{ version = '9.9.9'; tested = $true } }, [pscustomobject]@{ app = 'Lio Tweaks Optimizer'; latest = [pscustomobject]@{ version = '9.9.9; rm -rf'; tested = $true } })) {
    $script:WEB = $bad; Check (-not (Get-LioUpdateInfo).Ok) 'bad update information is rejected'
}
$script:WEB = { throw 'offline' }
$u = Get-LioUpdateInfo
Check (-not $u.Ok -and $u.Error -match 'internet') 'offline: clear message'

# ---------------- scans are READ-ONLY ----------------
$engAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../app/LioEngine.ps1'), [ref]$null, [ref]$null)
$fnDefs = @{}; foreach ($f in $engAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $fnDefs[$f.Name] = $f }
$badVerbs = 'Set', 'Remove', 'Clear', 'Copy', 'Move', 'Rename', 'Start', 'Stop', 'Restart', 'Enable', 'Disable', 'Register', 'Unregister', 'Install', 'Uninstall', 'Update', 'Out', 'Export', 'Add', 'Write', 'Save', 'Protect', 'Invoke', 'Checkpoint', 'Reset', 'Push', 'Send', 'New'
$okCmds = 'Start-Sleep', 'Invoke-LioNative', 'New-LioReading', 'New-Object', 'Invoke-RestMethod'   # Invoke-RestMethod: the update check's one read-only web request
$seen = @{}; $todo = New-Object System.Collections.Queue
foreach ($n in 'Get-LioHealth', 'Get-LioNetworkInfo', 'Measure-LioLink', 'Get-LioNetworkDiagnosis', 'Get-LioBottlenecks', 'Get-LioExplanation', 'Get-LioPresets', 'Get-LioUpdateInfo') { $todo.Enqueue($n) }
$violations = @()
while ($todo.Count) {
    $n = $todo.Dequeue(); if ($seen[$n]) { continue }; $seen[$n] = $true
    $f = $fnDefs[$n]; if (-not $f) { continue }
    foreach ($c in $f.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $cn = $c.GetCommandName(); if (-not $cn) { continue }
        if ($fnDefs.ContainsKey($cn)) { $todo.Enqueue($cn) }
        if ($cn -notin $okCmds -and ($cn -split '-')[0] -in $badVerbs) { $violations += "$n calls $cn" }
        if ($cn -eq 'Invoke-LioNative' -and $c.Extent.Text -notmatch "'netsh\.exe' @\('wlan', 'show'") { $violations += "$n runs $($c.Extent.Text)" }
    }
    foreach ($m in $f.FindAll({ $args[0] -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) { if ([string]$m.Member -in 'WriteAllText', 'Delete', 'SetValue', 'Kill', 'CloseMainWindow') { $violations += "$n calls .$($m.Member)()" } }
}
Check ($seen.Count -ge 12 -and $violations.Count -eq 0) ("Health and network scans are read-only ($($seen.Count) functions walked): " + ($violations -join '; '))

# ---------------- app window code: shared variables are never overwritten ----------------
# PowerShell variable names ignore case, so a loop variable $c silently replaces the colour table $C
# (this stopped the app from opening in the first real-Windows run). Every shared window variable must
# be assigned exactly once, and never used as a loop variable or function parameter.
$protected = [ordered]@{ C = 1; form = 1; tweaks = 1; rows = 1; list = 1; summary = 1; progress = 1; banner = 1; packInfo = 2; logDir = 1; logFile = 1; tip = 1; here = 1 }
function Get-LioVarUses($path) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
    $hits = @{}
    $add = { param($n, $what) $k = ($n -replace '^script:', '').ToLower(); $hits[$k] = @($hits[$k] | Where-Object { $_ }) + $what }
    foreach ($a in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
        $l = $a.Left; if ($l -is [System.Management.Automation.Language.ConvertExpressionAst]) { $l = $l.Child }
        if ($l -is [System.Management.Automation.Language.VariableExpressionAst]) { & $add $l.VariablePath.UserPath "line $($a.Extent.StartLineNumber) assign" }
    }
    foreach ($f in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.ForEachStatementAst] }, $true)) { & $add $f.Variable.VariablePath.UserPath "line $($f.Extent.StartLineNumber) foreach" }
    foreach ($pp in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.ParameterAst] }, $true)) { & $add $pp.Name.VariablePath.UserPath "line $($pp.Extent.StartLineNumber) parameter" }
    return $hits
}
function Test-LioVarUses($hits, $owner) {
    $bad = @()
    foreach ($n in $protected.Keys) {
        $h = @($hits[$n.ToLower()] | Where-Object { $_ })
        $max = if ($owner) { $protected[$n] } else { 0 }
        if ($h.Count -gt $max -or @($h | Where-Object { $_ -match 'foreach|parameter' }).Count) { $bad += "`$$n ($($h -join ', '))" }
    }
    return $bad
}
$bad = Test-LioVarUses (Get-LioVarUses (Join-Path $PSScriptRoot '../app/LioApp.ps1')) $true
Check ($bad.Count -eq 0) "LioApp.ps1 never overwrites shared window variables: $($bad -join '; ')"
$bad = Test-LioVarUses (Get-LioVarUses (Join-Path $PSScriptRoot '../app/LioControlCenter.ps1')) $false
Check ($bad.Count -eq 0) "LioControlCenter.ps1 never overwrites the app's shared window variables: $($bad -join '; ')"
# the check really catches the bug that broke the first Windows run
$tmp = Join-Path $root 'bad.ps1'; Set-Content $tmp "`$C = @{ Red = 1 }`nforeach (`$c in @(1, 2)) { }"
Check ((Test-LioVarUses (Get-LioVarUses $tmp) $true) -match '^\$C ') 'the check catches a loop variable $c overwriting $C'

Write-Host ""
Write-Host "PASSED $script:passes  FAILED $script:fails"
Remove-Item $root -Recurse -Force
if ($script:fails) { exit 1 }
