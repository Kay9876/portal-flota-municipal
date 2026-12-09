-- Drops two legacy policies on public.profiles that use is_admin(), which ignores is_active.
-- A deactivated admin could still read and update every profile through them (pgTAP PR-UT-DB-06 and PR-UT-DB-10).
-- The newer policies (profiles_select_self_or_admin, profiles_admin_update, profiles_admin_insert) use is_active_admin() and stay.

drop policy if exists prof_select on public.profiles;
drop policy if exists prof_admin  on public.profiles;

-- UNDO (run manually only if needed; kept commented so the migration runner never executes it):
-- create policy prof_select on public.profiles
--   for select to authenticated
--   using ((id = auth.uid()) or is_admin());
--
-- create policy prof_admin on public.profiles
--   for update to authenticated
--   using (is_admin()) with check (is_admin());