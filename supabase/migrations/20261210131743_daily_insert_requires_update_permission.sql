-- daily_register: only users with update permission on the vehicle's department can insert trips.
-- Before, the policy only checked fm_can_see_department(), so a view-only user could insert (pgTAP DR-UT-DB-19).
-- Admins (IT) do not log trips, so there is no admin clause.

drop policy if exists daily_insert on public.daily_register;

create policy daily_insert on public.daily_register
for insert to authenticated
with check (
  created_by = auth.uid()
  and public.has_permission(
        (select v.department_id from public.vehicles v where v.id = daily_register.vehicle_id),
        'update')
);

-- Undo just in case the migration needs to be reverted 
Restore the policy exactly as saved from: select policyname, cmd, with_check from pg_policies
  where tablename = 'daily_register' and policyname = 'daily_insert';
It was: created_by = auth.uid() AND fm_can_see_department(<the vehicle's department_id>)

drop policy if exists daily_insert on public.daily_register;
create policy daily_insert on public.daily_register
for insert to authenticated
with check (
  created_by = auth.uid()
  and public.fm_can_see_department(
        (select v.department_id from public.vehicles v where v.id = daily_register.vehicle_id))
);