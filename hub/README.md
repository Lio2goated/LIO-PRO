# Lio Hub

Lio Hub is an offline-first Windows desktop utility built with Tauri 2, Rust, HTML, CSS and JavaScript.

It is being rebuilt as a standalone PC and gaming tool. The rebuilt app does not require a Lio Tweaks website account, subscription, Supabase project, cloud database or telemetry. PC scans, Windows optimizations, Macro Studio and local reports work without an internet connection. Network ping and DNS tests require a working connection; user-supplied HTTPS macro links open online only when the user runs them.

## Current modules

| Module | Current implementation |
|---|---|
| Dashboard | Read-only operating system/version, CPU model and physical/logical core counts, GPU adapter, memory, storage and uptime summary |
| Game Library | Detection from Epic and Steam manifests plus common EA app, Ubisoft Connect, Xbox and Riot install folders; reversible per-game Windows high-performance GPU preference for verified or manually selected executables within detected game folders |
| Game Optimizer | Reversible Windows Game Mode and Game DVR background-capture settings, with local backups and verification |
| FPS Optimizer | Scans CPU/RAM/drive usage and top processes for cautious recommendations; lists Windows power plans and switches/restores the active plan with a local backup |
| Downloads Center | Opens allowlisted official NVIDIA, AMD, Intel, Microsoft, HP, Dell, Lenovo, ASUS, Acer, MSI, OBS and Ollama download/support pages; detects the PC manufacturer/model and links to a matching OEM support page when recognized; never silently installs software |
| Network & Ping | Five ICMP requests plus Windows DNS resolution timing, returned addresses, bounded route trace (up to 12 hops), and physical adapter inventory with installed driver version/date and link speed |
| Macro Studio | Local workflows for copying text, launching approved Windows apps, opening user-supplied HTTPS links and waiting |
| Streaming Center | OBS process detection, explicit launch from standard install locations, read-only Windows audio endpoint listing and available recording storage |
| Live Monitor | Two-second refresh for CPU, RAM usage percentage, storage free/used percentages, adapter names and top processes, with a safe Task Manager shortcut |
| Reports | Saves up to 30 local diagnostic snapshots with OS, CPU core, storage and top-process details, plus up to 100 successful Windows setting changes |
| Void AI | Optional local Ollama integration for PC/network/streaming guidance and coding mode; includes available read-only PC, game library, ping, DNS, route, optimization and OBS snapshots plus quick PC/ping/Fortnite prompts and an official Ollama setup link; connects only to 127.0.0.1 and uses models already installed locally |
| Settings | Local macro and report data management; Windows restore backups are preserved |

## Important limitations

- Game detection covers common launcher locations. Custom libraries and protected WindowsApps installs may not appear. Per-game GPU preference controls appear after an executable is verified or selected from inside the detected game folder. Selected paths are stored locally. The setting is backed up and can be restored; Windows or the GPU driver may require restarting the game, and performance gains are not guaranteed.
- Game Mode and background capture changes affect Windows user settings. Each change requires confirmation, backs up the original values, verifies the result and provides a restore action.
- Power plans can affect power use, heat and battery life. Switching plans does not guarantee higher FPS.
- Downloads Center opens official vendor pages only. It does not promise that installing a driver will improve performance; the correct package depends on the exact device and Windows version. Never use a third-party driver pack.
- Network tests measure the selected host, DNS resolution, latency, jitter and packet loss. Route tracing uses Windows tracert with a 12-hop and per-hop timeout limit. They do not change ISP routing or guarantee lower game ping.
- Live Monitor does not yet report in-game FPS, GPU utilization or temperatures.
- OBS detection checks whether the OBS process is running. The user can explicitly launch OBS from a standard install location. Lio Hub does not read stream keys, scenes or recordings.
- Macro Studio is for desktop productivity. It does not automate competitive gameplay, interact with anti-cheat software or bypass protections.
- No FPS multipliers, ping reductions or other performance gains are guaranteed.

## Safety and privacy

- Core app features are local-first and do not require an account or internet access.
- There is no analytics or telemetry collection in the rebuilt app.
- Void AI sends prompts only to a local Ollama service on 127.0.0.1. It does not call hosted AI providers or automatically upload files. Ollama and a local model must be installed separately. Local models can use substantial RAM and CPU; start with a smaller model suited to the PC.
- System changes are explicit, backed up where applicable, verified and reversible.
- The app does not disable Windows Defender, Windows Firewall or Windows Update.
- Macro definitions and diagnostic reports are stored locally on this PC.
- User-supplied macro links must use HTTPS and only open when the user runs that macro.

## Development

Requirements: Node.js, Rust stable, the Tauri 2 Windows prerequisites and WebView2.

From the `hub/` directory:

```powershell
npm ci
npm test
npm run dev
```

Build the Windows installer:

```powershell
npm run build
```

The installer is not considered ready for user testing until the Windows CI checks pass and the release build has been produced and reviewed.

## Repository workflow

The rebuild is developed on the `lio-hub-rebuild` branch. The live `main` branch and existing website are kept separate and untouched.
