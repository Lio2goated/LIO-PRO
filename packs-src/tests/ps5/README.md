# Lio PS5 Optimizer — tests

Run from the repo root:

```
python3 tools/build_ps5.py                                      # rebuild the full-version data
(cd packs-src/tests/ps5 && node --import ./register.mjs --test function.test.mjs)
node --import ./packs-src/tests/ps5/register.mjs packs-src/tests/ps5/harness.mjs 8765 &
python3 packs-src/tests/ps5/e2e_test.py                         # needs Playwright + Chrome
python3 packs-src/tests/ps5/wording_check.py
# old-vs-new comparison of the existing tools (old branch served on port 8766):
git worktree add /tmp/wt-base windows-test && (cd /tmp/wt-base/public && python3 -m http.server 8766 &)
python3 packs-src/tests/ps5/compare_existing.py
```

| Suite | What it proves | Last result |
| --- | --- | --- |
| `function.test.mjs` | The real `/api/ps5-full` function only sends the full code to Ultimate owners, Pro members and active admin gifts; refuses logged-out users, free accounts, FPS-pack-only buyers, expired gifts; never leaks code on errors; full code isn't in `public/` | 21/21 |
| `e2e_test.py` | Real site + real function in headless Chrome: free/Ultimate/Pro access, every PS5 feature and button, existing login/signup/store/Stripe links/Pro/Controller Lab/Fortnite tool, no duplicate IDs, phones at 390px and 360px | 170/170 |
| `compare_existing.py` | The existing Fortnite, PC, Controller Lab and Keyboard & Mouse tools give byte-identical results before and after (121 input combinations); the PS5 checklist differs only by the 3 intended wording fixes | pass |
| `wording_check.py` | No FPS or ping promises, guarantees, automation or jailbreak claims in the PS5 text (checked that it does catch planted bad wording) | pass |

## What these tests do NOT prove

- **Simulated, not real:** Supabase (login, database), the DualSense controller (`fake-gamepad.js`) and Cloudflare's speed-test server are simulated. Real Stripe checkout, real Supabase and real Netlify were not used.
- **Not tested on a real PS5, TV or DualSense.** Every menu path needs checking on a real console (see the checklist in the report).
- **Cloudflare from a real browser:** the sandbox can't reach `speed.cloudflare.com`, so whether it allows these requests from the live site is unverified. If it doesn't, the quick test falls back to the Lio Tweaks server (tested) and the lag-under-load test explains it can't run (tested).
- Real Safari/iPhone and Firefox weren't tested — only Chrome. WebKit couldn't be installed in the test environment (download blocked). See the Safari notes in the final review.

Screenshots and the full result list are in `results/`.
