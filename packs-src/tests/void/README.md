# Void Gaming Tweaks redesign: tests

Three separate layers. A pass in one layer says nothing about the others.

| Layer | File | What it proves | Status |
|---|---|---|---|
| 1. Design and routes | `e2e_void_home.py` | The homepage, header, footer and mobile menu work. Every page view (`data-view`) still opens. There are no script errors. | Automated |
| 2. Fake-service login | `e2e_void_account_fake.py` | The redesigned pages still call the site's **unchanged** login code correctly: links, forms, messages and routing. Supabase is replaced by `packs-src/tests/ps5/fake-supabase.js`. | Automated. Every line is labelled `[FAKE AUTH]` |
| 1b. New store | `e2e_void_store.py` | The new store at `#/shop` and every product page: verified prices exact, pending prices never shown as a number, all sections present, every listed change is a real engine item (`97c67f0`), no checkout, no fake urgency, `products.json` unchanged, old `#/store` still works. | Automated |
| 3. Real authentication | `REAL_AUTH_CHECKLIST.md` | Sign-up, confirmation email, log-in, password reset and sessions against a real Supabase project. | **NOT TESTED.** Needs an approved test deploy. |

Run from the repo root (needs Playwright and Chrome):

    python3 packs-src/tests/void/e2e_void_home.py
    python3 packs-src/tests/void/e2e_void_account_fake.py
    python3 packs-src/tests/void/e2e_void_store.py

Fonts: if `@fontsource/sora` and `@fontsource/inter` are installed in `/tmp/fonts`, layer 1 also checks that the fonts load. Otherwise that one check is skipped.

## The old store stays available

`public/assets/js/store.js`, `download.js`, `products.json` and `public/download/` are unchanged on this branch. The replacement store will be built beside the old one. `#/store` keeps serving the old store until the new store has passed all three layers and you approve the switch.
