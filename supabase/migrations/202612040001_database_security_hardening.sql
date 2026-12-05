ALTER TABLE public.listings ADD COLUMN IF NOT EXISTS transmission text NOT NULL DEFAULT 'Automatic';

-- BIGEX Cars database security hardening
-- Apply only in a non-production Supabase project for validation.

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
    where id = auth.uid()
      and role = 'admin'
  );
$$;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- Keep the anonymous policy independent of the admin-only helper.
drop policy if exists "public can view approved listings" on public.listings;
create policy "public can view approved listings"
on public.listings for select
to anon, authenticated
using (status = 'approved' or seller_id = auth.uid());

drop policy if exists "admins can read listings" on public.listings;
create policy "admins can read listings"
on public.listings for select
to authenticated
using (public.is_admin());

-- A public, field-safe approved-listings catalogue.
drop view if exists public.approved_listings_public;
create view public.approved_listings_public
with (security_invoker = false) as
select
  id,
  name,
  year,
  type,
  fuel,
  price,
  mileage,
  location,
  description,
  image_url,
  transmission,
  seller_name,
  status,
  created_at
from public.listings
where status = 'approved';

revoke all on public.approved_listings_public from public;
grant select on public.approved_listings_public to anon, authenticated;

-- Profiles: users may edit identity fields, but never role.
drop policy if exists "users can update own profile" on public.profiles;
drop policy if exists "users update own profile safely" on public.profiles;
create policy "users update own profile safely"
on public.profiles for update
to authenticated
using (id = auth.uid())
with check (
  id = auth.uid()
  and role = (
    select p.role
    from public.profiles p
    where p.id = auth.uid()
  )
);

drop policy if exists "admins can update profiles" on public.profiles;
create policy "admins can update profiles"
on public.profiles for update
to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Listings: sellers may edit content and remain the owner, but cannot alter status or ownership.
drop policy if exists "owners and admins can update listings" on public.listings;
drop policy if exists "owners update listings safely" on public.listings;
create policy "owners update listings safely"
on public.listings for update
to authenticated
using (
  seller_id = auth.uid()
  or public.is_admin()
)
with check (
  (
    public.is_admin()
  )
  or (
    seller_id = (
      select l.seller_id
      from public.listings l
      where l.id = listings.id
    )
    and status = (
      select l.status
      from public.listings l
      where l.id = listings.id
    )
  )
);

-- Only administrators may delete listings.
drop policy if exists "owners and admins can delete listings" on public.listings;
drop policy if exists "admins can delete listings" on public.listings;
create policy "admins can delete listings"
on public.listings for delete
to authenticated
using (public.is_admin());

-- Hide private contacts from direct public API column access.
-- Remove table-level SELECT first: column-level REVOKE alone cannot override it.
revoke all on table public.listings from anon;
revoke select on table public.listings from authenticated;
revoke select (phone, email) on table public.listings from anon, authenticated;
grant select (id, seller_id, name, year, type, fuel, price, mileage, location, description, image_url, transmission, seller_name, status, created_at)
on table public.listings to anon, authenticated;
grant insert, update, delete on table public.listings to authenticated;

-- Preserve the configured owner/admin bootstrap before server-side role triggers are installed.
update public.profiles
set role = 'admin'
where lower(email) = lower('igetobiloluwa36@gmail.com');

-- Preserve the configured owner/admin bootstrap before server-side role triggers are installed.
update public.profiles
set role = 'admin'
where lower(email) = lower('igetobiloluwa36@gmail.com');

-- Authenticated approved-listing contact RPC.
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
  where l.id = p_listing_id
    and l.status = 'approved';
end;
$$;

revoke all on function public.get_listing_contact(uuid) from public;
grant execute on function public.get_listing_contact(uuid) to authenticated;

-- Admin-only listing moderation.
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

-- Admin-only queue read, avoiding direct public access to pending contact columns.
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
