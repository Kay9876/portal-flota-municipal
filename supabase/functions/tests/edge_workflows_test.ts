// Isolated handler tests. Replace only the SDK import and server registration in
// an in-memory copy of the actual source; no listener, database or email is used.
import { assertEquals, assert } from 'jsr:@std/assert@1'

type Handler = (req: Request) => Promise<Response> | Response
const harness = globalThis as typeof globalThis & { __fleetTest?: { createClient: (...args: any[]) => any; serve: (handler: Handler) => void; env: (name: string) => string | undefined; fetch: typeof fetch } }
let serial = 0
async function run(name: string, req: Request, options: {profile?: any; user?: any; resendStatus?: number; missingSecret?: boolean; vehicles?: any[]; open?: any; permission?: any; insertError?: any} = {}) {
  const calls: {mail: any[]; created: any[]; inserted: any[]; updated: any[]} = {mail:[],created:[],inserted:[],updated:[]}
  const user = options.user === undefined ? {id:'caller',email:'caller@example.test',email_confirmed_at:'2026-01-01'} : options.user
  const profile = options.profile === undefined ? {is_active:true,is_admin:true,is_global_viewer:true,is_director:false,department_id:1} : options.profile
  const client = {auth:{getUser:async()=>({data:{user},error:null}),admin:{createUser:async(body:any)=>{calls.created.push(body);return {data:{user:{id:'new-user'}},error:null}},deleteUser:async()=>({error:null})}},from(table:string){
    let operation='select';const chain:any={select(){return chain},eq(){return chain},not(){return chain},update(body:any){operation='update';calls.updated.push(body);return chain},insert(body:any){operation='insert';calls.inserted.push(body);return chain},maybeSingle:async()=>({data:table==='profiles'?(operation==='update'?{id:'new-user'}:profile):table==='maintenance'?(options.open??null):options.permission??null,error:null}),single:async()=>({data:{id:1,folio:'TEST-1',status:calls.inserted.at(-1)?.status},error:options.insertError??null}),then(resolve:any){return Promise.resolve({data:table==='vehicles'?(options.vehicles??[{id:1,license_plate:'ABC123',department_id:1,status:'activo'}]):null,error:null}).then(resolve)}};return chain
  }}
  let handler: Handler | undefined
  harness.__fleetTest={createClient:()=>client,serve:h=>{handler=h},env:key=>options.missingSecret&&key==='RESEND_API_KEY'?undefined:'test-'+key,fetch:async(_input,init)=>{calls.mail.push(JSON.parse(String(init?.body)));return new Response(JSON.stringify({id:'mail-1'}),{status:options.resendStatus??200})}}
  try {
    const source=await Deno.readTextFile(new URL(`../${name}/index.ts`,import.meta.url))
    const rewritten=source.replace(/import\s*\{\s*createClient\s*\}\s*from\s*['"]npm:@supabase\/supabase-js@2['"];?/, 'const {createClient} = (globalThis as any).__fleetTest;').replace(/Deno\.serve\(/g,';(globalThis as any).__fleetTest.serve(').replace(/Deno\.env\.get\(/g,'(globalThis as any).__fleetTest.env(').replace(/\bfetch\(/g,'(globalThis as any).__fleetTest.fetch(')
    assert(rewritten!==source)
    await import('data:application/typescript;base64,'+btoa(String.fromCharCode(...new TextEncoder().encode(rewritten+'\n// '+(++serial)))))
    assert(handler)
    const response=await handler(req)
    return {status:response.status,body:await response.json(),calls}
  } finally {delete harness.__fleetTest}
}
const auth={Authorization:'Bearer fake'}
function report(type='application/pdf',content='%PDF-test',headers=auth){const body=new FormData();body.append('report',new File([content],'report.pdf',{type}));body.append('email','attacker@example.test');return new Request('http://test/report',{method:'POST',headers,body})}
function account(){return new Request('http://test/account',{method:'POST',headers:{...auth,'Content-Type':'application/json'},body:JSON.stringify({email:' NEW@example.test ',password:'TestPass123',first_name:'Ana'})})}
function maintenance(overrides:Record<string,string>={},headers:Record<string,string>={}){const body=new FormData();for(const [k,v] of Object.entries({plate:'abc-123',category:'frenos',description:'Brake problem',vehicle_usable:'false',reporter_name:'Ana',...overrides}))body.append(k,v);return new Request('http://test/maintenance',{method:'POST',headers,body})}
Deno.test('AR-UT-EF-01 rejects missing authorization',async()=>{const r=await run('send-analytical-report',report('application/pdf','%PDF-test',{} as typeof auth));assertEquals(r.status,401);assertEquals(r.calls.mail.length,0)})
Deno.test('AR-UT-EF-02 rejects unconfirmed email',async()=>{const r=await run('send-analytical-report',report(),{user:{id:'caller',email:'caller@example.test'}});assertEquals(r.status,401)})
Deno.test('AR-UT-EF-03 rejects admin-only account',async()=>{const r=await run('send-analytical-report',report(),{profile:{is_active:true,is_admin:true}});assertEquals(r.status,403)})
Deno.test('AR-UT-EF-04 rejects inactive viewer',async()=>{const r=await run('send-analytical-report',report(),{profile:{is_active:false,is_global_viewer:true}});assertEquals(r.status,403)})
Deno.test('AR-UT-EF-05 sends only to authenticated email',async()=>{const r=await run('send-analytical-report',report(),{profile:{is_active:true,is_director:true,department_id:1}});assertEquals(r.status,200);assertEquals(r.calls.mail[0].to,['caller@example.test']);assertEquals(r.calls.mail[0].attachments[0].content,btoa('%PDF-test'))})
Deno.test('AR-UT-EF-06 rejects invalid PDF signature',async()=>{const r=await run('send-analytical-report',report('application/pdf','not a PDF'));assertEquals(r.status,400);assertEquals(r.calls.mail.length,0)})
Deno.test('AR-UT-EF-07 rejects wrong MIME type',async()=>{const r=await run('send-analytical-report',report('text/plain'));assertEquals(r.status,400)})
Deno.test('AR-UT-EF-08 rejects oversized PDF',async()=>{const r=await run('send-analytical-report',report('application/pdf','%PDF-'+'x'.repeat(4*1024*1024)));assertEquals(r.status,400)})
Deno.test('AR-UT-EF-09 handles email provider failure',async()=>{const r=await run('send-analytical-report',report(),{resendStatus:500});assertEquals(r.status,502)})
Deno.test('AR-UT-EF-10 handles missing secret',async()=>{const r=await run('send-analytical-report',report(),{missingSecret:true});assertEquals(r.status,503)})
Deno.test('WE-UT-EF-01 sends welcome email and requires password change',async()=>{const r=await run('admin-create-user',account());assertEquals(r.status,200);assertEquals(r.body.email_sent,true);assertEquals(r.calls.created[0].user_metadata.must_change_password,true);assertEquals(r.calls.mail[0].to,['new@example.test']);assert(r.calls.mail[0].text.includes('TestPass123'))})
Deno.test('WE-UT-EF-02 preserves account when email fails',async()=>{const r=await run('admin-create-user',account(),{resendStatus:500});assertEquals(r.status,200);assertEquals(r.body.email_sent,false);assertEquals(r.body.user_id,'new-user')})
Deno.test('WE-UT-EF-03 missing email secret preserves account',async()=>{const r=await run('admin-create-user',account(),{missingSecret:true});assertEquals(r.status,200);assertEquals(r.body.email_sent,false);assertEquals(r.calls.mail.length,0)})
Deno.test('WE-UT-EF-04 nonadmin cannot create account',async()=>{const r=await run('admin-create-user',account(),{profile:{is_active:true,is_admin:false}});assertEquals(r.status,403);assertEquals(r.calls.created.length,0)})
Deno.test('MR-UT-EF-01 rejects invalid category',async()=>{const r=await run('request-maintenance',maintenance({category:'invalid'}));assertEquals(r.status,400)})
Deno.test('MR-UT-EF-02 creates urgent public request',async()=>{const r=await run('request-maintenance',maintenance());assertEquals(r.status,200);assertEquals(r.calls.inserted[0].priority,'urgente');assertEquals(r.calls.inserted[0].source,'publico')})
Deno.test('MR-UT-EF-03 rejects unknown vehicle',async()=>{const r=await run('request-maintenance',maintenance(),{vehicles:[]});assertEquals(r.status,404)})
Deno.test('MR-UT-EF-04 merges duplicate request',async()=>{const r=await run('request-maintenance',maintenance(),{open:{id:1,folio:'OLD',status:'nueva',description:'Old'}});assertEquals(r.body.duplicate,true);assertEquals(r.calls.inserted.length,0);assert(r.calls.updated[0].description.includes('Brake problem'))})
Deno.test('MR-UT-EF-05 rejects unauthorized secretary',async()=>{const r=await run('request-maintenance',maintenance({vehicle_id:'1'},auth),{profile:{is_active:true,is_admin:false,is_global_viewer:false,is_mechanic:false}});assertEquals(r.status,403)})
Deno.test('MR-UT-EF-06 honeypot does not insert',async()=>{const r=await run('request-maintenance',maintenance({website:'bot'}));assertEquals(r.status,200);assertEquals(r.calls.inserted.length,0)})
