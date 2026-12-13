import { createClient } from 'npm:@supabase/supabase-js@2'

// Public endpoint (login page). Sends the password reset email through Resend, like the other emails of the portal.
// It always answers the same message, so it never reveals whether an email is registered.

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST,OPTIONS',
}

const COOLDOWN_SECONDS = 60
const GENERIC_MESSAGE = 'Si el correo está registrado, recibirás un enlace para crear una contraseña nueva.'

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

const isEmail = (v: string) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v) && v.length <= 254

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)

  let email = ''
  let redirectTo = ''
  try {
    const body = await req.json()
    email = String(body?.email ?? '').trim().toLowerCase()
    redirectTo = String(body?.redirectTo ?? '').trim()
  } catch {
    return json({ error: 'Solicitud no válida' }, 400)
  }
  if (!isEmail(email)) return json({ error: 'Escribe un correo válido.' }, 400)

  const resendApiKey = Deno.env.get('RESEND_API_KEY')
  const fromEmail = Deno.env.get('REPORT_FROM_EMAIL')
  if (!resendApiKey || !fromEmail) {
    console.error('La configuración de Resend está incompleta.')
    return json({ error: 'El servicio de correo no está disponible.' }, 503)
  }

  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!)

  try {
    // generateLink creates the recovery link without sending anything. If the email is not registered it fails; we hide that.
    const { data, error } = await admin.auth.admin.generateLink({
      type: 'recovery',
      email,
      options: redirectTo ? { redirectTo } : undefined,
    })
    const user = data?.user
    const link = data?.properties?.action_link
    if (error || !user || !link) return json({ message: GENERIC_MESSAGE })

    // Inactive accounts do not get an email.
    const { data: profile } = await admin.from('profiles').select('is_active').eq('id', user.id).maybeSingle()
    if (profile?.is_active === false) return json({ message: GENERIC_MESSAGE })

    // Cooldown per account (stored in the user's app_metadata, no table needed).
    const last = Number(user.app_metadata?.last_reset_request ?? 0)
    if (Date.now() - last < COOLDOWN_SECONDS * 1000) return json({ message: GENERIC_MESSAGE })
    await admin.auth.admin.updateUserById(user.id, {
      app_metadata: { ...user.app_metadata, last_reset_request: Date.now() },
    })

    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${resendApiKey}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: fromEmail,
        to: [email],
        subject: 'Restablecer tu contraseña - Portal de Flota Municipal',
        text: `Saludos,

Recibimos una solicitud para crear una contraseña nueva en el Portal de Flota Municipal.

Abre este enlace para elegir tu contraseña nueva:
${link}

Si no hiciste esta solicitud, ignora este correo. Tu contraseña no cambiará.

Portal de Flota Municipal`,
      }),
      signal: AbortSignal.timeout(10000),
    })
    if (!response.ok) console.error('Error enviando correo de restablecimiento:', response.status)
  } catch {
    console.error('No se pudo procesar la solicitud de restablecimiento.')
  }

  return json({ message: GENERIC_MESSAGE })
})