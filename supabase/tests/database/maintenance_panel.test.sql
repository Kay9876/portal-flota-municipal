begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(19);

-- Test data: two departments, four vehicles (MPT001, MPT002 in Dept A; MPT003, MPT004 in Dept B) and four users:
-- u1: Dept A view only | u2: Dept A view + update | u3: mechanic WITHOUT any department permission | u4: no permission
insert into public.departments (name) values ('MT-UT-DB Dept A'), ('MT-UT-DB Dept B');

insert into public.vehicles (department_id, manufacturer, model, year, license_plate, vin) values
((select id from public.departments where name = 'MT-UT-DB Dept A'), 'Toyota', 'Test', 2024, 'MPT001', '1MP00000000000001'),
((select id from public.departments where name = 'MT-UT-DB Dept A'), 'Honda',  'Test', 2024, 'MPT002', '1MP00000000000002'),
((select id from public.departments where name = 'MT-UT-DB Dept B'), 'Ford',   'Test', 2024, 'MPT003', '1MP00000000000003'),
((select id from public.departments where name = 'MT-UT-DB Dept B'), 'Nissan', 'Test', 2024, 'MPT004', '1MP00000000000004');

insert into auth.users (id, email, raw_user_meta_data) values
('f9000000-0000-4000-8000-000000000001', 'mt-ut-db-1@example.test', '{}'),
('f9000000-0000-4000-8000-000000000002', 'mt-ut-db-2@example.test', '{}'),
('f9000000-0000-4000-8000-000000000003', 'mt-ut-db-3@example.test', '{}'),
('f9000000-0000-4000-8000-000000000004', 'mt-ut-db-4@example.test', '{}');

update public.profiles set is_mechanic = true where id = 'f9000000-0000-4000-8000-000000000003';

insert into public.user_permissions (user_id, department_id, can_view_vehicle, can_create_vehicle, can_update_vehicle, granted_at) values
('f9000000-0000-4000-8000-000000000001', (select id from public.departments where name = 'MT-UT-DB Dept A'), true, false, false, now()),
('f9000000-0000-4000-8000-000000000002', (select id from public.departments where name = 'MT-UT-DB Dept A'), true, false, true, now());

-- Requests: A new (open) | B new (open) | A done 10 days ago | B done 100 days ago
insert into public.maintenance (vehicle_id, category, description, vehicle_usable, status, start_date, end_date)
select v.id, x.cat, x.descr, true, x.status, x.s, x.e
from (values
    ('MPT001', 'frenos', 'MT-UT-DB A new',         'nueva',      null::date,                    null::date),
    ('MPT003', 'motor',  'MT-UT-DB B new',         'nueva',      null,                          null),
    ('MPT002', 'gomas',  'MT-UT-DB A done recent', 'completada', (current_date - 12),           (current_date - 10)),
    ('MPT004', 'ac',     'MT-UT-DB B done old',    'completada', (current_date - 102),          (current_date - 100))
) x(plate, cat, descr, status, s, e)
join public.vehicles v on v.license_plate = x.plate;

-- One document on the Dept A request and one on the Dept B request
insert into public.maintenance_documents (maintenance_id, file_path, doc_type)
select m.id, x.path, x.doc_type
from (values ('MT-UT-DB A new', 'mt-ut-db-a.pdf', 'factura'), ('MT-UT-DB B new', 'mt-ut-db-b.pdf', 'cotizacion')) x(descr, path, doc_type)
join public.maintenance m on m.description = x.descr;

-- Helper: runs a statement as a user and returns the value of a SELECT, the number of rows affected
-- by INSERT/UPDATE/DELETE, or the SQLSTATE if it fails.
create function pg_temp.as_user(uid text, stmt text) returns text language plpgsql as $f$
declare r text; n integer;
begin
    perform set_config('request.jwt.claim.sub', coalesce(uid, ''), true);
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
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
-- Reading (the queries of the panel)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$select count(*)::text from public.maintenance
        where description like 'MT-UT-DB%' and status in ('nueva', 'agendada', 'en_taller', 'esperando_piezas')$$),
    '2', 'MT-UT-DB-01 a mechanic sees the open requests of every department without a department permission');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$select count(*)::text from public.maintenance
        where description like 'MT-UT-DB%'
          and (status in ('nueva', 'agendada', 'en_taller', 'esperando_piezas') or end_date >= current_date - 60)$$),
    '3', 'MT-UT-DB-02 the panel filter returns open requests and requests finished in the last 60 days, and leaves out older ones');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$select count(*)::text from public.maintenance_documents where file_path like 'mt-ut-db-%'$$),
    '2', 'MT-UT-DB-03 a mechanic sees the documents of any request');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000001', $$select count(*)::text from public.maintenance_documents where file_path like 'mt-ut-db-%'$$),
    '1', 'MT-UT-DB-04 a user with view permission only sees the documents of their department''s requests');

