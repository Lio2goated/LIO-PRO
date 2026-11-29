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
- Local storage: browser local storage for app history/macros and bounded local files for Windows restore data. No account or cloud database.
- Packaging: Windows NSIS installer. Code signing is not configured yet; Windows may show an unknown-publisher warning.

## Main navigation

1. Dashboard
2. Game Library
3. Fortnite Tweaks
4. Game Optimizer
5. Downloads Center
6. FPS Optimizer
7. Network & Ping
8. Macro Studio
9. Streaming Center
10. Live Monitor
11. Reports
12. Void AI
13. Settings

## Core capabilities

### Dashboard and hardware detection
- Current: read-only operating system/version, CPU model and physical/logical core counts, GPU adapter names, memory, storage and uptime summary.
- Deferred: display refresh rate, live GPU utilization/temperature and in-game FPS sources.
- Show only readings actually available from Windows; explain when hardware or a driver may be the limiting factor instead of promising impossible gains.

### Game Library and game-specific optimization
- Current: detect games from Epic and Steam manifests plus common EA, Ubisoft, Xbox and Riot install locations.
- Custom libraries and protected WindowsApps installs may not appear.
- Current Game Optimizer controls Windows Game Mode and Game DVR capture settings with backup, verification and restore. A one-click recommended setup applies both settings sequentially and reports partial failure honestly.
- Current FPS Optimizer includes a one-click Windows gaming setup: back up and enable Game Mode, back up and disable Game DVR background capture, and switch to an already-installed High performance or Ultimate Performance power plan when one is available. Each native setting change is verified; the UI reports partial completion if a later step fails. This is a Windows configuration helper, not a guaranteed FPS multiplier or hardware upgrade.
- Current: for games with a verified executable path, set the Windows per-app high-performance GPU preference with an exact local backup, verification and restore. Users can select an executable from inside a detected game's install folder; selections are stored locally. Broader per-game setting detection remains deferred. Do not build preset optimization profiles or bundles. No game memory editing, anti-cheat interaction, aim automation, or unfair gameplay macros.

### Controller and keyboard/mouse setup
- Current: editable controller and keyboard/mouse layout planners with local-only saved notes, reset-to-default controls and bounded field lengths. These are reference layouts, not OS-level remapping or injected game inputs.
- Current: a dedicated setup screen for PlayStation and Xbox controllers plus keyboard and mouse.
- Current: read-only controller discovery through the browser Gamepad API when exposed by the Windows desktop runtime; reports controller name, mapping type, button count and axis count.
- Current: on-demand controller button and stick diagnostics; reports pressed button indices and non-centered axes without sending or recording game inputs.
- Current: interactive keyboard and mouse presence checks that display only the last input category/key name and do not store typed text.
- Current: Fortnite setup guidance for controller layouts, dead zones, keyboard binds, Windows pointer acceleration, supported polling-rate configuration and monitor refresh rate.
- Deferred: native HID/GameInput enumeration, editable OS-wide remapping, per-device configuration persistence and hardware-backed latency measurement. Do not synthesize competitive game inputs, automate building/editing, or interact with game/anti-cheat processes.

### FPS Optimizer
- Current: list available Windows power plans and switch/restore the active plan with a local backup and verification.
- Broader hardware-aware recommendations and automated before/after benchmarking remain deferred.
- Explain power, heat and battery tradeoffs. Never advertise a guaranteed FPS multiplier.

### Network & Ping
- Current: five ICMP requests, average latency, jitter, packet loss, Windows DNS lookup timing/address results, and bounded Windows route trace. Ping results include cautious troubleshooting suggestions based on measured loss, jitter and response time.
- DNS changes and other network configuration controls remain deferred; current diagnostics do not change network settings.
- Explain that internet routing, Wi-Fi, ISP congestion and game servers limit ping; the app cannot guarantee a ping reduction.

### Macro Studio
- Current: create, edit, import/export and manually run workflows for copying text, launching approved Windows apps, opening user-supplied HTTPS links and waiting.
- Hotkeys, window manipulation, pause/stop controls and arbitrary automation are not implemented.
- Keep macros for desktop productivity only; no recoil scripts, rapid-fire, aim assistance, anti-cheat bypasses or gameplay automation.

### Streaming Center and Live Monitor
- Current Streaming Center: read-only OBS process detection and Windows audio endpoint names.
- Current Live Monitor: two-second refresh for CPU, memory, storage availability, adapter names and top processes.
- Stream readiness tests, microphone loopback, GPU utilization/temperature, disk activity, in-game FPS and integrated network telemetry are deferred. Never invent readings.

### Reports and safety
- Keep local optimization history and diagnostic reports.
- Every system change follows scan -> backup -> apply -> verify -> rollback-on-failure.
- Show exact settings and values changed.
- Provide a local restore record for each supported Windows operation. A restore-all control is not currently implemented.
- Never disable antivirus, Windows Defender, updates, firewall, or core security protections as an FPS tweak.

## Void AI

### In-app assistant
- Explain PC readings, game-specific scans, optimization options, and network tests.
- Use the local hardware and app state only with user consent.
- Current: optional Ollama integration on 127.0.0.1 using only models already installed on the PC.
- No hosted model providers, cloud inference, automatic file uploads or remote context transfer. Ollama and a local model must be installed separately.

### Coding assistant
- Current: explain, draft and review code in the chat response only.
- The app does not browse project workspaces, edit files, execute code or run build commands.
- Never execute generated commands or access credentials. Model/provider choice is limited to installed local Ollama models.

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
