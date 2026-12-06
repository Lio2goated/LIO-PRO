<#
  LIO TWEAKS - REAL WINDOWS TEST (run as administrator in Windows PowerShell 5.1)
    powershell -NoProfile -ExecutionPolicy Bypass -File test-windows.ps1 -AppDir "<extracted pack>\app" -Out results.txt

  Uses the REAL Windows registry, powercfg, display, network and file system.
  Every "Applied" result is checked again with separate Windows APIs (not the app's own code),
  and after Undo every touched setting must be byte-for-byte what it was before.
  WARNING: this really changes the PC it runs on (then undoes it). THROWAWAY MACHINES ONLY: it refuses to start unless
  it is in Windows Sandbox (type SANDBOX) or started with -ThrowawayMachine on a disposable virtual machine (type
  THIS-PC-IS-DISPOSABLE or pass it with -ConfirmPhrase). Never run it on an everyday PC; never start it automatically.
#>
param([Parameter(Mandatory)][string]$AppDir, [string]$Out = 'lio-windows-test.txt', [switch]$ThrowawayMachine, [string]$ConfirmPhrase)
# ---------- refuse unless this is an isolated machine (before anything is read or changed) ----------
# THIS TEST REALLY CHANGES WINDOWS: registry, power plans, DNS, network adapters, restore points, Fortnite settings, local
# test accounts. Never run it on an everyday PC, and never start it automatically. It runs only in Windows Sandbox
# (after typing SANDBOX) or on a disposable virtual machine started with -ThrowawayMachine (after typing
# THIS-PC-IS-DISPOSABLE, or passing it with -ConfirmPhrase, as the throwaway GitHub Actions runners do).
. (Join-Path $PSScriptRoot 'lib/IsolationGuard.ps1')
if (-not (Test-VoidIsWindows)) { [Console]::Error.WriteLine('REFUSED: test-windows.ps1 only runs on Windows (Windows Sandbox or a disposable virtual machine). Nothing was changed.'); exit 2 }
$guard = Confirm-VoidIsolated -Purpose 'test-windows.ps1' -Identity ([Security.Principal.WindowsIdentity]::GetCurrent()) -ThrowawayMachine:$ThrowawayMachine -ConfirmPhrase $ConfirmPhrase -Ask {
    param($want) Read-Host "WARNING: this test really changes this PC's Windows settings. Run it only on a throwaway machine. Type $want to continue"
}
if (-not $guard.Allowed) { [Console]::Error.WriteLine("REFUSED: $($guard.Reason). Nothing was changed."); exit 2 }
$ErrorActionPreference = 'Stop'
$script:Lines = New-Object System.Collections.Generic.List[string]
$script:Fails = 0; $script:Passes = 0
function Say($t) { $script:Lines.Add($t); Write-Host $t }
function Check($ok, $msg) { if ($ok) { $script:Passes++; Say "  PASS  $msg" } else { $script:Fails++; Say "  FAIL  $msg" } }
function Save-Out { $script:Lines | Set-Content -Path $Out -Encoding UTF8 }
$engine = Join-Path $AppDir 'LioEngine.ps1'

# ---------- independent readers (do NOT use the app's functions) ----------
function Open-RealKey($Scope, $Sid, $Sub) {
    $base = if ($Scope -eq 'User') { [Microsoft.Win32.Registry]::Users.OpenSubKey("$Sid\$Sub") } else { [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($Sub) }
    return $base
}
function Read-Real($Scope, $Sid, $Sub, $Name) {
    $k = Open-RealKey $Scope $Sid $Sub
    if (-not $k) { return '<missing>' }
    try {
        if ($k.GetValueNames() -notcontains $Name) { return '<missing>' }
        $kind = $k.GetValueKind($Name); $v = $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        if ($kind -eq 'DWord') { $v = [uint32]([int64]$v -band 0xFFFFFFFFL) }
        return "${kind}:$v"
    } finally { $k.Close() }
}
function Get-RealActivePlan { $o = (powercfg /getactivescheme) -join ' '; if ($o -match '[0-9a-f]{8}-[0-9a-f-]{27}') { return $Matches[0] } }
function Get-RealUsb($plan) { $o = (powercfg /query $plan 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226) -join "`n"; $h = @([regex]::Matches($o, '0x([0-9a-f]{8})') | ForEach-Object { $_.Groups[1].Value }); if ($h.Count -ge 2) { return "$($h[-2])/$($h[-1])" } return 'n/a' }

function Get-Snapshot($Sid, $Profile, $Catalog) {
    $s = [ordered]@{}
    foreach ($t in $Catalog) { foreach ($r in @($t.Reg)) { if ($r) { $s["reg:$($r[0]):$($r[1])\$($r[2])"] = Read-Real $r[0] $Sid $r[1] $r[2] } } }
    foreach ($sub in 'Control Panel\Accessibility\StickyKeys', 'Control Panel\Accessibility\Keyboard Response', 'Control Panel\Accessibility\ToggleKeys') { $s["reg:User:$sub\Flags"] = Read-Real 'User' $Sid $sub 'Flags' }
    $dx = 'Software\Microsoft\DirectX\UserGpuPreferences'
    $k = Open-RealKey 'User' $Sid $dx
    if ($k) { foreach ($n in $k.GetValueNames()) { $s["reg:User:$dx\$n"] = Read-Real 'User' $Sid $dx $n }; $k.Close() } else { $s["reg:User:$dx"] = '<missing>' }
    $s['reg:Machine:SystemRestoreFreq'] = Read-Real 'Machine' $null 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'SystemRestorePointCreationFrequency'
    $s['power:active'] = Get-RealActivePlan
    $s['power:plans'] = ((powercfg /list) -join ' ' | Select-String -AllMatches '[0-9a-f]{8}-[0-9a-f-]{27}').Matches.Value | Sort-Object | Out-String
    $s['power:usb'] = Get-RealUsb $s['power:active']
    try { $s['power:overlay'] = [LioNative]::GetOverlay() } catch { $s['power:overlay'] = 'n/a' }
    foreach ($a in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')) {
        try { $s["nic:$($a.Name)"] = [string](Get-NetAdapterPowerManagement -Name $a.Name -ErrorAction Stop).AllowComputerToTurnOffDevice } catch { $s["nic:$($a.Name)"] = 'n/a' }
        $s["dns-static:$($a.Name)"] = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)" -Name NameServer -ErrorAction SilentlyContinue).NameServer
        $s["nic-pnp:$($a.Name)"] = Read-Real 'Machine' $null "SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}\$(@(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' -and [string]$_.GetValue('NetCfgInstanceId') -eq [string]$a.InterfaceGuid } | Select-Object -First 1).PSChildName)" 'PnPCapabilities'
    }
    foreach ($v in @(Get-CimInstance Win32_VideoController)) { $s["display:$($v.Name)"] = "$($v.CurrentRefreshRate)Hz" }
    try { foreach ($d in @(Get-LioDisplays)) { $s["display-mode:$($d.Device)"] = "$($d.Width)x$($d.Height)@$($d.CurrentHz)Hz" } } catch { $s['display-mode'] = 'n/a' }   # Lio must never change these
    $ini = Join-Path $Profile 'AppData\Local\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini'
    $s['fortnite:ini'] = if (Test-Path $ini) { (Get-FileHash $ini).Hash } else { '<missing>' }
    return $s
}
function Compare-Snapshot($a, $b, $label) {
    $diff = @()
    foreach ($k in ($a.Keys + $b.Keys | Select-Object -Unique)) { if ([string]$a[$k] -ne [string]$b[$k]) { $diff += "$k : before=[$($a[$k])] after=[$($b[$k])]" } }
    Check ($diff.Count -eq 0) "$label - every setting identical to before ($($a.Count) settings compared)"
    foreach ($d in $diff) { Say "        DIFF $d" }
}

# Independent proof that an "Applied" tweak is really in effect
function Test-ReallyApplied($t, $Sid, $Profile, $FnExe) {
    switch ($t.Id) {
        'refresh-rate' { return $false }   # check only: Lio never applies it, so an 'Applied' result here is a defect
        'power-plan' { $act = Get-RealActivePlan; $name = (powercfg /getactivescheme) -join ' '; return ($name -match 'Void Gaming Tweaks Performance' -or $act -in '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', 'e9a42b02-d5df-448d-aa00-03f14749eb61' -or ([LioNative]::GetOverlay() -eq 'ded574b5-45a0-4f42-8737-46345c09c238')) }
        'usb-suspend' { return ((Get-RealUsb (Get-RealActivePlan)) -eq '00000000/00000000') }
        'windowed-opt' { return ((Read-Real 'User' $Sid 'Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings') -match 'SwapEffectUpgradeEnable=1') }
        'fortnite-gpu' { return ((Read-Real 'User' $Sid 'Software\Microsoft\DirectX\UserGpuPreferences' $FnExe) -match 'GpuPreference=2;') }
        'fortnite-settings' { $c = Get-Content (Join-Path $Profile 'AppData\Local\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini'); return ($c -contains 'bUseVSync=False' -and $c -contains 'bMotionBlur=False') }
        'accessibility-popups' { foreach ($sub in 'StickyKeys', 'Keyboard Response', 'ToggleKeys') { $v = Read-Real 'User' $Sid "Control Panel\Accessibility\$sub" 'Flags'; if ($v -eq '<missing>' -or ([int]($v -replace '^.*:') -band 4)) { return $false } }; return $true }
        'nic-power' {
            # The checkbox is saved now and Windows uses it after restart: read the saved value directly
            $cls = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}')
            $guids = @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | Where-Object { try { (Get-NetAdapterPowerManagement -Name $_.Name -ErrorAction Stop).AllowComputerToTurnOffDevice -ne 'Unsupported' } catch { $false } } | ForEach-Object { [string]$_.InterfaceGuid })
            foreach ($n in $cls.GetSubKeyNames()) { if ($n -notmatch '^\d{4}$') { continue }; try { $k = $cls.OpenSubKey($n) } catch { continue }; if ($k -and $guids -contains [string]$k.GetValue('NetCfgInstanceId')) { if (([int]$k.GetValue('PnPCapabilities', 0) -band 0x10) -eq 0) { return $false } } }
            return $true
        }
        'dns-cloudflare' { return (@(Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | ForEach-Object { try { (@((Get-DnsClientServerAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses) -join ',') } catch { 'no-ipv4' } } | Where-Object { $_ -ne 'no-ipv4' -and $_ -ne '1.1.1.1,1.0.0.1' }).Count -eq 0) }
        { $_ -in 'temp-clean', 'flush-dns' } { return $true }
        default {
            foreach ($r in @($t.Reg)) {
                $want = if ($r[3] -eq 'DWord') { "DWord:$([uint32]([int64]$r[4] -band 0xFFFFFFFFL))" } else { "String:$($r[4])" }
                if ((Read-Real $r[0] $Sid $r[1] $r[2]) -ne $want) { return $false }
            }
            return $true
        }
    }
}

