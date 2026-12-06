<#
  VOID GAMING TWEAKS OPTIMIZER - app window
  Open it, click the big button, restart when asked. That's it.
#>
param([switch]$NoElevate, [switch]$SelfTest, [switch]$Tray)
# -Tray: started by 'Start with Windows' (Void Optimizer). Opens Lio Control Center in the tray without admin rights.

$ErrorActionPreference = 'Stop'
# Any error while the window is being built is written to the log (and shown) instead of the app silently closing
trap {
    $msg = "Void Gaming Tweaks could not start: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage -replace "`r?`n", ' ')"
    try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "STARTUP ERROR: $msg" } } catch { }
    if ($SelfTest) { Write-Output "FATAL: $msg" } else { try { [void][System.Windows.Forms.MessageBox]::Show("$msg`n`nPlease send the newest log file to Void Gaming Tweaks support.", 'Void Gaming Tweaks', 'OK', 'Error') } catch { } }
    exit 3
}
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
# Any unexpected error inside a button or timer is logged instead of freezing the app behind a crash dialog
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
[System.Windows.Forms.Application]::add_ThreadException({ param($s, $e)
    try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "UNEXPECTED ERROR: $($e.Exception.Message)" } } catch { }
    $script:SelfTestErrors += "unexpected: $($e.Exception.Message)"
})

# Void Gaming Tweaks never hides its windows: the launcher's console stays visible while the app runs.

$script:SelfTestAnswers = @()
function Show-Fatal($msg) {
    if ($SelfTest) { Write-Output "FATAL: $msg"; return }
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Void Gaming Tweaks', 'OK', 'Error')
}
# All pop-ups go through here so they are logged (and answered automatically in self-test mode)
function Show-Ask($text, $caption, $buttons = 'OK', $icon = 'Information', $selfTestAnswer = 'OK') {
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "POPUP [$caption] $($text -replace "`r?`n", ' | ')" }
    if ($SelfTest) {
        if ($script:SelfTestOverride) { $selfTestAnswer = $script:SelfTestOverride; $script:SelfTestOverride = $null }   # lets the self-test answer No once
        $script:SelfTestAnswers += "$caption => $selfTestAnswer"; return $selfTestAnswer
    }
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
                Show-Fatal "Void Gaming Tweaks needs administrator permission to change Windows settings.`n`nRun it again and click Yes when Windows asks. On a family or school PC, ask the person with the administrator password to type it in - Void Gaming Tweaks will still optimize YOUR account."
            }
            return
        }
        Show-Fatal 'Void Gaming Tweaks needs administrator permission to optimize Windows. Please click Yes when Windows asks.'
        exit 2
    }

    $packInfo = @{ pack = 'ultimate'; title = 'Void Optimizer'; packs = @('fps', 'input', 'network') }
    $pj = Join-Path $here 'pack.json'
    if (Test-Path $pj) { $j = Get-Content $pj -Raw | ConvertFrom-Json; $packInfo = @{ pack = $j.pack; title = $j.title; packs = @($j.packs) } }

    Initialize-LioContext
    if (-not $script:IsAdmin) {
        # Without admin rights Windows only lets Void Gaming Tweaks change the account it runs as, so that is the account it uses.
        # This copy (tray mode) never changes settings, so it does not take the account's lock or read the backup.
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        $script:Ctx.Sid = $me.User.Value; $script:Ctx.UserName = $me.Name; $script:Ctx.ProfilePath = $env:USERPROFILE; $script:Ctx.SameUser = $true
        $script:BackupFile = Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json"
    } else {
        # One copy per Windows account: this window keeps the account's lock until it closes (released on this same thread)
        $script:Session = Open-LioSession
        if ($script:Session.State -eq 'Locked') {
            Show-Fatal "Void Gaming Tweaks is already open for this Windows account.`n`nSwitch to the window that is already open (it may be hidden in the system tray). Two copies at once could lose the record of your original settings, so this copy will close without changing anything."
            exit 3
        }
    }
    # Administrators log to C:\ProgramData\LioTweaks\logs (protected). Without admin rights (tray mode) logs go to the user's own folder.
    $logDir = if ($script:IsAdmin) { Join-Path $script:LioRoot 'logs' } else { Join-Path $env:LOCALAPPDATA 'LioTweaks\logs' }
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $logFile = Join-Path $logDir ("lio-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    function Write-Log($t) { try { Add-Content -Path $logFile -Encoding UTF8 -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $t) } catch { } }
    Write-Log "Void Gaming Tweaks $script:LioVersion - $($packInfo.title)"
    Write-Log "Optimizing account: $($script:Ctx.UserName) ($($script:Ctx.Sid)); approved by: $([Security.Principal.WindowsIdentity]::GetCurrent().Name); same account: $($script:Ctx.SameUser)"
    Write-Log "Backup of original settings: $script:BackupState$(if ($script:BackupProblem) { " - $script:BackupProblem" })$(if ($script:BackupCopy) { "; support copy: $script:BackupCopy" })$(if ($script:BackupLegacy) { ' (older format, upgraded on the next save)' })"
    if ($script:IsAdmin) {
        Write-Log "Shared settings backup: $(Get-LioStoreState 'Machine')$(if ($p = Get-LioStoreValue 'Machine' 'BackupProblem') { " - $p" }); account lock held: $(Test-LioBackupLockHeld)"
        foreach ($n in @($script:SessionNotes)) { if ($n) { Write-Log "NOTE: $n" } }
    }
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
    Show-Fatal "Void Gaming Tweaks could not start:`n$($_.Exception.Message)"
    exit 1
}

# Runs a button's work; any unexpected error is logged and shown instead of silently stopping the app
function Invoke-Safely([string]$what, [scriptblock]$work) {
    try { & $work }
    catch {
        Write-Log "ERROR during ${what}: $($_.Exception.Message) at $($_.InvocationInfo.PositionMessage -replace "`r?`n", ' ')"
        try { Set-Busy $false } catch { }
        [void](Show-Ask "Something went wrong during $what`:`n$($_.Exception.Message)`n`nClick Open Log and send the newest file to Void Gaming Tweaks support." 'Void Gaming Tweaks - error' 'OK' 'Error')
        if ($SelfTest) { $script:SelfTestErrors += "${what}: $($_.Exception.Message)" }
    }
}
$script:SelfTestErrors = @()

