/* =========================================================
   VOID GAMING TWEAKS — Downloads (#/download)
   Lists the four Windows packages (zips) with their SHA-256 fingerprints and how to install them.
   A Download button appears only when downloads are open (public/download/release.json: not paused,
   released, tested on Windows test machines AND on real Windows 10/11 PCs). The server enforces access
   (/api/download): only logged-in owners get a package. Packages are plain scripts and are NOT code-signed.
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const D = LT.dl = { release: null, packages: null };
  const kb = (b) => Math.max(1, Math.round(b / 1024)) + " KB";
  const ORDER = ["ultimate", "fps", "input", "network"];   // Void Optimizer first

  D.load = async () => {
    const get = async (u) => { try { const r = await fetch(u, { cache: "no-store" }); return r.ok ? await r.json() : null; } catch (e) { return null; } };
    [D.release, D.packages] = await Promise.all([get("download/release.json"), get("download/void-packages.json")]);
  };
  D.platform = () => {
    const ua = navigator.userAgent;
    if (/Windows NT/.test(ua)) return /ARM64|aarch64/i.test(ua) ? "windows-arm" : "windows";
    if (/CrOS/.test(ua)) return "chromebook";
    if (/iPhone|iPad|Android/.test(ua) || (navigator.maxTouchPoints > 1 && /Macintosh/.test(ua))) return "mobile";
    if (/Mac OS X/.test(ua)) return "mac";
    return "other";
  };
  D.owned = () => (LT.store && LT.store.loaded ? LT.store.downloadKeys() : []);
  // Open only when not paused, released, and tested on test machines AND real Windows 10/11 PCs. Signing is not required or promised.
  D.isOpen = () => !!(D.release && !D.release.paused && D.release.released && D.release.ciTested && D.release.realPcTested);
  const pkgs = () => (D.packages?.packages || []).slice().sort((a, b) => ORDER.indexOf(a.downloadKey) - ORDER.indexOf(b.downloadKey));

  async function sha256Hex(buf) { const h = await crypto.subtle.digest("SHA-256", buf); return [...new Uint8Array(h)].map(b => b.toString(16).padStart(2, "0")).join(""); }

  D.download = async (key, btn) => {
    const info = pkgs().find(p => p.downloadKey === key), box = btn.closest(".vd-pkg"), msg = box.querySelector(".msg");
    LT.msg(msg, ""); LT.busy(btn, true, "Downloading…");
    try {
      if (navigator.onLine === false) throw new Error("You're offline. Connect to the internet and try again.");
      const { data: { session } } = await LT.sb.auth.getSession();
      const res = await fetch(`/api/download?product=${encodeURIComponent(key)}`, { headers: { Authorization: `Bearer ${session?.access_token || ""}` }, cache: "no-store" });
      if (res.status === 401) throw new Error("Your login expired. Log in again, then click Download.");
      if (res.status === 403) throw new Error("This account doesn't own this package.");
      if (!res.ok) { const b = await res.json().catch(() => null); throw new Error(b?.error || `The download failed (error ${res.status}). Try again in a minute.`); }
      const blob = await res.blob();
      if (crypto && crypto.subtle) {
        const h = await sha256Hex(await blob.arrayBuffer());
        if (h !== info.sha256) throw new Error("The file didn't download correctly (its fingerprint doesn't match), so it wasn't saved. Please try again.");
      }
      const a = document.createElement("a"); a.href = URL.createObjectURL(blob); a.download = info.file; document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 10000);
      LT.msg(msg, `Saved ${info.file} and checked its fingerprint. Next: extract it (step 3).`, "ok");
    } catch (e) { LT.msg(msg, e.message, "err"); }
    LT.busy(btn, false);
  };

  function status() {
    const r = D.release;
    if (!r || !D.packages) return `<p class="msg err">Couldn't load the download information. Refresh the page.</p>`;
    const gate = `<ul class="dl-gate">${[["ciTested", "Tested on Windows test machines"], ["realPcTested", "Tested on real Windows 10 and Windows 11 PCs"]]
      .map(([k, t]) => `<li class="${r[k] ? "ok" : ""}"><span>${r[k] ? "✓" : "…"}</span>${esc(t)}</li>`).join("")}</ul>`;
    if (r.paused || !D.isOpen()) return `<div class="dl-wait vd-wait"><h3>${r.paused ? "Downloads are being rebuilt and tested" : "Downloads open after testing"}</h3>
      <p>Nothing can be downloaded yet. The packages below are being tested; downloads open only after they pass on real Windows 10 and 11 PCs.</p>${gate}
      <p class="small muted">Your purchases are safe and stay on your account.</p></div>`;
    return "";
  }

  function pkgCard(p, plat) {
    const open = D.isOpen(), mine = D.owned().includes(p.downloadKey);
    let act = "";
    if (open) {
      if (plat !== "windows") act = `<p class="small muted">Open this page on your Windows PC to download.</p>`;
      else if (!LT.state.user) act = `<a class="v-btn sm" href="#/account">Log in to download</a>`;
      else if (mine) act = `<button type="button" class="v-btn sm vd-dl" data-key="${esc(p.downloadKey)}">Download ${esc(p.file)}</button>`;
      else act = `<a class="v-btn sm ghost" href="#/shop">See it in the store</a>`;
    } else act = `<span class="v-badge test">In testing</span>`;
    return `<div class="vd-pkg"><div class="vd-pkg-top"><h3>${esc(p.name)}</h3>${act}</div>
      <dl class="vd-facts"><dt>File</dt><dd>${esc(p.file)}</dd><dt>Version</dt><dd>${esc(D.packages.version)}</dd><dt>Size</dt><dd>${kb(p.bytes)}</dd>
      <dt>SHA-256</dt><dd><code>${esc(p.sha256)}</code></dd></dl><p class="msg"></p></div>`;
  }

  function render() {
    const root = $("#dlRoot"); if (!root) return;
    const plat = D.platform();
    root.innerHTML = `
      <div class="vd-head"><span class="v-eyebrow"><span class="dot"></span>Void Gaming Tweaks for Windows</span>
        <h1>Downloads</h1><p>Every package is a zip of plain, readable scripts. Check its SHA-256 fingerprint, extract it, and run it. Every change can be undone.</p></div>
      ${status()}
      ${plat !== "windows" && plat !== "windows-arm" ? `<div class="notice"><b>${plat === "chromebook" ? "Chromebook" : plat === "mobile" ? "Phone or tablet" : plat === "mac" ? "Mac" : "This device"}:</b> the packages only run on Windows PCs. You can read this page here and download on your Windows PC later.</div>` : ""}
      <h2 class="vd-h2">Packages</h2>
      <div class="vd-pkgs">${pkgs().map(p => pkgCard(p, plat)).join("")}</div>
      <p class="small muted">Void Optimizer has every change in one app. The Ultimate Bundle gives you all four packages. These files are not code-signed: the fingerprints above are how you check them.</p>

      <h2 class="vd-h2">Install in 6 steps</h2>
      <ol class="vs-steps">
        <li>On your Windows PC, log in with the account you bought with and download your package from this page.</li>
        <li>Check the fingerprint. In PowerShell, run <code>Get-FileHash .\\Downloads\\Void-Optimizer.zip</code> (use your file's name). It must match the SHA-256 above.</li>
        <li>Right-click the zip, choose <b>Extract All</b>, then <b>Extract</b>. Don't run anything from inside the zip.</li>
        <li>Open the extracted folder and double-click <b>Void Gaming Tweaks.bat</b>. Click <b>Yes</b> when Windows asks for permission.</li>
        <li>The app scans first. Click any change to read what it does, then apply what you want. Every change is checked after it's applied.</li>
        <li>Restart if the app asks. To put everything back, open the app and click <b>Undo All</b>.</li>
      </ol>

      <div class="vs-grid2">
        <section class="vs-sec"><h2>Compatibility</h2><ul class="v-feat">
          <li>Windows 10 or Windows 11 PC (uses Windows PowerShell 5.1, built into Windows)</li>
          <li>Administrator permission (someone with the administrator password can approve the prompt)</li>
          <li>Windows on ARM: not tested yet</li><li>Not for Chromebook, Mac, phones, PlayStation or Xbox</li></ul></section>
        <section class="vs-sec"><h2>Bought Lio Tweaks before?</h2><ul class="v-feat">
          <li>Your account and purchases stay the same; Lio Tweaks is now Void Gaming Tweaks.</li>
          <li>Every package includes <b>Extras › Undo old Lio Tweaks version (v1).bat</b> to undo the old packs' changes.</li>
          <li>Backups made by the newer app stay in C:\\ProgramData\\LioTweaks, so Undo keeps working.</li></ul></section>
      </div>

      <div class="card" style="margin-top:20px"><h3>Troubleshooting</h3>
        ${[["The download fails or stops", "Check your internet connection and try again. Pause VPNs or download blockers for this site. If it says your login expired, log in again."],
           ["“The file didn't download correctly”", "The file was damaged on the way, so it wasn't saved. Download it again."],
           ["Windows or your antivirus shows a security warning", "Stop. Don't click past it and don't turn your antivirus off. Check the file's fingerprint, then send the exact warning text to support on Discord (https://discord.gg/meK8HTgKV)."],
           ["Windows asks “Do you want to allow this app to make changes?”", "That's normal: Windows settings like power plans need administrator permission. Click Yes. On a family or school PC, the person with the administrator password types it in."],
           ["The app doesn't open", "Make sure you extracted the zip first. If it still doesn't open, send the newest file from C:\\ProgramData\\LioTweaks\\logs to support."],
           ["I'm on a Chromebook, Mac or phone", "The packages only run on Windows PCs. Download later on your PC. The browser tools work on any device."]]
          .map(([q, a]) => `<details class="oc-fix"><summary><span class="oc-fix-title">${esc(q)}</span></summary><p class="oc-steps">${esc(a)}</p></details>`).join("")}</div>`;
    root.querySelectorAll(".vd-dl").forEach(b => b.addEventListener("click", () => D.download(b.dataset.key, b)));
  }

  LT.on("entitlements", () => { if (LT.currentRoute() === "download") render(); });
  LT.on("auth", () => { if (LT.currentRoute() === "download") render(); });
  LT.routes.download = { async onEnter() { LT.markRecent("#/download", "Downloads"); if (!D.release || !D.packages) await D.load(); render(); } };
})(window.LT);
