
 // Aqui se exhibe la información de un vehiculo específico seleccionado en la
 // página de viewVehicles

import { useEffect, useState } from 'react'
import { supabase } from '../supabaseClient'
import VehicleGeneralTab from './viewVehicleGeneralTab'
import DecommissionControl from './decommissionControl'
import {VEHICLE_STATUS, shortDate, statusOf} from '../utils/vehicleStatus'
import './viewVehicleInfo.css'
import {exportTablePdf} from '../utils/exportPdf'

const PHOTO_BUCKET = 'vehicle-photos'
const dateText = (value) => (value ? shortDate(value) : '—')
const timeText=(iso) =>
  iso
? new Date(iso).toLocaleString('es-PR', { timeZone: 'America/Puerto_Rico', day: 'numeric' , month: 'short', hour: 'numeric',minute: '2-digit' })
: '—'

const milesText=(n) => (n!=null ? Number(n).toLocaleString('en-US') : '—')
const moneyText=(n) => (n!=null ? Number(n).toLocaleString('en-US', { style: 'currency', currency: 'USD' }) : '—')
const MAINTENANCE_STATUS={
  nueva:'Nueva', agendada:'Agendada', en_taller:'En el taller',
  esperando_piezas:'Esperando piezas', completada:'Completada', cancelada:'Cancelada'
}

