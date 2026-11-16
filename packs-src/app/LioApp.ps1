<#
  LIO TWEAKS OPTIMIZER - app window
  Open it, click the big button, restart when asked. That's it.
#>
param([switch]$NoElevate, [switch]$SelfTest, [switch]$Tray)
# -Tray: started by 'Start with Windows' (Ultimate). Opens Lio Control Center in the tray without admin rights.

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
# Any unexpected error inside a button or timer is logged instead of freezing the app behind a crash dialog
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
[System.Windows.Forms.Application]::add_ThreadException({ param($s, $e)
    try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "UNEXPECTED ERROR: $($e.Exception.Message)" } } catch { }
    $script:SelfTestErrors += "unexpected: $($e.Exception.Message)"
})

# Lio Tweaks never hides its windows: the launcher's console stays visible while the app runs.

$script:SelfTestAnswers = @()
function Show-Fatal($msg) {
    if ($SelfTest) { Write-Output "FATAL: $msg"; return }
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Lio Tweaks', 'OK', 'Error')
}
# All pop-ups go through here so they are logged (and answered automatically in self-test mode)
function Show-Ask($text, $caption, $buttons = 'OK', $icon = 'Information', $selfTestAnswer = 'OK') {
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "POPUP [$caption] $($text -replace "`r?`n", ' | ')" }
    if ($SelfTest) { $script:SelfTestAnswers += "$caption => $selfTestAnswer"; return $selfTestAnswer }
    return [string][System.Windows.Forms.MessageBox]::Show($text, $caption, $buttons, $icon)
}

