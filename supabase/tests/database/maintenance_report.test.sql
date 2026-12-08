begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(20);

-- Test data: two departments, three vehicles (MRT001, MRT002 in Dept A; MRT003 in Dept B) and three users
insert into public.departments (name) values ('MR-UT-DB Dept A'), ('MR-UT-DB Dept B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'MR-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'MRT001', '1MR00000000000001'),
((select id from public.departments where name = 'MR-UT-DB Dept A'), 'Honda',  'Test', 2024, 'MRT002', '1MR00000000000002'),
((select id from public.departments where name = 'MR-UT-DB Dept B'), 'Ford',   'Test', 2024, 'MRT003', '1MR00000000000003');

-- u1: Dept A view only | u2: Dept A view + update | u3: mechanic
insert into auth.users (id, email, raw_user_meta_data) values
('f8000000-0000-4000-8000-000000000001', 'mr-ut-db-1@example.test', '{}'),
('f8000000-0000-4000-8000-000000000002', 'mr-ut-db-2@example.test', '{}'),
('f8000000-0000-4000-8000-000000000003', 'mr-ut-db-3@example.test', '{}');

update public.profiles set is_mechanic = true where id = 'f8000000-0000-4000-8000-000000000003';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f8000000-0000-4000-8000-000000000001', (select id from public.departments where name = 'MR-UT-DB Dept A'), true, false, false, now()),
('f8000000-0000-4000-8000-000000000002', (select id from public.departments where name = 'MR-UT-DB Dept A'), true, false, true, now());

-- Helper 1: builds the INSERT statement of a request (plate 'NONE' = a vehicle that does not exist)
create function pg_temp.req_sql(plate text, category text, descr text, status text default 'nueva') returns text
language sql as $f$
    select format('insert into public.maintenance (vehicle_id, category, description, vehicle_usable, status) values (%L, %L, %L, true, %L)',
        coalesce((select id from public.vehicles where license_plate = plate), 999999999), category, descr, status)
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
insert into tap(line) select lives_ok(pg_temp.req_sql('MRT001', 'frenos', 'MR-UT-DB A first'),
    'MR-UT-DB-01 accepts a valid request');
insert into tap(line) select is(
    (select status || ',' || priority || ',' || source || ',' || cost from public.maintenance where description = 'MR-UT-DB A first'),
    'nueva,normal,interno,0', 'MR-UT-DB-02 a new request defaults to status nueva, priority normal, source interno and cost 0');
insert into public.maintenance (vehicle_id, category, description, vehicle_usable)
values ((select id from public.vehicles where license_plate = 'MRT002'), 'motor', 'MR-UT-DB A motor', true);
insert into tap(line) select is(
    (select count(distinct folio)::text from public.maintenance where description in ('MR-UT-DB A first', 'MR-UT-DB A motor') and folio is not null),
    '2', 'MR-UT-DB-03 every request gets its own folio automatically');
insert into tap(line) select throws_ok(pg_temp.req_sql('MRT003', 'xyz', 'MR-UT-DB bad category'),
    '23514', null, 'MR-UT-DB-04 rejects an invalid category');
insert into tap(line) select throws_ok(pg_temp.req_sql('MRT003', 'gomas', 'MR-UT-DB bad status', 'otro'),
    '23514', null, 'MR-UT-DB-05 rejects an invalid status');
insert into tap(line) select throws_ok(pg_temp.req_sql('NONE', 'gomas', 'MR-UT-DB no vehicle'),
    '23503', null, 'MR-UT-DB-06 rejects a nonexistent vehicle');

-- ---------------------------------------------------------------
-- One open request per vehicle and category
-- ---------------------------------------------------------------
insert into tap(line) select throws_ok(pg_temp.req_sql('MRT001', 'frenos', 'MR-UT-DB A duplicate'),
    '23505', null, 'MR-UT-DB-07 rejects a second open request for the same vehicle and category');
update public.maintenance set status = 'completada' where description = 'MR-UT-DB A first';
insert into tap(line) select lives_ok(pg_temp.req_sql('MRT001', 'frenos', 'MR-UT-DB A open'),
    'MR-UT-DB-08 accepts a new request once the previous one is completada');

-- ---------------------------------------------------------------
-- Triggers (MRT002 for the dates, MRT003 for the history and the vehicle status)
-- ---------------------------------------------------------------
update public.maintenance set status = 'en_taller' where description = 'MR-UT-DB A motor';
insert into tap(line) select is(
    (select start_date::text from public.maintenance where description = 'MR-UT-DB A motor'),
    current_date::text, 'MR-UT-DB-09 moving a request to en_taller sets the start date when it was empty');