const KEY_SOURCE={kiosk: 'Kiosco', manual:'Manual', papel:'Hoja escaneada'}
export default function ViewVehicleInfo({ vehicleId, onBack }) {
  const [vehicle, setVehicle] = useState(null)
  
  const [reloadKey, setReloadKey] = useState(0)
  const [photoUrl, setPhotoUrl] = useState('')
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [activeTab, setActiveTab] = useState('General')

  const [dailyRecords, setDailyRecords] = useState([])
  const [dailyLoading, setDailyLoading] = useState(false)
  const [dailyError, setDailyError] = useState('')
  const [openDocError, setOpenDocError] = useState('')


  const [fuelRecords, setFuelRecords] = useState([])
  const [fuelLoading, setFuelLoading] = useState(false)
  const [fuelError, setFuelError] = useState('')

  const [maintenanceRecords, setMaintenanceRecords] = useState([])
  const [maintenanceLoading, setMaintenanceLoading] = useState(false)
  const [maintenanceError, setMaintenanceError] = useState('')

  const [keyRecords, setKeyRecords] = useState([])
  const [keyLoading, setKeyLoading] = useState(false)
  const [keyError, setKeyError] = useState('')

  const [documents, setDocuments] = useState([])
  const [documentsLoading, setDocumentsLoading] = useState(false)
  const [documentsError, setDocumentsError] = useState('')

  const [incidents, setIncidents] = useState([])
  const [incidentsLoading, setIncidentsLoading] = useState(false)
  const [incidentsError, setIncidentsError] = useState('')

  useEffect(() => {
    let cancelled = false

    async function loadVehicle() {
      setLoading(true)
      setError('')
      setVehicle(null)
      setPhotoUrl('')

      const { data, error } = await supabase
        .from('vehicles')
        .select(`
          id,
          manufacturer,
          model,
          year,
          license_plate,
          is_active,
          status,
          decommissioned_at,
          decommission_reason,
          image_path,
          department_id,
          vin,
          total_mileage,
          vehicle_price,
          purchase_date,
          departments(name)
        `)
        .eq('id', vehicleId)
        .single()

      if (cancelled) return

      if (error) {
        setError('No se pudo cargar la información del vehículo.')
        setLoading(false)
        return
      }

      setVehicle(data)

      if (data.image_path) {
        const { data: photo, error: photoError } = await supabase.storage
          .from(PHOTO_BUCKET)
          .createSignedUrl(data.image_path, 3600)

        if (!cancelled && !photoError) {
          setPhotoUrl(photo.signedUrl)
        }
      }

      if (!cancelled) setLoading(false)
    }

    loadVehicle()

    return () => {
      cancelled = true
    }
  }, [vehicleId, reloadKey])


useEffect(() => {
  if (activeTab !== 'Registros Diarios') return

  let cancelled = false

  async function loadDailyRecords() {
    setDailyLoading(true)
    setDailyError('')

    const { data, error } = await supabase
      .from('daily_register')
      .select(`
        id,
        departure_date,
        driver_name,
        user_department,
        destination,
        departure_time,
        departure_mileage,
        arrival_time,
        arrival_mileage,
        has_signature
      `)
      .eq('vehicle_id', vehicleId)
      .order('departure_date', { ascending: false })

    if (cancelled) return

    if (error) {
      setDailyError('No se pudieron cargar los registros diarios.')
    } else {
      setDailyRecords(data || [])
    }

    setDailyLoading(false)
  }

  loadDailyRecords()

  return () => {
    cancelled = true
  }
}, [activeTab, vehicleId])


useEffect(() => {
  if (activeTab !== 'Combustible') return

  let cancelled = false

  async function loadFuelRecords() {
    setFuelLoading(true)
    setFuelError('')

    const { data, error } = await supabase
      .from('fuel_register')
      .select(`
        id,
        control_number,
        dispatch_date,
        liters,
        amount_dispatched,
        fuel_type,
        supplier_name,
        requester_name,
        mileage
      `)
      .eq('vehicle_id', vehicleId)
      .order('dispatch_date', { ascending: false })

      

    if (cancelled) return

    if (error) {
      setFuelError('No se pudieron cargar los registros de combustible.')
    } else {
      setFuelRecords(data || [])
    }

    setFuelLoading(false)
  }

  loadFuelRecords()

  return () => {
    cancelled = true
  }
}, [activeTab, vehicleId])

useEffect(() => {
  if (activeTab !== 'Mantenimiento') return

  let cancelled = false

  async function loadMaintenanceRecords() {
    setMaintenanceLoading(true)
    setMaintenanceError('')

    const { data, error } = await supabase
      .from('maintenance')
      .select(`
        id,
        folio,
        status,
        category,
        description,
        created_at,
        start_date,
        end_date,
        cost,
        work_done
      `)
      .eq('vehicle_id', vehicleId)
      .order('created_at', { ascending: false })


    if (cancelled) return

    if (error) {
      setMaintenanceError('No se pudieron cargar los registros de mantenimiento.')
    } else {
      setMaintenanceRecords(data || [])
    }

    setMaintenanceLoading(false)
  }

  loadMaintenanceRecords()

  return () => {
    cancelled = true
  }
}, [activeTab, vehicleId])


useEffect(() => {
  if (activeTab !== 'Llaves') return

  let cancelled = false

  async function loadKeyRecords() {
    setKeyLoading(true)
    setKeyError('')

    const { data, error } = await supabase
      .from('key_register')
      .select(`
        id,
        kr_date,
        departure_time,
        arrival_time,
        driver_name,
        driver_license_num,
        destination,
        passenger_name,
        user_department,
        key_pickup,
        key_handover,
        return_unknown,
        pickup_mileage,
        return_mileage,
        source
      `)
      .eq('vehicle_id', vehicleId)
      .order('key_pickup', { ascending: false })

    if (cancelled) return

    // if (error) {
    //   console.error('Key register error:', error)
    //   setKeyError('No se pudieron cargar los registros de llaves.')
    // } 
    // else {
    //   setKeyRecords(data || [])
    // }

    if (error) {
   setKeyError(`No se pudieron cargar los registros de llaves: ${error.message}`)
    } else {
    setKeyRecords(data || [])
    }

    setKeyLoading(false)
  }

  loadKeyRecords()

  return () => {
    cancelled = true
  }
}, [activeTab, vehicleId])


useEffect(() => {
  if (activeTab !== 'Documentos') return

  let cancelled = false

  async function loadDocuments() {
    setDocumentsLoading(true)
    setDocumentsError('')

    const { data, error } = await supabase
      .from('document_scans')
      .select(`
        id,
        template_id,
        vehicle_id,
        file_path,
        uploaded_by,
        created_at,
        document_templates(name, description)
      `)
      .eq('vehicle_id', vehicleId)
      .order('created_at', { ascending: false })

    if (cancelled) return

    if (error) {
 
      setDocumentsError('No se pudieron cargar los documentos escaneados.')
    } else {
      setDocuments(data || [])
    }

    setDocumentsLoading(false)
  }

  loadDocuments()

  return () => {
    cancelled = true
  }
}, [activeTab, vehicleId])

useEffect(() => {
    if(activeTab !== 'Incidentes' || !vehicle?.license_plate) return

    let cancelled = false
    async function loadIncidents(){
        setIncidentsLoading(true)
        setIncidentsError('')

        const {data,error} = await supabase.from('incident_reports')
        .select('*')
        .ilike('plate', vehicle.license_plate.trim())
        .order('created_at', {ascending: false})
      
        if(cancelled) return

        if(error){
          setIncidentsError(`No se pudieron cargar los reportes de incidentes: ${error.message}`)
        } else{
          setIncidents(data || [])
        }
        setIncidentsLoading(false)
    }
    loadIncidents()

    return () => {cancelled=true}
}, [activeTab, vehicle?.license_plate])

  const departmentName =
    vehicle?.departments?.name ??
    (vehicle ? `Departamento ${vehicle.department_id}` : '')

  const status = vehicle ? statusOf(vehicle) : null
  const statusLabel = status ? VEHICLE_STATUS[status].label : ''
  const pillClass = {activo: 'on', en_mantenimiento: 'maint', fuera_de_servicio: 'off', decomisado: 'gone'}[status] || 'unknown'
  return (
    <div className="vdi">
      <button
        type="button"
        className="vdi-back-button"
        onClick={onBack}
      >
        ← Volver a vehículos
      </button>

      <div className="section-heading vdi-heading">
        <h1>Información del vehículo</h1>
      </div>

      {loading && (
        <p className="empty">Cargando información del vehículo...</p>
      )}

      {error && (
        <p className="msg error" role="alert">
          {error}
        </p>
      )}

      {!loading && !error && vehicle && (
        <>
          <section className="card vdi-vehicle-header">
            {photoUrl ? (
              <img
                className="vdi-photo"
                src={photoUrl}
                alt={`${vehicle.manufacturer || ''} ${vehicle.model || ''}`.trim()}
              />
            ) : (
              <div className="vdi-photo-placeholder">
                Foto no disponible
              </div>
            )}

            <div className="vdi-summary">
              <div className="vdi-title-row">
                <h2>
                  {vehicle.license_plate || `Vehículo ${vehicle.id}`}
                </h2>

                <span className={`pill ${pillClass}`}
                >
                  {statusLabel}
                </span>
              </div>

              <p className="vdi-model">
                {[vehicle.manufacturer, vehicle.model]
                  .filter(Boolean)
                  .join(' ') || 'Marca y modelo no registrados'}
                {vehicle.year != null ? ` (${vehicle.year})` : ''}
              </p>

              <p className="vdi-department">
                Departamento: {departmentName}
              </p>

              {status === 'decomisado' && (
                <p className="vdi-decommission-note">
                  Decomisado{vehicle.decommissioned_at ? ` el ${shortDate(vehicle.decommissioned_at)}` : ''}
                  {vehicle.decommission_reason ? `: ${vehicle.decommission_reason}` : ''}
                </p>
              )}
              <div className="vdi-actions">
                <DecommissionControl
                  vehicle={vehicle}
                  onChanged={() => setReloadKey((k) => k + 1)}
                />
              </div>
                
            </div>
          </section>

          <nav className="vdi-tabs" aria-label="Secciones del vehículo">
            {[
              'General',
              'Registros Diarios',
              'Combustible',
              'Mantenimiento',
              'Llaves',
              'Incidentes',
              'Documentos',
            ].map((tab) => (
              <button
                key={tab}
                type="button"
                className={`vdi-tab ${activeTab === tab ? 'active' : ''}`}
                onClick={() => setActiveTab(tab)}
                aria-pressed={activeTab === tab}
              >
                {tab}
              </button>
            ))}
          </nav>

          {activeTab !== 'General' && activeTab!=='Documentos' &&(
            <button
              type="button"
              className="vdi-back-button"
              onClick={() => {
                const table = document.querySelector('.vdi .table-wrap table')
                if (table) {
                  exportTablePdf(table, `${vehicle.license_plate} - ${activeTab}`, `${vehicle.license_plate}_${activeTab.replace(/\s+/g, '_')}.pdf`)
              }}}
              >
                Exportar PDF
              </button>
          )}

          {activeTab === 'General' && (
            <VehicleGeneralTab
              vehicle={vehicle}
              statusLabel={statusLabel}
              onVehicleUpdated={setVehicle}
            />
          )}

        {activeTab === 'Registros Diarios' && (
        <section className="card">
            <h2>Registros diarios</h2>

            {dailyLoading && (
            <p className="empty">Cargando registros diarios...</p>
            )}

            {dailyError && (
            <p className="msg error" role="alert">{dailyError}</p>
            )}

            {!dailyLoading && !dailyError && dailyRecords.length === 0 && (
            <p className="empty">
                No hay registros diarios para este vehículo.
            </p>
            )}

            {!dailyLoading && !dailyError && dailyRecords.length > 0 && (
            <div className="table-wrap">
                <table>
                <thead>
                    <tr>
                    <th>Fecha</th>
                    <th>Conductor</th>
                    <th>Departamento</th>
                    <th>Destino</th>
                    <th>Salida</th>
                    <th>Millaje de salida</th>
                    <th>Llegada</th>
                    <th>Millaje de llegada</th>
                    <th>Millas</th>
                    <th>Firma</th>
                    </tr>
                </thead>
                <tbody>
                    {dailyRecords.map((record) => (
                    <tr key={record.id}>
                        <td>{dateText(record.departure_date)}</td>
                        <td>{record.driver_name || '—'}</td>
                        <td>{record.user_department || '—'}</td>
                        <td>{record.destination || '—'}</td>
                        <td>{record.departure_time || '—'}</td>
                        <td>{milesText(record.departure_mileage)}</td>
                        <td>{record.arrival_time || '—'}</td>
                        <td>{milesText(record.arrival_mileage)}</td>
                        <td>
                          {record.departure_mileage != null && record.arrival_mileage != null
                          ? milesText(record.arrival_mileage - record.departure_mileage)
                          : '—'}
                        </td>
                        <td>
                        {record.has_signature == null
                            ? 'No registrado'
                            : record.has_signature
                            ? 'Sí'
                            : 'No'}
                        </td>
                    </tr>
                    ))}
                </tbody>
                </table>
            </div>
            )}
        </section>
        )}


    {activeTab === 'Combustible' && (
    <section className="card">
        <h2>Historial de combustible</h2>

        {fuelLoading && (
        <p className="empty">Cargando registros de combustible...</p>
        )}

        {fuelError && (
        <p className="msg error" role="alert">{fuelError}</p>
        )}

        {!fuelLoading && !fuelError && fuelRecords.length === 0 && (
        <p className="empty">
            No hay registros de combustible para este vehículo.
        </p>
        )}

        {!fuelLoading && !fuelError && fuelRecords.length > 0 && (
        <div className="table-wrap">
            <table>
            <thead>
                <tr>
                  <th>Control #</th>
                <th>Fecha</th>
                <th>Tipo</th>
                <th>Costo</th>
                <th>Proveedor</th>
                <th>Conductor</th>
                <th>Millaje</th>
                </tr>
            </thead>
            <tbody>
                {fuelRecords.map((record) => (
                <tr key={record.id}>
                    <td>{record.control_number || '-'} </td>
                    <td>{dateText(record.dispatch_date)}</td>
                    <td>{record.fuel_type || '—'}</td>
                    <td>{moneyText(record.amount_dispatched)}</td>
                    <td>{record.supplier_name || '—'}</td>
                    <td>{record.requester_name || '—'}</td>
                    <td>{milesText(record.mileage)}</td>
                </tr>
                ))}
            </tbody>
            </table>
        </div>
        )}
    </section>
    )}

    {activeTab === 'Mantenimiento' && (
        <section className="card">
            <h2>Historial de mantenimiento</h2>

            {maintenanceLoading && (
            <p className="empty">Cargando registros de mantenimiento...</p>
            )}

            {maintenanceError && (
            <p className="msg error" role="alert">
                {maintenanceError}
            </p>
            )}

            {!maintenanceLoading &&
            !maintenanceError &&
            maintenanceRecords.length === 0 && (
                <p className="empty">
                No hay registros de mantenimiento para este vehículo.
                </p>
            )}

            {!maintenanceLoading &&
            !maintenanceError &&
            maintenanceRecords.length > 0 && (
                <div className="table-wrap">
                <table>
                    <thead>
                    <tr>
                       <th>Folio</th>
                       <th>Estado</th>
                        <th>Reportado</th>
                        <th>Entró al taller</th>
                        <th>Terminado</th>
                        <th>Categoría</th>
                        <th>Problema / trabajo realizado</th>
                        <th>Costo</th>
                    </tr>
                    </thead>

                    <tbody>
                    {maintenanceRecords.map((record) => (
                        <tr key={record.id}>
                        <td>{record.folio ? `${record.folio}` : '—'}</td>
                        <td>{MAINTENANCE_STATUS[record.status] || record.status || '—'}</td>
                        <td>{dateText(record.created_at)}</td>
                        <td>{dateText(record.start_date)}</td>
                        <td>{dateText(record.end_date)}</td>
                        <td>{record.category || '—'}</td>
                        <td>
                          {record.description || '—'}
                          {record.work_done && <><br /><small>Trabajo: {record.work_done}</small></>}
                        </td>
                        <td>{moneyText(record.cost)}</td>
                        
                        </tr>
                    ))}
                    </tbody>
                </table>
                </div>
            )}
        </section>
        )}

        {activeTab === 'Llaves' && (
          <section className="card">
            <h2>Registro de llaves</h2>

            {keyLoading && (
              <p className="empty">Cargando registros de llaves...</p>
            )}

            {keyError && (
              <p className="msg error" role="alert">{keyError}</p>
            )}

            {!keyLoading && !keyError && keyRecords.length === 0 && (
              <p className="empty">
                No hay registros de llaves para este vehículo.
              </p>
            )}

            {!keyLoading && !keyError && keyRecords.length > 0 && (
              <div className="table-wrap">
                <table>
                  <thead>
                    <tr>
                      <th>Fecha</th>
                      <th>Conductor</th>
                      <th>Licencia</th>
                      <th>Departamento</th>
                      <th>Destino</th>
                      <th>Acompañante</th>
                      <th>Salida</th>
                      <th>Llegada</th>
                      <th>Entrega de llave</th>
                      <th>Devolución de llave</th>
                      <th>Millaje salida</th>
                      <th>Millaje regreso</th>
                      <th>Origen</th>
                    </tr>
                  </thead>
                  <tbody>
                    {keyRecords.map((record) => (
                      <tr key={record.id}>
                        <td>{dateText(record.kr_date)}</td>
                        <td>{record.driver_name || '—'}</td>
                        <td>{record.driver_license_num || '—'}</td>
                        <td>{record.user_department || '—'}</td>
                        <td>{record.destination || '—'}</td>
                        <td>{record.passenger_name || '—'}</td>
                        <td>{record.departure_time || '—'}</td>
                        <td>{record.arrival_time || '—'}</td>
                        <td> {timeText(record.key_pickup)}</td>
                        <td>
                          {record.return_unknown
                           ? 'Sin registrar'
                          : record.key_handover
                            ? timeText(record.key_handover)
                            : <strong>Afuera</strong>}
                          </td>
                          <td>{milesText(record.pickup_mileage)}</td>
                          <td>{milesText(record.return_mileage)}</td>
                          <td>{KEY_SOURCE[record.source] || record.source || '-'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        )}

        {activeTab === 'Incidentes' && (
          <section className="card">
            <h2>Incidentes reportados</h2>
            {incidentsLoading && <p className="empty">Cargando incidentes...</p>}
            {incidentsError && (
              <p className="msg error" role="alert">{incidentsError}</p>
            )}
            {!incidentsLoading && !incidentsError && incidents.length === 0 && (
              <p className="empty">
                No hay incidentes reportados para este vehículo.
              </p>
            )}
            {!incidentsLoading && !incidentsError && incidents.length > 0 && (
              <div className="table-wrap">
                <table>
                  <thead>
                    <tr>
                      <th>Fecha</th>
                      <th>Descripción</th>
                    </tr>
                  </thead>
                  <tbody>
                    {incidents.map((record) => (
                      <tr key={record.id}>
                        <td>{timeText(record.created_at)}</td>
                        <td>{record.description || '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        )
            
          
            }


        {activeTab === 'Documentos' && (
          <section className="card">
            <h2>Documentos escaneados</h2>

            {documentsLoading && (
              <p className="empty">Cargando documentos...</p>
            )}

            {(documentsError || openDocError) && (
              <p className="msg error" role="alert">
                {(documentsError || openDocError)}
              </p>
            )}

            {!documentsLoading &&
              !documentsError &&
              documents.length === 0 && (
                <p className="empty">
                  No hay documentos escaneados asociados a este vehículo.
                </p>
              )}

            {!documentsLoading &&
              !documentsError &&
              documents.length > 0 && (
                <div className="table-wrap">
                  <table>
                    <thead>
                      <tr>
                        <th>Documento</th>
                        <th>Descripción</th>
                        <th>Fecha de carga</th>
                        <th>Archivo</th>
                      </tr>
                    </thead>
                    <tbody>
                      {documents.map((document) => (
                        <tr key={document.id}>
                          <td>
                            {document.document_templates?.name || 'Documento escaneado'}
                          </td>
                          <td>
                            {document.document_templates?.description || '—'}
                          </td>
                          <td>
                            {dateText(document.created_at)}
                          </td>
                          <td>
                                {document.file_path ? (
                                    <button
                                    type="button"
                                    onClick={async () => {
                                        const { data, error } = await supabase.storage
                                        .from('scans')
                                        .createSignedUrl(document.file_path, 60)
                                       setOpenDocError('')
                                        if (error) {
                                        setOpenDocError('No se pudo abrir documento.')
                                        return
                                        }

                                        window.open(data.signedUrl, '_blank', 'noopener,noreferrer')
                                    }}
                                    >
                                    Abrir documento
                                    </button>
                                ) : (
                                    'Archivo no disponible'
                                )}
                            </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
          </section>
        )}
        </>
      )}
    </div>
  )
}