# ---------------------------------------------------------------------
#  Look & feel
# ---------------------------------------------------------------------
$C = @{
    # Red and black
    Bg = [System.Drawing.Color]::FromArgb(7, 5, 13); Panel = [System.Drawing.Color]::FromArgb(22, 15, 36)
    Red = [System.Drawing.Color]::FromArgb(168, 85, 247); Purple = [System.Drawing.Color]::FromArgb(168, 85, 247); Lilac = [System.Drawing.Color]::FromArgb(233, 181, 255)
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
$form.Text = "Void Gaming Tweaks - $($packInfo.title)"
$form.Size = New-Object System.Drawing.Size(980, 800)
$form.MinimumSize = New-Object System.Drawing.Size(920, 720)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $C.Bg; $form.ForeColor = $C.Text; $form.Font = New-Font 9.5 $false

$title = New-Object System.Windows.Forms.Label
$title.Text = "$BOLT VOID GAMING TWEAKS"; $title.Font = New-Font 22 $true; $title.ForeColor = $C.Lilac
$title.Location = New-Object System.Drawing.Point(24, 16); $title.AutoSize = $true
$form.Controls.Add($title)

$sub = New-Object System.Windows.Forms.Label
$sub.Text = "$($packInfo.title)  |  Real, reversible Windows optimizations"
$sub.ForeColor = $C.Muted; $sub.Location = New-Object System.Drawing.Point(28, 60); $sub.AutoSize = $true; $sub.UseMnemonic = $false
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
New-TabBtn 'opt' "$BOLT  Optimize" 24 140
New-TabBtn 'fps' 'FPS Boost' 170 130
New-TabBtn 'net' 'Network Boost' 306 150
New-TabBtn 'health' 'PC Health Check' 462 160
if ($script:HasCC) { New-TabBtn 'cc' 'Lio Control Center' 628 190; New-TabBtn 'upd' 'Updates' 826 113 } else { New-TabBtn 'upd' 'Updates' 628 130 }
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
$script:CenterPanels = @{}
foreach ($k in 'fps', 'net', 'health', 'upd') { $script:CenterPanels[$k] = New-TabPanel; $script:CenterPanels[$k].Visible = $false }
function Select-LioTab($key) {
    if ($key -eq 'cc' -and -not $script:CcPanel) { $key = 'opt' }
    $script:OptPanel.Visible = ($key -eq 'opt')
    foreach ($k in $script:CenterPanels.Keys) { $script:CenterPanels[$k].Visible = ($k -eq $key) }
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
$tip.SetToolTip($btnLog, 'Opens the folder with Void Gaming Tweaks log files')
$tip.SetToolTip($btnReport, 'Saves one file on your Desktop to send to Void Gaming Tweaks support (your account and PC name are removed)')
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
        'Manual'   { return @('! Needs you', $C.Warn) }
        'Shared'   { return @("$UNDO Kept (other accounts)", $C.Lilac) }   # shared setting: other Windows accounts still rely on it   # Void Gaming Tweaks no longer undoes it itself: the user follows the steps, then confirms
    }
    if ($t.CheckOnly) {   # never changed by Void Gaming Tweaks: only what was found
        if ($t.State -eq 'Optimal') { return @("$CHECK Check only - OK", $C.Ok) }
        if ($t.State -eq 'NotApplied') { return @('Check only - see steps', $C.Warn) }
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
# A check-only item (refresh rate) can never be ticked: Void Gaming Tweaks only checks it
$list.Add_ItemCheck({ param($sender, $e) $id = [string]$sender.Items[$e.Index].Tag; if (@($tweaks | Where-Object { $_.Id -eq $id -and $_.CheckOnly }).Count) { $e.NewValue = 'Unchecked' } })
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
# The backup of the user's original settings could not be read (or is missing while earlier backup
# files are still there): explain and change nothing. There is no recovery option; restoring a backup
# is a support task. Returns $true while changes must stay blocked.
function Show-LioBackupBlocked {
    if (-not (Test-LioBackupBlocked)) { return $false }
    $text = Get-LioBackupBlockedText
    Write-Log "BLOCKED ($(Get-LioBlockReason)): $text"
    [void](Show-Ask $text 'Void Gaming Tweaks - changes are paused' 'OK' 'Warning')
    if ($summary) { $summary.Text = 'Changes are paused: the backup of your original settings could not be used safely. Nothing was changed.'; $summary.ForeColor = $C.Warn }
    return $true
}

function Invoke-Optimize {
    if (Show-LioBackupBlocked) { return }
    Sync-Selection
    if ($fnCombo) { $script:Ctx.Options.FortnitePreset = @('smooth', 'maxfps', 'keep')[$fnCombo.SelectedIndex] }
    if ($dnsBox) { ($tweaks | Where-Object { $_.Id -eq 'dns-cloudflare' }) | ForEach-Object { $_.Selected = $dnsBox.Checked } }
    $chosen = @($tweaks | Where-Object { $_.Selected })
    if (-not $chosen.Count) { [void](Show-Ask 'Tick at least one optimization first.' 'Void Gaming Tweaks'); return }
    if ((Test-LioFortniteRunning) -and @($chosen | Where-Object { $_.Id -eq 'fortnite-settings' }).Count) {
        [void](Show-Ask "Fortnite is open, so its settings can't be changed right now.`n`nClose Fortnite first if you want them optimized - otherwise everything else will still be applied and Fortnite settings will show as Skipped." 'Void Gaming Tweaks' 'OK' 'Information')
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
        $ans = Show-Ask "Optimization complete!$failNote`n`nRestart your PC now to finish applying:`n - $($reasons -join "`n - ")`n`nSave any open work first." 'Void Gaming Tweaks - restart required' 'YesNo' 'Information' 'No'
        if ($ans -eq 'Yes') { Write-Log 'User chose Restart now'; Restart-LioComputer; Close-LioApp }
    } else {
        [void](Show-Ask "Optimization complete! $($sum.Applied) applied, $($sum.Optimal) already optimal.$failNote`n`nNo restart needed - start your game." 'Void Gaming Tweaks' 'OK' 'Information')
    }
}

# Void Gaming Tweaks no longer undoes this setting itself (refresh rate): show the saved value and the Windows steps, then ask
# whether the user has set it back. Only an explicit Yes clears the record (Confirm-LioManualUndo, guarded save).
function Show-LioManualSteps($t) {
    $open = Show-Ask "$($t.Name)`n`n$($t.Detail)`n`nOpen Windows display settings now?" 'Void Gaming Tweaks - set it back yourself' 'YesNo' 'Information' 'No'
    if ($open -eq 'Yes') { try { Start-Process 'ms-settings:display-advanced' } catch { Write-Log "Could not open display settings: $($_.Exception.Message)" } }
    $done = Show-Ask "Have you set '$($t.Name)' back to the saved value in Windows Settings?`n`nChoose Yes only when it is done: Void Gaming Tweaks then clears its saved record and will not show these steps again.`nChoose No to keep the record - Undo will show these steps again." 'Void Gaming Tweaks - confirm' 'YesNo' 'Question' 'No'
    Write-Log "MANUAL UNDO $($t.Id): user answered $done"
    if ($done -ne 'Yes') { return $false }
    $r = Confirm-LioManualUndo $t.Id
    Write-Log "MANUAL UNDO $($t.Id): cleared=$($r.Ok) - $($r.Detail)"
    [void](Show-Ask $r.Detail 'Void Gaming Tweaks' 'OK' $(if ($r.Ok) { 'Information' } else { 'Warning' }))
    if ($r.Ok) { $t.Result = ''; $t.Detail = $r.Detail }
    return [bool]$r.Ok
}

function Invoke-UndoAll([switch]$NoConfirm) {
    if (Show-LioBackupBlocked) { return }
    if (-not $NoConfirm) {
        $ans = Show-Ask 'Put every setting Void Gaming Tweaks changed back to how it was?' 'Void Gaming Tweaks - Undo All' 'YesNo' 'Question' 'Yes'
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
        if ($u -and $u.Result -in @('Restored', 'Failed', 'Manual', 'Shared')) { $t.Result = $u.Result; $t.Detail = $u.Detail }
        Update-Row $t 'done'
    }
    Set-Busy $false
    $summary.Text = "$UNDO Undo complete: $($sum.Restored) setting group(s) restored" + $(if ($sum.Failed) { ", $($sum.Failed) could NOT be restored (see the list)" } else { '' }) + '.'
    if ($sum.RecordNotUpdated) { $summary.Text += " For $($sum.RecordNotUpdated) of the restored group(s) the backup record could not be updated, so their backup entries were kept - running Undo again is safe." }
    if ($sum.SaveError -and -not $sum.RecordNotUpdated) { $summary.Text += " The backup file could not be updated at the end ($($sum.SaveError)); it was left exactly as it was." }
    if ($sum.Manual) { $summary.Text += " $($sum.Manual) setting(s) need you: Void Gaming Tweaks no longer changes them back itself - follow the steps shown." }
    if ($sum.Shared) { $summary.Text += " $($sum.Shared) setting(s) shared by the whole PC were left on because other Windows accounts still rely on them." }
    if ($sum.Restored -eq 0 -and $sum.Failed -eq 0 -and -not $sum.Manual -and -not $sum.Shared) { $summary.Text = 'Nothing to undo - Void Gaming Tweaks has not changed anything for this Windows account.' }
    Write-Log "UNDO RESULT: $($summary.Text)"
    $kept = @($all | Where-Object { $_.Result -eq 'Shared' })
    if ($kept.Count -and -not $NoConfirm) {
        # Recovery for shared settings: only on an explicit Yes, because it also takes these optimizations away from the other accounts
        $names = ($kept | ForEach-Object { $_.Name }) -join "`n - "
        $ans = Show-Ask "These settings belong to the whole PC, and other Windows accounts on this PC still rely on them, so they were left on:`n - $names`n`nPut them back to their original values for EVERY account now? The other accounts lose these optimizations too.`n`nChoose No to leave them on (recommended). They go back automatically when the last account undoes them." 'Void Gaming Tweaks - shared settings' 'YesNo' 'Question' 'No'
        Write-Log "UNDO SHARED FOR EVERY ACCOUNT: user answered $ans"
        if ($ans -eq 'Yes') {
            Set-Busy $true
            $s2 = Invoke-LioUndo $kept { param($t, $phase) if ($phase -eq 'done') { Write-Log ("UNDO FOR EVERY ACCOUNT {0}: {1} - {2}" -f $t.Result.ToUpper(), $t.Name, $t.Detail) } } -ForAllAccounts
            Invoke-LioScan $tweaks
            foreach ($k in $kept) { $row = $tweaks | Where-Object { $_.Id -eq $k.Id } | Select-Object -First 1; if ($row) { $row.Result = $k.Result; $row.Detail = $k.Detail; Update-Row $row 'done' } }
            Set-Busy $false
            $summary.Text += " Shared settings restored for every account: $($s2.Restored)$(if ($s2.Failed) { ", $($s2.Failed) could NOT be restored" })."
            if ($s2.Restart) { $sum.Restart = $true }
        }
    }
    foreach ($m in @($all | Where-Object { $_.Result -eq 'Manual' })) {
        $row = $tweaks | Where-Object { $_.Id -eq $m.Id } | Select-Object -First 1
        if ((Show-LioManualSteps $m) -and $row) { $row.Result = ''; $row.Detail = $m.Detail; Update-Row $row 'done' }
    }
    if ($sum.Restart) {
        Show-RestartBanner @(Get-LioRestartPending)
        $a2 = Show-Ask 'Restart now to finish undoing?' 'Void Gaming Tweaks' 'YesNo' 'Question' 'No'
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
    $txt = "VOID GAMING TWEAKS - PC CHECK`r`nThis check only reads your settings. It does not change anything.`r`n`r`n"
    if ($fps.Count) {
        $txt += "=== WHAT LIMITS FORTNITE FPS ON THIS PC ===`r`n`r`n"
        foreach ($i in $fps) { $txt += "$(& $mark $i.Level)$($i.Text)`r`n`r`n" }
        $txt += "[!] = likely holding FPS back   [?] = check yourself (Void Gaming Tweaks can't read it)   [$CHECK] = fine`r`n`r`n"
    }
    $txt += "=== GENERAL PC CHECK ===`r`n`r`n"
    foreach ($i in $items) { $txt += "$(& $mark $i.Level)$($i.Text)`r`n`r`n" }
    $txt += "=== LOGS ===`r`nLog files are in: $logDir`r`nClick 'Save report' to put one file on your Desktop that you can send to Void Gaming Tweaks support.`r`n"
    Write-Log "PC CHECK: $(($items | ForEach-Object { $_.Text }) -join ' | ')"
    foreach ($i in $fps) { Write-Log "FPS CHECK [$($i.Level)]: $($i.Text)" }
    if (-not $SelfTest) { Show-TextWindow 'Void Gaming Tweaks - PC Check' $txt }
} })

$btnNet.Add_Click({ Invoke-Safely 'connection test' {
    Set-Busy $true; $summary.Text = 'Testing your connection (about 20 seconds)...'; [System.Windows.Forms.Application]::DoEvents()
    $r = Measure-LioConnection
    Set-Busy $false; $summary.Text = $r.Text
    Write-Log "Connection test: $($r.Text)"
} })

$btnLog.Add_Click({ Invoke-Safely 'opening the log folder' { Start-Process explorer.exe "`"$logDir`"" } })
$btnReport.Add_Click({ Invoke-Safely 'saving the report' {
    Set-Busy $true; $summary.Text = 'Saving a report for Void Gaming Tweaks support...'; [System.Windows.Forms.Application]::DoEvents()
    $desk = if ($script:Ctx.SameUser) { [Environment]::GetFolderPath('Desktop') } else { Join-Path $script:Ctx.ProfilePath 'Desktop' }
    $file = New-LioSupportReport $logDir $packInfo.packs $desk
    Set-Busy $false; $summary.Text = "Report saved: $file"
    Write-Log "Support report saved: $file"
    $script:LastReport = $file
    if (-not $SelfTest) { try { Start-Process explorer.exe "/select,`"$file`"" } catch { } }
    [void](Show-Ask "Report saved:`n$file`n`nSend this file to Void Gaming Tweaks support (Discord: https://discord.gg/meK8HTgKV). Your Windows account name, account ID and PC name were removed from it." 'Void Gaming Tweaks' 'OK' 'Information')
} })
$btnRestart.Add_Click({
    $ans = Show-Ask 'Restart your PC now? Save any open work first.' 'Void Gaming Tweaks' 'YesNo' 'Question' 'No'
    if ($ans -eq 'Yes') { Restart-LioComputer; Close-LioApp }
})

# ---------------------------------------------------------------------
#  OPTIMIZATION CENTER tabs: FPS Boost, Network Boost, PC Health Check
#  Scans only read. Every change: explanation first, then Yes/No, then
#  backup -> apply -> verify. Each change has its own Undo.
# ---------------------------------------------------------------------
$script:CenterLog = [ordered]@{}
$script:RestorePointDone = $false
function Save-LioAppShot($name) {
    if (-not (Test-Path 'C:\LioTestKeys')) { return }   # test machines only
    $name = "$($packInfo.pack)-$name"   # one picture set per product
    try {
        $dir = 'C:\LioTestKeys\shots'; if (-not (Test-Path $dir)) { New-Item -ItemType Directory $dir | Out-Null }
        [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap $form.Width, $form.Height
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $form.Width, $form.Height))
        $bmp.Save((Join-Path $dir "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    } catch { }
}
function New-LioLabel($panel, $text, $x, $y, $w, $h, $color, $size, $bold) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y); $l.Size = New-Object System.Drawing.Size($w, $h)
    $l.ForeColor = $(if ($color) { $color } else { $C.Muted }); if ($size) { $l.Font = New-Font $size $bold }
    $panel.Controls.Add($l); return $l
}
function New-LioResultBox($panel, $x, $y, $w, $h) {
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = 'Vertical'; $tb.WordWrap = $true
    $tb.Location = New-Object System.Drawing.Point($x, $y); $tb.Size = New-Object System.Drawing.Size($w, $h)
    $tb.BackColor = $C.Panel; $tb.ForeColor = $C.Text; $tb.BorderStyle = 'FixedSingle'; $tb.Font = New-Font 9.5 $false
    $panel.Controls.Add($tb); return $tb
}
function New-LioChangeList($panel, $x, $y, $w, $h) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $false; $lv.HeaderStyle = 'Nonclickable'; $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point($x, $y); $lv.Size = New-Object System.Drawing.Size($w, $h)
    $lv.BackColor = $C.Panel; $lv.ForeColor = $C.Text; $lv.BorderStyle = 'FixedSingle'
    [void]$lv.Columns.Add('Change', [int]($w * 0.62)); [void]$lv.Columns.Add('Status', [int]($w * 0.35))
    $panel.Controls.Add($lv); return $lv
}
function Update-LioChangeList($lv, $items) {
    $keepId = if ($lv.SelectedItems.Count) { [string]$lv.SelectedItems[0].Tag } else { $null }   # keep the user's selection after a refresh
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($t in $items) {
        $st = Get-StatusText $t 'done'
        $it = New-Object System.Windows.Forms.ListViewItem($(if ($t.Restart) { "$($t.Name)  (restart)" } else { $t.Name }))
        [void]$it.SubItems.Add($st[0]); $it.UseItemStyleForSubItems = $false; $it.SubItems[1].ForeColor = $st[1]; $it.Tag = $t.Id
        if ($t.State -eq 'Unsupported') { $it.ForeColor = $C.Muted }
        [void]$lv.Items.Add($it)
        if ($keepId -and $t.Id -eq $keepId) { $it.Selected = $true }
    }
    $lv.EndUpdate()
}
function Get-LioSelectedChange($lv) {
    if (-not $lv.SelectedItems.Count) { return $null }
    $id = [string]$lv.SelectedItems[0].Tag
    return $tweaks | Where-Object { $_.Id -eq $id } | Select-Object -First 1
}
function Sync-LioAllLists {
    foreach ($t in $tweaks) { Update-Row $t 'done' }
    if ($script:FpsList) { Update-LioChangeList $script:FpsList $script:FpsItems }
    if ($script:NetList) { Update-LioChangeList $script:NetList $script:NetItems }
}
function Format-LioSummary($sum) {
    $t = "$($sum.Applied) applied, $($sum.Optimal) already optimal"
    if ($sum.Skipped) { $t += ", $($sum.Skipped) skipped" }
    if ($sum.Failed) { $t += ", $($sum.Failed) FAILED (see the list for why)" }
    return $t
}
# Applies a list of changes the user has ALREADY confirmed. Same engine as the big Optimize button.
function Invoke-LioConfirmedApply($items, $statusLabel) {
    if (Show-LioBackupBlocked) { return @{ Applied = 0; Optimal = 0; Failed = 0; Skipped = 0; Restart = $false; RestartFor = @(); Blocked = $true } }
    if (-not $script:RestorePointDone) {
        $statusLabel.Text = 'Creating a Windows restore point first (can take up to a minute)...'; [System.Windows.Forms.Application]::DoEvents()
        $rp = New-LioRestorePoint; $script:RestorePointDone = $true; Write-Log "Restore point: $($rp.Detail)"
    }
    $keep = @{}; foreach ($t in $tweaks) { $keep[$t.Id] = $t.Selected; $t.Selected = ($items.Id -contains $t.Id); if ($t.Selected) { $t.Result = '' } }
    $sum = Invoke-LioApply $tweaks { param($t, $phase) if ($phase -eq 'done') { Write-Log ("{0}: {1} - {2}" -f $t.Result.ToUpper(), $t.Name, $t.Detail) } }
    foreach ($t in $tweaks) { $t.Selected = $keep[$t.Id] }
    Sync-LioAllLists
    if ($sum.Restart -or (Get-LioRestartPending)) { Show-RestartBanner @(Get-LioRestartPending) }
    return $sum
}
function Invoke-LioApplyOne($lv, $statusLabel) {
    if (Show-LioBackupBlocked) { $statusLabel.Text = 'Nothing was changed: the backup of your original settings could not be read.'; return }
    $t = Get-LioSelectedChange $lv
    if (-not $t) { [void](Show-Ask 'Click a change in the list first.' 'Void Gaming Tweaks'); return }
    if ($t.State -eq 'Unsupported') { [void](Show-Ask "$($t.Name) isn't available on this PC:`n$($t.Detail)" 'Void Gaming Tweaks'); return }
    if ($t.State -eq 'Optimal' -and $t.Id -ne 'flush-dns') { [void](Show-Ask "$($t.Name) is already set. Nothing to change." 'Void Gaming Tweaks'); return }
    if ($t.Id -eq 'fortnite-settings' -and (Test-LioFortniteRunning)) { [void](Show-Ask 'Close Fortnite first - its settings can only be changed while it is closed.' 'Void Gaming Tweaks'); return }
    $extra = ''
    if ($t.Id -eq 'fortnite-settings') {
        if ($fnCombo) { $script:Ctx.Options.FortnitePreset = @('smooth', 'maxfps', 'keep')[$fnCombo.SelectedIndex] }
        $extra = "`n`nFortnite graphics choice: $(@{ smooth = 'Smooth'; maxfps = 'Max FPS'; keep = 'Keep my graphics' }[$script:Ctx.Options.FortnitePreset]) (change it on the Optimize tab)."
    }
    $ans = Show-Ask "$(Get-LioExplanation $t)$extra`n`nMake this change now?" 'Void Gaming Tweaks - explain before applying' 'YesNo' 'Question' 'Yes'
    Write-Log "CONFIRM $($t.Id): $ans"
    if ($ans -ne 'Yes') { $statusLabel.Text = 'Nothing was changed.'; return }
    Set-Busy $true
    try { $sum = Invoke-LioConfirmedApply @($t) $statusLabel } finally { Set-Busy $false }
    $statusLabel.Text = "$($t.Name): $($t.Result). $($t.Detail)"
    $script:CenterLog["apply-$($t.Id)"] = @{ Result = $t.Result; Detail = $t.Detail; Summary = $sum }
}
function Invoke-LioUndoOne($lv, $statusLabel) {
    if (Show-LioBackupBlocked) { $statusLabel.Text = 'Nothing was changed: the backup of your original settings could not be read.'; return }
    $t = Get-LioSelectedChange $lv
    if (-not $t) { [void](Show-Ask 'Click a change in the list first.' 'Void Gaming Tweaks'); return }
    if (-not (Test-LioHasUndoRecord $t)) { [void](Show-Ask "Void Gaming Tweaks hasn't changed '$($t.Name)' on this account, so there is nothing to undo." 'Void Gaming Tweaks'); return }
    $ans = Show-Ask "Put '$($t.Name)' back to how it was before Void Gaming Tweaks changed it?" 'Void Gaming Tweaks - Undo' 'YesNo' 'Question' 'Yes'
    if ($ans -ne 'Yes') { return }
    Set-Busy $true
    try {
        $sum = Invoke-LioUndo @($t) { param($x, $phase) if ($phase -eq 'done') { Write-Log ("UNDO {0}: {1} - {2}" -f $x.Result.ToUpper(), $x.Name, $x.Detail) } }
        $res = $t.Result; $det = $t.Detail
        Invoke-LioScan @($t); $t.Result = $res; $t.Detail = $det
        Sync-LioAllLists
    } finally { Set-Busy $false }
    $statusLabel.Text = "$($t.Name): $res. $det"
    if ($res -eq 'Manual' -and (Show-LioManualSteps $t)) { $statusLabel.Text = "$($t.Name): $($t.Detail)"; Sync-LioAllLists }
    if ($sum.Restart) { Show-RestartBanner @(Get-LioRestartPending) }
    $script:CenterLog["undo-$($t.Id)"] = @{ Result = $res; Detail = $det }
}
function Add-LioNeedsAdmin($panel) {
    foreach ($ctl in @($panel.Controls)) { $ctl.Visible = $false }
    [void](New-LioLabel $panel "Scans and changes on this tab need administrator permission.`r`nOpen the optimizer from the Optimize tab." 24 24 880 60 $C.Text 11 $false)
}

# ---------------- FPS Boost ----------------
$P = $script:CenterPanels['fps']
$script:FpsItems = @($tweaks | Where-Object { @($_.Packs) -contains 'fps' -or @($_.Packs) -contains 'input' })
$btnFps = New-Btn "$BOLT  IMPROVE MY FPS" 24 10 360 56 $true; $P.Controls.Add($btnFps)
[void](New-LioLabel $P 'Scans your hardware, Windows version, CPU/GPU/RAM use, storage and background apps, and shows what may be holding FPS back. The scan changes nothing. Void Gaming Tweaks cannot promise a specific FPS gain - results depend on your PC and game.' 400 10 540 60 $null $null $false)
[void](New-LioLabel $P 'Preset:' 24 82 60 24 $C.Text 10 $true)
$script:PresetBtns = @{}; $px = 84
foreach ($k in (Get-LioPresets).Keys) {
    $b = New-Btn (Get-LioPresets)[$k].Name $px 76 170 34 $false; $b.Tag = $k
    $b.Add_Click({ Invoke-Safely 'choosing a preset' { Select-LioFpsPreset $this.Tag } })
    $P.Controls.Add($b); $script:PresetBtns[$k] = $b; $px += 178
}
$btnPresetApply = New-Btn 'Apply preset...' 620 76 150 34 $false; $btnPresetApply.Enabled = $false; $P.Controls.Add($btnPresetApply)
$presetLbl = New-LioLabel $P 'Pick a preset to see exactly what it changes. Nothing is changed until you confirm.' 24 114 915 34 $null $null $false
$fpsBox = New-LioResultBox $P 24 150 450 330
$fpsBox.Text = "Click IMPROVE MY FPS to scan this PC.`r`n`r`nAfter the scan, pick a preset or click any change on the right to read what it does before applying it."
$script:FpsList = New-LioChangeList $P 484 150 455 330
$fpsApply = New-Btn 'Explain & apply selected' 484 488 190 34 $false
$fpsUndo = New-Btn "$UNDO  Undo selected" 682 488 140 34 $false
$fpsUndoAll = New-Btn "$UNDO  Undo All" 830 488 109 34 $false
$P.Controls.AddRange(@($fpsApply, $fpsUndo, $fpsUndoAll))
if (-not $script:FpsItems.Count) {
    foreach ($ctl in @($fpsApply, $fpsUndo, $btnPresetApply)) { $ctl.Enabled = $false }
    $script:FpsList.Visible = $false
    [void](New-LioLabel $P "FPS and input changes are in Void FPS Boost and Void Optimizer. The FPS scan and PC Health Check work in every pack." 484 150 455 60 $C.Warn 9.5 $false)
}
$fpsStatus = New-LioLabel $P 'Ready.' 24 530 915 40 $C.Text 10 $true
$fpsBox.Anchor = 'Top, Bottom, Left'; $script:FpsList.Anchor = 'Top, Bottom, Left, Right'
foreach ($ctl in @($fpsApply, $fpsUndo, $fpsUndoAll)) { $ctl.Anchor = 'Bottom, Right' }; $fpsStatus.Anchor = 'Bottom, Left, Right'

function Invoke-LioFpsScan {
    Set-Busy $true
    try {
        $fpsStatus.Text = 'Scanning your PC (about 10 seconds)...'; [System.Windows.Forms.Application]::DoEvents()
        $health = @(Get-LioHealth)
        $fps = @(); if ($packInfo.packs -contains 'fps') { $fps = @(Get-LioFpsCheck) }
        Invoke-LioScan $tweaks
        $bott = @(Get-LioBottlenecks $health $fps)
        $todo = @($script:FpsItems | Where-Object { $_.State -eq 'NotApplied' })
        $L = New-Object System.Collections.Generic.List[string]
        $L.Add('FPS SCAN - this scan only reads your PC. Nothing was changed.'); $L.Add('')
        $L.Add('=== YOUR PC')
        foreach ($h in $health) { $L.Add("$($h.Label): $($h.Value)") }
        try { $d = @(Get-LioDisplays); if ($d.Count) { $L.Add('Screen: ' + (($d | ForEach-Object { "$($_.Width)x$($_.Height) at $($_.CurrentHz)Hz (max $($_.MaxHz)Hz)" }) -join '; ')) } } catch { }
        $L.Add(''); $L.Add('=== POSSIBLE BOTTLENECKS')
        if ($bott.Count) { foreach ($b in $bott) { $L.Add("[!] $b"); $L.Add('') } } else { $L.Add('Nothing obvious found. Scan again while your game is open for a live reading.'); $L.Add('') }
        $L.Add('=== RECOMMENDED SAFE CHANGES')
        if ($todo.Count) { foreach ($t in $todo) { $L.Add("- $($t.Name): $($t.Detail)") } } else { $L.Add('Every change in your pack is already set.') }
        $L.Add(''); $L.Add('These may improve smoothness or input delay. How much depends on your PC and game; Void Gaming Tweaks does not promise a number.')
        if ($fps.Count) { $L.Add(''); $L.Add('=== WHAT LIMITS FORTNITE FPS'); foreach ($i in $fps) { $L.Add("- $($i.Text)") } }
        $fpsBox.Text = $L -join "`r`n"
        Sync-LioAllLists
        $fpsStatus.Text = "Scan finished: $($bott.Count) possible bottleneck(s), $($todo.Count) change(s) recommended. Click a change to read it before applying."
        $script:CenterLog['fpsScan'] = @{ Bottlenecks = $bott.Count; Recommended = @($todo | ForEach-Object { $_.Id }); Readings = $health.Count }
        Write-Log "FPS SCAN: $($bott.Count) bottlenecks; recommended: $(@($todo | ForEach-Object { $_.Id }) -join ', ')"
    } finally { Set-Busy $false }
}
function Select-LioFpsPreset($k) {
    if (-not $script:FpsScanned) { Invoke-LioScan $tweaks; $script:FpsScanned = $true }
    $p = Select-LioPreset $tweaks $k
    foreach ($b in $script:PresetBtns.Keys) { $script:PresetBtns[$b].BackColor = $(if ($b -eq $k) { $C.Red } else { $C.Panel }) }
    $script:ChosenPreset = $k
    $will = @($tweaks | Where-Object { $_.Selected -and ($_.State -ne 'Optimal' -or $_.Id -eq 'flush-dns') })
    $presetLbl.Text = "$($p.Name): $((Get-LioPresets)[$k].Text)  Will change $($will.Count) setting(s)" + $(if ($p.NotInPack.Count) { "; $($p.NotInPack.Count) part(s) are not in your pack" } else { '' }) + '.'
    $btnPresetApply.Enabled = $true
    foreach ($t in $tweaks) { $t.Selected = [bool]$rows[$t.Id].Checked }   # choosing a preset does not change the Optimize tab's ticks
    $script:CenterLog['preset'] = @{ Id = $k; Selected = $p.Selected; NotInPack = $p.NotInPack }
}
function Invoke-LioPresetApply {
    if (Show-LioBackupBlocked) { $fpsStatus.Text = 'Nothing was changed: the backup of your original settings could not be read.'; return }
    $k = $script:ChosenPreset; if (-not $k) { return }
    $p = Select-LioPreset $tweaks $k
    $items = @($tweaks | Where-Object { $_.Selected -and ($_.State -ne 'Optimal' -or $_.Id -eq 'flush-dns') })
    foreach ($t in $tweaks) { $t.Selected = [bool]$rows[$t.Id].Checked }
    if (-not $items.Count) { [void](Show-Ask "Everything in $($p.Name) is already set on this PC." 'Void Gaming Tweaks'); return }
    $fnName = @{ keep = 'Keep my graphics (only frame cap, V-Sync, blur)'; smooth = 'Smooth (lower heavy effects)'; maxfps = 'Max FPS (lowest graphics)' }[$p.Fortnite]
    $txt = "$($p.Name) will make these $($items.Count) change(s):`n`n" + (($items | ForEach-Object { " - $($_.Name)$(if ($_.Restart) { ' (restart)' })" }) -join "`n")
    if ($items.Id -contains 'fortnite-settings') { $txt += "`n`nFortnite graphics: $fnName." }
    $txt += "`n`nEach setting is backed up first and can be undone one by one or with Undo All. Click a change in the list to read the full explanation of any item.`nAntivirus, Windows Defender, firewall and Windows Update security are never touched.`n`nApply $($p.Name) now?"
    $ans = Show-Ask $txt "Void Gaming Tweaks - $($p.Name)" 'YesNo' 'Question' 'Yes'
    Write-Log "CONFIRM preset ${k}: $ans"
    if ($ans -ne 'Yes') { $fpsStatus.Text = 'Nothing was changed.'; return }
    $script:Ctx.Options.FortnitePreset = $p.Fortnite
    if ($fnCombo) { $fnCombo.SelectedIndex = @{ smooth = 0; maxfps = 1; keep = 2 }[$p.Fortnite] }
    Set-Busy $true
    try { $sum = Invoke-LioConfirmedApply $items $fpsStatus } finally { Set-Busy $false }
    $fpsStatus.Text = "$($p.Name): $(Format-LioSummary $sum)."
    $script:CenterLog['presetApply'] = @{ Id = $k; Summary = $sum }
}
$btnFps.Add_Click({ Invoke-Safely 'the FPS scan' { Invoke-LioFpsScan; $script:FpsScanned = $true } })
$btnPresetApply.Add_Click({ Invoke-Safely 'applying the preset' { Invoke-LioPresetApply } })
$fpsApply.Add_Click({ Invoke-Safely 'applying the change' { Invoke-LioApplyOne $script:FpsList $fpsStatus } })
$fpsUndo.Add_Click({ Invoke-Safely 'undoing the change' { Invoke-LioUndoOne $script:FpsList $fpsStatus } })
$fpsUndoAll.Add_Click({ Invoke-Safely 'Undo All' { Invoke-UndoAll; Sync-LioAllLists; $fpsStatus.Text = $summary.Text } })
$script:FpsList.Add_DoubleClick({ Invoke-Safely 'explaining the change' { $t = Get-LioSelectedChange $script:FpsList; if ($t) { Show-TextWindow "Void Gaming Tweaks - $($t.Name)" (Get-LioExplanation $t) } } })

# ---------------- Network Boost ----------------
$P = $script:CenterPanels['net']
$script:NetItems = @($tweaks | Where-Object { @($_.Packs) -contains 'network' })
$btnNetFix = New-Btn "$BOLT  FIX MY NETWORK" 24 10 360 56 $true; $P.Controls.Add($btnNetFix)
[void](New-LioLabel $P 'Tests your connection (ping, jitter, packet loss to the internet and to your router), checks Wi-Fi or Ethernet, and explains what to fix. The test changes nothing. Void Gaming Tweaks never turns off your firewall, antivirus or any security protection.' 400 10 540 60 $null $null $false)
$helpTopics = [ordered]@{ test = 'Connection Test'; ping = 'High Ping Help'; loss = 'Packet Loss Help'; wifi = 'Wi-Fi Optimization'; eth = 'Ethernet Optimization' }
$hx = 24
foreach ($k in $helpTopics.Keys) {
    $b = New-Btn $helpTopics[$k] $hx 76 $(if ($k -eq 'eth') { 175 } else { 172 }) 34 $false; $b.Tag = $k
    $b.Add_Click({ Invoke-Safely 'network help' { Show-LioNetHelp $this.Tag } })
    $P.Controls.Add($b); $hx += 182
}
$netBox = New-LioResultBox $P 24 120 $(if ($script:NetItems.Count) { 450 } else { 915 }) 360
$netBox.Text = "Click FIX MY NETWORK to test your connection (about 30 seconds).`r`n`r`nOr choose a help topic above."
if ($script:NetItems.Count) {
    $script:NetList = New-LioChangeList $P 484 120 455 360; $script:NetList.Anchor = 'Top, Bottom, Left, Right'
    $netApply = New-Btn 'Explain & apply selected' 484 488 190 34 $false
    $netUndo = New-Btn "$UNDO  Undo selected" 682 488 140 34 $false
    $P.Controls.AddRange(@($netApply, $netUndo)); foreach ($ctl in @($netApply, $netUndo)) { $ctl.Anchor = 'Bottom, Right' }
} else {
    [void](New-LioLabel $P 'Network changes are in Void Ping Reducer and Void Optimizer. The tests and help work in every pack.' 24 488 915 34 $C.Warn 9.5 $false)
}
$netBox.Anchor = 'Top, Bottom, Left'
$netStatus = New-LioLabel $P 'Ready.' 24 530 915 40 $C.Text 10 $true; $netStatus.Anchor = 'Bottom, Left, Right'

function Invoke-LioNetScan([switch]$TestOnly) {
    Set-Busy $true
    try {
        $netStatus.Text = 'Testing your connection (about 30 seconds)...'; [System.Windows.Forms.Application]::DoEvents()
        $info = Get-LioNetworkInfo
        $n = if ($SelfTest) { 4 } else { 20 }
        $inet = Measure-LioLink '1.1.1.1' $n
        $router = if ($info.Gateway) { Measure-LioLink $info.Gateway ([math]::Ceiling($n / 2)) } else { $null }
        $dx = Get-LioNetworkDiagnosis $info $inet $router
        $fmt = { param($m) if ($m.Ok) { "ping $($m.Avg) ms, jitter $($m.Jitter) ms, packet loss $($m.Loss)%" } else { 'no reply' } }
        $L = New-Object System.Collections.Generic.List[string]
        $L.Add('CONNECTION TEST - this test only reads. Nothing was changed.'); $L.Add('')
        $L.Add("Connection: $($info.Type)$(if ($info.Adapter) { " ($($info.Adapter))" })")
        if ($info.LinkSpeed) { $L.Add("Link speed: $($info.LinkSpeed)") }
        if ($info.Type -eq 'Wi-Fi') { $L.Add("Wi-Fi signal: $(if ($null -ne $info.Signal) { "$($info.Signal)%" } else { $script:NotReadable })   Band: $(if ($info.Band) { $info.Band } else { $script:NotReadable })") }
        $L.Add("Internet (1.1.1.1): $(& $fmt $inet)")
        $L.Add("Your router: $(if ($router) { & $fmt $router } else { 'Not available (router address not found)' })")
        $L.Add('Ping is measured with Windows ping (ICMP). Game servers can differ; some networks block ping.')
        $L.Add(''); $L.Add('=== WHAT WE FOUND'); foreach ($x in $dx.Problems) { $L.Add("- $x") }
        if (-not $TestOnly) {
            $L.Add(''); $L.Add('=== RECOMMENDED FIXES'); foreach ($x in $dx.Fixes) { $L.Add("- $x") }
            if ($script:NetItems.Count) {
                $todo = @($script:NetItems | Where-Object { $_.State -eq 'NotApplied' -and $_.Id -ne 'dns-cloudflare' })
                $L.Add(''); $L.Add('=== WINDOWS SETTINGS THAT CAN HELP (click one on the right, read it, then apply)')
                if ($todo.Count) { foreach ($t in $todo) { $L.Add("- $($t.Name)") } } else { $L.Add('- Already set.') }
                $L.Add('- Cloudflare DNS is optional: it does not lower ping to game servers, but can help if website and game lookups are slow or failing.')
            }
        }
        $netBox.Text = $L -join "`r`n"
        if ($script:NetItems.Count) { Invoke-LioScan $script:NetItems; Sync-LioAllLists }
        $netStatus.Text = "Test finished. $($dx.Problems[0])"
        $script:CenterLog['network'] = @{ Type = $info.Type; Internet = $inet; Router = $router; Problems = $dx.Problems }
        Write-Log "NETWORK: $($info.Type); internet $(& $fmt $inet); router $(if ($router) { & $fmt $router } else { 'n/a' }); $($dx.Problems -join ' | ')"
    } finally { Set-Busy $false }
}
function Show-LioNetHelp($k) {
    if ($k -eq 'test') { Invoke-LioNetScan -TestOnly; return }
    $text = switch ($k) {
        'ping' { "HIGH PING HELP`r`n`r`nPing is the time for data to reach the game server and come back. Most of it comes from distance, so:`r`n`r`n- Choose the game server region closest to you (Fortnite: Settings > Game > Matchmaking Region).`r`n- Pause downloads, updates, cloud backups and video streaming on every device while you play.`r`n- Use Ethernet instead of Wi-Fi.`r`n- Restart your router if ping is suddenly higher than usual.`r`n- DNS changes do NOT lower in-game ping; be careful of tools that promise they do.`r`n`r`nWindows settings that can help (Void Ping Reducer or Void Optimizer): network adapter power saving off, multimedia network throttling off, Windows Update background uploading off. Read each one on the right before applying." }
        'loss' { "PACKET LOSS HELP`r`n`r`nPacket loss means some data never arrives, which causes rubber-banding and delayed hits.`r`n`r`n1. Run FIX MY NETWORK. If the router test also shows loss, the problem is inside your home (usually Wi-Fi).`r`n2. Use Ethernet, or move closer to the router.`r`n3. Restart the router and modem (unplug for 30 seconds).`r`n4. Check cables: replace damaged Ethernet cables and make sure the modem cable is tight.`r`n5. If loss happens even on Ethernet with a good router test, contact your internet provider and tell them the loss percentage and times." }
        'wifi' { "WI-FI OPTIMIZATION`r`n`r`n- Connect to the 5 GHz (or 6 GHz) network if your router has one. 2.4 GHz reaches further but has more interference.`r`n- Keep the PC in the same room as the router if you can; walls, floors and metal block signal.`r`n- Aim for a signal above 70% (FIX MY NETWORK shows it).`r`n- Fewer devices streaming at the same time means less lag.`r`n- Update your Wi-Fi adapter driver from your PC maker's website.`r`n- Powerline adapters or a mesh system's Ethernet port are good options when a long cable isn't possible.`r`n`r`nVoid Gaming Tweaks can turn off Wi-Fi adapter power saving (Void Ping Reducer or Void Optimizer); read it on the right first." }
        'eth' { "ETHERNET OPTIMIZATION`r`n`r`n- Use a Cat5e, Cat6 or newer cable. FIX MY NETWORK shows the link speed: it should say 1 Gbps (or 2.5 Gbps). 100 Mbps usually means a damaged cable or an old port.`r`n- Plug directly into the router, not through an old switch.`r`n- Update your network adapter driver from the motherboard or PC maker's website.`r`n- Unplug and re-plug the cable firmly at both ends.`r`n`r`nVoid Gaming Tweaks can turn off network adapter power saving (Void Ping Reducer or Void Optimizer); read it on the right first." }
    }
    $netBox.Text = $text; $netStatus.Text = "$($helpTopics[$k]) - nothing was changed."
}
$btnNetFix.Add_Click({ Invoke-Safely 'the network test' { Invoke-LioNetScan } })
if ($script:NetList) {
    $netApply.Add_Click({ Invoke-Safely 'applying the change' { Invoke-LioApplyOne $script:NetList $netStatus } })
    $netUndo.Add_Click({ Invoke-Safely 'undoing the change' { Invoke-LioUndoOne $script:NetList $netStatus } })
    $script:NetList.Add_DoubleClick({ Invoke-Safely 'explaining the change' { $t = Get-LioSelectedChange $script:NetList; if ($t) { Show-TextWindow "Void Gaming Tweaks - $($t.Name)" (Get-LioExplanation $t) } } })
}

# ---------------- PC Health Check ----------------
$P = $script:CenterPanels['health']
$btnHealth = New-Btn "$BOLT  SCAN MY PC" 24 10 360 56 $true; $P.Controls.Add($btnHealth)
[void](New-LioLabel $P "Reads CPU, graphics, memory and storage use, temperatures (if this PC shares them), startup apps and background processes. It changes nothing. Readings Windows doesn't provide are marked 'Not available' - never guessed." 400 10 540 60 $null $null $false)
$healthList = New-Object System.Windows.Forms.ListView
$healthList.View = 'Details'; $healthList.FullRowSelect = $true; $healthList.HeaderStyle = 'Nonclickable'
$healthList.Location = New-Object System.Drawing.Point(24, 76); $healthList.Size = New-Object System.Drawing.Size(915, 300); $healthList.Anchor = 'Top, Bottom, Left, Right'
$healthList.BackColor = $C.Panel; $healthList.ForeColor = $C.Text; $healthList.BorderStyle = 'FixedSingle'
[void]$healthList.Columns.Add('Reading', 160); [void]$healthList.Columns.Add('Value', 470); [void]$healthList.Columns.Add('Status', 110); [void]$healthList.Columns.Add('', 150)
$P.Controls.Add($healthList)
$healthNote = New-LioResultBox $P 24 384 915 96; $healthNote.Anchor = 'Bottom, Left, Right'
$healthNote.Text = 'Click SCAN MY PC. Click a reading to see what it means and what to do.'
$hTask = New-Btn 'Open Task Manager' 24 488 170 34 $false
$hStartup = New-Btn 'Manage startup apps' 202 488 180 34 $false
$hStorage = New-Btn 'Open Storage settings' 390 488 180 34 $false
$P.Controls.AddRange(@($hTask, $hStartup, $hStorage)); foreach ($ctl in @($hTask, $hStartup, $hStorage)) { $ctl.Anchor = 'Bottom, Left' }
$tip.SetToolTip($hTask, 'Opens Windows Task Manager so you can close apps yourself. Void Gaming Tweaks never closes apps.')
$tip.SetToolTip($hStartup, 'Opens Task Manager > Startup apps, where you can turn apps off (and back on) yourself.')
$tip.SetToolTip($hStorage, 'Opens Settings > System > Storage to free up space.')
$healthStatus = New-LioLabel $P 'Ready.' 24 530 915 40 $C.Text 10 $true; $healthStatus.Anchor = 'Bottom, Left, Right'
$script:HealthReadings = @()

function Invoke-LioHealthScan {
    Set-Busy $true
    try {
        $healthStatus.Text = 'Scanning your PC...'; [System.Windows.Forms.Application]::DoEvents()
        $script:HealthReadings = @(Get-LioHealth)
        $healthList.BeginUpdate(); $healthList.Items.Clear()
        foreach ($h in $script:HealthReadings) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$h.Label)
            [void]$it.SubItems.Add([string]$h.Value)
            $st = switch ($h.Status) { 'ok' { @("$CHECK OK", $C.Ok) } 'warn' { @('! Check', $C.Warn) } 'unavailable' { @('Not available', $C.Muted) } default { @('Info', $C.Lilac) } }
            [void]$it.SubItems.Add($st[0]); [void]$it.SubItems.Add('')
            $it.UseItemStyleForSubItems = $false; $it.SubItems[2].ForeColor = $st[1]
            if ($h.Status -eq 'unavailable') { $it.SubItems[1].ForeColor = $C.Muted }
            $it.Tag = $h.Key; [void]$healthList.Items.Add($it)
        }
        $healthList.EndUpdate()
        $w = @($script:HealthReadings | Where-Object Status -eq 'warn').Count; $na = @($script:HealthReadings | Where-Object Status -eq 'unavailable').Count
        $healthStatus.Text = "Scan finished: $w thing(s) to check, $na reading(s) not available on this PC. Nothing was changed."
        $healthNote.Text = (($script:HealthReadings | Where-Object { $_.Status -eq 'warn' -and $_.Note } | ForEach-Object { "[!] $($_.Label): $($_.Note)" }) -join "`r`n")
        if (-not $healthNote.Text) { $healthNote.Text = 'Nothing needs attention. Click a reading for details.' }
        $script:CenterLog['health'] = @($script:HealthReadings | ForEach-Object { [ordered]@{ Key = $_.Key; Value = $_.Value; Status = $_.Status } })
        Write-Log "HEALTH: $(($script:HealthReadings | ForEach-Object { "$($_.Label)=$($_.Value) [$($_.Status)]" }) -join ' | ')"
    } finally { Set-Busy $false }
}
$btnHealth.Add_Click({ Invoke-Safely 'the PC health scan' { Invoke-LioHealthScan } })
$healthList.Add_SelectedIndexChanged({ if ($healthList.SelectedItems.Count) { $h = $script:HealthReadings | Where-Object { $_.Key -eq [string]$healthList.SelectedItems[0].Tag } | Select-Object -First 1; if ($h) { $healthNote.Text = "$($h.Label): $($h.Value)`r`n$(if ($h.Note) { $h.Note } else { 'Nothing to do.' })" } } })
function Open-LioWindowsTool($what, $file, $arg) {
    Write-Log "OPEN $what"
    if ($SelfTest) { $script:CenterLog["open-$what"] = 'skipped in self-test'; return }
    if ($arg) { Start-Process -FilePath $file -ArgumentList $arg } else { Start-Process -FilePath $file }
}
$hTask.Add_Click({ Invoke-Safely 'opening Task Manager' { Open-LioWindowsTool 'taskmgr' 'taskmgr.exe' $null } })
$hStartup.Add_Click({ Invoke-Safely 'opening startup apps' { Open-LioWindowsTool 'startup' 'taskmgr.exe' '/0 /startup' } })
$hStorage.Add_Click({ Invoke-Safely 'opening Storage settings' { Open-LioWindowsTool 'storage' 'ms-settings:storagesense' $null } })

