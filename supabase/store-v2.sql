-- =====================================================================
-- LIO TWEAKS — store v2 migration
-- Supabase → SQL Editor → New query → paste ALL of this → Run.
-- Safe to run more than once. Changes no existing rows.
--   1. Lets the purchases table accept the new product IDs.
--   2. Lets buyers of PlayStation Optimization and the Ultimate Bundle
--      save Lio PS5 Optimizer results to their account (before, only the
--      previous "ultimate" buyers and Pro members could).
-- =====================================================================

-- Before running this, run ONLY this line on its own and write the numbers down:
--   select product_id, count(*) as purchases from public.purchases group by product_id order by product_id;

-- 1. Allowed product IDs: the old list plus the new products
alter table public.purchases drop constraint if exists purchases_product_id_check;
alter table public.purchases add constraint purchases_product_id_check check (product_id in (
  'fps', 'input', 'network', 'ultimate',                                   -- existing packs (kept so past buyers keep access)
  'ultimate-tweaks', 'bundle', 'aim', 'macro', 'controller',               -- new store
  'playstation', 'xbox', 'macro-elite'
));

-- 2. Who may save PS5 results to their account (same rule as the server: netlify/lib/entitlements.mjs "ps5")
create or replace function public.has_ps5_full()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_pro() or exists (
    select 1 from public.purchases
    where user_id = (select auth.uid()) and product_id in ('ultimate', 'playstation', 'bundle')
  );
$$;

-- Check (the editor shows this last result): the new list of allowed product IDs.
-- Then run the counting line above again: the numbers must be the same as before.
select conname, pg_get_constraintdef(oid) as rule from pg_constraint where conname = 'purchases_product_id_check';
