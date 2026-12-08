begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(23);

-- Test data: two departments, three vehicles (KKT001, KKT002 in Dept A; KKT003 in Dept B) and three users
insert into public.departments (name) values ('KK-UT-DB Dept A'), ('KK-UT-DB Dept B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'KK-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'KKT001', '1KK00000000000001'),
((select id from public.departments where name = 'KK-UT-DB Dept A'), 'Honda',  'Test', 2024, 'KKT002', '1KK00000000000002'),
((select id from public.departments where name = 'KK-UT-DB Dept B'), 'Ford',   'Test', 2024, 'KKT003', '1KK00000000000003');

-- k1: kiosk account | k2: normal user, Dept A view + update | k3: global viewer
insert into auth.users (id, email, raw_user_meta_data) values
('f2000000-0000-4000-8000-000000000001', 'kk-ut-db-1@example.test', '{}'),
('f2000000-0000-4000-8000-000000000002', 'kk-ut-db-2@example.test', '{}'),
('f2000000-0000-4000-8000-000000000003', 'kk-ut-db-3@example.test', '{}');

update public.profiles set is_kiosk = true where id = 'f2000000-0000-4000-8000-000000000001';
update public.profiles set is_global_viewer = true where id = 'f2000000-0000-4000-8000-000000000003';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f2000000-0000-4000-8000-000000000002', (select id from public.departments where name = 'KK-UT-DB Dept A'), true, false, true, now());

-- Loans: open in Dept A, open in Dept B, returned in Dept A. Plus one fuel ticket.
insert into public.key_register (vehicle_id, kr_date, driver_name, key_pickup, key_handover) values
((select id from public.vehicles where license_plate = 'KKT001'), '2026-04-03', 'KK-UT-DB open A',   '2026-04-03 08:00-04', null),
((select id from public.vehicles where license_plate = 'KKT003'), '2026-04-03', 'KK-UT-DB open B',   '2026-04-03 08:00-04', null),
((select id from public.vehicles where license_plate = 'KKT002'), '2026-04-01', 'KK-UT-DB closed A', '2026-04-01 08:00-04', '2026-04-01 10:00-04');

insert into public.fuel_register (vehicle_id, control_number, fuel_type, dispatch_date, requesting_department,
    amount_requested, requester_name, requester_license, mileage, authorized_by, authorized_signature,
    amount_dispatched, liters, employee_name, employee_license, employee_signature, supplier_name, supplier_signature)
values ((select id from public.vehicles where license_plate = 'KKT001'), 'KK-UT-DB-FUEL', 'gasolina', current_date,
    'Obras Públicas', 50.00, 'Test Requester', '1234567', 45210, 'Test Authorizer', true,
    48.50, 45.20, 'Test Employee', '7654321', true, 'Test Supplier', true);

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
-- A. Kiosk account and flag
-- ---------------------------------------------------------------
insert into tap(line) select has_column('public', 'profiles', 'is_kiosk',
    'KK-UT-DB-01 profiles.is_kiosk column exists');
insert into tap(line) select is(
    (select is_kiosk from public.profiles where id = 'f2000000-0000-4000-8000-000000000002'), false,
    'KK-UT-DB-02 is_kiosk defaults to false for a new profile');
insert into tap(line) select has_function('public', 'is_kiosk', array[]::text[],
    'KK-UT-DB-03 is_kiosk() function exists');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', 'select public.is_kiosk()::text'), 'true',
    'KK-UT-DB-04 is_kiosk() is true for a kiosk account');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000002', 'select public.is_kiosk()::text'), 'false',
    'KK-UT-DB-05 is_kiosk() is false for a normal user');

-- ---------------------------------------------------------------
-- B. Policies
-- ---------------------------------------------------------------
insert into tap(line) select is(
    (select count(*)::integer from pg_policies
     where schemaname = 'public' and tablename = 'key_register'
       and (policyname, cmd) in (('kiosk_select_keys', 'SELECT'), ('kiosk_insert_keys', 'INSERT'), ('kiosk_return_keys', 'UPDATE'))),
    3, 'KK-UT-DB-06 key_register has the three kiosk policies');

-- ---------------------------------------------------------------
-- C. Reading
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register where driver_name = 'KK-UT-DB open A'$$),
    '1', 'KK-UT-DB-07 a kiosk account sees open loans');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register where driver_name = 'KK-UT-DB closed A'$$),
    '0', 'KK-UT-DB-08 a kiosk account does not see returned loans');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register where driver_name = 'KK-UT-DB open B'$$),
    '1', 'KK-UT-DB-09 a kiosk account sees open loans from all departments');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', $$select count(*)::text from public.vehicles where license_plate like 'KKT%'$$),
    '3', 'KK-UT-DB-10 a kiosk account can read the vehicle list');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', $$select count(*)::text from public.departments where name like 'KK-UT-DB Dept%'$$),
    '2', 'KK-UT-DB-11 a kiosk account can read the departments list');

