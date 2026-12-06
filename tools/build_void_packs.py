"""Build the four Void Gaming Tweaks download packages (zips) from the reviewed safe engine.

    python3 tools/build_void_packs.py

Writes to packs-src/dist/:
    Void-Optimizer.zip, Void-FPS-Boost.zip, Void-Zero-Delay.zip, Void-Ping-Reducer.zip,
    SHA256SUMS.txt and void-packages.json (file list + fingerprints of every package)
and public/download/void-packages.json (names, sizes and fingerprints for the download page; no file contents).

It does NOT publish anything: netlify/lib/downloads-data.mjs stays paused (downloads off), no installer (.exe)
is built, and nothing from archive/ is ever read. The build stops if the app source isn't exactly the Void
rebrand of the reviewed engine (commit 97c67f0), if any file contains display-changing code, or if a finished
zip doesn't match its own file list. Zips are byte-for-byte reproducible (fixed timestamps and order).
"""
import hashlib, io, json, pathlib, re, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import void_rebrand  # noqa: E402

APP = ROOT / "packs-src" / "app"
OUT = ROOT / "packs-src" / "dist"
BOM = "\ufeff"                       # Windows PowerShell 5.1 reads UTF-8 correctly only with a BOM
BRAND = "Void Gaming Tweaks"
SITE = "https://liostweaks.netlify.app"
DISCORD = "https://discord.gg/meK8HTgKV"
DISPLAY_CODE = re.compile(rb"SetFrequency|ChangeDisplaySettings|DM_DISPLAYFREQUENCY|CDS_UPDATEREGISTRY|Set-LioDisplayHz")
ZIP_TIME = (2026, 12, 5, 0, 0, 0)

# product -> engine pack id (kept from Lio Tweaks so backups, purchases and download keys stay the same)
PACKAGES = [
    # file stem,          display name,         pack id,    change sets,                    download key
    ("Void-Optimizer",    "Void Optimizer",     "ultimate", ["fps", "input", "network"],    "ultimate"),
    ("Void-FPS-Boost",    "Void FPS Boost",     "fps",      ["fps"],                        "fps"),
    ("Void-Zero-Delay",   "Void Zero Delay",    "input",    ["input"],                      "input"),
    ("Void-Ping-Reducer", "Void Ping Reducer",  "network",  ["network"],                    "network"),
]
SET_NAMES = {"fps": "FPS Boost", "input": "Zero Delay", "network": "Ping Reducer"}
FEATURES = {   # what each change set does (wording from the reviewed pack text, refresh rate = check only)
    "fps": [
        "Checks your monitor's refresh rate and shows how to raise it in Windows Settings",
        "  (many 144Hz screens are stuck at 60Hz; Void Gaming Tweaks never changes it for you)",
        "High-performance power mode (laptops: Windows 'Best performance' power mode)",
        "Fortnite: uses your strongest graphics card",
        "Fortnite: V-Sync off, motion blur off, a frame cap below your monitor's rate is raised",
        "  (only while Fortnite is closed; a copy of its settings file is kept first)",
        "Optimizations for windowed and borderless games",
        "Background game recording (Game DVR) off, Game Mode on",
        "Hardware-accelerated GPU scheduling (supported graphics cards; needs a restart)",
        "Fewer Windows animations, no tips/suggestion pop-ups",
        "Cleanup of the app's OWN old log files only (never a backup, never your files)",
    ],
    "input": [
        "Checks your monitor's refresh rate and shows how to raise it in Windows Settings",
        "  (Void Gaming Tweaks never changes it for you)",
        "USB devices stay awake (mouse, keyboard, controller)",
        "Mouse acceleration off, fastest keyboard repeat",
        "Sticky Keys / Filter Keys / Toggle Keys pop-ups off (if you use Sticky Keys it stays on)",
        "Optimizations for windowed games, Game DVR off, Game Mode on",
    ],
    "network": [
        "Network adapter power saving off (needs a restart)",
        "Windows Update background uploading to other PCs off (updates still install)",
        "Multimedia network throttling off (needs a restart), DNS cache flush",
        "Optional: Cloudflare DNS 1.1.1.1 (off unless you choose it)",
        "Read-only connection test: ping, jitter and packet loss",
    ],
}

