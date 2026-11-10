-- =====================================================================
-- LIO TWEAKS — download pack purchases
-- Supabase → SQL Editor → New query → paste this → Run.
-- Safe to run more than once. (Also included in setup.sql.)
-- =====================================================================

create table if not exists public.purchases (
  id                     uuid primary key default gen_random_uuid(),
  user_id                uuid not null references auth.users(id) on delete cascade,
  product_id             text not null check (product_id in ('fps', 'input', 'network', 'ultimate')),
  stripe_session_id      text not null unique,
  stripe_payment_intent  text,
  amount_total           integer,
  currency               text,
  created_at             timestamptz not null default now()
);
create index if not exists purchases_user_idx on public.purchases (user_id);
create index if not exists purchases_payment_intent_idx on public.purchases (stripe_payment_intent);

alter table public.purchases enable row level security;

-- Remove any old policies, then allow users to SEE their own purchases only.
-- Nobody can add, change or delete purchases from the website — only the
-- Stripe webhook (service_role key) records them.
do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname = 'public' and tablename = 'purchases' loop
    execute format('drop policy %I on public.purchases', p.policyname);
  end loop;
end $$;

create policy "Users can read own purchases" on public.purchases for select to authenticated
  using ((select auth.uid()) = user_id);

-- Check: should list exactly 1 policy (SELECT) for purchases
select tablename, policyname, cmd from pg_policies where schemaname = 'public' and tablename = 'purchases';
