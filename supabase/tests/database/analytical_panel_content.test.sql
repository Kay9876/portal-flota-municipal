begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(15);

-- All data lives in Jan-Mar 2020 so real rows cannot change the results (every call uses 2020-01-01 to 2020-03-31).
-- Test data: two departments, three vehicles (APC001, APC002 in Dept A; APC003 in Dept B), a global viewer and a director of Dept A
insert into public.departments (name) values ('AP-UT-DB Content A'), ('AP-UT-DB Content B'), ('AP-UT-DB Content Empty');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Toyota', 'Test', 2024, 'APC001', '1APC0000000000001'),
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Honda',  'Test', 2024, 'APC002', '1APC0000000000002'),
((select id from public.departments where name = 'AP-UT-DB Content B'), 'Ford',   'Test', 2024, 'APC003', '1APC0000000000003');

-- A decommissioned vehicle in Dept A (counted in the department) and three vehicles for the replacement candidates
insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin, status) values
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Kia', 'Test', 2024, 'APC004', '1APC0000000000004', 'decomisado');
insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin, total_mileage) values
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Old',  'Test', 2010, 'APD001', '1APD0000000000001', 200000),
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Mid',  'Test', 2024, 'APD002', '1APD0000000000002', 160000),
((select id from public.departments where name = 'AP-UT-DB Content A'), 'New',  'Test', 2024, 'APD003', '1APD0000000000003', 1000);

insert into auth.users (id, email, raw_user_meta_data) values
('f6000000-0000-4000-8000-000000000001', 'ap-ut-db-g@example.test', '{}'),
('f6000000-0000-4000-8000-000000000002', 'ap-ut-db-d@example.test', '{}');

update public.profiles set is_global_viewer = true where id = 'f6000000-0000-4000-8000-000000000001';
update public.profiles set is_director = true,
    department_id = (select id from public.departments where name = 'AP-UT-DB Content A')
where id = 'f6000000-0000-4000-8000-000000000002';

-- Key loans (kr_date | driver | return | signature):
-- APC001: 2019-12-31 outside | 01-01 Juan 2h | 01-15 ' juan ' 4h | 03-31 JUAN unknown return, no signature | 04-01 outside
-- APC002: 02-10 Ana 1h, no signature | 02-20 Ana still open
-- APC003: 02-10 Luis 2h
insert into public.key_register (vehicle_id, kr_date, driver_name, key_pickup, key_handover, return_unknown, has_signature)
select v.id, x.d::date, x.driver, x.pickup::timestamptz, x.handover::timestamptz, x.unk, x.sig
from (values
    ('APC001', '2019-12-31', 'Outside Before', '2019-12-31 08:00-04', '2019-12-31 09:00-04', false, true),
    ('APC001', '2020-01-01', 'Juan Perez',     '2020-01-01 08:00-04', '2020-01-01 10:00-04', false, true),
    ('APC001', '2020-01-15', ' juan perez ',   '2020-01-15 08:00-04', '2020-01-15 12:00-04', false, true),
    ('APC001', '2020-03-31', 'JUAN PEREZ',     '2020-03-31 08:00-04', '2020-03-31 08:00-04', true,  false),
    ('APC001', '2020-04-01', 'Outside After',  '2020-04-01 08:00-04', '2020-04-01 09:00-04', false, true),
    ('APC002', '2020-02-10', 'Ana Lopez',      '2020-02-10 08:00-04', '2020-02-10 09:00-04', false, false),
    ('APC002', '2020-02-20', 'Ana Lopez',      '2020-02-20 08:00-04', null,                  false, true),
    ('APC003', '2020-02-10', 'Luis Diaz',      '2020-02-10 08:00-04', '2020-02-10 10:00-04', false, true)
) x(plate, d, driver, pickup, handover, unk, sig)
join public.vehicles v on v.license_plate = x.plate;