LAUNCHER = "\r\n".join([
    "@echo off",
    f"title {BRAND}",
    "cd /d \"%~dp0\"",
    "if not exist \"%~dp0app\\LioApp.ps1\" (",
    "  echo.",
    "  echo Please EXTRACT the zip first: right-click the zip ^> Extract All,",
    "  echo then open the extracted folder and double-click this file again.",
    "  echo.",
    "  pause",
    "  exit /b 1",
    ")",
    "rem Admin check: fltmc only works as administrator",
    "fltmc >nul 2>&1",
    "if %errorlevel% neq 0 (",
    f"  echo Asking Windows for permission to optimize your PC... click Yes.",
    "  powershell -NoProfile -Command \"try { Start-Process -FilePath '%~f0' -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }\"",
    "  if errorlevel 1 (",
    "    echo.",
    f"    echo {BRAND} needs administrator permission to change Windows settings.",
    "    echo Run this file again and click Yes. On a family or school PC, ask the",
    f"    echo person with the administrator password to type it in - {BRAND}",
    "    echo will still optimize YOUR account.",
    "    echo.",
    "    pause",
    "  )",
    "  exit /b",
    ")",
    f"echo Opening {BRAND}...",
    f"echo Leave this window open. It closes by itself when you close {BRAND}.",
    "powershell -NoProfile -STA -ExecutionPolicy Bypass -File \"%~dp0app\\LioApp.ps1\" %*",
    "if %errorlevel% neq 0 (",
    "  echo.",
    f"  echo {BRAND} could not start ^(error %errorlevel%^). If your antivirus blocked it,",
    "  echo do not turn your antivirus off - send a screenshot of this window to support on Discord.",
    "  echo.",
    "  pause",
    ")",
    "exit /b",
    "",
])
OLD_UNDO_NAME = "Extras/Undo old Lio Tweaks version (v1).bat"
OLD_UNDO = "\r\n".join([
    "@echo off",
    "title Undo the OLD Lio Tweaks version (v1)",
    "cd /d \"%~dp0\"",
    "fltmc >nul 2>&1",
    "if %errorlevel% neq 0 (",
    "  powershell -NoProfile -Command \"Start-Process -FilePath '%~f0' -Verb RunAs\"",
    "  exit /b",
    ")",
    "echo Only needed if you used the OLD Lio Tweaks packs (the 1-Apply... files) before.",
    "echo This only UNDOES their changes, from their backups in %LOCALAPPDATA%\\LioTweaks.",
    # One call for every pack: the script checks all backups before changing anything, and undoes input before FPS
    # (the USB setting may belong to the plan the FPS Undo removes). Takes effect at the next approved rebuild.
    "powershell -NoProfile -ExecutionPolicy Bypass -File \"%~dp0LioTweaks-v1.ps1\" -Pack all -Mode Undo",
    "echo.",
    f"echo Done. Now open '{BRAND}.bat' in the main folder.",
    "pause",
    "",
])


def crlf(text):
    return text.replace("\r\n", "\n").replace("\n", "\r\n")


def read_src(rel):
    return crlf((ROOT / rel).read_text(encoding="utf-8-sig"))


