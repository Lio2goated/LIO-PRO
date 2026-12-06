// Downloads are PAUSED on this test branch (void-rebuild).
// The previous packages contained code that could change the monitor refresh rate, so they were removed from
// every download-serving location. The originals are kept, not served, in
// archive/UNSAFE-refresh-rate-downloads-DO-NOT-SERVE-2026-12-05/ (outside public/ and netlify/).
// Replacement packages are built by tools/build_void_packs.py into packs-src/dist only; it never edits this file.
// The old tools/build_packs.py (which overwrote this file) is retired. Production (the live site) was not changed.
export const APP_VERSION = "2.1.0";
export const DOWNLOADS = {};
export const INSTALLERS = {};
// Download IDs customers already own. Access is still checked for these; the server answers
// "being rebuilt" instead of sending a file until the safe packages exist.
export const PAUSED = ["fps", "input", "network", "ultimate"];
export const INSTALLER_RELEASED = false;
