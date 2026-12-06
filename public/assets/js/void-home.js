/* =========================================================
   VOID GAMING TWEAKS - homepage motion
   Fades sections in as they scroll into view. Does nothing for
   visitors who ask for reduced motion (void.css shows everything).
   ========================================================= */
(function () {
  function start() {
    const items = Array.from(document.querySelectorAll(".reveal"));
    const reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduce || !("IntersectionObserver" in window)) { items.forEach(el => el.classList.add("in")); return; }
    const io = new IntersectionObserver((entries) => {
      entries.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); } });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    items.forEach(el => io.observe(el));
  }
  // in-page links (e.g. the hero's "Get the Ultimate Bundle") scroll without touching the #/ router
  document.addEventListener("click", (e) => {
    const a = e.target.closest && e.target.closest("a[data-scroll]");
    if (!a) return;
    const el = document.getElementById(a.dataset.scroll);
    if (el) { e.preventDefault(); el.scrollIntoView({ behavior: "smooth", block: "start" }); }
  });
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
