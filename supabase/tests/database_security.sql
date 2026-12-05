-- Disposable Supabase project only. Run after all security migrations.
-- The transaction is rolled back; fixed auth fixtures are also rolled back.

begin;
set local row_security = on;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

insert into auth.users
  (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
values
  ('10000000-0000-0000-0000-000000000001','authenticated','authenticated','buyer.test@bigex.local','',now(),now(),now(),'{}','{}'),
  ('10000000-0000-0000-0000-000000000002','authenticated','authenticated','seller.test@bigex.local','',now(),now(),now(),'{}','{}'),
  ('10000000-0000-0000-0000-000000000003','authenticated','authenticated','admin.test@bigex.local','',now(),now(),now(),'{}','{}'),
  ('10000000-0000-0000-0000-000000000004','authenticated','authenticated','newuser.test@bigex.local','',now(),now(),now(),'{}','{}')
on conflict (id) do nothing;

insert into public.profiles (id,email,full_name,role)
values
 ('10000000-0000-0000-0000-000000000001','buyer.test@bigex.local','Buyer Test','buyer'),
 ('10000000-0000-0000-0000-000000000002','seller.test@bigex.local','Seller Test','seller'),
 ('10000000-0000-0000-0000-000000000003','admin.test@bigex.local','Admin Test','admin')
on conflict (id) do update set role=excluded.role;

insert into public.listings
 (id,seller_id,name,year,type,fuel,price,mileage,location,status,phone,email)
values
 ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002','Seller Test Car',2024,'SUV','Petrol',30000000,1000,'Lagos','pending','+2348000000001','seller.test@bigex.local')
on conflict (id) do update set status=excluded.status,seller_id=excluded.seller_id;

-- A new authenticated user cannot insert a privileged profile.
set local role authenticated;
select set_config('request.jwt.claims','{"role":"authenticated"}',true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000004',true);
insert into public.profiles(id,email,role)
values ('10000000-0000-0000-0000-000000000004','newuser.test@bigex.local','admin')
on conflict (id) do nothing;
do $$
begin
 if not exists(select 1 from public.profiles where id='10000000-0000-0000-0000-000000000004' and role='buyer') then
   raise exception 'new user was able to create a privileged profile or buyer profile was not created';
 end if;
end $$;

-- Existing buyer cannot promote themselves.
do $$
begin
 begin
  update public.profiles set role='admin' where id='10000000-0000-0000-0000-000000000001';
 exception when others then null;
 end;
 if exists(select 1 from public.profiles where id='10000000-0000-0000-0000-000000000001' and role='admin') then
  raise exception 'buyer escalated to admin';
 end if;
end $$;

-- Seller cannot change listing status or owner, but can edit content.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
do $$
begin
 begin
  update public.listings set status='approved' where id='20000000-0000-0000-0000-000000000001';
 exception when others then null;
 end;
 begin
  update public.listings set seller_id='10000000-0000-0000-0000-000000000001' where id='20000000-0000-0000-0000-000000000001';
 exception when others then null;
 end;
 if exists(select 1 from public.listings where id='20000000-0000-0000-0000-000000000001' and (status<>'pending' or seller_id<>'10000000-0000-0000-0000-000000000002')) then
  raise exception 'seller changed listing status or ownership';
 end if;
 update public.listings set name='Seller Legitimate Edit',description='Updated content'
 where id='20000000-0000-0000-0000-000000000001';
 if not exists(select 1 from public.listings where id='20000000-0000-0000-0000-000000000001' and name='Seller Legitimate Edit') then
  raise exception 'legitimate seller edit failed';
 end if;
end $$;

-- Authenticated customers cannot retrieve contact details while a listing is pending.
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"role":"authenticated"}',true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
do $$
begin
 if exists(select 1 from public.get_listing_contact('20000000-0000-0000-0000-000000000001')) then
  raise exception 'pending listing contact was exposed';
 end if;
 if exists(select 1 from public.listings where id='20000000-0000-0000-0000-000000000001') then
  raise exception 'buyer could directly read another seller pending listing';
 end if;
end $$;

-- Public catalogue contains no private contacts and no pending inventory.
reset role;
select set_config('request.jwt.claims','{"role":"anon"}',true);
select set_config('request.jwt.claim.sub','',true);
set local role anon;
do $$
begin
 begin
  perform phone from public.listings where id='20000000-0000-0000-0000-000000000001';
  raise exception 'TEST_ASSERTION: anon read private phone column';
 exception when others then
  if sqlerrm='TEST_ASSERTION: anon read private phone column' then raise; end if;
 end;
end $$;
do $$
begin
 if exists(select 1 from public.approved_listings_public where id='20000000-0000-0000-0000-000000000001') then
  raise exception 'pending listing exposed in public catalogue';
 end if;
 if exists(select 1 from information_schema.columns where table_schema='public' and table_name='approved_listings_public' and column_name in ('phone','email')) then
  raise exception 'public catalogue exposes contact columns';
 end if;
end $$;

-- Non-admin cannot moderate; assert the call did not succeed.
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"role":"authenticated"}',true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
do $$
begin
 begin
  perform public.moderate_listing('20000000-0000-0000-0000-000000000001','approve');
  raise exception 'TEST_ASSERTION: non-admin moderation unexpectedly succeeded';
 exception when others then
  if sqlerrm='TEST_ASSERTION: non-admin moderation unexpectedly succeeded' then raise; end if;
 end;
end $$;

-- Admin retains role and can moderate.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
do $$
begin
 if not private.is_admin() then raise exception 'existing admin role was not retained'; end if;
 perform public.moderate_listing('20000000-0000-0000-0000-000000000001','approve');
 if not exists(select 1 from public.listings where id='20000000-0000-0000-0000-000000000001' and status='approved') then
  raise exception 'admin could not approve listing';
 end if;
end $$;

-- Any authenticated buyer may contact a seller only after approval.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
do $$
begin
 if not exists(select 1 from public.get_listing_contact('20000000-0000-0000-0000-000000000001')) then
  raise exception 'approved listing contact unavailable to authenticated buyer';
 end if;
end $$;

-- Non-admin cannot remove a listing.
do $$
begin
 begin
  perform public.moderate_listing('20000000-0000-0000-0000-000000000001','remove');
  raise exception 'TEST_ASSERTION: non-admin removal unexpectedly succeeded';
 exception when others then
  if sqlerrm='TEST_ASSERTION: non-admin removal unexpectedly succeeded' then raise; end if;
 end;
 if not exists(select 1 from public.listings where id='20000000-0000-0000-0000-000000000001') then
  raise exception 'non-admin removed listing';
 end if;
end $$;

rollback;
