-- Integration checks with rollback: no test inventory or money is retained.
begin;
do $$
declare actor uuid; category uuid; item uuid; request uuid := gen_random_uuid(); sale uuid; again uuid; denied boolean := false;
begin
  select user_id into actor from public.user_roles where role = 'admin' limit 1;
  if actor is null then raise exception 'Test requires an existing administrator.'; end if;
  perform set_config('request.jwt.claim.sub', actor::text, true);
  insert into public.finance_categories(school,name) values('hs', 'Test ' || gen_random_uuid()) returning id into category;
  insert into public.finance_items(school,category_id,name,kind,price_cents,stock)
    values('hs',category,'Rollback test','ticket',250,3) returning id into item;
  sale := public.finance_sell(item,2,'cash',request);
  again := public.finance_sell(item,2,'cash',request);
  if sale <> again or (select stock from public.finance_items where id=item) <> 1 then raise exception 'Idempotency or stock failed'; end if;
  if (select amount_cents from public.finance_entries where id=sale) <> 500 then raise exception 'Sale total failed'; end if;
  begin
    perform public.finance_sell(item,2,'cash',gen_random_uuid());
  exception when others then denied := true;
  end;
  if not denied or (select stock from public.finance_items where id=item) <> 1 then raise exception 'Oversell guard failed'; end if;
  perform public.finance_record('hs','expense',100,category,'cash','Rollback expense',gen_random_uuid());
  if (select sum(amount_cents) from public.finance_entries where category_id=category) <> 400 then raise exception 'Expense sign failed'; end if;
  perform set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  denied := false;
  begin perform public.finance_sell(item,1,'cash',gen_random_uuid()); exception when others then denied := true; end;
  if not denied then raise exception 'Unauthorized sale accepted'; end if;
end $$;
-- A senator can review their school, but cannot read the other school or sell.
select set_config('request.jwt.claim.sub','',true);
insert into public.profiles(id,email,full_name) values('00000000-0000-4000-8000-000000005050','finance-rollback-' || gen_random_uuid() || '@example.invalid','Finance rollback');
insert into public.government_members(user_id,office) values('00000000-0000-4000-8000-000000005050','hs_senator');
insert into public.finance_categories(school,name) values('ms','Hidden rollback ' || gen_random_uuid());
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000005050',true);
do $$
declare denied boolean := false;
begin
  if not exists(select 1 from public.finance_categories where school='hs') then raise exception 'HS senator cannot see HS'; end if;
  if exists(select 1 from public.finance_categories where school='ms') then raise exception 'Cross-school exposure'; end if;
  begin perform public.finance_record('hs','income',100,null,'cash','Denied',gen_random_uuid()); exception when others then denied := true; end;
  if not denied then raise exception 'Senator could edit finance'; end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
do $$ begin
  if exists(select 1 from public.finance_entries) or exists(select 1 from public.finance_items) then raise exception 'RLS exposed finance records'; end if;
end $$;
rollback;
