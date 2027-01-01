-- Khezenty V6 approval RLS hotfix.
-- Run ONLY in the separate public Supabase project: ulkajxnkjtmjsqetmhlx.
-- Fixes "permission denied for function is_approved" without exposing
-- the private approval helper to authenticated users.
begin;

drop policy if exists kp_profile_read on public.kp_profiles;
create policy kp_profile_read on public.kp_profiles for select to authenticated
using (user_id=(select auth.uid()) and public.kp_account_status()='approved');

drop policy if exists kp_box_read on public.kp_cashboxes;
create policy kp_box_read on public.kp_cashboxes for select to authenticated
using (user_id=(select auth.uid()) and public.kp_account_status()='approved');

drop policy if exists kp_tx_read on public.kp_cash_transactions;
create policy kp_tx_read on public.kp_cash_transactions for select to authenticated
using (user_id=(select auth.uid()) and public.kp_account_status()='approved');

drop policy if exists kp_audit_read on public.kp_cash_audit_log;
create policy kp_audit_read on public.kp_cash_audit_log for select to authenticated
using (company_id=(select auth.uid()) and public.kp_account_status()='approved');

commit;