-- ---------------------------------------------------------------
-- Workflow updates (the request "A new" goes agendada -> en_taller -> completada; "B new" is used for the failures and the cancel)
-- ---------------------------------------------------------------
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance
        set status = 'agendada', scheduled_at = now() + interval '1 day', assigned_to = 'f9000000-0000-4000-8000-000000000003'
        where description = 'MT-UT-DB A new' and status = 'nueva'$$),
    '1', 'MT-UT-DB-05 a mechanic can schedule a request, assigning themselves');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance
        set assigned_to = '00000000-0000-4000-8000-000000000999' where description = 'MT-UT-DB B new'$$),
    '23503', 'MT-UT-DB-06 the assigned user must exist');

select pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance
    set status = 'en_taller' where description = 'MT-UT-DB A new' and status = 'agendada'$$);
insert into tap(line) select is(
    (select status || ',' || start_date::text from public.maintenance where description = 'MT-UT-DB A new'),
    'en_taller,' || current_date::text, 'MT-UT-DB-07 a mechanic can receive a request (en_taller) and the start date is set');

select pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance
    set status = 'completada', work_done = 'Changed brake pads', cost = 120, mileage = 45000
    where description = 'MT-UT-DB A new' and status = 'en_taller'$$);
insert into tap(line) select is(
    (select status || ',' || work_done || ',' || cost::int || ',' || mileage || ',' || end_date::text from public.maintenance where description = 'MT-UT-DB A new'),
    'completada,Changed brake pads,120,45000,' || current_date::text,
    'MT-UT-DB-08 a mechanic can complete a request with the work done, cost and mileage, and the end date is set');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance set cost = null where description = 'MT-UT-DB B new'$$),
    '23502', 'MT-UT-DB-09 the cost cannot be empty');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance set status = 'cancelada' where description = 'MT-UT-DB B new'$$),
    '1', 'MT-UT-DB-10 a mechanic can cancel a request');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003', $$update public.maintenance set status = 'agendada'
        where description = 'MT-UT-DB A new' and status = 'nueva'$$),
    '0', 'MT-UT-DB-11 an update that expects an old status changes nothing (the request was already changed by someone else)');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000002', $$update public.maintenance set work_done = 'Edited' where description = 'MT-UT-DB A done recent'$$),
    '0', 'MT-UT-DB-12 a user with only update permission on vehicles cannot change a request');

-- ---------------------------------------------------------------
-- History and documents
-- ---------------------------------------------------------------
insert into tap(line) select is(
    (select string_agg(e.status, ',' order by e.id) from public.maintenance_events e join public.maintenance m on m.id = e.maintenance_id
     where m.description = 'MT-UT-DB A new'),
    'nueva,agendada,en_taller,completada', 'MT-UT-DB-13 each step of the request is logged as an event, in order');
insert into tap(line) select is(
    (select e.changed_by::text from public.maintenance_events e join public.maintenance m on m.id = e.maintenance_id
     where m.description = 'MT-UT-DB A new' and e.status = 'completada'),
    'f9000000-0000-4000-8000-000000000003', 'MT-UT-DB-14 the completion event records the mechanic as its author');
insert into tap(line) select throws_ok(
    format($$insert into public.maintenance_documents (maintenance_id, file_path, doc_type) values (%L, 'mt-ut-db-x.pdf', 'recibo')$$,
        (select id from public.maintenance where description = 'MT-UT-DB A new')),
    '23514', null, 'MT-UT-DB-15 rejects an invalid document type');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000002', format(
        $$insert into public.maintenance_documents (maintenance_id, file_path, doc_type) values (%L, 'mt-ut-db-y.pdf', 'factura')$$,
        (select id from public.maintenance where description = 'MT-UT-DB A new'))),
    '42501', 'MT-UT-DB-16 a user who is not a mechanic cannot add a document, even with update permission');

-- ---------------------------------------------------------------
-- Storage and live updates
-- ---------------------------------------------------------------
select pg_temp.as_user('f9000000-0000-4000-8000-000000000003',
    $$insert into storage.objects (bucket_id, name) values ('maintenance', 'documentos/mt_ut_db_test.pdf')$$);
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000003',
        $$select count(*)::text from storage.objects where bucket_id = 'maintenance' and name = 'documentos/mt_ut_db_test.pdf'$$),
    '1', 'MT-UT-DB-17 a mechanic can upload a file to the maintenance bucket and read it back');
insert into tap(line) select is(
    pg_temp.as_user('f9000000-0000-4000-8000-000000000004',
        $$insert into storage.objects (bucket_id, name) values ('maintenance', 'documentos/mt_ut_db_nobody.pdf')$$),
    '42501', 'MT-UT-DB-18 a user without permissions cannot upload to the maintenance bucket');
insert into tap(line) select ok(
    exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'maintenance'),
    'MT-UT-DB-19 the maintenance table is published for live updates');

insert into tap(line) select * from finish();
select line from tap order by n;
rollback;