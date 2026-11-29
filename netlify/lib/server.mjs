// Shared helpers for the Netlify Functions.
// These run on Netlify's servers — secret keys here are never sent to the browser.
import Stripe from "stripe";
import { createClient } from "@supabase/supabase-js";

let _stripe, _supabase;

export function stripe() {
  if (!_stripe) _stripe = new Stripe(process.env.STRIPE_SECRET_KEY, { httpClient: Stripe.createFetchHttpClient() });
  return _stripe;
}

// Admin client: uses the service_role key, which bypasses RLS.
// That's why ONLY server code (these functions) may use it.
export function supabaseAdmin() {
  if (!_supabase) {
    _supabase = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY, {
      auth: { persistSession: false, autoRefreshToken: false }
    });
  }
  return _supabase;
}

export function json(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" }
  });
}

// Site addresses: siteUrl() = the main (live) address; siteUrlFor(req, context) =
// the address of the deploy answering this request (see site-url.mjs).
import { siteUrl, siteUrlFor } from "./site-url.mjs";
export { siteUrl, siteUrlFor };

// Reads "Authorization: Bearer <token>" and asks Supabase who it belongs to.
// Never trust a user ID sent from the browser — only a verified token.
export async function getUserFromRequest(req) {
  const header = req.headers.get("authorization") || "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : null;
  if (!token) return null;
  try {
    const { data, error } = await supabaseAdmin().auth.getUser(token);
    if (error || !data?.user) return null;
    return data.user;
  } catch (err) {
    console.error("Token check failed:", err);
    return null;
  }
}

// Returns the names of any required Netlify environment variables that are missing.
export function missingEnv(names) {
  return names.filter((n) => !process.env[n] || !String(process.env[n]).trim());
}

// The product list (names, prices, payment links) lives in public/products.json
// on the website, so the server always matches what customers see.
// `base` = which copy of the site to read it from (default: the main address).
const _productsCache = new Map();   // base -> { products, at }
export async function loadProducts(base = siteUrl()) {
  const hit = _productsCache.get(base);
  if (hit && Date.now() - hit.at < 60_000) return hit.products;
  const res = await fetch(`${base}/products.json`, { headers: { "cache-control": "no-cache" } });
  if (!res.ok) throw new Error(`Couldn't load products.json (${res.status})`);
  const products = await res.json();
  _productsCache.set(base, { products, at: Date.now() });
  return products;
}
