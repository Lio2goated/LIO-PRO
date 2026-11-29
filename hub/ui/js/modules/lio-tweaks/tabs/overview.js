import { h } from "../../../core/dom.js";
import { windowsOnlyBadge } from "../../../core/ui.js";
import { PACK_NAMES } from "../../../core/account.js";

export default {
  id: "overview",
  label: "Overview",
  render(el, ctx) {
    const a = ctx.account.snapshot();
    const win = ctx.info.os === "windows";
    const signedIn = a.status === "signed-in";
    const tile = (tab, title, text, badge) => h("button", { class: "card tile", type: "button", "data-go": tab, onclick: () => ctx.show(tab) },
      h("div", { class: "tile-top" }, h("h3", { text: title }), badge || null), h("p", { text }));

    el.append(
      h("div", { class: "card account-strip", "data-test": "account-strip" },
        signedIn
          ? [h("div", {}, h("strong", { text: a.email }), " ", h("span", { class: `badge ${a.pro ? "badge-in-development" : "badge-planned"}`, "data-test": "membership", text: a.pro ? "Pro member" : "Free account" })),
             h("p", { class: "small muted", text: a.packs.length ? `Optimizer packs: ${a.packs.map((p) => PACK_NAMES[p]).join(", ")}` : "No Optimizer pack on this account yet." })]
          : [h("div", {}, h("strong", { text: "Not signed in" })), h("p", { class: "small muted", text: "Sign in with your Lio Tweaks account to use Pro and the Optimizer. PC analysis works without an account." }),
             h("button", { class: "btn", type: "button", "data-test": "overview-signin", onclick: () => ctx.show("account") }, "Sign in")]),
      h("div", { class: "grid" },
        tile("analysis", "PC analysis", "Processor, memory, storage and what's running. Full Windows check for pack owners."),
        tile("recommendations", "FPS recommendations", "What to change for smoother games, based on your PC."),
        tile("optimizer", "Optimizer", "Apply the tested Lio Tweaks Windows optimizations, with Undo.", windowsOnlyBadge()),
        tile("fortnite", "Fortnite & guides", "Fortnite settings on this PC, free guides and Pro guides."),
        tile("website", "Lio Tweaks website", "Store, Pro, tools and your dashboard."),
        tile("account", "Account", signedIn ? "Membership, your products, sign out." : "Sign in, create an account or reset your password."),
      ),
      !win && h("p", { class: "note warn", "data-test": "windows-only-note", text: "The Optimizer and the full Windows check change Windows settings, so they only work on Windows. Everything else here works on this computer." }),
    );
  },
};
