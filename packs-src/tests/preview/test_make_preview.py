#!/usr/bin/env python3
"""Tests for tools/make_preview.py.   Run:  python3 packs-src/tests/preview/test_make_preview.py

Every test uses throw-away configs and output folders in the system temp folder.
Nothing is deployed and the real public/ folder is checked to be unchanged.
"""
import base64, hashlib, http.server, importlib.util, json, os, pathlib, re, shutil, subprocess, sys, tempfile, threading, unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
SCRIPT = ROOT / "tools" / "make_preview.py"
spec = importlib.util.spec_from_file_location("make_preview", SCRIPT)
mp = importlib.util.module_from_spec(spec); spec.loader.exec_module(mp)
PROD = mp.production_values()
TEST_REF = "abcdefghijklmnopqrst"


def jwt(payload):
    enc = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
    return f"{enc({'alg': 'HS256', 'typ': 'JWT'})}.{enc(payload)}.c2lnbmF0dXJlc2lnbmF0dXJl"


def good():
    return {
        "supabaseUrl": f"https://{TEST_REF}.supabase.co",
        "supabaseKey": "sb_publishable_TestKeyAbc123def456",
        "stripePaymentLink": "https://buy.stripe.com/test_PROlink0001",
        "paymentLinks": {"fps": "https://buy.stripe.com/test_FPSlink0001", "aim": "https://buy.stripe.com/test_AIMlink0001",
                         "network": "https://buy.stripe.com/test_NETlink0001", "bundle": "https://buy.stripe.com/test_ULTlink0001"},
    }


