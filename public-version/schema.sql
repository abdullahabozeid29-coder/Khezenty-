-- Khezenty Public: run ONLY in a separate, new Supabase project.
-- All tables start empty. The first verified login provisions exactly three
-- empty cashboxes for that user. No personal-application data is copied.
begin;
do $$
begin
  if to_regclass('public.profiles') is not null
     or to_regclass('public.cashboxes') is not null
     or to_regclass('public.cash_transactions') is not null then
    raise exception 'STOP: this appears to be the original application database. Use a new project.';
  end if;
end
$$;

create table public.kp_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  company_id uuid not null unique check (company_id = user_id),
  display_name text not null,
  role text not null default 'manager' check (role = 'manager'),
  created_at timestamptz not null default now()
);
create table public.kp_cashboxes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.kp_profiles(user_id) on delete cascade,
  company_id uuid not null check (company_id = user_id),
  name text not null check (char_length(btrim(name)) between 1 and 80),
  created_at timestamptz not null default clock_timestamp(),
  unique (user_id, name),
  unique (id, user_id)
);
create table public.kp_cash_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  cashbox_id uuid not null,
  transfer_id uuid,
  type text not null check (type in ('income','expense')),
  transaction_date date not null,
  amount numeric(11,2) not null check (amount > 0 and amount <= 999999999),
  category text check (char_length(category) <= 100),
  document_no text check (char_length(document_no) <= 100),
  description text not null check (char_length(btrim(description)) between 1 and 500),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (cashbox_id,user_id) references public.kp_cashboxes(id,user_id) on delete cascade,
  unique (user_id,transfer_id,type)
);
create index kp_tx_owner_box on public.kp_cash_transactions(user_id,cashbox_id);
create table public.kp_cash_audit_log (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.kp_profiles(user_id) on delete cascade,
  actor_user_id uuid not null,
  actor_email text,
  action text not null,
  record_id uuid not null,
  summary text not null,
  created_at timestamptz not null default clock_timestamp()
);
create index kp_audit_owner_time on public.kp_cash_audit_log(company_id,created_at desc);

alter table public.kp_profiles enable row level security;
alter table public.kp_cashboxes enable row level security;
alter table public.kp_cash_transactions enable row level security;
alter table public.kp_cash_audit_log enable row level security;
create policy kp_profile_read on public.kp_profiles for select to authenticated using (user_id = (select auth.uid()));
create policy kp_box_read on public.kp_cashboxes for select to authenticated using (user_id = (select auth.uid()));
create policy kp_tx_read on public.kp_cash_transactions for select to authenticated using (user_id = (select auth.uid()));
create policy kp_audit_read on public.kp_cash_audit_log for select to authenticated using (company_id = (select auth.uid()));
revoke all on public.kp_profiles, public.kp_cashboxes, public.kp_cash_transactions, public.kp_cash_audit_log from public, anon, authenticated;
grant select on public.kp_profiles, public.kp_cashboxes, public.kp_cash_transactions, public.kp_cash_audit_log to authenticated;

-- Private functions are not exposed via PostgREST. All writes go through
-- narrowly scoped functions that derive ownership from auth.uid(), not inputs.
create schema khezenty_public_private;
revoke all on schema khezenty_public_private from public, anon, authenticated;

create function khezenty_public_private.require_user() returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := auth.uid();
begin
  if u is null or not exists (select 1 from auth.users where id=u and email_confirmed_at is not null) then
    raise exception 'يلزم تسجيل الدخول وتأكيد البريد الإلكتروني.' using errcode='42501';
  end if;
  return u;
end
$$;
create function khezenty_public_private.lock_account() returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := khezenty_public_private.require_user();
begin
  -- Serializes all changes to an account, including both sides of a transfer.
  perform 1 from public.kp_profiles where user_id=u for update;
  if not found then raise exception 'الحساب لم يكتمل إعداده.'; end if;
  return u;
end
$$;
create function khezenty_public_private.audit(u uuid, op text, rid uuid, info text) returns void
language sql security definer set search_path = '' as $$
  insert into public.kp_cash_audit_log(company_id,actor_user_id,actor_email,action,record_id,summary)
  values(u,u,(select email from auth.users where id=u),op,rid,info);
$$;
create function khezenty_public_private.balance(u uuid, b uuid) returns numeric
language sql security definer set search_path = '' as $$
  select coalesce(sum(case when type='income' then amount else -amount end),0)
  from public.kp_cash_transactions where user_id=u and cashbox_id=b;
$$;

create function public.kp_initialize() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := khezenty_public_private.require_user();
begin
  -- ON CONFLICT also handles simultaneous first logins; no duplicate boxes.
  insert into public.kp_profiles(user_id,company_id,display_name)
    values(u,u,'مدير الحساب') on conflict(user_id) do nothing;
  if found then
    insert into public.kp_cashboxes(user_id,company_id,name)
      values (u,u,'الخزينة الرئيسية'),(u,u,'الخزينة الثانية'),(u,u,'الخزينة الثالثة');
  end if;
end
$$;

