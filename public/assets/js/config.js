/* =========================================================
   LIO TWEAKS — site settings
   Edit this file to change keys and limits.
   The publishable key is SAFE to be public.
   NEVER put the service_role key or any Stripe secret key here.
   ========================================================= */
window.LT_CONFIG = {
  supabaseUrl: "https://hbyqplzdzkuiibhaofcg.supabase.co",
  supabaseKey: "sb_publishable_pAnqASHfkApz3NQJnmgq-g_1TVQmPvs",

  // Shown to users. The real limits are enforced by the database (see supabase/setup.sql).
  freeProfileLimit: 10,
  proProfileLimit: 100,

  // Stripe Payment Link for Pro ($15/month). When this is set, the
  // "Get Lio Tweaks Pro" button uses it. Leave it as "" to use the
  // checkout function instead. Test links start with https://buy.stripe.com/test_
  stripePaymentLink: "",

  // New checkout is CLOSED until the Void packages pass real Windows 10/11 testing and
  // the owner approves opening it. While false, the Pro button starts no checkout at all
  // (neither a Payment Link nor the checkout function). Existing members are not affected:
  // "Manage subscription" (billing portal) and the Stripe webhook keep working.
  checkoutOpen: false,

  // Netlify Functions used for Pro payments
  api: {
    checkout: "/api/create-checkout",
    portal: "/api/billing-portal"
  },

  discordUrl: "https://discord.gg/meK8HTgKV"
};
