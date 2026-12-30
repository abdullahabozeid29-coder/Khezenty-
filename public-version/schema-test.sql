-- RUN ONLY in the new disposable/test project AFTER schema.sql.
-- The entire test is rolled back. It never reads or changes the original app.
begin;
do $$ begin
  if to_regclass('public.kp_profiles') is null or to_regclass('public.cash_transactions') is not null then
    raise exception 'Wrong project: stop.';
  end if;
  if exists(select 1 from public.kp_profiles) then
    raise exception 'This test expects a fresh, empty project.';
  end if;
end $$;

insert into auth.users(id,email,aud,role,email_confirmed_at)
values ('9c275238-87f5-4afe-8e23-76bfe0d23dd1','khezenty-a@example.invalid','authenticated','authenticated',now()),
       ('9c275238-87f5-4afe-8e23-76bfe0d23dd2','khezenty-b@example.invalid','authenticated','authenticated',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','9c275238-87f5-4afe-8e23-76bfe0d23dd1',true);
select set_config('request.jwt.claims','{"sub":"9c275238-87f5-4afe-8e23-76bfe0d23dd1","role":"authenticated"}',true);

do $$
declare a uuid; b uuid; c uuid; t uuid; added uuid; updated uuid;
begin
  perform public.kp_initialize();
  perform public.kp_initialize();
  if (select count(*) from public.kp_cashboxes)<>3 or exists(select 1 from public.kp_cash_transactions) then
    raise exception 'First account initialization failed';
  end if;
  select id into a from public.kp_cashboxes where name='الخزينة الرئيسية';
  select id into b from public.kp_cashboxes where name='الخزينة الثانية';
  select id into c from public.kp_cashboxes where name='الخزينة الثالثة';
  perform set_config('kp.test.a_box',a::text,true);
  added := public.kp_save_movement(null,a,'income',100,current_date,null,null,'test income');
  updated := public.kp_save_movement(added,a,'income',120,current_date,null,null,'test update');
  if updated<>added then raise exception 'Movement edit failed'; end if;
  t := public.kp_create_transfer(a,b,40,current_date,'test transfer');
  perform public.kp_create_transfer(b,c,10,current_date,'test transfer');
  perform public.kp_create_transfer(c,a,5,current_date,'test transfer');
  perform public.kp_create_transfer(b,a,3,current_date,'test transfer');
  perform public.kp_create_transfer(c,b,2,current_date,'test transfer');
  perform public.kp_create_transfer(a,c,4,current_date,'test transfer');
  if (select count(*) from public.kp_cash_transactions where transfer_id=t)<>2
    or (select sum(case when type='income' then amount else -amount end) from public.kp_cash_transactions)<>120
    or (select count(*) from public.kp_cash_transactions where transfer_id is not null)<>12
    or (select count(distinct transfer_id) from public.kp_cash_transactions)<>6
    or exists (
      select 1 from public.kp_cash_transactions where transfer_id is not null
      group by transfer_id having count(*)<>2 or sum(case when type='income' then amount else -amount end)<>0
    )
    or (select sum(case when type='income' then amount else -amount end) from public.kp_cash_transactions where cashbox_id=a)<>84
    or (select sum(case when type='income' then amount else -amount end) from public.kp_cash_transactions where cashbox_id=b)<>29
    or (select sum(case when type='income' then amount else -amount end) from public.kp_cash_transactions where cashbox_id=c)<>7
    then raise exception 'Transfer invariant failed'; end if;
  begin
    perform public.kp_create_transfer(a,b,999,current_date,'too much');
    raise exception 'Expected insufficient balance error' using errcode='XX000';
  exception when raise_exception then
    if SQLERRM <> 'الرصيد غير كافٍ.' then raise; end if;
  end;
  begin
    perform public.kp_create_transfer(a,a,1,current_date,'same box');
    raise exception 'Expected same-box error' using errcode='XX000';
  exception when raise_exception then
    if SQLERRM <> 'بيانات التحويل غير صالحة.' then raise; end if;
  end;
  begin
    perform public.kp_delete_movement(added);
    raise exception 'Expected negative balance error on deletion' using errcode='XX000';
  exception when raise_exception then
    if SQLERRM <> 'حذف الحركة يؤدي إلى رصيد سالب.' then raise; end if;
  end;
  if not exists(select 1 from public.kp_cash_audit_log) then raise exception 'Audit not populated'; end if;
end $$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','9c275238-87f5-4afe-8e23-76bfe0d23dd2',true);
select set_config('request.jwt.claims','{"sub":"9c275238-87f5-4afe-8e23-76bfe0d23dd2","role":"authenticated"}',true);

do $$
declare foreign_box uuid := current_setting('kp.test.a_box')::uuid; own_box uuid;
begin
  perform public.kp_initialize();
  if (select count(*) from public.kp_profiles)<>1 or (select count(*) from public.kp_cashboxes)<>3
    or exists(select 1 from public.kp_cash_transactions) or exists(select 1 from public.kp_cash_audit_log)
    or exists(select 1 from public.kp_cashboxes where id=foreign_box) then raise exception 'Cross-account data leaked'; end if;
  select id into own_box from public.kp_cashboxes limit 1;
  begin
    perform public.kp_save_movement(null,foreign_box,'income',10,current_date,null,null,'cross-account test');
    raise exception 'Expected foreign-box denial' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.kp_create_transfer(foreign_box,own_box,10,current_date,'cross-account test');
    raise exception 'Expected foreign transfer denial' using errcode='XX000';
  exception when insufficient_privilege then null; end;
  begin
    update public.kp_cashboxes set name='forbidden' where id=own_box;
    raise exception 'Expected direct-write denial' using errcode='XX000';
  exception when insufficient_privilege then null; end;
end $$;

reset role;
set local role anon;
do $$ begin
  begin
    perform public.kp_initialize();
    raise exception 'Expected anonymous RPC denial' using errcode='XX000';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
-- This row is returned only if all preceding assertions succeed.
select 'PASS: 3 empty boxes, 6 transfers, balance, account isolation, anonymous denial' as test_result;
rollback;
