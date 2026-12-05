-- BIGEX Cars security correction: non-recursive RLS and server-enforced invariants.
-- Apply after 202612040001_database_security_hardening.sql in a disposable project first.

-- Enforce profile roles independently of client-supplied columns and RLS policies.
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
    if not public.is_admin() then
      new.role := 'buyer';
    end if;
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
create trigger enforce_profile_security
before insert or update on public.profiles
for each row execute function public.enforce_profile_security();

-- Enforce listing ownership and moderation state in the database.
create or replace function public.enforce_listing_security()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') = 'service_role' or public.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if auth.uid() is null then
      raise exception 'Authentication required to create a listing';
    end if;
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
create trigger enforce_listing_security
before insert or update on public.listings
for each row execute function public.enforce_listing_security();

-- Policies must not query the same RLS-protected table from inside themselves.
drop policy if exists "users can create own profile" on public.profiles;
drop policy if exists "users update own profile safely" on public.profiles;
drop policy if exists "admins can update profiles" on public.profiles;
drop policy if exists "users can insert own buyer profile" on public.profiles;
drop policy if exists "admins can insert profiles" on public.profiles;
drop policy if exists "users can update own profile" on public.profiles;

create policy "users can insert own buyer profile"
on public.profiles for insert
to authenticated
with check (id = auth.uid() and role = 'buyer');

create policy "admins can insert profiles"
on public.profiles for insert
to authenticated
with check (public.is_admin());

create policy "users can update own profile"
on public.profiles for update
to authenticated
using (id = auth.uid())
with check (id = auth.uid());

create policy "admins can update profiles"
on public.profiles for update
to authenticated
using (public.is_admin())
with check (public.is_admin());

drop policy if exists "owners update listings safely" on public.listings;
drop policy if exists "owners and admins can update listings" on public.listings;
create policy "owners and admins update listings"
on public.listings for update
to authenticated
using (seller_id = auth.uid() or public.is_admin())
with check (seller_id = auth.uid() or public.is_admin());

-- Any signed-in customer may retrieve contact details for an approved listing.
-- Pending/rejected/sold listings remain inaccessible through this RPC.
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

-- Reassert safe public catalogue grants after the preceding migration.
revoke all on public.approved_listings_public from public;
grant select on public.approved_listings_public to anon, authenticated;
