import { createClient } from 'npm:@supabase/supabase-js@2'

type NotificationContext = {
    departmentId?: number | null
    requesterId?: string | null
    mechanicId?: string | null
}

const recipientRules = {
    globalViewers: () => 'is_global_viewer.eq.true',

    departmentDirector: (context: NotificationContext) =>
        context.departmentId != null
            ? `and(is_director.eq.true,department_id.eq.${context.departmentId})`
            : '',

    mechanics: () => 'is_mechanic.eq.true',

    requester: (context: NotificationContext) =>
        context.requesterId ? `id.eq.${context.requesterId}` : '',

    assignedMechanic: (context: NotificationContext) =>
        context.mechanicId
            ? `and(id.eq.${context.mechanicId},is_mechanic.eq.true)`
            : '',
}

const fleetOversight = [
    recipientRules.globalViewers,
    recipientRules.departmentDirector,
]

const maintenanceIntake = [
    ...fleetOversight,
    recipientRules.mechanics,
]

const notificationRecipients = {
    maintenanceCreated: maintenanceIntake,
    maintenanceUrgent: maintenanceIntake,
    fuelConsumptionAlert: fleetOversight,

    maintenanceScheduled: [
        recipientRules.requester,
        recipientRules.assignedMechanic,
    ],

    maintenanceRescheduled: [
        recipientRules.requester,
        recipientRules.assignedMechanic,
    ],

    maintenanceReceived: [recipientRules.requester],

    maintenanceWaitingParts: [recipientRules.requester],

    maintenanceCompleted: [
        recipientRules.requester,
        recipientRules.departmentDirector,
    ],

    maintenanceCancelled: [
        recipientRules.requester,
        recipientRules.assignedMechanic,
    ],

    incidentCreated: fleetOversight,

    incidentReviewed: [recipientRules.requester],

    vehicleStatusAlert: fleetOversight,
}

export async function getRecipients(
    admin: ReturnType<typeof createClient<any>>,
    event: keyof typeof notificationRecipients,
    context: NotificationContext | number
) {
    const details = typeof context === 'number'
        ? { departmentId: context }
        : context

    const filters = notificationRecipients[event]
        .map(rule => rule(details))
        .filter(Boolean)

    if (!filters.length) return []

    const { data: recipients, error } = await admin
        .from('profiles')
        .select('id')
        .eq('is_active', true)
        .or(filters.join(','))

    if (error) throw error

    const emails: string[] = []

    for (const recipient of recipients ?? []) {
        const { data, error } = await admin.auth.admin.getUserById(recipient.id)

        if (error) throw error

        if (data.user?.email && !emails.includes(data.user.email)) {
            emails.push(data.user.email)
        }
    }

    return emails
}

export async function sendEmail(
    email: string,
    subject: string,
    text: string,
    idempotencyKey?: string
) {
    const resendApiKey = Deno.env.get('RESEND_API_KEY')
    const fromEmail = Deno.env.get('REPORT_FROM_EMAIL')

    if (!resendApiKey || !fromEmail) {
        throw new Error('La configuración de Resend está incompleta.')
    }

    const headers: Record<string, string> = {
        'Authorization': `Bearer ${resendApiKey}`,
        'Content-Type': 'application/json',
    }

    if (idempotencyKey) {
        headers['Idempotency-Key'] = idempotencyKey
    }

    const emailResponse = await fetch(
        'https://api.resend.com/emails',
        {
            method: 'POST',
            headers,
            body: JSON.stringify({
                from: fromEmail,
                to: [email],
                subject,
                text,
            }),
            signal: AbortSignal.timeout(10000),
        }
    )

    if (!emailResponse.ok) {
        throw new Error(`Error enviando correo: ${emailResponse.status}`)
    }
}

export async function sendNotification(
    admin: ReturnType<typeof createClient<any>>,
    event: keyof typeof notificationRecipients,
    context: NotificationContext | number,
    subject: string,
    text: string
) {
    const emails = await getRecipients(admin, event, context)

    const results = await Promise.allSettled(
        emails.map(email => sendEmail(email, subject, text))
    )

    const failed = results.filter(
        result => result.status === 'rejected'
    )

    if (failed.length > 0) {
        console.error(
            'Error enviando notificación:',
            event,
            failed.length
        )

        throw new Error(
            `No se pudieron enviar ${failed.length} de ${emails.length} correos.`
        )
    }
}