try {
    . (Join-Path $here 'LioEngine.ps1')

    $script:IsAdmin = Test-LioAdmin
    if (-not $script:IsAdmin -and -not $Tray) {
        if (-not $NoElevate -and -not $SelfTest) {
            try {
                Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$($MyInvocation.MyCommand.Path)`"") -ErrorAction Stop
            } catch {
                Show-Fatal "Lio Tweaks needs administrator permission to change Windows settings.`n`nRun it again and click Yes when Windows asks. On a family or school PC, ask the person with the administrator password to type it in - Lio Tweaks will still optimize YOUR account."
            }
            return
        }
        Show-Fatal 'Lio Tweaks needs administrator permission to optimize Windows. Please click Yes when Windows asks.'
        exit 2
    }

    $packInfo = @{ pack = 'ultimate'; title = 'Ultimate Bundle'; packs = @('fps', 'input', 'network') }
    $pj = Join-Path $here 'pack.json'
    if (Test-Path $pj) { $j = Get-Content $pj -Raw | ConvertFrom-Json; $packInfo = @{ pack = $j.pack; title = $j.title; packs = @($j.packs) } }

    Initialize-LioContext
    if (-not $script:IsAdmin) {
        # Without admin rights Windows only lets Lio Tweaks change the account it runs as, so that is the account it uses
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        $script:Ctx.Sid = $me.User.Value; $script:Ctx.UserName = $me.Name; $script:Ctx.ProfilePath = $env:USERPROFILE; $script:Ctx.SameUser = $true
        $script:BackupFile = Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json"; Read-LioBackup
    }
    # Administrators log to C:\ProgramData\LioTweaks\logs (protected). Without admin rights (tray mode) logs go to the user's own folder.
    $logDir = if ($script:IsAdmin) { Join-Path $script:LioRoot 'logs' } else { Join-Path $env:LOCALAPPDATA 'LioTweaks\logs' }
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $logFile = Join-Path $logDir ("lio-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    function Write-Log($t) { try { Add-Content -Path $logFile -Encoding UTF8 -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $t) } catch { } }
    Write-Log "Lio Tweaks $script:LioVersion - $($packInfo.title)"
    Write-Log "Optimizing account: $($script:Ctx.UserName) ($($script:Ctx.Sid)); approved by: $([Security.Principal.WindowsIdentity]::GetCurrent().Name); same account: $($script:Ctx.SameUser)"
    try {
        $os = Get-CimInstance Win32_OperatingSystem; $cs = Get-CimInstance Win32_ComputerSystem
        $gpu = (@(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) (driver $($_.DriverVersion))" }) -join '; ')
        $kind = if (@(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue).Count) { 'laptop (battery found)' } else { 'desktop (no battery)' }
        Write-Log "PC: $($os.Caption) build $($os.BuildNumber); $($cs.Manufacturer) $($cs.Model); $kind; Modern Standby: $(Test-LioModernStandby)"
        Write-Log "Graphics: $gpu"
        Write-Log "Displays: $((@(Get-LioDisplays) | ForEach-Object { "$($_.Width)x$($_.Height) $($_.CurrentHz)Hz (max $($_.MaxHz)Hz)" }) -join '; ')"
        Write-Log "Fortnite: $(if ($fx = Get-LioFortniteExe) { $fx } else { 'not installed' })"
    } catch { Write-Log "PC info: could not read everything ($($_.Exception.Message))" }

    $tweaks = Get-LioTweaks $packInfo.packs
} catch {
    Show-Fatal "Lio Tweaks could not start:`n$($_.Exception.Message)"
    exit 1
}

# Runs a button's work; any unexpected error is logged and shown instead of silently stopping the app
function Invoke-Safely([string]$what, [scriptblock]$work) {
    try { & $work }
    catch {
        Write-Log "ERROR during ${what}: $($_.Exception.Message) at $($_.InvocationInfo.PositionMessage -replace "`r?`n", ' ')"
        try { Set-Busy $false } catch { }
        [void](Show-Ask "Something went wrong during $what`:`n$($_.Exception.Message)`n`nClick Open Log and send the newest file to Lio Tweaks support." 'Lio Tweaks - error' 'OK' 'Error')
        if ($SelfTest) { $script:SelfTestErrors += "${what}: $($_.Exception.Message)" }
    }
}
$script:SelfTestErrors = @()

# ---------------------------------------------------------------------
#  Look & feel
# ---------------------------------------------------------------------
$C = @{
    # Red and black
    Bg = [System.Drawing.Color]::FromArgb(10, 10, 12); Panel = [System.Drawing.Color]::FromArgb(26, 26, 30)
    Red = [System.Drawing.Color]::FromArgb(226, 32, 52); Purple = [System.Drawing.Color]::FromArgb(226, 32, 52); Lilac = [System.Drawing.Color]::FromArgb(255, 92, 104)
    Text = [System.Drawing.Color]::FromArgb(240, 240, 242); Muted = [System.Drawing.Color]::FromArgb(158, 158, 166)
    Ok = [System.Drawing.Color]::FromArgb(61, 220, 132); Bad = [System.Drawing.Color]::FromArgb(255, 99, 99); Warn = [System.Drawing.Color]::FromArgb(255, 200, 80)
}
$CHECK = [string][char]0x2714; $CROSS = [string][char]0x2716; $BOLT = [string][char]0x26A1; $UNDO = [string][char]0x21A9; $DASH = [string][char]0x2013

function New-Font($size, $bold) { New-Object System.Drawing.Font('Segoe UI', $size, $(if ($bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular })) }
function New-Btn($text, $x, $y, $w, $h, $primary) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Location = New-Object System.Drawing.Point($x, $y); $b.Size = New-Object System.Drawing.Size($w, $h)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = $(if ($primary) { 0 } else { 1 })
    $b.FlatAppearance.BorderColor = $C.Purple
    $b.BackColor = $(if ($primary) { $C.Purple } else { $C.Panel }); $b.ForeColor = $C.Text
    $b.Font = New-Font $(if ($primary) { 15 } else { 9.5 }) $true
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.UseMnemonic = $false   # show '&' as text
    return $b
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "Lio Tweaks Optimizer - $($packInfo.title)"
$form.Size = New-Object System.Drawing.Size(980, 800)
$form.MinimumSize = New-Object System.Drawing.Size(920, 720)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $C.Bg; $form.ForeColor = $C.Text; $form.Font = New-Font 9.5 $false

$title = New-Object System.Windows.Forms.Label
$title.Text = "$BOLT LIO TWEAKS"; $title.Font = New-Font 22 $true; $title.ForeColor = $C.Lilac
$title.Location = New-Object System.Drawing.Point(24, 16); $title.AutoSize = $true
$form.Controls.Add($title)

$sub = New-Object System.Windows.Forms.Label
$sub.Text = "$($packInfo.title)  |  Optimize Your PC. Elevate Your Game.  |  Created by slpet lio"
$sub.ForeColor = $C.Muted; $sub.Location = New-Object System.Drawing.Point(28, 60); $sub.AutoSize = $true
$form.Controls.Add($sub)

$userLbl = New-Object System.Windows.Forms.Label
$userLbl.Text = "Optimizing Windows account: $($script:Ctx.UserName)"
if (-not $script:Ctx.SameUser) { $userLbl.Text += '  (personal settings go to this account, not the admin who approved)' }
$userLbl.ForeColor = $C.Muted; $userLbl.Location = New-Object System.Drawing.Point(28, 82); $userLbl.AutoSize = $true
$form.Controls.Add($userLbl)

# ---------------------------------------------------------------------
#  Tabs: Optimize (every pack) + Lio Control Center (Ultimate only)
# ---------------------------------------------------------------------
$script:HasCC = ($packInfo.pack -eq 'ultimate') -and (Test-Path (Join-Path $here 'LioControlCenter.ps1'))
$tabTop = 104; $panelTop = 146
$script:TabBtns = @{}
function New-TabBtn($key, $text, $x, $w) {
    $b = New-Btn $text $x $tabTop $w 36 $false; $b.Font = New-Font 10.5 $true; $b.Tag = $key
    $b.Add_Click({ Invoke-Safely 'switching tabs' { Select-LioTab $this.Tag } })
    $form.Controls.Add($b); $script:TabBtns[$key] = $b
}
New-TabBtn 'opt' "$BOLT  Optimize" 24 170
if ($script:HasCC) { New-TabBtn 'cc' 'Lio Control Center' 202 200 }
$tabLine = New-Object System.Windows.Forms.Panel; $tabLine.BackColor = $C.Red
$tabLine.Location = New-Object System.Drawing.Point(24, ($tabTop + 38)); $tabLine.Size = New-Object System.Drawing.Size(915, 2); $tabLine.Anchor = 'Top, Left, Right'
$form.Controls.Add($tabLine)
function New-TabPanel {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point(0, $panelTop)
    $p.Size = New-Object System.Drawing.Size($form.ClientSize.Width, ($form.ClientSize.Height - $panelTop))
    $p.Anchor = 'Top, Bottom, Left, Right'; $p.BackColor = $C.Bg
    $form.Controls.Add($p); return $p
}
$script:OptPanel = New-TabPanel
$script:CcPanel = $null
if ($script:HasCC) {
    $script:CcPanel = New-TabPanel; $script:CcPanel.Visible = $false
    $script:CcPanel.Location = New-Object System.Drawing.Point(24, $panelTop)
    $script:CcPanel.Size = New-Object System.Drawing.Size(($form.ClientSize.Width - 40), ($form.ClientSize.Height - $panelTop - 10))
}
function Select-LioTab($key) {
    if ($key -eq 'cc' -and -not $script:CcPanel) { $key = 'opt' }
    $script:OptPanel.Visible = ($key -eq 'opt')
    if ($script:CcPanel) { $script:CcPanel.Visible = ($key -eq 'cc') }
    foreach ($k in $script:TabBtns.Keys) { $script:TabBtns[$k].BackColor = $(if ($k -eq $key) { $C.Red } else { $C.Panel }) }
    if ($key -ne 'cc' -and $script:CcPerfTimer) { $script:CcPerfTimer.Stop() }
    if ($key -eq 'cc' -and $script:CcCurrent) { Select-LioCcSection $script:CcCurrent }
}
function Close-LioApp { $script:AppExiting = $true; if ($script:CC) { $script:CC.Exiting = $true }; $form.Close() }

$banner = New-Object System.Windows.Forms.Label
$banner.BackColor = [System.Drawing.Color]::FromArgb(58, 36, 8); $banner.ForeColor = $C.Warn; $banner.Font = New-Font 10 $true
$banner.Location = New-Object System.Drawing.Point(24, 8); $banner.Size = New-Object System.Drawing.Size(915, 30); $banner.TextAlign = 'MiddleLeft'
$banner.Anchor = 'Top, Left, Right'; $banner.Visible = $false
$script:OptPanel.Controls.Add($banner)

$btnOptimize = New-Btn $(if ($packInfo.pack -eq 'ultimate') { "$BOLT  ULTIMATE OPTIMIZATION" } else { "$BOLT  OPTIMIZE MY PC" }) 24 46 520 64 $true
$script:OptPanel.Controls.Add($btnOptimize)

$hint = New-Object System.Windows.Forms.Label
$hint.Text = "Applies every recommended optimization below, checks each one worked, and tells you if a restart is needed. Everything can be undone."
$hint.ForeColor = $C.Muted; $hint.Location = New-Object System.Drawing.Point(560, 50); $hint.Size = New-Object System.Drawing.Size(380, 60)
$hint.Anchor = 'Top, Left, Right'
$script:OptPanel.Controls.Add($hint)

$optY = 122
$fnCombo = $null; $dnsBox = $null
if ($packInfo.packs -contains 'fps') {
    $l = New-Object System.Windows.Forms.Label; $l.Text = 'Fortnite graphics:'; $l.Location = New-Object System.Drawing.Point(26, ($optY + 4)); $l.AutoSize = $true
    $script:OptPanel.Controls.Add($l)
    $fnCombo = New-Object System.Windows.Forms.ComboBox
    $fnCombo.DropDownStyle = 'DropDownList'; $fnCombo.Location = New-Object System.Drawing.Point(150, $optY); $fnCombo.Size = New-Object System.Drawing.Size(330, 24)
    [void]$fnCombo.Items.AddRange(@('Smooth - lower heavy effects (recommended)', 'Max FPS - lowest graphics for competitive', 'Keep my graphics - only fix frame cap, V-Sync, blur'))
    $fnCombo.SelectedIndex = 0
    $script:OptPanel.Controls.Add($fnCombo)
}
if ($packInfo.packs -contains 'network') {
    $dnsBox = New-Object System.Windows.Forms.CheckBox
    $dnsBox.Text = 'Also switch to Cloudflare DNS (optional)'; $dnsBox.AutoSize = $true; $dnsBox.ForeColor = $C.Text
    $dnsBox.Location = New-Object System.Drawing.Point($(if ($fnCombo) { 500 } else { 26 }), ($optY + 2))
    $script:OptPanel.Controls.Add($dnsBox)
}

$list = New-Object System.Windows.Forms.ListView
$list.View = 'Details'; $list.CheckBoxes = $true; $list.FullRowSelect = $true; $list.HeaderStyle = 'Nonclickable'
$list.Location = New-Object System.Drawing.Point(24, 158); $list.Size = New-Object System.Drawing.Size(915, 330)
$list.Anchor = 'Top, Bottom, Left, Right'
$list.BackColor = $C.Panel; $list.ForeColor = $C.Text; $list.BorderStyle = 'FixedSingle'; $list.Font = New-Font 9.5 $false
[void]$list.Columns.Add('Optimization', 300); [void]$list.Columns.Add('Status', 140); [void]$list.Columns.Add('What it does / result', 455)
$script:OptPanel.Controls.Add($list)

$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Location = New-Object System.Drawing.Point(24, 496); $progress.Size = New-Object System.Drawing.Size(915, 10); $progress.Anchor = 'Bottom, Left, Right'
$script:OptPanel.Controls.Add($progress)

$summary = New-Object System.Windows.Forms.Label
$summary.Location = New-Object System.Drawing.Point(24, 512); $summary.Size = New-Object System.Drawing.Size(915, 40); $summary.Anchor = 'Bottom, Left, Right'
$summary.ForeColor = $C.Text; $summary.Font = New-Font 10 $true
$summary.Text = 'Ready. Click the big button to optimize your PC.'
$script:OptPanel.Controls.Add($summary)

$btnCheck = New-Btn 'PC Check' 24 562 130 36 $false;          $btnCheck.Anchor = 'Bottom, Left'
$btnNet = New-Btn 'Test Connection' 164 562 150 36 $false;     $btnNet.Anchor = 'Bottom, Left'
$btnUndo = New-Btn "$UNDO  Undo All" 324 562 130 36 $false;    $btnUndo.Anchor = 'Bottom, Left'
$btnLog = New-Btn 'Open Log' 464 562 110 36 $false;            $btnLog.Anchor = 'Bottom, Left'
$btnReport = New-Btn 'Save report' 584 562 130 36 $false;      $btnReport.Anchor = 'Bottom, Left'
$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($btnLog, 'Opens the folder with Lio Tweaks log files')
$tip.SetToolTip($btnReport, 'Saves one file on your Desktop to send to Lio Tweaks support (your account and PC name are removed)')
$btnRestart = New-Btn 'Restart Now' 789 562 150 36 $false;     $btnRestart.Anchor = 'Bottom, Right'; $btnRestart.Enabled = $false
$script:OptPanel.Controls.AddRange(@($btnCheck, $btnNet, $btnUndo, $btnLog, $btnReport, $btnRestart))

# ---------------------------------------------------------------------
#  List rendering
# ---------------------------------------------------------------------
$rows = @{}
function Get-StatusText($t, $phase) {
    if ($phase -eq 'working') { return @('Working...', $C.Lilac) }
    switch ($t.Result) {
        'Applied'  { return @("$CHECK Applied", $C.Ok) }
        'Optimal'  { return @("$CHECK Already optimal", $C.Ok) }
        'Failed'   { return @("$CROSS Failed", $C.Bad) }
        'Skipped'  { return @("$DASH Skipped", $C.Warn) }
        'Restored' { return @("$UNDO Restored", $C.Lilac) }
    }
    switch ($t.State) {
        'Optimal'     { return @("$CHECK Already optimal", $C.Ok) }
        'NotApplied'  { return @('Not optimized', $C.Warn) }
        'Unsupported' { return @('Not available', $C.Muted) }
        default       { return @('Checking...', $C.Muted) }
    }
}
function Update-Row($t, $phase) {
    $row = $rows[$t.Id]; if (-not $row) { return }
    $st = Get-StatusText $t $phase
    $name = $t.Name; if ($t.Restart) { $name += '  (restart)' }
    $row.Text = $name
    $row.SubItems[1].Text = $st[0]; $row.SubItems[1].ForeColor = $st[1]
    $row.SubItems[2].Text = [string]$t.Detail
    $row.UseItemStyleForSubItems = $false
    $row.ForeColor = $(if ($t.State -eq 'Unsupported' -and -not $t.Result) { $C.Muted } else { $C.Text })
    [System.Windows.Forms.Application]::DoEvents()
}
function Build-List {
    $list.Items.Clear(); $rows.Clear()
    foreach ($t in $tweaks) {
        $it = New-Object System.Windows.Forms.ListViewItem($t.Name)
        [void]$it.SubItems.Add(''); [void]$it.SubItems.Add('')
        $it.Checked = [bool]$t.Selected; $it.Tag = $t.Id
        $rows[$t.Id] = $it
        [void]$list.Items.Add($it)
        Update-Row $t 'done'
    }
}
function Sync-Selection { foreach ($t in $tweaks) { $t.Selected = [bool]$rows[$t.Id].Checked } }
function Set-Busy($busy) {
    foreach ($b in @($btnOptimize, $btnCheck, $btnNet, $btnUndo, $btnLog, $btnReport)) { $b.Enabled = -not $busy }
    $list.Enabled = -not $busy
    $form.Cursor = $(if ($busy) { [System.Windows.Forms.Cursors]::WaitCursor } else { [System.Windows.Forms.Cursors]::Default })
}
function Show-RestartBanner($reasons) {
    if ($reasons -and @($reasons).Count) {
        $n = @($reasons).Count
        $banner.Text = "  Restart your PC to finish $n change(s): $(@($reasons) -join ', ')"
        $banner.AutoEllipsis = $true
        $banner.Visible = $true; $btnRestart.Enabled = $true
        $btnRestart.BackColor = $C.Purple
    }
}
function Show-TextWindow($caption, $text) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $caption; $f.Size = New-Object System.Drawing.Size(720, 460); $f.StartPosition = 'CenterParent'; $f.BackColor = $C.Bg
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = 'Vertical'; $tb.Dock = 'Fill'; $tb.Font = New-Font 10.5 $false
    $tb.BackColor = $C.Panel; $tb.ForeColor = $C.Text; $tb.Text = $text
    $f.Controls.Add($tb); [void]$f.ShowDialog($form)
}

# ---------------------------------------------------------------------
#  Actions
# ---------------------------------------------------------------------
function Invoke-Optimize {
    Sync-Selection
    if ($fnCombo) { $script:Ctx.Options.FortnitePreset = @('smooth', 'maxfps', 'keep')[$fnCombo.SelectedIndex] }
    if ($dnsBox) { ($tweaks | Where-Object { $_.Id -eq 'dns-cloudflare' }) | ForEach-Object { $_.Selected = $dnsBox.Checked } }
    $chosen = @($tweaks | Where-Object { $_.Selected })
    if (-not $chosen.Count) { [void](Show-Ask 'Tick at least one optimization first.' 'Lio Tweaks'); return }
    if ((Test-LioFortniteRunning) -and @($chosen | Where-Object { $_.Id -eq 'fortnite-settings' }).Count) {
        [void](Show-Ask "Fortnite is open, so its settings can't be changed right now.`n`nClose Fortnite first if you want them optimized - otherwise everything else will still be applied and Fortnite settings will show as Skipped." 'Lio Tweaks' 'OK' 'Information')
    }
    Set-Busy $true
    Write-Log "OPTIMIZE: $($chosen.Count) selected; Fortnite preset: $($script:Ctx.Options.FortnitePreset)"
    $summary.Text = 'Creating a Windows restore point (can take up to a minute)...'; [System.Windows.Forms.Application]::DoEvents()
    $rp = New-LioRestorePoint
    Write-Log "Restore point: $($rp.Detail)"
    $progress.Maximum = [math]::Max(1, $chosen.Count); $progress.Value = 0
    $summary.Text = 'Optimizing... please wait.'
    $sum = Invoke-LioApply $tweaks {
        param($t, $phase)
        Update-Row $t $phase
        if ($phase -eq 'done') {
            if ($progress.Value -lt $progress.Maximum) { $progress.Value++ }
            Write-Log ("{0}: {1} - {2}" -f $t.Result.ToUpper(), $t.Name, $t.Detail)
        }
    }
    Set-Busy $false
    $script:LastApply = $sum
    $text = "$CHECK Done!  $($sum.Applied) applied, $($sum.Optimal) already optimal"
    if ($sum.Skipped) { $text += ", $($sum.Skipped) skipped" }
    if ($sum.Failed) { $text += ", $($sum.Failed) FAILED (see the list for why)" }
    $text += ".  $($rp.Detail)"
    $summary.Text = $text; $summary.ForeColor = $(if ($sum.Failed) { $C.Warn } else { $C.Ok })
    Write-Log "RESULT: $text"
    if ($packInfo.packs -contains 'fps') { try { foreach ($i in @(Get-LioFpsCheck -NoLive)) { Write-Log "FPS CHECK [$($i.Level)]: $($i.Text)" } } catch { } }
    $failNote = if ($sum.Failed) { "`n`n$($sum.Failed) item(s) could not be applied - the list shows why. Nothing was reported as done unless Windows confirmed it." } else { '' }
    if ($sum.Restart -or (Get-LioRestartPending)) {
        $reasons = @(Get-LioRestartPending); if (-not $reasons.Count) { $reasons = @($sum.RestartFor) }
        Show-RestartBanner $reasons
        $ans = Show-Ask "Optimization complete!$failNote`n`nRestart your PC now to finish applying:`n - $($reasons -join "`n - ")`n`nSave any open work first." 'Lio Tweaks - restart required' 'YesNo' 'Information' 'No'
        if ($ans -eq 'Yes') { Write-Log 'User chose Restart now'; Restart-LioComputer; Close-LioApp }
    } else {
        [void](Show-Ask "Optimization complete! $($sum.Applied) applied, $($sum.Optimal) already optimal.$failNote`n`nNo restart needed - start your game." 'Lio Tweaks' 'OK' 'Information')
    }
}

function Invoke-UndoAll([switch]$NoConfirm) {
    if (-not $NoConfirm) {
        $ans = Show-Ask 'Put every setting Lio Tweaks changed back to how it was?' 'Lio Tweaks - Undo All' 'YesNo' 'Question' 'Yes'
        if ($ans -ne 'Yes') { return }
    }
    Set-Busy $true
    Write-Log 'UNDO ALL started'
    $all = Get-LioTweaks @('fps', 'input', 'network')   # undo anything any pack changed
    $sum = Invoke-LioUndo $all {
        param($t, $phase)
        $m = $tweaks | Where-Object { $_.Id -eq $t.Id }
        if ($m) { $m.Result = $t.Result; $m.Detail = $t.Detail; Update-Row $m $phase }
        if ($phase -eq 'done') { Write-Log ("UNDO {0}: {1} - {2}" -f $t.Result.ToUpper(), $t.Name, $t.Detail) }
    }
    $script:LastUndo = $sum
    foreach ($t in $tweaks) { $t.Result = '' }
    Invoke-LioScan $tweaks
    foreach ($t in $tweaks) {
        $u = $all | Where-Object { $_.Id -eq $t.Id } | Select-Object -First 1
        if ($u -and $u.Result -in @('Restored', 'Failed')) { $t.Result = $u.Result; $t.Detail = $u.Detail }
        Update-Row $t 'done'
    }
    Set-Busy $false
    $summary.Text = "$UNDO Undo complete: $($sum.Restored) setting group(s) restored" + $(if ($sum.Failed) { ", $($sum.Failed) could NOT be restored (see the list)" } else { '' }) + '.'
    if ($sum.Restored -eq 0 -and $sum.Failed -eq 0) { $summary.Text = 'Nothing to undo - Lio Tweaks has not changed anything for this Windows account.' }
    Write-Log "UNDO RESULT: $($summary.Text)"
    if ($sum.Restart) {
        Show-RestartBanner @(Get-LioRestartPending)
        $a2 = Show-Ask 'Restart now to finish undoing?' 'Lio Tweaks' 'YesNo' 'Question' 'No'
        if ($a2 -eq 'Yes') { Restart-LioComputer; Close-LioApp }
    }
}

$btnOptimize.Add_Click({ Invoke-Safely 'optimization' { Invoke-Optimize } })
$btnUndo.Add_Click({ Invoke-Safely 'Undo All' { Invoke-UndoAll } })

$btnCheck.Add_Click({ Invoke-Safely 'PC Check' {
    Set-Busy $true
    $summary.Text = $(if (Test-LioFortniteRunning) { 'Checking your PC and measuring Fortnite load (about 10 seconds)...' } else { 'Checking your PC...' }); [System.Windows.Forms.Application]::DoEvents()
    $items = @(Get-LioPcCheck)
    $fps = @(); if ($packInfo.packs -contains 'fps') { $fps = @(Get-LioFpsCheck) }
    Set-Busy $false; $summary.Text = 'PC Check finished. It only reads settings - nothing was changed.'
    $mark = { param($lvl) switch ($lvl) { 'ok' { "[$CHECK] " } 'warn' { '[!] ' } 'check' { '[?] ' } default { '[i] ' } } }
    $txt = "LIO TWEAKS - PC CHECK`r`nThis check only reads your settings. It does not change anything.`r`n`r`n"
    if ($fps.Count) {
        $txt += "=== WHAT LIMITS FORTNITE FPS ON THIS PC ===`r`n`r`n"
        foreach ($i in $fps) { $txt += "$(& $mark $i.Level)$($i.Text)`r`n`r`n" }
        $txt += "[!] = likely holding FPS back   [?] = check yourself (Lio Tweaks can't read it)   [$CHECK] = fine`r`n`r`n"
    }
    $txt += "=== GENERAL PC CHECK ===`r`n`r`n"
    foreach ($i in $items) { $txt += "$(& $mark $i.Level)$($i.Text)`r`n`r`n" }
    $txt += "=== LOGS ===`r`nLog files are in: $logDir`r`nClick 'Save report' to put one file on your Desktop that you can send to Lio Tweaks support.`r`n"
    Write-Log "PC CHECK: $(($items | ForEach-Object { $_.Text }) -join ' | ')"
    foreach ($i in $fps) { Write-Log "FPS CHECK [$($i.Level)]: $($i.Text)" }
    if (-not $SelfTest) { Show-TextWindow 'Lio Tweaks - PC Check' $txt }
} })

$btnNet.Add_Click({ Invoke-Safely 'connection test' {
    Set-Busy $true; $summary.Text = 'Testing your connection (about 20 seconds)...'; [System.Windows.Forms.Application]::DoEvents()
    $r = Measure-LioConnection
    Set-Busy $false; $summary.Text = $r.Text
    Write-Log "Connection test: $($r.Text)"
} })

$btnLog.Add_Click({ Invoke-Safely 'opening the log folder' { Start-Process explorer.exe "`"$logDir`"" } })
$btnReport.Add_Click({ Invoke-Safely 'saving the report' {
    Set-Busy $true; $summary.Text = 'Saving a report for Lio Tweaks support...'; [System.Windows.Forms.Application]::DoEvents()
    $desk = if ($script:Ctx.SameUser) { [Environment]::GetFolderPath('Desktop') } else { Join-Path $script:Ctx.ProfilePath 'Desktop' }
    $file = New-LioSupportReport $logDir $packInfo.packs $desk
    Set-Busy $false; $summary.Text = "Report saved: $file"
    Write-Log "Support report saved: $file"
    $script:LastReport = $file
    if (-not $SelfTest) { try { Start-Process explorer.exe "/select,`"$file`"" } catch { } }
    [void](Show-Ask "Report saved:`n$file`n`nSend this file to Lio Tweaks support (Discord: https://discord.gg/meK8HTgKV). Your Windows account name, account ID and PC name were removed from it." 'Lio Tweaks' 'OK' 'Information')
} })
$btnRestart.Add_Click({
    $ans = Show-Ask 'Restart your PC now? Save any open work first.' 'Lio Tweaks' 'YesNo' 'Question' 'No'
    if ($ans -eq 'Yes') { Restart-LioComputer; Close-LioApp }
})

# Optimizer needs admin. In tray mode (started with Windows, no admin) show how to open it.
if (-not $script:IsAdmin) {
    foreach ($ctl in @($script:OptPanel.Controls)) { $ctl.Visible = $false }
    $na = New-Object System.Windows.Forms.Label
    $na.Text = "The optimizer changes Windows settings, so it needs administrator permission.`r`n`r`nLio Control Center (the other tab) works without it."
    $na.Location = New-Object System.Drawing.Point(24, 24); $na.Size = New-Object System.Drawing.Size(880, 70); $na.Font = New-Font 11 $false; $na.ForeColor = $C.Text
    $script:OptPanel.Controls.Add($na)
    $bn = New-Btn "$BOLT  Open the optimizer (asks for permission)" 24 104 460 52 $true; $bn.Font = New-Font 12 $true
    $bn.Add_Click({ Invoke-Safely 'opening the optimizer' {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$(Join-Path $here 'LioApp.ps1')`"") -ErrorAction Stop } })
    $script:OptPanel.Controls.Add($bn)
}

if ($script:HasCC) {
    try {
        . (Join-Path $here 'LioControlCenter.ps1')
        Initialize-LioControlCenter
    } catch {
        Write-Log "Control Center could not start: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        $script:SelfTestErrors += "Control Center start: $($_.Exception.Message)"
        [void](Show-Ask "Lio Control Center could not start:`n$($_.Exception.Message)`n`nThe optimizer still works. Click Open Log and send the newest file to Lio Tweaks support." 'Lio Tweaks' 'OK' 'Warning')
        $script:HasCC = $false
        if ($script:TabBtns['cc']) { $script:TabBtns['cc'].Visible = $false }
    }
}
Select-LioTab $(if ($Tray -and $script:HasCC) { 'cc' } else { 'opt' })

$form.Add_Shown({ Invoke-Safely 'the first scan' {
    if ($Tray -and $script:HasCC -and -not $SelfTest) { Send-LioToTray; return }   # started with Windows: straight to the tray
    if ($script:IsAdmin) {
        Set-Busy $true
        Build-List
        $summary.Text = 'Checking your PC...'; [System.Windows.Forms.Application]::DoEvents()
        Invoke-LioScan $tweaks
        foreach ($t in $tweaks) { $rows[$t.Id].Checked = [bool]$t.Selected; Update-Row $t 'done'; Write-Log ("SCAN {0}: {1} - {2}" -f $t.State, $t.Name, $t.Detail) }
        $todo = @($tweaks | Where-Object { $_.State -eq 'NotApplied' -and $_.Selected }).Count
        $summary.Text = $(if ($todo) { "Found $todo thing(s) to optimize. Click the big button to fix them." } else { 'Your PC is already optimized. You can still run PC Check for more tips.' })
        $pending = Get-LioRestartPending
        if ($pending) { Show-RestartBanner $pending }
        if (-not ($packInfo.packs -contains 'network')) { $btnNet.Visible = $false }
        Set-Busy $false
    }

    if ($SelfTest) {
        # Unattended run used for testing on real Windows: press every button like a user would
        if ($script:IsAdmin) {
            $btnOptimize.PerformClick()
            $btnCheck.PerformClick()
            $btnReport.PerformClick()
            $btnOptimize.PerformClick()   # second run: should find everything already optimal
            $btnUndo.PerformClick()
        }
        $cc = $null
        if ($script:HasCC) { try { $cc = Invoke-LioCcSelfTest } catch { $script:SelfTestErrors += "Control Center self-test: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } }
        $out = [ordered]@{
            Admin = $script:IsAdmin; TrayMode = [bool]$Tray; HasControlCenter = $script:HasCC
            Report = $script:LastReport
            Apply = $script:LastApply; Undo = $script:LastUndo; Errors = @($script:SelfTestErrors); Popups = @($script:SelfTestAnswers)
            Rows = @($tweaks | ForEach-Object { [ordered]@{ Id = $_.Id; State = $_.State; Result = $_.Result; Detail = $_.Detail; Row = $(if ($rows[$_.Id]) { $rows[$_.Id].SubItems[1].Text }) } })
            ControlCenter = $cc
            Log = $logFile
        }
        $name = if ($Tray) { 'selftest-tray.json' } else { 'selftest.json' }
        $out | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $logDir $name) -Encoding UTF8
        Close-LioApp
    }
} })

# Application.Run (not ShowDialog) so the window can hide in the tray and keep running
[System.Windows.Forms.Application]::Run($form)
if ($script:HasCC) { Stop-LioControlCenter }
exit 0
