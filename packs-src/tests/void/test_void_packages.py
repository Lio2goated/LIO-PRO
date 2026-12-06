"""Checks the four Void Gaming Tweaks packages in packs-src/dist (built by tools/build_void_packs.py).
Run from the repo root:  python3 packs-src/tests/void/test_void_packages.py      (needs pwsh for the parse check)
Read-only. Reads the archived old packages only to prove the version 1 undo file is unchanged.

Since the 2026-12-06 safety remediation the source in packs-src (engine, app, version 1 undo script) is newer than the
packages. The packages are NOT rebuilt until that change is reviewed and approved, so these checks describe the
packages as they are: built from commit d8cd118, with the four recorded SHA-256 values. When the rebuild is approved,
the expected source moves to the remediation commit and the byte-identical version 1 check is dropped (decision D3)."""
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
BUILT_FROM = "d8cd118"   # the commit the current packages were built from (not rebuilt since)
PINNED = {"Void-Optimizer.zip": "877df678531e6c0fbc5ad0b2a50523b4f9487583508e5746e269f16c4cb503e9",
          "Void-FPS-Boost.zip": "009ef6644ac75df8b260808222d744d78791e0e5832cf45e31d86edb4bdff6dc",
          "Void-Zero-Delay.zip": "d09400e6f811f906c37059bbee8ae3f2763a6ced79f969a55785979e972b098b",
          "Void-Ping-Reducer.zip": "99ef1776f3f4d44d7cb6553456fc5137770069a92a22751f38d57f69c0131c68"}
git_show = lambda path: subprocess.run(["git", "-C", str(REPO), "show", f"{BUILT_FROM}:{path}"], capture_output=True, check=True).stdout
v1_built = git_show("packs-src/scripts/LioTweaks-v1.ps1")
old_zip = next((REPO / "archive").glob("UNSAFE-*/Lio-Ultimate-Tweaks.zip.unsafe"), None)
v1_previous = None
if old_zip:
    oz = zipfile.ZipFile(old_zip); v1_previous = next(oz.read(n) for n in oz.namelist() if n.endswith("Extras/LioTweaks-v1.ps1"))

ps_files = []
for fname, (folder, pack, sets, key) in EXPECT.items():
    b = (DIST / fname).read_bytes()
    mp = next(p for p in man["packages"] if p["file"] == fname)
    check(f"{fname}: not rebuilt - SHA-256 is still the recorded value", sha(b) == PINNED[fname], sha(b))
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
    check(f"{fname}: version 1 undo script = the {BUILT_FROM} source the package was built from", norm(data["Extras/LioTweaks-v1.ps1"]) == v1_built.decode("utf-8-sig").replace("\r\n", "\n"))
    if v1_previous is not None:   # true for these packages; no longer required for the rebuild (decision D3)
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

# ---- The old Lio builder is retired and cannot generate old packages ----
def snapshot():
    out = {}
    for d in ("packs-src/dist", "netlify/lib", "public/download", "public"):
        for f in sorted((REPO / d).glob("*")):
            if f.is_file(): out[str(f.relative_to(REPO))] = sha(f.read_bytes())
    return out
