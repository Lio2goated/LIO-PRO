// Which address the server functions use: live site vs. a test branch deploy.
// node --test packs-src/tests/store/site-url.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { siteUrl, siteUrlFor } from "../../../netlify/lib/site-url.mjs";

const LIVE = "https://liostweaks.netlify.app";
const req = (url) => new Request(url);
const ctx = (context, name = "liostweaks") => ({ deploy: { context }, site: { name } });
process.env.URL = LIVE + "/";

test("siteUrl() is the live address (trailing slash removed)", () => assert.equal(siteUrl(), LIVE));
test("production always uses the live address, even if the request came in another way", () => {
  assert.equal(siteUrlFor(req(LIVE + "/api/x"), ctx("production")), LIVE);
  assert.equal(siteUrlFor(req("https://store-test--liostweaks.netlify.app/api/x"), ctx("production")), LIVE);
});
test("unknown deploy information falls back to the live address", () => {
  assert.equal(siteUrlFor(req("https://store-test--liostweaks.netlify.app/api/x"), undefined), LIVE);
  assert.equal(siteUrlFor(req("https://store-test--liostweaks.netlify.app/api/x"), {}), LIVE);
  assert.equal(siteUrlFor(req("https://store-test--liostweaks.netlify.app/api/x"), { deploy: { context: "branch-deploy" } }), LIVE);
});
test("branch deploy and deploy preview use their own address", () => {
  assert.equal(siteUrlFor(req("https://store-test--liostweaks.netlify.app/api/stripe-webhook"), ctx("branch-deploy")), "https://store-test--liostweaks.netlify.app");
  assert.equal(siteUrlFor(req("https://deploy-preview-7--liostweaks.netlify.app/api/x?y=1"), ctx("deploy-preview")), "https://deploy-preview-7--liostweaks.netlify.app");
});
test("addresses that don't belong to this site are never used", () => {
  for (const u of ["https://evil.example/api/x", "https://store-test--someone-else.netlify.app/api/x",
                   "https://liostweaks.netlify.app.evil.example/api/x", "http://store-test--liostweaks.netlify.app/api/x",
                   "https://store-test--liostweaks.netlify.app.evil.example/api/x"])
    assert.equal(siteUrlFor(req(u), ctx("branch-deploy")), LIVE, u);
});
