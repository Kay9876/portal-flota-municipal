import {useState, useEffect,useMemo} from 'react'
import{
    Wrench, Plus, CalendarClock, AlertTriangle, CircleDollarSign, Clock, CheckCircle2,
    AlertCircle, X, Loader2, Paperclip, Phone, Image, FileText, Search, User,
    ArrowRight, Info
} from 'lucide-react'
import { supabase } from '../supabaseClient'
import './addVehicle.css'
import './maintenancePanel.css'
import { categoryLabel, monthStats, OPEN_STATUSES, scheduleToIso, sortRequests, STATUSES, statusInfo, validateCompletion, countByStatus,formatSchedule,isSameDay,timeAgo } from '../utils/maintenanceHelpers'


const BUCKET='maintenance'
const DOC_TYPES=['application/pdf','image/jpeg','image/png','image/webp']

const DOC_LABELS={factura:'Factura',cotizacion:'Cotización',foto:'Foto',otro:'Documento'}
const money=(n)=>{const v = Number(n||0); return '$' + v.toLocaleString('en-US', {minimumFractionDigits: v%1?2:0, maximumFractionDigits: 2})}
const normPlate=(plate)=> (plate||'').replace(/[^a-zA-Z0-9]/g,'').toUpperCase()
const prettyDate=(d)=> d ? new Date(d+ 'T12:00:00').toLocaleDateString('es-PR',{year:'numeric',month:'short',day:'numeric'}) : ''

const STEPS=[
    {key: 'nueva', label: 'Reportada'},
    {key: 'agendada', label: 'Agendada'},
    {key: 'en_taller', label: 'En el taller'},
    {key: 'completada', label: 'Lista'}
]

const stepIndex=(status)=>status==='esperando_piezas'?2:STEPS.findIndex(s=>s.key===status)

const ACTIONS={
    nueva: {primary: 'agendar',secondary:['recibir','cancelar']},
    agendada: {primary: 'recibir',secondary:['reagendar','cancelar']},
    en_taller: {primary: 'completar',secondary:['piezas']},
    esperando_piezas: {primary: 'continuar',secondary:['completar']}
}

const ACTION_LABEL={
    agendar: 'Darle una cita',
    reagendar: 'Cambiar la cita',
    recibir: 'El vehiculo llegó al taller',
    piezas: 'Esperando piezas',
    continuar: 'Llegaron las piezas',
    completar: 'Terminar reparación',
    cancelar: 'Cancelar solicitud'
}

function nextStepText(r, isMechanic){
    if(isMechanic){
        if(r.status==='nueva') return 'Dale una cita, o marquelo como recibido si ya llegó al taller'
        if(r.status==='agendada') return 'Marcar como recibido si ya llegó al taller'
        if(r.status==='en_taller') return 'Marcar como completado si ya terminó la reparación'
        if(r.status==='esperando_piezas') return 'Marcar como completado si ya llegaron las piezas'
    } else{
        if(r.status==='nueva') return 'Esperando que un mecánico le de una cita'
        if(r.status==='agendada') return 'Esperando que un mecánico marque el vehículo como recibido'
        if(r.status==='en_taller') return 'Esperando que un mecánico marque la reparación como completada'
        if(r.status==='esperando_piezas') return 'Esperando que un mecánico marque la reparación como completada'
    }
    if(r.status==='completada') return 'La reparación ha sido completada en la fecha ' + prettyDate(r.end_date) 
    if (r.status==='cancelada') return 'La reparación ha sido cancelada.'
    return ''
}

