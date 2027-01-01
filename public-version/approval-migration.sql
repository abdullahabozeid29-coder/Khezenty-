-- Khezenty Public V6: owner-approved registration.
-- Run ONLY in the separate public Supabase project: ulkajxnkjtmjsqetmhlx.
-- This migration preserves existing user data and keeps signup disabled until UI + tests are deployed.
begin;

create table if not exists public.kp_app_owner (
  singleton boolean primary key default true check (singleton),
  owner_user_id uuid not null unique references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);
insert into public.kp_app_owner(singleton, owner_user_id)
values (true, 'c796befe-35fa-4c4f-9053-a7ff3338825e'::uuid)
on conflict (singleton) do update set owner_user_id = excluded.owner_user_id;

create table if not exists public.kp_registration_requests (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  requested_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id)
);
alter table public.kp_app_owner enable row level security;
alter table public.kp_registration_requests enable row level security;
revoke all on public.kp_app_owner, public.kp_registration_requests from public, anon, authenticated;

-- Preserve access for accounts already provisioned before this migration.
insert into public.kp_registration_requests(user_id,email,status,reviewed_at)
select p.user_id, coalesce(u.email,''), 'approved', now()
from public.kp_profiles p join auth.users u on u.id=p.user_id
on conflict (user_id) do update set status='approved', reviewed_at=now();

-- The configured owner is approved even if their profile was not yet provisioned.
insert into public.kp_registration_requests(user_id,email,status,reviewed_at)
select u.id, coalesce(u.email,''), 'approved', now()
from auth.users u
join public.kp_app_owner o on o.owner_user_id=u.id
on conflict (user_id) do update set status='approved', reviewed_at=now();

create or replace function khezenty_public_private.is_owner()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.kp_app_owner o where o.owner_user_id = auth.uid()
  );
$$;

create or replace function khezenty_public_private.is_approved(p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.kp_registration_requests r
    where r.user_id=p_user and r.status='approved'
  );
$$;

-- New Auth users are recorded as pending immediately. They receive no app data.
create or replace function khezenty_public_private.capture_signup_request()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists(select 1 from public.kp_app_owner o where o.owner_user_id=new.id) then
    insert into public.kp_registration_requests(user_id,email,status)
    values(new.id, coalesce(new.email,''), 'pending')
    on conflict(user_id) do update set email=excluded.email;
  end if;
  return new;
end;
$$;
drop trigger if exists kp_capture_signup_request on auth.users;
create trigger kp_capture_signup_request
after insert on auth.users
for each row execute function khezenty_public_private.capture_signup_request();

-- Every existing data RPC now requires explicit approval.
create or replace function khezenty_public_private.require_user() returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := auth.uid();
begin
  if u is null or not exists (select 1 from auth.users where id=u and email_confirmed_at is not null) then
    raise exception 'يلزم تسجيل الدخول وتأكيد البريد الإلكتروني.' using errcode='42501';
  end if;
  if not khezenty_public_private.is_approved(u) then
    raise exception 'حسابك قيد مراجعة مالك التطبيق ولم تتم الموافقة عليه بعد.' using errcode='42501';
  end if;
  return u;
end
$$;

-- Status endpoint used by the login screen before opening the application.
create or replace function public.kp_is_app_owner()
returns boolean language sql stable security definer set search_path = '' as $$
  select khezenty_public_private.is_owner();
$$;

create or replace function public.kp_account_status()
returns text language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); s text;
begin
  if u is null then return 'signed_out'; end if;
  if exists(select 1 from auth.users where id=u and email_confirmed_at is null) then return 'confirm_email'; end if;
  if khezenty_public_private.is_owner() then return 'approved'; end if;
  select r.status into s from public.kp_registration_requests r where r.user_id=u;
  return coalesce(s,'pending');
end
$$;

