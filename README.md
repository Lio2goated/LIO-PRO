# LIO TWEAKS — setup guide
Created and owned by **slpet lio**

## What's in this folder

```
lio-tweaks/
├─ public/                  ← the website (this is what visitors see)
│  ├─ index.html            ← all pages and layout
│  └─ assets/
│     ├─ css/styles.css     ← colors, fonts, design
│     └─ js/                ← one file per feature
│        ├─ config.js       ← Supabase URL/key and limits  ← edit here
│        ├─ core.js         ← page switching, messages
│        ├─ auth.js         ← sign up, log in, password reset
│        ├─ profiles.js     ← saved profiles
│        ├─ optimize.js     ← Gaming Optimization Center (FPS Boost, Network Boost, PC Health Check)
│        ├─ tool-pc.js      ← PC Analyzer
│        ├─ tool-system.js  ← System Information
│        ├─ tool-fortnite.js
│        ├─ tool-controller.js
│        ├─ tool-kbm.js     ← Keyboard & Mouse Lab
│        ├─ tool-studio.js  ← Controller Studio
│        ├─ data-guides.js  ← free guide text  ← add guides here
│        ├─ data-games.js   ← supported games  ← add games here
│        ├─ guides.js, dashboard.js, pro.js, app.js
├─ public/products.json     ← download pack names, prices, Stripe links  ← edit here
├─ packs-src/               ← the Windows pack scripts (source)
├─ tools/build_void_packs.py ← builds the four Void package zips (tools/build_packs.py is retired)
├─ netlify/functions/       ← Stripe payments + secure downloads (runs on Netlify)
├─ supabase/setup.sql       ← database tables + security rules
├─ netlify.toml, package.json
```

## Step 1 — Supabase (accounts and saved profiles)
1. Supabase → **SQL Editor** → New query → paste all of `supabase/setup.sql` → **Run**.
   The last result table should list: profiles (1 policy), saved_profiles (4), pro_content (1).
2. Supabase → **Authentication → URL Configuration**:
   - **Site URL**: your Netlify address, e.g. `https://lio-tweaks.netlify.app`
   - **Redirect URLs**: add the same address.
   This makes confirmation and password-reset emails send people back to your site.

## Step 2 — Put the site on Netlify

**Option A — drag and drop (quickest, no payments yet)**
Drag the **`public`** folder onto Netlify's Deploys page. Everything works except
the "Get Lio Tweaks Pro" button, which will say checkout isn't switched on yet.

**Option B — GitHub (needed for Pro payments)**
1. Upload this whole `lio-tweaks` folder to a GitHub repository.
2. Netlify → Add new site → Import from Git → pick the repository.
   Netlify reads `netlify.toml` automatically.

## Step 3 — Stripe (Pro payments, Option B only)
1. Stripe (Test mode first) → create product **Lio Tweaks Pro**, **$15/month recurring**. Copy the **Price ID** (`price_...`).
2. Stripe → Settings → Billing → **Customer portal** → Save (enables "Manage Subscription").
3. Netlify → Site configuration → **Environment variables**, add:
   - `STRIPE_SECRET_KEY` — `sk_test_...`
   - `STRIPE_PRICE_ID` — `price_...`
   - `SUPABASE_URL` — `https://hbyqplzdzkuiibhaofcg.supabase.co`
   - `SUPABASE_SERVICE_ROLE_KEY` — Supabase → Project Settings → API → service_role (**never put this in the website files**)
   - `STRIPE_WEBHOOK_SECRET` — from step 4
4. Stripe → Developers → **Webhooks** → Add endpoint
   - URL: `https://YOUR-SITE.netlify.app/api/stripe-webhook`
   - Events: `checkout.session.completed`, `customer.subscription.updated`, `customer.subscription.deleted`
   - Copy the signing secret (`whsec_...`) into Netlify, then **redeploy**.
5. Test with card `4242 4242 4242 4242`, any future date, any CVC.
6. When it works, repeat with **live** keys, a live price and a live webhook.

## Download packs (one-time purchases)
Four packs: FPS Boost ($9.99), Input Delay ($7.99), Network & Ping ($7.99), Ultimate Bundle ($19.99).
Pro members get every pack included.

1. **Keep this GitHub repository PRIVATE.** The pack files are stored in the server code;
   a public repo would let anyone download them free.
2. Supabase → SQL Editor → run `supabase/purchases.sql`.
3. Stripe → **Payment Links** → create one link per pack (one-time price, not recurring).
   For each link: **After payment → Don't show confirmation page →**
   `https://liostweaks.netlify.app/?purchase=success#/store`
4. Paste each link into `"paymentLink"` in `public/products.json`. Packs without a link show "Coming soon".
5. Your existing Stripe webhook already sends `checkout.session.completed`. Optionally also add
   `charge.refunded` (removes access after a refund) and `checkout.session.async_payment_succeeded`.

To change what a package does, edit `packs-src/app/` (the reviewed engine), then run
`python3 tools/build_void_packs.py`. It only builds the zips in `packs-src/dist`; downloads stay paused until
real Windows testing passes and they are approved. The old `tools/build_packs.py` is retired.

## Admin: Gift Pro (free Pro without Stripe)
1. Supabase → SQL Editor → run `supabase/admin.sql`. Its last section makes `llbcn126@gmail.com`
   an admin — change or add emails there first (e.g. your duo partner) if needed.
2. Log in on the site: an **Admin** link appears in the menu (only for admins).
3. Search a user by email → **Gift 1 month** (adds to any time left), **Gift lifetime**, or **Remove gift**.
   Every action is logged under "Recent gift activity".
Security: only accounts in the `admins` table can use these actions — the database checks on every
action. Gifted Pro is separate from paid Stripe Pro, so neither can overwrite the other.

## Giving yourself Pro for testing
In Supabase SQL Editor (change the email):
```sql
update public.profiles set membership = 'pro'
where id = (select id from auth.users where email = 'you@example.com');
```

## Adding things later
- **New guide**: copy one entry in `data-guides.js` and change the text.
- **New game**: add it to `data-games.js`, then tag guides with `game: "its-id"`.
- **New Pro guide**: add a row to `pro_content` in Supabase and its title to `PRO_CATALOG` in `data-guides.js`.

## Security notes
- Membership can only be changed by the Stripe webhook (server). Users can only read their own row.
- Pro guides and presets are stored in Supabase and only sent to verified Pro members.
- Saved-profile limits (Free 10 / Pro 100) are enforced by the database.
- The publishable Supabase key in `config.js` is meant to be public. Secret keys live only in Netlify.
