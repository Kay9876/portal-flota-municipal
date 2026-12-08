begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(22);

-- Test data: two departments, three vehicles (KRT001, KRT002 in Dept A; KRT003 in Dept B) and four users
insert into public.departments (name) values ('KR-UT-DB Dept A'), ('KR-UT-DB Dept B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'KR-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'KRT001', '1KR00000000000001'),
((select id from public.departments where name = 'KR-UT-DB Dept A'), 'Honda',  'Test', 2024, 'KRT002', '1KR00000000000002'),
((select id from public.departments where name = 'KR-UT-DB Dept B'), 'Ford',   'Test', 2024, 'KRT003', '1KR00000000000003');

-- u1: Dept A view only | u2: Dept A view + update | u3: no permission | u4: global viewer
insert into auth.users (id, email, raw_user_meta_data) values
('f1000000-0000-4000-8000-000000000001', 'kr-ut-db-1@example.test', '{}'),
('f1000000-0000-4000-8000-000000000002', 'kr-ut-db-2@example.test', '{}'),
('f1000000-0000-4000-8000-000000000003', 'kr-ut-db-3@example.test', '{}'),
('f1000000-0000-4000-8000-000000000004', 'kr-ut-db-4@example.test', '{}');

update public.profiles set is_global_viewer = true where id = 'f1000000-0000-4000-8000-000000000004';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f1000000-0000-4000-8000-000000000001', (select id from public.departments where name = 'KR-UT-DB Dept A'), true, false, false, now()),
('f1000000-0000-4000-8000-000000000002', (select id from public.departments where name = 'KR-UT-DB Dept A'), true, false, true, now());

-- Helper 1: builds the INSERT statement of a loan (plate 'NONE' = a vehicle that does not exist)
create function pg_temp.loan_sql(plate text, tag text, pickup text, handover text default null,
                                 unk boolean default false, src text default 'papel') returns text
language sql as $f$
    select format('insert into public.key_register (vehicle_id, kr_date, driver_name, key_pickup, key_handover, return_unknown, source)
                   values (%L, %L, %L, %L, %L, %L, %L)',
        coalesce((select id from public.vehicles where license_plate = plate), 999999999),
        (pickup::timestamptz at time zone 'America/Puerto_Rico')::date,
        'KR-UT-DB ' || tag, pickup, handover, unk, src)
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
-- Structure
-- ---------------------------------------------------------------
insert into tap(line) select has_table('public', 'key_register',
    'KR-UT-DB-01 key_register table exists');
insert into tap(line) select col_not_null('public', 'key_register', 'key_pickup',
    'KR-UT-DB-02 key_pickup is required');

-- ---------------------------------------------------------------
-- Data rules (KRT001 stays out after test 03, KRT002 gets the rest)
-- ---------------------------------------------------------------
insert into tap(line) select lives_ok(pg_temp.loan_sql('KRT001', 'A open', '2026-01-10 08:00-04'),
    'KR-UT-DB-03 accepts an open loan without a return date');
insert into tap(line) select lives_ok(pg_temp.loan_sql('KRT002', 'A valid', '2026-01-10 08:00-04', '2026-01-10 12:00-04'),
    'KR-UT-DB-04 accepts a valid completed loan');
insert into tap(line) select throws_ok(pg_temp.loan_sql('KRT002', 'A early', '2026-01-13 10:00-04', '2026-01-13 09:00-04'),
    '23514', null, 'KR-UT-DB-05 rejects a return before the pickup');
insert into tap(line) select lives_ok(pg_temp.loan_sql('KRT002', 'A unknown', '2026-01-11 08:00-04', '2026-01-11 08:00-04', true),
    'KR-UT-DB-06 accepts a return equal to the pickup (unknown return)');
insert into tap(line) select throws_ok(pg_temp.loan_sql('KRT002', 'A source', '2026-01-14 08:00-04', '2026-01-14 09:00-04', false, 'digital'),
    '23514', null, 'KR-UT-DB-07 rejects an invalid source');
insert into tap(line) select throws_ok(pg_temp.loan_sql('NONE', 'A vehicle', '2026-01-15 08:00-04', '2026-01-15 09:00-04'),
    '23503', null, 'KR-UT-DB-08 rejects a nonexistent vehicle');
