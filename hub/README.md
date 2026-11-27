# Lio Hub

The desktop software hub for Lio Tweaks and Lio devices, built with [Tauri 2](https://tauri.app).
It is separate from the website (`public/`) and from the current Lio Tweaks Windows app (`packs-src/`),
which keeps working unchanged until Lio Hub fully replaces it.

## Status (Phase 2)

| Section | Status |
|---|---|
| Home, Settings | Ready |
| Lio Tweaks | Ready: account (sign in, create account, reset password) and Pro, PC analysis, FPS recommendations, Optimizer (Windows), Fortnite and guides, website links |
| Macro Studio | Ready for designing: visual timeline, create/edit/delete, profiles, import/export (website-compatible), keyboard shortcuts, preview, undo/redo. Running macros in other apps (playback engine) is not included yet |
| Lio Controller / Keyboard / Gaming Mouse | Planned (the devices haven't been released) |

Sections that aren't built say so and show no controls. Nothing is faked.

## Layout

```
hub/
  ui/                     the interface (plain HTML/CSS/JS modules, no build step)
    js/core/              app shell, module registry, router, settings, platform capabilities, native bridge
    js/modules/           one file per section; list new sections in modules/index.js
  src-tauri/              the native shell (Rust): app_info, open_lio_link
  tests/unit/             node --test (core logic)
  tests/e2e/              Playwright interface tests (Windows / macOS / browser preview)
  design/                 icon source
```

### Adding a section

Create `ui/js/modules/<name>.js` exporting `{ id, name, group, order, icon, status, summary, mount(el, ctx) }`
and add it to `ui/js/modules/index.js`. The registry rejects anything incomplete.
Use `ctx.canUse("<feature>")` (see `core/capabilities.js`) so a section only offers what the platform supports.

## Lio Tweaks section (Phase 1)

| Feature | How | Who |
|---|---|---|
| Sign in | Same Supabase accounts as the website (Auth REST, publishable key). "Keep me signed in" stores only a refresh token | everyone |
| Pro and owned products | The website's own `netlify/lib/entitlements.mjs` (copied unchanged to `ui/shared/`), reading the user's own rows (row-level security) | signed in |
| Basic PC analysis | Native, read only (`src-tauri/src/analyzer.rs`) | everyone, Windows + macOS |
| FPS recommendations | `modules/lio-tweaks/rules.js` from the analysis, plus the engine's full check | everyone / pack owners |
| Optimizer | The user's own pack is downloaded from the existing `/api/download` (server checks ownership); only `LioEngine.ps1` is kept, and only if its SHA-256 matches a tested release (`src-tauri/engine/engine-hashes.json`). The hub's bridge (`src-tauri/engine/lio-engine-bridge.ps1`) runs scan/health without admin and apply/undo with the Windows permission prompt | pack owners and Pro, Windows only |
| Guides | Free guides from the website's `data-guides.js` (copied unchanged); Pro guides from the `pro_content` table (database only returns them to Pro members) | free / Pro |

Environment: only the **test** environment is configured (`ui/js/config.js`): the test Supabase project and the
store-test site. Production values are added only for a release, with approval; the tests fail if any appear.
Keep shared files current with `node tools/sync-shared.mjs` (the tests run it with `--check`).

## Macro Studio (Phase 2)

`ui/js/modules/macro-studio/`: `model.js` (same file format and safety rules as the website's Macro Studio; a test
runs the website's own code side by side), `history.js` (undo/redo), `library.js` (profiles saved on this computer;
free version = 1 profile, 3 macros, no import/export, like the website; full = up to 200 macros per profile and 50 profiles),
`preview.js` (plays a macro inside Lio Hub only), `shortcuts.js`, `index.js` (screen). Native Save/Open dialogs for
files are in `src-tauri/src/macros.rs`.

## Security

* Strict Content-Security-Policy: only the app's own files; no remote scripts, styles or fonts (fonts are bundled).
* The interface gets no file system, shell or network permissions. Native features are explicit Rust commands.
* `open_lio_link` only opens `https://liostweaks.netlify.app` pages; it is checked in both the interface and Rust.
* Text is always inserted as text, never as HTML.

## Install experience (Windows)

One small installer (`npx tauri build` -> `src-tauri/target/release/bundle/nsis/`):
installs for the current user (no admin prompt), adds a Start-menu entry and an uninstaller,
and includes the WebView2 setup so it also works on PCs that don't have it yet.
It must be **code-signed** before it is offered to customers.

## Commands

```
npm ci                    # install the Tauri CLI and fonts
npm test                  # interface unit tests
node tools/sync-shared.mjs --check   # shared website files + engine fingerprint up to date
pwsh -NoProfile -File tests/engine/test-bridge.ps1   # engine bridge against the real engine (simulated Windows)
npm run dev               # run the app
npm run build             # release build + installer
cd src-tauri && cargo test && cargo clippy --all-targets -- -D warnings
python3 tests/e2e/e2e_hub.py [screenshot-folder]
python3 tests/e2e/e2e_lio_tweaks.py [screenshot-folder]
python3 tests/e2e/e2e_macro_studio.py [screenshot-folder]
```

Linux builds work for development and testing only; Lio Hub targets Windows, macOS, iOS and Android.
