import http from 'k6/http'
import {check,sleep} from 'k6'
import {Trend} from 'k6/metrics'

const URL =__ENV.SUPABASE_URL
const KEY =__ENV.SUPABASE_ANON_KEY
const VEHICLE_ID=Number(__ENV.VEHICLE_ID)
const DEPT_ID=__ENV.DEPT_ID
const EMAIL=__ENV.TEST_EMAIL
const PASSWORD=__ENV.TEST_PASSWORD
const REPORT_EMAIL=__ENV.REPORT_EMAIL
const REPORT_PASSWORD=__ENV.REPORT_PASSWORD
const END= new Date().toISOString().slice(0,10)
const START= new Date(Date.now() - 29 * 24 * 60 * 60 * 1000).toISOString().slice(0,10)
const RSTART= (()=>{const d=new Date();d.setMonth(d.getMonth()-5);return d.toISOString().slice(0,10)})()
const exportTime=new Trend('report_export_ms', true)
const PDF=open('./sample_report.pdf','b')

export const options={
    scenarios:{
        staff: {
            executor: 'ramping-vus',
            exec: 'staff',
            startVUs: 0,
            stages: [
                { duration: '30s', target: 40 },
                { duration: '2m', target: 40 },
                { duration: '30s', target: 0 },],
        },
        reports:{
            executor: 'constant-vus',
            exec: 'report',
            vus: 2,
            duration: '3m',
        },
    },
    thresholds: {
        'http_req_duration{type:standard}': ['p(95)<2000'],
        'http_req_duration{type:dashboard}': ['p(95)<2000'],
        'http_req_duration{type:insert}': ['p(95)<2000'],
        'http_req_duration{type:send}': ['p(95)<5000'],
        report_export_ms: ['p(95)<5000'],
        http_req_failed: ['rate<0.01'],
    },}
    export function setup(){
        const login=(email,password)=>http.post(`${URL}/auth/v1/token?grant_type=password`,JSON.stringify({email,password}),{headers:{apikey:KEY,'Content-Type':'application/json'}})
            const res=login(EMAIL,PASSWORD)
            const rep=login(REPORT_EMAIL,REPORT_PASSWORD)
            check(res,{'login 200': (r)=>r.status===200})
            check(rep,{'report login 200': (r)=>r.status===200})
            return {token:res.json('access_token'),userId:res.json('user.id'),reportToken:rep.json('access_token')}
        }
    

    function authHeaders(token){
        return {
            apikey: KEY,
            Authorization: `Bearer ${token}`,
            'Content-Type': 'application/json',
        }
    }

    export function staff(data){
        const headers=authHeaders(data.token)
        const list=http.get(`${URL}/rest/v1/vehicles?select=id,license_plate,manufacturer,model,departments(name)&department_id=eq.${DEPT_ID}`,{headers,tags:{type:'standard'}})
        check(list,{'vehicle list 200': (r)=>r.status===200,
            'vehicle list not empty': (r)=>r.json().length>0
        })
        sleep(1)
        const p={headers, tags: {type: 'dashboard'}}
        const home=http.batch([
            ['GET', `${URL}/rest/v1/key_register?select=vehicle_id,kr_date,key_pickup,key_handover,return_unknown,driver_name&key_pickup=not.is.null&or=(key_handover.is.null,return_unknown.eq.true)`,null,p],
            ['GET', `${URL}/rest/v1/daily_register?select=vehicle_id,departure_date&departure_date=gte.${START}&departure_date=lte.${END}`,null,p],
            ['POST', `${URL}/rest/v1/rpc/fuel_cost_by_day`,JSON.stringify({p_start:START, p_end:END}),p],
            ['GET', `${URL}/rest/v1/incident_reports?select=id,created_at,plate,description,reporter_department_id&created_at=gte.${START}`,null,p],
        ])

        check(home,{'dashboard 200': (r)=>r.every((x)=>x.status===200)})
        sleep(2+Math.random()*4)
        if(Math.random()>0.3) return

        const ticket={
            vehicle_id: VEHICLE_ID,
            created_by: data.userId,
            plate_on_form: 'PRF001',
            control_number:`K6-${__VU}-${__ITER}-${Date.now()}`,
            fuel_type:'gasolina',
            dispatch_date: new Date().toISOString().slice(0,10),
            requesting_department: 'Prueba',
            amount_requested: 40,
            requester_name: 'K6 Tester',
            requester_license: 'LICK6',
            mileage: 12000,
            authorized_by: 'K6 Authorizer',
            authorized_signature: true,
            amount_dispatched: 40,
            liters: 37.5,
            employee_name: 'K6 Employee',
            employee_license: 'EMPK6',
            employee_signature: true,
            supplier_name: 'K6 Supplier',
            supplier_signature: true,
        }
        const save=http.post(`${URL}/rest/v1/fuel_register`,JSON.stringify(ticket),{
            headers:{...headers, 'Prefer':'return=minimal'},
            tags:{type:'insert'},
        })
        check(save,{'fuel insert 201': (r)=>r.status===201})
        sleep(2 + Math.random()*4)
    }
    export function report(data){
        const p={headers:authHeaders(data.reportToken),tags:{type:'report'}}
        const range={p_start:RSTART, p_end:END}
        const calls=[
            ['auditor_departments',{}],
            ['auditor_fuel_departments', range],
            ['auditor_fuel_v2', {...range, p_department_id:null, p_top:null}],
            ['auditor_keys',range],
            ['auditor_keys_usage', {...range,p_top:10}],
            ['auditor_maintenance_status', range],
            ['auditor_maintenance_costs', {...range,p_top:10}],
            ['auditor_decommission_candidates', {p_age_years:10, p_idle_days:60, p_mileage:150000, p_top:20}],
        ]
        const t0=Date.now()
        const res=http.batch(calls.map(([fn,args])=>['POST', `${URL}/rest/v1/rpc/${fn}`, JSON.stringify(args), p]))
        const send=http.post(`${URL}/functions/v1/send-analytical-report`,
            {report: http.file(PDF,'reporte-analitico.pdf', 'application/pdf')},
            {headers:{apikey:KEY,Authorization:`Bearer ${data.reportToken}`},tags:{type:'send'}})
        exportTime.add(Date.now()-t0)
        check(res,{'report data 200': (r)=>r.every((x)=>x.status===200)})
        check(send,{'report sent': (r)=>r.status===200 && !!r.json('id')})
        sleep(30)
    }
   

