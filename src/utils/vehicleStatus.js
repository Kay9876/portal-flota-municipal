export const VEHICLE_STATUS = {
  activo: {label : 'Activo', pill: 'vv-pill-on'},
  en_mantenimiento: {label : 'En mantenimiento', pill: 'vv-pill-maint'},
  fuera_de_servicio: {label : 'Fuera de servicio', pill: 'vv-pill-off'},
  decomisado: {label : 'Decomisado', pill: 'vv-pill-gone'},
}

export const STATUS_FILTERS = [
    {key: 'flota', label: 'Flota actual'},
    {key: 'activo', label: 'Activos'},
    {key: 'en_mantenimiento', label: 'En mantenimiento'},
    {key: 'fuera_de_servicio', label: 'Fuera de servicio'},
    {key: 'decomisado', label: 'Decomisado'},
    {key: 'todos', label: 'Todos'},
]

export function statusOf(vehicle){
    if(vehicle && VEHICLE_STATUS[vehicle.status]) 
        return vehicle.status
    return vehicle?.is_active===false ? 'fuera_de_servicio' : 'activo'
}

export function matchesStatusFilter(vehicle, filter){
    const status=statusOf(vehicle)
    if(filter==='todos') return true
    if(filter==='flota') return status!=='decomisado'
    return status===filter
}

export function countByStatus(vehicles){
    const counts={activo:0,en_mantenimiento:0,fuera_de_servicio:0,decomisado:0}
    for (const v of vehicles || []) {
        counts[statusOf(v)]++
    }
    return counts
}

export const OPEN_MAINTENANCE = ['nueva','agendada','en_taller', 'esperando_piezas']

const MAINTENANCE_LABEL={  
    nueva: 'Solicitud nueva',
    agendada: 'Cita Agendada',
    en_taller: 'En el taller',
    esperando_piezas: 'Esperando piezas',
}

export function shortDate(value){
    if(!value) return ''
    const s=String(value)
    const d= new Date(/^\d{4}-\d{2}-\d{2}$/.test(s) ? `${s}T12:00:00` : s)
    if(Number.isNaN(d.getTime())) return ''
    return d.toLocaleDateString('es-PR', {day: 'numeric', month: 'short', timeZone: 'America/Puerto_Rico'})
}

export function maintenanceSummary(maint){
    if(!maint) return ''
    const parts=[`${maint.folio ? `#${maint.folio} · ` : ''}${MAINTENANCE_LABEL[maint.status] || maint.status}`]

    if(maint.status==='agendada' && maint.scheduled_at) parts[0] += ` para el ${shortDate(maint.scheduled_at)}`
    if((maint.status==='en_taller' || maint.status==='esperando_piezas') && maint.start_date) parts[0] += ` desde ${shortDate(maint.start_date)}`
    if(maint.category) parts.push(maint.category)
    return parts.join(' · ')
}