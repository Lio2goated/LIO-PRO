#!/usr/bin/env python3
"""Scans the PS5 Optimizer text for promises it must never make."""
import re, sys, pathlib
ROOT = pathlib.Path(__file__).resolve().parents[3]
files = [ROOT / "public/assets/js/ps5-optimizer.js", ROOT / "public/assets/js/ps5-storage.js", ROOT / "packs-src/ps5/ps5-full.js", ROOT / "public/assets/js/tool-ps5.js"]
html = (ROOT / "public/index.html").read_text(encoding="utf-8")
start = html.index("LIO PS5 OPTIMIZER =="); html_ps5 = html[start:html.index("FORTNITE OPTIMIZER ==", start)]
strip = lambda t: re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), t, flags=re.S)   # block comments aren't shown to users
texts = {str(f.relative_to(ROOT)): strip(f.read_text(encoding="utf-8")) for f in files}
texts["index.html (#/ps5)"] = html_ps5
BAD = [
    (r"\b(boost|increase|raise|more|higher|double)s? (your )?(fps|frame ?rate)", "FPS promise"),
    (r"\bfps (boost|increase|gain)", "FPS promise"),
    (r"(lower|reduce|cut)s? (your )?ping\b", "ping promise"),
    (r"(guarantee[sd]?)\b(?![^.]*\b(no|not|n't|doesn't)\b)", "guarantee"),
    (r"fully optimi[sz]ed", "overclaim"),
    (r"\b(we|lio tweaks|this tool|the app) (will )?(change|set|apply|adjust)s? (your )?ps5", "claims to change PS5"),
    (r"one[- ]click", "implies automation"),
    (r"(speeds? up|faster|boosts?|improves?) (your )?(ps5|console|games?|performance|loading)", "speed promise"),
    (r"free(ing)? (up )?(space|storage)[^.]{0,40}(fps|frame ?rate|performance|faster)", "storage-speed promise"),
]
ALLOW = [r"don't guarantee", r"higher frame rate( \(120hz\))? (option|mode)", r"doesn't raise FPS", r"can't lower", r"no fps (increase|gain) is guaranteed", r"doesn't guarantee", r"no fps increase is guaranteed", r"not guaranteed"]
fails = []
for name, t in texts.items():
    for line_no, line in enumerate(t.splitlines(), 1):
        low = line.lower()
        if re.match(r"\s*(\*|//|/\*)", line): continue   # code comments aren't shown to users
        for pat, why in BAD:
            for m in re.finditer(pat, low):
                ctx = low[max(0, m.start() - 40): m.end() + 40]
                if any(re.search(a, ctx) for a in ALLOW) or re.search(r"(can't|cannot|doesn't|does not|never|won't|no) [^.]{0,30}" + re.escape(m.group(0)), ctx):
                    continue
                fails.append(f"{name}:{line_no}: {why}: …{line.strip()[:140]}")
jb = [f"{n}: mentions jailbreak/firmware without warning" for n, t in texts.items()
      for l in t.splitlines() if re.search(r"jailbreak|modified firmware|custom firmware", l, re.I) and not re.search(r"never|no |not |without|breaks |banned|n't", l, re.I)]
fails += jb
print("\n".join(fails) if fails else "Wording check: no FPS/ping promises, guarantees, automation or jailbreak claims found.")
sys.exit(1 if fails else 0)