create function public.kp_save_cashbox(p_id uuid, p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := khezenty_public_private.lock_account(); result uuid; n text := btrim(p_name);
begin
  if n is null or char_length(n) not between 1 and 80 then raise exception 'اسم الخزينة غير صالح.'; end if;
  if p_id is null then
    insert into public.kp_cashboxes(user_id,company_id,name) values(u,u,n) returning id into result;
  else
    update public.kp_cashboxes set name=n where id=p_id and user_id=u returning id into result;
    if not found then raise exception 'الخزينة غير متاحة.' using errcode='42501'; end if;
  end if;
  perform khezenty_public_private.audit(u,case when p_id is null then 'إضافة خزينة' else 'تعديل خزينة' end,result,n);
  return result;
end
$$;

create function public.kp_save_movement(p_id uuid, p_cashbox uuid, p_type text, p_amount numeric,
 p_date date, p_category text, p_document text, p_description text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := khezenty_public_private.lock_account(); old public.kp_cash_transactions%rowtype;
  result uuid; prior numeric := 0; proposed numeric;
begin
  if p_type is null or p_type not in ('income','expense') or p_date is null
     or p_amount is null or not (p_amount between 0.01 and 999999999) or p_amount <> round(p_amount,2)
     or p_description is null or char_length(btrim(p_description)) not between 1 and 500 then
    raise exception 'بيانات الحركة غير صالحة.';
  end if;
  if not exists(select 1 from public.kp_cashboxes where id=p_cashbox and user_id=u) then
    raise exception 'الخزينة غير متاحة.' using errcode='42501';
  end if;
  if p_id is not null then
    select * into old from public.kp_cash_transactions
      where id=p_id and user_id=u and cashbox_id=p_cashbox and transfer_id is null;
    if not found then raise exception 'الحركة غير قابلة للتعديل.' using errcode='42501'; end if;
    prior := case when old.type='income' then old.amount else -old.amount end;
  end if;
  proposed := khezenty_public_private.balance(u,p_cashbox) - prior +
    case when p_type='income' then p_amount else -p_amount end;
  if proposed < 0 then raise exception 'الرصيد غير كافٍ.'; end if;
  if p_id is null then
    insert into public.kp_cash_transactions(user_id,cashbox_id,type,amount,transaction_date,category,document_no,description)
    values(u,p_cashbox,p_type,p_amount,p_date,nullif(btrim(p_category),''),nullif(btrim(p_document),''),btrim(p_description))
    returning id into result;
  else
    update public.kp_cash_transactions set type=p_type,amount=p_amount,transaction_date=p_date,
      category=nullif(btrim(p_category),''),document_no=nullif(btrim(p_document),''),description=btrim(p_description)
      where id=p_id and user_id=u returning id into result;
  end if;
  perform khezenty_public_private.audit(u,case when p_id is null then 'إضافة حركة' else 'تعديل حركة' end,result,btrim(p_description));
  return result;
end
$$;

create function public.kp_delete_movement(p_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := khezenty_public_private.lock_account(); old public.kp_cash_transactions%rowtype;
begin
  select * into old from public.kp_cash_transactions where id=p_id and user_id=u and transfer_id is null;
  if not found then raise exception 'الحركة غير قابلة للحذف.' using errcode='42501'; end if;
  if khezenty_public_private.balance(u,old.cashbox_id) -
     (case when old.type='income' then old.amount else -old.amount end) < 0 then
    raise exception 'حذف الحركة يؤدي إلى رصيد سالب.';
  end if;
  delete from public.kp_cash_transactions where id=p_id and user_id=u;
  perform khezenty_public_private.audit(u,'حذف حركة',p_id,old.description);
  return p_id;
end
$$;

create function public.kp_create_transfer(p_from_cashbox uuid,p_to_cashbox uuid,p_amount numeric,p_date date,p_description text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := khezenty_public_private.lock_account(); tr uuid := gen_random_uuid();
begin
  if p_from_cashbox is null or p_to_cashbox is null or p_from_cashbox=p_to_cashbox
    or p_amount is null or not(p_amount between 0.01 and 999999999) or p_amount<>round(p_amount,2)
    or p_date is null or p_description is null or char_length(btrim(p_description)) not between 1 and 500 then
    raise exception 'بيانات التحويل غير صالحة.';
  end if;
  if (select count(*) from public.kp_cashboxes where user_id=u and id in (p_from_cashbox,p_to_cashbox)) <> 2 then
    raise exception 'الخزينة غير متاحة.' using errcode='42501';
  end if;
  if khezenty_public_private.balance(u,p_from_cashbox)<p_amount then raise exception 'الرصيد غير كافٍ.'; end if;
  insert into public.kp_cash_transactions(user_id,cashbox_id,transfer_id,type,transaction_date,amount,category,description)
  values(u,p_from_cashbox,tr,'expense',p_date,p_amount,'تحويل داخلي',btrim(p_description)),
        (u,p_to_cashbox,tr,'income',p_date,p_amount,'تحويل داخلي',btrim(p_description));
  perform khezenty_public_private.audit(u,'تحويل',tr,btrim(p_description));
  return tr;
end
$$;

revoke all on all functions in schema khezenty_public_private from public, anon, authenticated;
revoke all on function public.kp_initialize(),
 public.kp_save_cashbox(uuid,text),
 public.kp_save_movement(uuid,uuid,text,numeric,date,text,text,text),
 public.kp_delete_movement(uuid),
 public.kp_create_transfer(uuid,uuid,numeric,date,text)
 from public, anon, authenticated;
grant execute on function public.kp_initialize(),
 public.kp_save_cashbox(uuid,text),
 public.kp_save_movement(uuid,uuid,text,numeric,date,text,text,text),
 public.kp_delete_movement(uuid),
 public.kp_create_transfer(uuid,uuid,numeric,date,text)
 to authenticated;
commit;
