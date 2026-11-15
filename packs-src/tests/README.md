# Lio Tweaks optimizer tests

## 1. Simulated test (any computer with PowerShell 7)
    pwsh -File packs-src/tests/test-engine.ps1
Fake Windows (registry, powercfg, displays, adapters, Fortnite). 59 checks.

## 2. Real Windows test (GitHub Actions, Windows Server 2022 + 2025, PowerShell 5.1)
Push to the `windows-test` branch (its netlify.toml has `ignore = "exit 0"`, so Netlify never
builds it). The workflow builds the real zips, extracts the Ultimate Bundle, runs
`test-windows.ps1`, then opens the app through `Lio Tweaks Optimizer.bat -SelfTest`, which
clicks Optimize, PC Check, Optimize again and Undo All. Results are committed to `results/`.

Last run (2026-11-15): Server 2022 69/69 passed, Server 2025 73/73 passed, app self-test 0 errors.
See `results/`.

What it covers: every tweak applied and confirmed with separate Windows APIs; second run
applies nothing twice; Undo All in a new process restores every setting exactly; a second
Windows account (standard user, admin approved) gets the changes while the admin's own
settings stay untouched; standard user without admin gets a clear refusal (exit 2); Fortnite
installed (UTF-16 settings file) and not installed; blocked settings reported as Failed.

What it CANNOT cover (needs real PCs): real GPUs/monitors above 60Hz, laptops on battery,
Windows 10/11 Home/Pro client editions (restore points), Wi-Fi adapters, a real Fortnite
install, and whether games actually run better.
