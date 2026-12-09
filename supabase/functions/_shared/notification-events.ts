type NotificationEvent =
    | 'maintenanceCreated'
    | 'maintenanceUrgent'
    | 'maintenanceScheduled'
    | 'maintenanceRescheduled'
    | 'maintenanceReceived'
    | 'maintenanceWaitingParts'
    | 'maintenanceCompleted'
    | 'maintenanceCancelled'
    | 'incidentCreated'
    | 'incidentReviewed'
    | 'vehicleStatusAlert'
    | 'fuelConsumptionAlert'

type MaintenanceRecord = {
    status: string
    scheduled_at: string | null
    priority?: string
}

const maintenanceStatusEvents = {
    agendada: 'maintenanceScheduled',
    en_taller: 'maintenanceReceived',
    esperando_piezas: 'maintenanceWaitingParts',
    completada: 'maintenanceCompleted',
    cancelada: 'maintenanceCancelled',
} as const

export function getMaintenanceEvents(
    previous: MaintenanceRecord | null,
    current: MaintenanceRecord
): NotificationEvent[] {
    if (!previous) {
        return [
            current.priority === 'urgente'
                ? 'maintenanceUrgent'
                : 'maintenanceCreated'
        ]
    }

    const events: NotificationEvent[] = []

    if (previous.status !== current.status) {
        const event = maintenanceStatusEvents[
            current.status as keyof typeof maintenanceStatusEvents
        ]

        if (event) events.push(event)
    }

    if (
        previous.scheduled_at !== current.scheduled_at &&
        current.scheduled_at &&
        current.status === 'agendada' &&
        previous.status === 'agendada'
    ) {
        events.push(
            previous.scheduled_at
                ? 'maintenanceRescheduled'
                : 'maintenanceScheduled'
        )
    }

    return events
}

export function getIncidentEvents(
    previous: { status: string } | null,
    current: { status: string }
): NotificationEvent[] {
    if (!previous) return ['incidentCreated']

    if (
        previous.status !== current.status &&
        current.status === 'revisado'
    ) {
        return ['incidentReviewed']
    }

    return []
}

export function getVehicleEvents(
    previous: { status: string },
    current: { status: string }
): NotificationEvent[] {
    if (
        previous.status !== current.status &&
        ['fuera_de_servicio', 'decomisado'].includes(current.status)
    ) {
        return ['vehicleStatusAlert']
    }

    return []
}

export function getFuelEvents(): NotificationEvent[] {
    return ['fuelConsumptionAlert']
}