// import http from 'k6/http'
// import {check,sleep} from 'k6'
// import {Trend} from 'k6/metrics'

// const URL =__ENV.SUPABASE_URL
// const KEY =__ENV.SUPABASE_ANON_KEY
// const VEHICLE_ID=Number(__ENV.VEHICLE_ID)
// const DEPT_ID=__ENV.DEPT_ID
// const EMAIL=__ENV.TEST_EMAIL
// const PASSWORD=__ENV.TEST_PASSWORD
// const REPORT_EMAIL=__ENV.REPORT_EMAIL
// const REPORT_PASSWORD=__ENV.REPORT_PASSWORD
// const END= new Date().toISOString().slice(0,10)
// const START= new Date(Date.now() - 29 * 24 * 60 * 60 * 1000).toISOString().slice(0,10)
// const RSTART= (()=>{const d=new Date();d.setMonth(d.getMonth()-5);return d.toISOString().slice(0,10)})()
// const panelTime=new Trend('report_panel_ms', true)

// export const options={
//     scenarios:{
//         staff: {
//             executor: 'ramping-vus',
//             exec: 'staff',
//             startVUs: 0,
//             stages: [
//                 { duration: '30s', target: 40 },
//                 { duration: '2m', target: 40 },
//                 { duration: '30s', target: 0 },],
//         },
//         reports:{
//             executor: 'constant-vus',
//             exec: 'report',
//             vus: 2,
//             duration: '3m',
//         },
//     },
//     thresholds: {
//         'http_req_duration{type:standard}': ['p(95)<2000'],
//         'http_req_duration{type:dashboard}': ['p(95)<2000'],
//         'http_req_duration{type:insert}': ['p(95)<2000'],
//         'http_req_duration{type:report}': ['p(95)<5000'],
//         report_panel_ms: ['p(95)<5000'],
//         http_req_failed: ['rate<0.01'],
//     },}
//     export function setup(){
//         const login=(email,password)=>http.post(`${URL}/auth/v1/token?grant_type=password`,JSON.stringify({email,password}),{headers:{apikey:KEY,'Content-Type':'application/json'}})
//             const res=login(EMAIL,PASSWORD)
//             const rep=login(REPORT_EMAIL,REPORT_PASSWORD)
//             check(res,{'login 200': (r)=>r.status===200})
//             check(rep,{'report login 200': (r)=>r.status===200})
//             return {token:res.json('access_token'),userId:res.json('user.id'),reportToken:rep.json('access_token')}
//         }
    

