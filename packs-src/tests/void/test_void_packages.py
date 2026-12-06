"""Checks the four Void Gaming Tweaks packages in packs-src/dist (built by tools/build_void_packs.py).
Run from the repo root:  python3 packs-src/tests/void/test_void_packages.py      (needs pwsh for the parse check)
Read-only. Reads the archived old packages only to prove the version 1 undo file is unchanged."""
import hashlib, io, json, pathlib, re, subprocess, sys, tempfile, zipfile

REPO = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / "tools"))
import void_rebrand  # noqa: E402

DIST = REPO / "packs-src/dist"
DISPLAY = re.compile(rb"SetFrequency|ChangeDisplaySettings|DM_DISPLAYFREQUENCY|CDS_UPDATEREGISTRY|Set-LioDisplayHz")
fails = []
def check(name, ok, detail=""):
    print(("  ok    " if ok else "  FAIL  ") + name + ("" if ok else f"  -> {str(detail)[:300]}")); (None if ok else fails.append(name))
norm = lambda b: b.decode("utf-8-sig").replace("\r\n", "\n")
sha = lambda b: hashlib.sha256(b).hexdigest()

EXPECT = {  # file -> (folder, pack id, change sets, download key)
    "Void-Optimizer.zip": ("Void Optimizer", "ultimate", ["fps", "input", "network"], "ultimate"),
    "Void-FPS-Boost.zip": ("Void FPS Boost", "fps", ["fps"], "fps"),
    "Void-Zero-Delay.zip": ("Void Zero Delay", "input", ["input"], "input"),
    "Void-Ping-Reducer.zip": ("Void Ping Reducer", "network", ["network"], "network"),
}
FILES = ["Void Gaming Tweaks.bat", "app/LioApp.ps1", "app/LioEngine.ps1", "app/pack.json", "READ ME FIRST.txt",
         "SAFETY AND TRANSPARENCY.txt", "SHA256SUMS.txt", "Extras/Undo old Lio Tweaks version (v1).bat", "Extras/LioTweaks-v1.ps1"]

man = json.loads((DIST / "void-packages.json").read_text())
sums = dict(reversed(l.split("  ", 1)) for l in (DIST / "SHA256SUMS.txt").read_text().splitlines() if l.strip())
check("exactly the four Void packages are in packs-src/dist, nothing else built", sorted(p.name for p in DIST.glob("*.zip")) == sorted(EXPECT) and not list(DIST.glob("*.exe")))
check("manifest says not published (downloads stay paused)", man["published"] is False)
engine_want = void_rebrand.rebrand(void_rebrand.reviewed("packs-src/app/LioEngine.ps1"))
app_want = void_rebrand.rebrand(void_rebrand.reviewed("packs-src/app/LioApp.ps1"), app=True)
v1_repo = (REPO / "packs-src/scripts/LioTweaks-v1.ps1").read_bytes()
old_zip = next((REPO / "archive").glob("UNSAFE-*/Lio-Ultimate-Tweaks.zip.unsafe"), None)
v1_previous = None
if old_zip:
    oz = zipfile.ZipFile(old_zip); v1_previous = next(oz.read(n) for n in oz.namelist() if n.endswith("Extras/LioTweaks-v1.ps1"))

