"""
LIO TWEAKS - build the downloadable packs.

Run this after editing anything in packs-src/:
    python tools/build_packs.py

It zips each pack and stores the zips inside netlify/lib/downloads-data.mjs.
The zips live inside the server code (not in the public website), so only
people who bought a pack (or Pro members) can download them.
"""
import base64, io, json, os, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "packs-src")
PRODUCTS = json.load(open(os.path.join(ROOT, "public", "products.json"), encoding="utf-8"))


def src(*parts):
    return open(os.path.join(SRC, *parts), encoding="utf-8").read().replace("\r\n", "\n").replace("\n", "\r\n")


ENGINE = src("app", "LioEngine.ps1")
APP = src("app", "LioApp.ps1")
CC = src("app", "LioControlCenter.ps1")   # Lio Control Center: Ultimate Bundle only
OLD = src("scripts", "LioTweaks-v1.ps1")
BOM = "\ufeff"  # so Windows PowerShell 5.1 reads the files correctly

NAMES = {"fps": "FPS Boost Pack", "input": "Input Delay Pack", "network": "Network & Ping Pack", "all": "Ultimate Bundle"}
PACKS = {"fps": ["fps"], "input": ["input"], "network": ["network"], "all": ["fps", "input", "network"]}

LAUNCHER = "\r\n".join([
    "@echo off",
    "title Lio Tweaks Optimizer",
    "cd /d \"%~dp0\"",
    "if not exist \"%~dp0app\\LioApp.ps1\" (",
    "  echo.",
    "  echo Please EXTRACT the zip first: right-click the zip ^> Extract All,",
    "  echo then open the extracted folder and double-click this file again.",
    "  echo.",
    "  pause",
    "  exit /b 1",
    ")",
    "rem Admin check: fltmc only works as administrator (works even when 'net session' is broken)",
    "fltmc >nul 2>&1",
    "if %errorlevel% neq 0 (",
    "  echo Asking Windows for permission to optimize your PC... click Yes.",
    "  powershell -NoProfile -Command \"try { Start-Process -FilePath '%~f0' -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }\"",
    "  if errorlevel 1 (",
    "    echo.",
    "    echo Lio Tweaks needs administrator permission to change Windows settings.",
    "    echo Run this file again and click Yes. On a family or school PC, ask the",
    "    echo person with the administrator password to type it in - Lio Tweaks",
    "    echo will still optimize YOUR account.",
    "    echo.",
    "    pause",
    "  )",
    "  exit /b",
    ")",
    "echo Opening Lio Tweaks Optimizer...",
    "echo Leave this window open. It closes by itself when you close Lio Tweaks.",
    "powershell -NoProfile -STA -ExecutionPolicy Bypass -File \"%~dp0app\\LioApp.ps1\" %*",
    "if %errorlevel% neq 0 (",
    "  echo.",
    "  echo Lio Tweaks could not start ^(error %errorlevel%^). If your antivirus blocked it,",
    "  echo allow it and try again, or send a screenshot of this window to Lio Tweaks support.",
    "  echo.",
    "  pause",
    ")",
    "exit /b",
    "",
])

OLD_UNDO = "\r\n".join([
    "@echo off",
    "title Lio Tweaks - undo the OLD version (v1)",
    "cd /d \"%~dp0\"",
    "fltmc >nul 2>&1",
    "if %errorlevel% neq 0 (",
    "  powershell -NoProfile -Command \"Start-Process -FilePath '%~f0' -Verb RunAs\"",
    "  exit /b",
    ")",
    "echo Only needed if you ran the OLD Lio Tweaks 1-Apply file before. Undoing it now...",
    "for %%P in (fps input network) do powershell -NoProfile -ExecutionPolicy Bypass -File \"%~dp0LioTweaks-v1.ps1\" -Pack %%P -Mode Undo",
    "echo.",
    "echo Done. Now open 'Lio Tweaks Optimizer.bat' in the main folder.",
    "pause",
    "",
])

