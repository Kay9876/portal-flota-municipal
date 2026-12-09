begin;

create extension if not exists pgtap with schema extensions;
create temp table tap (n serial, line text);

insert into tap(line) select plan(5);

DO $$
DECLARE
    test_department bigint;
    test_vehicle bigint;
    normal_request bigint;
    urgent_request bigint;
    test_incident bigint;
    fuel_month date;
BEGIN
    INSERT INTO public.departments (name)
    VALUES ('Notification Test Department')
    RETURNING id INTO test_department;

    INSERT INTO public.vehicles (
        department_id,
        license_plate,
        manufacturer,
        model,
        year
    )
    VALUES (
        test_department,
        'NTF901',
        'Toyota',
        'Corolla',
        2020
    )
    RETURNING id INTO test_vehicle;

    -- N01: Normal maintenance request
    INSERT INTO public.maintenance (
        vehicle_id, category, description, priority
    )
    VALUES (
        test_vehicle, 'motor', 'Test maintenance', 'normal'
    )
    RETURNING id INTO normal_request;

    -- N02: Urgent maintenance request
    INSERT INTO public.maintenance (
        vehicle_id, category, description, priority
    )
    VALUES (
        test_vehicle, 'frenos', 'Test urgent maintenance', 'urgente'
    )
    RETURNING id INTO urgent_request;

    -- N04: Scheduled
    UPDATE public.maintenance
    SET status = 'agendada',
        scheduled_at = now() + interval '1 day'
    WHERE id = normal_request;

    -- N05: Rescheduled
    UPDATE public.maintenance
    SET scheduled_at = now() + interval '2 days'
    WHERE id = normal_request;

    -- N06: Received
    UPDATE public.maintenance
    SET status = 'en_taller'
    WHERE id = normal_request;

    -- N07: Waiting for parts
    UPDATE public.maintenance
    SET status = 'esperando_piezas'
    WHERE id = normal_request;

    -- N08: Completed
    UPDATE public.maintenance
    SET status = 'completada'
    WHERE id = normal_request;

    -- N09: Cancelled
    UPDATE public.maintenance
    SET status = 'cancelada'
    WHERE id = urgent_request;

    -- N10: Incident created
    INSERT INTO public.incident_reports (
        reporter_name, plate, description
    )
    VALUES (
        'Test Reporter', 'NTF901', 'Test incident report'
    )
    RETURNING id INTO test_incident;

    -- N11: Incident reviewed
    UPDATE public.incident_reports
    SET status = 'revisado'
    WHERE id = test_incident;

    -- N12: Vehicle out of service
    UPDATE public.vehicles
    SET status = 'fuera_de_servicio'
    WHERE id = test_vehicle;

    -- Unrelated updates should not generate events
    UPDATE public.vehicles
    SET model = 'Corolla Test'
    WHERE id = test_vehicle;

    UPDATE public.maintenance
    SET description = 'Updated test description'
    WHERE id = normal_request;

    UPDATE public.incident_reports
    SET description = 'Updated test incident description'
    WHERE id = test_incident;

        -- N13: Unusually high fuel consumption
    fuel_month := date_trunc(
        'month', now() AT TIME ZONE 'America/Puerto_Rico'
    )::date;

    INSERT INTO public.fuel_register (
        vehicle_id,
        control_number,
        fuel_type,
        dispatch_date,
        requesting_department,
        amount_requested,
        requester_name,
        requester_license,
        authorized_by,
        authorized_signature,
        amount_dispatched,
        liters,
        employee_name,
        employee_license,
        employee_signature,
        supplier_name,
        supplier_signature
    )
    SELECT
        test_vehicle,
        'NTF901-' || n,
        'Gasolina',
        (fuel_month - make_interval(months => months_ago))::date,
        'Notification Test Department',
        volume,
        'Test Requester',
        '1234567',
        'Test Authorizer',
        true,
        volume,
        volume,
        'Test Employee',
        '1234567',
        true,
        'Test Supplier',
        true
    FROM (
        VALUES
            (1, 3, 90),
            (2, 2, 100),
            (3, 1, 110),
            (4, 0, 100),
            (5, 0, 50),
            (6, 0, 50)
    ) AS fuel(n, months_ago, volume)
    ORDER BY n;
END;
$$;

insert into tap(line) select is(
    (select count(*) from public.notification_outbox
     where source_table = 'maintenance'
     and record->>'license_plate' = 'NTF901'),
    8::bigint,
    'NT-UT-DB-01 Maintenance generates eight notification events'
);

insert into tap(line) select is(
    (select count(*) from public.notification_outbox
     where source_table = 'incident_reports'
     and record->>'plate' = 'NTF901'),
    2::bigint,
    'NT-UT-DB-02 Incident reports generate two notification events'
);

insert into tap(line) select is(
    (select count(*) from public.notification_outbox
     where source_table = 'vehicles'
     and record->>'license_plate' = 'NTF901'),
    1::bigint,
    'NT-UT-DB-03 Vehicle status generates one notification event'
);

insert into tap(line) select is(
    (select count(*) from public.notification_outbox
     where source_table = 'fuel_register'
     and record->>'license_plate' = 'NTF901'),
    1::bigint,
    'NT-UT-DB-04 High fuel consumption generates one monthly notification'
);

insert into tap(line) select is(
    (select count(*) from public.notification_outbox
     where coalesce(record->>'license_plate', record->>'plate') = 'NTF901'
     and status = 'pending'),
    12::bigint,
    'NT-UT-DB-05 All twelve notification events are queued'
);

insert into tap(line) select * from finish();

select line from tap order by n;

rollback;
