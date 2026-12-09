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
Deno.test('NT-UT-EF-01 - Nueva solicitud de mantenimiento', () => {
    expectEvents(
        getMaintenanceEvents(null, {
            ...maintenance,
            priority: 'normal',
        }),
        ['maintenanceCreated']
    )
})

Deno.test('NT-UT-EF-02 - Solicitud de mantenimiento urgente', () => {
    expectEvents(
        getMaintenanceEvents(null, {
            ...maintenance,
            priority: 'urgente',
        }),
        ['maintenanceUrgent']
    )
})

Deno.test('NT-UT-EF-03 - Cambio de prioridad no genera nueva solicitud', () => {
    expectEvents(
        getMaintenanceEvents(
            { ...maintenance, priority: 'normal' },
            { ...maintenance, priority: 'urgente' }
        ),
        []
    )
})

Deno.test('NT-UT-EF-04 - Mantenimiento agendado', () => {
    expectEvents(
        getMaintenanceEvents(maintenance, {
            ...maintenance,
            status: 'agendada',
            scheduled_at: '2026-12-05T14:00:00Z',
        }),
        ['maintenanceScheduled']
    )
})

Deno.test('NT-UT-EF-05 - Mantenimiento reagendado', () => {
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
    ['NT-UT-EF-06', 'agendada', 'en_taller', 'maintenanceReceived'],
    ['NT-UT-EF-07', 'en_taller', 'esperando_piezas', 'maintenanceWaitingParts'],
    ['NT-UT-EF-08', 'en_taller', 'completada', 'maintenanceCompleted'],
    ['NT-UT-EF-09', 'agendada', 'cancelada', 'maintenanceCancelled'],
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

Deno.test('NT-UT-EF-10 - Nuevo incidente', () => {
    expectEvents(
        getIncidentEvents(null, { status: 'nuevo' }),
        ['incidentCreated']
    )
})

Deno.test('NT-UT-EF-11 - Incidente revisado', () => {
    expectEvents(
        getIncidentEvents(
            { status: 'nuevo' },
            { status: 'revisado' }
        ),
        ['incidentReviewed']
    )
})

Deno.test('NT-UT-EF-12 - Vehículo fuera de servicio', () => {
    expectEvents(
        getVehicleEvents(
            { status: 'activo' },
            { status: 'fuera_de_servicio' }
        ),
        ['vehicleStatusAlert']
    )
})

Deno.test('NT-UT-EF-13 - Vehículo decomisado', () => {
    expectEvents(
        getVehicleEvents(
            { status: 'activo' },
            { status: 'decomisado' }
        ),
        ['vehicleStatusAlert']
    )
})

Deno.test('NT-UT-EF-14 - Sin cambios de mantenimiento', () => {
    expectEvents(
        getMaintenanceEvents(maintenance, maintenance),
        []
    )
})

Deno.test('NT-UT-EF-15 - Sin cambios de incidente', () => {
    expectEvents(
        getIncidentEvents(
            { status: 'revisado' },
            { status: 'revisado' }
        ),
        []
    )
})

Deno.test('NT-UT-EF-16 - Mantenimiento regular no genera alerta de vehículo', () => {
    expectEvents(
        getVehicleEvents(
            { status: 'activo' },
            { status: 'en_mantenimiento' }
        ),
        []
    )
})