def tree_hash(folder):
    h = hashlib.sha256()
    for f in sorted(folder.rglob("*")):
        if f.is_file(): h.update(f.relative_to(folder).as_posix().encode()); h.update(f.read_bytes())
    return h.hexdigest()


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp(prefix="lio-preview-test-"))
        self.out = self.tmp / "preview-build"
        self.public_before = tree_hash(ROOT / "public")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)
        self.assertEqual(tree_hash(ROOT / "public"), self.public_before, "public/ must never change")

    def run_script(self, cfg, *extra, out=None):
        path = self.tmp / "cfg.json"
        path.write_text(cfg if isinstance(cfg, str) else json.dumps(cfg))
        r = subprocess.run([sys.executable, str(SCRIPT), "--config", str(path), "--out", str(out or self.out), *extra], capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr

    def refused(self, cfg, needle):
        code, text = self.run_script(cfg)
        self.assertEqual(code, 2, text)
        self.assertIn("REFUSED", text)
        self.assertIn(needle.lower(), text.lower())
        self.assertFalse(self.out.exists(), "nothing may be built when refused")


class GoodBuild(Base):
    def test_builds_with_test_values_only(self):
        code, text = self.run_script(good())
        self.assertEqual(code, 0, text)
        self.assertIn("This script never deploys", text)
        cfg = (self.out / "assets/js/config.js").read_text()
        self.assertIn(f'"https://{TEST_REF}.supabase.co"', cfg)
        self.assertIn('"sb_publishable_TestKeyAbc123def456"', cfg)
        self.assertIn('"https://buy.stripe.com/test_PROlink0001"', cfg)
        built = json.loads((self.out / "products.json").read_text())
        prods = {p["id"]: p["paymentLink"] for p in built if p["paymentLink"]}
        self.assertEqual(prods, good()["paymentLinks"])
        self.assertTrue(all(p["status"] == "on-sale" for p in built if p["id"] in good()["paymentLinks"]))
        self.assertTrue(all(p["status"] != "on-sale" and not p["paymentLink"] for p in built if p["id"] not in good()["paymentLinks"]))
        self.assertFalse(any("previousPaymentLinks" in p for p in built), "live links of earlier products must not be in the copy")
        everything = "".join(f.read_text(errors="replace") for f in self.out.rglob("*") if f.is_file() and f.suffix in {".js", ".json", ".html"})
        for ref in PROD["refs"]: self.assertNotIn(ref, everything)
        for link in PROD["links"]: self.assertNotIn(link, everything)
        for key in PROD["keys"]: self.assertNotIn(key, everything)

    def test_test_site_banner_and_noindex(self):
        self.run_script(good())
        h = (self.out / "index.html").read_text()
        self.assertIn('id="lioPreviewBanner"', h)
        self.assertIn('<meta name="robots" content="noindex, nofollow">', h)
        self.assertIn("<title>[TEST] ", h)
        self.assertIn("X-Robots-Tag: noindex", (self.out / "_headers").read_text())

    def test_only_expected_files_differ_from_public(self):
        self.run_script(good())
        diff = []
        for f in (ROOT / "public").rglob("*"):
            if f.is_file():
                g = self.out / f.relative_to(ROOT / "public")
                if g.read_bytes() != f.read_bytes(): diff.append(f.relative_to(ROOT / "public").as_posix())
        self.assertEqual(sorted(diff), ["assets/js/config.js", "index.html", "products.json"])
        extra = {p.relative_to(self.out).as_posix() for p in self.out.rglob("*") if p.is_file()} - \
                {p.relative_to(ROOT / "public").as_posix() for p in (ROOT / "public").rglob("*") if p.is_file()}
        self.assertEqual(extra, {"_headers", mp.MARKER})

    def test_legacy_anon_jwt_key_for_same_project_is_accepted(self):
        c = good(); c["supabaseKey"] = jwt({"role": "anon", "ref": TEST_REF})
        code, text = self.run_script(c); self.assertEqual(code, 0, text)

    def test_rebuild_replaces_previous_build(self):
        self.run_script(good()); (self.out / "stale.txt").write_text("old")
        code, text = self.run_script(good()); self.assertEqual(code, 0, text)
        self.assertFalse((self.out / "stale.txt").exists())

    def test_check_only_builds_nothing(self):
        code, text = self.run_script(good(), "--check-only")
        self.assertEqual(code, 0, text); self.assertIn("nothing was built", text.lower()); self.assertFalse(self.out.exists())


class Refusals(Base):
    def test_production_supabase_url(self):
        c = good(); c["supabaseUrl"] = PROD["url"]; self.refused(c, "PRODUCTION Supabase project")

    def test_production_publishable_key(self):
        c = good(); c["supabaseKey"] = next(iter(PROD["keys"])); self.refused(c, "PRODUCTION publishable key")

    def test_supabase_secret_key(self):
        c = good(); c["supabaseKey"] = "sb_secret_abcdef1234567890"; self.refused(c, "Supabase secret key")

    def test_service_role_jwt(self):
        c = good(); c["supabaseKey"] = jwt({"role": "service_role", "ref": TEST_REF}); self.refused(c, "role 'service_role'")

    def test_anon_key_from_another_project(self):
        c = good(); c["supabaseKey"] = jwt({"role": "anon", "ref": "zzzzzzzzzzzzzzzzzzzz"}); self.refused(c, "different Supabase project")

    def test_anon_key_from_production_project(self):
        c = good(); c["supabaseKey"] = jwt({"role": "anon", "ref": mp.KNOWN_PROD_SUPABASE_REF}); self.refused(c, "PRODUCTION Supabase project")

    def test_each_production_payment_link(self):
        for link in sorted(PROD["links"]):
            with self.subTest(link=link):
                c = good(); c["paymentLinks"]["bundle"] = link; self.refused(c, "PRODUCTION (live) Stripe payment link")

    def test_production_pro_link(self):
        c = good(); c["stripePaymentLink"] = "https://buy.stripe.com/bJe3cv2tW2nG8dfeHH0Jq01"; self.refused(c, "PRODUCTION (live)")

    def test_unknown_live_link(self):
        c = good(); c["paymentLinks"]["fps"] = "https://buy.stripe.com/aBcDeF123456"; self.refused(c, "LIVE Stripe link")

    def test_non_stripe_link(self):
        c = good(); c["paymentLinks"]["fps"] = "https://evil.example/test_abcdef"; self.refused(c, "test-mode payment link")

    def test_stripe_secret_keys_anywhere(self):
        for secret in ["sk_live_abc123456789", "sk_test_abc123456789", "rk_live_abc123456789", "whsec_abc123456789"]:
            with self.subTest(secret=secret):
                c = good(); c["supabaseKey"] = secret; self.refused(c, "secret")

    def test_extra_field_with_secret(self):
        c = good(); c["stripeSecret"] = "sk_test_abc123456789"; self.refused(c, "Unknown settings")

    def test_retired_product_cannot_be_put_on_sale(self):
        c = good(); c["paymentLinks"]["ultimate"] = "https://buy.stripe.com/test_OLDlink0001"; self.refused(c, "not-sellable products")

    def test_duplicate_links(self):
        c = good(); c["paymentLinks"]["fps"] = c["paymentLinks"]["aim"]; self.refused(c, "same payment link")

    def test_example_placeholder_config(self):
        self.refused((ROOT / "preview.config.example.json").read_text(), "placeholder")

    def test_bad_json(self):
        self.refused("{not json", "isn't valid JSON")

    def test_missing_config(self):
        r = subprocess.run([sys.executable, str(SCRIPT), "--config", str(self.tmp / "nope.json"), "--out", str(self.out)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 2); self.assertIn("not found", r.stderr)

    def test_refusal_deletes_an_older_build(self):
        self.run_script(good()); self.assertTrue(self.out.exists())
        c = good(); c["supabaseUrl"] = PROD["url"]
        code, _ = self.run_script(c)
        self.assertEqual(code, 2); self.assertFalse(self.out.exists(), "an old build must not be left for deploying")


class OutputFolderSafety(Base):
    def test_refuses_folder_with_other_name(self):
        code, text = self.run_script(good(), out=self.tmp / "public-copy"); self.assertEqual(code, 2); self.assertIn("must be named preview-build", text)

    def test_refuses_folder_outside_repo_and_temp(self):
        code, text = self.run_script(good(), out=pathlib.Path("/opt/preview-build-x")); self.assertEqual(code, 2)

    def test_never_deletes_a_folder_it_didnt_make(self):
        self.out.mkdir(); (self.out / "important.txt").write_text("keep me")
        code, text = self.run_script(good())
        self.assertEqual(code, 2); self.assertIn("wasn't made by this script", text)
        self.assertEqual((self.out / "important.txt").read_text(), "keep me")
        shutil.rmtree(self.out)


class Scanner(unittest.TestCase):
    """The final scan must catch production values or secrets that slip into the built copy."""
    def scan(self, content):
        d = pathlib.Path(tempfile.mkdtemp(prefix="preview-build-scan"))
        try:
            (d / "x.js").write_text(content); return mp.scan_tree(d, PROD, "t")
        finally:
            shutil.rmtree(d)

    def test_catches_each_kind(self):
        cases = {f"https://{mp.KNOWN_PROD_SUPABASE_REF}.supabase.co": "PRODUCTION Supabase",
                 next(iter(PROD["keys"])): "PRODUCTION publishable key",
                 "https://buy.stripe.com/5kQ3cvecE1jCctvbvv0Jq05": "PRODUCTION Stripe",
                 "https://buy.stripe.com/aBcDeF123456": "live Stripe link",
                 "sk_live_abcdefghijk": "Stripe secret key", "whsec_abcdefghijk": "webhook secret",
                 "sb_secret_abcdefghijk": "Supabase secret key", jwt({"role": "service_role"}): "service_role"}
        for content, needle in cases.items():
            with self.subTest(needle=needle):
                self.assertTrue(any(needle in p for p in self.scan(content)), (needle, self.scan(content)))

    def test_clean_file_passes(self):
        self.assertEqual(self.scan('const a = "https://buy.stripe.com/test_abcdef123"; // service_role is a word here'), [])

    def test_real_server_functions_are_clean(self):
        for d in mp.FUNCTION_DIRS:
            self.assertEqual(mp.scan_tree(d, PROD, d.name), [], d)

    def test_committed_public_folder_is_production(self):
        # sanity: the scanner DOES see the production values in the real public/ folder
        self.assertTrue(mp.scan_tree(ROOT / "public", PROD, "public"))


class GitSafety(unittest.TestCase):
    def test_build_output_and_real_config_are_git_ignored(self):
        for p in ["preview-build/x", "preview-build-2/x", "preview.config.json"]:
            r = subprocess.run(["git", "-C", str(ROOT), "check-ignore", "-q", p])
            self.assertEqual(r.returncode, 0, f"{p} must be git-ignored")
        r = subprocess.run(["git", "-C", str(ROOT), "check-ignore", "-q", "preview.config.example.json"])
        self.assertNotEqual(r.returncode, 0, "the example file should be committed")

    def test_script_never_calls_netlify_supabase_or_stripe(self):
        src = SCRIPT.read_text()
        for word in ["subprocess", "urllib", "requests", "http.client", "socket", "netlify deploy", "os.system"]:
            self.assertNotIn(word, src, word)


class BrowserSmoke(Base):
    """Loads the built copy in headless Chrome and checks it uses the TEST values (skipped if Playwright is missing)."""
    def test_built_site_uses_test_supabase_and_test_stripe_links(self):
        try:
            from playwright.sync_api import sync_playwright
        except ImportError:
            self.skipTest("playwright not installed")
        code, text = self.run_script(good()); self.assertEqual(code, 0, text)
        out = self.out
        class H(http.server.SimpleHTTPRequestHandler):
            def __init__(s, *a, **k): super().__init__(*a, directory=str(out), **k)
            def log_message(s, *a): pass
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
        fake = (ROOT / "packs-src/tests/ps5/fake-supabase.js").read_text()
        try:
            with sync_playwright() as pw:
                b = pw.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
                ctx = b.new_context(); ctx.add_init_script("window.__FAKE={user:'free'}")
                created = []
                ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, headers={"content-type": "application/javascript"},
                    body=fake + ";(function(){const c=window.supabase.createClient;window.supabase.createClient=function(u,k){window.__created=[u,k];return c(u,k)}})();"))
                ctx.route(re.compile(r"https://fonts.*"), lambda r: r.abort())
                nav = []
                ctx.route("https://buy.stripe.com/**", lambda r: (nav.append(r.request.url), r.fulfill(status=200, body="stub")))
                p = ctx.new_page(); p.goto(f"http://127.0.0.1:{srv.server_port}/#/store")
                p.wait_for_function("window.LT && LT.state.authReady")
                self.assertTrue(p.locator("#lioPreviewBanner").is_visible())
                self.assertTrue(p.title().startswith("[TEST]"), p.title())
                self.assertEqual(p.evaluate("window.__created"), [f"https://{TEST_REF}.supabase.co", "sb_publishable_TestKeyAbc123def456"])
                p.wait_for_selector('[data-product="bundle"] [data-act="buy"]')
                p.click('[data-product="bundle"] [data-act="buy"]'); p.wait_for_timeout(800)
                self.assertTrue(nav and nav[-1].startswith("https://buy.stripe.com/test_ULTlink0001"), nav)
                b.close()
        finally:
            srv.shutdown(); srv.server_close()


