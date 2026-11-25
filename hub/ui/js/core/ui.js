// Shared interface pieces for module pages: messages, busy buttons, confirmation dialogs.
import { h } from "./dom.js";

export function msg(el, text, kind = "") {
  el.textContent = text || "";
  el.className = `msg ${kind}`.trim();
}

/** Disables a button and shows what's happening; returns a function that restores it. */
export function busy(btn, text) {
  const old = btn.textContent;
  btn.disabled = true; btn.setAttribute("aria-busy", "true"); btn.textContent = text;
  // An action may choose the button's next label (e.g. "Analyze again") via btn.dataset.next
  return () => { btn.disabled = false; btn.removeAttribute("aria-busy"); btn.textContent = btn.dataset.next || old; delete btn.dataset.next; };
}

/** Runs an async action from a button: busy state, error message, never leaves the button stuck. */
export async function act(btn, text, msgEl, fn) {
  const done = busy(btn, text);
  if (msgEl) msg(msgEl, "");
  try { return await fn(); }
  catch (e) { if (msgEl) msg(msgEl, e.message || String(e), "err"); else throw e; }
  finally { if (btn.isConnected) done(); }
}

/**
 * Confirmation dialog. Resolves true only when the user presses the confirm button.
 * @param {{title:string, body:(Node|string)[], confirm:string, danger?:boolean}} o
 */
export function confirmDialog({ title, body, confirm, cancel = "Cancel", danger = false }) {
  return new Promise((resolve) => {
    const dlg = h("dialog", { class: "dialog", "aria-labelledby": "dlg-title", "data-test": "confirm-dialog" });
    const finish = (v) => { dlg.close(); dlg.remove(); resolve(v); };
    dlg.append(
      h("h2", { id: "dlg-title", text: title }),
      h("div", { class: "dialog-body" }, body),
      h("div", { class: "btn-row end" },
        h("button", { class: "btn ghost", type: "button", "data-test": "dialog-cancel", onclick: () => finish(false) }, cancel),
        h("button", { class: `btn ${danger ? "danger" : ""}`.trim(), type: "button", "data-test": "dialog-confirm", onclick: () => finish(true) }, confirm)),
    );
    dlg.addEventListener("cancel", (e) => { e.preventDefault(); finish(false); });
    document.body.append(dlg);
    dlg.showModal();
  });
}

export function windowsOnlyBadge() {
  return h("span", { class: "badge level-partial", "data-test": "windows-only", text: "Windows only" });
}

export function levelIcon(level) {
  return h("span", { class: `lvl lvl-${level}`, "aria-label": { bad: "Problem", warn: "Check this", info: "Tip", ok: "Good" }[level] || level });
}