function Invoke-Fresh([string]$Code, [switch]$KeepLock) {
    # Runs code in a brand-new PowerShell process, like a user opening the app again later. Like the app, the new process
    # opens a session (takes this account's lock), so this test process lets go of its own lock while the child runs.
    $f = Join-Path $env:TEMP ("lio-fresh-" + [guid]::NewGuid() + '.ps1')
    $open = "`$script:LioInitReal = `${function:Initialize-LioContext}`nfunction Initialize-LioContext { & `$script:LioInitReal; `$script:FreshSession = Open-LioSession 60; if (`$script:FreshSession.State -eq 'Locked') { 'SESSION=Locked' } }`n"
    Set-Content -Path $f -Encoding UTF8 -Value (". '$engine'`n`$ErrorActionPreference='Stop'`n" + $open + $Code)
    $held = (-not $KeepLock) -and (Test-LioBackupLockHeld)
    if ($held) { Close-LioSession }
    try { $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f 2>&1 }
    finally {
        Remove-Item $f -Force
        if ($held) { $s = Open-LioSession 60; if (-not $s.Ok) { Say "        (this test process reopened its session as $($s.State): $($s.Problem))" } }
    }
    return ($o | Out-String)
}

function New-FakeFortnite($Profile, [switch]$Utf16) {
    $inst = 'C:\LioTestGames\Fortnite'; $exeDir = Join-Path $inst 'FortniteGame\Binaries\Win64'
    New-Item -ItemType Directory $exeDir -Force | Out-Null
    $exe = Join-Path $exeDir 'FortniteClient-Win64-Shipping.exe'; Set-Content $exe 'placeholder'
    $man = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'; New-Item -ItemType Directory $man -Force | Out-Null
    @{ AppName = 'Fortnite'; DisplayName = 'Fortnite'; InstallLocation = $inst } | ConvertTo-Json | Set-Content (Join-Path $man 'LIOTEST.item')
    $cfgDir = Join-Path $Profile 'AppData\Local\FortniteGame\Saved\Config\WindowsClient'; New-Item -ItemType Directory $cfgDir -Force | Out-Null
    $ini = "[/Script/FortniteGame.FortGameUserSettings]`r`nbUseVSync=True`r`nbMotionBlur=True`r`nFrameRateLimit=60.000000`r`nPreferredRHI=dx12`r`n[ScalabilityGroups]`r`nsg.ShadowQuality=3`r`nsg.TextureQuality=3`r`nsg.PostProcessQuality=3`r`nsg.EffectsQuality=3`r`n"
    $enc = if ($Utf16) { New-Object System.Text.UnicodeEncoding($false, $true) } else { New-Object System.Text.UTF8Encoding($false) }
    [IO.File]::WriteAllText((Join-Path $cfgDir 'GameUserSettings.ini'), $ini, $enc)
    return $exe
}
function Remove-FakeFortnite($Profile) {
    Remove-Item 'C:\LioTestGames' -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests\LIOTEST.item') -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $Profile 'AppData\Local\FortniteGame') -Recurse -Force -ErrorAction SilentlyContinue
}