def readme(name, pack, sets, version):
    btn = "ULTIMATE OPTIMIZATION" if pack == "ultimate" else "OPTIMIZE MY PC"
    L = [
        "=====================================================================",
        f"  {BRAND.upper()} - {name.upper()}   (version {version})",
        "  Real, reversible Windows optimizations",
        "=====================================================================",
        "",
        "BEFORE YOU START",
        "  - Windows 10 or Windows 11 PC. Uses Windows PowerShell 5.1, which is built into Windows.",
        "  - Administrator permission. On a family or school PC, someone with the administrator",
        "    password can approve the prompt; the app then changes YOUR account's settings.",
        "  - Not for Mac, Linux, PlayStation, Xbox or phones.",
        "",
        "CHECK THE FILES FIRST (recommended)",
        "  1. Compare the zip's SHA-256 with the value shown for this package where you downloaded it.",
        "     In PowerShell:   Get-FileHash .\\" + f"{name.replace(' ', '-')}.zip",
        "  2. After extracting, every file must match SHA256SUMS.txt in this folder. In PowerShell,",
        "     inside this folder:   Get-FileHash -Algorithm SHA256 (Get-ChildItem -Recurse -File).FullName",
        "     If any value is different, delete the folder and download it again from your account.",
        "",
        "INSTALL AND RUN",
        "  1. Right-click the zip > Extract All > Extract. Don't run anything from inside the zip.",
        f"  2. Open the extracted folder and double-click  {BRAND}.bat",
        "     Click Yes when Windows asks for permission.",
        "  3. The app scans first and lists every change with its status. Click any change to read",
        "     what it does, where it changes Windows, the risk and whether a restart is needed.",
        f"  4. Click {btn} (or apply single changes / a preset). Every change is read back from",
        "     Windows to confirm it worked, and the result is shown: Applied, Failed (with the",
        "     reason) or Skipped.",
        "  5. Restart if the app asks. A few changes only take full effect after a restart.",
        "",
        "IF WINDOWS OR YOUR ANTIVIRUS SHOWS A SECURITY WARNING - STOP",
        "  Do not click past it and do not turn off your antivirus. Check the fingerprints above, then",
        f"  send the exact warning (a screenshot is best) to support on Discord: {DISCORD}",
        "  These files are plain, readable scripts. They are not code-signed.",
        "",
        "WHAT IT CHANGES",
    ]
    for s in sets:
        L.append(f"  {SET_NAMES[s]}:")
        L += ["    - " + t if not t.startswith("  ") else "    " + t for t in FEATURES[s]]
        L.append("")
    if pack == "ultimate":
        L += [
            "  Also in Void Optimizer (read-only, changes nothing):",
            "    - PC Check: driver age, memory, disk space, Wi-Fi, battery and heavy background apps",
            "    - Presets you can review first: Balanced Gaming, Performance Mode, Competitive Gaming",
            "    - Connection test: ping, jitter and packet loss",
            "",
        ]
    L += [
        "MONITOR REFRESH RATE",
        "  Void Gaming Tweaks never changes your resolution or refresh rate. It only checks it and shows",
        "  you how to change it yourself in Settings > System > Display > Advanced display.",
        "",
        "BACKUPS",
        "  - Before changing anything, the app saves the current value of every setting it will touch.",
        "    If that backup can't be saved, nothing is changed.",
        "  - Backups are kept in  C:\\ProgramData\\LioTweaks  (the folder keeps its earlier name so",
        "    backups made by older versions still work).",
        "  - A Windows restore point is created first when System Restore is turned on.",
        "  - Fortnite's settings file is copied before it is changed.",
        "  - A damaged or unreadable backup is never replaced: the app stops and keeps it.",
        "",
        "UNDO",
        "  - Undo any single change from its row, or click Undo All to put everything back.",
        "  - Undo works later too: reopen the app days or months later and Undo All still works.",
        "  - Each undo is checked and shown as Restored or Failed with a reason.",
        "  - The Windows restore point is a second way back.",
        "",
        "USED THE OLD LIO TWEAKS PACKS BEFORE?",
        f"  Run  {OLD_UNDO_NAME.replace('/', chr(92))}  once to undo the old version's changes",
        "  (they are kept separately in %LOCALAPPDATA%\\LioTweaks), then use this app.",
        "",
        "NEVER TOUCHED",
        "  Antivirus and Windows Defender, the firewall, Windows Update security, UAC, anti-cheat,",
        "  game program files (only Fortnite's settings file, with a copy kept), your display",
        "  resolution and refresh rate, BIOS or firmware.",
        "",
        "WHAT TO EXPECT (honestly)",
        "  Most of these settings make Windows smoother and stop background interruptions. FPS only",
        "  changes where something was holding the game back. No tweak can promise a specific FPS",
        "  number or lower ping.",
        "",
        "HELP",
        "  Click 'Save report' in the app: it saves ONE report file on your Desktop (your account",
        "  name, account ID and PC name are removed). Logs: C:\\ProgramData\\LioTweaks\\logs",
        f"  Discord: {DISCORD}     Website: {SITE}",
        "",
        "  Personal license - please don't share or resell this package.",
        "",
    ]
    return "\r\n".join(L)