# ---------------- Updates ----------------
$P = $script:CenterPanels['upd']
[void](New-LioLabel $P 'UPDATES' 24 12 400 30 $C.Text 14 $true)
$updCur = New-LioLabel $P "This app: version $script:LioVersion ($($packInfo.title))" 24 52 915 24 $C.Text 11 $false
$updLatest = New-LioLabel $P 'Latest tested version: click Check for Updates.' 24 80 915 24 $C.Muted 11 $false
$btnUpdCheck = New-Btn "$BOLT  CHECK FOR UPDATES" 24 116 360 56 $true; $P.Controls.Add($btnUpdCheck)
$btnUpdGet = New-Btn 'Get the update...' 400 126 220 36 $false; $btnUpdGet.Enabled = $false; $P.Controls.Add($btnUpdGet)
[void](New-LioLabel $P "What's new" 24 186 400 24 $C.Text 11 $true)
$updNews = New-LioResultBox $P 24 212 915 190; $updNews.Anchor = 'Top, Bottom, Left, Right'
$updNews.Text = 'Click Check for Updates. Void Gaming Tweaks only reads a small file from liostweaks.netlify.app - nothing is downloaded or installed.'
$updHow = New-LioLabel $P "How updating works: 1. Click Get the update (you'll be asked first). 2. Your browser opens the Void Gaming Tweaks download page - log in and download the new version. 3. Run it. Your backups and Undo stay in C:\ProgramData\LioTweaks, so you can still undo earlier changes. Void Gaming Tweaks never installs updates by itself." 24 410 915 60 $C.Muted 9.5 $false
$updHow.Anchor = 'Bottom, Left, Right'
$updStatus = New-LioLabel $P 'Ready.' 24 530 915 40 $C.Text 10 $true; $updStatus.Anchor = 'Bottom, Left, Right'
$script:UpdInfo = $null
function Invoke-LioUpdateCheck {
    $btnUpdCheck.Enabled = $false; $updStatus.Text = 'Checking for updates...'; [System.Windows.Forms.Application]::DoEvents()
    try { $u = Get-LioUpdateInfo } finally { $btnUpdCheck.Enabled = $true }
    $script:UpdInfo = $u; $script:CenterLog['update'] = @{ Ok = $u.Ok; Current = $u.Current; Latest = $u.Latest; Newer = $u.Newer; Error = $u.Error }
    Write-Log "UPDATE CHECK: ok=$($u.Ok) current=$($u.Current) latest=$($u.Latest) newer=$($u.Newer) $($u.Error)"
    if (-not $u.Ok) { $updStatus.Text = $u.Error; $updLatest.Text = 'Latest tested version: unknown (could not check).'; $btnUpdGet.Enabled = $false; return }
    $updLatest.Text = "Latest tested version: $($u.Latest)$(if ($u.Released) { " (released $($u.Released))" })"
    $updNews.Text = "WHAT'S NEW IN $($u.Latest)`r`n`r`n" + (($u.WhatsNew | ForEach-Object { "- $_" }) -join "`r`n")
    $btnUpdGet.Enabled = [bool]$u.Newer
    $updStatus.Text = if ($u.Newer) { "Version $($u.Latest) is available. Click Get the update." } elseif ([version]$u.Current -gt [version]$u.Latest) { "You're running $($u.Current), newer than the latest tested release ($($u.Latest)) - a test version." } else { "You're up to date ($($u.Current))." }
}
function Invoke-LioGetUpdate {
    $u = $script:UpdInfo; if (-not $u -or -not $u.Newer) { return }
    $ans = Show-Ask "Version $($u.Latest) is available (you have $($u.Current)).`n`nOpen the Void Gaming Tweaks download page in your browser to download it?`n`nVoid Gaming Tweaks never downloads or installs updates by itself. Your backups and Undo are kept." 'Void Gaming Tweaks - update' 'YesNo' 'Question' 'No'
    Write-Log "UPDATE: open download page? $ans"
    if ($ans -ne 'Yes') { $updStatus.Text = 'Nothing was opened.'; return }
    if (-not ([string]$u.Page).StartsWith($script:SiteRoot)) { return }
    if ($SelfTest) { $script:CenterLog['updateOpened'] = $u.Page; return }
    Start-Process $u.Page
    $updStatus.Text = 'Opened the download page in your browser.'
}
$btnUpdCheck.Add_Click({ Invoke-Safely 'checking for updates' { Invoke-LioUpdateCheck } })
$btnUpdGet.Add_Click({ Invoke-Safely 'opening the update' { Invoke-LioGetUpdate } })

