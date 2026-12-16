/* =========================================================
   LIO TWEAKS — Store (premium marketplace)
   Products, prices, status and what each product unlocks ("grants") live in
   /products.json. Purchases are recorded ONLY by the server (Stripe webhook);
   pack files are only sent by the server (/api/download) to buyers or Pro.

   Status rules (never show a buy button that can't really charge the shown price):
     on-sale         price + working Stripe paymentLink -> Buy button
     paused          new price shown, checkout not set up yet
     coming-soon     product exists or is being finished, checkout not set up yet
     in-development  not built; no buy button
     retired         hidden from the store; past buyers keep their downloads
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const S = LT.store = { products: [], owned: new Set(), loaded: false };
  const money = (n) => "$" + Number(n).toFixed(2);
  const ALL_KEYS = () => [...new Set(S.products.flatMap(p => p.grants || []))];

  S.load = async () => {
    if (S.loaded) return S.products;
    try {
      const res = await fetch("products.json", { cache: "no-cache" });
      S.products = await res.json();
      S.loaded = true;
    } catch (e) { console.error(e); S.products = []; }
    return S.products;
  };
  S.byId = (id) => S.products.find(p => p.id === id);
  S.bySlug = (slug) => S.products.find(p => p.slug === slug && p.status !== "retired");
  S.listed = () => S.products.filter(p => p.status !== "retired");
  // New checkout is closed while config.js checkoutOpen is not true: no product shows a Buy button
  S.canBuy = (p) => LT.config.checkoutOpen === true && p.status === "on-sale" && !!p.paymentLink && typeof p.price === "number";

  S.fetchOwned = async () => {
    S.owned = new Set();
    if (!LT.sb || !LT.state.user) return S.owned;
    try {
      const { data, error } = await LT.sb.from("purchases").select("product_id");
      if (error) throw error;
      (data || []).forEach(r => S.owned.add(r.product_id));
    } catch (e) { console.warn("Couldn't load purchases", e); }
    return S.owned;
  };

  // Entitlement keys this account has (same rules as netlify/lib/entitlements.mjs).
  S.keys = () => {
    if (LT.isPro()) return new Set(ALL_KEYS());
    const k = new Set();
    for (const id of S.owned) for (const g of (S.byId(id)?.grants || [])) k.add(g);
    return k;
  };
  S.has = (key) => S.keys().has(key);
  // Does this account already have everything a product unlocks?
  S.owns = (id) => {
    const p = S.byId(id); if (!p) return false;
    if (LT.isPro()) return true;
    if (S.owned.has(id)) return true;
    const keys = S.keys();
    return (p.grants || []).length > 0 && p.grants.every(g => keys.has(g));
  };
  // Download zips this account may download (fps, input, network, ultimate)
  S.downloadKeys = () => [...S.keys()].filter(k => k.startsWith("pack:")).map(k => k.slice(5));

  /* ---------- product art (inline SVG, neon purple) ---------- */
  const ART = {
    crown: '<path d="M14 44 L10 20 L22 30 L32 14 L42 30 L54 20 L50 44 Z"/><path d="M14 50 H50"/>',
    bundle: '<rect x="12" y="22" width="40" height="28" rx="4"/><path d="M12 32 H52 M32 22 V50"/><path d="M32 22 C26 12 18 14 22 20 C24 22 28 22 32 22 C36 22 40 22 42 20 C46 14 38 12 32 22"/>',
    aim: '<circle cx="32" cy="32" r="18"/><circle cx="32" cy="32" r="7"/><path d="M32 6 V16 M32 48 V58 M6 32 H16 M48 32 H58"/>',
    macro: '<rect x="10" y="16" width="44" height="32" rx="5"/><path d="M18 26 H22 M28 26 H32 M38 26 H42 M18 34 H46 M22 41 H42"/>',
    controller: '<path d="M20 22 H44 C52 22 56 30 57 40 C58 48 52 51 47 46 L42 41 H22 L17 46 C12 51 6 48 7 40 C8 30 12 22 20 22 Z"/><path d="M19 31 V39 M15 35 H23"/><circle cx="44" cy="32" r="2"/><circle cx="48" cy="37" r="2"/>',
    fps: '<path d="M10 44 A22 22 0 0 1 54 44"/><path d="M32 44 L44 26"/><circle cx="32" cy="44" r="3"/><path d="M16 50 H48"/>',
    ping: '<path d="M10 26 C22 14 42 14 54 26"/><path d="M17 33 C26 25 38 25 47 33"/><path d="M24 40 C29 36 35 36 40 40"/><circle cx="32" cy="47" r="3"/>',
    playstation: '<path d="M26 12 V50 L34 53 V22 C34 19 40 19 40 23 V35 C47 37 52 33 52 25 C52 16 44 14 26 12 Z"/><path d="M24 40 L12 44 C9 46 11 49 16 49 L24 47"/><path d="M36 44 L50 40 C54 39 54 43 50 45 L36 50"/>',
    xbox: '<circle cx="32" cy="32" r="20"/><path d="M20 18 C28 24 36 30 46 46 M44 18 C36 24 28 30 18 46"/>',
    elite: '<path d="M20 22 H44 C52 22 56 30 57 40 C58 48 52 51 47 46 L42 41 H22 L17 46 C12 51 6 48 7 40 C8 30 12 22 20 22 Z"/><path d="M32 8 L34.5 14 L41 14 L36 18 L38 24 L32 20.5 L26 24 L28 18 L23 14 L29.5 14 Z"/>',
    input: '<rect x="10" y="20" width="44" height="26" rx="4"/><path d="M18 28 H20 M26 28 H28 M34 28 H36 M42 28 H44 M18 36 H44"/>'
  };
  S.art = (p, size = 64) => `<svg class="prod-art" viewBox="0 0 64 64" width="${size}" height="${size}" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">${ART[p.art] || ART.bundle}</svg>`;

  const STATUS = {
    "on-sale": null,
    paused: { cls: "soon", text: "Checkout not set up yet" },
    "coming-soon": { cls: "soon", text: "Coming soon" },
    "in-development": { cls: "dev", text: "In development" }
  };
  const KIND = { "windows-app": "Windows app", "web-tool": "Browser tool", console: "Console companion", bundle: "Bundle" };

  function priceHtml(p) {
    if (typeof p.price !== "number") return '<div class="prod-price"><span class="tbd">Price not set</span></div>';
    const real = typeof p.compareAt === "number" && p.compareAt > p.price;   // only a genuine, configured discount
    return `<div class="prod-price">${real ? `<s>${money(p.compareAt)}</s> ` : ""}${money(p.price)}<span>one-time</span>${p.status === "on-sale" ? "" : '<em>proposed</em>'}</div>`;
  }
  function actionHtml(p, big) {
    const cls = big ? "btn big block" : "btn block";
    if (S.owns(p.id) && (p.downloads || []).length) return `<button type="button" class="${cls}" data-act="download">⬇ Download</button>`;
    if (S.owns(p.id) && p.route) return `<a class="${cls}" href="${esc(p.route)}">Open ${esc(p.name)}</a>`;
    if (S.owns(p.id)) return `<button type="button" class="${cls} ghost" disabled>Included — available when released</button>`;
    if (S.canBuy(p)) return `<button type="button" class="${cls} buy" data-act="buy">Buy for ${money(p.price)}</button>`;
    const st = STATUS[p.status] || STATUS["coming-soon"];
    return `<button type="button" class="${cls} ghost" data-act="soon" disabled>${esc(st.text)}</button>`;
  }
  function badges(p) {
    const out = [];
    if (S.owns(p.id)) out.push(`<span class="badge owned">${LT.isPro() ? "Included with Pro" : "Owned"}</span>`);
    const st = STATUS[p.status]; if (st) out.push(`<span class="prod-status ${st.cls}">${esc(st.text)}</span>`);
    if (p.id === "bundle") out.push('<span class="badge">Everything</span>');
    return out.join("");
  }

  function productCard(p) {
    return `<article class="prod-card${p.id === "bundle" ? " featured" : ""}${p.status === "in-development" ? " dev" : ""}" data-product="${esc(p.id)}">
      <div class="prod-top">${S.art(p)}<div class="prod-badges">${badges(p)}</div></div>
      <span class="prod-kind">${esc(KIND[p.kind] || "")}</span>
      <h3><a href="#/store/${esc(p.slug)}">${esc(p.name)}</a></h3>
      <p>${esc(p.tagline)}</p>
      ${priceHtml(p)}
      <div class="prod-actions">${actionHtml(p)}<a class="btn ghost block" href="#/store/${esc(p.slug)}">Details</a></div>
    </article>`;
  }

  /* ---------- buying and downloading ---------- */
  function buy(product, btn) {
    if (!S.canBuy(product)) { LT.toast("This product isn't on sale yet.", "err"); return; }
    if (!LT.state.user) {
      LT.toast("Log in or create a free account first, then come back to buy.", "err");
      LT.go("#/account");
      return;
    }
    LT.busy(btn, true, "Opening secure checkout…");
    const u = new URL(product.paymentLink);
    u.searchParams.set("client_reference_id", LT.state.user.id);   // tells the webhook who paid
    if (LT.state.user.email) u.searchParams.set("prefilled_email", LT.state.user.email);
    location.href = u.toString();
  }

  const PACK_FILE = { fps: "Lio-FPS-Boost.zip", input: "Lio-Tweaks-Input-Delay-Pack.zip", network: "Lio-Ping-Reducer.zip", ultimate: "Lio-Ultimate-Tweaks.zip" };
  const PACK_NAME = { fps: "Void FPS Boost", input: "Void Zero Delay", network: "Void Ping Reducer", ultimate: "Void Optimizer (all packs in one app)" };
  S.PACK_NAME = PACK_NAME;
  // `key` = download zip id (fps, input, network, ultimate)
  S.download = async (key, btn) => {
    if (!LT.state.user) { LT.go("#/account"); return; }
    LT.busy(btn, true, "Preparing download…");
    try {
      const { data: { session } } = await LT.sb.auth.getSession();
      const res = await fetch(`/api/download?product=${encodeURIComponent(key)}`, { headers: { Authorization: `Bearer ${session.access_token}` } });
      const type = res.headers.get("content-type") || "";
      if (!res.ok || !type.includes("zip")) {
        const body = await res.json().catch(() => null);
        throw new Error(body?.error || "Downloads aren't switched on for this site yet.");
      }
      const blob = await res.blob();
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = PACK_FILE[key] || `Lio-Tweaks-${key}.zip`;
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 5000);
      LT.toast(`Downloading ${PACK_NAME[key] || key}. Extract the zip, then open Void Gaming Tweaks.bat.`);
    } catch (e) { LT.toast(e.message, "err"); }
    LT.busy(btn, false);
  };
  // Best zip for a product: the all-in-one app if they have it, otherwise the product's own pack
  S.downloadFor = (p) => { const mine = S.downloadKeys(); return (p.downloads || []).find(k => mine.includes(k)) || null; };

  /* ---------- store page ---------- */
  const CATS = [["all", "All"], ["bundle", "Bundles"], ["pc", "PC"], ["controller", "Controller"], ["macros", "Macros"], ["console", "Console"]];
  let cat = "all";
  function renderGrid() {
    const list = S.listed().filter(p => cat === "all" || p.category === cat);
    $("#storeGrid").innerHTML = list.map(productCard).join("") || '<p class="muted">Nothing in this category yet.</p>';
  }
  async function renderStore(slug) {
    const list = $("#storeList"), detail = $("#storeDetail");
    await S.load();
    if (!S.products.length) { $("#storeGrid").innerHTML = '<div class="card"><p>The store is temporarily unavailable. Please refresh.</p></div>'; return; }
    const p = slug ? S.bySlug(slug) : null;
    list.classList.toggle("hidden", !!p); detail.classList.toggle("hidden", !p);
    if (slug && !p) { list.classList.remove("hidden"); LT.toast("That product doesn't exist.", "err"); }
    if (p) { renderDetail(p); return; }
    $("#storeCats").innerHTML = CATS.map(([k, n]) => `<button type="button" class="store-cat${k === cat ? " active" : ""}" data-cat="${k}" aria-pressed="${k === cat}">${n}</button>`).join("");
    renderGrid();
    renderCompare();
    const anyOnSale = S.listed().some(S.canBuy);
    $("#storeNotice").innerHTML = anyOnSale ? "" : '<b>Checkout isn\'t open yet.</b> Prices shown are proposed. Buying opens product by product once each one is ready and its secure Stripe checkout is set up. Already bought a pack? Your downloads are in your <a href="#/dashboard">Dashboard</a>.';
    $("#storeNotice").classList.toggle("hidden", anyOnSale);
    $("#storeProNote").innerHTML = LT.isPro()
      ? "⭐ You're a Pro member — <b>every product is included</b> while your membership is active."
      : 'Lio Tweaks Pro includes <b>every product</b> for $15/month. <a href="#/pro">See Lio Tweaks Pro →</a>';
  }

  function renderDetail(p) {
    const incl = (p.includes || []).map(S.byId).filter(Boolean);
    const dl = S.downloadFor(p);
    $("#storeDetail").innerHTML = `
      <nav class="oc-crumbs"><a href="#/store">Store</a> <span>›</span> ${esc(p.name)}</nav>
      <div class="prod-detail" data-product="${esc(p.id)}">
        <div class="prod-hero">
          <div class="prod-hero-art">${S.art(p, 120)}</div>
          <div>
            <span class="prod-kind">${esc(KIND[p.kind] || "")}</span>
            <h1>${esc(p.name)}</h1>
            <div class="prod-badges">${badges(p)}</div>
            <p class="lead">${esc(p.tagline)}</p>
            ${priceHtml(p)}
            <div class="prod-actions">${dl ? `<button type="button" class="btn big" data-act="download" data-key="${esc(dl)}">⬇ Download</button>` : actionHtml(p, true)}
              ${p.route && p.status !== "in-development" ? `<a class="btn big ghost" href="${esc(p.route)}">${S.owns(p.id) ? "Open" : "Try the free preview"}</a>` : ""}</div>
            ${S.canBuy(p) || S.owns(p.id) ? "" : `<p class="small muted">${p.status === "in-development" ? "Not available to buy. Nothing is charged for products in development." : "Not on sale yet: the price is proposed and checkout hasn't been set up. Nothing can be charged."}</p>`}
          </div>
        </div>
        <div class="prod-cols">
          <div class="card"><h3>About</h3><p>${esc(p.description || p.tagline)}</p>
            <h3>Features included</h3><ul class="feature-list">${(p.features || []).map(f => `<li>${esc(f)}</li>`).join("")}</ul>
            ${incl.length ? `<h3>In this bundle</h3><ul class="prod-incl">${incl.map(x => `<li><a href="#/store/${esc(x.slug)}">${esc(x.name)}</a> <span class="muted small">${STATUS[x.status] && x.status === "in-development" ? "(in development)" : ""}</span></li>`).join("")}</ul>` : ""}
          </div>
          <div>
            <div class="card"><h3>Compatibility</h3><ul class="feature-list compat">${(p.compat || []).map(c => `<li>${esc(c)}</li>`).join("")}</ul></div>
            <div class="card"><h3>Testing status</h3><p class="small">${esc(p.tested || "")}</p></div>
            <div class="card"><h3>Also included with</h3><p class="small">${alsoIn(p)}</p></div>
          </div>
        </div>
      </div>`;
    LT.markRecent(`#/store/${p.slug}`, p.name);
  }

  // Bundles / Pro that really contain this product (by what they unlock)
  function alsoIn(p) {
    if (p.id === "bundle") return 'Lio Tweaks Pro membership (while subscribed).';
    const has = (b) => b && b.id !== p.id && (p.grants || []).length && p.grants.every(g => (b.grants || []).includes(g));
    const out = ["ultimate-tweaks", "bundle"].map(S.byId).filter(has).map(b => `<a href="#/store/${esc(b.slug)}">${esc(b.name)}</a>`);
    out.push('<a href="#/pro">Lio Tweaks Pro</a>' + (p.status === "in-development" ? " (when released)" : ""));
    return out.join(", ") + ".";
  }

  function renderCompare() {
    const tweaks = S.byId("ultimate-tweaks"), bundle = S.byId("bundle");
    const rows = [
      ["Lio FPS Boost (Windows)", "pack:fps"], ["Lio Ping Reducer (Windows)", "pack:network"], ["Input delay settings (Windows)", "pack:input"],
      ["Lio Control Center (Windows)", "pack:ultimate"], ["Lio Aim Optimizer", "aim"], ["Lio Controller Optimizer", "controller"], ["Lio Macro Studio", "macro"],
      ["PlayStation Optimization", "ps5"]
    ];
    const cell = (p, k) => (p?.grants || []).includes(k) ? '<td class="yes">✓</td>' : '<td class="no">—</td>';
    $("#storeCompare").innerHTML = `<table class="compare"><thead><tr><th>What you get</th><th>Single products</th><th>${esc(tweaks?.name || "")}<br><span class="muted small">${tweaks ? money(tweaks.price) + " once" : ""}</span></th><th>${esc(bundle?.name || "")}<br><span class="muted small">${bundle ? money(bundle.price) + " once" : ""}</span></th><th class="pro-col">Lio Tweaks Pro<br><span class="muted small">$15 / month</span></th></tr></thead><tbody>
      ${rows.map(([n, k]) => `<tr><td>${esc(n)}</td><td>${k === "pack:input" || k === "pack:ultimate" ? '<span class="muted small">Not sold alone</span>' : '<span class="small">Buy separately</span>'}</td>${cell(tweaks, k)}${cell(bundle, k)}<td class="yes">✓</td></tr>`).join("")}
      <tr><td>Products released later</td><td class="small">Buy when released</td><td class="small">Not included</td><td class="small">Not included automatically</td><td class="small">Included while subscribed</td></tr>
      <tr><td>Payment</td><td class="small">One-time</td><td class="small">One-time</td><td class="small">One-time</td><td class="small">Monthly, cancel anytime</td></tr>
      <tr><td>Access after it ends</td><td class="small">Keep forever</td><td class="small">Keep forever</td><td class="small">Keep forever</td><td class="small">Ends when you cancel</td></tr>
    </tbody></table>`;
  }

  /* ---------- dashboard downloads ---------- */
  function renderDashboard() {
    const box = $("#dashDownloads");
    if (!box || !LT.state.user) return;
    const keys = S.downloadKeys();
    const order = ["ultimate", "fps", "network", "input"].filter(k => keys.includes(k));
    const tools = S.listed().filter(p => p.route && p.status !== "in-development" && (p.grants || []).every(g => S.keys().has(g)));
    box.innerHTML = (order.length || tools.length)
      ? '<div class="profile-list">' + order.map(k => `<div class="profile-item" data-key="${k}">
          <div><div class="p-name">${esc(PACK_NAME[k])}</div><div class="p-meta">${LT.isPro() ? "Included with Pro" : "Purchased"} · Windows 10/11</div></div>
          <div class="btn-row"><button type="button" class="btn small" data-act="download" data-key="${k}">⬇ Download</button></div></div>`).join("")
        + tools.map(p => `<div class="profile-item"><div><div class="p-name">${esc(p.name)}</div><div class="p-meta">${LT.isPro() ? "Included with Pro" : "Purchased"} · ${esc(KIND[p.kind] || "")}</div></div>
          <div class="btn-row"><a class="btn small" href="${esc(p.route)}">Open</a></div></div>`).join("") + "</div>"
      : '<p class="muted small" style="margin:0">You don\'t own any products yet. <a href="#/store">Browse the store</a>.</p>';
  }

  function onClick(e) {
    const c = e.target.closest("[data-cat]");
    if (c) { cat = c.dataset.cat; document.querySelectorAll("#storeCats [data-cat]").forEach(b => { const on = b === c; b.classList.toggle("active", on); b.setAttribute("aria-pressed", String(on)); }); renderGrid(); return; }
    const btn = e.target.closest("[data-act]"); if (!btn) return;
    if (btn.dataset.act === "download" && btn.dataset.key) { S.download(btn.dataset.key, btn); return; }
    const holder = btn.closest("[data-product]"); if (!holder) return;
    const p = S.byId(holder.dataset.product); if (!p) return;
    if (btn.dataset.act === "buy") buy(p, btn);
    if (btn.dataset.act === "download") { const k = S.downloadFor(p); if (k) S.download(k, btn); }
  }

  // After Stripe sends the buyer back, wait for the webhook to record the purchase
  let returnHandled = false;
  async function handlePurchaseReturn() {
    const q = new URLSearchParams(location.search);
    if (q.get("purchase") !== "success" || returnHandled || !LT.state.authReady) return;
    returnHandled = true;
    history.replaceState(null, "", location.pathname + "#/store");
    if (!LT.state.user) { LT.toast("Payment received! Log in to download your product."); return; }
    const before = S.owned.size;
    LT.msg("#storeMsg", "Payment received! Unlocking your purchase…", "ok");
    for (let i = 0; i < 10; i++) {
      await S.fetchOwned();
      if (S.owned.size > before) break;
      await new Promise(r => setTimeout(r, 2000));
    }
    if (S.owned.size > before) LT.msg("#storeMsg", "Your purchase is unlocked — find it in your Dashboard or below. 🎉", "ok");
    else LT.msg("#storeMsg", "Your payment went through. It can take a minute to unlock — refresh this page shortly.", "ok");
    renderStore(); renderDashboard();
  }

  async function renderHomeTeaser() {
    const box = $("#homePacks"); if (!box) return;
    await S.load();
    const pick = ["bundle", "ultimate-tweaks", "fps", "aim"].map(S.byId).filter(Boolean);
    box.innerHTML = pick.map(p => `<a class="prod-card mini" href="#/store/${esc(p.slug)}">${S.art(p, 44)}<h3>${esc(p.name)}</h3><p>${esc(p.tagline)}</p>${priceHtml(p)}</a>`).join("");
  }

  document.addEventListener("DOMContentLoaded", () => {
    $("#storeList").addEventListener("click", onClick);
    $("#storeDetail").addEventListener("click", onClick);
    $("#dashDownloads").addEventListener("click", onClick);
    renderHomeTeaser();
  });

  LT.on("auth", async () => {
    await S.load();
    await S.fetchOwned();
    if (LT.currentRoute() === "store") renderStore(location.hash.split("/")[2] || "");
    if (LT.currentRoute() === "dashboard") renderDashboard();
    LT.emit("entitlements");
    handlePurchaseReturn();
  });

  LT.routes.store = {
    async onEnter(slug) {
      if (!slug) LT.markRecent("#/store", "Store");
      await renderStore(slug);
      handlePurchaseReturn();
    }
  };
  LT.store.renderDashboard = async () => { await S.load(); renderDashboard(); };
})(window.LT);
