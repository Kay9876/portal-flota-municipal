import {
    getMaintenanceEvents,
    getIncidentEvents,
    getVehicleEvents,
} from './notification-events.ts'

function expectEvents(actual: string[], expected: string[]) {
    if (JSON.stringify(actual) !== JSON.stringify(expected)) {
        throw new Error(
            `Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`
        )
    }
}

const maintenance = {
    id: 1,
    folio: 'TEST-001',
    status: 'nueva',
    scheduled_at: null as string | null,
    assigned_to: null,
    created_by: null,
    department_id: 3,
}

Deno.test('N04 - Mantenimiento agendado', () => {
    expectEvents(
        getMaintenanceEvents(maintenance, {
            ...maintenance,
            status: 'agendada',
            scheduled_at: '2026-12-05T14:00:00Z',
        }),
        ['maintenanceScheduled']
    )
})

Deno.test('N05 - Mantenimiento reagendado', () => {
    const scheduled = {
        ...maintenance,
        status: 'agendada',
        scheduled_at: '2026-12-05T14:00:00Z',
    }

    expectEvents(
        getMaintenanceEvents(scheduled, {
            ...scheduled,
            scheduled_at: '2026-12-06T14:00:00Z',
        }),
        ['maintenanceRescheduled']
    )
})

const statusChanges = [
    ['N06', 'agendada', 'en_taller', 'maintenanceReceived'],
    ['N07', 'en_taller', 'esperando_piezas', 'maintenanceWaitingParts'],
    ['N08', 'en_taller', 'completada', 'maintenanceCompleted'],
    ['N09', 'agendada', 'cancelada', 'maintenanceCancelled'],
]

for (const [id, previous, current, event] of statusChanges) {
    Deno.test(`${id} - ${event}`, () => {
        expectEvents(
            getMaintenanceEvents(
                { ...maintenance, status: previous },
                { ...maintenance, status: current }
            ),
            [event]
        )
    })
}

Deno.test('N10 - Nuevo incidente', () => {
    expectEvents(
        getIncidentEvents(null, { status: 'nuevo' }),
        ['incidentCreated']
    )
})

Deno.test('N11 - Incidente revisado', () => {
    expectEvents(
        getIncidentEvents(
            { status: 'nuevo' },
            { status: 'revisado' }
        ),
        ['incidentReviewed']
    )
})

Deno.test('N12 - Vehículo fuera de servicio', () => {
    expectEvents(
        getVehicleEvents(
            { status: 'activo' },
            { status: 'fuera_de_servicio' }
        ),
        ['vehicleStatusAlert']
    )
})

Deno.test('N12 - Vehículo decomisado', () => {
    expectEvents(
        getVehicleEvents(
            { status: 'activo' },
            { status: 'decomisado' }
        ),
        ['vehicleStatusAlert']
    )
})

Deno.test('Sin cambios de mantenimiento', () => {
    expectEvents(
        getMaintenanceEvents(maintenance, maintenance),
        []
    )
})

Deno.test('Sin cambios de incidente', () => {
    expectEvents(
        getIncidentEvents(
            { status: 'revisado' },
            { status: 'revisado' }
        ),
        []
    )
})

Deno.test('Mantenimiento regular no genera alerta de vehículo', () => {
    expectEvents(
        getVehicleEvents(
            { status: 'activo' },
            { status: 'en_mantenimiento' }
        ),
        []
    )
})

Deno.test('N01 - Nueva solicitud de mantenimiento', () => {
    expectEvents(
        getMaintenanceEvents(null, {
            ...maintenance,
            priority: 'normal',
        }),
        ['maintenanceCreated']
    )
})

Deno.test('N02 - Solicitud de mantenimiento urgente', () => {
    expectEvents(
        getMaintenanceEvents(null, {
            ...maintenance,
            priority: 'urgente',
        }),
        ['maintenanceUrgent']
    )
})

Deno.test('Cambio de prioridad no genera nueva solicitud', () => {
    expectEvents(
        getMaintenanceEvents(
            { ...maintenance, priority: 'normal' },
            { ...maintenance, priority: 'urgente' }
        ),
        []
    )
})
