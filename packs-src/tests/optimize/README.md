# Gaming Optimization Center — tests

Website (`#/optimize`, `public/assets/js/optimize.js`) and Windows app tabs (FPS Boost, Network Boost, PC Health Check in `packs-src/app/LioApp.ps1` + `LioEngine.ps1`).

```
node --import ./packs-src/tests/ps5/register.mjs packs-src/tests/ps5/harness.mjs 8765 &
python3 packs-src/tests/optimize/e2e_optimize.py        # website, headless Chrome
pwsh -File packs-src/tests/test-center.ps1              # app engine, simulated Windows (any PC with PowerShell 7)
```
Real Windows (GitHub Actions, push to `windows-test`): `test-windows.ps1` section [12] checks the health and network scans against Windows' own numbers and proves they change nothing; the app self-test presses every new button (scan, presets, explain + apply with Yes and with No, undo one change, network test) and saves window pictures.

| Suite | Result (2026-11-25) |
| --- | --- |
| `e2e_optimize.py` (website) | 62/62 |
| `test-center.ps1` (simulated Windows) | 108/108 |
| `test-engine.ps1` (existing optimizer, unchanged) | 75/75 |
| `ps5/e2e_test.py` (whole existing site) | 243/243 |
| Real Windows run of the new app tabs | **not run yet** (needs a push to `windows-test`) |

What these do NOT prove: anything on a real gaming PC (real GPU counters, temperature sensors, Wi-Fi adapters, a real Fortnite install), Safari/Firefox, or real Cloudflare from the live site (simulated here; falls back to the Lio Tweaks server, tested). No test can show whether a change raises FPS on a given PC, so nothing claims it does.

## Store v2 and the new browser tools
```
node --test packs-src/tests/store/store.test.mjs        # catalog, prices, no active checkout, grants = server rules, migration
python3 packs-src/tests/store/e2e_store.py              # store, product pages, Aim Optimizer, Controller Optimizer, Macro Studio
```
