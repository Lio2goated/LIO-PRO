// Which web address this copy of the site is served from.
// Kept in its own file (no Stripe / Supabase imports) so it can be tested on its own.

// The site's main (production) address. Netlify sets URL for every deploy,
// and it is ALWAYS the live address, even on branch deploys.
export function siteUrl() {
  return (process.env.URL || "http://localhost:8888").replace(/\/$/, "");
}

// The address a request should be answered with.
//   Production (or unknown): the main address, exactly as before.
//   Branch deploys / deploy previews (e.g. https://store-test--liostweaks.netlify.app):
//   the address the request came in on, so a test branch reads ITS OWN
//   products.json and sends buyers back to itself, never to the live site.
// Only addresses that belong to this Netlify site (https://<something>--<site>.netlify.app)
// are accepted; anything else falls back to the main address.
export function siteUrlFor(req, context) {
  const deployContext = context?.deploy?.context;
  const siteName = context?.site?.name;
  if (!deployContext || deployContext === "production" || !siteName) return siteUrl();
  try {
    const u = new URL(req.url);
    if (u.protocol === "https:" && u.hostname.toLowerCase().endsWith(`--${siteName.toLowerCase()}.netlify.app`)) return u.origin;
  } catch (e) { /* bad URL: use the main address */ }
  return siteUrl();
}
