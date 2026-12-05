
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

CREATE TABLE public.notification_outbox (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_table text NOT NULL,
    record jsonb NOT NULL,
    old_record jsonb,
    status text NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'processing', 'sent', 'failed')),
    created_at timestamptz NOT NULL DEFAULT now(),
    processed_at timestamptz,
    last_error text
);

ALTER TABLE public.notification_outbox
    ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.notification_outbox
    FROM PUBLIC, anon, authenticated;

GRANT SELECT, UPDATE ON public.notification_outbox
    TO service_role;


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
    RETURNING id INTO event_id;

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


CREATE TRIGGER notification_maintenance
AFTER INSERT OR UPDATE ON public.maintenance
FOR EACH ROW
EXECUTE FUNCTION public.queue_notification_event();


CREATE TRIGGER notification_incident
AFTER INSERT OR UPDATE ON public.incident_reports
FOR EACH ROW
EXECUTE FUNCTION public.queue_notification_event();


CREATE TRIGGER notification_vehicle
AFTER UPDATE ON public.vehicles
FOR EACH ROW
EXECUTE FUNCTION public.queue_notification_event();
