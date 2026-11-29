// Tiny DOM helpers. Text is always set as text (never as HTML), so nothing a
// user types or a server returns can inject markup. The only HTML ever inserted
// is the app's own static SVG icons (trustedSvg).

export function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v == null) continue;
    if (k === "class") el.className = v;
    else if (k === "text") el.textContent = v;
    else if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2).toLowerCase(), v);
    else el.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of children.flat(Infinity)) {
    if (c == null || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
  return el;
}

export function trustedSvg(svg) {
  const t = document.createElement("template");
  t.innerHTML = svg.trim();
  const node = t.content.firstElementChild;
  if (!node || node.tagName.toLowerCase() !== "svg") throw new Error("icon must be an <svg>");
  node.setAttribute("aria-hidden", "true");
  node.setAttribute("focusable", "false");
  return node;
}

export const STATUS_LABEL = { ready: "Ready", "in-development": "In development", planned: "Planned" };
export const LEVEL_LABEL = { yes: "Supported", partial: "Partly supported", no: "Not supported", planned: "Planned" };

export function statusBadge(m) {
  const text = m.status === "in-development" && m.phase ? `In development · Phase ${m.phase}` : STATUS_LABEL[m.status];
  return h("span", { class: `badge badge-${m.status}`, text });
}

export function levelBadge(level) {
  return h("span", { class: `badge level-${level}`, text: LEVEL_LABEL[level] });
}