# Self-test (test machines): press the Optimization Center buttons like a user, including answering No once
function Select-LioListItem($lv, $id) { foreach ($it in $lv.Items) { $it.Selected = ([string]$it.Tag -eq $id) }; [System.Windows.Forms.Application]::DoEvents() }
function Get-LioStateOf($id) { $x = Get-LioTweaks @('fps', 'input', 'network') | Where-Object Id -eq $id; Invoke-LioScan @($x); return $x.State }
function Invoke-LioCenterSelfTest {
    Select-LioTab 'health'; $btnHealth.PerformClick(); $hStartup.PerformClick(); Save-LioAppShot 'center-1-health'
    Select-LioTab 'fps'; $btnFps.PerformClick(); Save-LioAppShot 'center-2-fps-scan'
    $script:PresetBtns['competitive'].PerformClick(); $script:CenterLog['competitiveLabel'] = $presetLbl.Text
    $script:PresetBtns['balanced'].PerformClick(); Save-LioAppShot 'center-3-fps-preset'
    if ($script:FpsItems.Id -contains 'game-mode') {
        $id = 'game-mode'; $script:CenterLog['testItem'] = $id
        Select-LioListItem $script:FpsList $id
        $fpsUndo.PerformClick(); $script:CenterLog['stateAfterUndo'] = Get-LioStateOf $id
        Select-LioListItem $script:FpsList $id
        $script:SelfTestOverride = 'No'; $fpsApply.PerformClick(); $script:CenterLog['stateAfterNo'] = Get-LioStateOf $id; $script:CenterLog['statusAfterNo'] = $fpsStatus.Text
        $btnPresetApply.PerformClick(); $script:CenterLog['stateAfterPreset'] = Get-LioStateOf $id
        Select-LioListItem $script:FpsList $id
        $fpsUndo.PerformClick(); $script:CenterLog['stateAfterUndo2'] = Get-LioStateOf $id
        Select-LioListItem $script:FpsList $id
        $fpsApply.PerformClick(); $script:CenterLog['stateAfterApply'] = Get-LioStateOf $id; Save-LioAppShot 'center-4-fps-applied'
    }
    Select-LioTab 'net'; $btnNetFix.PerformClick(); Save-LioAppShot 'center-5-network'
    if ($script:NetList -and $script:NetItems.Id -contains 'delivery-optimization') {
        $id = 'delivery-optimization'
        Select-LioListItem $script:NetList $id
        $netUndo.PerformClick(); $script:CenterLog['netStateAfterUndo'] = Get-LioStateOf $id
        Select-LioListItem $script:NetList $id
        $script:SelfTestOverride = 'No'; $netApply.PerformClick(); $script:CenterLog['netStateAfterNo'] = Get-LioStateOf $id; $script:CenterLog['netStatusAfterNo'] = $netStatus.Text
        Select-LioListItem $script:NetList $id
        $netApply.PerformClick(); $script:CenterLog['netStateAfterApply'] = Get-LioStateOf $id
    }
    Show-LioNetHelp 'wifi'; $script:CenterLog['wifiHelp'] = ($netBox.Text -split "`r`n")[0]
    Select-LioTab 'upd'; $btnUpdCheck.PerformClick(); $script:CenterLog['updateStatus'] = $updStatus.Text; Save-LioAppShot 'center-6-updates'
    Select-LioTab 'opt'
}

