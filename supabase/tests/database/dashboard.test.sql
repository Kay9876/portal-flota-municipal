begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(25);

-- Test data: two departments, three vehicles (DST001 active and DST002 inactive in Dept A; DST003 in Dept B) and three users
insert into public.departments (name) values ('DS-UT-DB Dept A'), ('DS-UT-DB Dept B');

-- DST002 is decommissioned: a live trigger sets is_active from the vehicle status (is_active = status <> 'decomisado')
insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin, status) values
((select id from public.departments where name = 'DS-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'DST001', '1DS00000000000001', 'activo'),
((select id from public.departments where name = 'DS-UT-DB Dept A'), 'Honda',  'Test', 2024, 'DST002', '1DS00000000000002', 'decomisado'),
((select id from public.departments where name = 'DS-UT-DB Dept B'), 'Ford',   'Test', 2024, 'DST003', '1DS00000000000003', 'activo');

-- u1: Dept A view only | u2: no permission | u3: global viewer
insert into auth.users (id, email, raw_user_meta_data) values
('f4000000-0000-4000-8000-000000000001', 'ds-ut-db-1@example.test', '{}'),
('f4000000-0000-4000-8000-000000000002', 'ds-ut-db-2@example.test', '{}'),
('f4000000-0000-4000-8000-000000000003', 'ds-ut-db-3@example.test', '{}');

update public.profiles set is_global_viewer = true where id = 'f4000000-0000-4000-8000-000000000003';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f4000000-0000-4000-8000-000000000001', (select id from public.departments where name = 'DS-UT-DB Dept A'), true, false, false, now());

-- Keys: Dept A has an open loan, an unknown return and a normal return; Dept B has an open loan
insert into public.key_register (vehicle_id, kr_date, driver_name, key_pickup, key_handover, return_unknown) values
((select id from public.vehicles where license_plate = 'DST001'), '2026-03-02', 'DS-UT-DB open A',    '2026-03-02 08:00-04', null, false),
((select id from public.vehicles where license_plate = 'DST002'), '2026-03-02', 'DS-UT-DB unknown A', '2026-03-02 08:00-04', '2026-03-02 08:00-04', true),
((select id from public.vehicles where license_plate = 'DST001'), '2026-03-01', 'DS-UT-DB closed A',  '2026-03-01 08:00-04', '2026-03-01 10:00-04', false),
((select id from public.vehicles where license_plate = 'DST003'), '2026-03-02', 'DS-UT-DB open B',    '2026-03-02 08:00-04', null, false);

-- Trips (range used below is 2026-02-01 to 2026-02-28): first day, middle, last day, one outside, one in Dept B
insert into public.daily_register (vehicle_id, departure_date, driver_name) values
((select id from public.vehicles where license_plate = 'DST001'), '2026-02-01', 'DS-UT-DB A first'),
((select id from public.vehicles where license_plate = 'DST001'), '2026-02-15', 'DS-UT-DB A middle'),
((select id from public.vehicles where license_plate = 'DST001'), '2026-02-28', 'DS-UT-DB A last'),
((select id from public.vehicles where license_plate = 'DST001'), '2026-03-05', 'DS-UT-DB A late'),
((select id from public.vehicles where license_plate = 'DST003'), '2026-02-10', 'DS-UT-DB B trip');

-- Incidents: one per department
insert into public.incident_reports (reporter_name, plate, vehicle_id, department_id, reporter_department_id, description) values
('DS-UT-DB A', 'DST001', (select id from public.vehicles where license_plate = 'DST001'),
    (select id from public.departments where name = 'DS-UT-DB Dept A'), (select id from public.departments where name = 'DS-UT-DB Dept A'), 'Incident in Dept A'),
('DS-UT-DB B', 'DST003', (select id from public.vehicles where license_plate = 'DST003'),
    (select id from public.departments where name = 'DS-UT-DB Dept B'), (select id from public.departments where name = 'DS-UT-DB Dept B'), 'Incident in Dept B');

-- Helper 1: inserts one fuel ticket
create function pg_temp.fuel(plate text, ctl text, d date, amt numeric) returns void language sql as $f$
    insert into public.fuel_register (vehicle_id, control_number, fuel_type, dispatch_date, requesting_department,
        amount_requested, requester_name, requester_license, mileage, authorized_by, authorized_signature,
        amount_dispatched, liters, employee_name, employee_license, employee_signature, supplier_name, supplier_signature)
    values ((select id from public.vehicles where license_plate = plate), ctl, 'gasolina', d, 'Obras Públicas',
        amt, 'Test Requester', '1234567', 45210, 'Test Authorizer', true,
        amt, 10, 'Test Employee', '7654321', true, 'Test Supplier', true)
$f$;

-- Dept A: Feb 10 = 20 + 30, Feb 11 = 10, Feb 1 = 5 (first day), Feb 28 = 7 (last day), Jan 31 and Mar 1 = 100 each (outside)
-- Dept B: Feb 10 = 40
select pg_temp.fuel('DST001', 'DS-UT-DB-F01', '2026-02-10', 20), pg_temp.fuel('DST001', 'DS-UT-DB-F02', '2026-02-10', 30),
       pg_temp.fuel('DST002', 'DS-UT-DB-F03', '2026-02-11', 10), pg_temp.fuel('DST001', 'DS-UT-DB-F04', '2026-02-01', 5),
       pg_temp.fuel('DST001', 'DS-UT-DB-F05', '2026-02-28', 7),  pg_temp.fuel('DST001', 'DS-UT-DB-F06', '2026-01-31', 100),
       pg_temp.fuel('DST001', 'DS-UT-DB-F07', '2026-03-01', 100), pg_temp.fuel('DST003', 'DS-UT-DB-F08', '2026-02-10', 40);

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
-- Fleet and workshop (vehicles with the department name)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select string_agg(v.license_plate || ':' || d.name, ',' order by v.license_plate)
        from public.vehicles v join public.departments d on d.id = v.department_id where v.license_plate like 'DST%'$$),
    'DST001:DS-UT-DB Dept A,DST002:DS-UT-DB Dept A',
    'DS-UT-DB-01 a user with view permission gets their department''s vehicles with the department name');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.vehicles where license_plate = 'DST003'$$),
    '0', 'DS-UT-DB-02 that user gets no vehicles from another department');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000003', $$select count(*)::text from public.vehicles where license_plate like 'DST%'$$),
    '3', 'DS-UT-DB-03 a global viewer gets the vehicles of all departments');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select is_active::text from public.vehicles where license_plate = 'DST002'$$),
    'false', 'DS-UT-DB-04 an inactive vehicle comes back with is_active = false (used by the workshop count)');