-- Maintenance (status | cost | dates):
-- APC001: completada 100 (01-05 to 01-10) | completada 50 (02-01 to 02-04)
--         | en_taller 999 | cancelada 888 | completada 777 outside (2019-12)
-- APC002: completada 200 (02-10 to 02-12)
-- APC003: completada 300 (03-01 to 03-31)
insert into public.maintenance (vehicle_id, start_date, end_date, cost, status)
select v.id, x.s::date, x.e::date, x.cost, x.status
from (values
    ('APC001', '2020-01-05', '2020-01-10', 100, 'completada'),
    ('APC001', '2020-02-01', '2020-02-04',  50, 'completada'),
    ('APC001', '2020-01-15', '2020-01-20', 999, 'en_taller'),
    ('APC001', '2020-02-15', '2020-02-16', 888, 'cancelada'),
    ('APC001', '2019-12-01', '2019-12-02', 777, 'completada'),
    ('APC002', '2020-02-10', '2020-02-12', 200, 'completada'),
    ('APC003', '2020-03-01', '2020-03-31', 300, 'completada')
) x(plate, s, e, cost, status)
join public.vehicles v on v.license_plate = x.plate;

-- Helper 1: runs a statement as a user and returns the value of a SELECT, or the SQLSTATE if it fails
create function pg_temp.as_user(uid text, stmt text) returns text language plpgsql as $f$
declare r text;
begin
    perform set_config('request.jwt.claim.sub', coalesce(uid, ''), true);
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    begin
        execute stmt into r;
    exception when others then
        r := sqlstate;
    end;
    execute 'reset role';
    return r;
end
$f$;

-- Helper 2: joins one value per element of a list inside a function result, in order (call = function call, path = key of the list)
create function pg_temp.agg(uid text, call text, path text, expr text) returns text language sql as $f$
    select pg_temp.as_user(uid, format($q$select string_agg(%s, ',' order by ord) from jsonb_array_elements((%s)->%L) with ordinality t(e, ord)$q$, expr, call, path))
$f$;

-- Helper 3: one field of the summary of auditor_maintenance_costs
create function pg_temp.sm(uid text, field text) returns text language sql as $f$
    select pg_temp.as_user(uid, format($q$select public.auditor_maintenance_costs('2020-01-01', '2020-03-31')->'summary'->>%L$q$, field))
$f$;

-- Fuel (amount_dispatched): APC001: 2019-12-31 777 outside | 2020-01-10 100 | 2020-01-20 50 | 2020-02-05 200 | 2020-04-01 999 outside
-- APC002: 2020-03-10 40 | APC003 (Dept B): 2020-02-15 300
insert into public.fuel_register (vehicle_id, control_number, fuel_type, dispatch_date, requesting_department,
    amount_requested, requester_name, requester_license, mileage, authorized_by, authorized_signature,
    amount_dispatched, liters, employee_name, employee_license, employee_signature, supplier_name, supplier_signature)
select v.id, 'AP-UT-DB-F' || x.n, 'gasolina', x.d::date, 'Obras Públicas',
    x.amt, 'Test Requester', '1234567', 45210, 'Test Authorizer', true,
    x.amt, 10.00, 'Test Employee', '7654321', true, 'Test Supplier', true
from (values
    (1, 'APC001', '2019-12-31', 777.00), (2, 'APC001', '2020-01-10', 100.00), (3, 'APC001', '2020-01-20', 50.00),
    (4, 'APC001', '2020-02-05', 200.00), (5, 'APC001', '2020-04-01', 999.00),
    (6, 'APC002', '2020-03-10',  40.00), (7, 'APC003', '2020-02-15', 300.00)
) x(n, plate, d, amt)
join public.vehicles v on v.license_plate = x.plate;


-- ---------------------------------------------------------------
-- Section 1: auditor_departments
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select string_agg((e->>'name') || ':' || (e->>'count'), ',' order by ord)
        from jsonb_array_elements(public.auditor_departments()) with ordinality t(e, ord) where e->>'name' like 'AP-UT-DB Content%'$$),
    'AP-UT-DB Content A:6,AP-UT-DB Content B:1,AP-UT-DB Content Empty:0', 'AP-UT-DB-35 lists each department with its vehicle count');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select e->>'count' from jsonb_array_elements(public.auditor_departments()) e where e->>'name' = 'AP-UT-DB Content Empty'$$),
    '0', 'AP-UT-DB-36 a department without vehicles shows a count of 0');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select ((e->>'count')::int = (select count(*) from public.vehicles v where v.department_id = (e->>'id')::bigint))::text
        from jsonb_array_elements(public.auditor_departments()) e where e->>'name' = 'AP-UT-DB Content A'$$),
    'true', 'AP-UT-DB-37 the vehicle count of a department includes its decommissioned vehicles');