//     function authHeaders(token){
//         return {
//             apikey: KEY,
//             Authorization: `Bearer ${token}`,
//             'Content-Type': 'application/json',
//         }
//     }

//     export function staff(data){
//         const headers=authHeaders(data.token)
//         const list=http.get(`${URL}/rest/v1/vehicles?select=id,license_plate,manufacturer,model,departments(name)&department_id=eq.${DEPT_ID}`,{headers,tags:{type:'standard'}})
//         check(list,{'vehicle list 200': (r)=>r.status===200,
//             'vehicle list not empty': (r)=>r.json().length>0
//         })
//         sleep(1)
//         const p={headers, tags: {type: 'dashboard'}}
//         const home=http.batch([
//             ['GET', `${URL}/rest/v1/key_register?select=vehicle_id,kr_date,key_pickup,key_handover,return_unknown,driver_name&key_pickup=not.is.null&or=(key_handover.is.null,return_unknown.eq.true)`,null,p],
//             ['GET', `${URL}/rest/v1/daily_register?select=vehicle_id,departure_date&departure_date=gte.${START}&departure_date=lte.${END}`,null,p],
//             ['POST', `${URL}/rest/v1/rpc/fuel_cost_by_day`,JSON.stringify({p_start:START, p_end:END}),p],
//             ['GET', `${URL}/rest/v1/incident_reports?select=id,created_at,plate,description,reporter_department_id&created_at=gte.${START}`,null,p],
//         ])

//         check(home,{'dashboard 200': (r)=>r.every((x)=>x.status===200)})
//         sleep(2+Math.random()*4)
//         if(Math.random()>0.3) return

//         const ticket={
//             vehicle_id: VEHICLE_ID,
//             created_by: data.userId,
//             plate_on_form: 'PRF001',
//             control_number:`K6-${__VU}-${__ITER}-${Date.now()}`,
//             fuel_type:'gasolina',
//             dispatch_date: new Date().toISOString().slice(0,10),
//             requesting_department: 'Prueba',
//             amount_requested: 40,
//             requester_name: 'K6 Tester',
//             requester_license: 'LICK6',
//             mileage: 12000,
//             authorized_by: 'K6 Authorizer',
//             authorized_signature: true,
//             amount_dispatched: 40,
//             liters: 37.5,
//             employee_name: 'K6 Employee',
//             employee_license: 'EMPK6',
//             employee_signature: true,
//             supplier_name: 'K6 Supplier',
//             supplier_signature: true,
//         }
//         const save=http.post(`${URL}/rest/v1/fuel_register`,JSON.stringify(ticket),{
//             headers:{...headers, 'Prefer':'return=minimal'},
//             tags:{type:'insert'},
//         })
//         check(save,{'fuel insert 201': (r)=>r.status===201})
//         sleep(2 + Math.random()*4)
//     }
//     export function report(data){
//         const p={headers:authHeaders(data.reportToken),tags:{type:'report'}}
//         const r=(fn,args)=>['POST', `${URL}/rest/v1/rpc/${fn}`,JSON.stringify(args),p]
//         const range={p_start:RSTART, p_end:END}
//         const t0=Date.now()
//         const res=http.batch([
//             r('auditor_departments',{}),
//             r('auditor_fuel_v2', {...range, p_department_id:null, p_top:null}),
//             r('auditor_fuel_departments', range),
//             r('auditor_fuel_top_vehicles', {...range, p_department_id:null, p_top:10}),
//             r('auditor_keys',range),
//             r('auditor_keys_usage', {...range,p_top:10}),
//             r('auditor_maintenance_status', range),
//             r('auditor_maintenance_costs', {...range,p_top:10}),
//             r('auditor_decommission_candidates', {p_age_years:10, p_idle_days:60, p_mileage:150000, p_top:20}),
//         ])
//         panelTime.add(Date.now()-t0)
//         check(res,{'report all 200': (r)=>r.every((x)=>x.status===200)})
//         sleep(5)
//     }
   


