import { createClient } from 'npm:@supabase/supabase-js@2'
const cors = {'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS'}
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,'Content-Type':'application/json'}})
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors})
 if(req.method!=='POST')return reply({error:'Método no permitido.'},405)
 try {
 const authorization=req.headers.get('Authorization');if(!authorization)return reply({error:'Inicia sesión.'},401)
 const url=Deno.env.get('SUPABASE_URL')!,anon=Deno.env.get('SUPABASE_ANON_KEY')!,service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
 const caller=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}})
 const {data:{user},error}=await caller.auth.getUser();if(error||!user?.email||!user.email_confirmed_at)return reply({error:'Se requiere una cuenta con correo confirmado.'},401)
 const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}})
 const {data:p,error:pe}=await admin.from('profiles').select('is_active,is_director,is_global_viewer,department_id').eq('id',user.id).maybeSingle()
 if(pe||!p||p.is_active!==true||!(p.is_global_viewer===true||(p.is_director===true&&p.department_id!=null)))return reply({error:'No tienes permiso para generar reportes.'},403)
 const key=Deno.env.get('RESEND_API_KEY'),from=Deno.env.get('REPORT_FROM_EMAIL');if(!key||!from)return reply({error:'El servicio de correo no está configurado.'},503)
 const size=Number(req.headers.get('content-length')||0);if(size>5*1024*1024)return reply({error:'Reporte demasiado grande.'},413)
 const form=await req.formData(),file=form.get('report');if(!(file instanceof File)||file.type!=='application/pdf'||file.size<5||file.size>4*1024*1024)return reply({error:'PDF inválido o demasiado grande.'},400)
 const bytes=new Uint8Array(await file.arrayBuffer());if(new TextDecoder().decode(bytes.subarray(0,5))!=='%PDF-')return reply({error:'PDF inválido.'},400)
 let binary='';for(let i=0;i<bytes.length;i+=8192)binary+=String.fromCharCode(...bytes.subarray(i,i+8192))
 const response=await fetch('https://api.resend.com/emails',{method:'POST',headers:{Authorization:`Bearer ${key}`,'Content-Type':'application/json'},body:JSON.stringify({from,to:[user.email],subject:'Reporte del Panel Analítico',text:'Adjunto encontrarás el reporte solicitado en el Portal de Flota Municipal.',attachments:[{filename:'reporte-analitico.pdf',content:btoa(binary)}]})})
 const result=await response.json();if(!response.ok||!result.id){console.error('Resend status',response.status);return reply({error:'No se pudo enviar el reporte. Verifica la configuración del correo.'},502)}
 return reply({id:result.id})
 }catch(e){console.error('Report error',e instanceof Error?e.name:'unknown');return reply({error:'No se pudo procesar el reporte.'},500)}
})