$oldSetBusy = ${function:Set-Busy}
function Set-Busy($busy) {
    & $oldSetBusy $busy
    foreach ($b in @($btnFps, $btnNetFix, $btnHealth, $fpsApply, $fpsUndo, $fpsUndoAll, $btnPresetApply, $netApply, $netUndo, $hTask, $hStartup, $hStorage) + @($script:PresetBtns.Values)) { if ($b) { $b.Enabled = -not $busy } }
    if (-not $busy -and -not $script:ChosenPreset) { $btnPresetApply.Enabled = $false }
    if (-not $busy -and -not $script:FpsItems.Count) { foreach ($ctl in @($fpsApply, $fpsUndo, $btnPresetApply)) { $ctl.Enabled = $false } }
    # While the backup can't be read, every button that changes or undoes settings stays off (checks and reports still work)
    if (-not $busy -and (Test-LioBackupBlocked)) { foreach ($ctl in @($btnOptimize, $btnUndo, $fpsApply, $fpsUndo, $fpsUndoAll, $btnPresetApply, $netApply, $netUndo)) { if ($ctl) { $ctl.Enabled = $false } } }
}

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
    foreach ($k in @($script:CenterPanels.Keys | Where-Object { $_ -ne 'upd' })) { Add-LioNeedsAdmin $script:CenterPanels[$k] }
}

