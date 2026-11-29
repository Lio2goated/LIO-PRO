// Module registry. Every section of Lio Hub (Lio Tweaks, Macro Studio, each device...)
// is a self-contained module. Adding a section = adding one module file to modules/index.js.
//
// A module is a plain object:
// {
//   id:        "macro-studio"            unique, lowercase-with-dashes (used in the address: #/macro-studio)
//   name:      "Macro Studio"
//   group:     "main" | "devices" | "system"   where it appears in the sidebar
//   order:     10                        position inside its group
//   icon:      "<svg ...>"               static, trusted markup shipped with the app
//   status:    "ready" | "in-development" | "planned"   shown honestly in the interface
//   phase:     1                         (optional) build phase for in-development modules
//   summary:   "One line about the module"
//   features:  ["macros", ...]           (optional) keys from capabilities.js this module relies on
//   mount(el, ctx) -> optional cleanup function
// }

import { FEATURES } from "./capabilities.js";

export const GROUPS = ["main", "devices", "system"];
export const STATUSES = ["ready", "in-development", "planned"];
const ID = /^[a-z][a-z0-9-]{1,39}$/;

export function validateModule(m) {
  const problems = [];
  if (!m || typeof m !== "object") return ["module is not an object"];
  if (!ID.test(m.id || "")) problems.push(`id "${m.id}" must be lowercase letters, numbers and dashes`);
  if (!m.name || typeof m.name !== "string") problems.push("name is required");
  if (!GROUPS.includes(m.group)) problems.push(`group must be one of ${GROUPS.join(", ")}`);
  if (!STATUSES.includes(m.status)) problems.push(`status must be one of ${STATUSES.join(", ")}`);
  if (typeof m.order !== "number") problems.push("order must be a number");
  if (typeof m.icon !== "string" || !m.icon.trim().startsWith("<svg")) problems.push("icon must be an <svg> string");
  if (typeof m.summary !== "string" || !m.summary) problems.push("summary is required");
  if (typeof m.mount !== "function") problems.push("mount(el, ctx) is required");
  if (m.status === "in-development" && typeof m.phase !== "number") problems.push("in-development modules need a phase number");
  for (const f of m.features || []) if (!FEATURES[f]) problems.push(`unknown feature "${f}"`);
  return problems;
}

export function createRegistry(modules) {
  const list = [];
  const seen = new Set();
  for (const m of modules) {
    const problems = validateModule(m);
    if (problems.length) throw new Error(`Module "${m?.id ?? "?"}" is invalid: ${problems.join("; ")}`);
    if (seen.has(m.id)) throw new Error(`Duplicate module id "${m.id}"`);
    seen.add(m.id);
    list.push(Object.freeze({ ...m }));
  }
  list.sort((a, b) => GROUPS.indexOf(a.group) - GROUPS.indexOf(b.group) || a.order - b.order || a.name.localeCompare(b.name));
  return Object.freeze({
    all: () => list.slice(),
    get: (id) => list.find((m) => m.id === id) || null,
    group: (g) => list.filter((m) => m.group === g),
    has: (id) => seen.has(id),
  });
}
