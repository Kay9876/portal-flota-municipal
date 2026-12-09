import { createClient } from 'npm:@supabase/supabase-js@2'
import { sendNotification } from './notifications.ts'
import { getNotificationMessage } from './notification-messages.ts'

type Admin = ReturnType<typeof createClient<any>>
type NotificationEvent = Parameters<typeof getNotificationMessage>[0]
type MessageDetails = Parameters<typeof getNotificationMessage>[1]
type NotificationContext = Parameters<typeof sendNotification>[2]

export async function sendEventNotifications(
    admin: Admin,
    events: NotificationEvent[],
    context: NotificationContext,
    details: MessageDetails
) {
    for (const event of events) {
        const { subject, text } = getNotificationMessage(event, details)

        await sendNotification(
            admin,
            event,
            context,
            subject,
            text
        )
    }
}