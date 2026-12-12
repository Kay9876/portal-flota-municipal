import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

function respond(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return respond({ error: 'Método no permitido.' }, 405)

  const url = Deno.env.get('SUPABASE_URL')!
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  const authHeader = req.headers.get('Authorization')
  if (!authHeader) return respond({ error: 'Se requiere iniciar sesión.' }, 401)

  const callerClient = createClient(url, anonKey, { global: { headers: { Authorization: authHeader } } })
  const { data: authData, error: authError } = await callerClient.auth.getUser()
  if (authError || !authData.user) return respond({ error: 'Sesión no válida.' }, 401)

  const adminClient = createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } })
  const { data: callerProfile, error: profileError } = await adminClient
    .from('profiles').select('is_admin,is_active').eq('id', authData.user.id).maybeSingle()
  if (profileError || !callerProfile?.is_admin || callerProfile.is_active === false) {
    return respond({ error: 'Solo un administrador activo puede crear usuarios.' }, 403)
  }

  let body: Record<string, unknown>
  try { body = await req.json() } catch { return respond({ error: 'Solicitud inválida.' }, 400) }
  const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : ''
  const password = typeof body.password === 'string' ? body.password : ''
  const first_name = typeof body.first_name === 'string' ? body.first_name.trim() : ''
  if (!email || !email.includes('@') || password.length < 8 || !first_name) {
    return respond({ error: 'Incluye un correo válido, nombre y contraseña de al menos 8 caracteres.' }, 400)
  }

  const departmentId = body.department_id === null || body.department_id === '' || body.department_id === undefined
    ? null : Number(body.department_id)
  if (departmentId !== null && (!Number.isSafeInteger(departmentId) || departmentId < 1)) {
    return respond({ error: 'Departamento inválido.' }, 400)
  }

  const isKiosk = body.is_kiosk === true

  const { data: created, error: createError } = await adminClient.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { must_change_password: true },
  })
if (createError) {
  if (
    createError.code === 'email_exists' ||
    createError.code === 'user_already_exists'
  ) {
    return respond({
      error: 'Ya existe un usuario con ese correo'
    }, 409)
  }

  return respond({
    error: createError.message || 'No se pudo crear la cuenta.'
  }, 400)
}

if (!created.user) {
  return respond({
    error: 'No se pudo crear la cuenta.'
  }, 400)
}

  const { data: updatedProfile, error: insertError } = await adminClient.from('profiles').update({
    id: created.user.id,
    first_name,
    last_name: typeof body.last_name === 'string' ? body.last_name.trim() || null : null,
    second_last_name: typeof body.second_last_name === 'string' ? body.second_last_name.trim() || null : null,
    department_id: departmentId,
    is_admin: !isKiosk && body.is_admin === true,
    is_global_viewer: !isKiosk && body.is_global_viewer === true,
    is_director: !isKiosk && body.is_director === true,
    is_mechanic: !isKiosk && body.is_mechanic === true,
    is_active: body.is_active !== false,
    is_kiosk: isKiosk,
  })
    .eq('id', created.user.id)
    .select('id')
    .maybeSingle()
  if (insertError || !updatedProfile) {
    // Roll back the Auth account if the profile could not be created.
    await adminClient.auth.admin.deleteUser(created.user.id)
    return respond(
      {
        error: `No se pudo guardar el perfil: ${
          insertError?.message ?? 'No se encontró el perfil creado.'
        }`,
      }, 400)
  }
  const canView = !isKiosk && body.can_view_vehicle === true
  const canCreate = !isKiosk && body.can_create_vehicle === true
  const canUpdate = !isKiosk &&body.can_update_vehicle === true
  const canDecommission = !isKiosk && body.can_decommission_vehicle === true
  const canForms = !isKiosk && body.can_create_forms === true
  if (departmentId !== null && (canView || canCreate || canUpdate || canDecommission || canForms)) {
    const { error: permissionError } = await adminClient.from('user_permissions').insert({
      user_id: created.user.id,
      department_id: departmentId,
      can_view_vehicle: canView,
      can_create_vehicle: canCreate,
      can_update_vehicle: canUpdate,
      can_decommission_vehicle: canDecommission,
      can_create_forms: canForms,
      granted_by: authData.user.id,
    })
    if (permissionError) {
      await adminClient.from('profiles').delete().eq('id', created.user.id)
      await adminClient.auth.admin.deleteUser(created.user.id)
      return respond({ error: `No se pudieron guardar los permisos: ${permissionError.message}` }, 400)
    }
  }
  
// Send the welcome email after successful account creation.
const resendApiKey = Deno.env.get('RESEND_API_KEY')
const fromEmail = Deno.env.get('REPORT_FROM_EMAIL')

let emailSent = false

if (resendApiKey && fromEmail) {
  try {
    const emailResponse = await fetch(
      'https://api.resend.com/emails',
      {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${resendApiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          from: fromEmail,
          to: [email],
          subject: 'Bienvenido al Portal de Flota Municipal',
          text: `Saludos, su cuenta para el portal de la flota municipal ha sido creada.

Su contraseña inicial es: ${password}

Por razones de seguridad, deberá cambiar su contraseña al iniciar sesión por primera vez.

Portal de Flota Municipal`,
        }),
        signal: AbortSignal.timeout(10000),
      }
    )

    emailSent = emailResponse.ok

    if (!emailSent) {
      console.error(
        'Error enviando correo de bienvenida:',
        emailResponse.status
      )
    }
  } catch {
    console.error('No se pudo enviar el correo de bienvenida.')
  }
} else {
  console.error('La configuración de Resend está incompleta.')
}

return respond({
  user_id: created.user.id,
  email_sent: emailSent,
  message: emailSent
    ? 'Usuario creado y correo de bienvenida enviado.'
    : 'Usuario creado, pero no se pudo enviar el correo de bienvenida.',
}, 200)


})