-- ---------------------------------------------------------------
-- D. Registering a loan (vehicle ids are looked up here, not inside the user's session)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', format(
        $$insert into public.key_register (vehicle_id, kr_date, driver_name, driver_license_num, user_department_id,
            user_department, destination, passenger_name, key_pickup, key_handover, has_signature, signature_path, source)
          values (%L, '2026-05-01', 'KK-UT-DB kiosk insert', null, %L, 'KK-UT-DB Dept A', 'Test destination', null,
            '2026-05-01 08:00-04', null, true, 'signatures/kk_ut_db_test.png', 'manual')$$,
        (select id from public.vehicles where license_plate = 'KKT002'),
        (select id from public.departments where name = 'KK-UT-DB Dept A'))),
    '1', 'KK-UT-DB-12 a kiosk account can register a loan with the app payload');
insert into tap(line) select is(
    (select created_by::text from public.key_register where driver_name = 'KK-UT-DB kiosk insert'),
    'f2000000-0000-4000-8000-000000000001',
    'KK-UT-DB-13 created_by is set to the kiosk account automatically');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', format(
        $$insert into public.key_register (vehicle_id, kr_date, driver_name, key_pickup, key_handover, created_by)
          values (%L, '2026-05-02', 'KK-UT-DB other name', '2026-05-02 08:00-04', null, 'f2000000-0000-4000-8000-000000000002')$$,
        (select id from public.vehicles where license_plate = 'KKT002'))),
    '42501', 'KK-UT-DB-14 a kiosk account cannot register a loan in someone else''s name');
-- KKT002 is already out because of test 12
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001', format(
        $$insert into public.key_register (vehicle_id, kr_date, driver_name, driver_license_num, user_department_id,
            user_department, destination, passenger_name, key_pickup, key_handover, has_signature, signature_path, source)
          values (%L, '2026-05-03', 'KK-UT-DB second open', null, %L, 'KK-UT-DB Dept A', 'Test destination', null,
            '2026-05-03 08:00-04', null, true, 'signatures/kk_ut_db_test2.png', 'manual')$$,
        (select id from public.vehicles where license_plate = 'KKT002'),
        (select id from public.departments where name = 'KK-UT-DB Dept A'))),
    '23P01', 'KK-UT-DB-15 a kiosk account cannot register a second open loan for a vehicle that is already out');

-- ---------------------------------------------------------------
-- E. Returning a key
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001',
        $$update public.key_register set key_handover = '2026-04-03 12:00-04'
          where driver_name = 'KK-UT-DB open A' and key_handover is null$$),
    '1', 'KK-UT-DB-16 a kiosk account can return an open key');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001',
        $$update public.key_register set key_handover = '2026-04-01 11:00-04' where driver_name = 'KK-UT-DB closed A'$$),
    '0', 'KK-UT-DB-17 a kiosk account cannot change a key that was already returned');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000002',
        $$update public.key_register set key_handover = '2026-04-03 12:00-04'
          where driver_name = 'KK-UT-DB open B' and key_handover is null$$),
    '0', 'KK-UT-DB-18 a normal user with update permission cannot return a key');
-- Expected to fail while the update policy allows any column to change
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001',
        $$update public.key_register set driver_name = 'KK-UT-DB edited name' where driver_name = 'KK-UT-DB open B'$$),
    '0', 'KK-UT-DB-19 a kiosk account cannot edit other fields of an open loan');

-- ---------------------------------------------------------------
-- F. Least privilege
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001',
        $$delete from public.key_register where driver_name = 'KK-UT-DB kiosk insert'$$),
    '0', 'KK-UT-DB-20 a kiosk account cannot delete loans');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001',
        $$update public.vehicles set model = 'HACKED' where license_plate = 'KKT001'$$),
    '0', 'KK-UT-DB-21 a kiosk account cannot modify vehicles');
insert into tap(line) select is(
    'kiosk=' || pg_temp.as_user('f2000000-0000-4000-8000-000000000001', $$select count(*)::text from public.fuel_register where control_number = 'KK-UT-DB-FUEL'$$)
    || ',viewer=' || pg_temp.as_user('f2000000-0000-4000-8000-000000000003', $$select count(*)::text from public.fuel_register where control_number = 'KK-UT-DB-FUEL'$$),
    'kiosk=0,viewer=1', 'KK-UT-DB-22 a kiosk account cannot see fuel records');
insert into tap(line) select is(
    pg_temp.as_user('f2000000-0000-4000-8000-000000000001',
        $$insert into storage.objects (bucket_id, name) values ('key-signatures', 'signatures/kk_ut_db_upload_test.png')$$),
    '1', 'KK-UT-DB-23 a kiosk account can upload a signature image to the key-signatures bucket');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;