// import http from 'k6/http'
// import {check,sleep} from 'k6'

// const URL =__ENV.SUPABASE_URL
// const KEY =__ENV.SUPABASE_ANON_KEY
// const VEHICLE_ID=Number(__ENV.VEHICLE_ID)
// const DEPT_ID=__ENV.DEPT_ID
// const EMAIL=__ENV.TEST_EMAIL
// const PASSWORD=__ENV.TEST_PASSWORD

// export const options={
//     scenarios:{
//         staff: {
//             executor: 'ramping-vus',
//             exec: 'staff',
//             startVUs: 0,
//             stages: [
//                 { duration: '30s', target: 40 },
//                 { duration: '2m', target: 40 },
//                 { duration: '30s', target: 0 },],
//         },
//         reports:{
//             executor: 'constant-vus',
//             exec: 'report',
//             vus: 2,
//             duration: '3m',
//         },
//     },
//     thresholds: {
//         'http_req_duration{type:standard}': ['p(95)<2000'],
//         'http_req_duration{type:insert}': ['p(95)<2000'],
//         'http_req_duration{type:report}': ['p(95)<5000'],
//         http_req_failed: ['rate<0.01'],
//     },}
//     export function setup(){
//         const res = http.post(`${URL}/auth/v1/token?grant_type=password`,JSON.stringify({email:EMAIL,password:PASSWORD}),{headers:{apikey:KEY,'Content-Type':'application/json'}})
//         check(res,{'login 200': (r)=>r.status===200})
//         const token=res.json('access_token')
//         return {token}
//     }

//     function authHeaders(token){
//         return {
//             apikey: KEY,
//             Authorization: `Bearer ${token}`,
//             'Content-Type': 'application/json',
//         }
//     }

//     export function staff(data){
//         const headers=authHeaders(data.token)
//         const list=http.get(`${URL}/rest/v1/vehicles?select=id,license_plate,manufacturer,model,departments(name)&department_id=eq.${DEPT_ID}`,{headers,tags:{type:'standard'}})
//         check(list,{'vehicle list 200': (r)=>r.status===200,
//             'vehicle list not empty': (r)=>r.json().length>0
//         })
//         sleep(1)