FEATURE_TEXT = {
    "fps": [
        "- Sets your monitor to its highest refresh rate (many 144Hz screens are stuck at 60Hz)",
        "- High-performance power mode (laptops: Windows 'Best performance' power mode)",
        "- Fortnite: uses your strongest graphics card",
        "- Fortnite: V-Sync off, motion blur off, a frame cap below your monitor's rate is raised",
        "  to it (an unlimited or higher cap is never lowered),",
        "  optional graphics preset (Smooth / Max FPS / Keep my graphics)",
        "- Windows 'Optimizations for windowed games' (borderless/windowed latency)",
        "- Background game recording (Game DVR) off, Game Mode on",
        "- Hardware-accelerated GPU scheduling (supported graphics cards)",
        "- Fewer Windows animations, faster menus, no tips/suggestion pop-ups",
        "- Lio Tweaks cleanup: removes ONLY Lio Tweaks' own old files (logs older than 30 days,",
        "  test leftovers, Fortnite backup copies no longer needed). It never deletes Windows",
        "  temporary files or any of your files. For Windows temp files use Settings > System >",
        "  Storage > Temporary files (Windows' own tool).",
    ],
    "input": [
        "- Sets your monitor to its highest refresh rate (smoother, more responsive)",
        "- USB devices stay awake (no sleep delay for mouse, keyboard, controller)",
        "- Mouse acceleration off (desktop), fastest keyboard repeat",
        "- Sticky Keys / Filter Keys / Toggle Keys pop-ups off",
        "- Windows 'Optimizations for windowed games', Game DVR off, Game Mode on",
    ],
    "network": [
        "- Network adapter power saving off (prevents lag spikes from the adapter sleeping)",
        "- Windows Update background uploading to other PCs off",
        "- Multimedia network throttling off, DNS cache flush",
        "- Optional Cloudflare DNS (off unless you tick it)",
        "- Connection test: ping, jitter and packet loss",
    ],
}


