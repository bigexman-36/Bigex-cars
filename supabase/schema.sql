-- Bigex Cars database schema
-- Run this in the Supabase SQL editor after creating your project.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text unique not null,
  full_name text,
  role text not null default 'buyer' check (role in ('buyer','seller','admin')),
  created_at timestamptz not null default now()
);

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid references public.profiles(id) on delete set null,
  name text not null,
  year integer not null,
  type text not null,
  fuel text not null,
  price numeric not null,
  mileage integer not null default 0,
  location text not null,
  description text default '',
  image_url text default '',
  transmission text not null default 'Automatic',
  seller_name text default '',
  phone text default '',
  email text default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected','sold')),
  created_at timestamptz not null default now()
);

alter table public.listings add column if not exists transmission text not null default 'Automatic';
alter table public.listings add column if not exists seller_name text default '';
alter table public.listings add column if not exists phone text default '';
alter table public.listings add column if not exists email text default '';

create table if not exists public.favorites (
  user_id uuid references public.profiles(id) on delete cascade,
  listing_id uuid references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

alter table public.profiles enable row level security;
alter table public.listings enable row level security;
alter table public.favorites enable row level security;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

create policy "public can view approved listings"
on public.listings for select
to anon, authenticated
using (status = 'approved' or seller_id = auth.uid());

create policy "admins can read listings"
on public.listings for select
to authenticated
using (public.is_admin());

create policy "signed in sellers can create listings"
on public.listings for insert
to authenticated
with check (seller_id = auth.uid() or public.is_admin());

create policy "owners update listings safely"
on public.listings for update
to authenticated
using (seller_id = auth.uid() or public.is_admin())
with check (
  public.is_admin()
  or (
    seller_id = (select l.seller_id from public.listings l where l.id = listings.id)
    and status = (select l.status from public.listings l where l.id = listings.id)
  )
);

create policy "admins can delete listings"
on public.listings for delete
to authenticated
using (public.is_admin());

create policy "users can read own profile"
on public.profiles for select
to authenticated
using (id = auth.uid() or public.is_admin());

create policy "users can create own profile"
on public.profiles for insert
to authenticated
with check (id = auth.uid());

create policy "users update own profile safely"
on public.profiles for update
to authenticated
using (id = auth.uid())
with check (
  id = auth.uid()
  and role = (select p.role from public.profiles p where p.id = auth.uid())
);

create policy "admins can update profiles"
on public.profiles for update
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy "users manage own favorites"
on public.favorites for all
to authenticated
using (user_id = auth.uid() or public.is_admin())
with check (user_id = auth.uid() or public.is_admin());

update public.profiles
set role = 'admin'
where lower(email) = lower('igetobiloluwa36@gmail.com');

revoke all on table public.listings from anon;
revoke select on table public.listings from authenticated;
revoke select (phone, email) on table public.listings from anon, authenticated;
grant select (id, seller_id, name, year, type, fuel, price, mileage, location, description, image_url, transmission, seller_name, status, created_at)
on table public.listings to anon, authenticated;
grant insert, update, delete on table public.listings to authenticated;

drop view if exists public.approved_listings_public;
create view public.approved_listings_public
with (security_invoker = false) as
select
  id, name, year, type, fuel, price, mileage, location,
  description, image_url, transmission, seller_name, status, created_at
from public.listings
where status = 'approved';

revoke all on public.approved_listings_public from public;
grant select on public.approved_listings_public to anon, authenticated;

create or replace function public.get_listing_contact(p_listing_id uuid)
returns table (seller_name text, phone text, email text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  return query
  select l.seller_name, l.phone, l.email
  from public.listings l
  where l.id = p_listing_id and l.status = 'approved';
end;
$$;

revoke all on function public.get_listing_contact(uuid) from public;
grant execute on function public.get_listing_contact(uuid) to authenticated;

create or replace function public.moderate_listing(p_listing_id uuid, p_action text)
returns public.listings
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  updated public.listings%rowtype;
  next_status text;
begin
  if not public.is_admin() then
    raise exception 'Administrator access required';
  end if;

  if p_action = 'approve' then
    next_status := 'approved';
  elsif p_action = 'reject' then
    next_status := 'rejected';
  elsif p_action = 'remove' then
    delete from public.listings where id = p_listing_id returning * into updated;
    return updated;
  else
    raise exception 'Unsupported moderation action: %', p_action;
  end if;

  update public.listings
  set status = next_status
  where id = p_listing_id
  returning * into updated;

  if updated.id is null then
    raise exception 'Listing not found';
  end if;

  return updated;
end;
$$;

revoke all on function public.moderate_listing(uuid, text) from public;
grant execute on function public.moderate_listing(uuid, text) to authenticated;

create or replace function public.admin_list_listings()
returns setof public.listings
language sql
stable
security definer
set search_path = ''
as $$
  select *
  from public.listings
  where public.is_admin()
    and status in ('pending', 'approved')
  order by created_at desc;
$$;

revoke all on function public.admin_list_listings() from public;
grant execute on function public.admin_list_listings() to authenticated;


-- Final security invariants (keep this section in sync with migrations).
create or replace function public.enforce_profile_security()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') = 'service_role' then return new; end if;
  if tg_op = 'INSERT' then
    if not public.is_admin() then new.role := 'buyer'; end if;
    return new;
  end if;
  if new.role is distinct from old.role and not public.is_admin() then
    raise exception 'Only an administrator may change profile roles';
  end if;
  return new;
end;
$$;
revoke all on function public.enforce_profile_security() from public;
drop trigger if exists enforce_profile_security on public.profiles;
create trigger enforce_profile_security before insert or update on public.profiles
for each row execute function public.enforce_profile_security();

create or replace function public.enforce_listing_security()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') = 'service_role' or public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    if auth.uid() is null then raise exception 'Authentication required to create a listing'; end if;
    new.seller_id := auth.uid();
    new.status := 'pending';
    return new;
  end if;
  if new.seller_id is distinct from old.seller_id then
    raise exception 'Listing ownership cannot be changed by a seller';
  end if;
  if new.status is distinct from old.status then
    raise exception 'Only an administrator may change listing status';
  end if;
  if old.seller_id is distinct from auth.uid() then
    raise exception 'You may only edit your own listing';
  end if;
  return new;
end;
$$;
revoke all on function public.enforce_listing_security() from public;
drop trigger if exists enforce_listing_security on public.listings;
create trigger enforce_listing_security before insert or update on public.listings
for each row execute function public.enforce_listing_security();

drop policy if exists "users can create own profile" on public.profiles;
drop policy if exists "users update own profile safely" on public.profiles;
drop policy if exists "users can insert own buyer profile" on public.profiles;
drop policy if exists "admins can insert profiles" on public.profiles;
drop policy if exists "users can update own profile" on public.profiles;
create policy "users can insert own buyer profile" on public.profiles for insert to authenticated
with check (id = auth.uid() and role = 'buyer');
create policy "admins can insert profiles" on public.profiles for insert to authenticated
with check (public.is_admin());
create policy "users can update own profile" on public.profiles for update to authenticated
using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "owners update listings safely" on public.listings;
drop policy if exists "owners and admins update listings" on public.listings;
drop policy if exists "owners and admins can update listings" on public.listings;
create policy "owners and admins update listings" on public.listings for update to authenticated
using (seller_id = auth.uid() or public.is_admin())
with check (seller_id = auth.uid() or public.is_admin());


-- Final least-privilege API cleanup; kept in sync with the final security migration.
-- BIGEX Cars: remove public SECURITY DEFINER surfaces and enforce least-privilege access.
-- Safe additive correction after the two database hardening migrations.

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;

create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;
revoke all on function private.is_admin() from public, anon;
grant execute on function private.is_admin() to authenticated, service_role;

-- Rebuild policies to use the private helper and keep anonymous reads independent of it.
drop policy if exists "users can read own profile" on public.profiles;
drop policy if exists "users can create own profile" on public.profiles;
drop policy if exists "users can insert own buyer profile" on public.profiles;
drop policy if exists "admins can insert profiles" on public.profiles;
drop policy if exists "users can update own profile" on public.profiles;
drop policy if exists "users update own profile safely" on public.profiles;
drop policy if exists "admins can update profiles" on public.profiles;

create policy "users can read own profile" on public.profiles
for select to authenticated
using (id = auth.uid() or private.is_admin());

create policy "users can insert own buyer profile" on public.profiles
for insert to authenticated
with check (id = auth.uid() and role = 'buyer');

create policy "admins can insert profiles" on public.profiles
for insert to authenticated
with check (private.is_admin());

create policy "users can update own profile" on public.profiles
for update to authenticated
using (id = auth.uid()) with check (id = auth.uid());

create policy "admins can update profiles" on public.profiles
for update to authenticated
using (private.is_admin()) with check (private.is_admin());

drop policy if exists "public can view approved listings" on public.listings;
drop policy if exists "admins can read listings" on public.listings;
drop policy if exists "signed in sellers can create listings" on public.listings;
drop policy if exists "owners update listings safely" on public.listings;
drop policy if exists "owners and admins update listings" on public.listings;
drop policy if exists "owners and admins can update listings" on public.listings;
drop policy if exists "admins can delete listings" on public.listings;
drop policy if exists "owners and admins can delete listings" on public.listings;

create policy "public can view approved listings" on public.listings
for select to anon, authenticated
using (status = 'approved' or seller_id = auth.uid());

create policy "admins can read listings" on public.listings
for select to authenticated
using (private.is_admin());

create policy "signed in sellers can create listings" on public.listings
for insert to authenticated
with check (seller_id = auth.uid());

create policy "owners and admins update listings" on public.listings
for update to authenticated
using (seller_id = auth.uid() or private.is_admin())
with check (seller_id = auth.uid() or private.is_admin());

create policy "admins can delete listings" on public.listings
for delete to authenticated
using (private.is_admin());

drop policy if exists "users manage own favorites" on public.favorites;
create policy "users manage own favorites" on public.favorites
for all to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

-- Trigger functions retain server-side execution, but are not callable as public RPCs.
create or replace function public.enforce_profile_security()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') = 'service_role' then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if not private.is_admin() then new.role := 'buyer'; end if;
    return new;
  end if;

  if new.role is distinct from old.role and not private.is_admin() then
    raise exception 'Only an administrator may change profile roles';
  end if;
  return new;
end;
$$;

create or replace function public.enforce_listing_security()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') = 'service_role' or private.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if auth.uid() is null then raise exception 'Authentication required to create a listing'; end if;
    new.seller_id := auth.uid();
    new.status := 'pending';
    return new;
  end if;

  if new.seller_id is distinct from old.seller_id then
    raise exception 'Listing ownership cannot be changed by a seller';
  end if;
  if new.status is distinct from old.status then
    raise exception 'Only an administrator may change listing status';
  end if;
  if old.seller_id is distinct from auth.uid() then
    raise exception 'You may only edit your own listing';
  end if;
  return new;
end;
$$;

revoke all on function public.enforce_profile_security() from public, anon, authenticated, service_role;
revoke all on function public.enforce_listing_security() from public, anon, authenticated, service_role;

-- Public RPCs use invoker permissions; row policies and column grants enforce access.
create or replace function public.get_listing_contact(p_listing_id uuid)
returns table (seller_name text, phone text, email text)
language plpgsql
stable
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  return query
  select l.seller_name, l.phone, l.email
  from public.listings l
  where l.id = p_listing_id and l.status = 'approved';
end;
$$;
revoke all on function public.get_listing_contact(uuid) from public, anon;
grant execute on function public.get_listing_contact(uuid) to authenticated;

create or replace function public.moderate_listing(p_listing_id uuid, p_action text)
returns public.listings
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  updated public.listings%rowtype;
  next_status text;
begin
  if not private.is_admin() then raise exception 'Administrator access required'; end if;

  if p_action = 'approve' then
    next_status := 'approved';
  elsif p_action = 'reject' then
    next_status := 'rejected';
  elsif p_action = 'remove' then
    delete from public.listings where id = p_listing_id returning * into updated;
    return updated;
  else
    raise exception 'Unsupported moderation action: %', p_action;
  end if;

  update public.listings set status = next_status
  where id = p_listing_id returning * into updated;

  if updated.id is null then raise exception 'Listing not found'; end if;
  return updated;
end;
$$;
revoke all on function public.moderate_listing(uuid, text) from public, anon;
grant execute on function public.moderate_listing(uuid, text) to authenticated;

create or replace function public.admin_list_listings()
returns setof public.listings
language sql
stable
security invoker
set search_path = ''
as $$
  select * from public.listings
  where private.is_admin() and status in ('pending', 'approved')
  order by created_at desc;
$$;
revoke all on function public.admin_list_listings() from public, anon;
grant execute on function public.admin_list_listings() to authenticated;

-- The approved view now respects the caller's underlying table grants and RLS.
alter view public.approved_listings_public set (security_invoker = true);

-- Any authenticated customer may contact sellers for approved listings.
-- RLS limits direct contact-column reads to approved listings or the caller's own rows.
revoke all on table public.listings from public, anon;
revoke select on table public.listings from authenticated;
revoke select (phone, email) on table public.listings from anon, authenticated;
grant select (id, seller_id, name, year, type, fuel, price, mileage, location, description, image_url, transmission, seller_name, status, created_at)
on table public.listings to anon, authenticated;
grant select (phone, email) on table public.listings to authenticated;
grant insert, update, delete on table public.listings to authenticated;

-- The old exposed helper is no longer needed.
drop function if exists public.is_admin();
