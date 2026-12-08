begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(10);

-- Test data: four departments (A, B, C and D) and three users:
-- g = global viewer | da = director of A | dd = director of D
-- Fuel and maintenance rows are dated in 2020 so real rows cannot change the results (calls use 2020-01-01 to 2020-03-31).
insert into public.departments (name) values ('RP-UT-DB A'), ('RP-UT-DB B'), ('RP-UT-DB C'), ('RP-UT-DB D');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin, total_mileage)
select d.id, 'Test', 'Test', x.yr, x.plate, x.vin, x.mi
from (values
    ('RP-UT-DB A', 'RPT001', 2024, '1RP00000000000001', null::numeric),
    ('RP-UT-DB A', 'RPT004', 2024, '1RP00000000000004', null),
    ('RP-UT-DB B', 'RPT002', 2024, '1RP00000000000002', null),
    ('RP-UT-DB C', 'RPT003', 2024, '1RP00000000000003', null),
    ('RP-UT-DB D', 'RPD01',  2010, '1RP000000000D0001', 200000),
    ('RP-UT-DB D', 'RPD02',  2024, '1RP000000000D0002', null),
    ('RP-UT-DB D', 'RPD03',  2024, '1RP000000000D0003', null),
    ('RP-UT-DB D', 'RPD04',  2024, '1RP000000000D0004', 1000),
    ('RP-UT-DB D', 'RPD05',  2012, '1RP000000000D0005', null)
) x(dept, plate, yr, vin, mi)
join public.departments d on d.name = x.dept;

insert into auth.users (id, email, raw_user_meta_data) values
('f7000000-0000-4000-8000-000000000001', 'rp-ut-db-g@example.test', '{}'),
('f7000000-0000-4000-8000-000000000002', 'rp-ut-db-a@example.test', '{}'),
('f7000000-0000-4000-8000-000000000003', 'rp-ut-db-d@example.test', '{}');

update public.profiles set is_global_viewer = true where id = 'f7000000-0000-4000-8000-000000000001';
update public.profiles set is_director = true, department_id = (select id from public.departments where name = 'RP-UT-DB A')
where id = 'f7000000-0000-4000-8000-000000000002';
update public.profiles set is_director = true, department_id = (select id from public.departments where name = 'RP-UT-DB D')
where id = 'f7000000-0000-4000-8000-000000000003';

-- Helper 1: inserts one fuel ticket
create function pg_temp.fuel(plate text, ctl text, d date, amt numeric) returns void language sql as $f$
    insert into public.fuel_register (vehicle_id, control_number, fuel_type, dispatch_date, requesting_department,
        amount_requested, requester_name, requester_license, mileage, authorized_by, authorized_signature,
        amount_dispatched, liters, employee_name, employee_license, employee_signature, supplier_name, supplier_signature)
    values ((select id from public.vehicles where license_plate = plate), ctl, 'gasolina', d, 'Obras Públicas',
        amt, 'Test Requester', '1234567', 45210, 'Test Authorizer', true,
        amt, 10, 'Test Employee', '7654321', true, 'Test Supplier', true)
$f$;

-- Fuel in 2020. A: Jan 1 = 10, Jan 15 = 20, Mar 31 = 5, plus 100 on 2019-12-31 and 2020-04-01 (outside). B: Feb 10 = 40.
select pg_temp.fuel('RPT001', 'RP-UT-DB-F01', '2020-01-01', 10), pg_temp.fuel('RPT001', 'RP-UT-DB-F02', '2020-01-15', 20),
       pg_temp.fuel('RPT001', 'RP-UT-DB-F03', '2020-03-31', 5),  pg_temp.fuel('RPT001', 'RP-UT-DB-F04', '2019-12-31', 100),
       pg_temp.fuel('RPT001', 'RP-UT-DB-F05', '2020-04-01', 100), pg_temp.fuel('RPT002', 'RP-UT-DB-F06', '2020-02-10', 40);
-- Fuel of C in the last 12 months: 120 today and 60 a month ago
select pg_temp.fuel('RPT003', 'RP-UT-DB-F07', current_date, 120), pg_temp.fuel('RPT003', 'RP-UT-DB-F08', (current_date - interval '1 month')::date, 60);

