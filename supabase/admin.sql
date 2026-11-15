-- =====================================================================
-- LIO TWEAKS — Admin "Gift Pro"
-- Supabase → SQL Editor → New query → paste ALL of this → Run.
-- Safe to run more than once. (Also included in setup.sql.)
--
-- How it stays secure:
--   • Only accounts listed in public.admins can use these functions.
--   • The admins list can't be read or changed from the website at all.
--   • Gifted Pro is stored separately from paid (Stripe) Pro, so Stripe
--     can't accidentally remove a gift and a gift can't touch billing.
-- =====================================================================

-- 1. Gifted Pro column (NULL = no gift; 9999-12-31 = lifetime)
alter table public.profiles add column if not exists gift_pro_until timestamptz;

-- 2. Pro = paid membership OR an unexpired gift (used by Pro content and profile limits)
create or replace function public.is_pro()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles
    where id = (select auth.uid())
      and (membership = 'pro' or (gift_pro_until is not null and gift_pro_until > now()))
  );
$$;

-- 3. Admin list (no policies = invisible and unchangeable from the website)
create table if not exists public.admins (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.admins enable row level security;
do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname = 'public' and tablename = 'admins' loop
    execute format('drop policy %I on public.admins', p.policyname);
  end loop;
end $$;

-- 4. Activity log of every gift/removal
create table if not exists public.admin_log (
  id          bigint generated always as identity primary key,
  admin_id    uuid references auth.users(id) on delete set null,
  target_id   uuid references auth.users(id) on delete set null,
  target_email text,
  action      text not null,
  details     text,
  created_at  timestamptz not null default now()
);
alter table public.admin_log enable row level security;
do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname = 'public' and tablename = 'admin_log' loop
    execute format('drop policy %I on public.admin_log', p.policyname);
  end loop;
end $$;

-- 5. Admin helper functions (each one checks the caller is an admin)
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = (select auth.uid()));
$$;

create or replace function public.am_i_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin();
$$;

create or replace function public.admin_search_users(search text default '')
returns table (id uuid, email text, joined timestamptz, membership text, gift_pro_until timestamptz, is_admin boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return query
    select u.id, u.email::text, u.created_at, coalesce(p.membership, 'free'), p.gift_pro_until,
           exists (select 1 from public.admins a where a.user_id = u.id)
    from auth.users u
    left join public.profiles p on p.id = u.id
    where coalesce(trim(search), '') = '' or u.email ilike '%' || trim(search) || '%'
    order by u.created_at desc
    limit 25;
end; $$;

create or replace function public.admin_grant_pro(target uuid, duration text)
returns timestamptz language plpgsql volatile security definer set search_path = '' as $$
declare
  current_until timestamptz;
  new_until timestamptz;
  target_email text;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  if duration not in ('month', 'lifetime') then raise exception 'Duration must be month or lifetime'; end if;
  select u.email into target_email from auth.users u where u.id = target;
  if target_email is null then raise exception 'User not found'; end if;

  insert into public.profiles (id) values (target) on conflict (id) do nothing;
  select gift_pro_until into current_until from public.profiles where id = target;

  if duration = 'lifetime' then
    new_until := '9999-12-31 00:00:00+00';
  else
    -- Add 1 month on top of any time still left on an existing gift
    new_until := greatest(coalesce(current_until, now()), now()) + interval '1 month';
    if current_until >= '9999-01-01' then new_until := current_until; end if;   -- already lifetime
  end if;

  update public.profiles set gift_pro_until = new_until where id = target;
  insert into public.admin_log (admin_id, target_id, target_email, action, details)
    values ((select auth.uid()), target, target_email, 'gift_pro',
            case when new_until >= '9999-01-01' then 'Lifetime' else 'Until ' || to_char(new_until, 'Mon DD, YYYY') end);
  return new_until;
end; $$;

create or replace function public.admin_revoke_pro(target uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare target_email text;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  select u.email into target_email from auth.users u where u.id = target;
  if target_email is null then raise exception 'User not found'; end if;
  update public.profiles set gift_pro_until = null where id = target;
  insert into public.admin_log (admin_id, target_id, target_email, action, details)
    values ((select auth.uid()), target, target_email, 'remove_gift', 'Gifted Pro removed');
end; $$;

create or replace function public.admin_recent_activity()
returns table (created_at timestamptz, admin_email text, target_email text, action text, details text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return query
    select l.created_at, a.email::text, l.target_email, l.action, l.details
    from public.admin_log l left join auth.users a on a.id = l.admin_id
    order by l.created_at desc limit 20;
end; $$;

-- Only logged-in users may call these (and the functions still check for admin)
revoke all on function public.am_i_admin(), public.admin_search_users(text), public.admin_grant_pro(uuid, text),
  public.admin_revoke_pro(uuid), public.admin_recent_activity() from public, anon;
grant execute on function public.am_i_admin(), public.admin_search_users(text), public.admin_grant_pro(uuid, text),
  public.admin_revoke_pro(uuid), public.admin_recent_activity() to authenticated;


-- =====================================================================
-- 6. MAKE YOURSELF AN ADMIN
--    Put the email you log in to Lio Tweaks with, then run this line.
--    To add your duo partner as an admin too, add their email in the list.
-- =====================================================================
insert into public.admins (user_id)
select id from auth.users where email in ('llbcn126@gmail.com')
on conflict do nothing;

-- Check: lists the admin accounts
select u.email as admin_email from public.admins a join auth.users u on u.id = a.user_id;
