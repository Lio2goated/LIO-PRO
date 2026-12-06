/* =========================================================
   VOID GAMING TWEAKS - new store (preview at #/shop)
   Separate from the old store (store.js at #/store), which keeps working.
   Display only: no checkout. Stripe and the webhook still use products.json.
   ========================================================= */
(function () {
  const $ = (s, r = document) => r.querySelector(s);
  const esc = (v) => String(v ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  let CAT = null, filter = "all";

  async function load() {
    if (CAT) return CAT;
    const res = await fetch("void-products.json", { cache: "no-cache" });
    if (!res.ok) throw new Error("Couldn't load the product list (" + res.status + ")");
    CAT = await res.json();
    return CAT;
  }
  const bySlug = (s) => CAT.products.find(p => p.slug === s);

  const ICON = {
    bundle: '<path d="M32 6l22 12v28L32 58 10 46V18z"/><path d="M10 18l22 12 22-12M32 30v28"/>',
    app: '<rect x="8" y="12" width="48" height="34" rx="5"/><path d="M22 54h20M32 46v8"/><path d="M18 34l8-8 6 6 12-12"/>',
    "fps-boost": '<path d="M12 44a20 20 0 1 1 40 0"/><path d="M32 44l10-14"/><circle cx="32" cy="44" r="3"/>',
    "zero-delay": '<rect x="20" y="8" width="24" height="40" rx="12"/><path d="M32 8v14"/><path d="M14 56h36"/>',
    "ping-reducer": '<path d="M8 26a34 34 0 0 1 48 0"/><path d="M16 34a22 22 0 0 1 32 0"/><path d="M24 42a10 10 0 0 1 16 0"/><circle cx="32" cy="50" r="3"/>',
    "process-reducer": '<rect x="10" y="12" width="44" height="40" rx="5"/><path d="M18 24h28M18 32h18M18 40h10"/>',
    "gpu-optimization": '<rect x="6" y="18" width="52" height="26" rx="4"/><circle cx="24" cy="31" r="7"/><circle cx="42" cy="31" r="7"/><path d="M12 44v8M52 44v8"/>',
    "cpu-optimization": '<rect x="16" y="16" width="32" height="32" rx="4"/><rect x="25" y="25" width="14" height="14"/><path d="M24 8v8M32 8v8M40 8v8M24 48v8M32 48v8M40 48v8M8 24h8M8 32h8M8 40h8M48 24h8M48 32h8M48 40h8"/>',
    "controller-optimizer": '<path d="M18 22h28a12 12 0 0 1 11 16l-3 10a6 6 0 0 1-10 2l-5-6H25l-5 6a6 6 0 0 1-10-2L7 38a12 12 0 0 1 11-16z"/><path d="M20 32h8M24 28v8"/><circle cx="42" cy="30" r="2"/><circle cx="46" cy="35" r="2"/>',
    pro: '<path d="M10 22l11 9 11-17 11 17 11-9-5 26H15z"/><path d="M15 54h34"/>',
    "keyboard-mouse-optimizer": '<rect x="4" y="22" width="36" height="22" rx="3"/><path d="M10 30h2M16 30h2M22 30h2M28 30h2M12 37h16"/><rect x="46" y="18" width="14" height="26" rx="7"/><path d="M53 18v8"/>'
  };
  const icon = (p, size = 64) => `<svg class="vs-icon" viewBox="0 0 64 64" width="${size}" height="${size}" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">${ICON[p.slug] || ICON[p.category] || ICON.app}</svg>`;

  const money = (n) => "$" + Number(n).toFixed(2);
  function priceHtml(p, big) {
    if (p.priceStatus !== "verified" || typeof p.price !== "number") {
      return `<div class="vs-price pending${big ? " big" : ""}"><small>One-time</small><b>Price pending</b><span>Being confirmed before release</span></div>`;
    }
    return `<div class="vs-price${big ? " big" : ""}"><small>${p.priceType === "monthly" ? "Monthly" : "One-time"}</small><b>${money(p.price)}</b></div>`;
  }
  function statusBadge(p) {
    return p.status === "in-development" ? '<span class="v-badge quiet">In development</span>' : '<span class="v-badge test">In testing</span>';
  }
  function availability(p) {
    return p.status === "in-development"
      ? "In development. Not available to buy yet."
      : "In testing on real Windows 10 and 11 PCs. Available to buy after testing.";
  }

  /* ---------- store list ---------- */
  function card(p) {
    const n = (p.changes || []).filter(c => c.undo !== "check").length;
    const meta = p.status === "in-development" ? `${(p.planned || []).length} planned features` : `${n} listed changes`;
    return `<a class="vs-card${p.featured ? " featured" : ""}" href="#/shop/${esc(p.slug)}" data-cat="${esc(p.category)}">
      <div class="vs-card-top">${icon(p, 54)}<div class="vs-badges">${p.featured ? '<span class="v-badge">Best value</span>' : ""}${statusBadge(p)}</div></div>
      <h3>${esc(p.name)}</h3><p>${esc(p.tagline)}</p>
      <div class="vs-meta">${esc(meta)}</div>
      <div class="vs-card-foot">${priceHtml(p)}<span class="v-btn sm">Details <span class="arr">&rarr;</span></span></div></a>`;
  }
  const FILTERS = [["all", "All"], ["bundle-app", "Bundle & app"], ["pack", "PC packs"], ["coming", "Coming later"]];
  function renderList() {
    const box = $("#vsList"), list = CAT.products.filter(p => filter === "all" || (filter === "bundle-app" ? ["bundle", "app"].includes(p.category) : p.category === filter));
    $("#vsFilters").innerHTML = FILTERS.map(([k, l]) => `<button type="button" class="vs-filter${filter === k ? " active" : ""}" data-filter="${k}" aria-pressed="${filter === k}">${l}</button>`).join("");
    const pro = CAT.pro;
    box.innerHTML = list.map(card).join("") + (filter === "all" ? `<a class="vs-card pro" href="${esc(pro.route)}">
      <div class="vs-card-top">${icon({ slug: "pro" }, 54)}<div class="vs-badges"><span class="v-badge quiet">Membership</span></div></div>
      <h3>${esc(pro.name)}</h3><p>Every product included while you're a member. Cancel any time from your account.</p>
      <div class="vs-meta">Uses the existing Pro subscription</div>
      <div class="vs-card-foot"><div class="vs-price"><small>Monthly</small><b>$${pro.price}<span>/mo</span></b></div><span class="v-btn sm">Details <span class="arr">&rarr;</span></span></div></a>` : "");
  }

  /* ---------- product page ---------- */
  const UNDO_TEXT = { undo: "Undo restores your saved value", check: "Nothing to undo (never changed)", none: "Not needed (only the app's own old log files)", "none-needed": "Not needed (Windows rebuilds the list by itself)" };
  function changesTable(p) {
    return `<div class="vs-table-wrap"><table class="vs-table"><thead><tr><th scope="col">Change</th><th scope="col">What it does</th><th scope="col">Where in Windows</th><th scope="col">Restart</th><th scope="col">Undo</th></tr></thead><tbody>` +
      p.changes.map(c => `<tr${c.undo === "check" ? ' class="check"' : ""}><th scope="row">${esc(c.name)}</th><td data-label="What it does">${esc(c.what)}</td><td data-label="Where in Windows">${esc(c.where)}</td><td data-label="Restart">${c.restart ? "Needed" : "No"}</td><td data-label="Undo">${esc(UNDO_TEXT[c.undo] || "")}</td></tr>`).join("") +
      "</tbody></table></div>";
  }
  const ul = (items) => "<ul class=\"v-feat\">" + items.map(i => `<li>${esc(i)}</li>`).join("") + "</ul>";
  const ol = (items) => "<ol class=\"vs-steps\">" + items.map(i => `<li>${esc(i)}</li>`).join("") + "</ol>";

  function renderDetail(p) {
    const inc = (p.includes || []).map(bySlug).filter(Boolean);
    const owned = LT.state && LT.state.user ? `<p class="vs-note">Bought a pack from the old store? Your downloads are still in your <a href="#/dashboard">Dashboard</a>.</p>` : "";
    $("#vsDetail").innerHTML = `
      <nav class="vs-crumbs" aria-label="Breadcrumb"><a href="#/shop">Store</a><span aria-hidden="true">/</span><span>${esc(p.name)}</span></nav>
      <section class="vs-hero${p.featured ? " featured" : ""}">
        <div class="vs-hero-copy">
          <div class="vs-badges">${p.featured ? '<span class="v-badge">Best value</span>' : ""}${statusBadge(p)}<span class="v-badge quiet">Windows 10 &amp; 11</span></div>
          <h1>${esc(p.name)}</h1>
          <p class="vs-tag">${esc(p.tagline)}</p>
          <p class="vs-summary">${esc(p.summary)}</p>
          <div class="vs-buy">${priceHtml(p, true)}
            <div class="vs-buy-actions"><button type="button" class="v-btn lg" disabled aria-disabled="true">${p.status === "in-development" ? "Not available yet" : "Available after testing"}</button>
            <a class="v-btn lg ghost" href="https://discord.gg/meK8HTgKV" target="_blank" rel="noopener">Get release news on Discord</a></div>
          </div>
          <p class="vs-avail">${esc(availability(p))}</p>${owned}
        </div>
        <div class="vs-hero-art" aria-hidden="true">${icon(p, 150)}</div>
      </section>

      <div class="vs-jump" role="navigation" aria-label="On this page">
        <a href="#vs-does" data-jump="vs-does">What it does</a><a href="#vs-compat" data-jump="vs-compat">Compatibility</a><a href="#vs-install" data-jump="vs-install">Installation</a><a href="#vs-backup" data-jump="vs-backup">Backups</a><a href="#vs-undo" data-jump="vs-undo">Undo</a><a href="#vs-never" data-jump="vs-never">Never touched</a>
      </div>

      <section class="vs-sec" id="vs-does">
        <h2>What the download does</h2>
        ${p.status === "in-development"
          ? `<div class="vs-callout warn"><b>Not built yet.</b> ${esc(p.plannedNote)}</div>${ul(p.planned)}`
          : `${inc.length ? `<p class="vs-lead">Includes these downloads, each one separate:</p><div class="vs-incl">${inc.map(i => `<a class="vs-incl-item" href="#/shop/${esc(i.slug)}">${icon(i, 34)}<span><b>${esc(i.name)}</b><small>${esc(i.tagline)}</small></span></a>`).join("")}</div><h3 class="vs-h3">Every change across the bundle</h3>` : `<p class="vs-lead">Every change this download makes. Nothing else is changed.</p>`}
             ${changesTable(p)}
             ${p.extra && p.extra.length ? `<h3 class="vs-h3">Also included</h3>${ul(p.extra)}` : ""}`}
        <h3 class="vs-h3">Files in the download</h3>${ul(p.files || [])}
      </section>

      <div class="vs-grid2">
        <section class="vs-sec" id="vs-compat"><h2>Compatibility</h2>${ul(p.compatibility)}</section>
        <section class="vs-sec" id="vs-install"><h2>Installation</h2>${ol(p.install)}</section>
        <section class="vs-sec" id="vs-backup"><h2>Backups</h2>${ul(p.backups)}</section>
        <section class="vs-sec" id="vs-undo"><h2>Safe undo</h2>${ul(p.undo)}</section>
      </div>

      <section class="vs-sec" id="vs-never"><h2>Never touched</h2><div class="vs-never">${p.neverTouched.map(n => `<span>${esc(n)}</span>`).join("")}</div></section>

      <section class="vs-sec"><h2>Reviews</h2><div class="v-review-empty"><div class="stars" aria-hidden="true">&#9733;&#9733;&#9733;&#9733;&#9733;</div><h3>No reviews yet</h3><p>Reviews from verified buyers appear here after release. Only customers who bought this product can review it.</p></div></section>

      <section class="vs-sec"><h2>Support</h2><p class="vs-lead">Questions before or after buying? Ask on our Discord. Include your Windows version and, if something went wrong, the log file the app saves in C:\\ProgramData\\LioTweaks\\logs.</p><a class="v-btn ghost" href="https://discord.gg/meK8HTgKV" target="_blank" rel="noopener">Get help on Discord</a></section>`;
  }

  async function onEnter(slug) {
    const list = $("#vsListWrap"), detail = $("#vsDetail");
    try { await load(); } catch (e) { $("#vsList").innerHTML = `<p class="msg err">${esc(e.message)}</p>`; return; }
    const p = slug && bySlug(slug);
    list.classList.toggle("hidden", !!p); detail.classList.toggle("hidden", !p);
    if (p) { renderDetail(p); document.title = p.name + " | Void Gaming Tweaks"; }
    else { renderList(); document.title = "Store | Void Gaming Tweaks"; }
  }

  document.addEventListener("click", (e) => {
    const f = e.target.closest && e.target.closest("[data-filter]");
    if (f) { filter = f.dataset.filter; renderList(); return; }
    const j = e.target.closest && e.target.closest("[data-jump]");
    if (j) { const el = document.getElementById(j.dataset.jump); if (el) { e.preventDefault(); el.scrollIntoView({ behavior: "smooth", block: "start" }); } }
  });

  if (window.LT) LT.routes.shop = { onEnter };
})();