def readme(pack):
    lines = [
        "=====================================================================",
        f"  LIO TWEAKS - {NAMES[pack].upper()}",
        "  Optimize Your PC. Elevate Your Game.",
        "  Created by slpet lio - https://liostweaks.netlify.app",
        "=====================================================================",
        "",
        "HOW TO USE (3 steps)",
        "  1. Right-click the zip file > Extract All > Extract.",
        "  2. Open the extracted folder and double-click  Lio Tweaks Optimizer.bat",
        "     and click Yes when Windows asks for permission.",
        f"  3. Click the big {'ULTIMATE OPTIMIZATION' if pack == 'all' else 'OPTIMIZE MY PC'} button. Restart when it asks.",
        "",
        "IF WINDOWS OR YOUR ANTIVIRUS SHOWS A SECURITY WARNING - STOP",
        "  Do not click past it, and do not turn off your antivirus. Instead:",
        "  1. Make sure you downloaded this zip from your Lio Tweaks Dashboard at",
        "     https://liostweaks.netlify.app (never from a link someone sent you).",
        "  2. Check the file fingerprints: open PowerShell in this folder and run",
        "        Get-FileHash .\\app\\*.ps1, '.\\Lio Tweaks Optimizer.bat'",
        "     Every value must match the list in 'SAFETY AND TRANSPARENCY.txt'. If any value is",
        "     different, delete the folder - it is not the real Lio Tweaks.",
        "  3. Send the exact warning text (a screenshot is best) to Lio Tweaks support:",
        "     Discord https://discord.gg/meK8HTgKV",
        "  Only continue once support has confirmed the warning is a false alarm.",
        "",
        "WHAT YOU WILL SEE",
        "  The app checks your PC first and shows every optimization with its status:",
        "    Not optimized    - Lio Tweaks will fix this",
        "    Already optimal  - your PC already has the best setting",
        "    Not available    - doesn't apply to your PC (for example no Fortnite installed)",
        "  After you click the button each line shows Applied, Failed (with the reason)",
        "  or Skipped. Every change is read back from Windows to confirm it worked.",
        "",
        "UNDO",
        "  Open the app and click Undo All. Every original setting is restored.",
        "",
        "WHAT IT CHANGES",
    ]
    for p in PACKS[pack]:
        lines.append(f"  {NAMES[p]}:")
        lines += ["  " + t for t in FEATURE_TEXT[p]]
        lines.append("")
    if pack == "all":
        lines += [
            "LIO CONTROL CENTER (Ultimate Bundle)",
            "  A second tab you can keep open while you use your PC:",
            "  - Desktop Macros: keyboard shortcuts that open apps and Windows settings or change",
            "    volume and brightness. You choose which are on. They never press keys or click inside",
            "    other programs or games.",
            "  - PC Controls: volume, brightness (laptop screens), quick-open apps and Windows settings.",
            "  - Performance: live CPU, memory and graphics use, free storage, PC information.",
            "  - Fortnite Mode (always on): while Fortnite runs, every Lio Tweaks shortcut is switched",
            "    off. Lio Tweaks only checks the names of running programs - it never touches Fortnite,",
            "    its memory or anti-cheat, and never automates gameplay.",
            "  - Settings: Start with Windows, minimize to tray, keep running in the background,",
            "    restore defaults. All off/optional - nothing runs in the background unless you turn it on.",
            "",
        ]
    lines += [
        "OPTIMIZATION CENTER TABS (every pack)",
        "  FPS Boost - IMPROVE MY FPS scans hardware, Windows version, CPU/GPU/RAM use, storage and",
        "    background apps and lists possible bottlenecks. Presets: Balanced Gaming, Performance",
        "    Mode, Competitive Gaming (only the parts in your pack). Click any change to read what it",
        "    does, its risk and how to undo it, then say Yes or No. Each change has its own Undo.",
        "    No specific FPS gain is promised - it depends on your PC and game.",
        "  Network Boost - FIX MY NETWORK measures ping, jitter and packet loss to the internet and to",
        "    your router, shows Wi-Fi or Ethernet and signal, and explains fixes. Help: Connection Test,",
        "    High Ping, Packet Loss, Wi-Fi, Ethernet. Network changes need the Network & Ping Pack or",
        "    Ultimate. The firewall, antivirus and security protections are never turned off.",
        "  PC Health Check - SCAN MY PC shows CPU, graphics, memory and storage use, temperatures",
        "    when this PC shares them, startup apps and background processes. Readings Windows",
        "    doesn't provide say 'Not available'. It only reads; it never closes apps or turns off",
        "    startup apps (buttons open Task Manager so you can do that yourself).",
        "",
        "EXTRA TOOLS IN THE APP",
        "  PC Check (read-only, changes nothing) - starts with 'What limits Fortnite FPS on this PC':",
        "  frame cap, V-Sync, heavy graphics, which graphics chip Fortnite uses, battery and power",
        "  mode, laptop performance mode, screen refresh rate - and, with Fortnite open, whether the",
        "  graphics card or something else is the limit. Then: old graphics driver, low RAM, low disk",
        "  space, Wi-Fi instead of cable, heavy background apps.",
        "",
        "SAFETY",
        "  - Uses only built-in Windows settings. No downloads, drivers or installers.",
        "  - Never turns off antivirus, Windows Defender, firewall, Windows Update or",
        "    other essential Windows services.",
        "  - Never edits game program files or anti-cheat. Fortnite changes are made in",
        "    Fortnite's own settings file (the same settings as its in-game menu), only",
        "    while Fortnite is closed, with a backup copy kept.",
        "  - Creates a Windows restore point first (when System Protection is on).",
        "  - Backups, logs and restart status are saved in  C:\\ProgramData\\LioTweaks",
        "  - Personal settings go to YOUR Windows account even if someone else typed",
        "    the administrator password.",
        "",
        "USED THE OLD VERSION (1-Apply...bat)?",
        "  Optional: run 'Extras\\Undo old version (v1).bat' once first, then use the app.",
        "",
        "WHAT TO EXPECT (honestly)",
        "  Most of these settings make Windows smoother and stop background interruptions; they",
        "  do not raise FPS on their own. FPS can only change where something was holding the game",
        "  back: Fortnite's graphics settings (the Smooth / Max FPS presets), the game running on the",
        "  weaker graphics chip, a power-saving mode, or a frame cap / V-Sync. If FPS stays exactly",
        "  the same, click PC Check: its 'What limits Fortnite FPS' list shows what is capping it on",
        "  your PC (for example a frame cap, battery power, or the laptop maker's performance mode).",
        "  No tweak can promise a specific FPS number or lower ping.",
        "",
        "NEED HELP? / SENDING LOGS",
        "  Click 'Save report' in the app: it puts ONE file on your Desktop called",
        "  'Lio Tweaks report <date>.txt' with PC Check and the recent logs. Your Windows account",
        "  name, account ID and PC name are removed from it. Send that file to support.",
        "  Log files themselves are in C:\\ProgramData\\LioTweaks\\logs (click 'Open Log');",
        "  when Lio Tweaks runs from the tray without admin rights: %LOCALAPPDATA%\\LioTweaks\\logs.",
        "  Discord: https://discord.gg/meK8HTgKV",
        "  Website: https://liostweaks.netlify.app",
        "",
        "  Personal license - please don't share or resell this pack.",
        "",
    ]
    return "\r\n".join(lines)


