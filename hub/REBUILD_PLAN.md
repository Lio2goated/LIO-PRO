# Lio Hub Rebuild

## Product decisions

- Rebuild the Windows desktop application as a fresh, offline-first product.
- Keep the black and purple Lio visual identity.
- No accounts, login, subscriptions, Supabase, telemetry, or required cloud connection.
- Core system information, game detection, direct optimizations, backups, restore, macros, and monitoring work locally.
- Void AI has two roles: an in-app PC/gaming assistant and a separate coding workspace for the Lio Hub project.
- Build the complete product before asking the owner to download and test an installer.

## Product architecture

- Desktop shell: Tauri 2.
- Frontend: local HTML, CSS, and JavaScript assets.
- Native system layer: Rust.
- Windows integration: narrowly scoped native commands and PowerShell only where needed, with strict validation and explicit elevation for privileged changes.
- Local storage: versioned JSON or SQLite data under the user's application data directory. No account or cloud database.
- Packaging: signed/release-ready Windows NSIS installer when signing is available.

## Main navigation

1. Dashboard
2. Game Library
3. Game Optimizer
4. FPS Optimizer
5. Network & Ping
6. Macro Studio
7. Streaming Center
8. Live Monitor
9. Reports
10. Void AI
11. Settings

## Core capabilities

### Dashboard and hardware detection
- Detect Windows version, CPU, GPU, memory, disks, display refresh rate, power mode, and available storage.
- Show a clear system readiness summary and current monitoring status.
- Explain when hardware or a driver is the limiting factor instead of promising impossible gains.

### Game Library and game-specific optimization
- Discover installed games from supported launchers and common install locations.
- Show detected games and their actual install locations.
- Run game-specific scans and apply supported Windows optimizations directly, with a separate backup and restore record for each setting.
- Do not build preset optimization profiles or bundles. No game memory editing, anti-cheat interaction, aim automation, or unfair gameplay macros.

### FPS Optimizer
- Provide individually explained, hardware-aware recommendations.
- Separate safe reversible changes from advanced changes that require explicit confirmation.
- Record before/after values, verify each change, and provide one-click restore.
- Never advertise a guaranteed FPS multiplier. Report measured changes only when a valid before/after test exists.

### Network & Ping
- Measure latency, jitter, packet loss, DNS resolution, and route quality to selected endpoints.
- Offer safe DNS and Windows network recommendations with backups and rollback.
- Explain that internet routing, Wi-Fi, ISP congestion, and game servers limit ping; the app cannot guarantee a ping reduction.
- Do not silently reset adapters, alter firewall rules, or disable security features.

### Macro Studio
- Create, edit, import/export, and run user-defined desktop productivity macros.
- Include hotkeys, text snippets, window actions, delays, and explicit stop/pause controls.
- Keep macros outside protected game processes and do not provide recoil scripts, rapid-fire, aim assistance, anti-cheat bypasses, or gameplay automation that confers unfair advantage.

### Streaming Center and Live Monitor
- Detect OBS where possible and show streaming setup guidance.
- Monitor CPU, GPU, RAM, disk activity, temperatures when supported, network latency, and available FPS sources.
- Clearly label unavailable or estimated metrics; never invent readings.

### Reports and safety
- Keep local optimization history and diagnostic reports.
- Every system change follows scan -> backup -> apply -> verify -> rollback-on-failure.
- Show exact settings and values changed.
- Provide restore points for each operation and a restore-all option.
- Never disable antivirus, Windows Defender, updates, firewall, or core security protections as an FPS tweak.

## Void AI

### In-app assistant
- Explain PC readings, game-specific scans, optimization options, and network tests.
- Use the local hardware and app state only with user consent.
- Offer local-model support through a compatible local runtime where available.
- Optionally support user-configured hosted model providers. Hosted use is optional and may have provider limits or costs.
- No hidden data upload. Show what context is being sent before a hosted request.

### Coding assistant
- Work only in an explicitly selected project workspace.
- Read project files, propose edits, show diffs, run allowlisted tests/build commands, and explain results.
- Require confirmation before writing files or running commands that modify the environment.
- Never run arbitrary elevated commands, access credentials, or silently transmit source code.
- Make model/provider choice configurable; do not promise unlimited hosted inference.

## Engineering quality gates

- Unit tests for optimization planning, validation, backup, restore, and macro parsing.
- Integration tests for native command boundaries and failure handling.
- UI tests for every navigation section and key workflow.
- Hardware-dependent features must degrade gracefully on unsupported systems.
- Build and test the complete Windows installer before presenting it for owner testing.

## Initial implementation order

1. Create a clean application foundation and remove account/cloud dependencies from the rebuilt app.
2. Implement shared Windows detection, local storage, permissions, backup journal, and restore engine.
3. Build the full navigation and dashboard.
4. Implement game detection and direct game-specific optimizations without preset profiles.
5. Implement FPS and network diagnostics with reversible recommendations.
6. Implement desktop Macro Studio with safeguards.
7. Implement streaming and live monitoring.
8. Implement Void AI assistant and bounded coding workspace.
9. Complete tests, security review, packaging, and installer verification.

## Product promise

Lio Hub provides transparent, reversible Windows and gaming configuration with real diagnostics. It does not promise triple FPS or guaranteed lower ping. Performance claims must be supported by measurements on the user's system.