ps_files = []
for fname, (folder, pack, sets, key) in EXPECT.items():
    b = (DIST / fname).read_bytes()
    mp = next(p for p in man["packages"] if p["file"] == fname)
    check(f"{fname}: SHA-256 matches SHA256SUMS.txt and the manifest", sums.get(fname) == sha(b) == mp["sha256"] and mp["bytes"] == len(b))
    z = zipfile.ZipFile(io.BytesIO(b))
    names = [n[len(folder) + 1:] for n in z.namelist()]
    check(f"{fname}: exactly the 9 expected files in folder '{folder}'", all(n.startswith(folder + "/") for n in z.namelist()) and sorted(names) == sorted(FILES), names)
    data = {n: z.read(f"{folder}/{n}") for n in names}
    check(f"{fname}: no display-changing code in any file", not [n for n, d in data.items() if DISPLAY.search(d)])
    check(f"{fname}: no Control Center, no .exe/.dll/.msi", not [n for n in names if "ControlCenter" in n or n.lower().endswith((".exe", ".dll", ".msi"))])
    inner = dict(reversed(l.split("  ", 1)) for l in norm(data["SHA256SUMS.txt"]).splitlines() if l.strip())
    check(f"{fname}: its own SHA256SUMS.txt lists every other file correctly", sorted(inner) == sorted(n.replace("/", "\\") for n in names if n != "SHA256SUMS.txt") and all(inner[n.replace("/", "\\")] == sha(d) for n, d in data.items() if n != "SHA256SUMS.txt"))
    pj = json.loads(data["app/pack.json"])
    check(f"{fname}: pack.json keeps pack id '{pack}' and change sets {sets}", pj["pack"] == pack and pj["packs"] == sets and pj["title"] == folder)
    check(f"{fname}: download key '{key}' (same as the live purchase access)", mp["downloadKey"] == key)
    for n in ("app/LioApp.ps1", "app/LioEngine.ps1", "Extras/LioTweaks-v1.ps1"):
        d = data[n]; check(f"{fname}: {n} has a UTF-8 BOM and Windows line endings (PowerShell 5.1)", d[:3] == b"\xef\xbb\xbf" and d.count(b"\n") == d.count(b"\r\n"))
    check(f"{fname}: engine is exactly the Void rebrand of the reviewed engine (97c67f0)", norm(data["app/LioEngine.ps1"]) == engine_want.replace("\r\n", "\n"))
    check(f"{fname}: app is exactly the Void rebrand of the reviewed app (97c67f0)", norm(data["app/LioApp.ps1"]) == app_want.replace("\r\n", "\n"))
    check(f"{fname}: version 1 undo script = repo source", norm(data["Extras/LioTweaks-v1.ps1"]) == v1_repo.decode("utf-8-sig").replace("\r\n", "\n"))
    if v1_previous is not None:
        check(f"{fname}: version 1 undo script is byte-identical to the one in the previous packages", data["Extras/LioTweaks-v1.ps1"] == v1_previous)
    rd = norm(data["READ ME FIRST.txt"])
    check(f"{fname}: read-me has install steps, fingerprint check, backups, undo and refresh-rate rule", all(s in rd for s in ("INSTALL AND RUN", "Get-FileHash", "SHA256SUMS.txt", "BACKUPS", "UNDO", "never changes your resolution or refresh rate", "C:\\ProgramData\\LioTweaks")))
    alltext = "\n".join(norm(d) for n, d in data.items() if not n.endswith("LioTweaks-v1.ps1"))
    check(f"{fname}: no code-signing promise (only 'not code-signed')", not re.search(r"(?i)(?<!not )code-signed(?!\s*;)|digitally signed|is signed by|signed by microsoft", alltext.replace("not code-signed", "")))
    lio = [l for l in alltext.splitlines() if re.search(r"Lio Tweaks|LIO TWEAKS", l)]
    allowed = [l for l in lio if re.search(r"(?i)old lio tweaks|\$j\.app -ne 'Lio Tweaks Optimizer'|Undo the OLD Lio Tweaks|old Lio Tweaks version|USED THE OLD LIO TWEAKS|LioTweaks-v1\.ps1 is the original Lio Tweaks", l)]
    check(f"{fname}: no old brand left except the old-version undo and the update-check ID", len(lio) == len(allowed), [l.strip()[:90] for l in lio if l not in allowed][:3])
    check(f"{fname}: launcher runs only the app inside the package", re.search(r'-File "%~dp0app\\LioApp\.ps1"', norm(data["Void Gaming Tweaks.bat"])) is not None)
    if fname == "Void-Optimizer.zip":
        tmp = pathlib.Path(tempfile.mkdtemp())
        for n in ("app/LioApp.ps1", "app/LioEngine.ps1", "Extras/LioTweaks-v1.ps1"):
            p = tmp / n.replace("/", "_"); p.write_bytes(data[n]); ps_files.append(str(p))

checker = pathlib.Path(tempfile.mkdtemp()) / "check.ps1"
checker.write_text("$t=0; $s=0; foreach($f in $args){ $e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile($f,[ref]$null,[ref]$e); $t+=@($e).Count; "
                   "$s+=@(Invoke-ScriptAnalyzer $f -Settings @{Rules=@{PSUseCompatibleSyntax=@{Enable=$true;TargetVersions=@('5.1')}}} -IncludeRule PSUseCompatibleSyntax).Count }; \"$t $s\"")
r = subprocess.run(["pwsh", "-NoProfile", "-File", str(checker)] + ps_files, capture_output=True, text=True)
parts = r.stdout.split()
check("packaged PowerShell files parse with 0 errors and 0 PowerShell 5.1 syntax findings", parts == ["0", "0"], r.stdout + r.stderr[-300:])
src = (REPO / "netlify/lib/downloads-data.mjs").read_text()
check("downloads still paused: the server's download list is empty", "export const DOWNLOADS = {};" in src and "export const INSTALLERS = {};" in src)
b = (REPO / "tools/build_void_packs.py").read_text()
code = b.split('"""', 2)[2]
check("the builder never reads the archive of unsafe packages", "archive" not in code.lower())
print(f"\n{len(fails)} failed"); sys.exit(1 if fails else 0)
