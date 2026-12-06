$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("liotest-" + [guid]::NewGuid())
New-Item -ItemType Directory $root | Out-Null
$env:ProgramData = Join-Path $root 'ProgramData'; New-Item -ItemType Directory $env:ProgramData | Out-Null
$env:SystemRoot = Join-Path $root 'Windows'; New-Item -ItemType Directory (Join-Path $env:SystemRoot 'Temp') -Force | Out-Null
$env:SystemDrive = 'C:'
. (Join-Path $PSScriptRoot "../app/LioEngine.ps1")
$ErrorActionPreference = 'Stop'

$script:fails = 0; $script:passes = 0
function Check($cond, $msg) { if ($cond) { $script:passes++ } else { $script:fails++; Write-Host "FAIL: $msg" -ForegroundColor Red } }

# ---------------- fake Windows ----------------
$script:REG = @{}
function Get-LioReg($Path, $Name) { $k = "$Path|$Name"; if ($script:REG.ContainsKey($k)) { return @{ Exists = $true; Kind = $script:REG[$k].Kind; Value = $script:REG[$k].Value } }; return @{ Exists = $false; Kind = $null; Value = $null } }
function Set-LioReg($Path, $Name, $Kind, $Value) {
    if ($script:ReadOnlyKey -and $Name -eq $script:ReadOnlyKey) { throw 'Access is denied' }
    if ($Kind -eq 'DWord') { $Value = [int32]([int64]$Value) }
    $script:REG["$Path|$Name"] = @{ Kind = $Kind; Value = $Value }
}
function Remove-LioReg($Path, $Name) { if ($script:ReadOnlyKey -and $Name -eq $script:ReadOnlyKey) { throw 'Access is denied' }; $script:REG.Remove("$Path|$Name") }

