
import { createClient } from 'npm:@supabase/supabase-js@2'

import {
    getMaintenanceEvents,
    getIncidentEvents,
    getVehicleEvents,
    getFuelEvents,
} from '../_shared/notification-events.ts'

import {
    sendEventNotifications,
} from '../_shared/notification-manager.ts'

Deno.serve(async (req) => {
    if (req.method !== 'POST') {
        return Response.json(
            { error: 'Método no permitido' },
            { status: 405 }
        )
    }

    const secret = Deno.env.get('NOTIFICATION_SECRET')

    if (!secret || req.headers.get('x-notification-secret') !== secret) {
        return Response.json(
            { error: 'No autorizado' },
            { status: 401 }
        )
    }

    const admin = createClient(
        Deno.env.get('SUPABASE_URL')!,
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    )

    let claimedId: number | null = null

    try {
        const { event_id } = await req.json()

        if (!Number.isSafeInteger(event_id) || event_id <= 0) {
            return Response.json(
                { error: 'Evento inválido' },
                { status: 400 }
            )
        }

        const { data: event, error } = await admin
            .from('notification_outbox')
            .update({ status: 'processing' })
            .eq('id', event_id)
            .eq('status', 'pending')
            .select()
            .maybeSingle()

        if (error) throw error

        if (!event) {
            return Response.json({ success: true, skipped: true })
        }

        claimedId = event.id

        const record = event.record
        const previous = event.old_record

        switch (event.source_table) {
            case 'maintenance':
                await sendEventNotifications(
                    admin,
                    getMaintenanceEvents(previous, record),
                    {
                        departmentId: record.department_id,
                        requesterId: record.created_by,
                        mechanicId: record.assigned_to,
                    },
                    {
                        plate: record.license_plate,
                        folio: record.folio,
                        status: record.status,
                        scheduledAt: record.scheduled_at,
                        priority: record.priority,
                        category: record.category,
                        description: record.description,
                    }
                )
                break

            case 'incident_reports':
                await sendEventNotifications(
                    admin,
                    getIncidentEvents(previous, record),
                    {
                        departmentId: record.department_id,
                        requesterId: record.created_by,
                    },
                    {
                        plate: record.plate,
                        status: record.status,
                        description: record.description,
                    }
                )
                break

            case 'vehicles':
                await sendEventNotifications(
                    admin,
                    getVehicleEvents(previous, record),
                    {
                        departmentId: record.department_id,
                    },
                    {
                        plate: record.license_plate,
                        status: record.status,
                    }
                )
                break

            case 'fuel_register':
                await sendEventNotifications(
                    admin,
                    getFuelEvents(),
                    {
                        departmentId: record.department_id,
                    },
                    {
                        plate: record.license_plate,
                        description: record.description,
                    }
                )
                break

            default:
                throw new Error('Tabla de origen inválida.')
        }

        const { error: updateError } = await admin
            .from('notification_outbox')
            .update({
                status: 'sent',
                processed_at: new Date().toISOString(),
                last_error: null,
            })
            .eq('id', claimedId)

        if (updateError) throw updateError

        return Response.json({ success: true })

    } catch (error) {
        console.error('Error procesando notificación:', error)

        if (claimedId !== null) {
            const { error: updateError } = await admin
                .from('notification_outbox')
                .update({
                    status: 'failed',
                    last_error: 'Error procesando notificación.',
                })
                .eq('id', claimedId)

            if (updateError) {
                console.error('Error actualizando notificación:', updateError)
            }
        }

        return Response.json(
            { error: 'Error procesando notificación' },
            { status: 500 }
        )
    }
})