//         const ticket={
//             vehicle_id: VEHICLE_ID,
//             plate_on_form: 'PRF001',
//             control_number:`K6-${__VU}-${__ITER}-${Date.now()}`,
//             fuel_type:'gasolina',
//             dispatch_date: new Date().toISOString().slice(0,10),
//             requesting_department: 'Prueba',
//             amount_requested: 40,
//             requester_name: 'K6 Tester',
//             requester_license: 'LICK6',
//             mileage: 12000,
//             authorized_by: 'K6 Authorizer',
//             authorized_signature: true,
//             amount_dispatched: 40,
//             liters: 37.5,
//             employee_name: 'K6 Employee',
//             employee_license: 'EMPK6',
//             employee_signature: true,
//             supplier_name: 'K6 Supplier',
//             supplier_signature: true,
//         }
//         const save=http.post(`${URL}/rest/v1/fuel_register`,JSON.stringify(ticket),{
//             headers:{...headers, 'Prefer':'return=minimal'},
//             tags:{type:'insert'},
//         })
//         check(save,{'fuel insert 201': (r)=>r.status===201})
//         sleep(2)
//     }
//     export function report(data){
//         const headers=authHeaders(data.token)
//         const res=http.get(`${URL}/rest/v1/fuel_register?select=*,vehicles(license_plate,manufacturer,model,departments(name))&order=dispatch_date.desc`,{headers,tags:{type:'report'}})
//         check(res,{'report all 200': (r)=>r.status===200})
//         sleep(5)
//     }
   

// import http from 'k6/http'
// import {check,sleep} from 'k6'

// const URL =__ENV.SUPABASE_URL
// const KEY =__ENV.SUPABASE_ANON_KEY
// const VEHICLE_ID=Number(__ENV.VEHICLE_ID)
// const DEPT_ID=__ENV.DEPT_ID

// const headers = {
//     apikey: KEY,
//     Authorization: `Bearer ${KEY}`,
//     'Content-Type': 'application/json',
// }

// export const options={
//     scenarios:{
//         drivers: {
//             executor: 'ramping-vus',
//             exec: 'driver',
//             startVUs: 0,
//             stages: [
//                 { duration: '30s', target: 40 },
//                 { duration: '2m', target: 40 },
//                 { duration: '30s', target: 0 },],
//         },
//         reports:{
//             executor: 'constant-vus',
//             exec: 'report',
//             vus: 2,
//             duration: '3m',
//         },
//     },
//     thresholds: {
//         'http_req_duration{type:standard}': ['p(95)<2000'],
//         'http_req_duration{type:insert}': ['p(95)<2000'],
//         'http_req_duration{type:report}': ['p(95)<5000'],
//         http_req_failed: ['rate<0.01'],
//     },
// }
//     export function driver(){
//         const list=http.get(`${URL}/rest/v1/vehicles?select=id,license_plate,manufacturer,model,departments(name)&department_id=eq.${DEPT_ID}`,{headers,tags:{type:'standard'}})
//         check(list,{'vehicle list 200': (r)=>r.status===200})
//         sleep(1)

//         const ticket={
//             vehicle_id: VEHICLE_ID,
//             plate_on_form: 'PRF001',
//             control_number:`K6-${__VU}-${__ITER}-${Date.now()}`,
//             fuel_type:'gasolina',
//             dispatch_date: new Date().toISOString().slice(0,10),
//             requesting_department: 'Prueba',
//             amount_requested: 40,
//             requester_name: 'K6 Tester',
//             requester_license: 'LICK6',
//             mileage: 12000,
//             authorized_by: 'K6 Authorizer',
//             authorized_signature: true,
//             amount_dispatched: 40,
//             liters: 37.5,
//             employee_name: 'K6 Employee',
//             employee_license: 'EMPK6',
//             employee_signature: true,
//             supplier_name: 'K6 Supplier',
//             supplier_signature: true,
//         }
//         const save=http.post(`${URL}/rest/v1/fuel_register`,JSON.stringify(ticket),{
//             headers:{...headers, 'Prefer':'return=minimal'},
//             tags:{type:'insert'},
//         })
//         check(save,{'fuel insert 201': (r)=>r.status===201})
//         sleep(2)
//     }
//     export function report(data){
//         const headers=authHeaders(data.token)
//         const res=http.get(`${URL}/rest/v1/fuel_register?select=*,vehicles(license_plate,manufacturer,model,departments(name))&order=dispatch_date.desc`,{headers,tags:{type:'report'}})
//         check(res,{'fuel report 200': (r)=>r.status===200})
//         sleep(5)
//     }
   