if ($script:HasCC) {
    try {
        . (Join-Path $here 'LioControlCenter.ps1')
        Initialize-LioControlCenter
    } catch {
        Write-Log "Control Center could not start: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        $script:SelfTestErrors += "Control Center start: $($_.Exception.Message)"
        [void](Show-Ask "Lio Control Center could not start:`n$($_.Exception.Message)`n`nThe optimizer still works. Click Open Log and send the newest file to Void Gaming Tweaks support." 'Void Gaming Tweaks' 'OK' 'Warning')
        $script:HasCC = $false
        if ($script:TabBtns['cc']) { $script:TabBtns['cc'].Visible = $false }
    }
}
Select-LioTab $(if ($Tray -and $script:HasCC) { 'cc' } else { 'opt' })

# The account's lock is released when the window really closes (not when it hides in the tray), on the window's thread
$form.Add_FormClosed({ try { Close-LioSession } catch { Write-Log "Could not release the account lock: $($_.Exception.Message)" } })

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
        [void](Show-LioBackupBlocked)   # explains the problem once at start; buttons stay off while it lasts
        Set-Busy $false
    }

    if ($SelfTest) {
        # Unattended run used for testing on real Windows: press every button like a user would
        if ($script:IsAdmin) {
            $btnOptimize.PerformClick()
            $btnCheck.PerformClick()
            $btnReport.PerformClick()
            $btnOptimize.PerformClick()   # second run: should find everything already optimal
            try { Invoke-LioCenterSelfTest } catch { $script:SelfTestErrors += "Optimization Center self-test: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
            $btnUndo.PerformClick()
        }
        $cc = $null
        if ($script:HasCC) { try { $cc = Invoke-LioCcSelfTest } catch { $script:SelfTestErrors += "Control Center self-test: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } }
        $out = [ordered]@{
            Admin = $script:IsAdmin; TrayMode = [bool]$Tray; HasControlCenter = $script:HasCC
            Report = $script:LastReport
            Apply = $script:LastApply; Undo = $script:LastUndo; Errors = @($script:SelfTestErrors); Popups = @($script:SelfTestAnswers)
            Center = $script:CenterLog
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
try { [System.Windows.Forms.Application]::Run($form) }
finally { try { Close-LioSession } catch { } }   # same thread that took the lock; does nothing if FormClosed already released it
if ($script:HasCC) { Stop-LioControlCenter }
exit 0
