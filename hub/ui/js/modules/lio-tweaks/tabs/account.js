import { h } from "../../../core/dom.js";
import { msg, busy } from "../../../core/ui.js";
import { authMessage } from "../../../core/auth-messages.js";
import { PRODUCT_NAMES, PACK_NAMES } from "../../../core/account.js";

let connectionCache = null;   // the accounts-server check, once per hub session (Re-check refreshes it)

/** Runs an account action from a form button, showing environment-aware messages. */
async function run(btn, text, note, ctx, action, fn) {
  const done = busy(btn, text);
  msg(note, "");
  try { return await fn(); }
  catch (e) { msg(note, authMessage(e, ctx.env, action), "err"); return null; }
  finally { if (btn.isConnected) done(); }
}

function connectionView(ctx) {
  const line = h("p", { class: "conn", "data-test": "connection" }, "Checking the accounts server…");
  const recheck = h("button", { class: "btn small ghost", type: "button", "data-test": "recheck" }, "Re-check");
  const draw = (c) => {
    if (!c.reachable || c.error === "network") {
      line.replaceChildren(h("span", { class: "lvl lvl-bad" }), ` Can't reach the ${ctx.env.label.toLowerCase()} accounts server. Check your internet connection.`);
      line.dataset.state = "unreachable";
    } else if (c.error) {
      line.replaceChildren(h("span", { class: "lvl lvl-warn" }), " The accounts server answered with a problem. Sign-in may not work right now.");
      line.dataset.state = "error";
    } else {
      line.replaceChildren(h("span", { class: "lvl lvl-ok" }), ` Accounts server reachable.${c.signupOpen ? "" : " New sign-ups are turned off."}${c.confirmEmail ? " New accounts must confirm their email before signing in." : " New accounts can sign in straight away."}`);
      line.dataset.state = "ok";
      line.dataset.confirm = String(!!c.confirmEmail);
    }
  };
  const check = async (force) => {
    if (force || !connectionCache) connectionCache = await ctx.account.connection();
    if (line.isConnected || !force) draw(connectionCache);
  };
  recheck.addEventListener("click", async () => { const done = busy(recheck, "Checking…"); try { await check(true); } finally { done(); } });
  check(false);
  return h("div", { class: "conn-row" }, line, recheck);
}

function envBanner(ctx) {
  return h("div", { class: "env-box", "data-test": "env-box" },
    h("strong", { text: `Connected to: ${ctx.env.label}` }),
    ctx.env.id === "test" ? h("p", { text: "Uses the separate test accounts. Your normal Lio Tweaks account isn't in the test environment - create a test account below, or sign in with one you made for testing." }) : null);
}

