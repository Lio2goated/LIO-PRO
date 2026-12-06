<#
  Windows compatibility checks for the 2026-12-06 safety remediation. Run on REAL Windows 10 or 11 in
  Windows PowerShell 5.1 (powershell.exe), as administrator, inside Windows Sandbox or a throwaway virtual machine.
  NOT for an everyday PC.

  Sections (details in VoidCompat.Helpers.ps1):
    A. Get-LioMachineSid compared with two independent Windows sources.
    B. The exact Get-LocalUser -SID errors in Windows PowerShell 5.1 and how the engine classifies them. In Sandbox (or
       after typing SANDBOX) a temporary DISABLED local account is created, checked, removed by its SID, and checked again.
    C. How Windows PowerShell 5.1 reads and writes Owners lists, including the Add-Member update the engine uses on a
       record read from disk.
    D. Real Save-LioBackup round trips in the temporary folder: a new record, the Add-Member path with two owners and
       with one owner, a save whose read-back check fails, and a save Windows refuses (file held open). After each failed
       save the shared backup and its .bak must be unchanged.
    E. The version 1 Undo script validates every genuine fixture (-Mode Validate only: nothing restored or changed).

  Possible system changes, and nothing else:
    - a temporary folder under %TEMP% (the engine's only backup folder for this run), removed at the end;
    - the temporary local account (B6-B9 only), created disabled and removed by its SID - an existing account with the
      same name, or one this run did not create, is never touched;
    - two report files (current folder, or %TEMP% if that fails).
  Never touched: C:\ProgramData\LioTweaks, anyone's %LOCALAPPDATA%\LioTweaks, the registry, power plans, DNS, adapters.
  Locks use test-only names, so a real Void Gaming Tweaks window is never blocked.
  If Windows shows a security warning, stop and record it. Do not bypass it.

    powershell -ExecutionPolicy Bypass -File Test-VoidWindowsCompat.ps1 -Repo C:\VoidSrc [-NoTempUser]
#>
param([Parameter(Mandatory = $true)][string]$Repo, [switch]$NoTempUser, [string]$OutDir = (Get-Location).Path)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5) { Write-Host 'Run this in Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.'; exit 1 }
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host 'Run as administrator.'; exit 1 }

# The engine is loaded only after $env:ProgramData points at a fresh temporary folder
$tmp = Join-Path $env:TEMP ("void-compat-" + [guid]::NewGuid()); New-Item -ItemType Directory $tmp | Out-Null
$env:ProgramData = $tmp
try {
    . (Join-Path $Repo 'packs-src\app\LioEngine.ps1')
    . (Join-Path $PSScriptRoot 'VoidCompat.Helpers.ps1')
    $ErrorActionPreference = 'Stop'
} catch {
    Write-Host "Could not load the engine: $($_.Exception.Message)"
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}
$os = Get-CimInstance Win32_OperatingSystem; $cs = Get-CimInstance Win32_ComputerSystem
Write-Host "$($os.Caption) build $($os.BuildNumber); PowerShell $($PSVersionTable.PSVersion); 64-bit process $([Environment]::Is64BitProcess); domain joined $($cs.PartOfDomain)"
$files = Invoke-VoidCompat -Repo $Repo -Tmp $tmp -OutDir $OutDir -NoTempUser:$NoTempUser -Identity $me -EnvUserName $env:USERNAME -Ask {
    Read-Host 'This does not look like Windows Sandbox (by the account Windows runs this as). Section B creates and removes a temporary DISABLED local account. Type SANDBOX to allow it, or press Enter to skip that part'
}
if (@($script:VoidCompatResults | Where-Object { $_.Ok -eq $false }).Count -or -not @($files).Count) { exit 1 }
exit 0