def transparency():
    return "\r\n".join([
        f"{BRAND.upper()} - SAFETY AND TRANSPARENCY",
        "",
        "Everything in this package is plain, readable text. Open any .ps1 or .bat file in Notepad.",
        "There is no hidden or encoded code, no .exe and no installer.",
        "",
        "WHAT IT DOES",
        "  - Changes only the Windows settings listed in READ ME FIRST.txt, and only after you click",
        "    a button and approve the Windows administrator prompt.",
        "  - Backs up every original value first in C:\\ProgramData\\LioTweaks (Undo restores them).",
        "  - Deletes files ONLY in its own folders (C:\\ProgramData\\LioTweaks and %LOCALAPPDATA%\\LioTweaks),",
        "    ONLY its own old log files and test leftovers. Backups are never deleted.",
        "  - Optional: Fortnite's own settings file (only while Fortnite is closed, with a copy kept).",
        "",
        "WHAT IT NEVER DOES",
        "  - Never changes your display resolution or refresh rate.",
        "  - Never downloads or installs anything. It only connects to the internet for a ping to",
        "    1.1.1.1 and your router when you run a connection test, and one small read-only file from",
        f"    {SITE.replace('https://', '')} when you click Check for Updates.",
        "  - Never turns off or changes antivirus, Windows Defender, the firewall, UAC or Windows Update",
        "    security. Never adds scheduled tasks, startup entries or user accounts.",
        "  - Never edits game program files or anti-cheat, never injects into or reads any game.",
        "  - Never sends your data anywhere.",
        "",
        "WHY IT NEEDS ADMINISTRATOR PERMISSION",
        "  Power plans, graphics scheduling and network adapter settings are system-wide Windows",
        "  settings that only an administrator can change.",
        "",
        "WHY THE LAUNCHER USES '-ExecutionPolicy Bypass'",
        "  Windows blocks unsigned PowerShell scripts by default. This option applies only to this one",
        "  run of the app's own script. It does not change your PC's PowerShell security setting.",
        "  These scripts are not code-signed; check them against SHA256SUMS.txt instead.",
        "",
        "IF YOUR ANTIVIRUS, BROWSER OR WINDOWS WARNS ABOUT THIS FILE - STOP",
        "  Do not click past the warning and do not turn your antivirus off. Compare the fingerprints in",
        f"  SHA256SUMS.txt, note the exact warning text, and contact support ({DISCORD}).",
        "",
        "OLD VERSION UNDO (Extras folder)",
        "  LioTweaks-v1.ps1 is the original Lio Tweaks script with applying turned off. It can only UNDO",
        "  the old version's changes, from that version's own backups in %LOCALAPPDATA%\\LioTweaks.",
        "",
    ])


def package_files(stem, name, pack, sets, version):
    engine, app = read_src("packs-src/app/LioEngine.ps1"), read_src("packs-src/app/LioApp.ps1")
    pj = json.dumps({"pack": pack, "title": name, "packs": sets, "version": version, "brand": BRAND}, indent=2)
    files = {
        f"{BRAND}.bat": LAUNCHER,
        "app/LioApp.ps1": BOM + app,
        "app/LioEngine.ps1": BOM + engine,
        "app/pack.json": pj,
        "READ ME FIRST.txt": readme(name, pack, sets, version),
        "SAFETY AND TRANSPARENCY.txt": transparency(),
        OLD_UNDO_NAME: OLD_UNDO,
        "Extras/LioTweaks-v1.ps1": BOM + read_src("packs-src/scripts/LioTweaks-v1.ps1"),
    }
    data = {k: v.encode("utf-8") for k, v in files.items()}
    sums = "\r\n".join(f"{hashlib.sha256(b).hexdigest()}  {k.replace('/', chr(92))}" for k, b in sorted(data.items())) + "\r\n"
    data["SHA256SUMS.txt"] = sums.encode("utf-8")
    return data


