import {MAX_TRIP_MILES, MAX_JUMP_MILES} from './mileage'

export const REQUIRED={
    driver_name:'nombre',
    user_department_id:'oficina',
    destination: 'lugar/propósito',
    pickup_date:'fecha de entrega',
    pickup_time:'hora de entrega',
    pickup_mileage:'millaje de entrega',
    return_date:'fecha de devolución',
    return_time:'hora de devolución',
    return_mileage:'millaje de devolución'
}

export const emptyRow=()=>({
    key: crypto.randomUUID(),
    driver_name: '',
    driver_license_num: '',
    user_department_id: '',
    user_department: '',
    passenger_name: '',
    destination: '',
    pickup_date: '',
    pickup_time: '',
    pickup_mileage: '',
    return_mileage: '',
    return_date: '',
    return_time: '',
    has_signature: false,
    ai: [],
    doubtful: []
})

const isEmpty=(v)=>String(v??'').trim()===''
export const isBlankRow=(row)=>
['driver_name', 'driver_license_num','passenger_name','destination','pickup_time','return_date','return_time', 'return_mileage'].every(k=>isEmpty(row[k]))
export const normText=(s)=>
(s||'').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim()

export const toInt=(v)=>(v==='' || v===null || v===undefined) ? null : Number(v)

