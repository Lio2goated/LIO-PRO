-- =====================================================================
-- LIO TWEAKS — Lio PS5 Optimizer: saved results (OPTIONAL)
-- Lets full-version users keep their PS5 results on their account, so
-- they see them on their phone and their PC. Without this table the
-- results are still saved on the device the user tested on.
--
-- Supabase → SQL Editor → New query → paste this → Run.
-- Safe to run more than once. Needs setup.sql (is_pro) and purchases.sql.
-- =====================================================================

-- Full version = Pro member, or bought old Ultimate, PlayStation Optimization or the Ultimate Bundle
-- (same rule as store-v2.sql and the server: netlify/lib/entitlements.mjs "ps5")
create or replace function public.has_ps5_full()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_pro() or exists (
    select 1 from public.purchases
    where user_id = (select auth.uid()) and product_id in ('ultimate', 'playstation', 'bundle')
  );
$$;

create table if not exists public.ps5_results (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  kind        text not null check (kind in ('controller', 'network', 'load', 'ps5net', 'performance', 'fortnite', 'display', 'storage')),
  summary     text not null check (char_length(summary) between 1 and 200),
  data        jsonb not null default '{}'::jsonb check (pg_column_size(data) < 16000),
  created_at  timestamptz not null default now()
);
create index if not exists ps5_results_user_idx on public.ps5_results (user_id, created_at desc);

-- At most 200 saved results per user (enforced by the database)
create or replace function public.can_add_ps5_result()
returns boolean language sql stable security definer set search_path = '' as $$
  select (select count(*) from public.ps5_results where user_id = (select auth.uid())) < 200;
$$;

alter table public.ps5_results enable row level security;

do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname = 'public' and tablename = 'ps5_results' loop
    execute format('drop policy %I on public.ps5_results', p.policyname);
  end loop;
end $$;

create policy "Read own PS5 results" on public.ps5_results for select to authenticated
  using ((select auth.uid()) = user_id);
create policy "Save own PS5 results (full version)" on public.ps5_results for insert to authenticated
  with check ((select auth.uid()) = user_id and public.has_ps5_full() and public.can_add_ps5_result());
create policy "Delete own PS5 results" on public.ps5_results for delete to authenticated
  using ((select auth.uid()) = user_id);
-- No update policy: saved results are never edited.

-- Check: should list 3 policies (SELECT, INSERT, DELETE)
select tablename, policyname, cmd from pg_policies where schemaname = 'public' and tablename = 'ps5_results';
