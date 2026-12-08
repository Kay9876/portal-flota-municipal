begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(12);

-- Test data: u1 and u2 normal users (the signup data has their names) | u3 active admin | u4 inactive admin
insert into auth.users (id, email, raw_user_meta_data) values
('fa000000-0000-4000-8000-000000000001', 'pr-ut-db-1@example.test', '{"first_name": "Ana", "last_name": "Test"}'),
('fa000000-0000-4000-8000-000000000002', 'pr-ut-db-2@example.test', '{"first_name": "Luis", "last_name": "Test"}'),
('fa000000-0000-4000-8000-000000000003', 'pr-ut-db-3@example.test', '{}'),
('fa000000-0000-4000-8000-000000000004', 'pr-ut-db-4@example.test', '{}');

update public.profiles set is_admin = true where id = 'fa000000-0000-4000-8000-000000000003';
update public.profiles set is_admin = true, is_active = false where id = 'fa000000-0000-4000-8000-000000000004';

-- Helper: runs a statement as a user (NULL = anonymous). Returns the value of a SELECT,
-- the number of rows affected by INSERT/UPDATE/DELETE, or the SQLSTATE if it fails.
create function pg_temp.as_user(uid text, stmt text) returns text language plpgsql as $f$
declare r text; n integer;
begin
    perform set_config('request.jwt.claim.sub', coalesce(uid, ''), true);
    perform set_config('request.jwt.claims',
        case when uid is null then '' else json_build_object('sub', uid, 'role', 'authenticated')::text end, true);
    execute case when uid is null then 'set local role anon' else 'set local role authenticated' end;
    begin
        if left(ltrim(stmt), 6) ilike 'select' then
            execute stmt into r;
        else
            execute stmt;
            get diagnostics n = row_count;
            r := n::text;
        end if;
    exception when others then
        r := sqlstate;
    end;
    execute 'reset role';
    return r;
end
$f$;

-- ---------------------------------------------------------------
-- Creating a profile
-- ---------------------------------------------------------------
insert into tap(line) select is(
    (select count(*)::text from public.profiles where id = 'fa000000-0000-4000-8000-000000000001'),
    '1', 'PR-UT-DB-01 a new auth user gets a profile automatically');
insert into tap(line) select is(
    (select first_name || ' ' || last_name from public.profiles where id = 'fa000000-0000-4000-8000-000000000001'),
    'Ana Test', 'PR-UT-DB-02 the profile takes the first and last name from the signup data');
insert into tap(line) select is(
    (select (is_admin is false and is_global_viewer is false and is_mechanic is false and is_director is false
             and is_kiosk is false and is_active is true)::text
     from public.profiles where id = 'fa000000-0000-4000-8000-000000000002'),
    'true', 'PR-UT-DB-03 a new profile has no roles and is active');

-- ---------------------------------------------------------------
-- Reading
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000001', $$select count(*)::text from public.profiles where id = 'fa000000-0000-4000-8000-000000000002'$$),
    '0', 'PR-UT-DB-04 a normal user cannot read another user''s profile');
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000003', $$select count(*)::text from public.profiles
        where id in ('fa000000-0000-4000-8000-000000000001', 'fa000000-0000-4000-8000-000000000002', 'fa000000-0000-4000-8000-000000000004')$$),
    '3', 'PR-UT-DB-05 an active admin can read all profiles');
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000004', $$select count(*)::text from public.profiles
        where id in ('fa000000-0000-4000-8000-000000000001', 'fa000000-0000-4000-8000-000000000002', 'fa000000-0000-4000-8000-000000000003')$$),
    '0', 'PR-UT-DB-06 an inactive admin cannot read other users'' profiles');
insert into tap(line) select is(
    pg_temp.as_user(null, $$select count(*)::text from public.profiles where id::text like 'fa000000%'$$),
    '0', 'PR-UT-DB-07 an anonymous user cannot read profiles');

-- ---------------------------------------------------------------
-- Changing
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000001', $$update public.profiles set is_admin = true where id = 'fa000000-0000-4000-8000-000000000001'$$),
    '0', 'PR-UT-DB-08 a normal user cannot make themselves admin');
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000003', $$update public.profiles set is_mechanic = true where id = 'fa000000-0000-4000-8000-000000000002'$$),
    '1', 'PR-UT-DB-09 an active admin can update another user''s roles');
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000004', $$update public.profiles set is_mechanic = true where id = 'fa000000-0000-4000-8000-000000000001'$$),
    '0', 'PR-UT-DB-10 an inactive admin cannot update profiles');
insert into tap(line) select is(
    pg_temp.as_user('fa000000-0000-4000-8000-000000000001', $$insert into public.profiles (id, first_name) values (gen_random_uuid(), 'PR-UT-DB new')$$),
    '42501', 'PR-UT-DB-11 a normal user cannot insert a profile');

-- ---------------------------------------------------------------
-- Helper function
-- ---------------------------------------------------------------
insert into tap(line) select is(
    'admin=' || pg_temp.as_user('fa000000-0000-4000-8000-000000000003', $$select public.is_admin()::text$$)
    || ',normal=' || pg_temp.as_user('fa000000-0000-4000-8000-000000000001', $$select public.is_admin()::text$$)
    || ',anon=' || pg_temp.as_user(null, $$select public.is_admin()::text$$),
    'admin=true,normal=false,anon=false', 'PR-UT-DB-12 is_admin() is true for an admin and false for a normal user and an anonymous user');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;