def transparency(pack, files):
    import hashlib
    lines = [
        "LIO TWEAKS - SAFETY AND TRANSPARENCY",
        "",
        "Everything this pack does is in plain, readable text files. Open any .ps1 or .bat file in",
        "Notepad to read it. There is no hidden or encoded code, no .exe, no downloads.",
        "",
        "WHAT IT DOES",
        "  - Reads and changes only the Windows settings listed in READ ME FIRST.txt, after you click",
        "    the Optimize button and approve the Windows administrator prompt.",
        "  - Backs up every original value first: C:\\ProgramData\\LioTweaks (Undo All restores them).",
        "    Only administrators can change that folder, and Undo checks every backup entry before",
        "    using it.",
        "  - Deletes files ONLY in Lio Tweaks' own folders (C:\\ProgramData\\LioTweaks and",
        "    %LOCALAPPDATA%\\LioTweaks), ONLY with Lio Tweaks' own file names: logs older than 30 days",
        "    (the newest 10 are kept), test leftovers, Fortnite backup copies no longer needed.",
        "    No subfolders, no shortcuts or links, never Windows temp files or your files.",
        "  - Optional: Fortnite's own settings file (only while Fortnite is closed, with a backup copy).",
        "",
        "WHAT IT NEVER DOES",
        "  - Never downloads or installs anything. Never connects to the internet, except a ping to",
        "    1.1.1.1 (and your own router) when you click Test Connection or FIX MY NETWORK.",
        "  - Never turns off or changes antivirus, Windows Defender, the firewall, UAC or Windows Update",
        "    security. Never adds scheduled tasks or user accounts. The only startup entry is the",
        "    optional 'Start with Windows' described below.",
        "  - Never edits game program files or anti-cheat. Never injects into or reads any game.",
        "  - Its windows stay visible. The only exception is the Ultimate Bundle's optional",
        "    'Minimize to system tray': the window and its PowerShell console then move to the",
        "    tray, and the red L icon next to the clock shows Lio Tweaks is running.",
        "  - Never sends your data anywhere.",
        "",
        "START WITH WINDOWS (Ultimate Bundle, off unless you turn it on)",
        "  Adds one entry named 'Lio Tweaks Control Center' to your startup apps (Settings > Apps >",
        "  Startup). It opens the Control Center in the tray WITHOUT administrator rights. Turn it off",
        "  in the app's Settings, or with Restore default settings.",
        "",
        "SHORTCUTS (Ultimate Bundle)",
        "  Use Windows' standard hotkey registration. They can only open apps/settings or change",
        "  volume and brightness. All of them pause automatically while Fortnite is running.",
        "  Apps and settings open with your normal rights: in tray mode directly, from the optimizer",
        "  window through the Windows shell. If someone else's administrator password was used, the",
        "  Control Center will not open apps at all. (On PCs where UAC is turned off, Windows itself",
        "  gives every program administrator rights.)",
        "",
        "WHY IT NEEDS ADMINISTRATOR PERMISSION",
        "  Power plans, graphics scheduling and network adapter settings are system-wide Windows",
        "  settings. Windows only lets an administrator change them.",
        "",
        "WHY THE LAUNCHER USES '-ExecutionPolicy Bypass'",
        "  Windows blocks unsigned PowerShell scripts by default. This option applies only to this one",
        "  run of Lio Tweaks' own script. It does not change your PC's PowerShell security setting.",
        "",
        "IF YOUR ANTIVIRUS, BROWSER OR WINDOWS WARNS ABOUT THIS FILE - STOP",
        "  Do not click past the warning and do not turn your antivirus off. Compare the fingerprints",
        "  below, note the exact warning text, and contact Lio Tweaks support",
        "  (Discord: https://discord.gg/meK8HTgKV). Only continue once support confirms it.",
        "",
        "FILE FINGERPRINTS (SHA-256) - compare with:  Get-FileHash <file>",
    ]
    for name in sorted(files):
        lines.append(f"  {hashlib.sha256(files[name].encode('utf-8')).hexdigest().upper()}  {name}")
    lines.append("")
    return "\r\n".join(lines)


