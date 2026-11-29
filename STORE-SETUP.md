# Lio Tweaks Store — turning on checkout (one product at a time)

**Status now:** no product can be bought. Every product shows its proposed price and "Coming soon", "Checkout not set up yet" or "In development". Pro membership checkout is unchanged and still works.

## Before the first new product goes on sale (once)
1. Supabase › SQL Editor › run `supabase/store-v2.sql` (lets the webhook record the new product IDs). Existing purchases are not changed.
2. Stripe › Payment Links: **deactivate the four old pack links** (FPS Boost $9.99, Input Delay $7.99, Network & Ping $7.99, Ultimate $19.99). Until you do, someone with an old link can still pay the old price. If they do, the webhook still records the purchase (listed in `previousPaymentLinks`), so they get what that link sold.

## For each product
1. Make sure the product is ready (see its "Testing status" on its store page).
2. Stripe (test mode first) › Payment Links › New: one-time price = the store price.
   - Metadata: `product_id` = the product's id from `public/products.json` (e.g. `bundle`, `fps`, `aim`).
   - After payment › Don't show confirmation page › `https://liostweaks.netlify.app/?purchase=success#/store`
3. In `public/products.json` for that product: set `"paymentLink"` to the link and `"status": "on-sale"`.
4. Test with `tools/make_preview.py` (put the Stripe **test** link in `preview.config.json` › `paymentLinks`) before using a live link.
5. Real discount only: add `"compareAt": <old price>` — the crossed-out price appears only when it's higher than the current price.

## Who gets what
`grants` in `public/products.json` and `GRANTS` in `netlify/lib/entitlements.mjs` (a test keeps them identical). Pro (paid or admin-gifted) gets everything.

| Product | Unlocks |
|---|---|
| Lio Ultimate Tweaks | All Windows downloads (FPS, Input, Network, Ultimate app with Control Center) |
| Ultimate Bundle | Every released product listed on its page (not future products — add them to `grants` when released) |
| Lio FPS Boost (`fps`) | FPS download — previous FPS Boost Pack buyers keep it |
| Lio Ping Reducer (`network`) | Network download — previous Network & Ping Pack buyers keep it |
| PlayStation Optimization | Lio PS5 Optimizer full version |
| Aim Optimizer / Controller Optimizer / Macro Studio | Full version of that browser tool |
| Previous Ultimate Bundle (`ultimate`, retired) | All Windows downloads + PS5 full (what it sold) |
| Input Delay Pack (`input`, retired) | Input download |

## Known limit before selling the browser tools
Windows downloads and the PS5 full version are checked **on the server**. The full versions of Aim Optimizer, Controller Optimizer and Macro Studio are unlocked **in the browser** (someone technical could unlock them). Before selling those three, move their full-version code behind a server check like `/api/ps5-full`.
