begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(24);

-- All data lives in Jan-Mar 2020 so real rows cannot change the results (every call uses 2020-01-01 to 2020-03-31).
-- Test data: two departments, three vehicles (APC001, APC002 in Dept A; APC003 in Dept B), a global viewer and a director of Dept A
insert into public.departments (name) values ('AP-UT-DB Content A'), ('AP-UT-DB Content B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Toyota', 'Test', 2024, 'APC001', '1APC0000000000001'),
((select id from public.departments where name = 'AP-UT-DB Content A'), 'Honda',  'Test', 2024, 'APC002', '1APC0000000000002'),
((select id from public.departments where name = 'AP-UT-DB Content B'), 'Ford',   'Test', 2024, 'APC003', '1APC0000000000003');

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
-- APC001: completada 100 (01-05 to 01-10) | completada 50 (02-01 to 02-04) | completada 25 (starts 01-20, no end date)
--         | en_taller 999 | cancelada 888 | completada 777 outside (2019-12)
-- APC002: completada 200 (02-10 to 02-12)
-- APC003: completada 300 (03-01 to 03-31)
insert into public.maintenance (vehicle_id, start_date, end_date, cost, status)
select v.id, x.s::date, x.e::date, x.cost, x.status
from (values
    ('APC001', '2020-01-05', '2020-01-10', 100, 'completada'),
    ('APC001', '2020-02-01', '2020-02-04',  50, 'completada'),
    ('APC001', '2020-01-20', null,           25, 'completada'),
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

-- ---------------------------------------------------------------
-- auditor_keys
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'loans_by_month', $$e->>'total'$$),
    '2,3,1', 'AP-UT-DB-35 counts the loans of each month (January 2, February 3, March 1)');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000001', $$select sum((e->>'total')::int)::text
        from jsonb_array_elements(public.auditor_keys('2020-01-01', '2020-03-31')->'loans_by_month') e$$),
    '6', 'AP-UT-DB-36 includes loans on the first and last day of the range and excludes loans outside it');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'control_by_month', $$e->>'unknown_return'$$),
    '0,0,1', 'AP-UT-DB-37 counts the loans saved with an unknown return per month');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'control_by_month', $$e->>'no_signature'$$),
    '0,1,1', 'AP-UT-DB-38 counts the loans without a signature per month');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'by_department', $$(e->>'name') || ':' || (e->>'total')$$),
    'AP-UT-DB Content A:5,AP-UT-DB Content B:1', 'AP-UT-DB-39 a global viewer gets the loans per department, from most to fewest');
insert into tap(line) select is(
    pg_temp.as_user('f6000000-0000-4000-8000-000000000002', $$select jsonb_array_length(public.auditor_keys('2020-01-01', '2020-03-31')->'by_department')::text$$),
    '0', 'AP-UT-DB-40 a director gets an empty department breakdown');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000002', $$public.auditor_keys('2020-01-01', '2020-03-31')$$, 'loans_by_month', $$e->>'total'$$),
    '2,2,1', 'AP-UT-DB-41 a director only counts the loans of their own department');

-- ---------------------------------------------------------------
-- auditor_keys_usage
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'vehicles', $$(e->>'plate') || ':' || (e->>'loans')$$),
    'APC001:3,APC002:2,APC003:1', 'AP-UT-DB-42 counts the loans of each vehicle, from most to fewest');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'vehicles', $$(e->>'plate') || ':' || (e->>'total_hours')$$),
    'APC001:6.0,APC002:1.0,APC003:2.0', 'AP-UT-DB-43 adds up the hours of the loans that have a real return');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'vehicles', $$(e->>'plate') || ':' || (e->>'avg_hours')$$),
    'APC001:3.0,APC002:1.0,APC003:2.0', 'AP-UT-DB-44 the average hours leave out unknown returns and open loans');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'vehicles', $$(e->>'plate') || ':' || (e->>'unknown_return') || '/' || (e->>'no_signature')$$),
    'APC001:1/1,APC002:0/1,APC003:0/0', 'AP-UT-DB-45 each vehicle shows its unknown-return and no-signature counts');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'vehicles', $$(e->>'plate') || ':' || (e->>'last_loan')$$),
    'APC001:2020-03-31,APC002:2020-02-20,APC003:2020-02-10', 'AP-UT-DB-46 each vehicle shows the date of its last loan');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'drivers', $$lower(e->>'driver') || ':' || (e->>'loans')$$),
    'juan perez:3,ana lopez:2,luis diaz:1', 'AP-UT-DB-47 groups a driver''s loans regardless of capital letters and extra spaces');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31', 2)$$, 'vehicles', $$e->>'plate'$$)
    || '|' ||
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_keys_usage('2020-01-01', '2020-03-31', 2)$$, 'drivers', $$lower(e->>'driver')$$),
    'APC001,APC002|juan perez,ana lopez', 'AP-UT-DB-48 p_top limits the vehicles and drivers and keeps the ones with the most loans');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000002', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'vehicles', $$e->>'plate'$$)
    || '|' ||
    pg_temp.agg('f6000000-0000-4000-8000-000000000002', $$public.auditor_keys_usage('2020-01-01', '2020-03-31')$$, 'drivers', $$lower(e->>'driver')$$),
    'APC001,APC002|juan perez,ana lopez', 'AP-UT-DB-49 a director only sees the vehicles and drivers of their own department');

-- ---------------------------------------------------------------
-- auditor_maintenance_costs
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'total_cost'),
    '675.00', 'AP-UT-DB-50 the total cost only counts completed requests inside the range');
insert into tap(line) select is(
    pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'requests') || '/' || pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'vehicles'),
    '5/3', 'AP-UT-DB-51 the summary counts the right number of requests and vehicles');
insert into tap(line) select is(
    pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'avg_cost'),
    '135.00', 'AP-UT-DB-52 the average cost is correct');
insert into tap(line) select is(
    pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'avg_days'),
    '10.0', 'AP-UT-DB-53 the average days is correct (a request without an end date is left out)');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31')$$, 'cost_by_month',
        $$(e->>'month') || ':' || (e->>'total_cost') || ':' || (e->>'requests')$$),
    '2020-01-01:125.00:2,2020-02-01:250.00:2,2020-03-01:300.00:1', 'AP-UT-DB-54 the cost by month groups the requests by completion date');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31')$$, 'cost_by_month', $$e->>'total_cost'$$),
    '125.00,250.00,300.00', 'AP-UT-DB-55 a request without an end date is counted in the month of its start date');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31')$$, 'vehicles',
        $$(e->>'plate') || ':' || (e->>'total_cost')$$),
    'APC003:300.00,APC002:200.00,APC001:175.00', 'AP-UT-DB-56 the vehicle ranking goes from highest to lowest cost');
insert into tap(line) select is(
    pg_temp.agg('f6000000-0000-4000-8000-000000000001', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31', 2)$$, 'vehicles', $$e->>'plate'$$)
    || '|' || pg_temp.sm('f6000000-0000-4000-8000-000000000001', 'total_cost'),
    'APC003,APC002|675.00', 'AP-UT-DB-57 p_top limits the vehicle ranking but not the summary');
insert into tap(line) select is(
    pg_temp.sm('f6000000-0000-4000-8000-000000000002', 'total_cost') || '|' ||
    pg_temp.agg('f6000000-0000-4000-8000-000000000002', $$public.auditor_maintenance_costs('2020-01-01', '2020-03-31')$$, 'vehicles', $$e->>'plate'$$),
    '375.00|APC002,APC001', 'AP-UT-DB-58 a director only sees the costs of their own department');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;