/* =========================================================
   LIO TWEAKS — Download store
   Products, prices and Stripe payment links live in /products.json.
   Purchases are recorded ONLY by the server (Stripe webhook), and the
   pack files are only sent by the server to owners or Pro members.
   ========================================================= */
(function (LT) {
  const { $, $$, esc } = LT;
  const BUNDLED = ["fps", "input", "network"];
  const S = LT.store = { products: [], owned: new Set(), loaded: false };

  const money = (n) => "$" + Number(n).toFixed(2);

  S.load = async () => {
    if (S.loaded) return S.products;
    try {
      const res = await fetch("products.json", { cache: "no-cache" });
      S.products = await res.json();
      S.loaded = true;
    } catch (e) { console.error(e); S.products = []; }
    return S.products;
  };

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

  S.owns = (id) => {
    if (LT.isPro()) return true;
    if (S.owned.has(id)) return true;
    return BUNDLED.includes(id) && S.owned.has("ultimate");
  };

  function buy(product, btn) {
    if (!LT.state.user) {
      LT.toast("Log in or create a free account first, then come back to buy.", "err");
      LT.go("#/account");
      return;
    }
    if (!product.paymentLink) { LT.toast("This pack isn't on sale yet — check back soon.", "err"); return; }
    LT.busy(btn, true, "Opening secure checkout…");
    const u = new URL(product.paymentLink);
    u.searchParams.set("client_reference_id", LT.state.user.id);   // tells the webhook who paid
    if (LT.state.user.email) u.searchParams.set("prefilled_email", LT.state.user.email);
    location.href = u.toString();
  }

  S.download = async (product, btn) => {
    if (!LT.state.user) { LT.go("#/account"); return; }
    LT.busy(btn, true, "Preparing download…");
    try {
      const { data: { session } } = await LT.sb.auth.getSession();
      const res = await fetch(`/api/download?product=${encodeURIComponent(product.id)}`, {
        headers: { Authorization: `Bearer ${session.access_token}` }
      });
      const type = res.headers.get("content-type") || "";
      if (!res.ok || !type.includes("zip")) {
        const body = await res.json().catch(() => null);
        throw new Error(body?.error || "Downloads aren't switched on for this site yet.");
      }
      const blob = await res.blob();
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = product.filename || `Lio-Tweaks-${product.id}.zip`;
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 5000);
      LT.toast(`Downloading ${product.name}. Extract the zip, then run the Apply file.`);
    } catch (e) {
      LT.toast(e.message, "err");
    }
    LT.busy(btn, false);
  };

  function productCard(p) {
    const owned = S.owns(p.id);
    const bundle = p.id === "ultimate";
    const separate = bundle ? S.products.filter(x => (p.includes || []).includes(x.id)).reduce((t, x) => t + x.price, 0) : 0;
    return `<div class="card product${bundle ? " featured" : ""}" data-product="${esc(p.id)}">
      ${bundle ? '<span class="badge">Best value</span>' : ""}${owned ? '<span class="badge owned">Owned</span>' : ""}
      <div class="product-icon">${esc(p.icon || "📦")}</div>
      <h3>${esc(p.name)}</h3>
      <span class="platform-tag">🖥 ${esc(p.platform || "PC only · Windows 10/11")}</span>
      <p>${esc(p.tagline)}</p>
      <div class="product-price">${money(p.price)} <span>one-time</span></div>
      ${bundle && separate > p.price ? `<p class="small y" style="margin-top:-6px">Save ${money(separate - p.price)} vs. buying separately</p>` : ""}
      <ul class="feature-list">${p.features.map(f => `<li>${esc(f)}</li>`).join("")}</ul>
      ${owned
        ? `<button type="button" class="btn block" data-act="download">⬇ Download</button>`
        : p.paymentLink
          ? `<button type="button" class="btn block" data-act="buy">Buy for ${money(p.price)}</button>`
          : `<button type="button" class="btn block ghost" disabled>Coming soon</button>`}
    </div>`;
  }

  async function renderStore() {
    const grid = $("#storeGrid");
    if (!S.loaded) grid.innerHTML = '<div class="spinner"></div>';
    await S.load();
    if (!S.products.length) { grid.innerHTML = '<div class="card"><p>The store is temporarily unavailable. Please refresh.</p></div>'; return; }
    grid.innerHTML = S.products.map(productCard).join("");
    $("#storeProNote").innerHTML = LT.isPro()
      ? '⭐ You\'re a Pro member — <b>every pack is included</b>. Download whatever you like.'
      : 'Pro members get <b>every pack included</b> with their membership. <a href="#/pro">See Lio Tweaks Pro →</a>';
  }

  function renderDashboard() {
    const box = $("#dashDownloads");
    if (!box || !LT.state.user) return;
    const mine = S.products.filter(p => S.owns(p.id));
    box.innerHTML = mine.length
      ? '<div class="profile-list">' + mine.map(p => `<div class="profile-item" data-product="${esc(p.id)}">
          <div><div class="p-name">${esc(p.icon || "")} ${esc(p.name)}</div><div class="p-meta">${LT.isPro() && !S.owned.has(p.id) ? "Included with Pro" : "Purchased"}</div></div>
          <div class="btn-row"><button type="button" class="btn small" data-act="download">⬇ Download</button></div></div>`).join("") + "</div>"
      : '<p class="muted small" style="margin:0">You don\'t own any packs yet. <a href="#/store">Browse the download store</a>.</p>';
  }

  function onClick(e) {
    const btn = e.target.closest("[data-act]"); if (!btn) return;
    const holder = btn.closest("[data-product]"); if (!holder) return;
    const p = S.products.find(x => x.id === holder.dataset.product); if (!p) return;
    if (btn.dataset.act === "buy") buy(p, btn);
    if (btn.dataset.act === "download") S.download(p, btn);
  }

  // After Stripe sends the buyer back, wait for the webhook to record the purchase
  let returnHandled = false;
  async function handlePurchaseReturn() {
    const q = new URLSearchParams(location.search);
    if (q.get("purchase") !== "success" || returnHandled || !LT.state.authReady) return;
    returnHandled = true;
    history.replaceState(null, "", location.pathname + "#/store");
    if (!LT.state.user) { LT.toast("Payment received! Log in to download your pack."); return; }
    const before = S.owned.size;
    LT.msg("#storeMsg", "Payment received! Unlocking your download…", "ok");
    for (let i = 0; i < 10; i++) {
      await S.fetchOwned();
      if (S.owned.size > before) break;
      await new Promise(r => setTimeout(r, 2000));
    }
    if (S.owned.size > before) LT.msg("#storeMsg", "Your pack is unlocked — click Download below. 🎉", "ok");
    else LT.msg("#storeMsg", "Your payment went through. Downloads can take a minute to unlock — refresh this page shortly.", "ok");
    renderStore(); renderDashboard();
  }

  async function renderHomeTeaser() {
    const box = $("#homePacks"); if (!box) return;
    await S.load();
    box.innerHTML = S.products.map(p => `<a class="card link" href="#/store"><span class="icon">${esc(p.icon || "📦")}</span>
      <h3>${esc(p.name)}</h3><p>${esc(p.tagline)}</p><span class="product-price small-price">${money(p.price)}</span>
      <span class="platform-tag" style="margin-left:8px">🖥 PC only</span></a>`).join("");
  }

  document.addEventListener("DOMContentLoaded", () => {
    $("#storeGrid").addEventListener("click", onClick);
    $("#dashDownloads").addEventListener("click", onClick);
    renderHomeTeaser();
  });

  LT.on("auth", async () => {
    await S.load();
    await S.fetchOwned();
    if (LT.currentRoute() === "store") renderStore();
    if (LT.currentRoute() === "dashboard") renderDashboard();
    handlePurchaseReturn();
  });

  LT.routes.store = {
    async onEnter() {
      LT.markRecent("#/store", "Download Store");
      await renderStore();
      handlePurchaseReturn();
    }
  };
  // Dashboard calls this when it opens
  LT.store.renderDashboard = async () => { await S.load(); renderDashboard(); };
})(window.LT);
