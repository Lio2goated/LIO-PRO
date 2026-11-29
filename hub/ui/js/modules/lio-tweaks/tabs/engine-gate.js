// "Can this computer use the Lio Tweaks engine right now?" - shared by the Analysis, Optimizer and
// Fortnite tabs. Every state has a real next step (sign in, buy, install), never a dead button.
import { h } from "../../../core/dom.js";
import { act, msg } from "../../../core/ui.js";
import { downloadProduct, PACK_NAMES } from "../../../core/account.js";

export async function engineState(ctx) {
  if (ctx.info.os !== "windows") return { state: "not-windows" };
  const a = ctx.account.snapshot();
  if (a.status !== "signed-in") return { state: "signed-out" };
  if (!a.packs.length) return { state: "no-pack" };
  const st = await ctx.bridge.engineStatus();
  if (!st.installed) return { state: "not-installed", packs: a.packs };
  return { state: "ready", packs: a.packs, version: st.version };
}

const MAX_DOWNLOAD = 8 * 1024 * 1024;
function toBase64(buf) {
  const bytes = new Uint8Array(buf); let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(s);
}

/** Downloads the user's own pack from the Lio Tweaks download server (which checks ownership) and installs its engine. */
export async function installEngine(ctx, fetchImpl = globalThis.fetch.bind(globalThis)) {
  const product = downloadProduct(ctx.account.snapshot().keys);
  if (!product) throw new Error("This account doesn't own a Lio Tweaks pack.");
  const token = await ctx.account.token();
  let res;
  try { res = await fetchImpl(`${ctx.env.siteUrl}/api/download?product=${encodeURIComponent(product)}`, { headers: { Authorization: `Bearer ${token}` }, cache: "no-store" }); }
  catch { throw new Error("Couldn't reach the Lio Tweaks download server. Check your internet connection."); }
  if (!res.ok) {
    let body = null; try { body = await res.json(); } catch { /* not json */ }
    if (res.status === 401) throw new Error("Your sign-in has expired. Sign in again.");
    if (res.status === 403) throw new Error("The download server says this account doesn't own that pack.");
    throw new Error(body?.error || `The download server couldn't send your pack (${res.status}).`);
  }
  const buf = await res.arrayBuffer();
  if (buf.byteLength > MAX_DOWNLOAD) throw new Error("That download is too large to be a Lio Tweaks pack.");
  return ctx.bridge.engineInstall(toBase64(buf));
}

/** What to show instead of an engine feature that isn't ready. onReady re-renders the tab. */
export function gateView(ctx, s, onReady) {
  const site = (path) => () => ctx.openLioLink(ctx.env.siteUrl + "/" + path).catch((e) => ctx.toast(e.message, "err"));
  const box = (title, text, ...buttons) => h("div", { class: "gate", "data-test": `gate-${s.state}` },
    h("strong", { text: title }), h("p", { text }), buttons.length ? h("div", { class: "btn-row" }, buttons) : null);
  switch (s.state) {
    case "not-windows":
      return box("Windows only", "This uses the Lio Tweaks engine, which changes Windows settings. It isn't available on this computer.");
    case "signed-out":
      return box("Sign in first", "The Optimizer is part of your Lio Tweaks packs. Sign in with your Lio Tweaks account.",
        h("button", { class: "btn", type: "button", "data-test": "gate-signin", onclick: () => ctx.show("account") }, "Sign in"));
    case "no-pack":
      return box("No Optimizer pack on this account", "The Optimizer comes with Lio FPS Boost, Lio Ping Reducer, Lio Ultimate Tweaks, the Ultimate Bundle and Pro.",
        h("button", { class: "btn", type: "button", "data-test": "gate-store", onclick: site("#/store") }, "See the packs"),
        h("button", { class: "btn ghost", type: "button", "data-test": "gate-pro", onclick: site("#/pro") }, "Lio Tweaks Pro"));
    case "not-installed": {
      const note = h("p", { class: "msg", role: "alert", "data-test": "install-msg" });
      const btn = h("button", { class: "btn", type: "button", "data-test": "install-engine" }, "Install the Optimizer");
      btn.addEventListener("click", () => act(btn, "Downloading your pack…", note, async () => {
        await installEngine(ctx);
        ctx.toast("Optimizer installed and verified.");
        onReady();
      }));
      return h("div", { class: "gate", "data-test": "gate-not-installed" },
        h("strong", { text: "Install the Optimizer" }),
        h("p", { text: `Lio Hub downloads your ${s.packs.map((p) => PACK_NAMES[p]).join(" + ")} engine from Lio Tweaks (about 0.1 MB). The download server checks that you own it, and Lio Hub checks the engine's fingerprint before using it.` }),
        h("div", { class: "btn-row" }, btn), note);
    }
    default:
      return null;
  }
}

export { msg };