-- Maintenance requests of A created in 2020: nueva, agendada, en_taller, esperando_piezas, completada, cancelada,
-- plus two outside the range (2019-12-31 and 2020-04-01) and one in B (not visible to the director of A)
insert into public.maintenance (vehicle_id, start_date, status, created_at)
select v.id, '2020-01-01', x.status, x.created::timestamptz
from (values
    ('RPT001', 'nueva',            '2020-01-01 12:00-04'),
    ('RPT001', 'agendada',         '2020-02-10 12:00-04'),
    ('RPT001', 'en_taller',        '2020-02-11 12:00-04'),
    ('RPT001', 'esperando_piezas', '2020-02-12 12:00-04'),
    ('RPT001', 'completada',       '2020-03-30 12:00-04'),
    ('RPT001', 'cancelada',        '2020-03-31 12:00-04'),
    ('RPT001', 'nueva',            '2019-12-31 12:00-04'),
    ('RPT001', 'completada',       '2020-04-01 12:00-04'),
    ('RPT002', 'nueva',            '2020-02-01 12:00-04')
) x(plate, status, created)
join public.vehicles v on v.license_plate = x.plate;

-- Decommission data (department D): RPD01 old, high mileage, idle | RPD02 inactive with an incident | RPD03 mileage only from its trips
-- RPD04 nothing to flag | RPD05 old with no trips
update public.vehicles set is_active = false where license_plate = 'RPD02';
insert into public.daily_register (vehicle_id, departure_date, driver_name, departure_mileage, arrival_mileage)
select v.id, x.d, 'RP-UT-DB trip', x.dep, x.arr
from (values
    ('RPD01', current_date - 100,  900,    1000),
    ('RPD02', current_date - 5,    null,   null),
    ('RPD03', current_date - 5,    159900, 160000),
    ('RPD04', current_date - 5,    900,    1000)
) x(plate, d, dep, arr)
join public.vehicles v on v.license_plate = x.plate;
insert into public.incident_reports (reporter_name, plate, description)
values ('RP-UT-DB incident', 'RPD02', 'Incident in the last twelve months');

-- Helper 2: runs a statement as a user and returns the value of a SELECT, or the SQLSTATE if it fails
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

-- Helper 3: joins one value per element of a list inside a function result, in order (call = function call, path = key of the list, NULL = the result is the list)
create function pg_temp.agg(uid text, call text, path text, expr text) returns text language sql as $f$
    select pg_temp.as_user(uid, format($q$select string_agg(%s, ',' order by ord) from jsonb_array_elements((%s)%s) with ordinality t(e, ord)$q$,
        expr, call, case when path is null then '' else '->' || quote_literal(path) end))
$f$;

-- ---------------------------------------------------------------
-- auditor_departments (fleet share)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f7000000-0000-4000-8000-000000000001', $$select string_agg((e->>'name') || ':' || (e->>'count'), ',' order by ord)
        from jsonb_array_elements(public.auditor_departments()) with ordinality t(e, ord) where e->>'name' like 'RP-UT-DB%'$$),
    'RP-UT-DB A:2,RP-UT-DB B:1,RP-UT-DB C:1,RP-UT-DB D:5',
    'RP-UT-DB-01 a global viewer gets each department with its vehicle count, ordered by name');
insert into tap(line) select is(
    pg_temp.agg('f7000000-0000-4000-8000-000000000002', $$public.auditor_departments()$$, null, $$(e->>'name') || ':' || (e->>'count')$$),
    'RP-UT-DB A:2,Resto de la Flota:' || (select count(*) from public.vehicles
        where department_id <> (select id from public.departments where name = 'RP-UT-DB A')),
    'RP-UT-DB-02 a director gets their own department plus Resto de la Flota with all other vehicles');

