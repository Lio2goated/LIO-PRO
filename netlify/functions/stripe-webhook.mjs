// POST /api/stripe-webhook
// Stripe calls this after payments and subscription changes.
// This is the ONLY place membership and pack purchases are ever recorded.
import { stripe, supabaseAdmin, missingEnv, loadProducts, siteUrlFor } from "../lib/server.mjs";

// past_due = card failed but Stripe is still retrying, so keep access for now.
// Remove "past_due" if you want access cut off on the first failed payment.
const PRO_STATUSES = new Set(["active", "trialing", "past_due"]);

export default async (req, context) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const missing = missingEnv(["STRIPE_SECRET_KEY", "STRIPE_WEBHOOK_SECRET", "SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]);
  if (missing.length) {
    console.error("Missing Netlify environment variables:", missing.join(", "));
    return new Response("Server not configured", { status: 500 });   // Stripe will retry later
  }

  // 1. Prove the request really came from Stripe
  const signature = req.headers.get("stripe-signature");
  const rawBody = await req.text();
  let event;
  try {
    event = stripe().webhooks.constructEvent(rawBody, signature, process.env.STRIPE_WEBHOOK_SECRET);
  } catch (err) {
    console.error("Webhook signature check failed:", err.message);
    return new Response("Invalid signature", { status: 400 });
  }

  // Which copy of the site this is (live, or a test branch deploy): purchases are
  // matched against THAT copy's products.json.
  const base = siteUrlFor(req, context);

  // 2. Update membership
  try {
    switch (event.type) {
      case "checkout.session.completed":
      case "checkout.session.async_payment_succeeded": {
        const session = event.data.object;
        if (session.mode === "payment") { await recordPurchase(session, base); break; }   // one-time pack purchase
        if (session.mode !== "subscription" || !session.subscription) break;
        const userId = session.client_reference_id || session.metadata?.supabase_user_id;
        if (!userId) break;
        const sub = await stripe().subscriptions.retrieve(session.subscription);
        await applySubscription(userId, sub, false);
        break;
      }
      case "customer.subscription.updated":
      case "customer.subscription.deleted": {
        const sub = event.data.object;
        const userId = sub.metadata?.supabase_user_id || (await userIdForCustomer(sub.customer));
        if (!userId) break;
        await applySubscription(userId, sub, event.type === "customer.subscription.deleted");
        break;
      }
      case "charge.refunded": {
        const charge = event.data.object;
        if (charge.refunded && charge.payment_intent) await removePurchase(charge.payment_intent);
        break;
      }
      default:
        break; // ignore other events
    }
  } catch (err) {
    console.error(`Webhook handling failed for ${event.type}:`, err);
    return new Response("Webhook handler error", { status: 500 }); // Stripe will retry
  }

  return new Response(JSON.stringify({ received: true }), {
    status: 200,
    headers: { "Content-Type": "application/json" }
  });
};

async function applySubscription(userId, sub, deleted) {
  const isPro = !deleted && PRO_STATUSES.has(sub.status);
  const db = supabaseAdmin();

  // Don't let a late event about an OLD subscription downgrade someone
  // who has since started a new one.
  if (!isPro) {
    const { data: profile } = await db
      .from("profiles")
      .select("stripe_subscription_id")
      .eq("id", userId)
      .maybeSingle();
    if (profile?.stripe_subscription_id && profile.stripe_subscription_id !== sub.id) return;
  }

  const { error } = await db.from("profiles").upsert({
    id: userId,
    membership: isPro ? "pro" : "free",
    stripe_customer_id: typeof sub.customer === "string" ? sub.customer : sub.customer?.id,
    stripe_subscription_id: sub.id
  });
  if (error) throw error;
}

async function userIdForCustomer(customerId) {
  if (!customerId) return null;
  const { data } = await supabaseAdmin()
    .from("profiles")
    .select("id")
    .eq("stripe_customer_id", customerId)
    .maybeSingle();
  return data?.id || null;
}

/* ---------- One-time pack purchases ---------- */
const normalizeLink = (u) => String(u || "").split("?")[0].replace(/\/+$/, "").toLowerCase();

async function productForSession(session, base) {
  const PRODUCTS = await loadProducts(base);
  const byId = (id) => PRODUCTS.find((p) => p.id === id);
  if (session.metadata?.product_id && byId(session.metadata.product_id)) return byId(session.metadata.product_id);
  if (session.payment_link) {
    const linkId = typeof session.payment_link === "string" ? session.payment_link : session.payment_link.id;
    const link = await stripe().paymentLinks.retrieve(linkId);
    if (link.metadata?.product_id && byId(link.metadata.product_id)) return byId(link.metadata.product_id);
    const match = PRODUCTS.find((p) => p.paymentLink && normalizeLink(p.paymentLink) === normalizeLink(link.url))
      // links that used to sell a product (price changed or listing retired) still record that product
      || PRODUCTS.find((p) => (p.previousPaymentLinks || []).some((l) => normalizeLink(l) === normalizeLink(link.url)));
    if (match) return match;
  }
  return null;
}

async function recordPurchase(session, base) {
  if (session.payment_status !== "paid") return;          // e.g. bank payments still pending
  const userId = session.client_reference_id || session.metadata?.supabase_user_id;
  if (!userId) { console.warn("Purchase without a Lio Tweaks user id:", session.id); return; }
  const product = await productForSession(session, base);
  if (!product) { console.warn("Purchase for an unknown product (check paymentLink in public/products.json):", session.id); return; }
  const { error } = await supabaseAdmin().from("purchases").upsert({
    user_id: userId,
    product_id: product.id,
    stripe_session_id: session.id,
    stripe_payment_intent: typeof session.payment_intent === "string" ? session.payment_intent : session.payment_intent?.id || null,
    amount_total: session.amount_total,
    currency: session.currency
  }, { onConflict: "stripe_session_id" });
  if (error) throw error;
  console.log(`Recorded purchase of ${product.id} for ${userId}`);
}

async function removePurchase(paymentIntentId) {
  const { error } = await supabaseAdmin().from("purchases").delete().eq("stripe_payment_intent", paymentIntentId);
  if (error) throw error;
}

export const config = { path: "/api/stripe-webhook" };