# =====================================================================
try {
    $os = Get-CimInstance Win32_OperatingSystem
    Say "LIO TWEAKS REAL WINDOWS TEST - $($os.Caption) build $($os.BuildNumber) - PowerShell $($PSVersionTable.PSVersion) - $(Get-Date -Format s)"
    Say "Machine: $((Get-CimInstance Win32_ComputerSystem).Model); battery: $(@(Get-CimInstance Win32_Battery).Count); displays: $((@(Get-CimInstance Win32_VideoController) | % { "$($_.Name) $($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) $($_.CurrentRefreshRate)Hz" }) -join '; ')"
    Say "Adapters: $((@(Get-NetAdapter -Physical -ErrorAction SilentlyContinue) | % { "$($_.Name) [$($_.InterfaceDescription)] $($_.Status)" }) -join '; ')"
    Remove-Item (Join-Path $env:ProgramData 'LioTweaks') -Recurse -Force -ErrorAction SilentlyContinue

    . $engine
    $ErrorActionPreference = 'Stop'
    Initialize-LioNative

    # ---------------- 1. Account detection ----------------
    Say ''; Say '[1] Account + admin detection'
    Initialize-LioContext
    $sess = Open-LioSession
    Check ($sess.Ok -and (Test-LioBackupLockHeld)) "session opened: account lock taken, folder protected and checked ($($sess.State) $($sess.Problem))"
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    Check (Test-LioAdmin) 'running as administrator is detected'
    Check ($script:Ctx.Sid -eq $me) "player account = desktop owner ($($script:Ctx.UserName))"
    Check ($script:Ctx.ProfilePath -and (Test-Path $script:Ctx.ProfilePath)) "profile folder found ($($script:Ctx.ProfilePath))"
    Check ($script:BackupFile -match [regex]::Escape($me)) 'backup file is per-account'
    $sid = $script:Ctx.Sid; $prof = $script:Ctx.ProfilePath

    # ---------------- 2. Native Windows calls ----------------
    Say ''; Say '[2] Native Windows calls'
    $disp = @(Get-LioDisplays)
    Check ($disp.Count -ge 1) ("display read: " + (($disp | % { "$($_.Device) $($_.Width)x$($_.Height) $($_.CurrentHz)Hz max $($_.MaxHz)Hz" }) -join '; '))
    Check (-not (Get-Command Set-LioDisplayHz -ErrorAction SilentlyContinue) -and -not ([LioNative].GetMethod('SetFrequency'))) 'no display-mode change function exists in the engine (read-only display access)'
    $ov = Get-LioPowerOverlay
    Say "        power mode API: current overlay = $ov; Modern Standby = $(Test-LioModernStandby)"
    if ($ov) {
        $ok1 = Set-LioPowerOverlay 'ded574b5-45a0-4f42-8737-46345c09c238'; $now = Get-LioPowerOverlay
        [void](Set-LioPowerOverlay $ov); $back = Get-LioPowerOverlay
        Check ($back -eq $ov) "power mode API: set to Best performance -> read '$now' (accepted: $ok1) -> restored '$back'"
    }

    # ---------------- 3. Full optimization (same account, Fortnite installed) ----------------
    Say ''; Say '[3] ULTIMATE OPTIMIZATION - same account, Fortnite installed (UTF-16 settings file)'
    $fnExe = New-FakeFortnite $prof -Utf16
    $catalog = Get-LioCatalog
    $before = Get-Snapshot $sid $prof $catalog
    $tw = Get-LioTweaks @('fps', 'input', 'network')
    ($tw | Where-Object Id -eq 'dns-cloudflare').Selected = $true
    Invoke-LioScan $tw
    foreach ($t in $tw) { Say ("        scan  {0,-24} {1,-11} {2}" -f $t.Id, $t.State, $t.Detail) }
    Check (@($tw | Where-Object State -eq 'Unknown').Count -eq 0) 'every tweak could be checked'
    $rp = New-LioRestorePoint; Say "        restore point: $($rp.Ok) - $($rp.Detail)"
    Check ((Read-Real 'Machine' $null 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'SystemRestorePointCreationFrequency') -eq $before['reg:Machine:SystemRestoreFreq']) 'restore-point frequency setting never changed (Windows'' once-a-day limit is respected)'
    $dispBefore = @(Get-LioDisplays | ForEach-Object { "$($_.Device) $($_.Width)x$($_.Height)@$($_.CurrentHz)" }) -join '; '
    $sum = Invoke-LioApply $tw $null
    foreach ($t in $tw) { Say ("        apply {0,-24} {1,-8} {2}" -f $t.Id, $t.Result, $t.Detail) }
    $dispAfter = @(Get-LioDisplays | ForEach-Object { "$($_.Device) $($_.Width)x$($_.Height)@$($_.CurrentHz)" }) -join '; '
    Check ($dispAfter -eq $dispBefore -and ($tw | Where-Object Id -eq 'refresh-rate').Result -ne 'Applied') "Optimize did not change any display mode ($dispBefore -> $dispAfter)"
    Say "        summary: applied $($sum.Applied), optimal $($sum.Optimal), skipped $($sum.Skipped), failed $($sum.Failed), restart $($sum.Restart)"
    foreach ($t in @($tw | Where-Object Result -eq 'Applied')) { Check (Test-ReallyApplied $t $sid $prof $fnExe) "$($t.Id): Applied AND independently confirmed in Windows" }
    foreach ($t in @($tw | Where-Object Result -eq 'Failed')) { Check ($t.Detail.Length -gt 15) "$($t.Id): failure has an explanation -> $($t.Detail)" }
    $platformFails = @($tw | Where-Object Result -eq 'Failed' | ForEach-Object Id)
    Say "        NOTE: failed on this machine (expected only for things this VM can't do): $($platformFails -join ', ')" 
    Check (@($tw | Where-Object { $_.Selected -and -not $_.Result }).Count -eq 0) 'every selected tweak got a result'
    $ini = Join-Path $prof 'AppData\Local\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini'
    $bytes = [IO.File]::ReadAllBytes($ini)
    Check ($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) 'Fortnite file kept its UTF-16 encoding'
    Check ((Get-Content $ini) -contains 'PreferredRHI=dx12' -and (Get-Content $ini) -contains 'sg.TextureQuality=3') 'Fortnite: rendering mode and textures untouched (Smooth preset)'
    Check (-not (Read-Real 'User' $sid 'Software\Microsoft\GameBar' 'AutoGameModeEnabled').StartsWith('<')) 'per-user settings written to HKEY_USERS\<player SID>'
    if ($sum.Restart) { Check (@(Get-LioRestartPending).Count -ge 1) "restart reminder saved: $((Get-LioRestartPending) -join ', ')" }
    # Exact values (type and value) for the four changes the 2026-12-06 review found without apply checks, read independently
    $exact = @(
        @('visual-effects', 'User', 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'EnableTransparency', 'DWord', '0'), @('visual-effects', 'User', 'Control Panel\Desktop\WindowMetrics', 'MinAnimate', 'String', '0'),
        @('visual-effects', 'User', 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced', 'TaskbarAnimations', 'DWord', '0'), @('visual-effects', 'User', 'Control Panel\Desktop', 'MenuShowDelay', 'String', '100'),
        @('windows-tips', 'User', 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SubscribedContent-338389Enabled', 'DWord', '0'), @('windows-tips', 'User', 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SystemPaneSuggestionsEnabled', 'DWord', '0'),
        @('windows-tips', 'User', 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager', 'SoftLandingEnabled', 'DWord', '0'), @('windows-tips', 'User', 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement', 'ScoobeSystemSettingEnabled', 'DWord', '0'),
        @('keyboard-repeat', 'User', 'Control Panel\Keyboard', 'KeyboardDelay', 'String', '0'), @('keyboard-repeat', 'User', 'Control Panel\Keyboard', 'KeyboardSpeed', 'String', '31'),
        @('delivery-optimization', 'Machine', 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization', 'DODownloadMode', 'DWord', '0'))
    foreach ($x in $exact) {
        $t = $tw | Where-Object Id -eq $x[0]
        if ($t.Result -notin 'Applied', 'Optimal') { continue }
        $found = Read-Real $x[1] $(if ($x[1] -eq 'User') { $sid } else { $null }) $x[2] $x[3]
        Check ($found -eq "$($x[4]):$($x[5])") "$($x[0]): $($x[3]) is exactly $($x[4]) $($x[5]) (found $found)"
    }

    Say ''; Say '[4] Re-scan and second run (nothing should be applied twice)'
    $tw2 = Get-LioTweaks @('fps', 'input', 'network'); ($tw2 | Where-Object Id -eq 'dns-cloudflare').Selected = $true
    Invoke-LioScan $tw2
    foreach ($t in @($tw | Where-Object Result -eq 'Applied' | Where-Object { $_.Id -notin 'temp-clean', 'flush-dns' })) {
        $s2 = ($tw2 | Where-Object Id -eq $t.Id).State
        Check ($s2 -eq 'Optimal') "$($t.Id): shows Already optimal after applying (state $s2)"
    }
    $plansBefore = ((powercfg /list) -join ' ' | Select-String -AllMatches 'GUID').Matches.Count
    $sum2 = Invoke-LioApply $tw2 $null
    $plansAfter = ((powercfg /list) -join ' ' | Select-String -AllMatches 'GUID').Matches.Count
    $new2 = @($tw2 | Where-Object { $_.Result -eq 'Failed' -and $_.Id -notin $platformFails } | ForEach-Object Id)
    Check ($new2.Count -eq 0) "second run: no new failures (applied $($sum2.Applied), optimal $($sum2.Optimal)) $($new2 -join ',')"
    Check ($plansBefore -eq $plansAfter) 'second run: no duplicate power plans'

    Say ''; Say '[5] UNDO ALL in a NEW PowerShell process (like reopening the app later)'
    $undoOut = Invoke-Fresh @'
Initialize-LioContext
$all = Get-LioTweaks @('fps','input','network')
$s = Invoke-LioUndo $all $null
foreach ($t in $all) { if ($t.Result) { "        undo  {0,-24} {1,-8} {2}" -f $t.Id, $t.Result, $t.Detail } }
"        UNDO restored=$($s.Restored) failed=$($s.Failed)"
'@
    $undoOut.Trim() -split "`r?`n" | ForEach-Object { Say $_ }
    Check ($undoOut -match 'failed=0') 'undo: no failures'
    $after = Get-Snapshot $sid $prof $catalog
    Compare-Snapshot $before $after 'after Undo All'
    $bf = Join-Path $script:LioRoot "backup-$sid.json"
    $bfr = Read-LioBackupFile $bf
    Check ($bfr.State -eq 'Ok' -and @($bfr.Entries.Keys | Where-Object { $_ -ne '_createdKeys' }).Count -eq 0) "after a full undo the backup is kept as a valid empty file, never deleted ($($bfr.State) $($bfr.Problem))"
    Check (Test-Path "$bf.bak") 'previous backup version kept as .bak after a full undo'


    # ---------------- 5b. An old refresh-rate entry is guidance only on real Windows ----------------
    Say ''; Say '[5b] Old refresh-rate backup entry: Undo shows steps, changes nothing, keeps it until confirmed'
    $d0 = @(Get-LioDisplays)
    if (-not $d0.Count) { Say '        NOT TESTED: no display could be read' }
    else {
        Read-LioBackup
        $script:Backup['refresh-rate'] = @{ Type = 'refresh'; Displays = @(@{ Device = $d0[0].Device; Hz = $d0[0].CurrentHz }) }; Save-LioBackup   # the rate it has now, so nothing could change even by mistake
        $modes0 = @($d0 | ForEach-Object { "$($_.Device) $($_.Width)x$($_.Height)@$($_.CurrentHz)" }) -join '; '
        $o = Invoke-Fresh "Initialize-LioContext; `$t = Get-LioTweaks @('fps') | Where-Object Id -eq 'refresh-rate'; `$s = Invoke-LioUndo @(`$t) `$null; 'RESULT=' + `$t.Result + ' MANUAL=' + `$s.Manual"
        $modes1 = @(Get-LioDisplays | ForEach-Object { "$($_.Device) $($_.Width)x$($_.Height)@$($_.CurrentHz)" }) -join '; '
        Read-LioBackup
        Check ($o -match 'RESULT=Manual' -and $o -match 'MANUAL=1' -and $modes1 -eq $modes0 -and (Get-LioBackupEntry 'refresh-rate')) "Undo: needs you, no display change, entry kept ($(($o -split "`n" | Select-String 'RESULT=') -join ''))"
        $o = Invoke-Fresh "Initialize-LioContext; `$r = Confirm-LioManualUndo 'refresh-rate'; 'CONFIRM=' + `$r.Ok"
        Read-LioBackup
        Check ($o -match 'CONFIRM=True' -and -not (Get-LioBackupEntry 'refresh-rate') -and (@(Get-LioDisplays | ForEach-Object { "$($_.Device) $($_.Width)x$($_.Height)@$($_.CurrentHz)" }) -join '; ') -eq $modes0) 'confirm clears only the record; display unchanged'
    }

    # ---------------- 6. Fortnite NOT installed ----------------
    Say ''; Say '[6] Fortnite not installed'
    Remove-FakeFortnite $prof
    Read-LioBackup
    $tw3 = Get-LioTweaks @('fps'); Invoke-LioScan $tw3
    $g = $tw3 | Where-Object Id -eq 'fortnite-gpu'; $f = $tw3 | Where-Object Id -eq 'fortnite-settings'
    Check ($g.State -eq 'Unsupported' -and -not $g.Selected) "fortnite-gpu: Not available + unticked ($($g.Detail))"
    Check ($f.State -eq 'Unsupported' -and -not $f.Selected) "fortnite-settings: Not available + unticked ($($f.Detail))"
    $f.Selected = $true; $g.Selected = $true   # even if a user ticks them anyway
    $s3 = Invoke-LioApply $tw3 $null
    Check ($g.Result -eq 'Skipped' -and $f.Result -eq 'Skipped') 'ticked anyway -> Skipped, not an error'
    $new3 = @($tw3 | Where-Object { $_.Result -eq 'Failed' -and $_.Id -notin $platformFails } | ForEach-Object Id)
    Check ($new3.Count -eq 0) "no new failures without Fortnite (applied $($s3.Applied)) $($new3 -join ',')"
    [void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null)

    # ---------------- 7. Blocked settings must be reported as Failed ----------------
    Say ''; Say '[7] Blocked settings (permission denied) are reported as Failed with a reason'
    $gbSub = "$sid\Software\Microsoft\GameBar"
    if (-not [Microsoft.Win32.Registry]::Users.OpenSubKey($gbSub)) { [void][Microsoft.Win32.Registry]::Users.CreateSubKey($gbSub) }
    $rk = [Microsoft.Win32.Registry]::Users.OpenSubKey($gbSub, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]'ChangePermissions,ReadPermissions')
    $acl = $rk.GetAccessControl()
    $deny = New-Object System.Security.AccessControl.RegistryAccessRule('Everyone', 'SetValue', 'Deny')
    $acl.AddAccessRule($deny); $rk.SetAccessControl($acl)
    $tw4 = Get-LioTweaks @('fps'); Invoke-LioScan $tw4; [void](Invoke-LioApply $tw4 $null)
    $gm = $tw4 | Where-Object Id -eq 'game-mode'
    Check ($gm.Result -eq 'Failed') "game-mode: blocked write reported as Failed -> $($gm.Detail)"
    Check ($gm.Result -ne 'Applied') 'blocked write is NEVER reported as Applied'
    $acl = $rk.GetAccessControl(); [void]$acl.RemoveAccessRule($deny); $rk.SetAccessControl($acl); $rk.Close()
    Check ((Invoke-Fresh "Initialize-LioContext; Set-LioReg (Get-LioUserPath 'Software\Microsoft\GameBar') 'LioAclProbe' 'DWord' 1; Remove-LioReg (Get-LioUserPath 'Software\Microsoft\GameBar') 'LioAclProbe'; 'WRITE-OK'") -match 'WRITE-OK') 'permission restored after the blocked test'
    $u4 = Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null
    Check ($u4.Failed -eq 0) 'undo after the blocked test works'

    # ---------------- 8. Different Windows account (standard user, admin typed the password) ----------------
    Say ''; Say '[8] Different account: player is a standard user, admin approved the prompt'
    $pw = ConvertTo-SecureString ('Lio!' + [guid]::NewGuid().ToString('N').Substring(0, 12)) -AsPlainText -Force
    $user = New-LocalUser -Name 'liogamer' -Password $pw -AccountNeverExpires -Description 'Lio Tweaks test'
    $gsid = $user.SID.Value
    $gprof = 'C:\LioTestProfiles\liogamer'; New-Item -ItemType Directory $gprof -Force | Out-Null
    Copy-Item 'C:\Users\Default\NTUSER.DAT' (Join-Path $gprof 'NTUSER.DAT') -Force
    & reg.exe load "HKU\$gsid" (Join-Path $gprof 'NTUSER.DAT') | Out-Null
    try {
        $adminBefore = Get-Snapshot $sid $prof $catalog
        $gBefore = Get-Snapshot $gsid $gprof $catalog
        $script:Ctx.Sid = $gsid; $script:Ctx.ProfilePath = $gprof; $script:Ctx.SameUser = $false; $script:Ctx.UserName = 'liogamer'
        $script:BackupFile = Join-Path $script:LioRoot "backup-$gsid.json"; Read-LioBackup
        $tw5 = Get-LioTweaks @('input'); Invoke-LioScan $tw5; $s5 = Invoke-LioApply $tw5 $null
        foreach ($t in $tw5) { Say ("        apply {0,-24} {1,-8} {2}" -f $t.Id, $t.Result, $t.Detail) }
        Check ((Read-Real 'User' $gsid 'Control Panel\Mouse' 'MouseSpeed') -eq 'String:0') "mouse setting landed in the PLAYER's account ($gsid)"
        Check ((Read-Real 'User' $gsid 'System\GameConfigStore' 'GameDVR_Enabled') -eq 'DWord:0') "Game DVR setting landed in the PLAYER's account"
        Check ((Read-Real 'User' $sid 'Control Panel\Mouse' 'MouseSpeed') -eq $adminBefore['reg:User:Control Panel\Mouse\MouseSpeed']) "admin's own mouse setting NOT changed"
        Check ((Read-Real 'User' $sid 'System\GameConfigStore' 'GameDVR_Enabled') -eq $adminBefore['reg:User:System\GameConfigStore\GameDVR_Enabled']) "admin's own Game DVR NOT changed"
        Check ($s5.Restart) 'other-account changes ask for restart/sign-in'
        Check (Test-Path (Join-Path $script:LioRoot "backup-$gsid.json")) "player's backup kept separately"
        $u5 = Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null
        Check ($u5.Failed -eq 0) "player undo: no failures ($($u5.Restored) restored)"
        $gAfter = Get-Snapshot $gsid $gprof $catalog
        $gB = [ordered]@{}; $gA = [ordered]@{}; foreach ($k in $gBefore.Keys) { if ($k -like 'reg:User:*') { $gB[$k] = $gBefore[$k]; $gA[$k] = $gAfter[$k] } }
        Compare-Snapshot $gB $gA "player's account after Undo"
    } finally {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers(); Start-Sleep 1
        & reg.exe unload "HKU\$gsid" | Out-Null
    }

    # Standard (non-admin) user launching the app: must refuse clearly, not crash
    Say ''; Say '[9] Standard user without admin rights'
    $probe = Join-Path 'C:\LioTestProfiles' 'probe.ps1'
    Set-Content $probe -Encoding UTF8 -Value ". '$engine'; if (Test-LioAdmin) { 'ADMIN' } else { 'NOT-ADMIN' }; try { Set-Content -Path (Join-Path `$env:ProgramData 'LioTweaks\evil.txt') -Value x -ErrorAction Stop; 'WRITE-OK' } catch { 'WRITE-DENIED' }; try { Add-Content -Path (Join-Path `$env:ProgramData 'LioTweaks\backup-$sid.json') -Value x -ErrorAction Stop; 'BACKUP-EDITED' } catch { 'BACKUP-DENIED' }"
    Get-Acl 'C:\LioTestProfiles' | Out-Null
    $acl = Get-Acl 'C:\LioTestProfiles'; $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule('Users', 'ReadAndExecute,Write', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))); Set-Acl 'C:\LioTestProfiles' $acl
    $acl2 = Get-Acl $AppDir; $acl2.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule('Users', 'ReadAndExecute', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))); Set-Acl $AppDir $acl2
    try {
        $cred = New-Object System.Management.Automation.PSCredential('liogamer', $pw)
        $outFile = 'C:\LioTestProfiles\std.txt'
        $p = Start-Process powershell.exe -Credential $cred -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "& { . '$probe' | Set-Content '$outFile'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File '$(Join-Path $AppDir 'LioApp.ps1')' -NoElevate -SelfTest | Add-Content '$outFile'; Add-Content '$outFile' ('EXIT ' + `$LASTEXITCODE) }") -WorkingDirectory 'C:\LioTestProfiles' -PassThru -Wait -WindowStyle Hidden -LoadUserProfile
        $std = Get-Content $outFile -Raw
        Say "        standard user output: $($std -replace "`r?`n", ' | ')"
        Check ($std -match 'NOT-ADMIN') 'standard user is detected as not admin'
        Check ($std -match 'WRITE-DENIED') "standard user cannot add files to C:\ProgramData\LioTweaks"
        Check ($std -match 'BACKUP-DENIED') 'standard user cannot edit the backups Undo uses'
        Check ($std -match 'needs administrator' -and $std -match 'EXIT 2') 'app refuses with a clear message (exit code 2), no crash'
    } catch { Check $false "could not run as standard user: $($_.Exception.Message)" }
    Remove-LocalUser -Name 'liogamer' -ErrorAction SilentlyContinue


    # ---------------- 10. Cleanup only touches Lio Tweaks' own files; security checks ----------------
    Say ''; Say '[10] Cleanup safety + protected backups'
    $script:Ctx.Sid = $sid; $script:Ctx.ProfilePath = $prof; $script:Ctx.SameUser = $true
    $script:BackupFile = Join-Path $script:LioRoot "backup-$sid.json"; Read-LioBackup
    $fp = Test-LioFolderProtected
    Check ($fp.Ok) "C:\ProgramData\LioTweaks: only administrators and Windows can change it ($($fp.Problem))"
    $acl = Get-LioAclInfo $script:LioRoot
    Check ($acl.OwnerSid -eq 'S-1-5-32-544' -and $acl.Protected -and -not @($acl.Rules | Where-Object { $_.Allow -and $_.Sid -eq 'S-1-5-32-545' -and ($_.Rights -band $script:WriteRights) }).Count) "folder owner Administrators, inheritance off, Users read-only ($($acl.OwnerSid))"
    $logs = Join-Path $script:LioRoot 'logs'; New-Item -ItemType Directory $logs -Force | Out-Null
    $dec = 'C:\LioDecoy'; New-Item -ItemType Directory $dec -Force | Out-Null; Set-Content "$dec\target.txt" 'must survive'
    for ($i = 1; $i -le 14; $i++) { $f = Join-Path $logs ("lio-201901{0:D2}-120000.txt" -f $i); Set-Content $f 'old'; (Get-Item $f).LastWriteTime = (Get-Date).AddDays(-60) }
    Set-Content "$logs\important-notes.txt" 'user file'; (Get-Item "$logs\important-notes.txt").LastWriteTime = (Get-Date).AddDays(-200)
    $tempDecoy = Join-Path $prof 'AppData\Local\Temp\my-old-download.txt'; Set-Content $tempDecoy 'user temp file'; (Get-Item $tempDecoy).LastWriteTime = (Get-Date).AddDays(-200)
    $link = Join-Path $logs 'lio-20180101-000000.txt'; New-Item -ItemType SymbolicLink -Path $link -Target "$dec\target.txt" -Force | Out-Null
    Set-Content (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-0-0-0-1234.backup.ini') 'orphan'
    $before = @(Get-ChildItem $logs -Filter 'lio-*.txt' | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }).Count
    $tc = Get-LioTweaks @('fps') | Where-Object Id -eq 'temp-clean'; Invoke-LioScan @($tc); Say "        scan: $($tc.State) - $($tc.Detail)"
    $r = & $tc.Custom.Apply; Say "        apply: $($r.Detail)"
    $after = @(Get-ChildItem $logs -Filter 'lio-*.txt' | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }).Count
    Check ($after -eq [math]::Min(10, $before) -or ($before -le 10 -and $after -eq $before)) "old Lio Tweaks logs cleaned: $before -> $after (newest 10 kept)"
    Check (Test-Path "$logs\important-notes.txt") 'an unrelated file inside the Lio logs folder is kept'
    Check (Test-Path $tempDecoy) 'a file in the user Temp folder is never touched'
    Check ((Test-Path $link) -and (Test-Path "$dec\target.txt")) 'a link disguised as an old log is skipped, and its target survives'
    Check (Test-Path (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-0-0-0-1234.backup.ini')) 'Fortnite backup copy that no backup mentions is kept (cleanup never deletes original copies)'
    Remove-Item (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-0-0-0-1234.backup.ini') -Force   # test cleanup only
    Remove-Item $link, "$logs\important-notes.txt", $tempDecoy -Force -ErrorAction SilentlyContinue; Remove-Item $dec -Recurse -Force -ErrorAction SilentlyContinue
    # Tampered backups must not make Undo (running as admin) write anything else
    $tw10 = Get-LioTweaks @('fps'); Invoke-LioScan $tw10; [void](Invoke-LioApply $tw10 $null)
    $goodBackup = [IO.File]::ReadAllBytes($script:BackupFile)
    $winIni = (Get-FileHash 'C:\Windows\win.ini').Hash
    # (a) edited by hand: the checksum no longer matches, so the whole backup is refused and kept as it is
    $doc = Get-Content $script:BackupFile -Raw | ConvertFrom-Json
    $doc.entries = $doc.entries -replace '"game-dvr":\{', '"game-dvr":{"Evil":"SOFTWARE\\LioEvilTest",'
    [IO.File]::WriteAllText($script:BackupFile, ($doc | ConvertTo-Json -Compress)); $hT = (Get-FileHash $script:BackupFile).Hash
    $uo = Invoke-Fresh "Initialize-LioContext; `$s = Invoke-LioUndo (Get-LioTweaks @('fps','input','network')) `$null; 'BLOCKED=' + `$s.Blocked + ' FAILED=' + `$s.Failed"
    Check ($uo -match 'BLOCKED=True' -and (Get-FileHash $script:BackupFile).Hash -eq $hT) "hand-edited backup: Undo refuses and leaves the file exactly as it is ($(($uo -split "`n" | Select-String 'BLOCKED=') -join ''))"
    [IO.File]::WriteAllBytes($script:BackupFile, $goodBackup)
    Get-ChildItem $script:LioRoot -Filter "backup-$sid.unreadable-*.json" | Remove-Item -Force   # test cleanup only
    # (b) a harmful entry written through the engine itself (valid checksum): each bad entry is refused by Undo's own checks
    $script:BackupFile = Join-Path $script:LioRoot "backup-$sid.json"; Read-LioBackup
    $dvr = $script:Backup['game-dvr']
    $dvr.Values = @($dvr.Values) + [pscustomobject]@{ Scope = 'Machine'; Sub = 'SOFTWARE\LioEvilTest'; Name = 'Debugger'; Existed = $true; Kind = 'String'; Value = 'evil.exe' }
    $script:Backup['fortnite-settings'] = [pscustomobject]@{ Type = 'file'; File = 'C:\Windows\win.ini'; Copy = 'C:\Windows\Temp\x.ini' }
    Save-LioBackup
    $uo = Invoke-Fresh "Initialize-LioContext; `$s = Invoke-LioUndo (Get-LioTweaks @('fps','input','network')) `$null; 'FAILED=' + `$s.Failed"
    Check (-not (Test-Path 'HKLM:\SOFTWARE\LioEvilTest')) 'tampered backup: Undo did NOT create the extra registry key'
    Check ((Get-FileHash 'C:\Windows\win.ini').Hash -eq $winIni -and $uo -match 'FAILED=[1-9]') "tampered backup entries refused and reported ($(($uo -split "`n" | Select-String 'FAILED=') -join ''))"
    Remove-Item 'HKLM:\SOFTWARE\LioEvilTest' -Recurse -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllBytes($script:BackupFile, $goodBackup)
    [void](Invoke-Fresh "Initialize-LioContext; [void](Invoke-LioUndo (Get-LioTweaks @('fps','input','network')) `$null)")

    # ---------------- 10b. Backup safety on real NTFS, real permissions, real file locks ----------------
    Say ''; Say '[10b] Unreadable backups are never changed'
    $script:BackupFile = Join-Path $script:LioRoot "backup-$sid.json"; Read-LioBackup
    $twB = Get-LioTweaks @('fps') | Where-Object Id -eq 'game-dvr'; Invoke-LioScan @($twB); $twB.Selected = $true
    $dvrBefore = Read-Real 'User' $sid 'System\GameConfigStore' 'GameDVR_Enabled'
    [void](Invoke-LioApply @($twB) $null)
    Check (Test-Path $script:BackupFile) 'backup written in C:\ProgramData\LioTweaks'
    $good = [IO.File]::ReadAllBytes($script:BackupFile)
    function Set-RealDvr($v) { $k = [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\System\GameConfigStore", $true); try { $k.SetValue('GameDVR_Enabled', [int]$v, 'DWord') } finally { $k.Close() } }
    foreach ($how in 'truncate', 'empty', 'garbage') {
        Set-RealDvr 1   # Windows turned Game DVR back on, so a working Optimize WOULD change it
        switch ($how) { 'truncate' { [IO.File]::WriteAllBytes($script:BackupFile, $good[0..([math]::Floor($good.Length / 2))]) } 'empty' { [IO.File]::WriteAllBytes($script:BackupFile, [byte[]]@()) } 'garbage' { [IO.File]::WriteAllBytes($script:BackupFile, [byte[]](0, 159, 146, 150, 255)) } }
        $h0 = (Get-FileHash $script:BackupFile).Hash
        $o = Invoke-Fresh "Initialize-LioContext; `$a = Invoke-LioApply (Get-LioTweaks @('fps')) `$null; `$u = Invoke-LioUndo (Get-LioTweaks @('fps','input','network')) `$null; 'STATE=' + `$script:BackupState + ' APPLYBLOCKED=' + `$a.Blocked + ' UNDOBLOCKED=' + `$u.Blocked + ' COPY=' + `$script:BackupCopy"
        $copy = if ($o -match 'COPY=(\S+)') { $Matches[1] } else { $null }
        Check ($o -match 'STATE=Unreadable' -and $o -match 'APPLYBLOCKED=True' -and $o -match 'UNDOBLOCKED=True') "[$how] new app session: Apply and Undo both refused"
        Check ((Get-FileHash $script:BackupFile).Hash -eq $h0) "[$how] backup file byte-identical afterwards"
        Check ($copy -and (Test-Path $copy) -and (Get-FileHash $copy).Hash -eq $h0) "[$how] identical support copy kept ($([IO.Path]::GetFileName($copy)))"
        Check ((Read-Real 'User' $sid 'System\GameConfigStore' 'GameDVR_Enabled') -eq 'DWord:1') "[$how] no setting changed while blocked (Game DVR still on)"
        Get-ChildItem $script:LioRoot -Filter "backup-$sid.unreadable-*.json" | Remove-Item -Force   # test cleanup only
    }
    [IO.File]::WriteAllBytes($script:BackupFile, $good)
    Set-RealDvr 0   # back to the value Lio Tweaks set, so Undo below has its normal job
    $lock = [IO.File]::Open($script:BackupFile, 'Open', 'ReadWrite', 'None')
    try {
        $o = Invoke-Fresh "Initialize-LioContext; `$a = Invoke-LioApply (Get-LioTweaks @('fps')) `$null; 'STATE=' + `$script:BackupState + ' APPLYBLOCKED=' + `$a.Blocked"
        Check ($o -match 'STATE=Unreadable' -and $o -match 'APPLYBLOCKED=True') "backup locked by another program: Apply refused ($(($o -split "`n" | Select-String 'STATE=') -join ''))"
    } finally { $lock.Dispose() }
    Check (([IO.File]::ReadAllBytes($script:BackupFile) -join ',') -eq ($good -join ',')) 'locked backup unchanged after the lock is released'
    Check ((Test-LioFolderProtected).Ok) 'backup folder still admin-only after support copies were made'
    # Main backup deleted (by hand or another program) while its previous version (.bak) is still there: not a first run
    $bakPath = "$($script:BackupFile).bak"
    if (Test-Path $bakPath) {
        $hBak = (Get-FileHash $bakPath).Hash
        [IO.File]::Delete($script:BackupFile)
        Set-RealDvr 1
        $o = Invoke-Fresh "Initialize-LioContext; `$a = Invoke-LioApply (Get-LioTweaks @('fps')) `$null; `$u = Invoke-LioUndo (Get-LioTweaks @('fps','input','network')) `$null; 'STATE=' + `$script:BackupState + ' APPLYBLOCKED=' + `$a.Blocked + ' UNDOBLOCKED=' + `$u.Blocked"
        Check ($o -match 'STATE=Unreadable' -and $o -match 'APPLYBLOCKED=True' -and $o -match 'UNDOBLOCKED=True') "main backup missing + .bak present: Apply and Undo refused ($(($o -split "`n" | Select-String 'STATE=') -join ''))"
        Check ((Get-FileHash $bakPath).Hash -eq $hBak -and -not (Test-Path $script:BackupFile)) 'main backup missing + .bak present: .bak unchanged and no new backup created'
        Check ((Read-Real 'User' $sid 'System\GameConfigStore' 'GameDVR_Enabled') -eq 'DWord:1') 'main backup missing + .bak present: no setting changed'
        [IO.File]::WriteAllBytes($script:BackupFile, $good)   # test cleanup only: put the backup back
        Set-RealDvr 0
    } else { Check $false 'expected a .bak next to the backup after two saves' }
    # A damaged .bak is copied before it is replaced; a .bak held open by another program blocks the save
    if (Test-Path $bakPath) {
        $goodBak = [IO.File]::ReadAllBytes($bakPath)
        [IO.File]::WriteAllBytes($bakPath, [byte[]](0, 159, 146, 150, 255)); $hBad = (Get-FileHash $bakPath).Hash
        $o = Invoke-Fresh "Initialize-LioContext; `$script:Backup['lio-test'] = @{ Type = 'reg'; Values = @() }; try { Save-LioBackup; 'SAVED' } catch { 'BLOCKED ' + `$_.Exception.Message }"
        $kept = @(Get-ChildItem $script:LioRoot -Filter "backup-$sid.unreadable-bak-*.json" | Where-Object { (Get-FileHash $_.FullName).Hash -eq $hBad })
        Check ($o -match 'SAVED' -and $kept.Count -eq 1) "damaged .bak: exact support copy kept before it was replaced ($(@($kept | ForEach-Object Name) -join ', '))"
        $good2 = [IO.File]::ReadAllBytes($script:BackupFile); $hBak2 = (Get-FileHash $bakPath).Hash
        # Game Mode set to a value Optimize would change, so the Apply check below proves nothing was written
        $gmSub = 'Software\Microsoft\GameBar'
        $gmBefore = @{ A = (Read-Real 'User' $sid $gmSub 'AutoGameModeEnabled'); B = (Read-Real 'User' $sid $gmSub 'AllowAutoGameMode') }
        $gk = [Microsoft.Win32.Registry]::Users.CreateSubKey("$sid\$gmSub"); try { $gk.SetValue('AutoGameModeEnabled', 0, 'DWord') } finally { $gk.Close() }
        $gmSet = Read-Real 'User' $sid $gmSub 'AutoGameModeEnabled'
        # The lock is held by THIS process with no sharing; the app runs in a SEPARATE powershell.exe (Invoke-Fresh),
        # so this is a real Windows cross-process sharing violation, not a simulation.
        $lockB = [IO.File]::Open($bakPath, 'Open', 'ReadWrite', 'None')
        try {
            $o = Invoke-Fresh "Initialize-LioContext; `$script:Backup['lio-test2'] = @{ Type = 'reg'; Values = @() }; try { Save-LioBackup; 'SAVED' } catch { 'BLOCKED: ' + `$_.Exception.Message }"
            $why = (($o -split "`n" | Select-String 'SAVED|BLOCKED') -join '')
            Check ($o -match 'BLOCKED: ' -and $o -match [regex]::Escape([IO.Path]::GetFileName($bakPath)) -and $o -match 'exact copy of it could not be kept') ".bak held open by another program: save refused BECAUSE of the locked .bak ($why)"
            $oa = Invoke-Fresh "Initialize-LioContext; `$t = Get-LioTweaks @('fps') | Where-Object Id -eq 'game-mode'; Invoke-LioScan @(`$t); `$t.Selected = `$true; [void](Invoke-LioApply @(`$t) `$null); 'RESULT=' + `$t.Result + ' DETAIL=' + `$t.Detail"
            $whyA = (($oa -split "`n" | Select-String 'RESULT=') -join '')
            Check ($oa -match 'RESULT=Failed' -and $oa -match [regex]::Escape([IO.Path]::GetFileName($bakPath))) ".bak held open: Optimize refuses Game Mode because of the locked .bak ($whyA)"
            Check ((Read-Real 'User' $sid $gmSub 'AutoGameModeEnabled') -eq $gmSet -and (Read-Real 'User' $sid $gmSub 'AllowAutoGameMode') -eq $gmBefore.B) '.bak held open: no Windows setting changed (Game Mode values exactly as before)'
        } finally { $lockB.Dispose() }
        Check ((([IO.File]::ReadAllBytes($script:BackupFile)) -join ',') -eq ($good2 -join ',') -and (Get-FileHash $bakPath).Hash -eq $hBak2) '.bak held open: main backup and .bak byte-identical after the refused save and the refused Optimize'
        # test cleanup only: put Game Mode back exactly as it was
        $gk = [Microsoft.Win32.Registry]::Users.CreateSubKey("$sid\$gmSub")
        try { foreach ($n in @(@('AutoGameModeEnabled', $gmBefore.A), @('AllowAutoGameMode', $gmBefore.B))) { if ($n[1] -eq '<missing>') { $gk.DeleteValue($n[0], $false) } else { $gk.SetValue($n[0], [int](($n[1] -split ':')[1]), 'DWord') } } } finally { $gk.Close() }
        [IO.File]::WriteAllBytes($script:BackupFile, $good); [IO.File]::WriteAllBytes($bakPath, $goodBak)   # test cleanup only
        Get-ChildItem $script:LioRoot -Filter "backup-$sid.unreadable-*.json" | Remove-Item -Force   # test cleanup only
    }
    $o = Invoke-Fresh "Initialize-LioContext; `$u = Invoke-LioUndo (Get-LioTweaks @('fps','input','network')) `$null; 'RESTORED=' + `$u.Restored + ' FAILED=' + `$u.Failed"
    Check ($o -match 'FAILED=0' -and (Read-Real 'User' $sid 'System\GameConfigStore' 'GameDVR_Enabled') -eq $dvrBefore) "readable again: Undo restores the original ($dvrBefore)"
    Get-ChildItem $script:LioRoot -Filter "backup-$sid.unreadable-*.json" | Remove-Item -Force -ErrorAction SilentlyContinue   # test cleanup only

    # ---------------- 10c. Crash safety: Lio picks the power plan ID first; registry folders are recorded first ----------------
    Say ''; Say '[10c] Crash safety on real Windows: power plan ID chosen first, registry folders recorded first'
    function Get-RealPlanIds { return @([regex]::Matches(((powercfg /list) -join ' '), '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}') | ForEach-Object { $_.Value.ToLower() }) }
    $balancedId = '381b4222-f694-41f0-9685-ff5bb260df2e'
    $activeOrig = Get-RealActivePlan
    # (a) real powercfg creates a copy under the ID the caller chooses (what the fix relies on)
    $tg = [guid]::NewGuid().ToString()
    $o = (powercfg -duplicatescheme $balancedId $tg) -join ' '
    Check ((Get-RealPlanIds) -contains $tg) "real powercfg creates a plan under the requested ID ($o)"
    if ((Get-RealPlanIds) -contains $tg) { powercfg /delete $tg | Out-Null }
    Check (-not ((Get-RealPlanIds) -contains $tg)) 'test plan removed again by its exact ID'
    # (b) the app is killed right after Windows created its plan: the plan must already be recorded
    Read-LioBackup
    if (Test-LioModernStandby) { Say '        NOT TESTED: Modern Standby PC - Lio uses Windows power mode here, not a power plan' }
    elseif (-not ((Get-RealPlanIds) -contains $balancedId)) { Say '        NOT TESTED: no Balanced plan to start from on this PC' }
    elseif (Get-LioBackupEntry 'power-plan') { Check $false 'expected no power-plan entry before the crash test' }
    else {
        powercfg /setactive $balancedId | Out-Null   # a power-saving start, so Optimize has the plan to make
        $plans0 = @(Get-RealPlanIds)
        $o = Invoke-Fresh "Initialize-LioContext; function Invoke-Powercfg { `$r = Invoke-LioNative 'powercfg.exe' `$args; if (`$args[0] -eq '-duplicatescheme' -and ((`$r -join ' ') -match '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-')) { Stop-Process -Id `$PID -Force }; `$r }; `$t = Get-LioTweaks @('fps') | Where-Object Id -eq 'power-plan'; Invoke-LioScan @(`$t); `$t.Selected = `$true; [void](Invoke-LioApply @(`$t) `$null); 'RESULT=' + `$t.Result"
        Read-LioBackup; $e = Get-LioBackupEntry 'power-plan'; $newPlans = @(Get-RealPlanIds | Where-Object { $_ -notin $plans0 })
        Check ($o -notmatch 'RESULT=' -and $newPlans.Count -eq 1 -and $e -and ([string]$e.Created).ToLower() -eq $newPlans[0]) "app killed right after Windows created its plan: already recorded (new $($newPlans -join ','); recorded '$($e.Created)')"
        Check ((Get-RealActivePlan) -eq $balancedId) 'killed before switching: the active plan is unchanged'
        $o = Invoke-Fresh "Initialize-LioContext; `$t = Get-LioTweaks @('fps') | Where-Object Id -eq 'power-plan'; `$u = Invoke-LioUndo @(`$t) `$null; 'RESTORED=' + `$u.Restored + ' FAILED=' + `$u.Failed"
        Check ($o -match 'RESTORED=1' -and -not (Compare-Object $plans0 @(Get-RealPlanIds)) -and (Get-RealActivePlan) -eq $balancedId) "Undo in a new session removes exactly that plan; every other plan kept ($(($o -split "`n" | Select-String 'RESTORED=') -join ''))"
        foreach ($p in $newPlans) { if ((Get-RealPlanIds) -contains $p) { powercfg /delete $p | Out-Null } }   # test cleanup only, by exact ID
        if ($activeOrig -and (Get-RealPlanIds) -contains $activeOrig) { powercfg /setactive $activeOrig | Out-Null }   # test cleanup only
    }
    # (c) registry folders: recorded before they are created, never created if that fails, removed again by Undo
    function Test-RealKey($Scope, $Sub) { $k = Open-RealKey $Scope $sid $Sub; if ($k) { $k.Close(); return $true }; return $false }
    $cands = @(@('User', 'Software\Microsoft\DirectX\UserGpuPreferences'), @('Machine', 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'))
    $pick = $null; foreach ($c in $cands) { if (-not (Test-RealKey $c[0] $c[1])) { $pick = $c; break } }
    if (-not $pick) { Say '        NOT TESTED: every registry folder Lio may create already exists on this PC' }
    else {
        $rp = if ($pick[0] -eq 'User') { "Registry::HKEY_USERS\$sid\$($pick[1])" } else { "Registry::HKEY_LOCAL_MACHINE\$($pick[1])" }
        $missing = @(); $sub = $pick[1]
        while ($sub -and -not (Test-RealKey $pick[0] $sub)) { $missing += $sub; $i = $sub.LastIndexOf('\'); $sub = if ($i -gt 0) { $sub.Substring(0, $i) } else { $null } }
        $existingParent = $sub
        Say "        registry folder test: $rp ($($missing.Count) missing level(s); '$existingParent' exists)"
        if (Test-Path $bakPath) {
            $lockR = [IO.File]::Open($bakPath, 'Open', 'ReadWrite', 'None')
            try { $o = Invoke-Fresh "Initialize-LioContext; try { Set-LioReg '$rp' 'LioTestValue' 'DWord' 1; 'WROTE' } catch { 'REFUSED: ' + `$_.Exception.Message }" } finally { $lockR.Dispose() }
            Check ($o -match 'REFUSED: ' -and -not (Test-RealKey $pick[0] $pick[1])) "backup cannot be saved (.bak locked): the registry folder is NOT created ($(($o -split "`n" | Select-String 'REFUSED|WROTE') -join ''))"
        } else { Say '        NOT TESTED: no .bak to lock for the refused-save case' }
        # killed right after the real New-LioRegKey created the first missing level
        $o = Invoke-Fresh "Initialize-LioContext; `$script:RealNewKey = `${function:New-LioRegKey}; function New-LioRegKey(`$Path) { `$r = & `$script:RealNewKey `$Path; Stop-Process -Id `$PID -Force; `$r }; Set-LioReg '$rp' 'LioTestValue' 'DWord' 1; 'WROTE'"
        Read-LioBackup; $ck = @($script:Backup['_createdKeys'] | Where-Object { $_ })
        $firstLevel = if ($pick[0] -eq 'User') { "Registry::HKEY_USERS\$sid\$($missing[-1])" } else { "Registry::HKEY_LOCAL_MACHINE\$($missing[-1])" }
        Check ($o -notmatch 'WROTE' -and (Test-RealKey $pick[0] $missing[-1]) -and ($ck -contains $rp) -and ($ck -contains $firstLevel)) "app killed right after creating the first folder: it exists AND every folder is already recorded ($($ck.Count) recorded)"
        $o = Invoke-Fresh "Initialize-LioContext; `$u = Invoke-LioUndo @() `$null; 'UNDONE'"
        Check ($o -match 'UNDONE' -and -not (Test-RealKey $pick[0] $missing[-1]) -and (Test-RealKey $pick[0] $existingParent)) "Undo in a new session removes every folder Lio created and keeps '$existingParent'"
        foreach ($m in $missing) {   # test cleanup only: deepest first, only folders that did not exist before, only if empty
            try { if ($pick[0] -eq 'User') { [Microsoft.Win32.Registry]::Users.DeleteSubKey("$sid\$m", $false) } else { [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKey($m, $false) } } catch { }
        }
        # Race: another program creates the folder (with its own value) between Lio's check and Lio's create.
        # The backup save that happens in exactly that gap is used as the moment the "other program" acts.
        if (-not (Test-RealKey $pick[0] $pick[1])) {
            $hiveExpr = if ($pick[0] -eq 'User') { "[Microsoft.Win32.Registry]::Users.CreateSubKey('$sid\$($pick[1])')" } else { "[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('$($pick[1])')" }
            $o = Invoke-Fresh "Initialize-LioContext; `$script:RealSave = `${function:Save-LioBackup}; `$script:Raced = `$false; function Save-LioBackup { & `$script:RealSave; if (-not `$script:Raced) { `$script:Raced = `$true; `$k = $hiveExpr; `$k.SetValue('LioOtherApp', 7, 'DWord'); `$k.Close() } }; Set-LioReg '$rp' 'LioTestValue' 'DWord' 1; 'WROTE'"
            Read-LioBackup; $ck = @($script:Backup['_createdKeys'] | Where-Object { $_ })
            Check ($o -match 'WROTE' -and (Read-Real $pick[0] $sid $pick[1] 'LioOtherApp') -eq 'DWord:7' -and (Read-Real $pick[0] $sid $pick[1] 'LioTestValue') -eq 'DWord:1') "race: the other program's value is kept and Lio's value is written ($(($o -split "`n" | Select-String 'WROTE|rror') -join ''))"
            Check (-not ($ck -contains $rp)) "race: the folder the other program made is not on Lio's record ($($ck.Count) recorded)"
            $o = Invoke-Fresh "Initialize-LioContext; `$u = Invoke-LioUndo @() `$null; 'UNDONE'"
            Check ((Read-Real $pick[0] $sid $pick[1] 'LioOtherApp') -eq 'DWord:7') 'race: Undo never removes the other program''s folder or value'
            $rk = if ($pick[0] -eq 'User') { [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\$($pick[1])", $true) } else { [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($pick[1], $true) }
            if ($rk) { foreach ($n in 'LioOtherApp', 'LioTestValue') { $rk.DeleteValue($n, $false) }; $rk.Close() }   # test cleanup only
            foreach ($m in $missing) { try { if ($pick[0] -eq 'User') { [Microsoft.Win32.Registry]::Users.DeleteSubKey("$sid\$m", $false) } else { [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKey($m, $false) } } catch { } }
        }
    }
    # (d) New-LioRegKey on real Windows: an existing folder is opened untouched, a missing one is created, and Windows says which
    $tk = "Software\LioTest-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $k = [Microsoft.Win32.Registry]::Users.CreateSubKey("$sid\$tk"); $k.SetValue('Keep', 5, 'DWord'); $k.Close()
    try {
        $r1 = New-LioRegKey "Registry::HKEY_USERS\$sid\$tk"; $r2 = New-LioRegKey "Registry::HKEY_USERS\$sid\$tk\Child"
        Check ($r1 -eq 'Existed' -and (Read-Real 'User' $sid $tk 'Keep') -eq 'DWord:5') "New-LioRegKey opens an existing folder without touching its values ($r1, $(Read-Real 'User' $sid $tk 'Keep'))"
        Check ($r2 -eq 'Created' -and (Test-RealKey 'User' "$tk\Child")) "New-LioRegKey creates a missing folder and reports it as created ($r2)"
    } catch { Check $false "New-LioRegKey failed on real Windows: $($_.Exception.Message)" }
    finally { [Microsoft.Win32.Registry]::Users.DeleteSubKeyTree("$sid\$tk", $false) }   # test cleanup only: made by this test

    # ---------------- 11. PC Check / FPS check change nothing; frame cap never lowered; support report ----------------
    # ---------------- 10d. One copy per account (real processes, real Windows named locks) ----------------
    Say ''; Say '[10d] Two copies for the same account at once'
    $script:Ctx.Sid = $sid; $script:Ctx.ProfilePath = $prof; $script:Ctx.SameUser = $true
    $r = Open-LioSession 10; Check ($r.Ok -or (Test-LioBackupLockHeld)) "this test process holds the account lock ($($r.State))"
    $o = Invoke-Fresh -KeepLock "Initialize-LioContext; `$t = Get-LioTweaks @('fps') | Where-Object Id -eq 'game-dvr'; Invoke-LioScan @(`$t); `$t.Selected = `$true; `$a = Invoke-LioApply @(`$t) `$null; 'STATE=' + `$script:FreshSession.State + ' BLOCKED=' + `$a.Blocked"
    Check ($o -match 'STATE=Locked' -and $o -match 'BLOCKED=True') "a second copy for the same account is refused and changes nothing ($(($o -split "`n" | Select-String 'STATE=') -join ''))"
    $hold = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-Command', "`$m = New-Object System.Threading.Mutex(`$false, 'Global\VoidGamingTweaks-Machine'); [void]`$m.WaitOne(); Start-Sleep 25; `$m.ReleaseMutex()") -PassThru -WindowStyle Hidden
    Start-Sleep 3
    $o = Invoke-Fresh "Initialize-LioContext; `$script:MachineLockWait = 3; `$t = Get-LioTweaks @('network') | Where-Object Id -eq 'network-throttling'; Invoke-LioScan @(`$t); `$t.Selected = `$true; `$a = Invoke-LioApply @(`$t) `$null; 'RESULT=' + `$t.Result + ' ' + `$t.Detail"
    Check ($o -match 'RESULT=(Failed|Optimal)' -and ($o -match 'RESULT=Optimal' -or $o -match 'Another Windows account')) "while the shared lock is held elsewhere, shared settings are not changed ($(($o -split "`n" | Select-String 'RESULT=') -join ''))"
    $hold.WaitForExit(40000) | Out-Null
    $kill = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-Command', ". '$engine'; Initialize-LioContext; `$s = Open-LioSession 30; Stop-Process -Id `$PID -Force") -PassThru -WindowStyle Hidden
    $kill.WaitForExit(60000) | Out-Null
    $o = Invoke-Fresh "Initialize-LioContext; 'STATE=' + `$script:FreshSession.State"
    Check ($o -match 'STATE=(Ok|Missing)') "after a copy is killed while holding the lock, the next copy opens normally ($(($o -split "`n" | Select-String 'STATE=') -join ''))"

    # Account status on real Windows: 'Deleted' only for a LOCAL account this PC's own account database does not have
    $ms = Get-LioMachineSid
    Check ($ms -match '^S-1-5-21-\d+-\d+-\d+$') "this PC's account-domain SID read ($ms)"
    Check ((Get-LioAccountStatus $sid) -eq 'Exists') "the signed-in account counts as existing ($(Get-LioAccountStatus $sid))"
    if ($ms) { $ghost = "$ms-987654"; Check ((Get-LioAccountStatus $ghost) -eq 'Deleted') "a local account RID that does not exist counts as deleted ($(Get-LioAccountStatus $ghost))" }
    Check ((Get-LioAccountStatus 'S-1-5-21-1111111111-2222222222-3333333333-1105') -eq 'Unknown') 'an account of another domain is never counted as deleted'
    Check ((Get-LioAccountStatus 'S-1-12-1-111-222-333-444') -eq 'Unknown') 'a Microsoft Entra ID account without a profile here is never counted as deleted'

    # ---------------- 10e. Folder protection on real Windows: links and loosened permissions ----------------
    Say ''; Say '[10e] Backup folder: links and loosened permissions are refused'
    $j = Join-Path $script:LioRoot 'lio-test-junction'; $jt = 'C:\LioDecoy2'; New-Item -ItemType Directory $jt -Force | Out-Null
    cmd /c mklink /J "$j" "$jt" | Out-Null
    $o = Invoke-Fresh "Initialize-LioContext; 'STATE=' + `$script:FreshSession.State + ' ' + `$script:FreshSession.Problem"
    Check ($o -match 'STATE=Unprotected' -and $o -match 'link') "a junction inside the backup folder: the app refuses to use the folder ($(($o -split "`n" | Select-String 'STATE=') -join ''))"
    cmd /c rmdir "$j" | Out-Null; Remove-Item $jt -Recurse -Force -ErrorAction SilentlyContinue
    $probe = Join-Path $script:LioRoot 'lio-test-probe.txt'; Set-Content $probe 'probe'
    & icacls.exe $probe /grant '*S-1-5-32-545:(M)' | Out-Null
    Check (-not (Test-LioFolderProtected).Ok) 'a file Users can modify makes the folder untrusted'
    Remove-Item $probe -Force
    $o = Invoke-Fresh "Initialize-LioContext; 'STATE=' + `$script:FreshSession.State"
    Check ($o -match 'STATE=(Ok|Missing)') "after the file is gone, the folder is protected and trusted again ($(($o -split "`n" | Select-String 'STATE=') -join ''))"
    Check ($o -notmatch 'SystemRestorePointCreationFrequency') 'nothing mentions the restore-point frequency setting'

    # ---------------- 13. Version 1 Undo script on real Windows PowerShell 5.1 ----------------
    Say ''; Say '[13] Version 1 Undo script: Validate a genuine backup (nothing changed)'
    $v1 = Join-Path (Split-Path $engine) '..\scripts\LioTweaks-v1.ps1'; if (-not (Test-Path $v1)) { $v1 = Join-Path (Split-Path $engine) 'Extras\LioTweaks-v1.ps1' }
    $fxv = Join-Path $PSScriptRoot 'fixtures\v1\genuine\fresh-pc\backup-input.bom.json'
    if ((Test-Path $v1) -and (Test-Path $fxv)) {
        $v1dir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LioTweaks'
        $hadV1 = Test-Path (Join-Path $v1dir 'backup-input.json')
        if ($hadV1) { Say '        a real version 1 backup is on this PC: it is left alone and this step is skipped' }
        else {
            New-Item -ItemType Directory $v1dir -Force | Out-Null; Copy-Item $fxv (Join-Path $v1dir 'backup-input.json')
            $h = (Get-FileHash (Join-Path $v1dir 'backup-input.json')).Hash
            $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $v1 -Pack input -Mode Validate 2>&1 | Out-String; $code = $LASTEXITCODE
            Check ($code -eq 0 -and (Get-FileHash (Join-Path $v1dir 'backup-input.json')).Hash -eq $h) "v1 Validate accepts a genuine backup written by Windows PowerShell 5.1 and changes nothing (exit $code)"
            Set-Content (Join-Path $v1dir 'backup-input.json') '{"registry":[{"Path":"HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Run","Name":"x","Existed":true,"Type":"String","Value":"x"}]}'
            $h = (Get-FileHash (Join-Path $v1dir 'backup-input.json')).Hash
            $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $v1 -Pack input -Mode Undo 2>&1 | Out-String; $code = $LASTEXITCODE
            Check ($code -eq 2 -and (Get-FileHash (Join-Path $v1dir 'backup-input.json')).Hash -eq $h -and -not (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name x -ErrorAction SilentlyContinue)) "v1 Undo refuses a tampered backup on real Windows: nothing written, file kept (exit $code)"
            Remove-Item (Join-Path $v1dir 'backup-input.json') -Force -ErrorAction SilentlyContinue
        }
    } else { Say '        v1 script or fixture not found next to this test: step skipped' }

    Say ''; Say '[11] FPS diagnosis: read-only check, frame cap rules, support report'
    $script:Ctx.Sid = $sid; $script:Ctx.ProfilePath = $prof; $script:Ctx.SameUser = $true
    $script:BackupFile = Join-Path $script:LioRoot "backup-$sid.json"; Read-LioBackup
    $fnExe3 = New-FakeFortnite $prof
    $ini3 = Join-Path $prof 'AppData\Local\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini'
    $fakeDir = 'C:\LioFakeGame'; New-Item -ItemType Directory $fakeDir -Force | Out-Null
    $fakeExe = Join-Path $fakeDir 'FortniteClient-Win64-Shipping.exe'; Copy-Item "$env:SystemRoot\System32\PING.EXE" $fakeExe -Force
    $fakeProc = Start-Process $fakeExe -ArgumentList '-n 120 127.0.0.1' -WindowStyle Hidden -PassThru
    $snapA = Get-Snapshot $sid $prof $catalog; $iniA = (Get-FileHash $ini3).Hash
    $lioA = @(Get-ChildItem $script:LioRoot -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    $pc = @(Get-LioPcCheck); $fc = @(Get-LioFpsCheck)
    $snapB = Get-Snapshot $sid $prof $catalog; $iniB = (Get-FileHash $ini3).Hash
    $lioB = @(Get-ChildItem $script:LioRoot -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    foreach ($i in $fc) { Say ("        fps [{0}] {1}" -f $i.Level, $i.Text) }
    Compare-Snapshot $snapA $snapB 'PC Check + FPS check (with Fortnite running)'
    Check ($iniA -eq $iniB) 'FPS check did not change the Fortnite settings file'
    Check ($lioA -eq $lioB) 'FPS check did not write any Lio Tweaks file'
    Check ($fc[0].Area -eq 'MOST LIKELY LIMIT') "starts with the most likely limit: $($fc[0].Text)"
    $liveItem = @($fc | Where-Object { $_.Area -like 'Live load*' })
    Check ($liveItem.Count -eq 1 -and $liveItem[0].Area -eq 'Live load (Fortnite running)') "live reading taken while 'Fortnite' runs: $(($liveItem | ForEach-Object Text) -join '')"
    Check (@($fc | Where-Object { $_.Text -match 'What to do:' }).Count -ge 3) 'items say what to do'
    try { $fakeProc.Kill() } catch { }; Start-Sleep 1; Remove-Item $fakeDir -Recurse -Force -ErrorAction SilentlyContinue
    $maxHz = (@(Get-LioDisplays) | Measure-Object MaxHz -Maximum).Maximum
    foreach ($case in @(@('0.000000', '0.000000'), @('500.000000', '500.000000'), @('30.000000', ('{0}.000000' -f $maxHz)))) {
        $c = (Get-Content $ini3) -replace '^FrameRateLimit=.*$', "FrameRateLimit=$($case[0])"; [IO.File]::WriteAllLines($ini3, $c)
        $tf = Get-LioTweaks @('fps') | Where-Object Id -eq 'fortnite-settings'; Invoke-LioScan @($tf); [void](Invoke-LioApply @($tf) $null)
        $got = (Read-LioIniValues (Get-Content $ini3) @('FrameRateLimit'))['FrameRateLimit']
        Check ($got -eq $case[1]) "frame cap $($case[0]) -> $got (expected $($case[1]); screen max $maxHz Hz)"
        [void](Invoke-LioUndo @($tf) $null)
    }
    $rd = 'C:\LioTestReport'; New-Item -ItemType Directory $rd -Force | Out-Null
    $rep = New-LioSupportReport (Join-Path $script:LioRoot 'logs') @('fps') $rd
    $rt = Get-Content $rep -Raw
    $acct = ([Security.Principal.WindowsIdentity]::GetCurrent().Name -split '\\')[-1]
    Check ((Test-Path $rep) -and $rt -match 'WHAT LIMITS FORTNITE FPS') "support report saved: $rep ($([math]::Round((Get-Item $rep).Length / 1KB)) KB)"
    Check ($rt -notmatch [regex]::Escape($acct) -and $rt -notmatch [regex]::Escape($env:COMPUTERNAME) -and $rt -notmatch 'S-1-5-21-\d') "report contains no account name ($acct), PC name ($env:COMPUTERNAME) or account ID"
    Remove-Item $rd -Recurse -Force -ErrorAction SilentlyContinue
    Remove-FakeFortnite $prof

    # ---------------- 12. Optimization Center scans on real Windows: real readings, nothing changed ----------------
    Say ''; Say '[12] Optimization Center: PC Health, network info, connection test (read-only, real Windows)'
    $snapC = Get-Snapshot $sid $prof $catalog
    $lioC = @(Get-ChildItem $script:LioRoot -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    $hl = @(Get-LioHealth)
    foreach ($h in $hl) { Say ("        health [{0}] {1}: {2}" -f $h.Status, $h.Label, $h.Value) }
    $hb = @{}; foreach ($h in $hl) { $hb[$h.Key] = $h }
    $osReal = Get-CimInstance Win32_OperatingSystem
    Check ($hb['windows'].Value -match [regex]::Escape($osReal.BuildNumber)) "Windows version matches the OS ($($osReal.Caption) $($osReal.BuildNumber))"
    Check ($hb['cpu'].Status -ne 'unavailable' -and $hb['cpu'].Value -match '^\d{1,3}% ') "CPU usage read: $($hb['cpu'].Value)"
    $ramReal = [int][math]::Round(100 - ($osReal.FreePhysicalMemory / $osReal.TotalVisibleMemorySize * 100))
    $ramApp = if ($hb['ram'].Value -match '^(\d+)%') { [int]$Matches[1] } else { -1 }
    Check ([math]::Abs($ramApp - $ramReal) -le 10) "RAM usage $ramApp% vs Windows $ramReal%"
    $cReal = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $cFree = [math]::Round($cReal.FreeSpace / 1GB)
    Check ($hb['disk-C:'] -and $hb['disk-C:'].Value -match "^(\d+) GB free" -and [math]::Abs([int]$Matches[1] - $cFree) -le 2) "C: free space matches Windows ($cFree GB): $($hb['disk-C:'].Value)"
    Check ($hb['gpu'].Status -in 'ok', 'unavailable') "GPU usage read or clearly unavailable: $($hb['gpu'].Value)"
    Check ($hb['temp'].Status -eq 'unavailable' -or $hb['temp'].Value -match '^\d+ C') "temperature read or clearly unavailable: $($hb['temp'].Value)"
    $suReal = @(Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | Where-Object Name | Sort-Object Name -Unique).Count
    Check ($hb['startup'].Value -match "^$suReal\b" -or ($suReal -eq 0 -and $hb['startup'].Value -eq 'None found')) "startup apps count matches Windows ($suReal): $($hb['startup'].Value)"
    Check ($hb['processes'].Value -match '^\d+ running') "background processes: $($hb['processes'].Value)"
    Check (@($hl | Where-Object { $_.Status -eq 'unavailable' -and $_.Value -ne 'Not available on this PC' }).Count -eq 0) 'unavailable readings are clearly labelled'
    $ni = Get-LioNetworkInfo
    Say "        network: $($ni.Type) $($ni.Adapter) $($ni.LinkSpeed) gateway $($ni.Gateway)"
    Check ($ni.Type -in 'Ethernet', 'Wi-Fi', 'Other', 'None') "connection type detected: $($ni.Type)"
    $lk = Measure-LioLink '1.1.1.1' 6
    Say "        internet: ok=$($lk.Ok) avg=$($lk.Avg) jitter=$($lk.Jitter) loss=$($lk.Loss)%"
    Check ($lk.Loss -ge 0 -and $lk.Loss -le 100 -and ((-not $lk.Ok) -or ($lk.Avg -ge 0 -and $lk.Jitter -ge 0))) 'connection test returns real numbers (or a clear no-reply)'
    $dg = Get-LioNetworkDiagnosis $ni $lk $null
    Check ($dg.Problems.Count -ge 1) "diagnosis: $($dg.Problems -join ' | ')"
    $snapD = Get-Snapshot $sid $prof $catalog
    $lioD = @(Get-ChildItem $script:LioRoot -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    Compare-Snapshot $snapC $snapD 'PC Health + network scans'
    Check ($lioC -eq $lioD) 'scans did not write any Lio Tweaks file'
} catch {
    Check $false "TEST SCRIPT ERROR: $($_.Exception.Message) at $($_.InvocationInfo.PositionMessage)"
} finally {
    Remove-FakeFortnite $env:USERPROFILE
    Say ''; Say "RESULT: PASSED $script:Passes  FAILED $script:Fails"
    Save-Out
}
if ($script:Fails) { exit 1 }
