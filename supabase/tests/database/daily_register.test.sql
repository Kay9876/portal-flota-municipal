begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(20);

-- Test data: two departments, three vehicles (DRT001, DRT002 in Dept A; DRT003 in Dept B) and four users
insert into public.departments (name) values ('DR-UT-DB Dept A'), ('DR-UT-DB Dept B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'DR-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'DRT001', '1DR00000000000001'),
((select id from public.departments where name = 'DR-UT-DB Dept A'), 'Honda',  'Test', 2024, 'DRT002', '1DR00000000000002'),
((select id from public.departments where name = 'DR-UT-DB Dept B'), 'Ford',   'Test', 2024, 'DRT003', '1DR00000000000003');

-- u1: Dept A view only | u2: Dept A view + update | u3: no permission | u4: global viewer
insert into auth.users (id, email, raw_user_meta_data) values
('f3000000-0000-4000-8000-000000000001', 'dr-ut-db-1@example.test', '{}'),
('f3000000-0000-4000-8000-000000000002', 'dr-ut-db-2@example.test', '{}'),
('f3000000-0000-4000-8000-000000000003', 'dr-ut-db-3@example.test', '{}'),
('f3000000-0000-4000-8000-000000000004', 'dr-ut-db-4@example.test', '{}');

update public.profiles set is_global_viewer = true where id = 'f3000000-0000-4000-8000-000000000004';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f3000000-0000-4000-8000-000000000001', (select id from public.departments where name = 'DR-UT-DB Dept A'), true, false, false, now()),
('f3000000-0000-4000-8000-000000000002', (select id from public.departments where name = 'DR-UT-DB Dept A'), true, false, true, now());

-- Helper 1: builds the INSERT statement of a trip (plate 'NONE' = a vehicle that does not exist)
create function pg_temp.trip_sql(plate text, tag text, d text, dep_time text,
                                 dep_mi text default null, arr_mi text default null, dept text default null) returns text
language sql as $f$
    select format('insert into public.daily_register (vehicle_id, departure_date, driver_name, departure_time,
                       departure_mileage, arrival_mileage, user_department_id)
                   values (%L, %L, %L, %L, %L, %L, %L)',
        coalesce((select id from public.vehicles where license_plate = plate), 999999999),
        d, 'DR-UT-DB ' || tag, dep_time, dep_mi, arr_mi, dept)
$f$;

-- Helper 2: runs a statement as a user (NULL = anonymous). Returns the value of a SELECT,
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
-- Data rules
-- ---------------------------------------------------------------
insert into tap(line) select col_not_null('public', 'daily_register', 'vehicle_id',
    'DR-UT-DB-01 vehicle_id is required');
insert into tap(line) select lives_ok(pg_temp.trip_sql('DRT001', 'A valid', '2026-01-10', '08:00', '1000', '1050'),
    'DR-UT-DB-02 accepts a valid trip');
insert into tap(line) select lives_ok(pg_temp.trip_sql('DRT001', 'A open', '2026-01-11', '08:00', '1050'),
    'DR-UT-DB-03 accepts a trip without arrival data (open trip)');
insert into tap(line) select throws_ok(pg_temp.trip_sql('DRT001', 'A reversed', '2026-01-13', '08:00', '1000', '900'),
    '23514', null, 'DR-UT-DB-04 rejects an arrival mileage lower than the departure mileage');
insert into tap(line) select throws_ok(pg_temp.trip_sql('NONE', 'A vehicle', '2026-01-14', '08:00', '1000', '1050'),
    '23503', null, 'DR-UT-DB-05 rejects a nonexistent vehicle');
insert into tap(line) select throws_ok(pg_temp.trip_sql('DRT001', 'A dept', '2026-01-14', '08:00', '1000', '1050', '999999999'),
    '23503', null, 'DR-UT-DB-06 rejects a nonexistent department');

-- A trip linked to a scan: deleting the scan must keep the trip
insert into public.document_templates (slug, name, target_table) values ('dr-ut-db', 'DR-UT-DB', 'daily_register');
insert into public.document_scans (template_id, file_path)
values ((select id from public.document_templates where slug = 'dr-ut-db'), 'dr-ut-db.png');
insert into public.daily_register (vehicle_id, departure_date, driver_name, departure_time, scan_id)
values ((select id from public.vehicles where license_plate = 'DRT002'), '2026-01-15', 'DR-UT-DB A scan', '08:00',
        (select id from public.document_scans where file_path = 'dr-ut-db.png'));
