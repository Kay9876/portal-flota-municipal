begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(20);

-- Test data: two departments, two vehicles (IRT001 in Dept A, IRT002 in Dept B) and four users
insert into public.departments (name) values ('IR-UT-DB Dept A'), ('IR-UT-DB Dept B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'IR-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'IRT001', '1IR00000000000001'),
((select id from public.departments where name = 'IR-UT-DB Dept B'), 'Ford',   'Test', 2024, 'IRT002', '1IR00000000000002');

-- u1: Dept A view only | u2: no permission | u3: global viewer | u4: admin
insert into auth.users (id, email, raw_user_meta_data) values
('f5000000-0000-4000-8000-000000000001', 'ir-ut-db-1@example.test', '{}'),
('f5000000-0000-4000-8000-000000000002', 'ir-ut-db-2@example.test', '{}'),
('f5000000-0000-4000-8000-000000000003', 'ir-ut-db-3@example.test', '{}'),
('f5000000-0000-4000-8000-000000000004', 'ir-ut-db-4@example.test', '{}');

update public.profiles set is_global_viewer = true where id = 'f5000000-0000-4000-8000-000000000003';
update public.profiles set is_admin = true where id = 'f5000000-0000-4000-8000-000000000004';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f5000000-0000-4000-8000-000000000001', (select id from public.departments where name = 'IR-UT-DB Dept A'), true, false, false, now());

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
-- Data rules (a live trigger normalizes the plate, links the vehicle and forces status and created_by)
-- ---------------------------------------------------------------
insert into tap(line) select lives_ok(
    $$insert into public.incident_reports (reporter_name, plate, description) values ('IR-UT-DB valid', 'IRT001', 'Valid description')$$,
    'IR-UT-DB-01 accepts a valid report');
insert into tap(line) select is(
    (select status from public.incident_reports where reporter_name = 'IR-UT-DB valid'),
    'nuevo', 'IR-UT-DB-02 a new report has the status nuevo');
insert into tap(line) select throws_ok(
    $$insert into public.incident_reports (reporter_name, plate, description) values ('X', 'IRT001', 'Valid description')$$,
    '23514', null, 'IR-UT-DB-03 rejects a reporter name shorter than 2 characters');
insert into tap(line) select throws_ok(
    $$insert into public.incident_reports (reporter_name, plate, description) values ('IR-UT-DB text', 'IRT001', 'abc')$$,
    '23514', null, 'IR-UT-DB-04 rejects a description shorter than 5 characters');

insert into public.incident_reports (reporter_name, plate, description, status)
values ('IR-UT-DB status', 'IRT001', 'Trying to start as revisado', 'revisado');
insert into tap(line) select is(
    (select status from public.incident_reports where reporter_name = 'IR-UT-DB status'),
    'nuevo', 'IR-UT-DB-05 a report cannot be created with status revisado (the status is forced to nuevo)');

insert into public.incident_reports (reporter_name, plate, description)
values ('IR-UT-DB match', 'irt-001', 'Plate written in lowercase with a dash');
insert into tap(line) select is(
    (select (plate = 'IRT001'
        and vehicle_id = (select id from public.vehicles where license_plate = 'IRT001')
        and department_id = (select id from public.departments where name = 'IR-UT-DB Dept A'))::text
     from public.incident_reports where reporter_name = 'IR-UT-DB match'),
    'true', 'IR-UT-DB-06 the plate is normalized and matched to its vehicle, filling vehicle_id and department_id');

insert into public.incident_reports (reporter_name, plate, description)
values ('IR-UT-DB nomatch', 'NOMATCH9', 'Plate that is not in the fleet');
insert into tap(line) select is(
    (select (vehicle_id is null and department_id is null)::text from public.incident_reports where reporter_name = 'IR-UT-DB nomatch'),
    'true', 'IR-UT-DB-07 a plate that matches no vehicle is accepted with vehicle_id and department_id empty');

insert into tap(line) select throws_ok(
    $$insert into public.incident_reports (reporter_name, plate, description, reporter_department_id) values ('IR-UT-DB dept', 'IRT001', 'Valid description', 999999999)$$,
    '23503', null, 'IR-UT-DB-08 rejects a nonexistent reporter department');

