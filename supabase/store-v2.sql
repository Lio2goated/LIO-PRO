-- =====================================================================
-- LIO TWEAKS — store v2: allow the new product IDs in purchases
-- Supabase → SQL Editor → New query → paste this → Run.
-- Safe to run more than once. Run it BEFORE turning on checkout for any
-- new product, otherwise the Stripe webhook can't record those purchases.
-- Existing purchases are not changed.
-- =====================================================================
alter table public.purchases drop constraint if exists purchases_product_id_check;
alter table public.purchases add constraint purchases_product_id_check check (product_id in (
  'fps', 'input', 'network', 'ultimate',                                   -- existing packs (kept so past buyers keep access)
  'ultimate-tweaks', 'bundle', 'aim', 'macro', 'controller',               -- new store
  'playstation', 'xbox', 'macro-elite'
));
-- Check: should show the new list
select conname, pg_get_constraintdef(oid) from pg_constraint where conname = 'purchases_product_id_check';
