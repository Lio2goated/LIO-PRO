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
SCRIPT = open(os.path.join(SRC, "scripts", "LioTweaks.ps1"), encoding="utf-8").read()

NAMES = {"fps": "FPS Boost Pack", "input": "Input Delay Pack", "network": "Network & Ping Pack", "all": "Ultimate Bundle"}
SHORT = {"fps": "FPS-Boost", "input": "Input-Delay", "network": "Network-Ping", "all": "All"}


def bat(pack, mode):
    title = f"Lio Tweaks - {NAMES[pack]} - {mode}"
    return "\r\n".join([
        "@echo off",
        f"title {title}",
        "cd /d \"%~dp0\"",
        "rem Ask Windows for administrator permission if we don't have it yet",
        "net session >nul 2>&1",
        "if %errorlevel% neq 0 (",
        "  echo Asking Windows for permission to make changes...",
        "  powershell -NoProfile -Command \"Start-Process -FilePath '%~f0' -Verb RunAs\"",
        "  exit /b",
        ")",
        "if not exist \"%~dp0scripts\\LioTweaks.ps1\" (",
        "  echo.",
        "  echo Please EXTRACT the zip first: right-click the zip ^> Extract All, then run this file from the extracted folder.",
        "  echo.",
        "  pause",
        "  exit /b",
        ")",
        f"powershell -NoProfile -ExecutionPolicy Bypass -File \"%~dp0scripts\\LioTweaks.ps1\" -Pack {pack} -Mode {mode}",
        "echo.",
        "pause",
        "",
    ])


FEATURE_TEXT = {
    "fps": [
        "- Creates a 'Lio Tweaks Performance' power plan and turns it on",
        "- Turns on Game Mode",
        "- Turns off background game recording (Xbox Game Bar / Game DVR)",
        "- Turns on hardware-accelerated GPU scheduling (if your graphics card supports it)",
        "- Turns off window transparency effects",
        "- Cleans out temporary files",
    ],
    "input": [
        "- Turns off mouse acceleration (Enhance pointer precision)",
        "- Sets the fastest keyboard repeat delay and rate",
        "- Stops Sticky Keys / Filter Keys / Toggle Keys pop-ups interrupting games",
        "- Turns off USB selective suspend so mice, keyboards and controllers stay awake",
    ],
    "network": [
        "- Runs a ping test before and after so you can see your numbers",
        "- Flushes the DNS cache",
        "- Switches DNS to Cloudflare (1.1.1.1) for fast lookups",
        "- Turns off Windows multimedia network throttling",
        "- Stops Windows Update from uploading updates to other PCs in the background",
    ],
}


def readme(pack):
    packs = ["fps", "input", "network"] if pack == "all" else [pack]
    apply_file = f"1-Apply-{SHORT[pack]}.bat"
    undo_file = f"2-Undo-{SHORT[pack]}.bat"
    lines = [
        "=====================================================================",
        f"  LIO TWEAKS - {NAMES[pack].upper()}",
        "  Optimize Your PC. Elevate Your Game.",
        "  Created by slpet lio - https://liostweaks.netlify.app",
        "=====================================================================",
        "",
        "HOW TO USE",
        "  1. Right-click the zip file > Extract All > Extract.",
        "     (Don't run it from inside the zip - it won't work.)",
        f"  2. Open the extracted folder and double-click {apply_file}",
        "  3. Click Yes when Windows asks for permission.",
        "  4. Restart your PC when it finishes.",
        "",
        "  If Windows shows 'Windows protected your PC', click More info > Run anyway.",
        "  This appears for most downloaded files that aren't from a big software company.",
        "",
        "WANT TO PUT EVERYTHING BACK?",
        f"  Double-click {undo_file} and restart. Every setting this pack changes",
        "  is backed up first, and Undo restores your original values.",
        "",
        "WHAT IT CHANGES",
    ]
    for p in packs:
        lines.append(f"  {NAMES[p]}:")
        lines += ["  " + t for t in FEATURE_TEXT[p]]
        lines.append("")
    if pack == "all":
        lines += [
            "  You can also apply or undo one pack at a time with the files in the",
            "  'Individual packs' folder.",
            "",
        ]
    lines += [
        "SAFETY",
        "  - Uses only built-in Windows settings. No downloads, drivers or installers.",
        "  - Does not edit game files or touch anti-cheat, so it can't get you banned.",
        "  - Tries to create a Windows restore point before making changes.",
        "  - Backups and a log of every change are saved in:",
        "        %LOCALAPPDATA%\\LioTweaks",
        "  - Run it from your own Windows account (an administrator account).",
        "",
        "GOOD TO KNOW",
        "  Results depend on your hardware, drivers and games. These settings help",
        "  many PCs run more smoothly, but no tweak can promise a specific FPS gain",
        "  or lower in-game ping - a wired internet connection helps ping most.",
        "",
        "NEED HELP?",
        "  Discord: https://discord.gg/meK8HTgKV",
        "  Website: https://liostweaks.netlify.app",
        "",
        "  Personal license - please don't share or resell this pack.",
        "",
    ]
    return "\r\n".join(lines)


def build_zip(pack):
    buf = io.BytesIO()
    folder = "Lio Tweaks - " + NAMES[pack]
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(f"{folder}/READ ME FIRST.txt", readme(pack))
        z.writestr(f"{folder}/1-Apply-{SHORT[pack]}.bat", bat(pack, "Apply"))
        z.writestr(f"{folder}/2-Undo-{SHORT[pack]}.bat", bat(pack, "Undo"))
        z.writestr(f"{folder}/scripts/LioTweaks.ps1", SCRIPT.replace("\r\n", "\n").replace("\n", "\r\n"))
        if pack == "all":
            for p in ("fps", "input", "network"):
                sub = f"{folder}/Individual packs"
                z.writestr(f"{sub}/Apply-{SHORT[p]}.bat", bat(p, "Apply").replace("%~dp0scripts", "%~dp0..\\scripts"))
                z.writestr(f"{sub}/Undo-{SHORT[p]}.bat", bat(p, "Undo").replace("%~dp0scripts", "%~dp0..\\scripts"))
    return buf.getvalue()


def main():
    pack_for = {"fps": "fps", "input": "input", "network": "network", "ultimate": "all"}
    out = {}
    os.makedirs(os.path.join(ROOT, "packs-src", "dist"), exist_ok=True)
    for prod in PRODUCTS:
        data = build_zip(pack_for[prod["id"]])
        open(os.path.join(ROOT, "packs-src", "dist", prod["filename"]), "wb").write(data)
        out[prod["id"]] = {"filename": prod["filename"], "base64": base64.b64encode(data).decode()}
        print(f"  {prod['filename']}: {len(data):,} bytes")
    js = ("// AUTO-GENERATED by tools/build_packs.py - do not edit by hand.\n"
          "// The downloadable packs, stored inside the server code so they aren't public.\n"
          "export const DOWNLOADS = " + json.dumps(out, indent=1) + ";\n")
    open(os.path.join(ROOT, "netlify", "lib", "downloads-data.mjs"), "w", encoding="utf-8").write(js)
    print("Wrote netlify/lib/downloads-data.mjs")


if __name__ == "__main__":
    main()
