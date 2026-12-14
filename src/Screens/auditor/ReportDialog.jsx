import { useRef, useState } from 'react'
import { pdf, Document, Page, Text, View, Svg, Rect, Line, Path, Circle, StyleSheet } from '@react-pdf/renderer'
import { supabase } from '../../supabaseClient'
import './ReportDialog.css'

const money = n => new Intl.NumberFormat('es-PR', {style:'currency',currency:'USD'}).format(Number(n)||0)
const val = n => n == null ? '—' : String(n)
const palette = ['#24658c','#42a5a0','#e2a65a','#7e72ac','#ca7776','#83a85e','#5c8fbd','#d2b75e']
const styles = StyleSheet.create({page:{padding:36,paddingBottom:50,fontSize:10,fontFamily:'Helvetica',color:'#23365f'},title:{fontSize:20,marginBottom:12},heading:{fontSize:14,marginBottom:8},note:{fontSize:9,marginBottom:10},row:{flexDirection:'row',borderBottomWidth:0.5,borderBottomColor:'#ccd6df',paddingVertical:5},cell:{flex:1,paddingHorizontal:3,fontSize:8},head:{backgroundColor:'#e6eef4'},footer:{position:'absolute',bottom:24,left:36,right:36,fontSize:9,color:'#536780'}})
const options = [
 ['fleet','Departamentos','Participación de cada departamento en la flota','auditor_departments'],
 ['fuelPie','Combustible','Distribución de gastos de combustible','auditor_fuel_departments'],
 ['fuelBar','Combustible','Gasto mensual · período seleccionado','auditor_fuel_v2'],
 ['fuelLine','Combustible','Tendencia mensual de gastos de combustible','auditor_fuel_v2'],
 ['sd','Combustible','Desviación estándar · últimos 12 meses','auditor_fuel_v2'],
 ['fuelVehicles','Combustible','Vehículos con mayor gasto de combustible','auditor_fuel_top_vehicles'],
 ['loans','Registro de llaves','Préstamos de llaves por mes','auditor_keys'],
 ['control','Registro de llaves','Préstamos con devolución desconocida o sin firma por mes','auditor_keys'],
 ['keyDept','Registro de llaves','Préstamos de llaves por departamento','auditor_keys'],
 ['keyVehicles','Registro de llaves','Uso de llaves por vehículo','auditor_keys_usage'],
 ['drivers','Registro de llaves','Uso de llaves por conductor','auditor_keys_usage'],
 ['status','Mantenimiento','Estado de solicitudes de mantenimiento','auditor_maintenance_status'],
 ['costSummary','Mantenimiento','Resumen de costos de mantenimiento','auditor_maintenance_costs'],
 ['costLine','Mantenimiento','Gasto de mantenimiento por mes','auditor_maintenance_costs'],
 ['costVehicles','Mantenimiento','Vehículos con mayor gasto de mantenimiento','auditor_maintenance_costs'],
 ['replacement','Candidatos a reemplazo','Vehículos candidatos a revisión para reemplazo','auditor_decommission_candidates'],
]
const name = v => [v.manufacturer,v.model,v.year].filter(Boolean).join(' ') || `Vehículo ${v.id}`
const table = (headers, rows, chart, note='') => ({headers,rows,chart,note})
const series = (rows, label, value) => (rows||[]).map(r=>({label:String(r[label]??'Sin departamento'),value:Number(r[value])||0}))
function section(id,d,f){
 const pie = (items,format=val,note='') => {const total=items.reduce((s,r)=>s+r.value,0);return table(['Categoría','Total','Porcentaje'],items.map(r=>[r.label,format(r.value),total?(r.value/total*100).toFixed(1)+'%':'0%']),{type:'pie',items},note)}
 const trend = (items,type='line',format=money,threshold=null,note='')=>table(['Período / categoría','Total'],items.map(r=>[r.label,format(r.value)]),{type,items,threshold},note)
 switch(id){
 case 'fleet':return pie(series(d,'name','count'),val,'Vehículos asignados, no frecuencia de uso.')
 case 'fuelPie':return pie(series(d,'name','total'),money,'Solo fechas; departamento actual del vehículo.')
 case 'fuelBar':case 'fuelLine':return trend(series(d.fuel_period,'month','total'),id==='fuelBar'?'bar':'line',money,f.fuelLimit)
 case 'sd':{const mu=Number(d.fuel_mean)||0,sd=Math.sqrt(Math.max(0,Number(d.fuel_variance)||0));return table(['Intervalo','Inferior','Superior'],[1,2,3].map((n,i)=>[`${n} desviaciones (${['68%','95%','99.7%'][i]})`,money(mu-n*sd),money(mu+n*sd)]),sd?{type:'line',items:Array.from({length:81},(_,i)=>({label:'',value:Math.exp(-0.5*((i-40)/10)**2)}))}:null,`Promedio: ${money(mu)}. Desviación estándar: ${money(sd)}. Últimos 12 meses, incluidos meses sin registros. Curva normal teórica, no distribución observada.`)}
 case 'fuelVehicles':return table(['Vehículo','Placa','Departamento','Gasto total'],(d||[]).map(v=>[name(v),v.plate,v.department,money(v.total)]),{type:'bar',items:(d||[]).map(v=>({label:String(v.plate||'').trim(),value:Number(v.total)||0}))},'Gasto total de combustible por vehículo en el período seleccionado.')
 case 'loans':return trend(series(d.loans_by_month,'month','total'),'line',val)
 case 'control':{const rows=d.control_by_month||[];return table(['Mes','Devolución desconocida','Sin firma'],rows.map(r=>[r.month,r.unknown_return,r.no_signature]),{type:'line',items:series(rows,'month','unknown_return'),second:series(rows,'month','no_signature')},'Azul: devolución desconocida. Naranja: sin firma. Un préstamo puede contar en ambas líneas.')}
 case 'keyDept':return trend(series(d.by_department,'name','total'),'bar',val)
 case 'keyVehicles':return table(['Vehículo','Tablilla','Departamento','Préstamos','Horas','Promedio','Dev. desc.','Sin firma','Último'],(d.vehicles||[]).map(v=>[name(v),v.plate,v.department,v.loans,v.total_hours,v.avg_hours,v.unknown_return,v.no_signature,v.last_loan]))
 case 'drivers':return table(['Conductor','Préstamos','Vehículos','Horas','Promedio','Dev. desc.','Sin firma','Último'],(d.drivers||[]).map(v=>[v.driver,v.loans,v.vehicles,v.total_hours,v.avg_hours,v.unknown_return,v.no_signature,v.last_loan]))
 case 'status':return pie(series(d,'label','count'),val,'Estado actual de solicitudes creadas en el intervalo. Cerrada incluye completadas y canceladas.')
 case 'costSummary':{const s=d.summary||{};return table(['Indicador','Valor'],[['Gasto total',money(s.total_cost)],['Solicitudes completadas',s.requests],['Vehículos atendidos',s.vehicles],['Gasto promedio',s.avg_cost==null?'—':money(s.avg_cost)],['Días promedio en taller',s.avg_days]])}
 case 'costLine':return trend(series(d.cost_by_month,'month','total_cost'),'line',money,f.maintenanceLimit,'Solicitudes completadas, por mes de finalización.')
 case 'costVehicles':return table(['Vehículo','Placa','Departamento','Solicitudes','Gasto total','Costo promedio','Último servicio'],(d.vehicles||[]).map(v=>[name(v),v.plate,v.department,v.requests,money(v.total_cost),money(v.avg_cost),v.last_service]))
 case 'replacement':return table(['Vehículo','Departamento','Edad','Millaje','Última salida','Incidentes','Estado','Puntos'],(d.candidates||[]).map(v=>[name(v),v.department,v.age_years,v.mileage,v.last_trip,v.incidents,v.is_active===false?'Inactivo':'Activo',`${v.score}/5`]),null,`Se muestran ${d.candidates?.length||0} de ${d.with_points} vehículos con puntos, de ${d.total_vehicles} en total. Sin salidas: ${d.without_trips}; sin millaje: ${d.without_mileage}. Lista para revisión, no decisión de baja.`)
 }
}
function Graphic({chart:c}){
 if(!c?.items?.length)return null
 const a=c.items,w=660,h=155,max=Math.max(1,c.threshold||0,...a.map(r=>r.value),...(c.second||[]).map(r=>r.value));const x=i=>20+i*620/Math.max(1,a.length-1),y=v=>140-v/max*125
 if(c.type==='pie'){const total=a.reduce((s,r)=>s+r.value,0);if(total<=0)return null;let angle=-Math.PI/2;return <Svg width={w} height={h} viewBox={`0 0 ${w} ${h}`}>{a.map((r,i)=>{if(r.value<=0)return null;const start=angle;angle+=r.value/total*2*Math.PI;const p=t=>`${330+68*Math.cos(t)} ${77+68*Math.sin(t)}`;const path=r.value===total?`M ${p(start)} A 68 68 0 1 1 ${p(start+Math.PI)} A 68 68 0 1 1 ${p(start)} Z`:`M 330 77 L ${p(start)} A 68 68 0 ${angle-start>Math.PI?1:0} 1 ${p(angle)} Z`;return <Path key={i} d={path} fill={palette[i%palette.length]}/>})}</Svg>}
 return <Svg width={w} height={h} viewBox={`0 0 ${w} ${h}`}><Line x1={15} y1={140} x2={645} y2={140} stroke="#9caebc"/>{[0,.5,1].map(t=><Text key={t} x={15} y={y(max*t)-3} fontSize={8} fill="#536780">{(max*t).toFixed(max<2?2:0)}</Text>)}{a.length<=24&&a.map((r,i)=><Text key={i} x={c.type==='bar'?20+(i+.5)*620/a.length:x(i)} y={153} fontSize={7} textAnchor="middle" fill="#536780">{r.label.slice(0,7)}</Text>)}{c.threshold!=null&&<Line x1={15} x2={645} y1={y(c.threshold)} y2={y(c.threshold)} stroke="#c15b48" strokeDasharray="5 4"/>}{c.type==='bar'?a.map((r,i)=><Rect key={i} x={20+i*620/a.length} y={y(r.value)} width={Math.max(1,620/a.length-3)} height={Math.max(0,140-y(r.value))} fill={c.threshold!=null&&r.value>c.threshold?'#c15b48':palette[0]}/>):[a,c.second].filter(Boolean).map((items,j)=><Path key={j} d={items.map((r,i)=>`${i?'L':'M'} ${x(i)} ${y(r.value)}`).join(' ')} stroke={j?palette[2]:palette[0]} strokeWidth={2} fill="none"/>)}{c.type!=='bar'&&[a,c.second].filter(Boolean).map((items,j)=>items.length===1?<Circle key={j} cx={x(0)} cy={y(items[0].value)} r={3} fill={j?palette[2]:palette[0]}/>:null)}</Svg>
}
function Report({sections,scope}){return <Document title="Reporte del Panel Analítico">{sections.map(s=><Page key={s.id} size="A4" orientation="landscape" style={styles.page}><Text style={styles.title}>Reporte del Panel Analítico</Text><Text style={styles.note}>{scope} · {new Date().toLocaleString('es-PR')}</Text><Text style={styles.heading}>{s.title}</Text><Text style={styles.note}>{s.filters}</Text>{s.note&&<Text style={styles.note}>{s.note}</Text>}<Graphic chart={s.chart}/><View style={[styles.row,styles.head]}>{s.headers.map((h,i)=><Text key={i} style={styles.cell}>{h}</Text>)}</View>{s.rows.length?s.rows.map((r,i)=><View key={i} style={styles.row} wrap={false}>{r.map((v,j)=><Text key={j} style={[styles.cell,s.chart?.type==='pie'&&j===0?{color:palette[i%palette.length]}:{}]}>{val(v)}</Text>)}</View>):<Text>No hay datos para mostrar.</Text>}<Text fixed style={styles.footer} render={({pageNumber,totalPages})=>`Portal de Flota Municipal · Página ${pageNumber} de ${totalPages}`}/></Page>)}</Document>}
export default function ReportDialog({isGlobalViewer,filters:f}){
 const dialog=useRef(null), lock=useRef(false);const [selected,setSelected]=useState([]),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[failed,setFailed]=useState(false)
 const available=options
 async function send(){if(lock.current||!selected.length)return;lock.current=true;setBusy(true);setMessage('');setFailed(false)
 try{const {data:{user},error:authError}=await supabase.auth.getUser();if(authError||!user?.email)throw new Error('No se pudo verificar la cuenta.')
 const range=(start,end)=>{if(!start||!end||start>end||end>new Date().toLocaleDateString('sv-SE'))throw new Error('Revisa las fechas seleccionadas.');return {p_start:start,p_end:end}}
const args=rpc=>{switch(rpc){case 'auditor_departments':return {};case 'auditor_fuel_departments':return range(f.fuelStart,f.fuelEnd);case 'auditor_fuel_v2':return {...range(f.fuelStart,f.fuelEnd),p_department_id:isGlobalViewer&&f.fuelDepartment!=='all'?Number(f.fuelDepartment):null,p_top:f.fuelTop==='all'?null:Number(f.fuelTop)};case 'auditor_fuel_top_vehicles':return {...range(f.fuelStart,f.fuelEnd),p_department_id:isGlobalViewer&&f.fuelDepartment!=='all'?Number(f.fuelDepartment):null,p_top:Number(f.fuelVehiclesTop)};case 'auditor_keys':return range(f.keyStart,f.keyEnd);case 'auditor_keys_usage':return {...range(f.keyStart,f.keyEnd),p_top:Number(f.usageTop)};case 'auditor_maintenance_status':return range(f.maintenanceStart,f.maintenanceEnd);case 'auditor_maintenance_costs':return {...range(f.maintenanceStart,f.maintenanceEnd),p_top:Number(f.costTop)};default:return {p_age_years:Math.trunc(Number(f.decAge)),p_idle_days:Math.trunc(Number(f.decIdle)),p_mileage:Math.trunc(Number(f.decMileage)),p_top:Number(f.decTop)}}}
 const chosen=available.filter(o=>selected.includes(o[0]))
 const rpcs=[...new Set(chosen.map(o=>o[3]))]
 const cache=new Map(await Promise.all(rpcs.map(async rpc=>{const {data,error}=await supabase.rpc(rpc,args(rpc));if(error)throw new Error(`Error al generar ${rpc}: ${error.message}`);return [rpc,data]})))
 const sections=[]; for(const [id,group,title,rpc] of chosen){const params=args(rpc);const labels =Object.entries(params).map(([k,v])=>`${({p_start:'Desde',p_end:'Hasta',p_department_id:'Departamento (ID)',p_top:'Top', p_age_years:'Edad mínima',p_idle_days:'Días sin salidas',p_mileage:'Millaje'})[k]||k}: ${v??'Todos / ámbito autorizado'}`); if(['fuelBar','fuelLine'].includes(id))labels.push(`Límite: ${money(f.fuelLimit)}`); if(['costLine'].includes(id))labels.push(`Límite: ${money(f.maintenanceLimit)}`); sections.push({id, title: `${group} · ${title}`, filters: labels.join(' | ') || 'Sin filtros de fecha', ...section(id,cache.get(rpc),f)})}
 const blob=await pdf(<Report sections={sections} scope={isGlobalViewer?'Visor global':'Departamento asignado'}/>).toBlob();if(blob.size>4*1024*1024)throw new Error('El reporte supera 4 MB. Selecciona menos estadísticas.')
 const body=new FormData();body.append('report',blob,'reporte-analitico.pdf');const {data,error}=await supabase.functions.invoke('send-analytical-report',{body});if(error){let detail;try{detail=await error.context?.json()}catch{}throw new Error(detail?.error||error.message)}if(!data?.id)throw new Error('No se confirmó el envío.');setMessage('Reporte enviado al correo de tu cuenta.');setSelected([])
 }catch(e){setFailed(true);setMessage(e.message||'No se pudo generar el reporte.')}finally{lock.current=false;setBusy(false)}}
 return <><button type="button" className="aud-report-button" onClick={()=>{setMessage('');setSelected([]);dialog.current.showModal()}}>Generar Reporte</button><dialog ref={dialog} className="aud-report-dialog" onCancel={e=>{if(busy)e.preventDefault()}}><h2>Generar Reporte</h2><p>Selecciona las estadísticas. Se utilizarán los filtros actuales y se enviará el PDF al correo de tu cuenta.</p><fieldset disabled={busy}><legend>Estadísticas disponibles</legend><button type="button" onClick={()=>setSelected(selected.length===available.length?[]:available.map(o=>o[0]))}>{selected.length===available.length?'Deseleccionar todo':'Seleccionar todo'}</button>{[...new Set(available.map(o=>o[1]))].map(group=><div key={group}><h3>{group}</h3>{available.filter(o=>o[1]===group).map(([id,,title])=><label key={id}><input type="checkbox" checked={selected.includes(id)} onChange={e=>setSelected(old=>e.target.checked?[...old,id]:old.filter(x=>x!==id))}/>{title}</label>)}</div>)}</fieldset>{message&&<p role={failed?'alert':'status'}>{message}</p>}<div className="aud-report-actions"><button type="button" disabled={busy} onClick={()=>dialog.current.close()}>Cerrar</button><button type="button" className="aud-report-button" disabled={busy||!selected.length} onClick={send}>{busy?'Generando y enviando…':'Generar y enviar PDF'}</button></div></dialog></>
}
