<#
  Windows compatibility checks for the 2026-12-06 safety remediation. Run on REAL Windows 10 or 11 in
  Windows PowerShell 5.1 (powershell.exe), as administrator, inside Windows Sandbox or a throwaway virtual machine.
  NOT for an everyday PC.

  Sections (details in VoidCompat.Helpers.ps1):
    A. Get-LioMachineSid compared with two independent Windows sources.
    B. The exact Get-LocalUser -SID errors in Windows PowerShell 5.1 and how the engine classifies them. Only in Windows
       Sandbox (after typing SANDBOX) or on a disposable VM started with -ThrowawayMachine (after typing
       THIS-PC-IS-DISPOSABLE) a temporary DISABLED local account is created, checked, removed by its SID, and checked
       again. On any other PC that part is skipped, whatever is typed.
    C. How Windows PowerShell 5.1 reads and writes Owners lists, including the Add-Member update the engine uses on a
       record read from disk.
    D. Real Save-LioBackup round trips in the temporary folder: a new record, the Add-Member path with two owners and
       with one owner, a save whose read-back check fails, and a save Windows refuses (file held open). After each failed
       save the shared backup and its .bak must be unchanged.
    E. The version 1 Undo script validates every genuine fixture (-Mode Validate only: nothing restored or changed).

  Before anything is created, Administrators is made the default owner of everything this process creates (and checked).
  Possible system changes, and nothing else:
    - a NEW, empty void-compat-<GUID> folder directly inside the system temp folder (the engine's only backup folder for
      this run), created with permissions for Administrators and SYSTEM only. It is checked before any test (exact name
      and place, not a link, protected, empty) and again before it is deleted; the delete never follows a link,
      junction or other reparse point and never changes a file with other hard links. If a check fails, nothing is deleted;
    - the temporary local account (B6-B9 only), created disabled and removed by its SID - an existing account with the
      same name, or one this run did not create, is never touched;
    - two report files (current folder, or %TEMP% if that fails).
  Never touched: C:\ProgramData\LioTweaks, anyone's %LOCALAPPDATA%\LioTweaks, the registry, power plans, DNS, adapters.
  Locks use test-only names, so a real Void Gaming Tweaks window is never blocked.
  If Windows shows a security warning, stop and record it. Do not bypass it.

    powershell -ExecutionPolicy Bypass -File Test-VoidWindowsCompat.ps1 -Repo C:\VoidSrc [-NoTempUser] [-ThrowawayMachine]
#>
param([Parameter(Mandatory = $true)][string]$Repo, [switch]$NoTempUser, [switch]$ThrowawayMachine, [string]$OutDir = (Get-Location).Path)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5) { Write-Host 'Run this in Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.'; exit 1 }
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host 'Run as administrator.'; exit 1 }

# Helpers first (they change nothing), then a NEW, checked void-compat-<GUID> folder directly inside the system temp folder,
# then $env:ProgramData pointed at it, and only then the engine
. (Join-Path $PSScriptRoot 'VoidCompat.Helpers.ps1')
# Everything this process (and the engine in it) creates from now on is owned by Administrators, never by the person's
# own account, whose owner rights a program running without elevation could use. If that cannot be set and confirmed,
# stop before anything is created.
$ownerProblem = 'the default owner was not set'
try { $ownerProblem = Set-VoidDefaultOwnerAdministrators } catch { $ownerProblem = "the default owner could not be set ($($_.Exception.Message))" }
if ($ownerProblem) { Write-Host "Stopped before any check: $ownerProblem. Nothing was changed or deleted."; exit 1 }
$made = New-VoidTempFolder
if (-not $made.Ok) { Write-Host "Stopped before any check: $($made.Problem). Nothing was changed or deleted."; exit 1 }
$tmp = $made.Path
$env:ProgramData = $tmp
try {
    . (Join-Path $Repo 'packs-src\app\LioEngine.ps1')
    $ErrorActionPreference = 'Stop'
} catch {
    Write-Host "Could not load the engine: $($_.Exception.Message)"
    $v = Test-VoidTempFolder $tmp -RequireEmpty -RequireProtected
    if ($v.Ok) { [void](Remove-VoidTree $v.Full) } else { Write-Host "The temporary folder $tmp was left in place: $($v.Problem)" }
    exit 1
}
$os = Get-CimInstance Win32_OperatingSystem; $cs = Get-CimInstance Win32_ComputerSystem
Write-Host "$($os.Caption) build $($os.BuildNumber); PowerShell $($PSVersionTable.PSVersion); 64-bit process $([Environment]::Is64BitProcess); domain joined $($cs.PartOfDomain)"
$files = Invoke-VoidCompat -Repo $Repo -Tmp $tmp -OutDir $OutDir -NoTempUser:$NoTempUser -ThrowawayMachine:$ThrowawayMachine -Identity $me -EnvUserName $env:USERNAME -Ask {
    param($want) Read-Host "Section B creates and removes a temporary DISABLED local account. Type $want to allow it, or press Enter to skip that part"
}
if (@($script:VoidCompatResults | Where-Object { $_.Ok -eq $false }).Count -or -not @($files).Count) { exit 1 }
exit 0