-- ---------------------------------------------------------------
-- Section 2: auditor_fuel_v2 and auditor_fuel_departments
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_fuel_v2('2020-01-01', '2020-03-31', (select id from public.departments where name = 'AP-UT-DB Content A'), null::integer)$$, 'fuel_period', $$((e->>'total')::numeric)::int::text$$),
    '150,200,40', 'AP-UT-DB-38 the monthly fuel totals add up per month');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select sum(((e->>'total')::numeric)::int)::text
        from jsonb_array_elements(public.auditor_fuel_v2('2020-01-01', '2020-03-31', (select id from public.departments where name = 'AP-UT-DB Content A'), null::integer)->'fuel_period') e$$),
    '390', 'AP-UT-DB-39 fuel outside the date range is left out');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select string_agg((e->>'name') || ':' || ((e->>'total')::numeric)::int, ',' order by ord)
        from jsonb_array_elements(public.auditor_fuel_departments('2020-01-01', '2020-03-31')) with ordinality t(e, ord) where e->>'name' like 'AP-UT-DB Content%'$$),
    'AP-UT-DB Content A:390,AP-UT-DB Content B:300', 'AP-UT-DB-40 fuel by department goes from highest to lowest spend');

-- ---------------------------------------------------------------
-- Section 3: auditor_keys
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'loans_by_month', $$e->>'total'$$),
    '2,3,1', 'AP-UT-DB-41 counts the loans of each month (January 2, February 3, March 1)');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select sum((e->>'total')::int)::text
        from jsonb_array_elements(public.auditor_keys('2020-01-01', '2020-03-31')->'loans_by_month') e$$),
    '6', 'AP-UT-DB-42 includes loans on the first and last day of the range and excludes loans outside it');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000002', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'by_department', $$(e->>'name') || ':' || (e->>'total')$$),
    'AP-UT-DB Content A:5,Resto de la Flota:1', 'AP-UT-DB-43 a director gets their own department plus the rest of the fleet grouped');

-- ---------------------------------------------------------------
-- Section 4: auditor_maintenance_costs
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'total_cost'),
    '650.00', 'AP-UT-DB-44 the total cost only counts completed requests inside the range');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31')$$, 'cost_by_month',
        $$(e->>'month') || ':' || (e->>'total_cost')$$),
    '2020-01-01:100.00,2020-02-01:250.00,2020-03-01:300.00', 'AP-UT-DB-45 the cost by month groups the requests by completion date');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31', 2)$$, 'vehicles', $$e->>'plate'$$)
    || '|' || pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'total_cost'),
    'APC003,APC002|650.00', 'AP-UT-DB-46 p_top limits the vehicle ranking but not the summary');

-- ---------------------------------------------------------------
-- Section 5: auditor_decommission_candidates (the director of Dept A only sees Dept A vehicles)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000002', $$select (e->>'f_mileage') || '/' || (e->>'f_age')
        from jsonb_array_elements(public.auditor_decommission_candidates()->'candidates') e where e->>'plate' = 'APD002'$$),
    'true/false', 'AP-UT-DB-47 a vehicle at or above the mileage threshold gets the mileage flag');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000002', $$select string_agg((e->>'plate') || ':' || (e->>'score'), ',' order by ord)
        from jsonb_array_elements(public.auditor_decommission_candidates()->'candidates') with ordinality t(e, ord) where e->>'plate' like 'APD%'$$),
    'APD001:2,APD002:1', 'AP-UT-DB-48 the score adds one point per flag and the list is ordered by score');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000002', $$select count(*)::text
        from jsonb_array_elements(public.auditor_decommission_candidates()->'candidates') e where e->>'plate' = 'APD003'$$),
    '0', 'AP-UT-DB-49 a vehicle with no flags is not listed');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;