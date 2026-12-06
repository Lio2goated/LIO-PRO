RETIRED: the old Lio Tweaks package builder. DO NOT RUN.
Retired 2026-12-06 on branch void-rebuild (cleanup stage approved; not a release).

Why it was retired
- tools/build_packs.py built the old Lio-named packages and installers (Lio Ultimate Tweaks, Lio FPS Boost,
  Input Delay Pack, Lio Ping Reducer), shipped Lio Control Center, and rewrote netlify/lib/downloads-data.mjs,
  which would have made those packages downloadable again (downloads are paused).
- It used packs-src/release.json as an installer release gate that required code signing. Code signing is not
  arranged and is no longer promised.

What is here
- build_packs.py.retired   the old builder. Original SHA-256 9481b3370cfc983824e6b3df66aa0de5642a5b25a7aa1623e57af7152a6160dd
                           One line was added right after its header: raise SystemExit(...), so it stops before
                           doing anything even if someone runs it. It also reads its inputs relative to its own
                           folder, which no longer exist here.
- release.json.retired     its old installer release gate (unchanged). SHA-256 09425fe1f81e7aa2dd13da10671e9b6c12359cf88b519bfc3d87686a8abe9978

What replaced it
- tools/build_void_packs.py builds the four Void Gaming Tweaks zips into packs-src/dist only, from the reviewed engine,
  and never touches downloads-data.mjs.
- tools/build_packs.py is now a stub that only prints this explanation and exits with code 2. It writes nothing.

This folder is outside public/ and netlify/, so nothing in it is ever served by the website.