export default {
  id: "account",
  label: "Account",
  render(el, ctx) {
    const a = ctx.account.snapshot();
    const site = (path) => () => ctx.openLioLink(ctx.env.siteUrl + "/" + path).catch((e) => ctx.toast(e.message, "err"));

    if (a.status === "loading") { el.append(h("div", { class: "card" }, h("p", { text: "Checking your Lio Tweaks account…" }))); return; }

    if (a.status !== "signed-in") {
      const mode = ctx.state.accountMode || "signin";
      const setMode = (m) => { ctx.state.accountMode = m; ctx.show("account"); };
      const modes = h("div", { class: "chips", role: "tablist", "aria-label": "Account" },
        [["signin", "Sign in"], ["signup", "Create account"], ["reset", "Forgot password"]].map(([m, label]) =>
          h("button", { class: "chip", type: "button", role: "tab", "aria-selected": String(m === mode), "aria-pressed": String(m === mode), "data-mode": m, onclick: () => setMode(m) }, label)));
      const note = h("p", { class: "msg", role: "alert", "data-test": "auth-msg" });
      const field = (id, label, attrs) => h("div", { class: "field" }, h("label", { for: id, text: label }), h("input", { id, required: true, ...attrs }));
      let form;

      if (mode === "signin") {
        const btn = h("button", { class: "btn", type: "submit", "data-test": "signin" }, "Sign in");
        form = h("form", { class: "form", novalidate: true },
          field("acc-email", "Email", { type: "email", autocomplete: "username", "data-test": "email" }),
          field("acc-pw", "Password", { type: "password", autocomplete: "current-password", "data-test": "password" }),
          h("label", { class: "check", for: "acc-keep" }, h("input", { type: "checkbox", id: "acc-keep", "data-test": "keep" }), " Keep me signed in on this computer"),
          h("div", { class: "btn-row" }, btn,
            h("button", { class: "btn ghost", type: "button", "data-test": "to-signup", onclick: () => setMode("signup") }, "Create account")), note);
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          ctx.state.signingIn = true;
          const s = await run(btn, "Signing in…", note, ctx, "signin", () => ctx.account.signIn(form["acc-email"].value, form["acc-pw"].value, form["acc-keep"].checked));
          ctx.state.signingIn = false;
          form["acc-pw"].value = "";
          if (s) { ctx.toast(`Signed in as ${s.email}.`); ctx.state.accountMode = "signin"; ctx.show("account"); }
        });
      } else if (mode === "signup") {
        const btn = h("button", { class: "btn", type: "submit", "data-test": "signup" }, "Create account");
        form = h("form", { class: "form", novalidate: true },
          field("su-email", "Email", { type: "email", autocomplete: "email", "data-test": "su-email" }),
          field("su-pw", "Password (at least 8 characters)", { type: "password", autocomplete: "new-password", "data-test": "su-pw" }),
          field("su-pw2", "Confirm password", { type: "password", autocomplete: "new-password", "data-test": "su-pw2" }),
          h("label", { class: "check", for: "su-keep" }, h("input", { type: "checkbox", id: "su-keep", "data-test": "su-keep" }), " Keep me signed in on this computer"),
          h("div", { class: "btn-row" }, btn), note);
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          ctx.state.signingIn = true;
          const r = await run(btn, "Creating account…", note, ctx, "signup", () => ctx.account.signUp(form["su-email"].value, form["su-pw"].value, form["su-pw2"].value, form["su-keep"].checked));
          ctx.state.signingIn = false;
          form["su-pw"].value = ""; form["su-pw2"].value = "";
          if (!r) return;
          if (r.result === "signed-in") { ctx.toast("Account created - you're signed in."); ctx.state.accountMode = "signin"; ctx.show("account"); return; }
          msg(note, `Account requested for ${r.email}. Check that inbox for the confirmation email and click its link, then sign in here. If you already had an account with this email, no new account is created - sign in or reset the password instead.`
            + (ctx.env.id === "test" ? " Test environment: Supabase's free email service only delivers to members of your Supabase team. If no email arrives, confirm the user in the test project (Authentication > Users)." : ""), "ok");
        });
      } else {
        const btn = h("button", { class: "btn", type: "submit", "data-test": "reset" }, "Send reset email");
        form = h("form", { class: "form", novalidate: true },
          field("rp-email", "Email", { type: "email", autocomplete: "email", "data-test": "rp-email" }),
          h("div", { class: "btn-row" }, btn), note);
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          const r = await run(btn, "Sending…", note, ctx, "reset", () => ctx.account.resetPassword(form["rp-email"].value));
          if (r) msg(note, "If that email has an account, a reset email is on its way. Its link opens the Lio Tweaks website to choose a new password"
            + (ctx.env.id === "test" ? " (in the test environment that needs the test website to be online)." : "."), "ok");
        });
      }

      el.append(h("div", { class: "two-col" },
        h("div", { class: "card" }, h("h2", { class: "card-title", text: "Your Lio Tweaks account" }), modes, form),
        h("div", { class: "card" },
          envBanner(ctx), connectionView(ctx),
          h("p", { class: "small muted", text: "Lio Hub never stores your password. With “Keep me signed in”, only a sign-in token is kept on this computer, and Sign out removes it." }))));
      setTimeout(() => el.querySelector("input")?.focus(), 0);
      return;
    }

    const note = h("p", { class: "msg", "data-test": "account-msg" });
    const refresh = h("button", { class: "btn ghost", type: "button", "data-test": "refresh" }, "Refresh membership");
    refresh.addEventListener("click", async () => { if (await run(refresh, "Checking…", note, ctx, "refresh", () => ctx.account.reload())) ctx.toast("Membership up to date."); });
    const out = h("button", { class: "btn ghost", type: "button", "data-test": "signout" }, "Sign out");
    out.addEventListener("click", async () => { await run(out, "Signing out…", note, ctx, "signout", () => ctx.account.signOut()); ctx.toast("Signed out."); });

    el.append(
      h("div", { class: "two-col" },
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "Your account" }),
          h("dl", { class: "facts" },
            h("dt", { text: "Email" }), h("dd", { "data-test": "account-email", text: a.email }),
            h("dt", { text: "Environment" }), h("dd", { "data-test": "account-env", text: ctx.env.label }),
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
          h("p", { class: "small muted", "data-test": "site-note", text: ctx.env.id === "test"
            ? "These open the test website, which is online only while the store-test branch deploy is turned on in Netlify."
            : "Purchases and Pro are managed on the Lio Tweaks website; Lio Hub uses the same account." }))),
    );
  },
};
