#!/usr/bin/env python3
"""Build an ISOLATED test copy of the Lio Tweaks site for preview testing.

What it does
  1. Reads preview.config.json (git-ignored) with TEST values only:
       - a Supabase TEST project URL + its publishable (anon) key
       - Stripe TEST-mode payment links (https://buy.stripe.com/test_...)
  2. Refuses to build if anything looks like production or like a secret.
  3. Copies public/ to preview-build/ (git-ignored) and swaps the test values
     into the COPY of config.js and products.json. The committed files in
     public/ are never written to.
  4. Adds a "TEST SITE" banner and no-index tags to the copy.
  5. Scans the finished copy (and the server functions) again for production
     values or secrets, and deletes the copy if anything is found.

It never deploys, never touches Netlify settings and never runs SQL.

Usage
  python tools/make_preview.py                 # build preview-build/
  python tools/make_preview.py --check-only    # only run the safety checks
  python tools/make_preview.py --config other.json --out /tmp/preview-build-x
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import pathlib
import re
import shutil
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
PUBLIC = ROOT / "public"
FUNCTION_DIRS = [ROOT / "netlify" / "functions", ROOT / "netlify" / "lib"]
DEFAULT_CONFIG = ROOT / "preview.config.json"
DEFAULT_OUT = ROOT / "preview-build"
MARKER = ".lio-preview-build"          # only folders with this file are ever deleted
# Store products that can be put on (test) sale in a preview: everything listed except retired / in-development.
def sellable_ids() -> list[str]:
    products = json.loads((PUBLIC / "products.json").read_text(encoding="utf-8"))
    return [p["id"] for p in products if p.get("status") not in ("retired", "in-development")]
ALLOWED_KEYS = {"supabaseUrl", "supabaseKey", "stripePaymentLink", "paymentLinks"}
# The live Supabase project. Also read from public/assets/js/config.js at run time.
KNOWN_PROD_SUPABASE_REF = "hbyqplzdzkuiibhaofcg"
# The live Pro Payment Link. It is no longer in config.js (new checkout is closed on the live site),
# so it is listed here and still refused like every other production value.
KNOWN_PROD_PRO_LINK = "https://buy.stripe.com/bJe3cv2tW2nG8dfeHH0Jq01"

# Anything that must NEVER appear in a file a browser can download
SECRET_PATTERNS = [
    (re.compile(r"\bsk_(live|test)_[A-Za-z0-9]{6,}"), "Stripe secret key (sk_...)"),
    (re.compile(r"\brk_(live|test)_[A-Za-z0-9]{6,}"), "Stripe restricted key (rk_...)"),
    (re.compile(r"\bwhsec_[A-Za-z0-9]{6,}"), "Stripe webhook secret (whsec_...)"),
    (re.compile(r"\bsb_secret_[A-Za-z0-9_\-]{6,}"), "Supabase secret key (sb_secret_...)"),
]
# (Real Supabase admin keys are caught by their format: sb_secret_... above, or a JWT whose role isn't "anon" below.
#  The bare words "service_role" appear harmlessly in code comments and env-variable names.)
LIVE_STRIPE_LINK = re.compile(r"https://buy\.stripe\.com/(?!test_)[A-Za-z0-9]+")
TEST_STRIPE_LINK = re.compile(r"^https://buy\.stripe\.com/test_[A-Za-z0-9]{6,}$")
SUPABASE_URL = re.compile(r"^https://([a-z0-9]{20})\.supabase\.co/?$")
JWT = re.compile(r"\beyJ[A-Za-z0-9_\-]{8,}\.([A-Za-z0-9_\-]{8,})\.[A-Za-z0-9_\-]{8,}")
PLACEHOLDER = re.compile(r"YOUR_|REPLACE_|EXAMPLE_|<[^>]+>")


class Refused(Exception):
    """A safety check failed — nothing is built."""


# ---------------------------------------------------------------- production values
def production_values() -> dict:
    """Read the live values from the committed site files (read-only)."""
    cfg = (PUBLIC / "assets" / "js" / "config.js").read_text(encoding="utf-8")
    def grab(key):
        m = re.search(key + r'\s*:\s*"([^"]*)"', cfg)
        return m.group(1) if m else ""
    url = grab("supabaseUrl")
    m = SUPABASE_URL.match(url)
    refs = {KNOWN_PROD_SUPABASE_REF} | ({m.group(1)} if m else set())
    products = json.loads((PUBLIC / "products.json").read_text(encoding="utf-8"))
    links = {p["paymentLink"] for p in products if p.get("paymentLink")}
    links |= {l for p in products for l in (p.get("previousPaymentLinks") or [])}   # links that used to sell a product
    links.add(KNOWN_PROD_PRO_LINK)
    if grab("stripePaymentLink"):
        links.add(grab("stripePaymentLink"))
    keys = {grab("supabaseKey")} - {""}
    return {"refs": refs, "keys": keys, "links": links, "url": url}


def jwt_payload(token: str) -> dict:
    try:
        part = token.split(".")[1]
        return json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))
    except Exception:
        return {}


# ---------------------------------------------------------------- checks
def find_secrets(text: str) -> list[str]:
    found = [why for pat, why in SECRET_PATTERNS if pat.search(text)]
    for m in JWT.finditer(text):
        role = jwt_payload(m.group(0)).get("role")
        if role and role != "anon":
            found.append(f"a Supabase key with role '{role}' (only 'anon' is allowed in a browser)")
    return found


def validate_config(cfg: dict, prod: dict) -> list[str]:
    """Returns a list of human-readable problems. Empty list = safe."""
    problems: list[str] = []
    raw = json.dumps(cfg)
    if not isinstance(cfg, dict):
        return ["The config must be a JSON object."]
    unknown = set(cfg) - ALLOWED_KEYS
    if unknown:
        problems.append(f"Unknown settings {sorted(unknown)} — only {sorted(ALLOWED_KEYS)} are allowed (secret keys never go in this file).")
    for why in find_secrets(raw):
        problems.append(f"Found {why} in the config. Secret keys belong only in the TEST Netlify project's environment variables.")
    if PLACEHOLDER.search(raw):
        problems.append("The config still has placeholder text (YOUR / REPLACE / EXAMPLE). Fill in your real TEST values.")

    url = str(cfg.get("supabaseUrl", ""))
    m = SUPABASE_URL.match(url)
    ref = m.group(1) if m else None
    if not m:
        problems.append("supabaseUrl must look like https://<20-letter project id>.supabase.co")
    elif ref in prod["refs"]:
        problems.append(f"supabaseUrl is the PRODUCTION Supabase project ({ref}). Use your separate test project.")

    key = str(cfg.get("supabaseKey", ""))
    if not key:
        problems.append("supabaseKey is missing.")
    elif key in prod["keys"]:
        problems.append("supabaseKey is the PRODUCTION publishable key. Use the test project's key.")
    elif key.startswith("sb_secret_"):
        pass  # already reported by find_secrets
    elif key.startswith("sb_publishable_"):
        pass
    elif key.startswith("eyJ"):
        payload = jwt_payload(key)
        if payload.get("role") != "anon":
            problems.append("supabaseKey must be the anon / publishable key, not an admin key.")
        if payload.get("ref") and ref and payload.get("ref") != ref:
            problems.append(f"supabaseKey belongs to a different Supabase project ({payload.get('ref')}) than supabaseUrl ({ref}).")
        if payload.get("ref") in prod["refs"]:
            problems.append("supabaseKey belongs to the PRODUCTION Supabase project.")
    else:
        problems.append("supabaseKey must be a publishable key (sb_publishable_...) or the legacy anon key (eyJ...).")

    links = {"stripePaymentLink (Pro)": cfg.get("stripePaymentLink")}
    pl = cfg.get("paymentLinks", {})
    ids = sellable_ids()
    if not isinstance(pl, dict):
        problems.append(f"paymentLinks must map product IDs to test links. Products you can test: {', '.join(ids)}.")
        pl = {}
    extra = set(pl) - set(ids)
    if extra:
        problems.append(f"paymentLinks has unknown or not-sellable products {sorted(extra)}. Products you can test: {', '.join(ids)}.")
    for pid in ids:
        if pid in pl:
            links[f"paymentLinks.{pid}"] = pl.get(pid)
    for name, link in links.items():
        link = "" if link is None else str(link)
        if not link:
            problems.append(f"{name} is missing.")
        elif link in prod["links"]:
            problems.append(f"{name} is a PRODUCTION (live) Stripe payment link.")
        elif LIVE_STRIPE_LINK.match(link):
            problems.append(f"{name} is a LIVE Stripe link. Test-mode links start with https://buy.stripe.com/test_")
        elif not TEST_STRIPE_LINK.match(link):
            problems.append(f"{name} must be a Stripe test-mode payment link (https://buy.stripe.com/test_...).")
    test_links = [str(v) for v in links.values() if v]
    if len(set(test_links)) != len(test_links):
        problems.append("Two products use the same payment link — each product needs its own test link.")
    return problems


def scan_tree(folder: pathlib.Path, prod: dict, label: str) -> list[str]:
    """Look through every text file for production values, live links or secrets."""
    problems = []
    for f in sorted(folder.rglob("*")):
        if not f.is_file() or f.name == MARKER:
            continue
        if f.suffix.lower() not in {".html", ".js", ".mjs", ".json", ".css", ".txt", ".md", ""} and f.name != "_headers":
            continue
        if f.name == "downloads-data.mjs":      # base64 zip data of the PC packs; contains no site config
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        rel = f"{label}/{f.relative_to(folder).as_posix()}"
        for ref in prod["refs"]:
            if ref in text:
                problems.append(f"{rel}: contains the PRODUCTION Supabase project id")
        for key in prod["keys"]:
            if key in text:
                problems.append(f"{rel}: contains the PRODUCTION publishable key")
        for link in prod["links"]:
            if link in text:
                problems.append(f"{rel}: contains a PRODUCTION Stripe payment link")
        if LIVE_STRIPE_LINK.search(text):
            problems.append(f"{rel}: contains a live Stripe link ({LIVE_STRIPE_LINK.search(text).group(0)[:40]}…)")
        for why in find_secrets(text):
            problems.append(f"{rel}: contains {why}")
    return problems


# ---------------------------------------------------------------- build steps
def safe_out_dir(out: pathlib.Path) -> pathlib.Path:
    out = out.resolve()
    inside_repo = ROOT in out.parents
    inside_tmp = pathlib.Path(tempfile.gettempdir()).resolve() in out.parents
    if not out.name.startswith("preview-build") or not (inside_repo or inside_tmp):
        raise Refused(f"Output folder must be named preview-build… and sit inside the repo or the temp folder (got {out}).")
    if out == PUBLIC or PUBLIC in out.parents or out in PUBLIC.parents:
        raise Refused("Output folder can't be inside or above public/.")
    return out


def clear_out(out: pathlib.Path) -> None:
    """Delete a previous preview build — only if it carries our marker file."""
    if not out.exists():
        return
    if not (out / MARKER).exists():
        if any(out.iterdir()):
            raise Refused(f"{out} exists but wasn't made by this script (no {MARKER} file). Not touching it.")
        out.rmdir()
        return
    shutil.rmtree(out)


def replace_once(text: str, key: str, value: str) -> str:
    pat = re.compile(r'(' + key + r'\s*:\s*)"[^"]*"')
    new, n = pat.subn(lambda m: m.group(1) + json.dumps(value), text)
    if n != 1:
        raise Refused(f"config.js: expected exactly one '{key}' setting, found {n}. The site layout changed — update make_preview.py.")
    return new


BANNER = ('<div id="lioPreviewBanner" role="alert" style="position:sticky;top:0;z-index:9999;background:#b00020;color:#fff;'
          'font:700 14px/1.4 Arial,sans-serif;text-align:center;padding:8px 12px">TEST SITE — not the real Lio Tweaks. '
          'Payments are Stripe TEST mode (use card 4242 4242 4242 4242) and accounts are a separate test database.</div>')


def build(cfg: dict, out: pathlib.Path) -> list[str]:
    shutil.copytree(PUBLIC, out)
    (out / MARKER).write_text("Made by tools/make_preview.py. Safe to delete.\n", encoding="utf-8")
    changed = []

    cpath = out / "assets" / "js" / "config.js"
    c = cpath.read_text(encoding="utf-8")
    c = replace_once(c, "supabaseUrl", cfg["supabaseUrl"].rstrip("/"))
    c = replace_once(c, "supabaseKey", cfg["supabaseKey"])
    c = replace_once(c, "stripePaymentLink", cfg["stripePaymentLink"])
    # The TEST copy may run checkout (Stripe TEST mode only); the live site keeps checkoutOpen: false
    c, n = re.subn(r'(checkoutOpen\s*:\s*)false\b', r'\1true', c)
    if n != 1:
        raise Refused("config.js: expected exactly one 'checkoutOpen: false' setting. The site layout changed — update make_preview.py.")
    cpath.write_text(c, encoding="utf-8"); changed.append("assets/js/config.js")

    ppath = out / "products.json"
    products = json.loads(ppath.read_text(encoding="utf-8"))
    tl = cfg.get("paymentLinks") or {}
    for p in products:
        # Products given a TEST link go on (test) sale in this copy; every other product can't be bought.
        p["paymentLink"] = tl.get(p["id"], "")
        if p["id"] in tl:
            p["status"] = "on-sale"
        p.pop("previousPaymentLinks", None)   # live links never go into the copy
    ppath.write_text(json.dumps(products, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"); changed.append("products.json")

    ipath = out / "index.html"
    h = ipath.read_text(encoding="utf-8")
    if h.count("<body>") != 1 or h.count('<meta name="viewport"') != 1:
        raise Refused("index.html layout changed (body/viewport tag). Update make_preview.py.")
    h = h.replace("<title>", "<title>[TEST] ", 1)
    h = re.sub(r'(<meta name="viewport"[^>]*>)', r'\1\n<meta name="robots" content="noindex, nofollow">', h, count=1)
    h = h.replace("<body>", "<body>\n" + BANNER, 1)
    ipath.write_text(h, encoding="utf-8"); changed.append("index.html")

    (out / "_headers").write_text("/*\n  X-Robots-Tag: noindex, nofollow\n", encoding="utf-8"); changed.append("_headers (new)")
    return changed


def tree_hash(folder: pathlib.Path) -> str:
    h = hashlib.sha256()
    for f in sorted(folder.rglob("*")):
        if f.is_file():
            h.update(f.relative_to(folder).as_posix().encode()); h.update(f.read_bytes())
    return h.hexdigest()


# ---------------------------------------------------------------- main
def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Build an isolated TEST copy of the site (never deploys).")
    ap.add_argument("--config", default=str(DEFAULT_CONFIG))
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--check-only", action="store_true", help="run the safety checks without building")
    a = ap.parse_args(argv)
    out = None
    try:
        # Netlify sets CONTEXT during builds. A test copy must never become the live site.
        if os.environ.get("CONTEXT", "").strip().lower() == "production":
            raise Refused("This is a PRODUCTION build on Netlify. Test copies are only built for the store-test branch deploy.")
        out = safe_out_dir(pathlib.Path(a.out))
        clear_out(out)          # never leave an old, possibly-unsafe build lying around
        cfg_path = pathlib.Path(a.config)
        if not cfg_path.exists():
            raise Refused(f"{cfg_path} not found. Copy preview.config.example.json to preview.config.json and fill in your TEST values.")
        try:
            cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as e:
            raise Refused(f"{cfg_path} isn't valid JSON: {e}")
        prod = production_values()
        problems = validate_config(cfg, prod)
        problems += scan_tree(FUNCTION_DIRS[0], prod, "netlify/functions") + scan_tree(FUNCTION_DIRS[1], prod, "netlify/lib")
        if problems:
            raise Refused("\n".join(" - " + p for p in problems))
        print("Safety checks on the config and server functions: passed")
        if a.check_only:
            print("Check only — nothing was built.")
            return 0
        before = tree_hash(PUBLIC)
        changed = build(cfg, out)
        problems = scan_tree(out, prod, out.name)
        if tree_hash(PUBLIC) != before:
            problems.append("public/ changed during the build — this must never happen.")
        if problems:
            shutil.rmtree(out, ignore_errors=True)
            raise Refused("The finished copy failed the final scan (it has been deleted):\n" + "\n".join(" - " + p for p in problems))
        ref = SUPABASE_URL.match(cfg["supabaseUrl"]).group(1)
        print("Final scan of the built copy: passed (no production values, live links or secrets)")
        print(f"\nBuilt {out}")
        print(f"  Supabase TEST project: {ref}")
        print("  Stripe: test-mode payment links only")
        print("  Changed in the copy: " + ", ".join(changed))
        print("  public/ was not modified.")
        print("\nThis script never deploys. On Netlify it runs only for the store-test branch deploy (see netlify.toml);\n"
              "the live site (main, production) never uses it.")
        return 0
    except Refused as e:
        if out is not None and out.exists() and (out / MARKER).exists():
            shutil.rmtree(out, ignore_errors=True)
        print("REFUSED — nothing was built.\n" + str(e), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