-- ---------------------------------------------------------------
-- Keys (the dashboard asks for rows that are open or have an unknown return)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register
        where driver_name = 'DS-UT-DB open A' and key_pickup is not null and (key_handover is null or return_unknown = true)$$),
    '1', 'DS-UT-DB-05 the dashboard query returns an open loan');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register
        where driver_name = 'DS-UT-DB unknown A' and key_pickup is not null and (key_handover is null or return_unknown = true)$$),
    '1', 'DS-UT-DB-06 the dashboard query returns a loan with an unknown return');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register
        where driver_name = 'DS-UT-DB closed A' and key_pickup is not null and (key_handover is null or return_unknown = true)$$),
    '0', 'DS-UT-DB-07 the dashboard query does not return a loan that was returned normally');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register
        where driver_name like 'DS-UT-DB%' and key_pickup is not null and (key_handover is null or return_unknown = true)$$),
    '2', 'DS-UT-DB-08 a user with view permission only gets their department''s open and unknown-return loans');

-- ---------------------------------------------------------------
-- Trips (daily_register between 2026-02-01 and 2026-02-28)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.daily_register
        where driver_name in ('DS-UT-DB A first', 'DS-UT-DB A middle', 'DS-UT-DB A last')
          and departure_date >= '2026-02-01' and departure_date <= '2026-02-28'$$),
    '3', 'DS-UT-DB-09 the trips query returns trips inside the range, including the first and last day');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.daily_register
        where driver_name = 'DS-UT-DB A late' and departure_date >= '2026-02-01' and departure_date <= '2026-02-28'$$),
    '0', 'DS-UT-DB-10 the trips query excludes trips outside the range');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.daily_register
        where driver_name like 'DS-UT-DB%' and departure_date >= '2026-02-01' and departure_date <= '2026-02-28'$$),
    '3', 'DS-UT-DB-11 a user with view permission only gets their department''s trips');