delete from public.document_scans where file_path = 'dr-ut-db.png';
insert into tap(line) select is(
    (select count(*)::text from public.daily_register where driver_name = 'DR-UT-DB A scan' and scan_id is null),
    '1', 'DR-UT-DB-07 deleting a scan keeps the trip and clears its scan_id');

-- created_by comes from auth.uid() when the insert does not set it
select set_config('request.jwt.claim.sub', 'f3000000-0000-4000-8000-000000000002', true);
insert into public.daily_register (vehicle_id, departure_date, driver_name, departure_time)
values ((select id from public.vehicles where license_plate = 'DRT002'), '2026-01-16', 'DR-UT-DB A creator', '08:00');
select set_config('request.jwt.claim.sub', '', true);
insert into tap(line) select is(
    (select created_by::text from public.daily_register where driver_name = 'DR-UT-DB A creator'),
    'f3000000-0000-4000-8000-000000000002',
    'DR-UT-DB-08 created_by is set to the logged-in user automatically');

-- same vehicle, date and departure time as test 02
insert into tap(line) select throws_ok(pg_temp.trip_sql('DRT001', 'A duplicate', '2026-01-10', '08:00', '1000', '1050'),
    '23505', null, 'DR-UT-DB-09 rejects the same trip twice (same vehicle, date and departure time)');
insert into tap(line) select lives_ok(pg_temp.trip_sql('DRT001', 'A later', '2026-01-10', '09:00', '1050', '1100'),
    'DR-UT-DB-10 accepts the same vehicle and date with a different departure time');
insert into tap(line) select lives_ok(
    $$insert into public.daily_register (vehicle_id, departure_date, driver_name)
      select id, '2026-01-17', d from public.vehicles, (values ('DR-UT-DB A no time 1'), ('DR-UT-DB A no time 2')) t(d)
      where license_plate = 'DRT001'$$,
    'DR-UT-DB-11 accepts two trips without departure time for the same vehicle and date');

-- ---------------------------------------------------------------
-- Row level security (Dept A rows were created above; add one Dept B row)
-- ---------------------------------------------------------------
insert into public.daily_register (vehicle_id, departure_date, driver_name, departure_time)
values ((select id from public.vehicles where license_plate = 'DRT003'), '2026-04-01', 'DR-UT-DB B trip', '08:00');

insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000001', $$select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB A%'$$),
    (select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB A%'),
    'DR-UT-DB-12 a user with view permission sees their department''s trips');
insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000001', $$select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB B%'$$),
    '0', 'DR-UT-DB-13 that user sees none of another department''s trips');
insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000003', $$select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB%'$$),
    '0', 'DR-UT-DB-14 a user without permission sees no trips');
insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000004', $$select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB%'$$),
    (select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB%'),
    'DR-UT-DB-15 a global viewer sees the trips of all departments');
insert into tap(line) select is(
    pg_temp.as_user(null, $$select count(*)::text from public.daily_register where driver_name like 'DR-UT-DB%'$$),
    '0', 'DR-UT-DB-16 an anonymous user sees no trips');

insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000002', pg_temp.trip_sql('DRT002', 'A updater', '2026-04-05', '08:00', '1000', '1050')),
    '1', 'DR-UT-DB-17 a user with update permission can insert a trip for their department''s vehicle');
insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000002', pg_temp.trip_sql('DRT003', 'B updater', '2026-04-06', '08:00', '1000', '1050')),
    '42501', 'DR-UT-DB-18 the same user cannot insert for another department''s vehicle');
insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000001', pg_temp.trip_sql('DRT002', 'A viewer', '2026-04-07', '08:00', '1000', '1050')),
    '42501', 'DR-UT-DB-19 a user with only view permission cannot insert');
insert into tap(line) select is(
    pg_temp.as_user('f3000000-0000-4000-8000-000000000003', pg_temp.trip_sql('DRT002', 'A nobody', '2026-04-08', '08:00', '1000', '1050')),
    '42501', 'DR-UT-DB-20 a user without permission cannot insert');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;