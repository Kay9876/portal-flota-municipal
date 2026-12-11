import { useEffect, useMemo, useState } from 'react'
import { AlertCircle, CarFront, Loader2, Plus, Search } from 'lucide-react'
import { supabase } from '../supabaseClient'
import './viewVehicles.css'
import carPlaceholder from 'url:../assets/carplaceholder.png'
import AddVehicle from './addVehicle'
import { deptName, canCreateVehicle, getDepartmentOptions, filterVehicles } from '../utils/vehicleList'
import { VEHICLE_STATUS, STATUS_FILTERS, OPEN_MAINTENANCE, statusOf, matchesStatusFilter,  maintenanceSummary  } from '../utils/vehicleStatus'



const PHOTO_BUCKET = 'vehicle-photos'

export default function ViewVehicles({ pressViewVehicle }) {
  const [vehicles, setVehicles] = useState([])
  const [photoUrls, setPhotoUrls] = useState({})
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [search, setSearch] = useState('')
  const [departmentId, setDepartmentId] = useState('')
  const [statusFilter, setStatusFilter] = useState('flota')
  const [maintByVehicle, setMaintByVehicle] = useState({})
  const [adding, setAdding] = useState(false)
  const [reloadKey, setReloadKey] = useState(0)
  const [canCreate, setCanCreate] = useState(false)

  useEffect(() => {
    let cancelled = false

    async function load() {
      setLoading(true)
      setError('')

      const { data, error } = await supabase
        .from('vehicles')
        .select('id, department_id, manufacturer, model, status, year, license_plate, total_mileage, is_active, image_path, departments(name)')
        .order('license_plate')
      
        const {data: maint} = await supabase
        .from('maintenance')
        .select('vehicle_id, folio,status,category,scheduled_at,start_date')
        .in('status', OPEN_MAINTENANCE)
        .order('created_at', { ascending: false })
      const maintMap = {}
      for(const m of maint || []) {
        if(!maintMap[m.vehicle_id]) maintMap[m.vehicle_id] = m
      }
      setMaintByVehicle(maintMap)
      if (cancelled) return
      if (error) setError('No se pudieron cargar los vehículos: ' + error.message)
      const rows = data || []
      setVehicles(rows)
      setLoading(false)

      // Las fotos están en un bucket privado: se piden direcciones temporales (1 hora).
      const paths = rows.map((v) => v.image_path).filter(Boolean)
      if (paths.length > 0) {
        const { data: signed } = await supabase.storage
          .from(PHOTO_BUCKET)
          .createSignedUrls(paths, 3600)
        if (cancelled) return
        const urls = {}
        ;(signed || []).forEach((s) => { if (s.signedUrl) urls[s.path] = s.signedUrl })
        setPhotoUrls(urls)
      }
    }

    load()
    return () => { cancelled = true }
  }, [reloadKey])

  useEffect(() => {
    let cancelled = false

    async function loadCanCreate() {
      const { data: { session } } = await supabase.auth.getSession()
      const uid = session?.user?.id
      if (!uid) return

      const [perm, prof] = await Promise.all([
        supabase
          .from('user_permissions')
          .select('id')
          .eq('user_id', uid)
          .eq('can_create_vehicle', true)
          .limit(1),
        supabase.from('profiles').select('is_admin').eq('id', uid).maybeSingle(),
      ])
      if (cancelled) return
            setCanCreate(canCreateVehicle(perm.data, prof.data))
    }

    loadCanCreate()
    return () => { cancelled = true }
  }, [])





  const departmentOptions = useMemo(() => getDepartmentOptions(vehicles), [vehicles])

  const visible = useMemo(() => 
    filterVehicles(vehicles, search, departmentId).filter((v)=>matchesStatusFilter(v,statusFilter)), 
  [vehicles, search, departmentId,statusFilter])

  if (adding) {
    return (
      <AddVehicle
        onDone={() => {
          setAdding(false)
          setReloadKey((k) => k + 1)
        }}
      />
    )
  }

  return (
    <div className="vv">
      <div className="vv-heading">
        <div>
          <h1>Vehículos</h1>
          <p>Flota municipal registrada en el sistema.</p>
        </div>
        <div className="vv-heading-actions">
          <span className="vv-count" aria-live="polite">
            {loading ? 'Cargando…' : `${visible.length} de ${vehicles.length} vehículos`}
          </span>
          {canCreate && (
            <button type="button" className="vv-btn vv-btn-primary" onClick={() => setAdding(true)}>
              <Plus size={18} aria-hidden="true" />
              Agregar vehículo
            </button>
          )}
        </div>
      </div>

      <section className="vv-card">
        <div className="vv-toolbar">
          <div className="vv-field">
            <label htmlFor="vehicle-search">Buscar</label>
            <div className="vv-search-wrap">
              <Search size={18} aria-hidden="true" />
              <input
                id="vehicle-search"
                type="search"
                placeholder="Tablilla, marca, modelo…"
                value={search}
                onChange={(e) => setSearch(e.target.value)}
              />
            </div>
          </div>
          <div className="vv-field">
            <label htmlFor="vehicle-department">Departamento</label>
            <select
              id="vehicle-department"
              value={departmentId}
              onChange={(e) => setDepartmentId(e.target.value)}
            >
              <option value="">Todos</option>
              {departmentOptions.map(([id, name]) => (
                <option key={id} value={id}>{name}</option>
              ))}
            </select>
          </div>
          <div className="vv-field">
            <label htmlFor="vehicle-status">Estado</label>
            <select
              id="vehicle-status"
              value={statusFilter}
              onChange={(e) => setStatusFilter(e.target.value)}
            >
              {STATUS_FILTERS.map((f)=>(<option key={f.key} value={f.key}>{f.label}</option>))}
            </select>
          </div>
        </div>

        {error && (
          <div className="vv-alert" role="alert">
            <AlertCircle size={16} /> {error}
          </div>
        )}

        {loading && (
          <div className="vv-state">
            <Loader2 size={24} className="vv-spin" />
            <span>Cargando vehículos…</span>
          </div>
        )}

        {!loading && !error && vehicles.length === 0 && (
          <div className="vv-state">
            <CarFront size={28} />
            <span>No hay vehículos para mostrar.</span>
          </div>
        )}

        {!loading && vehicles.length > 0 && visible.length === 0 && (
          <div className="vv-state">
            <Search size={28} />
            <span>Ningún vehículo coincide con la búsqueda o el filtro.</span>
          </div>
        )}

        {visible.length > 0 && (
          <div className="vv-table-wrap">
            <table className="vv-table" aria-label="Lista de vehículos">
              <thead>
                <tr>
                  <th>Vehículo</th>
                  <th>Año</th>
                  <th>Tablilla</th>
                  <th>Departamento</th>
                  <th>Millaje</th>
                  <th>Estado</th>
                  <th>Imagen</th>
                </tr>
              </thead>
              <tbody>
                {visible.map((v) => (
                  <tr
                      key={v.id}
                      className="vv-clickable-row"
                      onClick={() => pressViewVehicle?.(v.id)}
                      tabIndex={0}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter' || e.key === ' ') {
                          e.preventDefault()
                          pressViewVehicle?.(v.id)
                        }
                      }}
                    >
                   <td data-label="Vehículo">
                    {v.manufacturer} {v.model}
                    {maintByVehicle[v.id] && (
                      <span className= "vv-sub vv-sub-maint">{maintenanceSummary(maintByVehicle[v.id])}</span>
                    )}
                    </td>
                    <td data-label="Año">{v.year ?? '—'}</td>
                    <td data-label="Tablilla"><span className="vv-plate">{v.license_plate}</span></td>
                    <td data-label="Departamento">{deptName(v)}</td>
                    <td data-label="Millaje">{v.total_mileage != null ? `${Number(v.total_mileage).toLocaleString('en-US')}` : '—'}</td>
                    <td data-label="Estado">
                      <span className={'vv-pill ' + VEHICLE_STATUS[statusOf(v)].pill}>
                        {VEHICLE_STATUS[statusOf(v)].label}
                      </span>
                    </td>
                    <td data-label="Imagen">
                      {photoUrls[v.image_path] ? (
                        <img
                          className="vv-thumb"
                          src={photoUrls[v.image_path]}
                          alt={`Foto de ${v.manufacturer} ${v.model}`}
                          loading="lazy"
                        />
                      ) : (
                        <img
                          className="vv-thumb vv-thumb-placeholder"
                          src={carPlaceholder}
                          alt="Sin foto"
                          loading="lazy"
                        />
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  )
}