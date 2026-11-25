# Lio Tweaks optimizer tests

## 1. Simulated test (any computer with PowerShell 7)
    pwsh -File packs-src/tests/test-engine.ps1
Fake Windows (registry, powercfg, displays, adapters, Fortnite). 75 checks.
    pwsh -File packs-src/tests/test-center.ps1
Optimization Center (PC Health, network info and test, presets, explanations, read-only proof). 108 checks.
See also `optimize/README.md` for the website tests.

## 2. Real Windows test (GitHub Actions, Windows Server 2022 + 2025, PowerShell 5.1)
Push to the `windows-test` branch (its netlify.toml has `ignore = "exit 0"`, so Netlify never
builds it). The workflow builds the real zips, extracts the Ultimate Bundle, runs
`test-windows.ps1`, then opens the app through `Lio Tweaks Optimizer.bat -SelfTest`, which
clicks Optimize, PC Check, Optimize again and Undo All. Results are committed to `results/`.

Last run (2026-11-16, FPS diagnosis build, code at 63cfc18) on Windows Server 2022 and 2025 test machines - see `results/`:
- Optimizer engine test: Server 2022 89/89 passed, Server 2025 93/93 passed (incl. PC Check changes nothing, frame cap never lowered, support report has no names).
- All four packs through the real launcher: exit code 0.
- Lio Control Center self-test (normal + tray mode): 111/111 passed on each machine. The earlier tray-mode
  Notepad failure is fixed (tray mode opens apps directly as the signed-in user).
- Limit: apps opened from the admin optimizer window came out with High rights on these machines because their
  Windows shell itself runs with admin rights. On a normal PC this must be checked (checklist C6, C16).
- Fingerprints: every file in every pack matches SAFETY AND TRANSPARENCY.txt; Control Center only in Ultimate.
- PSScriptAnalyzer 1.25.0: 0 findings. Microsoft Defender: 0 detections, all four zips clean.

NOT yet done: any test on a real gaming PC. See the "Real Gaming PC Test Checklist" document.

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