class StoreTestBranch(Base):
    """The store-test branch deploy: committed config, Netlify build guard, production refusal."""
    CFG = ROOT / "preview" / "store-test.json"

    def filled(self):
        cfg = json.loads(self.CFG.read_text())
        cfg.update(supabaseUrl=f"https://{TEST_REF}.supabase.co", supabaseKey="sb_publishable_TestKeyAbc123def456",
                   stripePaymentLink="https://buy.stripe.com/test_PROlink0001")
        return cfg

    def test_committed_config_holds_only_public_test_values(self):
        text = self.CFG.read_text()
        cfg = json.loads(text)
        self.assertEqual(set(cfg), {"supabaseUrl", "supabaseKey", "stripePaymentLink", "paymentLinks"})
        self.assertEqual(cfg["paymentLinks"], {"controller": "https://buy.stripe.com/test_6oU8wPecEaUc513arr0Jq00"})
        for bad in ("sk_live", "sk_test", "rk_", "whsec_", "sb_secret_", "service_role", "buy.stripe.com/3cI9", "hbyqplzdzkuiibhaofcg"):
            self.assertNotIn(bad, text)
        self.assertEqual(mp.find_secrets(text), [])

    def test_unfilled_placeholders_are_refused(self):
        cfg = json.loads(self.CFG.read_text()); cfg["supabaseKey"] = "sb_publishable_YOUR_TEST_PUBLISHABLE_KEY"
        code, text = self.run_script(cfg)
        self.assertEqual(code, 2, text)
        self.assertIn("placeholder text", text)
        self.assertFalse(self.out.exists())

    def test_committed_config_is_not_production(self):
        cfg = json.loads(self.CFG.read_text())
        self.assertNotIn(cfg["supabaseKey"], PROD["keys"], "must not be the LIVE publishable key")
        self.assertNotIn(cfg["stripePaymentLink"], PROD["links"], "must not be the LIVE Pro link")
        self.assertTrue(all(v.startswith("https://buy.stripe.com/test_") for v in [cfg["stripePaymentLink"], *cfg["paymentLinks"].values()]))
        self.assertFalse(any(r in cfg["supabaseUrl"] for r in PROD["refs"]), "must not be the LIVE Supabase project")

    def test_filled_config_puts_controller_and_pro_on_test_sale_only(self):
        code, text = self.run_script(self.filled())
        self.assertEqual(code, 0, text)
        built = {p["id"]: p for p in json.loads((self.out / "products.json").read_text())}
        self.assertEqual(built["controller"]["status"], "on-sale")
        self.assertEqual(built["controller"]["paymentLink"], "https://buy.stripe.com/test_6oU8wPecEaUc513arr0Jq00")
        self.assertEqual([i for i, p in built.items() if p["status"] == "on-sale"], ["controller"])
        self.assertIn('"https://buy.stripe.com/test_PROlink0001"', (self.out / "assets/js/config.js").read_text())
        self.assertIn("TEST SITE", (self.out / "index.html").read_text())
        everything = "".join(f.read_text(errors="replace") for f in self.out.rglob("*") if f.is_file() and f.suffix in {".js", ".json", ".html"})
        for ref in PROD["refs"]: self.assertNotIn(ref, everything)
        for link in PROD["links"]: self.assertNotIn(link, everything)

    def test_refuses_on_a_netlify_production_build(self):
        path = self.tmp / "cfg.json"; path.write_text(json.dumps(self.filled()))
        r = subprocess.run([sys.executable, str(SCRIPT), "--config", str(path), "--out", str(self.out)],
                           capture_output=True, text=True, env={**os.environ, "CONTEXT": "production"})
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertIn("PRODUCTION build", r.stderr)
        self.assertFalse(self.out.exists())

    def test_netlify_toml_is_mains_production_config(self):
        # This repository's netlify.toml is main's: it publishes public/ as it is (checkout closed, downloads paused)
        # and never builds the test copy. The store-test branch keeps its own netlify.toml that builds only that copy.
        import tomllib
        conf = tomllib.loads((ROOT / "netlify.toml").read_text())
        self.assertEqual(conf["build"]["publish"], "public")
        self.assertEqual(conf["build"].get("functions"), "netlify/functions")
        self.assertNotIn("command", conf["build"], "no build command: the live site never runs make_preview.py")
        self.assertNotIn("ignore", conf["build"], "main must not skip its own deploys")
        self.assertNotIn("context", conf, "no per-context overrides")

    def test_live_site_config_has_checkout_closed(self):
        cfg = (ROOT / "public" / "assets" / "js" / "config.js").read_text()
        self.assertRegex(cfg, r'stripePaymentLink:\s*""')
        self.assertRegex(cfg, r'checkoutOpen:\s*false\b')
        self.assertNotIn("buy.stripe.com/b", cfg.replace("buy.stripe.com/test_", ""), "no live payment link in the live config")


if __name__ == "__main__":
    unittest.main(verbosity=2)