before = snapshot()
stub = REPO / "tools/build_packs.py"
r = subprocess.run([sys.executable, str(stub)], capture_output=True, text=True, cwd=REPO)
check("old builder tools/build_packs.py is a stub: exits 2 and says it is retired", r.returncode == 2 and "RETIRED" in r.stderr and "build_void_packs.py" in r.stderr, (r.returncode, r.stderr[:200]))
stub_code = stub.read_text()
check("the stub contains no code that zips, writes or reads package sources", not re.search(r"zipfile|open\(|write_|\.write\(|shutil|base64|packs-src/app", stub_code.split('"""', 2)[2]))
RET = REPO / "archive/RETIRED-old-Lio-builder-DO-NOT-RUN-2026-12-06"
ret = RET / "build_packs.py.retired"
r2 = subprocess.run([sys.executable, str(ret)], capture_output=True, text=True, cwd=REPO)
check("archived old builder stops immediately if run (exit 1, retired message)", r2.returncode == 1 and "RETIRED" in r2.stderr, (r2.returncode, r2.stderr[-200:]))
rt = ret.read_text(); first_code = rt.split('"""', 2)[2].lstrip().splitlines()[0]
check("the archived builder's first statement is the refuse-to-run guard", first_code.startswith("raise SystemExit(\"RETIRED"))
orig_sha = re.search(r"Original SHA-256 ([0-9a-f]{64})", (RET / "README.txt").read_text()).group(1)
guard_line = [l for l in rt.splitlines(keepends=True) if "# guard added when retired" in l]
restored = rt.replace(guard_line[0] + "\n", "", 1) if len(guard_line) == 1 else ""
check("the archived builder is the original plus only the guard line", sha(restored.encode()) == orig_sha, f"{len(guard_line)} guard lines")
check("running both old builders changed no file in packs-src/dist, netlify/lib, public/download or public/", snapshot() == before)
check("archive of the retired builder is outside public/ and netlify/", RET.is_dir() and not (REPO / "public/archive").exists())
check("no other tool or test calls the old builder", not [str(f.relative_to(REPO)) for f in list((REPO / "tools").glob("*.py")) + list((REPO / "packs-src/tests").rglob("*.py")) + list((REPO / ".github").rglob("*.yml"))
      if f.name not in ("build_packs.py", "test_void_packages.py") and re.search(r"tools/build_packs\.py|import build_packs", f.read_text(errors="ignore"))])

# ---- windows-test.yml uses the Void packages ----
wf = (REPO / ".github/workflows/windows-test.yml").read_text()
check("windows-test.yml uses the four Void zip names", all(n in wf for n in EXPECT) and all(EXPECT[n][0] in wf for n in EXPECT))
check("windows-test.yml has no old Lio package, installer or launcher names", not re.search(r"Lio-Ultimate-Tweaks|Lio-FPS-Boost|Input-Delay-Pack|Lio-Ping-Reducer|Lio Tweaks Optimizer\.bat|Uninstall\.exe|liotweaks://|\.exe /S", wf))
check("windows-test.yml is read-only (contents: read, no write permission, never pushes)", re.search(r"(?m)^permissions:\n  contents: read$", wf) is not None and "write" not in wf.split("jobs:")[0] and not re.search(r"git (push|commit)", wf))
check("windows-test.yml checks package fingerprints against void-packages.json and SHA256SUMS.txt", "void-packages.json" in wf and "packs-src/dist/SHA256SUMS.txt" in wf)
check("windows-test.yml uses no secrets or tokens, has no deploy/publish/release steps, no extra triggers", not re.search(r"(?i)secrets\.|github\.token|GITHUB_TOKEN|pull_request|schedule:|workflow_run|environment:|netlify deploy|gh release|gh api|softprops|deploy|Invoke-WebRequest|curl |wget ", wf) and re.search(r"(?m)^on:\n  workflow_dispatch:\n  push:\n    branches: \[void-rebuild\]$", wf) is not None)
check("windows-test.yml checkout does not keep the token on the test machine", "persist-credentials: false" in wf)
check("windows-test.yml refuses to run if downloads are not paused", "downloads-data.mjs is not in the paused state" in wf)

# Rebuild pending: the remediated source is not in any package yet (expected until the rebuild is approved)
pending = [f for f in ("packs-src/app/LioEngine.ps1", "packs-src/app/LioApp.ps1", "packs-src/scripts/LioTweaks-v1.ps1")
           if (REPO / f).read_bytes().decode("utf-8-sig").replace("\r\n", "\n") != git_show(f).decode("utf-8-sig").replace("\r\n", "\n")]
print(f"  note  REBUILD PENDING (not a failure): {len(pending)} source file(s) changed since {BUILT_FROM} and are not in the packages yet: {', '.join(pending) or 'none'}")

print(f"\n{len(fails)} failed"); sys.exit(1 if fails else 0)

