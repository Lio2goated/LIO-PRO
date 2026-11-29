<#
  LIO HUB - engine bridge
  Lets Lio Hub use the already-tested Lio Tweaks engine (LioEngine.ps1, delivered only to
  owners through the Lio Tweaks download server and checked by fingerprint before use).

  Actions (all answers are written as JSON to -OutFile):
    health  READ ONLY. PC health readings + FPS check + bottlenecks.
    scan    READ ONLY. The changes in the owned packs and whether each one is needed.
    apply   Applies the changes the user confirmed in Lio Hub (needs administrator permission).
    undo    Restores every setting Lio Tweaks changed (needs administrator permission).

  Rules: nothing is changed by health or scan. apply only touches the ids it is given, and only
  ids that belong to the owned packs. A Windows restore point is created before the first change.
#>
param(
    [ValidateSet('health', 'scan', 'apply', 'undo')][string]$Action,
    [string]$EngineDir,
    [string]$OutFile,
    [string]$Packs = '',
    [string]$Ids = '',
    [ValidateSet('', 'keep', 'smooth', 'maxfps')][string]$Fortnite = ''
)

$script:HubPackNames = @('fps', 'input', 'network')

function ConvertTo-HubList([string]$text, [string]$pattern) {
    @($text -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -cmatch $pattern } | Select-Object -Unique)
}
function Get-HubPacks([string]$text) { @(ConvertTo-HubList $text '^(fps|input|network)$') }
function Get-HubIds([string]$text) { @(ConvertTo-HubList $text '^[a-z0-9-]{1,40}$') }

function ConvertTo-HubTweak($t) {
    [ordered]@{
        id = [string]$t.Id; name = [string]$t.Name; packs = @($t.Packs); recommended = [bool]$t.Recommended
        restart = [bool]$t.Restart; state = [string]$t.State; detail = [string]$t.Detail; result = [string]$t.Result
        why = [string]$t.Why; explain = [string](Get-LioExplanation $t); hasBackup = [bool](Get-LioBackupEntry $t.Id)
    }
}

# The engine is loaded at script level (see the bottom of this file): PowerShell keeps functions
# from a dot-sourced file only in the scope that loaded it.
function Initialize-HubEngine {
    $script:IsAdmin = Test-LioAdmin
    Initialize-LioContext
    if (-not $script:IsAdmin) {
        # Read-only actions run without admin rights: use the signed-in account (same as the Lio Tweaks app)
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        $script:Ctx.Sid = $me.User.Value; $script:Ctx.UserName = $me.Name; $script:Ctx.ProfilePath = $env:USERPROFILE; $script:Ctx.SameUser = $true
        $script:BackupFile = Join-Path $script:LioRoot "backup-$($script:Ctx.Sid).json"; Read-LioBackup
    }
}

function Invoke-HubHealth {
    $health = @(Get-LioHealth 3)
    $fps = @(Get-LioFpsCheck)
    [ordered]@{
        ok = $true; action = 'health'
        health = @($health | ForEach-Object { [ordered]@{ key = $_.Key; label = $_.Label; value = [string]$_.Value; status = [string]$_.Status; note = [string]$_.Note } })
        fps = @($fps | ForEach-Object { [ordered]@{ level = [string]$_.Level; area = [string]$_.Area; text = [string]$_.Text } })
        bottlenecks = @(Get-LioBottlenecks $health $fps)
        restartPending = @(Get-LioRestartPending)
    }
}

function Invoke-HubScan([string[]]$packs) {
    $packs = @($packs | Where-Object { $_ })
    if (-not $packs.Count) { throw 'No owned packs were given.' }
    $tweaks = @(Get-LioTweaks $packs)
    Invoke-LioScan $tweaks
    $presets = Get-LioPresets
    [ordered]@{
        ok = $true; action = 'scan'; packs = $packs; admin = [bool]$script:IsAdmin
        tweaks = @($tweaks | ForEach-Object { ConvertTo-HubTweak $_ })
        presets = @($presets.Keys | ForEach-Object { $p = $presets[$_]; [ordered]@{ id = $_; name = $p.Name; text = $p.Text; fortnite = $p.Fortnite; ids = @($p.Ids) } })
        fortniteRunning = [bool](Test-LioFortniteRunning)
        restartPending = @(Get-LioRestartPending)
    }
}

