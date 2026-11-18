/* =========================================================
   LIO TWEAKS — Lio PS5 Optimizer: Storage Optimizer tab (free part)

   - The player types numbers from their PS5's Settings › Storage screen.
     Nothing is read from the PS5 and nothing is changed on it.
   - Calculates used / free space against a target (600 GB by default,
     editable) and warns when free space is under 50 GB.
   - Gives general, safe cleanup steps.
   - Freeing space makes room for downloads, updates and captures. It does
     NOT make games run faster, and this page never says it does.

   The per-game planner and saved history are in the full version
   (packs-src/ps5/ps5-full.js → hooks.storage).
   ========================================================= */
(function (LT) {
  const { $, $$, esc } = LT;
  const P = LT.ps5;

  const DEFAULT_TARGET = 600;
  const LOW_FREE = 50;
  const MAX_GB = 20000;
  // Starting estimates of usable space (independent measurements, not Sony figures)
  const MODELS = {
    original: { label: "PS5 (original) or 825 GB Digital Edition", usable: 667 },
    slim: { label: "PS5 Slim with 1 TB", usable: 848 },
    pro: { label: "PS5 Pro (2 TB)", usable: 1890 },
    custom: { label: "Other / I'll type it myself", usable: null }
  };
  const CATS = [["ps5SGames", "Games and Apps"], ["ps5SMedia", "Media Gallery"], ["ps5SSaved", "Saved Data"], ["ps5SOther", "Other"]];
  const KEY = () => "lt_ps5_storage_inputs_" + (LT.state.user?.id || "guest");
  P.sources.usb = "https://www.playstation.com/support/hardware/ps5-extended-storage/";
  P.sources.m2 = "https://www.playstation.com/support/hardware/ps5-install-m2-ssd/";

  const gb = (n) => {
    const v = Math.round(n * 10) / 10;
    return (v >= 1000 ? (v / 1000).toFixed(2).replace(/\.?0+$/, "") + " TB" : (Number.isInteger(v) ? v : v.toFixed(1)) + " GB");
  };
  const num = (v) => { if (v === "" || v === null || v === undefined) return null; const n = Number(String(v).replace(",", ".")); return Number.isFinite(n) ? n : NaN; };

  /* ---------- pure calculation (exposed for tests) ----------
     input: { total, used?, free?, target?, breakdown? {games, media, saved, other} }
     returns { ok:false, field, error } or { ok:true, ...numbers, status, notes[] } */
  function calc(input) {
    const total = num(input.total);
    if (total === null || Number.isNaN(total)) return { ok: false, field: "total", error: "Enter your usable storage in GB (shown on your PS5's Storage screen)." };
    if (total <= 0 || total > MAX_GB) return { ok: false, field: "total", error: "Usable storage must be more than 0 and less than 20,000 GB." };
    let used = num(input.used), free = num(input.free);
    if (used === null && free === null) return { ok: false, field: "value", error: "Enter how much space is used, or how much is free." };
    if (Number.isNaN(used) || Number.isNaN(free)) return { ok: false, field: "value", error: "That doesn't look like a number. Use digits only, for example 512.4" };
    if (used !== null) {
      if (used < 0) return { ok: false, field: "value", error: "Used space can't be negative." };
      if (used > total) return { ok: false, field: "value", error: `Used space (${gb(used)}) can't be more than your usable storage (${gb(total)}).` };
      free = total - used;
    } else {
      if (free < 0) return { ok: false, field: "value", error: "Free space can't be negative." };
      if (free > total) return { ok: false, field: "value", error: `Free space (${gb(free)}) can't be more than your usable storage (${gb(total)}).` };
      used = total - free;
    }
    let target = num(input.target);
    if (target === null) target = DEFAULT_TARGET;
    if (Number.isNaN(target) || target <= 0) return { ok: false, field: "target", error: "Your target must be a number of GB above 0." };
    if (target > total) return { ok: false, field: "target", error: `Your target (${gb(target)}) is more than your usable storage (${gb(total)}). Pick a lower target.` };

    const notes = [];
    const overBy = Math.max(0, used - target);
    const low = free < LOW_FREE;
    const toLowSafe = low ? LOW_FREE - free : 0;
    const status = low ? "low" : overBy > 0 ? "over" : "ok";
    const headroom = total - target;
    if (headroom < 100) notes.push(`Staying at ${gb(target)} leaves only ${gb(headroom)} free. One large game or update can need more than that, so you may want a lower target.`);

    let breakdown = null;
    const b = input.breakdown || {};
    const parts = { games: num(b.games), media: num(b.media), saved: num(b.saved), other: num(b.other) };
    const given = Object.entries(parts).filter(([, v]) => v !== null);
    if (given.some(([, v]) => Number.isNaN(v) || v < 0)) return { ok: false, field: "breakdown", error: "Breakdown numbers must be 0 or more." };
    if (given.length) {
      const sum = given.reduce((t, [, v]) => t + v, 0);
      breakdown = { ...parts, sum };
      if (sum > used + 1) notes.push(`Your breakdown adds up to ${gb(sum)}, which is more than your used space (${gb(used)}). Double-check the numbers on your Storage screen.`);
    }
    return {
      ok: true, total, used, free, target, overBy, low, toLowSafe,
      needToFree: Math.max(overBy, toLowSafe),
      pctUsed: used / total * 100, pctTarget: target / total * 100,
      status, notes, breakdown
    };
  }

  /* ---------- general cleanup tips (Guided) ---------- */
  const TIPS = [
    { safe: "Safe", title: "Delete games you no longer play",
      how: "Settings › Storage › Console Storage › Games and Apps. Select the games, then Delete.",
      why: "You can download them again later from your Game Library. Disc games need the disc, and PlayStation Plus catalogue games need an active subscription while the game is still in the catalogue." },
    { safe: "Safe", title: "Remove parts of a game you don't use",
      how: "Game Library › highlight the game › press Options › Manage Game Content. Delete parts you don't need, such as a finished campaign.",
      why: "Only some games split into parts. Your progress isn't stored in these files." },
    { safe: "Safe", title: "Move PS4 games to USB extended storage",
      how: "Connect a USB drive formatted as USB extended storage, then move PS4 games to it.",
      why: "PS4 games can be played directly from USB extended storage.", src: "usb" },
    { safe: "Safe", title: "Store PS5 games you've finished on USB extended storage",
      how: "Move finished PS5 games to the USB drive to keep them without re-downloading.",
      why: "PS5 games can't be played from USB — copy them back to console storage when you want to play again.", src: "usb" },
    { safe: "Safe", title: "Clear out old screenshots and clips",
      how: "Open Media Gallery, select old captures, then Delete. You can also turn down automatic captures in Settings › Captures and Broadcasts.",
      why: "Video clips add up fast, especially 4K ones. Copy any you want to keep to a USB drive first." },
    { safe: "Careful", title: "Saved data — back it up before deleting anything",
      how: "Settings › Saved Data and Game/App Settings. Back up to cloud storage (PlayStation Plus) or a USB drive first.",
      why: "Saved data is your game progress and is usually small. Deleting it without a backup can't be undone, so it's never a first step." },
    { safe: "Long term", title: "Add an M.2 SSD",
      how: "If you're always short of space, an M.2 SSD that meets Sony's requirements adds space you can play PS5 games from.",
      why: "Check Sony's current requirements before buying.", src: "m2" }
  ];
  const NEVER = "Don't use Safe Mode's Reset PS5 options to free space — they erase everything on the console. Lio Tweaks never recommends them for storage.";
  const HONEST = "Freeing storage gives you room for downloads, game updates and captures. It doesn't make games run faster or raise FPS.";

  /* ---------- UI ---------- */
  const load = () => { try { return JSON.parse(localStorage.getItem(KEY()) || "{}"); } catch (e) { return {}; } };
  const save = (v) => { try { localStorage.setItem(KEY(), JSON.stringify(v)); } catch (e) { /* storage blocked: fine */ } };
  const S = P.storage = { calc, TIPS, DEFAULT_TARGET, LOW_FREE, MODELS, last: null, gb };

  S.render = (el) => {
    const v = load();
    const opt = (pairs, sel) => pairs.map(([k, t]) => `<option value="${k}"${k === sel ? " selected" : ""}>${esc(t)}</option>`).join("");
    el.innerHTML = P.panelHead("storage", "reading", "Type in the numbers from your PS5's <b>Settings › Storage</b> screen. Lio Tweaks can't read or change your PS5 — this page does the maths and suggests safe cleanup steps.") + `
    <div class="ps5-two">
      <form class="card" id="ps5StForm" novalidate>
        <h3>Storage Calculator <span class="badge free">Free</span></h3>
        <label for="ps5StModel">PS5 model</label>
        <select id="ps5StModel">${opt(Object.entries(MODELS).map(([k, m]) => [k, m.label]), v.model || "")}</select>
        <label for="ps5StTotal">Usable storage (GB)</label>
        <input id="ps5StTotal" type="number" inputmode="decimal" min="1" step="0.1" value="${esc(v.total ?? "")}" placeholder="e.g. 667">
        <p class="small muted" id="ps5StTotalHint">Picking a model fills in a typical number. If your Storage screen shows a different total, use yours.</p>
        <label for="ps5StMode">I know my…</label>
        <select id="ps5StMode">${opt([["used", "Used space"], ["free", "Free space"]], v.mode || "used")}</select>
        <label for="ps5StValue" id="ps5StValueLabel">Used space (GB)</label>
        <input id="ps5StValue" type="number" inputmode="decimal" min="0" step="0.1" value="${esc(v.value ?? "")}" placeholder="e.g. 512.4">
        <label for="ps5StTarget">Your target (GB)</label>
        <input id="ps5StTarget" type="number" inputmode="decimal" min="1" step="1" value="${esc(v.target ?? DEFAULT_TARGET)}">
        <p class="small muted">Lio Tweaks recommends keeping used space at or under <b>600 GB</b>. Change it if you like.</p>
        <details class="ps5-details"${CATS.some(([id]) => v[id]) ? " open" : ""}><summary>Optional: what's using the space</summary>
          <p class="small muted">Your Storage screen splits space into these groups.</p>
          <div class="field-row">${CATS.map(([id, label]) => `<div><label for="${id}">${esc(label)} (GB)</label><input id="${id}" type="number" inputmode="decimal" min="0" step="0.1" value="${esc(v[id] ?? "")}"></div>`).join("")}</div>
        </details>
        <div class="btn-row"><button type="submit" class="btn block">Calculate</button></div>
        <div class="btn-row"><button type="button" class="btn small ghost" id="ps5StTarget600">Reset target to 600 GB</button><button type="button" class="btn small ghost" id="ps5StClear">Clear</button></div>
        <p class="msg" id="ps5StMsg"></p>
        <p class="small muted">Your numbers are remembered on this device only.</p>
      </form>
      <div>
        <div class="results" id="ps5StOut"><div class="empty">Your storage results will appear here.</div></div>
      </div>
    </div>
    <div id="ps5StTips"></div>
    <div id="ps5StExtra"></div>`;

    const f = (id) => $("#" + id, el);
    const syncMode = () => { f("ps5StValueLabel").textContent = f("ps5StMode").value === "free" ? "Free space (GB)" : "Used space (GB)"; };
    f("ps5StMode").onchange = () => { syncMode(); };
    f("ps5StModel").onchange = () => {
      const m = MODELS[f("ps5StModel").value];
      if (m && m.usable) { f("ps5StTotal").value = m.usable; f("ps5StTotalHint").textContent = `Typical usable space for this model is about ${gb(m.usable)}. If your Storage screen shows a different total, use yours.`; }
      else f("ps5StTotalHint").textContent = "Type the total usable storage your Storage screen shows.";
    };
    f("ps5StTarget600").onclick = () => { f("ps5StTarget").value = DEFAULT_TARGET; LT.toast("Target set to 600 GB."); };
    f("ps5StClear").onclick = () => { save({}); S.last = null; S.render(el); LT.toast("Cleared."); };
    f("ps5StForm").onsubmit = (e) => { e.preventDefault(); S.run(el); };
    syncMode();
    el.querySelector("#ps5StTips").innerHTML = tipsHtml();
    if (P.isFull() && P.hooks.storage) P.hooks.storage(f("ps5StExtra"));
    else f("ps5StExtra").innerHTML = P.lockCard("storageExtra", "Per-game storage planner");
    if (S.last) S.show(el, S.last);
  };

  S.read = (el) => {
    const f = (id) => $("#" + id, el).value.trim();
    const mode = f("ps5StMode");
    return {
      model: f("ps5StModel"), total: f("ps5StTotal"), mode, value: f("ps5StValue"), target: f("ps5StTarget"),
      ps5SGames: f("ps5SGames"), ps5SMedia: f("ps5SMedia"), ps5SSaved: f("ps5SSaved"), ps5SOther: f("ps5SOther")
    };
  };

  S.run = (el) => {
    const v = S.read(el);
    LT.clearInvalid($("#ps5StForm", el));
    const r = calc({
      total: v.total, used: v.mode === "used" ? v.value : null, free: v.mode === "free" ? v.value : null, target: v.target,
      breakdown: { games: v.ps5SGames, media: v.ps5SMedia, saved: v.ps5SSaved, other: v.ps5SOther }
    });
    if (!r.ok) {
      const map = { total: "ps5StTotal", value: "ps5StValue", target: "ps5StTarget", breakdown: "ps5SGames" };
      if (r.field === "breakdown") $("details.ps5-details", el).open = true;
      LT.invalid($("#" + map[r.field], el), $("#ps5StMsg", el), r.error);
      return null;
    }
    save(v);
    S.last = r;
    LT.msg($("#ps5StMsg", el), "Calculated.", "ok");
    S.show(el, r);
    LT.emit("ps5-storage", r);
    if (window.innerWidth < 900) $("#ps5StOut", el).scrollIntoView({ behavior: "smooth" });
    return r;
  };

  function statusItem(r) {
    if (r.low) return P.item("bad", "Free space", `${gb(r.free)} free — under ${LOW_FREE} GB`,
      "New downloads and game updates may fail, or ask you to make space first.",
      `Free up at least ${gb(r.toLowSafe)} to get back above ${LOW_FREE} GB free${r.overBy > 0 ? `, or ${gb(r.overBy)} to reach your target` : ""}.`, "reading");
    if (r.overBy > 0) return P.item("check", "Your target", `${gb(r.used)} used — ${gb(r.overBy)} over your ${gb(r.target)} target`,
      "You still have room, but you're past the amount you wanted to keep under.",
      `Free up about ${gb(r.overBy)} to get back to your target.`, "reading");
    return P.item("good", "Your target", `${gb(r.used)} used — within your ${gb(r.target)} target`,
      `${gb(r.target - r.used)} left before you reach your target, and ${gb(r.free)} free in total.`, "", "reading");
  }

  S.show = (el, r) => {
    const box = $("#ps5StOut", el); if (!box) return;
    const usedPct = Math.min(100, r.pctUsed), tgtPct = Math.min(100, r.pctTarget);
    const bar = `<div class="ps5-sbar${r.low ? " low" : r.overBy > 0 ? " over" : ""}" role="img" aria-label="${esc(`${gb(r.used)} used of ${gb(r.total)}, target ${gb(r.target)}`)}">
        <i class="ps5-sbar-used" style="width:${usedPct.toFixed(1)}%"></i>
        <b class="ps5-sbar-target${tgtPct > 75 ? " end" : tgtPct < 25 ? " start" : ""}" style="left:${tgtPct.toFixed(1)}%"><span>Target ${esc(gb(r.target))}</span></b>
      </div>
      <div class="ps5-sbar-legend"><span><i class="k-used"></i>Used ${esc(gb(r.used))} (${Math.round(r.pctUsed)}%)</span><span><i class="k-free"></i>Free ${esc(gb(r.free))}</span><span>Total ${esc(gb(r.total))}</span></div>`;
    let breakdownHtml = "";
    if (r.breakdown) {
      const names = { games: "Games and Apps", media: "Media Gallery", saved: "Saved Data", other: "Other" };
      const rows = Object.entries(names).filter(([k]) => r.breakdown[k] !== null)
        .map(([k, n]) => `<tr><th>${esc(n)}</th><td>${esc(gb(r.breakdown[k]))}</td><td>${r.used > 0 ? Math.round(r.breakdown[k] / r.used * 100) : 0}% of used</td></tr>`).join("");
      const hints = [];
      if (r.breakdown.media !== null && r.breakdown.media >= 20) hints.push(P.item("check", "Media Gallery", `${gb(r.breakdown.media)}`, "Screenshots and video clips are taking a fair amount of space.", "Copy the ones you want to a USB drive, then delete the rest in Media Gallery.", "reading"));
      if (r.breakdown.saved !== null && r.breakdown.saved >= 20) hints.push(P.item("check", "Saved Data", `${gb(r.breakdown.saved)}`, "That's more than usual for game saves.", "Back up first, then remove saves for games you'll never play again.", "reading"));
      if (r.breakdown.other !== null && r.breakdown.other >= 50) hints.push(P.item("check", "Other", `${gb(r.breakdown.other)}`, "Lio Tweaks can't tell what's in “Other”.", "Leave it alone. Deleting games and captures is the safe way to free space.", "reading"));
      breakdownHtml = LT.block("What's using the space", `<div class="table-scroll"><table class="settings-table"><tbody>${rows}</tbody></table></div>` + (hints.length ? P.items(hints.join("")) : ""));
    }
    box.innerHTML = LT.block("Your storage", bar + P.items(statusItem(r)), r.low) +
      (r.notes.length ? LT.block("Notes", LT.list(r.notes.map(esc))) : "") + breakdownHtml +
      `<div class="btn-row"><button type="button" class="btn small ghost" id="ps5StCopy">Copy summary</button>${P.isFull() && P.hooks.storageSave ? '<button type="button" class="btn small" id="ps5StSave">Save this check</button>' : ""}</div>
      <p class="disclaimer">${esc(HONEST)}</p>`;
    $("#ps5StCopy", el).onclick = () => P.copy(S.text(r), "Summary copied.");
    if ($("#ps5StSave", el)) $("#ps5StSave", el).onclick = () => P.hooks.storageSave(r);
  };

  S.text = (r) => {
    const lines = [
      "LIO PS5 OPTIMIZER — STORAGE CHECK (your reading)",
      `Used: ${gb(r.used)} of ${gb(r.total)} (${Math.round(r.pctUsed)}%)`,
      `Free: ${gb(r.free)}`,
      `Target: ${gb(r.target)} — ${r.overBy > 0 ? `over by ${gb(r.overBy)}` : "within target"}`
    ];
    if (r.low) lines.push(`WARNING: under ${LOW_FREE} GB free — downloads and updates may fail.`);
    lines.push("", HONEST);
    return lines.join("\n");
  };

  function tipsHtml() {
    return `<div class="card" style="margin-top:20px"><h3>Safe ways to free up space ${P.tag("guided")}</h3>
      <p class="small muted">Do these on your PS5. Start at the top — they're in order from safest. Menu names last checked ${esc(P.lastChecked)} and can change with PS5 updates.</p>
      <ol class="ps5-tips">${TIPS.map(t => `<li><b>${esc(t.title)}</b> <span class="ps5-safe ${t.safe === "Careful" ? "careful" : t.safe === "Long term" ? "long" : ""}">${esc(t.safe)}</span>
        <div>${esc(t.how)}</div><div class="small muted">${esc(t.why)}${t.src ? ` Source: ${P.source(t.src, t.src === "usb" ? "PlayStation: USB extended storage" : "PlayStation: M.2 SSD")}` : ""}</div></li>`).join("")}</ol>
      <div class="result-block warn"><h4>Never needed</h4><p>${esc(NEVER)}</p></div>
      <p class="disclaimer">${esc(HONEST)}</p></div>`;
  }
})(window.LT);
