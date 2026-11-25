// Address-bar routing inside the hub window: #/<module-id>
// Unknown or malformed addresses fall back to the start page.

export function parseRoute(hash) {
  const m = /^#\/([a-z][a-z0-9-]{1,39})\/?$/.exec(String(hash || ""));
  return m ? m[1] : null;
}

export function resolveRoute(hash, registry, fallback) {
  const id = parseRoute(hash);
  if (id && registry.has(id)) return { id, unknown: false };
  return { id: registry.has(fallback) ? fallback : registry.all()[0]?.id, unknown: !!hash && hash !== "#" && hash !== "#/" };
}

export function routeHref(id) {
  return `#/${id}`;
}
