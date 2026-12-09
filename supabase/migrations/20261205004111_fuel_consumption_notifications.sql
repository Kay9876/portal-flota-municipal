CREATE OR REPLACE FUNCTION public.queue_notification_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    current_record jsonb;
    previous_record jsonb;
    event_id bigint;
    function_url text;
    notification_secret text;
    vehicle_plate text;
    vehicle_department bigint;
    month_start date;
    monthly_total numeric;
    historical_average numeric;
    historical_deviation numeric;
    historical_months integer;
    consumption_limit numeric;
BEGIN
    CASE TG_TABLE_NAME

        WHEN 'maintenance' THEN
            IF TG_OP = 'UPDATE' THEN
                IF NOT (
                    (
                        OLD.status IS DISTINCT FROM NEW.status
                        AND NEW.status IN (
                            'agendada',
                            'en_taller',
                            'esperando_piezas',
                            'completada',
                            'cancelada'
                        )
                    )
                    OR (
                        OLD.status = 'agendada'
                        AND NEW.status = 'agendada'
                        AND OLD.scheduled_at IS DISTINCT FROM NEW.scheduled_at
                        AND NEW.scheduled_at IS NOT NULL
                    )
                ) THEN
                    RETURN NEW;
                END IF;

                previous_record := jsonb_build_object(
                    'status', OLD.status,
                    'scheduled_at', OLD.scheduled_at
                );
            END IF;

            SELECT license_plate, department_id
            INTO vehicle_plate, vehicle_department
            FROM public.vehicles
            WHERE id = NEW.vehicle_id;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'vehicle_id', NEW.vehicle_id,
                'license_plate', vehicle_plate,
                'department_id', vehicle_department,
                'folio', NEW.folio,
                'status', NEW.status,
                'scheduled_at', NEW.scheduled_at,
                'assigned_to', NEW.assigned_to,
                'created_by', NEW.created_by,
                'priority', NEW.priority,
                'category', NEW.category,
                'description', NEW.description
            );

        WHEN 'incident_reports' THEN
            IF TG_OP = 'UPDATE' THEN
                IF OLD.status IS NOT DISTINCT FROM NEW.status
                    OR NEW.status <> 'revisado'
                THEN
                    RETURN NEW;
                END IF;

                previous_record := jsonb_build_object(
                    'status', OLD.status
                );
            END IF;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'plate', NEW.plate,
                'department_id', NEW.department_id,
                'created_by', NEW.created_by,
                'status', NEW.status,
                'description', NEW.description
            );

        WHEN 'vehicles' THEN
            IF TG_OP <> 'UPDATE' THEN
                RETURN NEW;
            END IF;

            IF OLD.status IS NOT DISTINCT FROM NEW.status
                OR NEW.status NOT IN (
                    'fuera_de_servicio',
                    'decomisado'
                )
            THEN
                RETURN NEW;
            END IF;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'license_plate', NEW.license_plate,
                'department_id', NEW.department_id,
                'status', NEW.status
            );

            previous_record := jsonb_build_object(
                'status', OLD.status
            );

        WHEN 'fuel_register' THEN
            IF NEW.vehicle_id IS NULL
                OR NEW.liters IS NULL
                OR NEW.liters <= 0
                OR NEW.dispatch_date IS NULL
            THEN
                RETURN NEW;
            END IF;

            month_start := date_trunc(
                'month', NEW.dispatch_date::timestamp
            )::date;

            IF month_start <> date_trunc(
                'month', now() AT TIME ZONE 'America/Puerto_Rico'
            )::date THEN
                RETURN NEW;
            END IF;

            PERFORM pg_catalog.pg_advisory_xact_lock(
                pg_catalog.hashtextextended(
                    'fuel_notification:' || NEW.vehicle_id::text,
                    0
                )
            );

            SELECT
                avg(monthly_liters),
                stddev_pop(monthly_liters),
                count(*)
            INTO
                historical_average,
                historical_deviation,
                historical_months
            FROM (
                SELECT sum(liters) AS monthly_liters
                FROM public.fuel_register
                WHERE vehicle_id = NEW.vehicle_id
                  AND dispatch_date >= month_start - interval '12 months'
                  AND dispatch_date < month_start
                GROUP BY date_trunc('month', dispatch_date::timestamp)
                HAVING sum(liters) > 0
            ) AS history;

            IF historical_months < 3 THEN
                RETURN NEW;
            END IF;

            consumption_limit :=
                historical_average + 2 * historical_deviation;

            SELECT coalesce(sum(liters), 0)
            INTO monthly_total
            FROM public.fuel_register
            WHERE vehicle_id = NEW.vehicle_id
              AND dispatch_date >= month_start
              AND dispatch_date < month_start + interval '1 month';

            IF monthly_total <= consumption_limit THEN
                RETURN NEW;
            END IF;

            SELECT license_plate, department_id
            INTO vehicle_plate, vehicle_department
            FROM public.vehicles
            WHERE id = NEW.vehicle_id;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'vehicle_id', NEW.vehicle_id,
                'license_plate', vehicle_plate,
                'department_id', vehicle_department,
                'month', month_start,
                'monthly_liters', monthly_total,
                'consumption_limit', consumption_limit,
                'description', format(
                    'Consumo mensual registrado: %s litros. Promedio histórico: %s litros. Límite estimado: %s litros.',
                    round(monthly_total, 2),
                    round(historical_average, 2),
                    round(consumption_limit, 2)
                )
            );

        ELSE
            RETURN NEW;

    END CASE;

    INSERT INTO public.notification_outbox (
        source_table,
        record,
        old_record
    )
    VALUES (
        TG_TABLE_NAME,
        current_record,
        previous_record
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO event_id;

    IF event_id IS NULL THEN
        RETURN NEW;
    END IF;

    BEGIN
        SELECT decrypted_secret
        INTO function_url
        FROM vault.decrypted_secrets
        WHERE name = 'notification_function_url';

        SELECT decrypted_secret
        INTO notification_secret
        FROM vault.decrypted_secrets
        WHERE name = 'notification_secret';

        IF function_url IS NOT NULL
            AND notification_secret IS NOT NULL
        THEN
            PERFORM net.http_post(
                url := function_url,
                headers := jsonb_build_object(
                    'Content-Type', 'application/json',
                    'x-notification-secret', notification_secret
                ),
                body := jsonb_build_object(
                    'event_id', event_id
                ),
                timeout_milliseconds := 30000
            );
        END IF;

    EXCEPTION WHEN OTHERS THEN
        UPDATE public.notification_outbox
        SET status = 'failed',
            last_error = 'No se pudo despachar la notificación.'
        WHERE id = event_id;
    END;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.queue_notification_event()
    FROM PUBLIC, anon, authenticated;

CREATE UNIQUE INDEX notification_fuel_month_unique
ON public.notification_outbox (
    (record->>'vehicle_id'),
    (record->>'month')
)
WHERE source_table = 'fuel_register';

CREATE TRIGGER notification_fuel
AFTER INSERT ON public.fuel_register
FOR EACH ROW
EXECUTE FUNCTION public.queue_notification_event();