export const MAX_TRIP_MILES=300
export const MAX_JUMP_MILES=1000

export function toMiles(value){
    if(value==='' || value===null || value===undefined) return null
    const n=Number(value)
    return Number.isFinite(n) ? n : NaN
}

export function fmtMiles(n){
    return n==null ? 'Sin registro' : `${Number(n).toLocaleString('en-US')} millas`
}

export function checkMileage(value, {start = null, lastKnown = null, required = false} = {}){
    const miles=toMiles(value)
    if(miles===null) return required ? {error:'Escribe el millaje.'} : {}
    if(Number.isNaN(miles) || miles<0) return {error:'El millaje debe ser un número positivo.'}
    const s=toMiles(start)
    if(s!==null && !Number.isNaN(s)){
        if (miles<s) return {error:`El millaje no puede ser menor que el millaje inicial (${fmtMiles(s)}).`}
        if (miles-s>MAX_TRIP_MILES) return {warning:`El millaje registrado es mayor que ${MAX_TRIP_MILES} millas desde el millaje inicial (${fmtMiles(s)}).`}
    }

    const last = toMiles(lastKnown)
    if(last!==null && !Number.isNaN(last)){
        if(miles<last) return {warning: `Es menor que el último millaje registrado (${fmtMiles(last)}). Se guarda, pero no cambia el millaje total del vehículo.`}
        if(miles-last>MAX_JUMP_MILES) return {warning:`El millaje registrado es mayor que ${MAX_JUMP_MILES} millas desde el último millaje registrado (${fmtMiles(last)}).`}
    }

    return {}
}