function Invoke-HubApply([string[]]$packs, [string[]]$ids, [string]$fortnite) {
    if (-not $script:IsAdmin) { throw 'Applying changes needs administrator permission.' }
    $packs = @($packs | Where-Object { $_ }); $ids = @($ids | Where-Object { $_ })
    if (-not $packs.Count) { throw 'No owned packs were given.' }
    if (-not $ids.Count) { throw 'No changes were selected.' }
    $tweaks = @(Get-LioTweaks $packs)
    $known = @($tweaks | ForEach-Object Id)
    $notOwned = @($ids | Where-Object { $known -notcontains $_ })
    if ($notOwned.Count) { throw "These changes aren't in your packs: $($notOwned -join ', ')" }
    if ($ids -contains 'fortnite-settings' -and (Test-LioFortniteRunning)) { throw 'Close Fortnite first - its settings can only be changed while it is closed.' }
    if ($fortnite) { $script:Ctx.Options.FortnitePreset = $fortnite }
    $rp = New-LioRestorePoint
    foreach ($t in $tweaks) { $t.Selected = $ids -contains $t.Id; $t.Result = '' }
    Invoke-LioScan @($tweaks | Where-Object Selected)
    foreach ($t in $tweaks) { if ($ids -contains $t.Id -and $t.State -ne 'Unsupported') { $t.Selected = $true } }
    $sum = Invoke-LioApply $tweaks $null
    [ordered]@{
        ok = $true; action = 'apply'; restorePoint = [string]$rp.Detail
        summary = [ordered]@{ applied = $sum.Applied; optimal = $sum.Optimal; failed = $sum.Failed; skipped = $sum.Skipped; restart = [bool]$sum.Restart }
        results = @($tweaks | Where-Object { $ids -contains $_.Id } | ForEach-Object { ConvertTo-HubTweak $_ })
        restartPending = @(Get-LioRestartPending)
    }
}

function Invoke-HubUndo {
    if (-not $script:IsAdmin) { throw 'Undo needs administrator permission.' }
    $all = @(Get-LioTweaks $script:HubPackNames)   # undo anything any pack changed (same as the Lio Tweaks app)
    $had = @($all | Where-Object { Get-LioBackupEntry $_.Id } | ForEach-Object Id)
    $sum = Invoke-LioUndo $all $null
    [ordered]@{
        ok = $true; action = 'undo'
        summary = [ordered]@{ restored = $sum.Restored; failed = $sum.Failed; restart = [bool]$sum.Restart }
        results = @($all | Where-Object { $had -contains $_.Id } | ForEach-Object { ConvertTo-HubTweak $_ })
    }
}

function Write-HubResult($out) {
    $json = $out | ConvertTo-Json -Depth 8 -Compress
    if ($OutFile) { [IO.File]::WriteAllText($OutFile, $json, (New-Object Text.UTF8Encoding $false)) } else { $json }
}

function Invoke-HubAction {
    try {
        Initialize-HubEngine
        $packList = Get-HubPacks $Packs
        $out = switch ($Action) {
            'health' { Invoke-HubHealth }
            'scan' { Invoke-HubScan $packList }
            'apply' { Invoke-HubApply $packList (Get-HubIds $Ids) $Fortnite }
            'undo' { Invoke-HubUndo }
        }
    } catch {
        $out = [ordered]@{ ok = $false; action = $Action; error = $_.Exception.Message }
    }
    Write-HubResult $out
}

# Run only when started as a script (tests dot-source the functions above)
if ($MyInvocation.InvocationName -ne '.' -and $Action) {
    $engineFile = Join-Path $EngineDir 'LioEngine.ps1'
    if (-not (Test-Path -LiteralPath $engineFile)) { Write-HubResult ([ordered]@{ ok = $false; action = $Action; error = 'The Lio Tweaks engine is not installed.' }); return }
    try { . $engineFile } catch { Write-HubResult ([ordered]@{ ok = $false; action = $Action; error = "The Lio Tweaks engine couldn't start: $($_.Exception.Message)" }); return }
    Invoke-HubAction
}