create or replace function public.kp_owner_list_requests()
returns table(user_id uuid,email text,status text,requested_at timestamptz,reviewed_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not khezenty_public_private.is_owner() then
    raise exception 'غير مصرح: هذه الشاشة لمالك التطبيق فقط.' using errcode='42501';
  end if;
  return query
    select r.user_id,r.email,r.status,r.requested_at,r.reviewed_at
    from public.kp_registration_requests r
    order by case r.status when 'pending' then 0 else 1 end, r.requested_at;
end
$$;

create or replace function public.kp_owner_review_request(p_user_id uuid,p_decision text)
returns void language plpgsql security definer set search_path = '' as $$
declare mail text;
begin
  if not khezenty_public_private.is_owner() then
    raise exception 'غير مصرح: مالك التطبيق فقط يمكنه اعتماد الحسابات.' using errcode='42501';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'قرار المراجعة غير صالح.';
  end if;
  select email into mail from public.kp_registration_requests
    where user_id=p_user_id and status='pending' for update;
  if not found then raise exception 'طلب التسجيل غير موجود أو تمت مراجعته بالفعل.'; end if;
  if p_decision='approved' then
    if not exists(select 1 from auth.users where id=p_user_id and email_confirmed_at is not null) then
      raise exception 'لا يمكن اعتماد حساب قبل تأكيد البريد الإلكتروني.';
    end if;
    update public.kp_registration_requests
      set status='approved', reviewed_at=now(), reviewed_by=auth.uid()
      where user_id=p_user_id;
    insert into public.kp_profiles(user_id,company_id,display_name)
      values(p_user_id,p_user_id,'مدير الحساب') on conflict(user_id) do nothing;
    if found then
      insert into public.kp_cashboxes(user_id,company_id,name)
        values (p_user_id,p_user_id,'الخزينة الرئيسية'),
               (p_user_id,p_user_id,'الخزينة الثانية'),
               (p_user_id,p_user_id,'الخزينة الثالثة');
    end if;
  else
    update public.kp_registration_requests
      set status='rejected', reviewed_at=now(), reviewed_by=auth.uid()
      where user_id=p_user_id;
  end if;
end
$$;

-- A user can read their own request status only; the owner reads via the guarded RPC.
create policy kp_request_read_own on public.kp_registration_requests
for select to authenticated using (user_id=(select auth.uid()));
drop policy if exists kp_profile_read on public.kp_profiles;
create policy kp_profile_read on public.kp_profiles for select to authenticated
using (user_id=(select auth.uid()) and khezenty_public_private.is_approved((select auth.uid())));
drop policy if exists kp_box_read on public.kp_cashboxes;
create policy kp_box_read on public.kp_cashboxes for select to authenticated
using (user_id=(select auth.uid()) and khezenty_public_private.is_approved((select auth.uid())));
drop policy if exists kp_tx_read on public.kp_cash_transactions;
create policy kp_tx_read on public.kp_cash_transactions for select to authenticated
using (user_id=(select auth.uid()) and khezenty_public_private.is_approved((select auth.uid())));
drop policy if exists kp_audit_read on public.kp_cash_audit_log;
create policy kp_audit_read on public.kp_cash_audit_log for select to authenticated
using (company_id=(select auth.uid()) and khezenty_public_private.is_approved((select auth.uid())));

revoke all on all functions in schema khezenty_public_private from public, anon, authenticated;
revoke all on function public.kp_account_status(), public.kp_owner_list_requests(),
 public.kp_owner_review_request(uuid,text) from public, anon, authenticated;
grant execute on function public.kp_account_status(), public.kp_is_app_owner() to authenticated;
grant execute on function public.kp_owner_list_requests(), public.kp_owner_review_request(uuid,text) to authenticated;
-- Restore the intended grants for existing application RPCs after function privileges were tightened.
grant execute on function public.kp_initialize(),
 public.kp_save_cashbox(uuid,text),
 public.kp_save_movement(uuid,uuid,text,numeric,date,text,text,text),
 public.kp_delete_movement(uuid),
 public.kp_create_transfer(uuid,uuid,numeric,date,text)
 to authenticated;

commit;
