# Lio Tweaks optimizer tests

## 1. Simulated test (any computer with PowerShell 7)
    pwsh -File packs-src/tests/test-engine.ps1
Fake Windows (registry, powercfg, displays, adapters, Fortnite). 59 checks.

## 2. Real Windows test (GitHub Actions, Windows Server 2022 + 2025, PowerShell 5.1)
Push to the `windows-test` branch (its netlify.toml has `ignore = "exit 0"`, so Netlify never
builds it). The workflow builds the real zips, extracts the Ultimate Bundle, runs
`test-windows.ps1`, then opens the app through `Lio Tweaks Optimizer.bat -SelfTest`, which
clicks Optimize, PC Check, Optimize again and Undo All. Results are committed to `results/`.

Last run (2026-11-16, build 1248041) on Windows Server 2022 and 2025 test machines - see `results/`:
- Optimizer engine test: Server 2022 76/76 passed, Server 2025 82/82 passed (some checks only apply to the Windows 11 core).
- All four packs through the real launcher: exit code 0 (Ultimate, FPS Boost, Input Delay, Network & Ping).
- Lio Control Center self-test: 107 of 108 passed per machine. 1 FAILED: "open-app" in tray mode, in a test setup where
  a second standard account runs inside the admin's desktop session (Notepad did not appear within 2 s). Must be checked
  on a real PC (checklist C6 + C9).
- Fingerprints: every file in every pack matches SAFETY AND TRANSPARENCY.txt; Control Center only in Ultimate; engine identical.
- PSScriptAnalyzer 1.25.0: 0 findings, 0 security findings. Microsoft Defender (home-PC settings on Server 2025): 0 detections,
  all four zips clean.
- Simulated test (`test-engine.ps1`): 65/65.

NOT yet done: real gaming PC testing (real GPU, speakers, laptop brightness, real Fortnite, restart with Start with Windows,
background CPU). See the "Real Gaming PC Test Checklist" document.

What it covers: every tweak applied and confirmed with separate Windows APIs; second run
applies nothing twice; Undo All in a new process restores every setting exactly; a second
Windows account (standard user, admin approved) gets the changes while the admin's own
settings stay untouched; standard user without admin gets a clear refusal (exit 2); Fortnite
installed (UTF-16 settings file) and not installed; blocked settings reported as Failed; cleanup removes only
Lio Tweaks' own files (decoy user files, a Temp file and a disguised link survive); standard users cannot write the
backup folder; tampered backups are refused by Undo; every Fortnite process name pauses all 10 shortcuts and they return.

What it CANNOT cover (needs real PCs): real GPUs/monitors above 60Hz, laptops on battery,
Windows 10/11 Home/Pro client editions (restore points), Wi-Fi adapters, a real Fortnite
install, and whether games actually run better.