-- ---------------------------------------------------------------
-- auditor_fuel_departments (fuel pie)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f7000000-0000-4000-8000-000000000001', $$select string_agg((e->>'name') || ':' || ((e->>'total')::numeric)::int, ',' order by ord)
        from jsonb_array_elements(public.auditor_fuel_departments('2020-01-01', '2020-03-31')) with ordinality t(e, ord) where e->>'name' like 'RP-UT-DB%'$$),
    'RP-UT-DB B:40,RP-UT-DB A:35', 'RP-UT-DB-03 the fuel total of each department is correct, from highest to lowest');
insert into tap(line) select is(
    pg_temp.as_user('f7000000-0000-4000-8000-000000000001', $$select sum((e->>'total')::numeric)::int::text
        from jsonb_array_elements(public.auditor_fuel_departments('2020-01-01', '2020-03-31')) e where e->>'name' like 'RP-UT-DB%'$$),
    '75', 'RP-UT-DB-04 includes the first and last day of the range and excludes tickets outside it');

-- ---------------------------------------------------------------
-- auditor_fuel_v2 (monthly bar, line and standard deviation)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f7000000-0000-4000-8000-000000000001',
        format($$public.auditor_fuel_v2('2020-01-01', '2020-03-31', %s, null)$$, (select id from public.departments where name = 'RP-UT-DB A')),
        'fuel_period', $$((e->>'total')::numeric)::int::text$$),
    '30,0,5', 'RP-UT-DB-05 the monthly fuel totals include months with no fuel as zero');
insert into tap(line) select is(
    pg_temp.agg('f7000000-0000-4000-8000-000000000001',
        format($$public.auditor_fuel_v2('2020-01-01', '2020-03-31', %s, null)$$, (select id from public.departments where name = 'RP-UT-DB B')),
        'fuel_period', $$((e->>'total')::numeric)::int::text$$),
    '0,40,0', 'RP-UT-DB-06 a department filter only counts the fuel of that department');
insert into tap(line) select is(
    pg_temp.as_user('f7000000-0000-4000-8000-000000000001', format($$select ((r->>'fuel_mean')::numeric)::int || ',' || ((r->>'fuel_variance')::numeric)::int
        from (select public.auditor_fuel_v2(current_date - 60, current_date, %s, null) r) x$$,
        (select id from public.departments where name = 'RP-UT-DB C'))),
    '15,1275', 'RP-UT-DB-07 the mean and variance use the last 12 months, including months with no fuel (120 and 60 give 15 and 1275)');

-- ---------------------------------------------------------------
-- auditor_maintenance_status (status pie)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f7000000-0000-4000-8000-000000000002', $$public.auditor_maintenance_status('2020-01-01', '2020-03-31')$$, null,
        $$(e->>'label') || ':' || (e->>'count')$$),
    'Abierta:1,En proceso:3,Cerrada:2',
    'RP-UT-DB-08 groups the statuses (nueva as Abierta; agendada, en_taller and esperando_piezas as En proceso; completada and cancelada as Cerrada) by creation date');

-- ---------------------------------------------------------------
-- auditor_decommission_candidates (replacement table, director of D so only D's vehicles count)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.agg('f7000000-0000-4000-8000-000000000003', $$public.auditor_decommission_candidates()$$, 'candidates',
        $$(e->>'plate') || ':' || case when (e->>'f_age')::boolean then 'A' else '-' end || case when (e->>'f_idle')::boolean then 'I' else '-' end
            || case when (e->>'f_mileage')::boolean then 'M' else '-' end || case when (e->>'f_incidents')::boolean then 'N' else '-' end
            || case when (e->>'f_inactive')::boolean then 'X' else '-' end$$),
    'RPD01:AIM--,RPD02:---NX,RPD05:A----,RPD03:--M--',
    'RP-UT-DB-09 flags age (A), idle (I), mileage (M), incidents (N) and inactive (X) correctly for each vehicle');
insert into tap(line) select is(
    pg_temp.agg('f7000000-0000-4000-8000-000000000003', $$public.auditor_decommission_candidates()$$, 'candidates', $$(e->>'plate') || ':' || (e->>'score')$$),
    'RPD01:3,RPD02:2,RPD05:1,RPD03:1',
    'RP-UT-DB-10 the score is the sum of the flags, vehicles with 0 points are not listed, and ties go to the older vehicle');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;