-- ---------------------------------------------------------------
-- Fuel (fuel_cost_by_day, always filtered by the test departments)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    (select total from public.fuel_cost_by_day('2026-02-11', '2026-02-11')
     where department_id = (select id from public.departments where name = 'DS-UT-DB Dept A')),
    10::numeric, 'DS-UT-DB-12 returns the correct total for a day');
insert into tap(line) select is(
    (select total from public.fuel_cost_by_day('2026-02-10', '2026-02-10')
     where department_id = (select id from public.departments where name = 'DS-UT-DB Dept A')),
    50::numeric, 'DS-UT-DB-13 adds several tickets of the same day and department into one row');
insert into tap(line) select is(
    (select sum(total) from public.fuel_cost_by_day('2026-02-01', '2026-02-28')
     where department_id = (select id from public.departments where name = 'DS-UT-DB Dept A')
       and day in ('2026-02-01', '2026-02-28')),
    12::numeric, 'DS-UT-DB-14 includes tickets on the first and last day of the range');
insert into tap(line) select is(
    (select sum(total) from public.fuel_cost_by_day('2026-02-01', '2026-02-28')
     where department_id = (select id from public.departments where name = 'DS-UT-DB Dept A')),
    72::numeric, 'DS-UT-DB-15 excludes tickets outside the range');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', format(
        $$select count(*)::text from public.fuel_cost_by_day('2026-02-01', '2026-02-28') where department_id in (%L, %L)$$,
        (select id from public.departments where name = 'DS-UT-DB Dept A'),
        (select id from public.departments where name = 'DS-UT-DB Dept B'))),
    '4', 'DS-UT-DB-16 a user with view permission only gets their department''s fuel totals');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000003', format(
        $$select count(*)::text from public.fuel_cost_by_day('2026-02-01', '2026-02-28') where department_id in (%L, %L)$$,
        (select id from public.departments where name = 'DS-UT-DB Dept A'),
        (select id from public.departments where name = 'DS-UT-DB Dept B'))),
    '5', 'DS-UT-DB-17 a global viewer gets the fuel totals of all departments');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000002', format(
        $$select count(*)::text from public.fuel_cost_by_day('2026-02-01', '2026-02-28') where department_id in (%L, %L)$$,
        (select id from public.departments where name = 'DS-UT-DB Dept A'),
        (select id from public.departments where name = 'DS-UT-DB Dept B'))),
    '0', 'DS-UT-DB-18 a user without permission gets no fuel totals');

-- ---------------------------------------------------------------
-- Incidents
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.incident_reports where reporter_name = 'DS-UT-DB A'$$),
    '1', 'DS-UT-DB-19 a user with view permission sees their department''s incident reports');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.incident_reports where reporter_name = 'DS-UT-DB B'$$),
    '0', 'DS-UT-DB-20 that user sees none from another department');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000003', $$select count(*)::text from public.incident_reports where reporter_name like 'DS-UT-DB%'$$),
    '2', 'DS-UT-DB-21 a global viewer sees the incident reports of all departments');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000002', $$select count(*)::text from public.incident_reports where reporter_name like 'DS-UT-DB%'$$),
    '0', 'DS-UT-DB-22 a user without permission sees no incident reports');
insert into tap(line) select is(
    'insert=' || pg_temp.as_user(null, $$insert into public.incident_reports (reporter_name, plate, description)
        values ('DS-UT-DB anon', 'ANON1', 'Report from the public form')$$)
    || ',read=' || pg_temp.as_user(null, $$select count(*)::text from public.incident_reports where reporter_name like 'DS-UT-DB%'$$),
    'insert=1,read=0', 'DS-UT-DB-23 an anonymous user can submit an incident report but cannot read any');

-- ---------------------------------------------------------------
-- Profile
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000003', $$select is_global_viewer::text from public.profiles where id = 'f4000000-0000-4000-8000-000000000003'$$),
    'true', 'DS-UT-DB-24 a user reads their own role flags');
insert into tap(line) select is(
    pg_temp.as_user('f4000000-0000-4000-8000-000000000001', $$select count(*)::text from public.profiles where id = 'f4000000-0000-4000-8000-000000000002'$$),
    '0', 'DS-UT-DB-25 a normal user cannot read someone else''s profile');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;