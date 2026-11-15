/* =========================================================
   LIO TWEAKS — Admin: Gift Pro
   Only accounts in the Supabase "admins" table can use this.
   The database checks admin status on every action, so hiding or
   showing this page is just for convenience — not the security.
   ========================================================= */
(function (LT) {
  const { $, $$, esc } = LT;
  let results = [];

  const fmtDate = (iso) => { try { return new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric", year: "numeric" }); } catch (e) { return ""; } };

  function status(u) {
    const until = u.gift_pro_until ? new Date(u.gift_pro_until) : null;
    const giftActive = until && until > new Date();
    const parts = [];
    if (u.membership === "pro") parts.push('<span class="badge">Pro (paid)</span>');
    if (giftActive) parts.push(`<span class="badge">🎁 Gift: ${esc(LT.isLifetimeGift(until) ? "Lifetime" : "until " + fmtDate(u.gift_pro_until))}</span>`);
    else if (until) parts.push('<span class="badge free">Gift expired</span>');
    if (!parts.length) parts.push('<span class="badge free">Free</span>');
    if (u.is_admin) parts.push('<span class="badge red">Admin</span>');
    return { html: parts.join(" "), giftActive };
  }

  function renderResults() {
    const box = $("#adminResults");
    if (!results.length) { box.innerHTML = '<p class="muted">No users found.</p>'; return; }
    box.innerHTML = '<div class="profile-list">' + results.map(u => {
      const st = status(u);
      return `<div class="profile-item admin-user" data-id="${esc(u.id)}">
        <div><div class="p-name">${esc(u.email)}</div>
          <div class="p-meta">Joined ${fmtDate(u.joined)} · ${st.html}</div></div>
        <div class="btn-row">
          <button type="button" class="btn small" data-act="month">🎁 Gift 1 month</button>
          <button type="button" class="btn small yellow" data-act="lifetime">👑 Gift lifetime</button>
          ${st.giftActive ? '<button type="button" class="btn small ghost" data-act="remove">Remove gift</button>' : ""}
        </div></div>`;
    }).join("") + "</div>";
  }

  async function search(term) {
    const msg = $("#adminMsg");
    LT.msg(msg, "");
    $("#adminResults").innerHTML = '<div class="spinner"></div>';
    const { data, error } = await LT.sb.rpc("admin_search_users", { search: term || "" });
    if (error) { $("#adminResults").innerHTML = ""; LT.msg(msg, friendly(error), "err"); return; }
    results = data || [];
    renderResults();
  }

  async function loadActivity() {
    const box = $("#adminActivity");
    const { data, error } = await LT.sb.rpc("admin_recent_activity");
    if (error) { box.innerHTML = `<p class="msg err">${esc(friendly(error))}</p>`; return; }
    box.innerHTML = (data || []).length
      ? '<div class="profile-list">' + data.map(a => `<div class="profile-item"><div>
          <div class="p-name">${a.action === "gift_pro" ? "🎁 Gifted Pro" : "Removed gift"} → ${esc(a.target_email || "deleted user")}</div>
          <div class="p-meta">${esc(a.details || "")} · by ${esc(a.admin_email || "admin")} · ${fmtDate(a.created_at)}</div></div></div>`).join("") + "</div>"
      : '<p class="muted small" style="margin:0">No gifts yet.</p>';
  }

  function friendly(error) {
    const m = error?.message || String(error);
    if (/not authorized|permission denied/i.test(m)) return "Your account isn't an admin.";
    if (/function .* does not exist|could not find the function/i.test(m)) return "The admin feature isn't set up yet — run supabase/admin.sql in Supabase.";
    return m;
  }

  async function onAction(e) {
    const btn = e.target.closest("[data-act]"); if (!btn) return;
    const row = btn.closest(".admin-user"); if (!row) return;
    const u = results.find(x => x.id === row.dataset.id); if (!u) return;
    const act = btn.dataset.act;
    const question = act === "remove" ? `Remove gifted Pro from ${u.email}?`
      : act === "lifetime" ? `Give ${u.email} LIFETIME Pro for free?`
      : `Give ${u.email} 1 month of Pro for free? (Adds a month on top of any gift time they already have.)`;
    if (!confirm(question)) return;
    LT.busy(btn, true);
    const { error } = act === "remove"
      ? await LT.sb.rpc("admin_revoke_pro", { target: u.id })
      : await LT.sb.rpc("admin_grant_pro", { target: u.id, duration: act });
    LT.busy(btn, false);
    if (error) { LT.toast(friendly(error), "err"); return; }
    LT.toast(act === "remove" ? `Removed gifted Pro from ${u.email}` : `Gifted ${act === "lifetime" ? "lifetime" : "1 month of"} Pro to ${u.email} 🎁`);
    await search($("#adminSearch").value.trim());
    loadActivity();
    if (u.id === LT.state.user?.id) LT.refreshMembership();
  }

  function render() {
    const ok = !!LT.state.user && LT.state.isAdmin;
    $("#adminDenied").classList.toggle("hidden", ok || !LT.state.authReady);
    $("#adminPanel").classList.toggle("hidden", !ok);
    if (ok) { search($("#adminSearch").value.trim()); loadActivity(); }
  }

  document.addEventListener("DOMContentLoaded", () => {
    $("#adminSearchForm").addEventListener("submit", (e) => { e.preventDefault(); search($("#adminSearch").value.trim()); });
    $("#adminResults").addEventListener("click", onAction);
  });

  LT.on("auth", () => { if (LT.currentRoute() === "admin") render(); });
  LT.routes.admin = { onEnter() { render(); } };
})(window.LT);