-- same pickup as test 06; both ranges are empty, so only the unique rule can fail
insert into tap(line) select throws_ok(pg_temp.loan_sql('KRT002', 'A same pickup', '2026-01-11 08:00-04', '2026-01-11 08:00-04', true),
    '23505', null, 'KR-UT-DB-09 rejects a duplicate pickup time for the same vehicle');
-- overlaps the 08:00-12:00 loan of test 04
insert into tap(line) select throws_ok(pg_temp.loan_sql('KRT002', 'A overlap', '2026-01-10 10:00-04', '2026-01-10 14:00-04'),
    '23P01', null, 'KR-UT-DB-10 rejects overlapping loans for the same vehicle');
-- KRT001 is still out from test 03
insert into tap(line) select throws_ok(pg_temp.loan_sql('KRT001', 'A second open', '2026-01-11 08:00-04'),
    '23P01', null, 'KR-UT-DB-11 rejects a second open loan for a vehicle that is already out');
insert into tap(line) select lives_ok(pg_temp.loan_sql('KRT002', 'A back to back', '2026-01-10 12:00-04', '2026-01-10 14:00-04'),
    'KR-UT-DB-12 accepts back-to-back loans');
insert into tap(line) select lives_ok(pg_temp.loan_sql('KRT002', 'A next loan', '2026-01-11 09:00-04', '2026-01-11 11:00-04'),
    'KR-UT-DB-13 a loan with an unknown return does not block the next loan');

-- ---------------------------------------------------------------
-- Row level security (Dept A rows were created above; add one Dept B row)
-- ---------------------------------------------------------------
insert into public.key_register (vehicle_id, kr_date, driver_name, key_pickup, key_handover)
values ((select id from public.vehicles where license_plate = 'KRT003'), '2026-04-01',
        'KR-UT-DB B closed', '2026-04-01 08:00-04', '2026-04-01 10:00-04');

insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register where driver_name like 'KR-UT-DB A%'$$),
    (select count(*)::text from public.key_register where driver_name like 'KR-UT-DB A%'),
    'KR-UT-DB-14 a user with view permission sees their department''s loans');
insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000001', $$select count(*)::text from public.key_register where driver_name like 'KR-UT-DB B%'$$),
    '0', 'KR-UT-DB-15 that user sees none of another department''s loans');
insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000003', $$select count(*)::text from public.key_register where driver_name like 'KR-UT-DB%'$$),
    '0', 'KR-UT-DB-16 a user without permission sees no loans');
insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000004', $$select count(*)::text from public.key_register where driver_name like 'KR-UT-DB%'$$),
    (select count(*)::text from public.key_register where driver_name like 'KR-UT-DB%'),
    'KR-UT-DB-17 a global viewer sees all loans');
insert into tap(line) select is(
    pg_temp.as_user(null, $$select count(*)::text from public.key_register where driver_name like 'KR-UT-DB%'$$),
    '0', 'KR-UT-DB-18 an anonymous user sees no loans');

insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000002', pg_temp.loan_sql('KRT002', 'A updater', '2026-04-05 08:00-04', '2026-04-05 09:00-04')),
    '1', 'KR-UT-DB-19 a user with update permission can insert a loan for their department''s vehicle');
insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000002', pg_temp.loan_sql('KRT003', 'B updater', '2026-04-06 08:00-04', '2026-04-06 09:00-04')),
    '42501', 'KR-UT-DB-20 the same user cannot insert for another department''s vehicle');
insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000001', pg_temp.loan_sql('KRT002', 'A viewer', '2026-04-07 08:00-04', '2026-04-07 09:00-04')),
    '42501', 'KR-UT-DB-21 a user with only view permission cannot insert');
insert into tap(line) select is(
    pg_temp.as_user('f1000000-0000-4000-8000-000000000003', pg_temp.loan_sql('KRT002', 'A nobody', '2026-04-08 08:00-04', '2026-04-08 09:00-04')),
    '42501', 'KR-UT-DB-22 a user without permission cannot insert');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;