export default function MaintenancePanel({profile, onReport}){
    const isMechanic=!!(profile?.is_mechanic||profile?.is_admin)
    const [rows,setRows]=useState([])
    const [loading,setLoading]=useState(true)
    const [tab,setTab]=useState('nueva')
    const [query,setQuery]=useState('')
    const [notice,setNotice]=useState({type:'idle',text:''})
    const [scheduling,setScheduling]=useState(null)
    const [completing,setCompleting]=useState(null)
    const [busyId,setBusyId]=useState(null)

    async function load(){
        const since=new Date(Date.now() - 60*24*60*60*1000).toISOString().slice(0,10)
        const {data,error}=await supabase.from('maintenance')
        .select('id,folio,status,priority,category,description,vehicle_usable,created_at,end_date, scheduled_at,start_date,cost,mileage,work_done,reporter_name,reporter_phone,photo_path,vehicles(license_plate,manufacturer,model,departments(name)),maintenance_documents(id,file_path,doc_type)')
        .or(`status.in.(${OPEN_STATUSES.join(',')}),end_date.gte.${since}`)
        .order('created_at', {ascending:false})
    if(error) {setNotice({type:'error',text:error.message})}
    setRows(data||[])
     setLoading(false)
    }

   useEffect(()=>{
    load()
    const channel=supabase.channel('maintenance_panel')
    .on('postgres_changes', {event:'*', schema:'public', table:'maintenance'}, ()=>load())
    .subscribe()
    return ()=>{supabase.removeChannel(channel)}
   },[])

    useEffect(()=>{
        if(notice.type!=='ok') return
        const timer=setTimeout(()=>setNotice({type:'idle',text:''}), 6000)
        return ()=>clearTimeout(timer)
    }, [notice])

    const counts=useMemo(()=>countByStatus(rows), [rows])
    const open=rows.filter(r=>OPEN_STATUSES.includes(r.status))
    const urgent=open.filter(r=>r.priority==='urgente' && ['nueva','agendada'].includes(r.status)).length
    const today=sortRequests(rows.filter(r=>r.status==='agendada' && isSameDay(r.scheduled_at)))
    const month=monthStats(rows)
    const q=normPlate(query)
    const visible=sortRequests(rows.filter(r=>r.status===tab && (!q || normPlate(r.vehicles?.license_plate).includes(q))))

    async function changeStatus(row,patch,okText){
        setBusyId(row.id)
        const {data,error}=await supabase.from('maintenance').update(patch).eq('id', row.id).eq('status', row.status).select('id')
        setBusyId(null)
        if(error){setNotice({type:'error',text:error.message}); return false}
        if(!data?.length){setNotice({type:'error',text:'No se pudo actualizar la solicitud, probablemente ya fue modificada por otro usuario'}); load(); return false}
        setNotice({type:'ok',text:okText})
        load()
        return true
    }

    async function schedule(row, value){
        const iso=scheduleToIso(value)
        if(!iso){setNotice({type:'error',text:'Fecha inválida'}); return}
        const{data: {user}}=await supabase.auth.getUser()
        const ok=await changeStatus(row, {status:'agendada', scheduled_at:iso, assigned_to:user.id}, 'Se agendó la cita para ' + formatSchedule(iso))
        if(ok) setScheduling(null)
    }

    async function openFile(path){
        const {data,error}=await supabase.storage.from(BUCKET).createSignedUrl(path, 300)
        if(error) return setNotice({type:'error',text:error.message})
        window.open(data.signedUrl, '_blank','noopener')
    }

    function action (row,a){
        const plate=row.vehicles?.license_plate
        if(a==='agendar' || a==='reagendar') return setScheduling(row.id)
        if(a==='recibir') return changeStatus(row,{status: 'en_taller'}, `${plate} ha sido marcado como recibido en el taller`)
        if(a==='piezas') return changeStatus(row,{status:'esperando_piezas'}, `${plate} ha sido marcado como esperando piezas`)
        if(a==='continuar') return changeStatus(row,{status:'en_taller'}, `${plate} llegaron las piezas`)
        if(a==='completar') return setCompleting(row)
        if(a==='cancelar') {
            if(!window.confirm(`¿Está seguro que desea cancelar la solicitud #${row.folio}? Esta acción no se puede deshacer.`)) return
            return changeStatus(row,{status:'cancelada'},`Se canceló la solicitud #${row.folio}`)
        }
    }

    return(
        <div className="mp">
        <div className="mp-heading">
            <div>
                <h1><Wrench size={26} /> Mantenimiento</h1>
                <p>{isMechanic ? 'Aqui llegan los reportes de mantenimiento' : 'Aqui puedes gestionar el mantenimiento de los vehiculos'}</p>
                </div>
            <div className="mp-heading-actions">
                <button type="button" className="av-btn av-btn-primary mp-big" onClick={()=>onReport()}><Plus size={18} strokeWidth={2} /> Reportar averia</button>
                </div>
            </div>
        <div className="mp-stats">
            {isMechanic ?(
                <>
                <Stat icon={<Wrench size={20} />} label="Nuevas" value={counts.nueva||0} tone="blue" onClick={()=>setTab('nueva')} />
                <Stat icon={<CalendarClock size={20} />} label="Citas hoy" value={today.length} tone="purple" onClick={()=>setTab('agendada')} />
                <Stat icon={<AlertTriangle size={20} />} label="En taller" value={(counts.en_taller||0) + (counts.esperando_piezas||0)} tone="amber" onClick={()=>setTab('en_taller')} />
                <Stat icon={<CircleDollarSign size={20} />} label="Completadas" value={counts.completada||0} tone="green" onClick={()=>setTab('completada')} />
                </>
            ):(
                <>
                <Stat icon={<Wrench size={20} />} label="Reportadas" value={counts.nueva||0} tone="blue" onClick={()=>setTab('nueva')} />
                <Stat icon={<CalendarClock size={20} />} label="Citas" value={counts.agendada||0} tone="purple" onClick={()=>setTab('agendada')} />
                <Stat icon={<AlertTriangle size={20} />} label="En taller" value={(counts.en_taller||0) + (counts.esperando_piezas||0)} tone="amber" onClick={()=>setTab('en_taller')} />
                <Stat icon={<CircleDollarSign size={20} />} label="Completadas" value={counts.completada||0} tone="green" onClick={()=>setTab('completada')} />
                </>
            )}
            </div>

            {notice.type !=='idle' && (
                <div className={`av-alert ${notice.type==='ok'? 'av-alert-ok':'av-alert-error'} mp-notice`} role="status">
                {notice.type==='ok' ? <CheckCircle2 size={18} /> : <AlertCircle size={18} />} <span>{notice.text}</span>
                <button type="button" className="mp-x" onClick={()=>setNotice({type:'idle',text:''})} aria-label="Cerrar aviso"><X size={16} /></button>
                </div>
            )}

            {isMechanic && today.length>0 && (
                <section className="mp-today">
                <h2><CalendarClock size={18} /> Citas para hoy</h2>
                <ol>
                    {today.map(r=>(
                        <li key={r.id}>
                            <span className="mp-time">{new Date(r.scheduled_at).toLocaleTimeString('es-PR',{hour:'numeric',minute:'2-digit'})}</span>
                            <strong>{r.vehicles?.license_plate}</strong>
                            <span>{r.vehicles?.manufacturer} {r.vehicles?.model}  . {categoryLabel(r.category)}</span>
                        </li>
                    ))}
                </ol>
            </section>
        )
    }

    <div className="mp-toolbar">
        <div className="mp-tabs" role="tablist" aria-label="Pestañas de mantenimiento">
            {STATUSES.filter(s=>s.value!=='cancelada').map(s=>(
                <button key={s.value} type="button" role="tab" aria-selected={tab===s.value} className={`mp-tab ${tab===s.value?'active':''}`} onClick={()=>setTab(s.value)}>
                    {s.label} <span className={`mp-count tone-${s.tone}`}>{counts[s.value]||0}</span>
                </button>
            ))}
        </div>
    <label className="mp-search">
       <Search size={16} aria-hidden="true" />
       <input type="search" placeholder="Buscar tablilla" value={query} onChange={(e)=>setQuery(e.target.value)} aria-label="Buscar por tablilla" />
    </label>
    </div>


    {loading ?(
        <div className="mp-empty"><Loader2 size={20} strokeWidth={2} className="av-spin" /> Cargando...</div>
    ): visible.length===0 ?(
        <div className="mp-empty">
        <Info size={20} />
        {query ? 'No se encontraron resultados para "' + query + '"' : 'No hay solicitudes en esta categoría'}
        </div>
    ):(
        <ul className="mp-list">
            {visible.map(r=>(
                <RequestCard key={r.id} request={r} isMechanic={isMechanic} busy={busyId===r.id} scheduling={scheduling===r.id} onAction={(a)=>action(r,a)}
                onCancelSchedule={()=>setScheduling(null)} onSchedule={(value)=>schedule(r,value)} onOpenFile={openFile}/>
            ))}
        </ul>
    )}

    
    {completing && (
        <CompleteDialog row={completing} onClose={()=>setCompleting(null)}
        onDone={(text)=>{setCompleting(null); setNotice({type:'ok',text}); load()}} />
    )}
    </div>
    )}

    function RequestCard({request, isMechanic, busy, scheduling, onAction, onCancelSchedule, onSchedule, onOpenFile}){
        const status=statusInfo(request.status)
        const isOpen=OPEN_STATUSES.includes(request.status)
        const actions=isMechanic ? ACTIONS[request.status] : null
        const idx = stepIndex(request.status)
        const docs=request.maintenance_documents||[]

        return (
            <li className={`mp-card ${request.priority==='urgente' && isOpen ? 'urgent' : ''}`}>
                <div className="mp-card-top">
                    <span className="mp-folio">#{request.folio}</span>
                    <span className={`mp-chip tone-${status.tone}`}>{status.one}</span>
                    {isOpen && request.vehicle_usable===false && <span className="mp-chip tone-red"><AlertTriangle size={12} /> Vehículo no utilizable</span>}
                    {isOpen && request.priority==='urgente' && request.vehicle_usable!==false && <span className="mp-chip tone-red"><AlertTriangle size={12} /> Prioridad urgente</span>}
                    <span className="mp-ago">{timeAgo(request.created_at)}</span>
                </div>

                <div className="mp-vehicle">
                    <strong>{request.vehicles?.license_plate}</strong>
                    <span>{request.vehicles?.manufacturer} {request.vehicles?.model}  . {request.vehicles?.departments?.name || 'Sin departamento'}</span>
                </div>

                <p className="mp-desc"><span className="mp-cat">{categoryLabel(request.category)}</span> {request.description}</p>

                {request.status!== 'cancelada' && (
                    <ol className="mp-steps" aria-label="Progreso de la solicitud">
                        {STEPS.map((s,i)=>(
                            <li key={s.key} className={i<idx?'done':i===idx?'current':''}>
                                <span className="mp-dot">{i<idx?<CheckCircle2 size={14} />:i+1}</span>
                                <span className="mp-step-label">{i===2 && request.status==='esperando_piezas' ? 'Esperando piezas' : s.label}</span>
                            </li>
                        ))}
                    </ol>
                )}

                <p className="mp-next"><ArrowRight size={16} /> {nextStepText(request, isMechanic)}</p>

                <div className="mp-meta">
                    {request.reporter_name && <span><User size={14} /> {request.reporter_name}</span>}
                    {request.reporter_phone && <a href={`tel:${request.reporter_phone}`}><Phone size={14} /> {request.reporter_phone}</a>}
                    {request.start_date && ['en_taller','esperando_piezas'].includes(request.status) && <span><Clock size={14} /> En el taller desde {prettyDate(request.start_date)}</span>}
                    {request.status==='completada' && <span><CircleDollarSign size={14} /> Costo: {money(request.cost)}</span>}
                    {request.status==='completada' && request.mileage!=null && <span> Millaje: {Number(request.mileage).toLocaleString('en-US')}</span>}
                    {request.photo_path && <button type="button" className="mp-link" onClick={()=>onOpenFile(request.photo_path)}><Image size={14} /> Ver foto del reporte</button>}
                    {docs.map(d=><button key={d.id} type="button" className="mp-link" onClick={()=>onOpenFile(d.file_path)}><FileText size={14} /> Ver {DOC_LABELS[d.doc_type]||'documento'}</button>)}
                </div>
            
            {request.status==='completada' && request.work_done && <p className="mp-done"><CheckCircle2 size={16} /> {request.work_done}</p>}

            {isMechanic && scheduling && (
                <ScheduleBox row={request} busy={busy} onCancel={onCancelSchedule} onSave={onSchedule} />
            )}

            {actions && !scheduling && (
                <div className="mp-actions">
                    <button type="button" className="av-btn av-btn-primary mp-big" disabled={busy} onClick={()=>onAction(actions.primary)}> {busy ? <Loader2 size={16} className="av-spin" /> : ACTION_LABEL[actions.primary]}</button>
                    {actions.secondary.map(a=>(
                        <button key={a} type="button" disabled={busy}
                        className={`av-btn ${a==='cancelar'?'mp-btn-quiet':'av-btn-secondary'}`} onClick={()=>onAction(a)}>{ACTION_LABEL[a]}</button>
                    ))}
                </div>
            )}

            </li>
        )
    }

    function Stat({icon,label,value,note,tone, noteTone='muted',onClick}){
        return(
            <button type="button" className="mp-stat" onClick={onClick}>
                <span className={`mp-stat-icon tone-${tone}`}>{icon}</span>
                <span className="mp-stat-text">
                    <span className="mp-stat-label">{label}</span>
                    <span className="mp-stat-value">{value}</span>
                    <span className={`mp-stat-note ${noteTone}`}>{note}</span>
                </span>
            </button>
        )
    }

    function ScheduleBox({row, busy, onCancel, onSave}){
        const initial=row.scheduled_at 
        ? new Date(new Date(row.scheduled_at).getTime() - new Date().getTimezoneOffset()*60000).toISOString().slice(0,16)
        : ''
        const [value,setValue]=useState(initial)
        return(
            <div className="mp-schedule">
                <label htmlFor={`sch-${row.id}`}>Fecha y hora de la cita</label>
                <div className="mp-schedule-row">
                    <input id={`sch-${row.id}`} type="datetime-local" value={value} onChange={(e)=>setValue(e.target.value)}/>
                    <button type="button" className="av-btn av-btn-primary" disabled={busy} onClick={()=>onSave(value)}>
                        {busy ? <Loader2 size={16} className="av-spin" /> : 'Guardar cita'}</button>
                    <button type="button" className="av-btn av-btn-secondary" onClick={onCancel}>Cancelar</button>
                </div>
            </div>
        )
    }

    function CompleteDialog({row, onClose, onDone}){
        const [f,setF]=useState({work_done:'', cost:'', mileage:''})
        const [files,setFiles]=useState([])
        const [docType,setDocType]=useState('factura')
        const [submitted,setSubmitted]=useState(false)
        const [error,setError]=useState(null)
        const [saving,setSaving]=useState(false)
        const errors=validateCompletion(f)
        const set=(k)=>(e)=>setF(x=>({...x,[k]:e.target.value}))

        async function save(e){
            e.preventDefault()
            setSubmitted(true)
            if(Object.keys(errors).length>0) return
            const bad=files.find(file=>!DOC_TYPES.includes(file.type) || file.size>10*1024*1024)
            if(bad) return setError('Uno de los archivos no es válido (tipo o tamaño)')
                setSaving(true)
                setError('')
            for (const file of files){
                const extension=file.name.split('.').pop().toLowerCase()
                const path=`documentos/${row.id}/${crypto.randomUUID()}.${extension}`
                const up=await supabase.storage.from(BUCKET).upload(path, file, {contentType: file.type})
                if(up.error) {setError('Error subiendo archivo: ' + up.error.message); setSaving(false); return}
                const ins=await supabase.from('maintenance_documents').insert({maintenance_id:row.id, file_path: path, doc_type: docType})
                if(ins.error) {setError('Error guardando registro de archivo: ' + ins.error.message); setSaving(false); return}

            }

            const {data, error:upErr}=await supabase.from('maintenance').update({status:'completada', work_done:f.work_done.trim(),
                cost: Number(f.cost), mileage: f.mileage==='' ? null: Number(f.mileage)
            }).eq('id', row.id).eq('status', row.status).select('id')

            setSaving(false)

            if(upErr) return setError('Error guardando cambios: ' + upErr.message)
            if(!data?.length) return setError('No se pudo completar la solicitud, probablemente ya fue modificada por otro usuario')
            onDone('Se completó la solicitud #' + row.folio)
        }

        return(
            <div className="mp-overlay" role="dialog" aria-modal="true" aria-labelledby="complete-title" onClick={onClose}>
                <form className="mp-dialog" onSubmit={save} onClick={e=>e.stopPropagation()} noValidate>
                    <div className="mp-dialog-head">
                        <h2 id="complete-title">Completar solicitud #{row.folio}</h2>
                        <button type="button" className="mp-x" onClick={onClose} aria-label="Cerrar"><X size={16} /></button>
                    </div>
                    <p className="mp-dialog-sub"><strong>{row.vehicles?.license_plate}</strong> . {row.vehicles?.manufacturer} {row.vehicles?.model} . {categoryLabel(row.category)} . #{row.folio}</p>

                    <div className={`av-field ${submitted && errors.work_done ? 'has-error' : ''}`}>
                        <label htmlFor="work_done"> 1. Que se arreglo? </label>
                        <textarea id="work_done" value={f.work_done} onChange={set('work_done')} placeholder="Ej. Cambio de frenos, aceite y filtro"/>
                        {submitted && errors.work_done && <div className="av-error">{errors.work_done}</div>}
            </div>

            <div className="av-row">
                <div className={`av-field ${submitted && errors.cost ? 'has-error' : ''}`}>
                    <label htmlFor="cost">2. Costo de la reparación</label>
                    <input id="cost" type="number" inputMode="decimal" min="0" step="0.01" value={f.cost} onChange={set('cost')} placeholder="0.00"/>
                    <small className="mp-note">Ingrese el costo total de la reparación, incluyendo piezas y mano de obra</small>
                    {submitted && errors.cost && <div className="av-error">{errors.cost}</div>}
                </div>
                <div className={`av-field ${submitted && errors.mileage ? 'has-error' : ''}`}>
                    <label htmlFor="mileage">3. Millaje</label>
                    <input id="mileage" type="number" inputMode="numeric" min="0" value={f.mileage} onChange={set('mileage')}/>
                    <small className="mp-note">Ingrese el millaje actual del vehículo</small>
                    {submitted && errors.mileage && <div className="av-error">{errors.mileage}</div>}
                </div>
            </div>

            <div className="av-field">
                <label htmlFor="docs"><Paperclip size={14} /> Factura o documentos (opcional)</label>
                <div className="mp-docs">
                    <select value={docType} onChange={(e)=>setDocType(e.target.value)} aria-label="Tipo de documento">
                        <option value="factura">Factura</option>
                        <option value="cotizacion">Cotización</option>
                        <option value="foto">Foto</option>
                        <option value="otro">Otro</option>
                    </select>
                    <input id="docs" type="file" multiple accept={DOC_TYPES.join(',')} onChange={(e)=>setFiles(Array.from(e.target.files))} />
                </div>
                <small className="mp-hint">Se pueden subir archivos PDF o imágenes (JPG, PNG, WEBP) de hasta 10MB cada uno</small>
                {files.length>0 && <p className="mp-files">Archivos seleccionados: {files.map(f=>f.name).join(', ')}</p>}
            </div>

            {error && <div className="av-alert av-alert-error"><AlertCircle size={16} /> {error}</div>}

            <div className="av-actions">
                <button type="submit" className="av-btn av-btn-primary mp-big" disabled={saving}>
                    {saving ?<> <Loader2 size={16} className="av-spin" /> Guardando...</> : <><CheckCircle2 size={18} /> Terminar reparación</>}
                    </button>
                <button type="button" className="av-btn av-btn-secondary" onClick={onClose} disabled={saving}>Cancelar</button>
                </div>
                </form>
                </div>
            
        )
}

