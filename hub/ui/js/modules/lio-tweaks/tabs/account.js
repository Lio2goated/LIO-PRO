import { h } from "../../../core/dom.js";
import { msg, act } from "../../../core/ui.js";
import { PRODUCT_NAMES, PACK_NAMES } from "../../../core/account.js";

export default {
  id: "account",
  label: "Account",
  render(el, ctx) {
    const a = ctx.account.snapshot();
    const site = (path) => () => ctx.openLioLink(ctx.env.siteUrl + "/" + path).catch((e) => ctx.toast(e.message, "err"));

    if (a.status === "loading") { el.append(h("div", { class: "card" }, h("p", { text: "Checking your Lio Tweaks account…" }))); return; }

    if (a.status !== "signed-in") {
      const email = h("input", { id: "acc-email", type: "email", autocomplete: "username", required: true, "data-test": "email" });
      const pw = h("input", { id: "acc-pw", type: "password", autocomplete: "current-password", required: true, "data-test": "password" });
      const keep = h("input", { type: "checkbox", id: "acc-keep", "data-test": "keep" });
      const note = h("p", { class: "msg", role: "alert", "data-test": "signin-msg" });
      const btn = h("button", { class: "btn", type: "submit", "data-test": "signin" }, "Sign in");
      const form = h("form", { class: "card form", novalidate: true },
        h("h2", { class: "card-title", text: "Sign in to Lio Tweaks" }),
        h("p", { class: "small muted", text: "Use the same email and password as the Lio Tweaks website." }),
        h("div", { class: "field" }, h("label", { for: "acc-email", text: "Email" }), email),
        h("div", { class: "field" }, h("label", { for: "acc-pw", text: "Password" }), pw),
        h("label", { class: "check", for: "acc-keep" }, keep, " Keep me signed in on this computer"),
        h("div", { class: "btn-row" }, btn),
        note,
      );
      form.addEventListener("submit", async (e) => {
        e.preventDefault();
        ctx.state.signingIn = true;
        let ok = false;
        try {
          await act(btn, "Signing in…", note, async () => {
            const s = await ctx.account.signIn(email.value, pw.value, keep.checked);
            pw.value = ""; ok = true;
            ctx.toast(`Signed in as ${s.email}.`);
          });
        } finally { ctx.state.signingIn = false; }
        if (ok) ctx.show("account");
      });
      el.append(
        h("div", { class: "two-col" }, form,
          h("div", { class: "card" },
            h("h2", { class: "card-title", text: "New to Lio Tweaks?" }),
            h("p", { text: "Create a free account or reset your password on the Lio Tweaks website, then sign in here." }),
            h("div", { class: "btn-row" },
              h("button", { class: "btn ghost", type: "button", "data-test": "create-account", onclick: site("#/account") }, "Create an account"),
              h("button", { class: "btn ghost", type: "button", "data-test": "forgot", onclick: site("#/account") }, "Forgot password")),
            h("p", { class: "small muted", text: "Lio Hub never stores your password. With “Keep me signed in”, only a sign-in token is kept on this computer." }))));
      setTimeout(() => email.focus(), 0);
      return;
    }

    const note = h("p", { class: "msg", "data-test": "account-msg" });
    const refresh = h("button", { class: "btn ghost", type: "button", "data-test": "refresh" }, "Refresh membership");
    refresh.addEventListener("click", () => act(refresh, "Checking…", note, async () => { await ctx.account.reload(); ctx.toast("Membership up to date."); }));
    const out = h("button", { class: "btn ghost", type: "button", "data-test": "signout" }, "Sign out");
    out.addEventListener("click", () => act(out, "Signing out…", note, async () => { await ctx.account.signOut(); ctx.toast("Signed out."); }));

    el.append(
      h("div", { class: "two-col" },
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "Your account" }),
          h("dl", { class: "facts" },
            h("dt", { text: "Email" }), h("dd", { "data-test": "account-email", text: a.email }),
            h("dt", { text: "Membership" }), h("dd", { "data-test": "account-membership", text: a.pro ? "Lio Tweaks Pro" : "Free" }),
            h("dt", { text: "Optimizer" }), h("dd", { "data-test": "account-packs", text: a.packs.length ? a.packs.map((p) => PACK_NAMES[p]).join(", ") : "No pack yet" })),
          h("div", { class: "btn-row" }, refresh, out),
          note),
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "Your products" }),
          a.pro ? h("p", { "data-test": "pro-all", text: "Pro includes every Lio Tweaks product." })
            : a.products.length ? h("ul", { class: "check-list", "data-test": "products" }, [...new Set(a.products)].map((p) => h("li", { text: PRODUCT_NAMES[p] || p })))
            : h("p", { class: "muted", "data-test": "no-products", text: "You haven't bought anything yet." }),
          h("div", { class: "btn-row" },
            !a.pro && h("button", { class: "btn", type: "button", "data-test": "get-pro", onclick: site("#/pro") }, "Get Lio Tweaks Pro"),
            h("button", { class: "btn ghost", type: "button", "data-test": "manage", onclick: site("#/dashboard") }, "Manage on the website")),
          h("p", { class: "small muted", text: "Purchases and Pro are managed on the Lio Tweaks website; Lio Hub uses the same account." }))),
    );
  },
};
