// The only place the interface talks to the native app.
// Inside Lio Hub: calls the Rust commands. In a normal browser (design preview and
// automated tests): a clearly-marked preview mode with no native features.

export const LIO_SITE = "https://liostweaks.netlify.app";
// Same list as src-tauri/src/links.rs: the live site and the store-test copy (test environment)
export const LIO_SITES = [LIO_SITE, "https://store-test--liostweaks.netlify.app"];

export function isLioLink(url) {
  if (typeof url !== "string" || /[\s\u0000-\u001f]/.test(url)) return false;
  const site = LIO_SITES.find((s) => url.startsWith(s));
  if (!site) return false;
  const rest = url.slice(site.length);
  return rest === "" || rest[0] === "/" || rest[0] === "#" || rest[0] === "?";
}

const NEEDS_APP = "This needs the Lio Hub app (it isn't available in a web browser preview).";

function guessOs(ua = "") {
  if (/iPhone|iPad|iPod/.test(ua)) return "ios";
  if (/Android/.test(ua)) return "android";
  if (/Windows/.test(ua)) return "windows";
  if (/Mac OS X|Macintosh/.test(ua)) return "macos";
  if (/Linux/.test(ua)) return "linux";
  return "other";
}

export function createBridge(win = globalThis) {
  const invoke = win.__TAURI__?.core?.invoke;
  const native = typeof invoke === "function";
  return {
    native,
    async appInfo() {
      if (native) return { ...(await invoke("app_info")), preview: false };
      return { name: "Lio Hub", version: "0.1.0", os: guessOs(win.navigator?.userAgent), arch: "", supported: false, debug: true, preview: true };
    },
    async openLioLink(url) {
      if (!isLioLink(url)) throw new Error("Lio Hub only opens liostweaks.netlify.app pages.");
      if (native) return invoke("open_lio_link", { url });
      win.open?.(url, "_blank", "noopener");
    },
    /** Basic, read-only PC readings (Windows and macOS). */
    async pcAnalysis() {
      if (!native) throw new Error(NEEDS_APP);
      return invoke("pc_analysis");
    },
    /** Lio Tweaks Optimizer engine (Windows only). */
    async engineStatus() {
      if (!native) return { windows_only: true, supported: false, installed: false, version: "" };
      return invoke("engine_status");
    },
    async engineInstall(zipBase64) {
      if (!native) throw new Error(NEEDS_APP);
      return invoke("engine_install", { zipBase64 });
    },
    async engineRemove() {
      if (!native) throw new Error(NEEDS_APP);
      return invoke("engine_remove");
    },
    /** Macro Studio: Save dialog. Resolves to the saved file name, or null if cancelled. */
    async macroSaveFile(contents, fileName) {
      if (native) return invoke("macro_save_file", { contents, fileName });
      const a = win.document.createElement("a");
      a.href = URL.createObjectURL(new Blob([contents], { type: "application/json" })); a.download = fileName; a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 1000);
      return fileName;
    },
    /** Macro Studio: Open dialog. Resolves to the file's text, or null if cancelled. */
    async macroOpenFile() {
      if (native) return invoke("macro_open_file");
      return new Promise((resolve) => {
        const input = win.document.createElement("input"); input.type = "file"; input.accept = ".json,application/json";
        input.addEventListener("change", () => { const f = input.files?.[0]; if (!f) return resolve(null); if (f.size > 1_000_000) return resolve("x".repeat(1_000_001)); f.text().then(resolve); });
        input.click();
      });
    },
    async engineRun(action, { packs = [], ids = [], fortnite = "" } = {}) {
      if (!native) throw new Error(NEEDS_APP);
      const r = await invoke("engine_run", { action, packs, ids, fortnite });
      if (!r || r.ok !== true) throw new Error(r?.error || "The Lio Tweaks engine didn't answer.");
      return r;
    },
  };
}
