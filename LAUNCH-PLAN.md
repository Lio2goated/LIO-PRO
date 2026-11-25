# Lio Tweaks launch plan (Stripe, Supabase, installer)

Nothing here has been done on the live site. Each step marked **(approval)** needs Lorenzo's OK first.

## 1. Supabase migration (safe, additive)
1. Supabase › SQL Editor › New query › paste `supabase/store-v2.sql` › Run. **(approval — production database)**
2. The last result must show the new `purchases_product_id_check` list. Existing purchases are untouched; it only allows the new product IDs.
3. Check: `select product_id, count(*) from purchases group by 1;` — the counts must be the same as before.

## 2. Stripe test mode (no real money)
For each product that's ready (not Xbox Optimization or Controller Macro Elite Edition):
1. Stripe › switch to **Test mode** › Product catalog › Add product: name and one-time price from `public/products.json`.
2. Payment Links › New › that product › Advanced: **Metadata** `product_id` = the product's id (`ultimate-tweaks`, `bundle`, `aim`, `controller`, `macro`, `fps`, `network`, `playstation`).
3. After payment › Don't show confirmation page › `https://<test-site>/?purchase=success#/store`.
4. Put the test links in `preview.config.json` › `paymentLinks` and build the test copy with `python tools/make_preview.py`.

## 3. Verify payments end to end (needs a TEST site) **(approval — a separate Netlify site, never the live one)**
A test-mode payment can only unlock a product if Stripe can reach a webhook on a deployed site that uses the test Stripe keys and a test Supabase project. Then:

| Test | Card / action | Expected |
|---|---|---|
| Successful purchase | 4242 4242 4242 4242 | Purchase row appears; Download / full version unlocks |
| Declined card | 4000 0000 0000 0002 | No purchase row; nothing unlocks |
| 3-D Secure | 4000 0027 6000 3184 | Unlocks only after the authentication step |
| Refund | Refund the test payment in Stripe | Purchase row removed; access ends |
| Pro subscribe / cancel | Subscribe, then cancel in the billing portal | Membership pro, then free when the period ends |
| Failed renewal | Test clock or `4000 0000 0000 0341` | `past_due` keeps access while Stripe retries; `unpaid`/cancelled removes it |

The same cases are already covered with a simulated Stripe and database: `packs-src/tests/store/webhook.test.mjs` (16 tests).

## 4. Live checkout **(approval for each step)**
1. Create the live products and links exactly as in test mode (same `product_id` metadata).
2. In `public/products.json`: set `paymentLink` and `"status": "on-sale"` only for products that passed the hardware checklist.
3. Deploy (merge to `main`) — **approval**.
4. Make one real purchase of the cheapest product and refund it. Check it was recorded and then removed.

## 5. Old payment links (customers protected)
- The four old live links (FPS $9.99, Input Delay $7.99, Network $7.99, Ultimate $19.99) stay **active** until step 4 is verified.
- They are listed in `previousPaymentLinks`, so a payment through them still records the product it sold, and refunds still work. Keep them listed forever, even after deactivating.
- After step 4 passes: Stripe › Payment Links › each old link › Deactivate — **approval**.
- Nobody loses access: buyers of the old packs own Lio FPS Boost / Lio Ping Reducer / Input Delay / previous Ultimate (PC packs + PS5 full).

## 6. Windows installer
- Built and tested automatically (install, open, uninstall) — see `packs-src/tests/` results on `windows-test`.
- Hidden on the Download page until all three are true for the exact files (SHA-256 in `packs-src/release.json`): automated test ✓, real gaming-PC test, code signing.
- Code signing needs a certificate bought by an adult (yearly cost). The signed files must be committed and tested again.