$script:PC = @{ Plans = [ordered]@{ '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Balanced'; '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'High performance' }; Active = '381b4222-f694-41f0-9685-ff5bb260df2e'; Usb = @{}; ModernStandby = $false; Overlay = '00000000-0000-0000-0000-000000000000'; NoUltimate = $true }
function Invoke-Powercfg {
    $a = @($args)
    switch ($a[0]) {
        '/getactivescheme' { return "Power Scheme GUID: $($script:PC.Active)  ($($script:PC.Plans[$script:PC.Active]))" }
        '/list' { return ($script:PC.Plans.Keys | ForEach-Object { "Power Scheme GUID: $_  ($($script:PC.Plans[$_]))" }) }
        '/a' { if ($script:PC.ModernStandby) { return 'The following sleep states are available on this system:', '    Standby (S0 Low Power Idle) Network Connected' } return 'The following sleep states are available on this system:', '    Standby (S3)' }
        '-duplicatescheme' {
            if ($a[1] -eq 'e9a42b02-d5df-448d-aa00-03f14749eb61' -and $script:PC.NoUltimate) { return 'Unable to perform operation. An internal error occurred.' }
            if ($a[1] -ne 'e9a42b02-d5df-448d-aa00-03f14749eb61' -and -not $script:PC.Plans.Contains($a[1])) { return 'Unable to perform operation. The power scheme does not exist.' }
            $g = if ($a.Count -ge 3 -and $a[2]) { ([string]$a[2]).ToLower() } else { [guid]::NewGuid().ToString() }   # optional destination GUID, as real powercfg
            $script:PC.Plans[$g] = 'copy'; return "Power Scheme GUID: $g  (High performance)"
        }
        '/changename' { $script:PC.Plans[$a[1]] = $a[2]; return }
        '/setactive' { if ($script:PC.Plans.Contains($a[1])) { $script:PC.Active = $a[1] }; return }
        '/delete' { $script:PC.Plans.Remove($a[1]); return }
        '/query' { $u = $script:PC.Usb[$a[1]]; if (-not $u) { $u = @{ Ac = 1; Dc = 1 } }; return "    Current AC Power Setting Index: 0x{0:x8}`n    Current DC Power Setting Index: 0x{1:x8}" -f $u.Ac, $u.Dc }
        '/setacvalueindex' { if (-not $script:PC.Usb[$a[1]]) { $script:PC.Usb[$a[1]] = @{ Ac = 1; Dc = 1 } }; $script:PC.Usb[$a[1]].Ac = [int]$a[4]; return }
        '/setdcvalueindex' { if (-not $script:PC.Usb[$a[1]]) { $script:PC.Usb[$a[1]] = @{ Ac = 1; Dc = 1 } }; $script:PC.Usb[$a[1]].Dc = [int]$a[4]; return }
    }
}
function Get-LioPowerOverlay { return $script:PC.Overlay }
function Set-LioPowerOverlay($g) { $script:PC.Overlay = $g; return $true }
function Test-LioOnBattery { return $false }
$script:PC.UserMode = $null
function Get-LioUserPowerMode { return $script:PC.UserMode }
function Set-LioUserPowerMode($g) { if ($script:PC.UserMode) { $script:PC.UserMode = $g }; return [bool]$script:PC.UserMode }
$script:NicKey = 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}\0001'
function Get-LioNicKey($g) { return $script:NicKey }

$script:DISP = @(@{ Device = '\\.\DISPLAY1'; Width = 1920; Height = 1080; CurrentHz = 60; MaxHz = 144 })
function Get-LioDisplays { foreach ($d in $script:DISP) { [pscustomobject]$d } }
$script:DispSets = 0   # every attempt to change a display mode is counted: Lio must never make one
function Set-LioDisplayHz($Device, $Hz) { $script:DispSets++; foreach ($d in $script:DISP) { if ($d.Device -eq $Device) { $d.CurrentHz = [int]$Hz } }; return 0 }

$script:NIC = @{ 'Ethernet' = 'Enabled' }
function Get-NetAdapter { param([switch]$Physical, $ErrorAction) [pscustomobject]@{ Name = 'Ethernet'; Status = 'Up'; ifIndex = 7; InterfaceGuid = '{4F1A2B3C-1111-2222-3333-444455556666}'; MediaType = '802.3'; InterfaceDescription = 'Realtek' } }
function Get-NetAdapterPowerManagement { param($Name, $ErrorAction) [pscustomobject]@{ AllowComputerToTurnOffDevice = $script:NIC[$Name] } }
function Set-NetAdapterPowerManagement { param($Name, $AllowComputerToTurnOffDevice, [switch]$NoRestart, $ErrorAction) $script:NIC[$Name] = [string]$AllowComputerToTurnOffDevice }
$script:DNS = @('192.168.1.1')
function Get-DnsClientServerAddress { param($InterfaceIndex, $AddressFamily, $ErrorAction) [pscustomobject]@{ ServerAddresses = $script:DNS } }
function Set-DnsClientServerAddress { param($InterfaceIndex, $ServerAddresses, [switch]$ResetServerAddresses, $ErrorAction) if ($ResetServerAddresses) { $script:DNS = @('192.168.1.1') } else { $script:DNS = @($ServerAddresses) } }
function ipconfig { 'Successfully flushed the DNS Resolver Cache.' }
function Clear-DnsClientCache { param($ErrorAction) }
function Get-LioFortniteRunningFake { $false }
$script:FnRunning = $false
function Test-LioFortniteRunning { return $script:FnRunning }

# Fortnite install + settings file
$fnInstall = Join-Path $root 'Epic\Fortnite'; $exeDir = Join-Path $fnInstall 'FortniteGame\Binaries\Win64'; New-Item -ItemType Directory $exeDir -Force | Out-Null
$exe = Join-Path $exeDir 'FortniteClient-Win64-Shipping.exe'; Set-Content $exe 'x'
$man = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'; New-Item -ItemType Directory $man -Force | Out-Null
@{ AppName = 'Fortnite'; DisplayName = 'Fortnite'; InstallLocation = $fnInstall } | ConvertTo-Json | Set-Content (Join-Path $man 'ABC.item')

$profile = Join-Path $root 'Users\gamer'
$cfgDir = Join-Path $profile 'AppData\Local\FortniteGame\Saved\Config\WindowsClient'; New-Item -ItemType Directory $cfgDir -Force | Out-Null
New-Item -ItemType Directory (Join-Path $profile 'AppData\Local\Temp') -Force | Out-Null
Set-Content (Join-Path $profile 'AppData\Local\Temp\junk.tmp') ('x' * 5000); (Get-Item (Join-Path $profile 'AppData\Local\Temp\junk.tmp')).LastWriteTime = (Get-Date).AddDays(-3)
Set-Content (Join-Path $profile 'AppData\Local\Temp\fresh.tmp') 'in use by an installer'
$cfg = Join-Path $cfgDir 'GameUserSettings.ini'
$origIni = @'
[/Script/FortniteGame.FortGameUserSettings]
bUseVSync=True
bMotionBlur=True
FrameRateLimit=60.000000
PreferredRHI=dx12
[ScalabilityGroups]
sg.ResolutionQuality=100.000000
sg.ViewDistanceQuality=3
sg.AntiAliasingQuality=3
sg.ShadowQuality=3
sg.GlobalIlluminationQuality=3
sg.ReflectionQuality=3
sg.PostProcessQuality=3
sg.TextureQuality=3
sg.EffectsQuality=3
sg.FoliageQuality=3
sg.ShadingQuality=3
'@
Set-Content $cfg $origIni

# Context: player account differs from the admin who approved
$script:Ctx.Sid = 'S-1-5-21-111-1001'; $script:Ctx.UserName = 'PC\gamer'; $script:Ctx.ProfilePath = $profile; $script:Ctx.SameUser = $false
# Folder permissions, locks and accounts are covered by test-safety.ps1; here the folder is simply protected
function Get-LioAclInfo([string]$Path) { @{ OwnerSid = 'S-1-5-32-544'; Protected = $true; Rules = @(); IsLink = $false } }
function Invoke-LioNativeChecked($Exe, [object[]]$ArgList) { @{ Output = @(); ExitCode = 0 } }
function Get-LioAccountStatus([string]$Sid) { 'Exists' }
function Test-LioAdmin { $true }
$session = Open-LioSession
Check ($session.Ok) "session opened (account lock taken, folder checked): $($session.State) $($session.Problem)"
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) if ($ClassName -eq 'Win32_OperatingSystem') { [pscustomobject]@{ LastBootUpTime = $script:BootTime } } }
$script:BootTime = (Get-Date).AddHours(-3)