def build_zip(folder, data):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name in sorted(data):
            zi = zipfile.ZipInfo(f"{folder}/{name}", date_time=ZIP_TIME)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            z.writestr(zi, data[name])
    return buf.getvalue()


def main():
    # 1. the app must be exactly the Void rebrand of the reviewed engine
    for f in void_rebrand.FILES:
        want = void_rebrand.rebrand(void_rebrand.reviewed(f), app=f.endswith("LioApp.ps1"))
        if (ROOT / f).read_text(encoding="utf-8") != want:
            raise SystemExit(f"STOP: {f} is not exactly the Void rebrand of {void_rebrand.REVIEWED}. Nothing was built.")
    version = re.search(r"\$script:LioVersion = '([\d.]+)'", (APP / "LioEngine.ps1").read_text(encoding="utf-8")).group(1)
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.iterdir():
        if old.is_file(): old.unlink()          # packs-src/dist only holds build output
    manifest = {"brand": BRAND, "version": version, "engine": f"rebrand of reviewed commit {void_rebrand.REVIEWED}",
                "published": False, "note": "Built for testing. Not served: downloads stay paused until real Windows testing passes.",
                "packages": []}
    sums = []
    for stem, name, pack, sets, key in PACKAGES:
        data = package_files(stem, name, pack, sets, version)
        for fname, b in data.items():           # 2. no display-changing code anywhere in a package
            if DISPLAY_CODE.search(b): raise SystemExit(f"STOP: display-changing code in {stem}/{fname}. Nothing was published.")
        if any("LioControlCenter" in k for k in data): raise SystemExit("STOP: Control Center must not be in the first Void release.")
        z = build_zip(name, data)
        zz = zipfile.ZipFile(io.BytesIO(z))       # 3. the zip holds exactly these files, byte for byte
        if sorted(zz.namelist()) != sorted(f"{name}/{k}" for k in data) or any(zz.read(f"{name}/{k}") != b for k, b in data.items()):
            raise SystemExit(f"STOP: {stem}.zip does not match its file list.")
        (OUT / f"{stem}.zip").write_bytes(z)
        h = hashlib.sha256(z).hexdigest()
        sums.append(f"{h}  {stem}.zip")
        manifest["packages"].append({
            "file": f"{stem}.zip", "name": name, "packId": pack, "downloadKey": key, "changeSets": sets,
            "bytes": len(z), "sha256": h,
            "contents": [{"path": f"{name}/{k}", "bytes": len(b), "sha256": hashlib.sha256(b).hexdigest()} for k, b in sorted(data.items())],
        })
        print(f"  {stem}.zip  {len(z):>7,} bytes  {h}")
    (OUT / "SHA256SUMS.txt").write_text("\n".join(sums) + "\n", encoding="utf-8")
    (OUT / "void-packages.json").write_text(json.dumps(manifest, indent=1) + "\n", encoding="utf-8")
    # Public facts for the download page: names, sizes and fingerprints only (no file contents, nothing downloadable)
    facts = {"brand": BRAND, "version": version, "status": "in-testing", "realPcTested": False,
             "packages": [{"name": p["name"], "file": p["file"], "downloadKey": p["downloadKey"], "bytes": p["bytes"], "sha256": p["sha256"]} for p in manifest["packages"]]}
    (ROOT / "public" / "download" / "void-packages.json").write_text(json.dumps(facts, indent=1) + "\n", encoding="utf-8")
    print("Wrote packs-src/dist/ (4 zips, SHA256SUMS.txt, void-packages.json) and public/download/void-packages.json (facts only). Downloads stay paused: downloads-data.mjs not touched.")


if __name__ == "__main__":
    main()