update public.maintenance set status = 'completada' where description = 'MR-UT-DB A motor';
insert into tap(line) select is(
    (select end_date::text from public.maintenance where description = 'MR-UT-DB A motor'),
    current_date::text, 'MR-UT-DB-10 moving a request to completada sets the end date when it was empty');

insert into public.maintenance (vehicle_id, category, description, vehicle_usable)
values ((select id from public.vehicles where license_plate = 'MRT003'), 'gomas', 'MR-UT-DB B workshop', true);
insert into tap(line) select is(
    (select count(*)::text from public.maintenance_events e join public.maintenance m on m.id = e.maintenance_id
     where m.description = 'MR-UT-DB B workshop'),
    '1', 'MR-UT-DB-11 creating a request logs an event');
update public.maintenance set status = 'en_taller' where description = 'MR-UT-DB B workshop';
insert into tap(line) select is(
    (select count(*)::text from public.maintenance_events e join public.maintenance m on m.id = e.maintenance_id
     where m.description = 'MR-UT-DB B workshop'),
    '2', 'MR-UT-DB-12 a status change logs another event');
insert into tap(line) select is(
    (select status from public.vehicles where license_plate = 'MRT003'),
    'en_mantenimiento', 'MR-UT-DB-13 the vehicle is set to en_mantenimiento while a request is en_taller');
update public.maintenance set status = 'completada' where description = 'MR-UT-DB B workshop';
insert into tap(line) select is(
    (select status from public.vehicles where license_plate = 'MRT003'),
    'activo', 'MR-UT-DB-14 the vehicle goes back to activo when no request is left in the workshop');

-- ---------------------------------------------------------------
-- Permissions
-- ---------------------------------------------------------------
insert into tap(line) select is(
    'insert=' || pg_temp.as_user(null, pg_temp.req_sql('MRT002', 'ac', 'MR-UT-DB anon'))
    || ',read=' || pg_temp.as_user(null, $$select count(*)::text from public.maintenance where description like 'MR-UT-DB%'$$),
    'insert=42501,read=0', 'MR-UT-DB-15 an anonymous user can neither insert nor read requests');
insert into tap(line) select is(
    pg_temp.as_user('f8000000-0000-4000-8000-000000000002', pg_temp.req_sql('MRT002', 'ac', 'MR-UT-DB updater')),
    '42501', 'MR-UT-DB-16 a logged-in user, even with update permission, cannot insert a request directly');
insert into tap(line) select is(
    'A=' || pg_temp.as_user('f8000000-0000-4000-8000-000000000001', $$select count(*)::text from public.maintenance where description like 'MR-UT-DB A%'$$)
    || ',B=' || pg_temp.as_user('f8000000-0000-4000-8000-000000000001', $$select count(*)::text from public.maintenance where description like 'MR-UT-DB B%'$$),
    'A=' || (select count(*)::text from public.maintenance where description like 'MR-UT-DB A%') || ',B=0',
    'MR-UT-DB-17 a user with view permission sees their department''s requests and none from another department');
insert into tap(line) select is(
    pg_temp.as_user('f8000000-0000-4000-8000-000000000001', $$update public.maintenance set location = 'Taller' where description = 'MR-UT-DB A open'$$),
    '0', 'MR-UT-DB-18 a user with only view permission cannot update a request');
insert into tap(line) select is(
    pg_temp.as_user('f8000000-0000-4000-8000-000000000003', $$update public.maintenance set location = 'Taller' where description = 'MR-UT-DB A open'$$),
    '1', 'MR-UT-DB-19 a mechanic can update a request');
insert into tap(line) select is(
    'mechanic=' || pg_temp.as_user('f8000000-0000-4000-8000-000000000003', format(
        $$insert into public.maintenance_documents (maintenance_id, file_path) values (%L, 'mr-ut-db-1.pdf')$$,
        (select id from public.maintenance where description = 'MR-UT-DB A open')))
    || ',viewer=' || pg_temp.as_user('f8000000-0000-4000-8000-000000000001', format(
        $$insert into public.maintenance_documents (maintenance_id, file_path) values (%L, 'mr-ut-db-2.pdf')$$,
        (select id from public.maintenance where description = 'MR-UT-DB A open'))),
    'mechanic=1,viewer=42501', 'MR-UT-DB-20 a mechanic can add a document to a request and a view-only user cannot');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;