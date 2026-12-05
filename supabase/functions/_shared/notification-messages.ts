const notificationMessages = {
    maintenanceCreated: 'Nueva solicitud de mantenimiento',
    maintenanceUrgent: 'Alerta de mantenimiento urgente',
    maintenanceScheduled: 'Mantenimiento agendado',
    maintenanceRescheduled: 'Mantenimiento reagendado',
    maintenanceReceived: 'Vehículo recibido en el taller',
    maintenanceWaitingParts: 'Mantenimiento en espera de piezas',
    maintenanceCompleted: 'Mantenimiento completado',
    maintenanceCancelled: 'Mantenimiento cancelado',
    incidentCreated: 'Nuevo reporte de incidente',
    incidentReviewed: 'Reporte de incidente revisado',
    vehicleStatusAlert: 'Alerta de estado de vehículo',
    fuelConsumptionAlert: 'Alerta de consumo elevado de combustible',
}

type MessageDetails = {
    plate: string
    folio?: string | null
    status?: string | null
    scheduledAt?: string | null
    description?: string | null
    priority?: string | null
    category?: string | null
}


export function getNotificationMessage(
    event: keyof typeof notificationMessages,
    details: MessageDetails
) {
    const title = notificationMessages[event]

    const lines = [
        title,
        `Vehículo: ${details.plate}`,
    ]

    if (details.folio) {
        lines.push(`Folio: ${details.folio}`)
    }

    if (details.status) {
        lines.push(`Estado: ${details.status.replaceAll('_', ' ')}`)
    }

    if (details.scheduledAt) {
        lines.push(
            `Fecha programada: ${new Date(details.scheduledAt)
                .toLocaleString('es-PR', {
                    timeZone: 'America/Puerto_Rico',
                })}`
        )
    }

    if (details.priority) {
        lines.push(`Prioridad: ${details.priority}`)
    }

    if (details.category) {
        lines.push(`Categoría: ${details.category}`)
    }

    if (details.description) {
        lines.push(`Descripción: ${details.description}`)
    }

    return {
        subject: `${title}: ${details.folio || details.plate}`,
        text: lines.join('\n\n'),
    }


}