export function toTimestamp(date,time){
    if(!date) return null
    const t=time||'00:00'
    return `${date}T${t.length===5?t+':00':t}-04:00`
}
export function aiToRow(value,type){
    if(value===null || value===undefined || value==='') return null
    if(type==='boolean') return value===true||String(value).toLowerCase()==='true'
    if(type==='integer'){
        const n=parseInt(String(value).replace(/\D/g,''),10)
        return isNaN(n) ? null : String(n)
    }

    if(type==='time'){
        const match=String(value||'').match(/(\d{1,2}):(\d{2})/)
        return match ? `${match[1].padStart(2,'0')}:${match[2]}` : null
    }

    if(type==='date'){
        const s=String(value).trim()
        if(/^\d{4}-\d{2}-\d{2}$/.test(s)) return s
        const m=s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})$/)
        if(!m) return null
        const y=m[3].length===2 ? '20'+m[3] : m[3]
        return `${y}-${m[1].padStart(2,'0')}-${m[2].padStart(2,'0')}`
        }
    return String(value).trim()
    }

    export function recordsToRows(records,columns,departments){
        return (records||[]).map(r=>{
            const row=emptyRow()
            for(const col of columns||[]){
                const field=col.db_column
                if(!field||!(field in row)||field==='key'||field==='ai'||field==='doubtful') continue
                const value=aiToRow(r[col.key],col.data_type)
                if(value===null) continue
                row[field]=value
                row.ai.push(field)
                if((r.campos_dudosos||[]).includes(col.key)) row.doubtful.push(field)}

            if(row.user_department){
                const dept=(departments||[]).find(d=>normText(d.name)===normText(row.user_department))
                if(dept) { row.user_department_id=String(dept.id); row.ai.push('user_department_id') }
                else row.doubtful.push('user_department_id')
            }
            return row
        })
    }
    export function rowsToPayload(rows,vehicleId,scanId){
        return rows.filter(r=>!isBlankRow(r)).map(r=>{
            return ({
            vehicle_id: Number(vehicleId),
            scan_id: scanId??null,
            kr_date: r.pickup_date,
            driver_name: r.driver_name.trim().toUpperCase(),
            driver_license_num: r.driver_license_num.trim()||null,
            user_department: r.user_department.trim()||null,
            user_department_id: r.user_department_id ? Number(r.user_department_id) : null,
            passenger_name: r.passenger_name.trim()||null,
            destination: r.destination.trim()||null,
            key_pickup: toTimestamp(r.pickup_date,r.pickup_time),
            key_handover:toTimestamp(r.return_date,r.return_time),
            return_unknown: false,
            pickup_mileage: toInt(r.pickup_mileage),
            return_mileage: toInt(r.return_mileage),
            

            has_signature: r.has_signature===true,
        source: scanId ? 'papel' : 'manual'})
    })
    }

    export function nextRow(prevRow){
        return {
            ...emptyRow(),
            pickup_date: prevRow.pickup_date||'',
            user_department_id: prevRow.user_department_id||'',
            user_department: prevRow.user_department||'',
            pickup_mileage: prevRow.return_mileage||'',

        }}

    const minutesBetween=(a,b)=>(new Date(b)-new Date(a))/60000
    const fmtWhen=(ts)=>new Date(ts).toLocaleString('en-US',{timeZone:'America/Puerto_Rico',hour12:false,month:'2-digit',day:'2-digit',year:'numeric',hour:'2-digit',minute:'2-digit'})
    const fmt= (n)=>Number(n).toLocaleString('en-US')

    export function validateRows(rows,vehicle){
        const errors={}
        const warnings=[]
        const loans=[]

        rows.forEach((r,i)=>{
            if(isBlankRow(r)) return
            const n=i+1
            const e={}

            for(const[key,label] of Object.entries(REQUIRED)){
                if(isEmpty(r[key])) e[key]=`Ingrese ${label}`
            }
            const pm = toInt(r.pickup_mileage)
            const rm = toInt(r.return_mileage)
            if(pm!==null &&  (Number.isNaN(pm) || pm<0)) e.pickup_mileage='Millaje de salida inválido'
            if(rm!==null &&  (Number.isNaN(rm) || rm<0)) e.return_mileage='Millaje de devolución inválido'
            else if(pm!==null && rm!==null && rm<pm) e.return_mileage='Millaje de devolución no puede ser menor que el de salida'

            const pickup = toTimestamp(r.pickup_date,r.pickup_time)
            const handover = toTimestamp(r.return_date,r.return_time)
            if(pickup && handover && minutesBetween(pickup,handover)<0) e.return_time='Hora de devolución no puede ser menor que la de salida'

            if(Object.keys(e).length){errors[i]=e; return}

            if(minutesBetween(pickup,handover)>60*24) warnings.push(`Fila ${n}: La diferencia entre la hora de salida y la de devolución es mayor a 24 horas.`)
            if(vehicle?.department_id && Number(r.user_department_id)!==Number(vehicle.department_id)) warnings.push(`Fila ${n}: El departamento del usuario no coincide con el departamento asignado al vehículo.`)
            if(vehicle && pm!==null && rm!==null && rm-pm>300) warnings.push(`Fila ${n}: La diferencia entre el millaje de salida y el de devolución es mayor a 300 millas.`)
            loans.push({i,n,start: new Date(pickup),end:new Date(handover),pm,rm})
        })
            loans.sort((a,b)=>a.start-b.start)
            const last=vehicle?.total_mileage!=null ?  Number(vehicle.total_mileage) : null

            loans.forEach((curr,j)=>{
                const prev=loans[j-1]
                if(prev && curr.start<prev.end){
                    errors[curr.i]={pickup_time:`La hora de salida se superpone con la de devolución del préstamo anterior (fila ${prev.n}).`}
                    return
                }

            if(prev){

            if(curr.pm>prev.rm) warnings.push(`Fila ${curr.n}: El millaje de salida es mayor que el de devolución del préstamo anterior (fila ${prev.n}).`)
            else if(curr.pm<prev.rm) warnings.push(`Fila ${curr.n}: El millaje de salida es menor que el de devolución del préstamo anterior (fila ${prev.n}).`)

            } else if(last!==null){
                if(curr.pm<last) warnings.push(`Fila ${curr.n}: El millaje de salida es menor que el millaje total del vehículo (${fmt(last)} millas).`)
                if(curr.pm-last>MAX_JUMP_MILES) warnings.push(`Fila ${curr.n}: El millaje de salida es mayor que ${MAX_JUMP_MILES} millas desde el millaje total del vehículo (${fmt(last)} millas).`)
            }
        })
        return {errors,warnings}

    }