-- ---------------------------------------------------------------
-- Public submission (the driver form)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user(null, $$insert into public.incident_reports (reporter_name, plate, description) values ('IR-UT-DB anon', 'IRT001', 'Report from the public form')$$),
    '1', 'IR-UT-DB-09 an anonymous user can submit a report');

select pg_temp.as_user('f5000000-0000-4000-8000-000000000002', $$insert into public.incident_reports (reporter_name, plate, description, created_by)
    values ('IR-UT-DB forged', 'IRT001', 'Report trying to use another user as author', 'f5000000-0000-4000-8000-000000000003')$$);
insert into tap(line) select is(
    (select created_by::text from public.incident_reports where reporter_name = 'IR-UT-DB forged'),
    'f5000000-0000-4000-8000-000000000002',
    'IR-UT-DB-10 a logged-in user can submit a report, and created_by is always the submitting user');

insert into tap(line) select is(
    pg_temp.as_user(null, format($$insert into public.incident_reports (reporter_name, plate, description, reporter_department_id)
        values ('IR-UT-DB form', 'irt001', 'Report with the form payload', %L)$$,
        (select id from public.departments where name = 'IR-UT-DB Dept A'))),
    '1', 'IR-UT-DB-11 the exact payload of the form (with the reporter department) is accepted');

-- Reports for the read and update tests: one by department_id, one by reporter_department_id only, one for Dept B
insert into public.incident_reports (reporter_name, plate, description, vehicle_id, department_id, reporter_department_id)
select 'IR-UT-DB A dept', 'IRT001', 'Report linked by department', v.id, d.id, null
from public.vehicles v join public.departments d on d.id = v.department_id where v.license_plate = 'IRT001';
insert into public.incident_reports (reporter_name, plate, description, reporter_department_id)
values ('IR-UT-DB A reporter', 'IRT002', 'Report linked by reporter department',
        (select id from public.departments where name = 'IR-UT-DB Dept A'));
insert into public.incident_reports (reporter_name, plate, description, vehicle_id, department_id, reporter_department_id)
select 'IR-UT-DB B', 'IRT002', 'Report in another department', v.id, d.id, d.id
from public.vehicles v join public.departments d on d.id = v.department_id where v.license_plate = 'IRT002';

-- ---------------------------------------------------------------
-- Who can read
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user(null, $$select count(*)::text from public.incident_reports where reporter_name like 'IR-UT-DB%'$$),
    '0', 'IR-UT-DB-12 an anonymous user cannot read reports');
insert into tap(line) select is(
    pg_temp.as_user(null, $$update public.incident_reports set status = 'revisado' where reporter_name = 'IR-UT-DB anon'$$),
    '0', 'IR-UT-DB-13 an anonymous user cannot update reports');
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000001', $$select count(*)::text from public.incident_reports where reporter_name = 'IR-UT-DB A dept'$$),
    '1', 'IR-UT-DB-14 a user with view permission sees reports of their department''s vehicles');
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000001', $$select count(*)::text from public.incident_reports where reporter_name = 'IR-UT-DB A reporter'$$),
    '1', 'IR-UT-DB-15 that user also sees reports where their department is the reporter''s department');
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000001', $$select count(*)::text from public.incident_reports where reporter_name = 'IR-UT-DB B'$$),
    '0', 'IR-UT-DB-16 that user sees no reports from another department');
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000003', $$select count(*)::text from public.incident_reports where reporter_name like 'IR-UT-DB%'$$),
    (select count(*)::text from public.incident_reports where reporter_name like 'IR-UT-DB%'),
    'IR-UT-DB-17 a global viewer sees the reports of all departments');
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000002', $$select count(*)::text from public.incident_reports where reporter_name like 'IR-UT-DB%'$$),
    '0', 'IR-UT-DB-18 a user without permission sees no reports');

-- ---------------------------------------------------------------
-- Who can update
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000004', $$update public.incident_reports set status = 'revisado' where reporter_name = 'IR-UT-DB A dept'$$),
    '1', 'IR-UT-DB-19 an admin can mark a report as revisado');
insert into tap(line) select is(
    pg_temp.as_user('f5000000-0000-4000-8000-000000000001', $$update public.incident_reports set status = 'revisado' where reporter_name = 'IR-UT-DB A reporter'$$),
    '0', 'IR-UT-DB-20 a user with only view permission cannot update a report');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;