# Defaults a typical PC has before Lio Tweaks
Set-LioReg (Get-LioUserPath 'Control Panel\Mouse') 'MouseSpeed' 'String' '1'
Set-LioReg (Get-LioUserPath 'Control Panel\Mouse') 'MouseThreshold1' 'String' '6'
Set-LioReg (Get-LioUserPath 'Control Panel\Mouse') 'MouseThreshold2' 'String' '10'
Set-LioReg (Get-LioUserPath 'Control Panel\Keyboard') 'KeyboardDelay' 'String' '1'
Set-LioReg (Get-LioUserPath 'Control Panel\Desktop') 'MenuShowDelay' 'String' '400'
Set-LioReg (Get-LioMachinePath 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile') 'NetworkThrottlingIndex' 'DWord' 10
Set-LioReg (Get-LioUserPath 'Software\Microsoft\DirectX\UserGpuPreferences') 'DirectXUserGlobalSettings' 'String' 'VRROptimizeEnable=0;'
Set-LioReg (Get-LioUserPath 'Control Panel\Accessibility\StickyKeys') 'Flags' 'String' '511'   # Sticky Keys turned ON by this user
$logsDir = Join-Path $script:LioRoot 'logs'; New-Item -ItemType Directory $logsDir -Force | Out-Null
for ($i = 1; $i -le 15; $i++) { $f = Join-Path $logsDir ("lio-202501{0:D2}-120000.txt" -f $i); Set-Content $f 'old log'; (Get-Item $f).LastWriteTime = (Get-Date).AddDays(-40 - $i) }
foreach ($i in 1, 2) { Set-Content (Join-Path $logsDir ("lio-2026111{0}-120000.txt" -f $i)) 'recent log' }
Set-Content (Join-Path $logsDir 'my-notes.txt') 'not a Lio file'; (Get-Item (Join-Path $logsDir 'my-notes.txt')).LastWriteTime = (Get-Date).AddDays(-90)
Set-Content (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-999-1002.backup.ini') 'orphan'
$snapshot = $script:REG.Clone()

# ---------------- run ----------------
$tw = Get-LioTweaks @('fps', 'input', 'network')
Check ($tw.Count -eq 20) "catalog has 20 tweaks (got $($tw.Count))"
Invoke-LioScan $tw
foreach ($t in $tw) { Write-Host ("SCAN  {0,-48} {1,-12} {2}" -f $t.Name, $t.State, $t.Detail) }
Check (@($tw | Where-Object { $_.State -eq 'Unknown' }).Count -eq 0) 'no tweak failed to scan'

# per-user writes go to the player's hive, never HKCU
Check (-not ($script:REG.Keys | Where-Object { $_ -match 'HKEY_CURRENT_USER|^HKCU' })) 'nothing written to HKCU'

$script:Ctx.Options.FortnitePreset = 'smooth'
($tw | Where-Object Id -eq 'dns-cloudflare').Selected = $true
$sum = Invoke-LioApply $tw $null
foreach ($t in $tw) { Write-Host ("APPLY {0,-48} {1,-10} {2}" -f $t.Name, $t.Result, $t.Detail) }
Check ($sum.Failed -eq 0) "no failures on apply (failed $($sum.Failed))"
Check ($sum.Restart) 'restart flagged'
Check (Get-LioRestartPending) 'restart pending after apply'

# Verify the real values
$u = { param($s, $n) (Get-LioReg (Get-LioUserPath $s) $n).Value }
Check ((& $u 'System\GameConfigStore' 'GameDVR_Enabled') -eq 0) 'Game DVR off'
Check ((& $u 'Control Panel\Mouse' 'MouseSpeed') -eq '0') 'mouse accel off'
Check ((& $u 'Control Panel\Accessibility\StickyKeys' 'Flags') -eq '507') 'sticky keys stays ON, only hotkey bit cleared'
Check ((& $u 'Control Panel\Accessibility\ToggleKeys' 'Flags') -eq '58') 'toggle keys hotkey off'
Check (($tw | Where-Object Id -eq 'mouse-accel').Detail -match 'sign out') 'other-account mouse change says sign out'
Check ((Get-LioReg (Get-LioMachinePath 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers') 'HwSchMode').Value -eq 2) 'HAGS on'
Check ((Get-LioReg (Get-LioMachinePath 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile') 'NetworkThrottlingIndex').Value -eq -1) 'throttling ffffffff'
$dx = & $u 'Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings'
Check ($dx -match 'VRROptimizeEnable=0' -and $dx -match 'SwapEffectUpgradeEnable=1') "windowed opt merged ($dx)"
Check ((& $u 'Software\Microsoft\DirectX\UserGpuPreferences' $exe) -eq 'GpuPreference=2;') 'Fortnite GPU pref'
# Exact values for the four tweaks the 2026-12-06 review found without apply assertions
$vfx = @(@((& $u 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'), (& $u 'Control Panel\Desktop\WindowMetrics' 'MinAnimate'), (& $u 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations'), (& $u 'Control Panel\Desktop' 'MenuShowDelay')))
Check ($vfx[0] -eq 0 -and (Get-LioReg (Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') 'EnableTransparency').Kind -eq 'DWord' -and $vfx[1] -eq '0' -and $vfx[2] -eq 0 -and $vfx[3] -eq '100') "visual-effects exact values (transparency DWord 0, MinAnimate '0', TaskbarAnimations 0, MenuShowDelay '100'; got $($vfx -join ', '))"
$cdm = 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
$tips = @((& $u $cdm 'SubscribedContent-338389Enabled'), (& $u $cdm 'SystemPaneSuggestionsEnabled'), (& $u $cdm 'SoftLandingEnabled'), (& $u 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled'))
Check (@($tips | Where-Object { $_ -ne 0 }).Count -eq 0 -and $tips.Count -eq 4) "windows-tips exact values (all four DWord 0; got $($tips -join ', '))"
Check ((& $u 'Control Panel\Keyboard' 'KeyboardDelay') -eq '0' -and (& $u 'Control Panel\Keyboard' 'KeyboardSpeed') -eq '31') "keyboard-repeat exact values (KeyboardDelay '0', KeyboardSpeed '31')"
$dop = Get-LioReg (Get-LioMachinePath 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization') 'DODownloadMode'
Check ($dop.Kind -eq 'DWord' -and $dop.Value -eq 0) "delivery-optimization exact value (machine policy DODownloadMode DWord 0; got $($dop.Kind) $($dop.Value))"
Check ($script:DISP[0].CurrentHz -eq 60 -and $script:DispSets -eq 0 -and -not $script:Backup.ContainsKey('refresh-rate')) "refresh rate NOT changed by Optimize (still $($script:DISP[0].CurrentHz) Hz, $script:DispSets display change(s), no backup entry)"
Check ($script:PC.Active -ne '381b4222-f694-41f0-9685-ff5bb260df2e' -and $script:PC.Plans[$script:PC.Active] -eq 'Void Gaming Tweaks Performance') 'power plan active'
Check ($script:PC.Usb[$script:PC.Active].Ac -eq 0) 'usb suspend off on active plan'
Check ((Get-LioReg $script:NicKey 'PnPCapabilities').Value -eq 24) 'nic power saving off (PnPCapabilities=24)'
Check (($script:DNS -join ',') -eq '1.1.1.1,1.0.0.1') 'dns cloudflare'
$ini = Get-Content $cfg
Check ($ini -contains 'bUseVSync=False' -and $ini -contains 'bMotionBlur=False' -and $ini -contains 'FrameRateLimit=144.000000') 'fortnite vsync/blur/cap'
Check ($ini -contains 'sg.ShadowQuality=0' -and $ini -contains 'sg.TextureQuality=3' -and $ini -contains 'PreferredRHI=dx12') 'fortnite smooth preset keeps textures + RHI'
Check (Test-Path (Join-Path $profile 'AppData\Local\Temp\junk.tmp')) 'user Temp files are never touched (old file kept)'
Check (Test-Path (Join-Path $profile 'AppData\Local\Temp\fresh.tmp')) 'user Temp files are never touched (new file kept)'
Check (@(Get-ChildItem $logsDir -Filter 'lio-*.txt').Count -eq 10) "old Lio logs cleaned, newest 10 kept ($(@(Get-ChildItem $logsDir -Filter 'lio-*.txt').Count) left)"
Check (Test-Path (Join-Path $logsDir 'my-notes.txt')) 'unrelated file in the logs folder kept'
Check (Test-Path (Join-Path $script:LioRoot 'Fortnite-GameUserSettings-S-1-5-21-999-1002.backup.ini')) 'Fortnite backup copy that no backup mentions is kept (cleanup never deletes original copies)'
Check (Test-Path $script:Backup['fortnite-settings'].Copy) 'Fortnite backup copy still needed for Undo is kept'

# Re-run: everything should be "already optimal", nothing duplicated
$tw2 = Get-LioTweaks @('fps', 'input', 'network'); ($tw2 | Where-Object Id -eq 'dns-cloudflare').Selected = $true
Invoke-LioScan $tw2
$plans = $script:PC.Plans.Count
$sum2 = Invoke-LioApply $tw2 $null
Check ($sum2.Failed -eq 0 -and $sum2.Applied -eq 1) "second run only re-runs the DNS flush (applied $($sum2.Applied), optimal $($sum2.Optimal))"
Check ($script:PC.Plans.Count -eq $plans) 'no duplicate power plans'

# Restart detection clears after reboot
$script:BootTime = (Get-Date).AddMinutes(5)
Check (-not (Get-LioRestartPending)) 'restart cleared after reboot'

# Undo everything (in a NEW session: backup reloaded from disk, like a real user coming back later)
Read-LioBackup
$sumU = Invoke-LioUndo $tw2 $null
Check ($sumU.Failed -eq 0) "undo no failures ($($sumU.Failed))"
$diff = @()
foreach ($k in $snapshot.Keys) { if (-not $script:REG.ContainsKey($k) -or [string]$script:REG[$k].Value -ne [string]$snapshot[$k].Value) { $diff += "changed $k" } }
foreach ($k in $script:REG.Keys) { if (-not $snapshot.ContainsKey($k)) { $diff += "left $k" } }
Check ($diff.Count -eq 0) ("registry restored exactly: " + ($diff -join '; '))
$kinds = @(foreach ($k in $snapshot.Keys) { if ($script:REG.ContainsKey($k) -and [string]$script:REG[$k].Kind -ne [string]$snapshot[$k].Kind) { "$k $($snapshot[$k].Kind)->$($script:REG[$k].Kind)" } })
Check ($kinds.Count -eq 0) ("registry value types restored exactly: " + ($kinds -join '; '))
# The four changes that had no apply check: original type and value back, or removed if they did not exist before
$four = @(
    @((Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'), 'EnableTransparency'), @((Get-LioUserPath 'Control Panel\Desktop\WindowMetrics'), 'MinAnimate'),
    @((Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'), 'TaskbarAnimations'), @((Get-LioUserPath 'Control Panel\Desktop'), 'MenuShowDelay'),
    @((Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'), 'SubscribedContent-338389Enabled'), @((Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'), 'SystemPaneSuggestionsEnabled'),
    @((Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'), 'SoftLandingEnabled'), @((Get-LioUserPath 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'), 'ScoobeSystemSettingEnabled'),
    @((Get-LioUserPath 'Control Panel\Keyboard'), 'KeyboardDelay'), @((Get-LioUserPath 'Control Panel\Keyboard'), 'KeyboardSpeed'),
    @((Get-LioMachinePath 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'), 'DODownloadMode'))
$bad4 = @(foreach ($v in $four) { $k = "$($v[0])|$($v[1])"
    if ($snapshot.ContainsKey($k)) { if (-not $script:REG.ContainsKey($k) -or $script:REG[$k].Kind -ne $snapshot[$k].Kind -or [string]$script:REG[$k].Value -ne [string]$snapshot[$k].Value) { "$($v[1]) not back" } }
    elseif ($script:REG.ContainsKey($k)) { "$($v[1]) not removed" } })
Check ($bad4.Count -eq 0) "visual-effects, windows-tips, keyboard-repeat, delivery-optimization: originals back with their types, or removed ($($bad4 -join '; '))"
Check ($script:PC.Active -eq '381b4222-f694-41f0-9685-ff5bb260df2e') 'original plan restored'
Check ($script:PC.Plans.Count -eq 2) 'lio plan deleted'
Check ($script:DISP[0].CurrentHz -eq 60 -and $script:DispSets -eq 0) "refresh rate untouched by Undo ($script:DispSets display change(s))"
Check (-not (Get-LioReg $script:NicKey 'PnPCapabilities').Exists) 'nic restored'
Check (($script:DNS -join ',') -eq '192.168.1.1') 'dns restored'
Check (((Get-Content $cfg) -join "`n") -eq ($origIni.Trim() -replace "`r", '')) 'fortnite ini restored'
Check ($script:Backup.Count -eq 0) "backup empty after undo ($($script:Backup.Keys -join ','))"

# ---------------- edge cases ----------------
# Fortnite open -> skipped with a reason, not failed
$script:FnRunning = $true
$t3 = Get-LioTweaks @('fps'); Invoke-LioScan $t3; $s3 = Invoke-LioApply $t3 $null
$f = $t3 | Where-Object Id -eq 'fortnite-settings'
Check ($f.Result -eq 'Skipped' -and $f.Detail -match 'Close Fortnite') "fortnite running -> skipped ($($f.Result))"
$script:FnRunning = $false
[void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null)

# Write blocked -> reported as Failed with the reason
$script:ReadOnlyKey = 'GameDVR_Enabled'
$t4 = Get-LioTweaks @('fps'); Invoke-LioScan $t4; [void](Invoke-LioApply $t4 $null)
$g = $t4 | Where-Object Id -eq 'game-dvr'
Check ($g.Result -eq 'Failed' -and $g.Detail -match 'denied') "blocked write -> Failed ($($g.Detail))"
$script:ReadOnlyKey = $null
[void](Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null)

# Laptop with Modern Standby -> power mode overlay
$script:PC.ModernStandby = $true
$t5 = Get-LioTweaks @('fps'); Invoke-LioScan $t5; [void](Invoke-LioApply $t5 $null)
Check ($script:PC.Overlay -eq 'ded574b5-45a0-4f42-8737-46345c09c238') 'laptop power mode best performance'
[void](Invoke-LioUndo $t5 $null)
Check ($script:PC.Overlay -eq '00000000-0000-0000-0000-000000000000') 'laptop power mode restored'
$script:PC.ModernStandby = $false

# Desktop where no high-performance plan can be created (non-English / OEM) -> falls back to power mode
$script:PC.NoUltimate = $true; $script:PC.Plans.Remove('8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')
function script:Invoke-PowercfgOrig { }
$t7 = Get-LioTweaks @('fps'); Invoke-LioScan $t7; [void](Invoke-LioApply $t7 $null)
$pp = $t7 | Where-Object Id -eq 'power-plan'
Check ($pp.Result -eq 'Applied' -and $script:PC.Overlay -eq 'ded574b5-45a0-4f42-8737-46345c09c238') "no perf plan -> power mode fallback ($($pp.Result): $($pp.Detail))"
$t7b = Get-LioTweaks @('fps'); Invoke-LioScan $t7b
Check (($t7b | Where-Object Id -eq 'power-plan').State -eq 'Optimal') 'fallback detected as optimal on rescan'
[void](Invoke-LioUndo $t7 $null)
Check ($script:PC.Overlay -eq '00000000-0000-0000-0000-000000000000') 'fallback undone'

# Windows 10: Windows-11-only tweak is "not available", never "applied"
$script:Ctx.Build = 19045
$t8 = Get-LioTweaks @('fps'); Invoke-LioScan $t8
Check (($t8 | Where-Object Id -eq 'windowed-opt').State -eq 'Unsupported') 'win10 -> windowed opt unsupported'
$script:Ctx.Build = 18363
$t8 = Get-LioTweaks @('fps'); Invoke-LioScan $t8
Check (($t8 | Where-Object Id -eq 'gpu-scheduling').State -eq 'Unsupported') 'old win10 -> HAGS unsupported'
$script:Ctx.Build = 22631

# Undo that cannot be verified is reported as Failed and the backup is kept
$tw9 = Get-LioTweaks @('fps'); Invoke-LioScan $tw9; [void](Invoke-LioApply $tw9 $null)
$script:ReadOnlyKey = 'GameDVR_Enabled'
$u9 = Invoke-LioUndo $tw9 $null
Check ((($tw9 | Where-Object Id -eq 'game-dvr').Result -eq 'Failed') -and (Get-LioBackupEntry 'game-dvr')) 'blocked undo -> Failed, backup kept'
$script:ReadOnlyKey = $null
$u9b = Invoke-LioUndo $tw9 $null
Check (-not (Get-LioBackupEntry 'game-dvr')) 'retry undo works'

# Restart reminder survives a second run that needs no restart
Save-LioState @{ LastApply = (Get-Date).ToString('o'); RestartPending = $false; RestartFor = @() }
$script:BootTime = (Get-Date).AddHours(-1)
Add-LioRestartReasons @('GPU scheduling'); Add-LioRestartReasons @()
Check ((@(Get-LioRestartPending)) -contains 'GPU scheduling') 'restart reminder kept until reboot'

# Windows 11 laptop: user power mode API present; Windows ignores the overlay but accepts the user mode
$script:PC.ModernStandby = $true; $script:PC.UserMode = '00000000-0000-0000-0000-000000000000'
$t10 = Get-LioTweaks @('fps'); Invoke-LioScan $t10; [void](Invoke-LioApply $t10 $null)
Check ((($t10 | Where-Object Id -eq 'power-plan').Result -eq 'Applied') -and $script:PC.UserMode -eq 'ded574b5-45a0-4f42-8737-46345c09c238') 'win11 laptop: Settings power mode set to Best performance'
[void](Invoke-LioUndo $t10 $null)
Check ($script:PC.UserMode -eq '00000000-0000-0000-0000-000000000000') 'win11 laptop: power mode restored'
# Modern Standby PC where Windows refuses power mode -> falls back to a performance plan
$script:PC.UserMode = $null
function Set-LioPowerOverlay($g) { return $true }
$script:PC.Plans['8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'] = 'High performance'
$t11 = Get-LioTweaks @('fps'); Invoke-LioScan $t11; [void](Invoke-LioApply $t11 $null)
$p11 = $t11 | Where-Object Id -eq 'power-plan'
Check ($p11.Result -eq 'Applied' -and $script:PC.Plans[$script:PC.Active] -eq 'Void Gaming Tweaks Performance') "power mode refused -> performance plan instead ($($p11.Detail))"
$t11b = Get-LioTweaks @('fps'); Invoke-LioScan $t11b
Check (($t11b | Where-Object Id -eq 'power-plan').State -eq 'Optimal') 'plan fallback shows Already optimal on rescan'
[void](Invoke-LioUndo $t11 $null)
Check ($script:PC.Plans.Count -eq 2) "plan fallback undone ($($script:PC.Plans.Count) plans)"
function Set-LioPowerOverlay($g) { $script:PC.Overlay = $g; return $true }
$script:PC.ModernStandby = $false

# Fortnite not installed -> not available, unticked, no failure
Remove-Item (Join-Path $man 'ABC.item'); Remove-Item $cfg
$t6 = Get-LioTweaks @('fps'); Invoke-LioScan $t6
Check ((($t6 | Where-Object Id -eq 'fortnite-gpu').State -eq 'Unsupported') -and -not ($t6 | Where-Object Id -eq 'fortnite-gpu').Selected) 'no fortnite -> unsupported + unticked'
$s6 = Invoke-LioApply $t6 $null
Check ($s6.Failed -eq 0) 'no fortnite -> no failures'
[void](Invoke-LioUndo $t6 $null)

# Tampered backup: Undo must refuse entries that don't belong to the tweak
$tw12 = Get-LioTweaks @('fps'); Invoke-LioScan $tw12; [void](Invoke-LioApply $tw12 $null)
$dvr = $script:Backup['game-dvr']
$evil = [ordered]@{ Scope = 'Machine'; Sub = 'SOFTWARE\LioEvil'; Name = 'Debugger'; Existed = $true; Kind = 'String'; Value = 'evil.exe' }
$dvr.Values = @($dvr.Values) + $evil
$script:Backup['fortnite-settings'] = @{ Type = 'file'; File = 'C:\Windows\win.ini'; Copy = (Join-Path $script:LioRoot 'x.ini') }
Save-LioBackup; Read-LioBackup
$u12 = Invoke-LioUndo (Get-LioTweaks @('fps', 'input', 'network')) $null
Check (-not (Get-LioReg (Get-LioMachinePath 'SOFTWARE\LioEvil') 'Debugger').Exists) 'tampered backup: extra registry value is NOT written'
Check ($u12.Failed -ge 2) "tampered backup entries reported as failed ($($u12.Failed))"
$script:Backup = @{}; Save-LioBackup

# Frame cap is never lowered: unlimited (0) stays unlimited, a higher cap stays, a lower cap is raised to the monitor max
$fnRoot2 = Join-Path $root 'Epic2'; $exe2Dir = Join-Path $fnRoot2 'FortniteGame\Binaries\Win64'; New-Item -ItemType Directory $exe2Dir -Force | Out-Null
Set-Content (Join-Path $exe2Dir 'FortniteClient-Win64-Shipping.exe') 'x'
@{ AppName = 'Fortnite'; DisplayName = 'Fortnite'; InstallLocation = $fnRoot2 } | ConvertTo-Json | Set-Content (Join-Path $man 'ABC2.item')
New-Item -ItemType Directory $cfgDir -Force | Out-Null
$script:DISP[0].CurrentHz = 144
foreach ($case in @(@('0.000000', '0.000000'), @('240.000000', '240.000000'), @('60.000000', '144.000000'))) {
    Set-Content $cfg ("[/Script/FortniteGame.FortGameUserSettings]`nbUseVSync=True`nbMotionBlur=True`nFrameRateLimit=$($case[0])`n[ScalabilityGroups]`nsg.ShadowQuality=3")
    $script:Backup = @{}; Save-LioBackup
    $script:Ctx.Options.FortnitePreset = 'smooth'
    $tf = Get-LioTweaks @('fps') | Where-Object Id -eq 'fortnite-settings'; Invoke-LioScan @($tf); [void](Invoke-LioApply @($tf) $null)
    $got = (Read-LioIniValues (Get-Content $cfg) @('FrameRateLimit'))['FrameRateLimit']
    Check ($got -eq $case[1]) "frame cap $($case[0]) -> $got (expected $($case[1]))"
    [void](Invoke-LioUndo @($tf) $null)
}
$fpsItems = @(Get-LioFpsCheck)
Check (($fpsItems | ForEach-Object Text) -join ' ' -match 'frame cap') "FPS limits check runs and reports the frame cap ($($fpsItems.Count) items)"
Remove-Item (Join-Path $man 'ABC2.item'), $cfg -ErrorAction SilentlyContinue

# PC Check / FPS check are READ-ONLY: walk every function they call and refuse anything that changes something
$engAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../app/LioEngine.ps1'), [ref]$null, [ref]$null)
$fnDefs = @{}; foreach ($f in $engAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $fnDefs[$f.Name] = $f }
$badVerbs = 'Set', 'Remove', 'Clear', 'Copy', 'Move', 'Rename', 'Start', 'Stop', 'Restart', 'Enable', 'Disable', 'Register', 'Unregister', 'Install', 'Uninstall', 'Update', 'Out', 'Export', 'Add', 'Write', 'Save', 'Protect', 'Invoke', 'Checkpoint', 'Reset', 'Push', 'Send'
$okCmds = 'Start-Sleep', 'Invoke-Powercfg', 'Invoke-LioNative', 'Invoke-CimMethod', 'Add-Type'   # Add-Type only loads Lio Tweaks' own helper code into memory
$badMembers = 'WriteAllText', 'WriteAllLines', 'WriteAllBytes', 'Delete', 'SetValue', 'DeleteValue', 'Kill', 'SetFrequency', 'SetOverlay', 'SetUserAcMode', 'SetAccessControl', 'CreateSubKey'
$seen = @{}; $todo = New-Object System.Collections.Queue; foreach ($n in 'Get-LioPcCheck', 'Get-LioFpsCheck', 'Get-LioLiveLoad', 'New-LioFpsItem') { $todo.Enqueue($n) }
$violations = @()
while ($todo.Count) {
    $n = $todo.Dequeue(); if ($seen[$n]) { continue }; $seen[$n] = $true
    $f = $fnDefs[$n]; if (-not $f) { continue }
    foreach ($c in $f.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $cn = $c.GetCommandName(); if (-not $cn) { continue }
        if ($fnDefs.ContainsKey($cn)) { $todo.Enqueue($cn) }
        $verb = ($cn -split '-')[0]
        if ($cn -notin $okCmds -and $verb -in $badVerbs) { $violations += "$n calls $cn" }
        if ($cn -eq 'Invoke-Powercfg' -and ($c.Extent.Text -match '/set|/change|/delete|-duplicate|/import')) { $violations += "$n changes power settings" }
        if ($cn -eq 'Invoke-CimMethod' -and $c.Extent.Text -notmatch 'GetOwner') { $violations += "$n calls a CIM method" }
    }
    foreach ($m in $f.FindAll({ $args[0] -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) { if ([string]$m.Member -in $badMembers) { $violations += "$n calls .$($m.Member)()" } }
}
Check ($violations.Count -eq 0) ("PC Check / FPS check are read-only ($($seen.Count) functions walked): " + ($violations -join '; '))

# The FPS check names the frame cap as the most likely limit when it sits at/below the screen rate
New-Item -ItemType Directory $cfgDir -Force | Out-Null
Set-Content $cfg "[/Script/FortniteGame.FortGameUserSettings]`nbUseVSync=False`nFrameRateLimit=60.000000`n[ScalabilityGroups]`nsg.ShadowQuality=3"
$h0 = (Get-FileHash $cfg).Hash
$fc = @(Get-LioFpsCheck)
Check ($fc[0].Area -eq 'MOST LIKELY LIMIT' -and $fc[0].Text -match 'frame cap \(60 FPS\)') "most likely limit: $($fc[0].Text)"
Check (@($fc | Where-Object { $_.Text -match 'What to do:' }).Count -ge 3) 'items explain what to do'
Check ((Get-FileHash $cfg).Hash -eq $h0) 'FPS check did not touch the Fortnite settings file'
Remove-Item $cfg

# Support report: one file, personal names removed
$rd = Join-Path $root 'report'; New-Item -ItemType Directory $rd -Force | Out-Null
$lg = Join-Path $script:LioRoot 'logs'; New-Item -ItemType Directory $lg -Force | Out-Null
Set-Content (Join-Path $lg 'lio-20261116-120000.txt') "[12:00:00] Optimizing account: PC\gamer (S-1-5-21-111-1001); profile $profile; host $env:COMPUTERNAME"
$rep = New-LioSupportReport $lg @('fps') $rd
$rt = Get-Content $rep -Raw
Check ((Test-Path $rep) -and $rt -match 'SUPPORT REPORT' -and $rt -match 'WHAT LIMITS FORTNITE FPS') "support report saved ($([IO.Path]::GetFileName($rep)))"
Check ($rt -notmatch 'S-1-5-21-111-1001' -and $rt -notmatch '\bgamer\b' -and $rt -notmatch [regex]::Escape($profile)) 'report has no account ID, account name or profile path'

# Pack filtering
Check ((Get-LioTweaks @('network')).Count -eq 5) 'network pack has 5'
Check (-not ((Get-LioTweaks @('input')).Id -contains 'fortnite-settings')) 'input pack excludes fortnite'

# Fortnite "keep" preset only touches vsync/blur/cap
Check (-not (Get-LioFortniteTargets).Contains('sg.ShadowQuality') -eq $false) 'smooth preset has sg values'
$script:Ctx.Options.FortnitePreset = 'keep'
Check (-not (Get-LioFortniteTargets).Contains('sg.ShadowQuality')) 'keep preset leaves graphics'

# ---------------- refresh rate: check only, never changed (Step 2) ----------------
Write-Host ''; Write-Host '== Refresh rate is only checked, never changed'
$script:DISP = @(@{ Device = '\\.\DISPLAY1'; Width = 2560; Height = 1440; CurrentHz = 60; MaxHz = 144 }, @{ Device = '\\.\DISPLAY2'; Width = 1920; Height = 1080; CurrentHz = 75; MaxHz = 75 })
$script:DispSets = 0; $script:Backup = @{}; Save-LioBackup
$tr = Get-LioTweaks @('fps', 'input') | Where-Object Id -eq 'refresh-rate'
Check ($tr -and -not $tr.Selected -and -not $tr.Recommended -and $tr.CheckOnly) "refresh-rate is a check-only item, never ticked by default (selected=$($tr.Selected), recommended=$($tr.Recommended), checkOnly=$($tr.CheckOnly))"
Invoke-LioScan @($tr)
Check ($tr.State -eq 'NotApplied' -and $tr.Detail -match '60 Hz' -and $tr.Detail -match '144 Hz' -and $tr.Detail -match 'Advanced display' -and -not $tr.Selected) "check message names the rates and the Windows Settings page ($($tr.Detail))"
$tr.Selected = $true   # as a caller (or the Hub) could do
$sr = Invoke-LioApply @($tr) $null
Check ($tr.Result -eq 'Skipped' -and $sr.Applied -eq 0 -and $tr.Detail -match 'Advanced display' -and $script:DispSets -eq 0 -and $script:DISP[0].CurrentHz -eq 60 -and -not $script:Backup.ContainsKey('refresh-rate')) "explicitly selected: skipped with the Settings steps, no display change, no backup entry ($($tr.Result): $($tr.Detail))"
foreach ($pid2 in (Get-LioPresets).Keys) {
    $tp = Get-LioTweaks @('fps', 'input', 'network'); Invoke-LioScan $tp
    $sel = Select-LioPreset $tp $pid2
    [void](Invoke-LioApply $tp $null)
    Check (-not ((Get-LioPresets)[$pid2].Ids -contains 'refresh-rate') -and $sel.Selected -notcontains 'refresh-rate' -and $script:DispSets -eq 0 -and $script:DISP[0].CurrentHz -eq 60 -and $script:DISP[1].Width -eq 1920) "preset '$pid2': refresh rate not in it, no display change ($script:DispSets)"
    [void](Invoke-LioUndo $tp $null)
}
$script:DISP[0].CurrentHz = 144; $tr = Get-LioTweaks @('fps') | Where-Object Id -eq 'refresh-rate'; Invoke-LioScan @($tr)
Check ($tr.State -eq 'Optimal' -and $script:DispSets -eq 0) "already at the highest rate: shown as already optimal ($($tr.Detail))"
$ex = Get-LioExplanation $tr
Check ($ex -notmatch 'Sets each monitor' -and $ex -notmatch 'Undo puts the old rate back' -and $ex -match '(?i)never changes') "explanation says Lio never changes it ($ex)"
$script:DISP[0].CurrentHz = 60; $scr = @(Get-LioFpsCheck -NoLive | Where-Object { $_.Area -eq 'Screen' })
Check ($scr.Count -eq 1 -and ($scr[0].Text -notmatch 'Click Optimize') -and $scr[0].Text -match 'Advanced display' -and $script:DispSets -eq 0) "PC Check screen tip points to Windows Settings, not to Optimize ($($scr[0].Text))"
# No code anywhere that can change a display mode
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
# The Windows app files must always be present and scanned: a missing one is a FAIL, never a silent skip.
$coreFiles = @('packs-src/app/LioEngine.ps1', 'packs-src/app/LioApp.ps1', 'packs-src/app/LioControlCenter.ps1')
$missingCore = @($coreFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $repoRoot $_)) })
Check ($missingCore.Count -eq 0) "Windows app files present for the display-mode scan (missing: $($missingCore -join ', '))"
$scanFiles = @($coreFiles | Where-Object { Test-Path -LiteralPath (Join-Path $repoRoot $_) })
# Lio Hub lives in hub/ on lio-hub-rebuild. If this checkout has hub/, every Hub part must be there and is scanned
# (a missing part is a FAIL). If hub/ is absent as a whole (e.g. the void-rebuild website branch), that is
# reported as a note and the Hub scan runs on the Hub branch instead.
if (Test-Path -LiteralPath (Join-Path $repoRoot 'hub')) {
    $bridge = 'hub/src-tauri/engine/lio-engine-bridge.ps1'
    $rs = @(Get-ChildItem (Join-Path $repoRoot 'hub/src-tauri/src') -Filter *.rs -ErrorAction SilentlyContinue | ForEach-Object { 'hub/src-tauri/src/' + $_.Name })
    $hubJs = @(Get-ChildItem (Join-Path $repoRoot 'hub/ui/js') -Recurse -Filter *.js -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($repoRoot.Length + 1) -replace '\\', '/' })
    Check ((Test-Path -LiteralPath (Join-Path $repoRoot $bridge)) -and $rs.Count -gt 0 -and $hubJs.Count -gt 0) "Lio Hub parts present for the scan (bridge: $(Test-Path -LiteralPath (Join-Path $repoRoot $bridge)), Rust files: $($rs.Count), UI files: $($hubJs.Count))"
    $scanFiles += @($bridge | Where-Object { Test-Path -LiteralPath (Join-Path $repoRoot $_) }) + $rs + $hubJs
} else {
    Write-Host "  NOTE: no hub/ folder in this checkout, so Lio Hub files are not scanned here (they are scanned on lio-hub-rebuild)."
}
# Website scripts (when this checkout has the website) are scanned too.
$webJs = @(Get-ChildItem (Join-Path $repoRoot 'public/assets/js') -Filter *.js -ErrorAction SilentlyContinue | ForEach-Object { 'public/assets/js/' + $_.Name })
$scanFiles += $webJs
$hits = @(foreach ($f in $scanFiles) { Select-String -LiteralPath (Join-Path $repoRoot $f) -Pattern 'ChangeDisplaySettings|SetFrequency|Set-LioDisplayHz|CDS_UPDATEREGISTRY|DM_DISPLAYFREQUENCY' | ForEach-Object { "$f`:$($_.LineNumber)" } })
Check ($scanFiles.Count -ge $coreFiles.Count -and $hits.Count -eq 0) "no code that can change a display mode ($($scanFiles.Count) files scanned: $($coreFiles.Count) Windows app, $($webJs.Count) website, $($scanFiles.Count - $coreFiles.Count - $webJs.Count) Lio Hub; found: $($hits -join ', '))"
$copyFiles = @('tools/build_void_packs.py', 'public/products.json', 'public/void-products.json', 'public/assets/js/optimize.js') | Where-Object { Test-Path -LiteralPath (Join-Path $repoRoot $_) }
$copyHits = @(foreach ($f in $copyFiles) { Select-String -LiteralPath (Join-Path $repoRoot $f) -Pattern '(?i)sets your monitor to its highest|monitor set to its highest|sets the screen to' | ForEach-Object { "$f`:$($_.LineNumber)" } })
Check ($copyHits.Count -eq 0) "no pack text or product page claims Lio Tweaks sets the refresh rate (found: $($copyHits -join ', '))"

Write-Host ""
Write-Host "PASSED $script:passes  FAILED $script:fails"
Remove-Item $root -Recurse -Force
if ($script:fails) { exit 1 }
