-- Run this once in Supabase SQL Editor.
alter table public.listings
  add column if not exists seller_name text default '',
  add column if not exists phone text default '',
  add column if not exists email text default '';

-- Direct public and authenticated table access must not expose private contacts.
revoke select (phone, email) on public.listings from anon, authenticated;

-- Contact details must be requested through the authenticated approved-listing RPC.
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
