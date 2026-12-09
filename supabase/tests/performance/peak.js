import http from 'k6/http'
import {check,sleep} from 'k6'

const URL =__ENV.SUPABASE_URL
const KEY =__ENV.SUPABASE_ANON_KEY
const VEHICLE_ID=Number(__ENV.VEHICLE_ID)
const DEPT_ID=__ENV.DEPT_ID
const EMAIL=__ENV.TEST_EMAIL
const PASSWORD=__ENV.TEST_PASSWORD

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
        'http_req_duration{type:insert}': ['p(95)<2000'],
        'http_req_duration{type:report}': ['p(95)<5000'],
        http_req_failed: ['rate<0.01'],
    },}
    export function setup(){
        const res = http.post(`${URL}/auth/v1/token?grant_type=password`,JSON.stringify({email:EMAIL,password:PASSWORD}),{headers:{apikey:KEY,'Content-Type':'application/json'}})
        check(res,{'login 200': (r)=>r.status===200})
        const token=res.json('access_token')
        return {token}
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

        const ticket={
            vehicle_id: VEHICLE_ID,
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
        sleep(2)
    }
    export function report(data){
        const headers=authHeaders(data.token)
        const res=http.get(`${URL}/rest/v1/fuel_register?select=*,vehicles(license_plate,manufacturer,model,departments(name))&order=dispatch_date.desc`,{headers,tags:{type:'report'}})
        check(res,{'fuel report 200': (r)=>r.status===200})
        sleep(5)
    }
   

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
   

