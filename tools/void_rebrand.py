"""Void Gaming Tweaks rebrand of the Windows app (display text and colours only).

The engine and app are the reviewed safe versions from commit 97c67f0. This rebrand is a fixed, repeatable
text mapping, so a test can prove: new file == rebrand(reviewed file). Nothing else in the code changes.

What is deliberately NOT renamed (customer compatibility):
  - the backup and log folders C:\\ProgramData\\LioTweaks and %LOCALAPPDATA%\\LioTweaks (no space, untouched)
  - every setting ID, pack ID (fps, input, network, ultimate) and internal function name (Get-Lio..., $script:Lio...)
  - the update-check ID 'Lio Tweaks Optimizer' that the website's app-version.json answers with (PROTECTED below)
  - the version 1 undo script (packs-src/scripts/LioTweaks-v1.ps1) and Lio Control Center (not shipped in Void packs)

Run:  python3 tools/void_rebrand.py --apply      (rebrands packs-src/app/LioEngine.ps1 and LioApp.ps1 from 97c67f0)
      python3 tools/void_rebrand.py --check      (exit 1 unless both files equal the rebrand of 97c67f0)
"""
import pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
REVIEWED = "97c67f0"
FILES = ["packs-src/app/LioEngine.ps1", "packs-src/app/LioApp.ps1"]

# Exact text that must survive unchanged (functional, not display).
PROTECTED = [
    "$j.app -ne 'Lio Tweaks Optimizer'",      # update check: must match the live website's app-version.json
]
# Display names, longest first.
MAPPING = [
    ("LIO TWEAKS", "VOID GAMING TWEAKS"),
    ("Lio Tweaks Optimizer", "Void Gaming Tweaks"),
    ("Lio Ultimate Tweaks", "Void Optimizer"),
    ("Lio FPS Boost", "Void FPS Boost"),
    ("Lio Ping Reducer", "Void Ping Reducer"),
    ("Input Delay Pack", "Void Zero Delay"),
    ("say it is not Lio's", "say it is not the app's"),
    ("Lio Tweaks", "Void Gaming Tweaks"),
]
# App-only visual changes: black and purple instead of red (same colour names, so no code changes).
APP_EDITS = [
    ("Bg = [System.Drawing.Color]::FromArgb(10, 10, 12); Panel = [System.Drawing.Color]::FromArgb(26, 26, 30)",
     "Bg = [System.Drawing.Color]::FromArgb(7, 5, 13); Panel = [System.Drawing.Color]::FromArgb(22, 15, 36)"),
    ("Red = [System.Drawing.Color]::FromArgb(226, 32, 52); Purple = [System.Drawing.Color]::FromArgb(226, 32, 52); Lilac = [System.Drawing.Color]::FromArgb(255, 92, 104)",
     "Red = [System.Drawing.Color]::FromArgb(168, 85, 247); Purple = [System.Drawing.Color]::FromArgb(168, 85, 247); Lilac = [System.Drawing.Color]::FromArgb(233, 181, 255)"),
    ("|  Optimize Your PC. Elevate Your Game.  |  Created by slpet lio", "|  Real, reversible Windows optimizations"),
]


def rebrand(text, app=False):
    keep = {}
    for i, p in enumerate(PROTECTED):
        token = f"\x00PROTECTED{i}\x00"
        keep[token] = p
        text = text.replace(p, token)
    for old, new in MAPPING:
        text = text.replace(old, new)
    for token, p in keep.items():
        text = text.replace(token, p)
    if app:
        for old, new in APP_EDITS:
            if text.count(old) != 1:
                raise SystemExit(f"App edit target not found exactly once: {old[:60]}...")
            text = text.replace(old, new)
    return text


def reviewed(path):
    return subprocess.run(["git", "-C", str(ROOT), "show", f"{REVIEWED}:{path}"], capture_output=True, check=True).stdout.decode("utf-8")


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "--check"
    bad = 0
    for f in FILES:
        want = rebrand(reviewed(f), app=f.endswith("LioApp.ps1"))
        p = ROOT / f
        if mode == "--apply":
            p.write_bytes(want.encode("utf-8"))
            print(f"rebranded {f}")
        else:
            same = p.read_bytes().decode("utf-8") == want
            print(("OK   " if same else "DIFF ") + f + " == rebrand(" + REVIEWED + ")")
            bad += not same
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
