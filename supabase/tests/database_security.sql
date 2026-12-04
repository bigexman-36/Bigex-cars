-- Run only against a disposable/non-production Supabase project.
-- Execute in the SQL editor after applying the security migration.

begin;

create extension if not exists pgcrypto;

set local row_security = on;

insert into public.profiles (id, email, full_name, role)
values
  ('10000000-0000-0000-0000-000000000001', 'buyer.test@bigex.local', 'Buyer Test', 'buyer'),
  ('10000000-0000-0000-0000-000000000002', 'seller.test@bigex.local', 'Seller Test', 'seller'),
  ('10000000-0000-0000-0000-000000000003', 'admin.test@bigex.local', 'Admin Test', 'admin')
on conflict (id) do update set role = excluded.role;

insert into public.listings
  (id, seller_id, name, year, type, fuel, price, mileage, location, status, phone, email)
values
  ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'Seller Test Car', 2024, 'SUV', 'Petrol', 30000000, 1000, 'Lagos', 'pending', '+2348000000001', 'seller.test@bigex.local')
  on conflict (id) do update set status = excluded.status, seller_id = excluded.seller_id;

-- Ordinary buyer cannot become admin.
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  begin
    update public.profiles set role = 'admin'
    where id = '10000000-0000-0000-0000-000000000001';
  exception when insufficient_privilege or check_violation then
    null;
  end;

  if exists (
    select 1 from public.profiles
    where id = '10000000-0000-0000-0000-000000000001' and role = 'admin'
  ) then
    raise exception 'ordinary user could become admin';
  end;
end;
$$;

-- Seller cannot approve or transfer their own listing.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
do $$
begin
  begin
    update public.listings
    set status = 'approved'
    where id = '20000000-0000-0000-0000-000000000001';
  exception when insufficient_privilege or check_violation then
    null;
  end;

  begin
    update public.listings
    set seller_id = '10000000-0000-0000-0000-000000000001'
    where id = '20000000-0000-0000-0000-000000000001';
  exception when insufficient_privilege or check_violation then
    null;
  end;

  if exists (
    select 1 from public.listings
    where id = '20000000-0000-0000-0000-000000000001'
      and (status = 'approved' or seller_id <> '10000000-0000-0000-0000-000000000002')
  ) then
    raise exception 'seller changed status or ownership';
  end;

  update public.listings
  set name = 'Seller Legitimate Edit', description = 'Updated content'
  where id = '20000000-0000-0000-0000-000000000001';

  if not exists (
    select 1 from public.listings
    where id = '20000000-0000-0000-0000-000000000001'
      and name = 'Seller Legitimate Edit'
  ) then
    raise exception 'legitimate seller edit failed';
  end;
end;
$$;

-- Unapproved listings are absent from the public approved view.
reset role;
set local role anon;
select set_config('request.jwt.claim.sub', '', true);
do $$
begin
  if exists (
    select 1 from public.approved_listings_public
    where id = '20000000-0000-0000-0000-000000000001'
  ) then
    raise exception 'unapproved listing exposed publicly';
  end;

  if (
    select count(*)
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'approved_listings_public'
      and column_name in ('phone', 'email')
  ) <> 0 then
    raise exception 'private contact fields exist in public view';
  end;
end;
$$;

-- Ordinary users cannot use moderation RPC.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  begin
    perform public.moderate_listing(
      '20000000-0000-0000-0000-000000000001',
      'approve'
    );
    raise exception 'ordinary user moderated listing';
  exception when others then
    if sqlerrm = 'ordinary user moderated listing' then
      raise;
    end if;
  end;
end;
$$;

-- Administrator can moderate listings.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  perform public.moderate_listing(
    '20000000-0000-0000-0000-000000000001',
    'approve'
  );

  if not exists (
    select 1 from public.listings
    where id = '20000000-0000-0000-0000-000000000001'
      and status = 'approved'
  ) then
    raise exception 'administrator could not approve listing';
  end;

  perform public.moderate_listing(
    '20000000-0000-0000-0000-000000000001',
    'reject'
  );
end;
$$;

-- Contact RPC is authentication-gated and only returns approved listings.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  if exists (
    select 1
    from public.get_listing_contact('20000000-0000-0000-0000-000000000001')
  ) then
    raise exception 'pending listing contact exposed';
  end;
end;
$$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  perform public.moderate_listing(
    '20000000-0000-0000-0000-000000000001',
    'approve'
  );
end;
$$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  if not exists (
    select 1
    from public.get_listing_contact('20000000-0000-0000-0000-000000000001')
  ) then
    raise exception 'approved listing contact was not available';
  end;
end;
$$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  perform public.moderate_listing(
    '20000000-0000-0000-0000-000000000001',
    'remove'
  );

  if exists (
    select 1 from public.listings
    where id = '20000000-0000-0000-0000-000000000001'
  ) then
    raise exception 'administrator could not remove listing';
  end;
end;
$$;

reset role;
rollback;