def build_zip(pack):
    buf = io.BytesIO()
    folder = "Lio Tweaks - " + NAMES[pack]
    pack_id = "ultimate" if pack == "all" else pack
    pj = json.dumps({"pack": pack_id, "title": NAMES[pack], "packs": PACKS[pack]}, indent=2)
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(f"{folder}/READ ME FIRST.txt", readme(pack))
        z.writestr(f"{folder}/Lio Tweaks Optimizer.bat", LAUNCHER)
        z.writestr(f"{folder}/app/LioApp.ps1", BOM + APP)
        z.writestr(f"{folder}/app/LioEngine.ps1", BOM + ENGINE)
        z.writestr(f"{folder}/app/pack.json", pj)
        z.writestr(f"{folder}/Extras/Undo old version (v1).bat", OLD_UNDO)
        z.writestr(f"{folder}/Extras/LioTweaks-v1.ps1", BOM + OLD)
        if pack == "all":
            z.writestr(f"{folder}/app/LioControlCenter.ps1", BOM + CC)
        files = {"Lio Tweaks Optimizer.bat": LAUNCHER, "app/LioApp.ps1": BOM + APP, "app/LioEngine.ps1": BOM + ENGINE,
                 "app/pack.json": pj, "Extras/Undo old version (v1).bat": OLD_UNDO, "Extras/LioTweaks-v1.ps1": BOM + OLD,
                 "READ ME FIRST.txt": readme(pack)}
        if pack == "all":
            files["app/LioControlCenter.ps1"] = BOM + CC
        z.writestr(f"{folder}/SAFETY AND TRANSPARENCY.txt", transparency(pack, files))
    return buf.getvalue()


def main():
    # Download IDs (what /api/download?product= accepts). Which store products unlock which
    # download is decided by "grants" in public/products.json / netlify/lib/entitlements.mjs.
    downloads = {"fps": ("fps", "Lio-Tweaks-FPS-Boost-Pack.zip"), "input": ("input", "Lio-Tweaks-Input-Delay-Pack.zip"),
                 "network": ("network", "Lio-Tweaks-Network-Ping-Pack.zip"), "ultimate": ("all", "Lio-Tweaks-Ultimate-Bundle.zip")}
    out = {}
    os.makedirs(os.path.join(ROOT, "packs-src", "dist"), exist_ok=True)
    for key, (pack, filename) in downloads.items():
        data = build_zip(pack)
        open(os.path.join(ROOT, "packs-src", "dist", filename), "wb").write(data)
        out[key] = {"filename": filename, "base64": base64.b64encode(data).decode()}
        print(f"  {filename}: {len(data):,} bytes")
    js = ("// AUTO-GENERATED by tools/build_packs.py - do not edit by hand.\n"
          "// The downloadable packs, stored inside the server code so they aren't public.\n"
          "export const DOWNLOADS = " + json.dumps(out, indent=1) + ";\n")
    open(os.path.join(ROOT, "netlify", "lib", "downloads-data.mjs"), "w", encoding="utf-8").write(js)
    print("Wrote netlify/lib/downloads-data.mjs")


if __name__ == "__main__":
    main()
