"""Scan EVERY downloadable package on this branch for code that can change a display mode.
Looks inside: the zips and installers embedded in netlify/lib/downloads-data.mjs (what /api/download serves),
and every file in packs-src/dist. Installers (.exe, NSIS) are unpacked with 7z. Read-only: changes nothing.
Run from the repo root:  python3 packs-src/tests/void/scan_downloads.py      (needs: 7z for installers)
Exit 1 if any package contains display-changing code or can't be inspected."""
import base64, io, json, pathlib, re, shutil, subprocess, sys, tempfile, zipfile

REPO = pathlib.Path(__file__).resolve().parents[3]
PATTERN = re.compile(rb"SetFrequency|ChangeDisplaySettings|DM_DISPLAYFREQUENCY|CDS_UPDATEREGISTRY|Set-LioDisplayHz")
SEVENZ = shutil.which("7z")
rows, bad = [], 0

def inspect(name, data):
    """Return (files inspected, list of files with display-changing code) or raise."""
    hits, n = [], 0
    if name.endswith(".zip"):
        z = zipfile.ZipFile(io.BytesIO(data))
        for f in z.namelist():
            n += 1
            if PATTERN.search(z.read(f)): hits.append(f)
    elif name.endswith(".exe"):
        if not SEVENZ: raise RuntimeError("7z not installed, installer can't be unpacked")
        with tempfile.TemporaryDirectory() as d:
            exe = pathlib.Path(d) / "pkg.exe"; exe.write_bytes(data); out = pathlib.Path(d) / "x"
            r = subprocess.run([SEVENZ, "x", "-y", f"-o{out}", str(exe)], capture_output=True, text=True)
            if r.returncode: raise RuntimeError("7z could not unpack: " + r.stderr[-200:])
            for f in out.rglob("*"):
                if f.is_file():
                    n += 1
                    if PATTERN.search(f.read_bytes()): hits.append(str(f.relative_to(out)))
            if n == 0: raise RuntimeError("installer unpacked to nothing")
    else:
        n = 1
        if PATTERN.search(data): hits.append(name)
    return n, hits

def report(where, name, data):
    global bad
    try:
        n, hits = inspect(name, data)
        state = "UNSAFE" if hits else "clean"
        if hits: bad += 1
        rows.append((where, name, n, state, ", ".join(hits[:3])))
    except Exception as e:
        bad += 1; rows.append((where, name, 0, "NOT INSPECTED", str(e)))

src = (REPO / "netlify/lib/downloads-data.mjs").read_text()
for block in ("DOWNLOADS", "INSTALLERS"):
    m = re.search(r"export const %s = (\{.*?\n\});" % block, src, re.S)
    if not m: continue
    for key, v in json.loads(m.group(1)).items():
        report(f"server {block.lower()}[{key}]", v["filename"], base64.b64decode(v["base64"]))
for f in sorted((REPO / "packs-src/dist").glob("*")):
    if f.suffix in (".zip", ".exe"): report("packs-src/dist", f.name, f.read_bytes())
# any zip or installer anywhere the site publishes (public/) or bundles into server code (netlify/)
for top in ("public", "netlify"):
    for f in sorted((REPO / top).rglob("*")):
        if f.is_file() and f.suffix.lower() in (".zip", ".exe", ".msi"): report(top + "/", str(f.relative_to(REPO)), f.read_bytes())
# extra paths given on the command line (e.g. a built test copy of the site)
for extra in sys.argv[1:]:
    for f in sorted(pathlib.Path(extra).rglob("*")):
        if f.is_file() and f.suffix.lower() in (".zip", ".exe", ".msi"): report(extra, str(f), f.read_bytes())
        if f.is_file() and f.name == "downloads-data.mjs":
            t = f.read_text()
            for block in ("DOWNLOADS", "INSTALLERS"):
                m = re.search(r"export const %s = (\{.*?\n\});" % block, t, re.S)
                if m:
                    for key, v in json.loads(m.group(1)).items(): report(f"{extra} {block.lower()}[{key}]", v["filename"], base64.b64decode(v["base64"]))

# the archive of removed packages must never sit where the site serves or bundles files
arch = [d for d in REPO.rglob("*UNSAFE*DO-NOT-SERVE*") if d.is_dir()]
for d in arch:
    rel = d.relative_to(REPO).parts[0]
    ok = rel not in ("public", "netlify")
    print(f"  {'ok' if ok else 'FAIL':13} archive {d.relative_to(REPO)} is outside public/ and netlify/")
    if not ok: bad += 1
served = re.search(r"export const DOWNLOADS = \{\s*\};", src) and re.search(r"export const INSTALLERS = \{\s*\};", src)
if served: print("  note          the server's download list is empty: downloads are paused on this branch (PAUSED = " + (re.search(r"export const PAUSED = (\[[^\]]*\])", src) or [None, "none"])[1] + ")")
w = max(len(r[0]) for r in rows) if rows else 10
for r in rows:
    print(f"  {r[3]:13} {r[0]:<{w}}  {r[1]}  ({r[2]} files inside){'  -> ' + r[4] if r[4] else ''}")
print(f"\n{len(rows)} downloadable packages found and scanned, {bad} problems (unsafe, not inspected, or archive in the wrong place)")
sys.exit(1 if bad else 0)
