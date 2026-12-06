/* =========================================================
   LIO TWEAKS — Download Lio Tweaks (#/download)
   The Download button only appears when the Windows installer is
   released: tested automatically on Windows, tested on a real gaming PC,
   and code-signed (public/download/release.json, built from
   packs-src/release.json). The server enforces the same rule.
   Installers are only sent to logged-in owners (/api/download).
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const D = LT.dl = { release: null, version: null };
  const mb = (b) => (b / 1048576).toFixed(1) + " MB";
  const ORDER = ["ultimate", "fps", "network", "input"];

  D.load = async () => {
    const get = async (u) => { try { const r = await fetch(u, { cache: "no-store" }); return r.ok ? await r.json() : null; } catch (e) { return null; } };
    [D.release, D.version] = await Promise.all([get("download/release.json"), get("app-version.json")]);
  };
  D.platform = () => {
    const ua = navigator.userAgent;
    if (/Windows NT/.test(ua)) return /ARM64|aarch64/i.test(ua) ? "windows-arm" : "windows";
    if (/CrOS/.test(ua)) return "chromebook";
    if (/iPhone|iPad|Android/.test(ua) || (navigator.maxTouchPoints > 1 && /Macintosh/.test(ua))) return "mobile";
    if (/Mac OS X/.test(ua)) return "mac";
    return "other";
  };
  // Which installer this account should get: the all-in-one app if they own it
  D.pick = () => {
    if (!LT.store || !LT.store.loaded) return null;
    const keys = LT.store.downloadKeys();
    return ORDER.find(k => keys.includes(k)) || null;
  };
  D.isReleased = () => !!(D.release && D.release.released && D.release.ciTested && D.release.realPcTested && D.release.signed);

  async function sha256Hex(buf) { const h = await crypto.subtle.digest("SHA-256", buf); return [...new Uint8Array(h)].map(b => b.toString(16).padStart(2, "0")).join(""); }

  D.download = async (key, btn) => {
    const info = D.release.installers[key], bar = $("#dlBar"), msg = $("#dlMsg");
    LT.msg(msg, ""); $("#dlProg").classList.remove("hidden"); bar.style.width = "0%";
    LT.busy(btn, true, "Downloading…");
    try {
      if (navigator.onLine === false) throw new Error("You're offline. Connect to the internet and try again.");
      const { data: { session } } = await LT.sb.auth.getSession();
      const res = await fetch(`/api/download?product=${encodeURIComponent(key)}&format=installer`, { headers: { Authorization: `Bearer ${session?.access_token || ""}` }, cache: "no-store" });
      if (res.status === 401) throw new Error("Your login expired. Log in again, then click Download.");
      if (res.status === 403) throw new Error("This account doesn't own this product.");
      if (!res.ok) { const b = await res.json().catch(() => null); throw new Error(b?.error || `The download failed (error ${res.status}). Try again in a minute.`); }
      const total = Number(res.headers.get("content-length")) || info.bytes, chunks = []; let got = 0;
      if (res.body && res.body.getReader) {
        const rd = res.body.getReader();
        for (;;) { const { done, value } = await rd.read(); if (done) break; chunks.push(value); got += value.length; bar.style.width = Math.min(100, Math.round(got / total * 100)) + "%"; $("#dlProgText").textContent = `${mb(got)} of ${mb(total)}`; }
      } else { chunks.push(new Uint8Array(await res.arrayBuffer())); bar.style.width = "100%"; }
      const blob = new Blob(chunks, { type: "application/octet-stream" });
      $("#dlProgText").textContent = "Checking the file…";
      if (crypto && crypto.subtle) {
        const h = await sha256Hex(await blob.arrayBuffer());
        if (h !== info.sha256) throw new Error("The file didn't download correctly (its fingerprint doesn't match), so it wasn't saved. Please try again.");
        $("#dlProgText").textContent = "Downloaded and checked ✓";
      } else $("#dlProgText").textContent = "Downloaded (this browser can't check the fingerprint).";
      const a = document.createElement("a"); a.href = URL.createObjectURL(blob); a.download = info.filename; document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 10000);
      LT.msg(msg, `Saved ${info.filename} to your Downloads folder. Next: open it (step 3).`, "ok");
    } catch (e) { LT.msg(msg, e.message, "err"); }
    LT.busy(btn, false);
  };

  function hero() {
    const r = D.release, plat = D.platform(), released = D.isReleased();
    const latest = D.version?.latest;
    const facts = r ? `<div class="dl-facts"><span><b>Installer version</b> ${esc(r.version)}</span>${latest ? `<span><b>Latest tested release</b> ${esc(latest.version)}${latest.released ? ` (${esc(latest.released)})` : ""}</span>` : ""}${Object.keys(r.installers || {}).length ? `<span><b>Size</b> about ${mb(Math.max(...Object.values(r.installers).map(x => x.bytes)))}</span>` : ""}<span><b>Windows</b> 10 or 11, 64-bit</span></div>` : "";
    const gate = r ? `<ul class="dl-gate">${[["ciTested", "Installs, opens and uninstalls on Windows test machines"], ["realPcTested", "Tested on a real Windows 11 gaming PC"], ["signed", "Code-signed, so Windows trusts it"]].map(([k, t]) => `<li class="${r[k] ? "ok" : ""}"><span>${r[k] ? "✓" : "…"}</span>${esc(t)}</li>`).join("")}</ul>` : "";
    let action;
    if (!r) action = `<p class="msg err">Couldn't load the download information. Refresh the page.</p>`;
    else if (r.paused) action = `<div class="dl-wait"><h3>Downloads are being rebuilt</h3><p>${esc(r.pausedNote || "The Windows packages are being rebuilt and tested.")} Nothing is offered until the new packages pass testing.</p>
        <p class="small muted">Your purchases are safe and stay on your account.</p></div>`;
    else if (!released) action = `<div class="dl-wait"><h3>The Windows installer is being tested</h3><p>The Download button appears here as soon as all three checks are done. Nothing is offered before that.</p>${gate}
        <p class="small muted">Already a customer? Your current downloads (zip version, extract and double-click) are in your <a href="#/dashboard">Dashboard</a>.</p></div>`;
    else if (plat !== "windows") action = `<div class="dl-wait"><h3>Open this page on your Windows PC</h3><p>${plat === "chromebook" ? "Chromebooks can't run Windows apps." : plat === "mobile" ? "Phones and tablets can't run Windows apps." : plat === "mac" ? "Macs can't run this Windows app." : plat === "windows-arm" ? "Windows on ARM isn't tested yet." : "This device doesn't look like a Windows PC."} The browser tools (<a href="#/optimize">Optimization Center</a>, <a href="#/aim">Aim Optimizer</a>, <a href="#/macros">Macro Studio</a>) work here.</p></div>`;
    else if (!LT.state.user) action = `<a class="btn big buy dl-big" href="#/account">Log in to download</a><p class="small muted">Lio Tweaks Optimizer is included with Lio FPS Boost, Lio Ping Reducer, Lio Ultimate Tweaks, the Ultimate Bundle and Pro.</p>`;
    else { const k = D.pick();
      action = k ? `<button type="button" class="btn big buy dl-big" id="dlBtn" data-key="${esc(k)}">⬇ Download for Windows</button>
        <p class="small muted">${esc(LT.store.PACK_NAME[k] || k)} · ${esc(r.installers[k].filename)} · ${mb(r.installers[k].bytes)}<br>SHA-256: <code>${esc(r.installers[k].sha256)}</code></p>
        <div class="dl-prog hidden" id="dlProg"><div class="ps-progress"><div class="ps-bar" id="dlBar"></div></div><span id="dlProgText"></span></div><p class="msg" id="dlMsg"></p>`
        : `<a class="btn big buy dl-big" href="#/store">Get Lio Tweaks</a><p class="small muted">This account doesn't own a Windows product yet.</p>`; }
    return `<div class="dl-hero"><div class="dl-hero-text"><span class="eyebrow">Lio Tweaks Optimizer for Windows</span><h1>DOWNLOAD <span class="glow">LIO TWEAKS</span></h1>
      <p>Scan your PC, read every change before it's made, and undo anything with one click.</p>${facts}</div><div class="dl-hero-action">${action}</div></div>`;
  }

  function render() {
    const root = $("#dlRoot"); if (!root) return;
    const released = D.isReleased(), plat = D.platform();
    root.innerHTML = hero() + `
      ${plat !== "windows" && plat !== "windows-arm" ? `<div class="notice"><b>${plat === "chromebook" ? "Chromebook" : plat === "mobile" ? "Phone or tablet" : plat === "mac" ? "Mac" : "This device"}:</b> Lio Tweaks Optimizer is a Windows app. You can read this page here and download on your Windows PC later.</div>` : ""}
      <h2 class="oc-h2" style="margin-top:34px">Install in 5 steps</h2>
      <ol class="dl-steps">
        <li><b>Visit this page on your Windows PC</b><span>Log in with the account you bought Lio Tweaks with.</span></li>
        <li><b>Click Download for Windows</b><span>The installer saves to your Downloads folder. The page checks the file's fingerprint.</span></li>
        <li><b>Open the installer</b><span>Click it in your browser's download bar, or double-click it in Downloads. Click <b>Yes</b> when Windows asks for permission to install. If Windows or your antivirus shows any security warning, stop and see Troubleshooting.</span></li>
        <li><b>Follow the installer</b><span>Click Next and Install. It goes into Program Files and adds Lio Tweaks to your Start menu.</span></li>
        <li><b>Launch Lio Tweaks</b><span>Leave “Open now” ticked at the end, or use the button below, or Start menu › Lio Tweaks.</span>
          ${released && plat === "windows" ? `<a class="btn" href="liotweaks://launch" id="dlLaunch">▶ Launch Lio Tweaks</a><span class="small muted">Your browser asks “Open Lio Tweaks?” — click Open. Only works after installing.</span>` : `<span class="small muted">A Launch Lio Tweaks button appears here when the installer is released.</span>`}</li>
      </ol>
      <div class="dl-shots"><figure><img src="download/img/0-optimize.png" alt="Lio Tweaks Optimizer: Optimize tab" loading="lazy"><figcaption>The app after it opens (screenshot from a Windows test machine)</figcaption></figure>
        <figure><img src="download/img/center-2-fps-scan.png" alt="FPS Boost tab after a scan" loading="lazy"><figcaption>FPS Boost: scan, presets, explain before applying</figcaption></figure>
        <figure><img src="download/img/center-1-health.png" alt="PC Health Check tab" loading="lazy"><figcaption>PC Health Check</figcaption></figure></div>
      <div class="oc-two" style="margin-top:22px">
        <div class="card"><h3>Windows compatibility</h3><table class="oc-table">
          <tr><th>Windows</th><td>Windows 10 or 11, 64-bit</td></tr><tr><th>Windows on ARM</th><td class="na">Not tested yet</td></tr>
          <tr><th>Permissions</th><td>Administrator approval to install and to change settings (the app explains each change first)</td></tr>
          <tr><th>Disk space</th><td>Under 5 MB</td></tr><tr><th>Internet</th><td>Only to download, check for updates, and the network test</td></tr>
          <tr><th>Tested on</th><td>${D.release?.testedOn ? esc(D.release.testedOn) : "Windows Server 2022 and 2025 test machines. Real gaming PC test pending."}</td></tr></table>
          <p class="small muted">Not for Chromebook, Mac, phones, PS5 or Xbox.</p></div>
        <div class="card"><h3>Updating</h3><p class="small">In the app: <b>Updates</b> tab › <b>Check for Updates</b>. It shows the latest tested version and what's new. <b>Get the update</b> asks first, then opens this page. Lio Tweaks never installs updates by itself. Your backups and Undo are kept.</p>
          ${D.version?.next ? `<p class="small"><b>Coming next (${esc(D.version.next.version)}, ${esc(D.version.next.status)}):</b></p><ul class="feature-list">${(D.version.next.whatsNew || []).map(x => `<li>${esc(x)}</li>`).join("")}</ul>` : ""}</div>
      </div>
      <div class="card" style="margin-top:20px"><h3>Troubleshooting</h3>
        ${[["The download fails or stops", "Check your internet connection and click Download again. Pause VPNs or download blockers for this site. If it says your login expired, log in again."],
           ["“The file didn't download correctly”", "The file was damaged on the way, so it wasn't saved. Click Download again."],
           ["Windows or your antivirus shows a security warning", "Stop. Don't click past it and don't turn your antivirus off. Make sure you downloaded it from this page while logged in, then send the exact warning text to Lio Tweaks support on Discord (https://discord.gg/meK8HTgKV)."],
           ["Windows asks “Do you want to allow this app to make changes?”", "That's normal: the installer puts Lio Tweaks in Program Files. Click Yes. On a family or school PC, the person with the administrator password types it in."],
           ["The app doesn't open", "Start menu › Lio Tweaks › your product. If it still doesn't open, open the log folder (C:\\ProgramData\\LioTweaks\\logs) and send the newest file to support."],
           ["The Launch button does nothing", "It only works after installing. Your browser may ask to open Lio Tweaks — click Open. You can always use the Start menu."],
           ["I'm on a Chromebook, Mac or phone", "Lio Tweaks Optimizer only runs on Windows PCs. Download it later on your PC. The browser tools work on any device."]]
          .map(([q, a]) => `<details class="oc-fix"><summary><span class="oc-fix-title">${esc(q)}</span></summary><p class="oc-steps">${esc(a)}</p></details>`).join("")}</div>`;
    const b = $("#dlBtn"); if (b) b.addEventListener("click", () => D.download(b.dataset.key, b));
  }

  LT.on("entitlements", () => { if (LT.currentRoute() === "download") render(); });
  LT.on("auth", () => { if (LT.currentRoute() === "download") render(); });
  LT.routes.download = { async onEnter() { LT.markRecent("#/download", "Download Lio Tweaks"); if (!D.release) await D.load(); render(); } };
})(window.LT);
