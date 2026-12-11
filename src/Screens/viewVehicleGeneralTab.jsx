import React, { useEffect, useState } from 'react'
import { supabase } from '../supabaseClient'
import { normalizeVin, isValidVin } from '../utils/vehicleInfo'
const STATUS_EDITABLE=['activo', 'fuera_de_servicio']

export default function VehicleGeneralTab({
vehicle,
statusLabel,
onVehicleUpdated
}) {

const [vinError, setVinError] = useState('')
const [formError, setFormError] = useState('')
const [isEditing, setIsEditing] = useState(false)
const [canEdit, setCanEdit] = useState(false)

const [formData, setFormData] = useState({
    license_plate: vehicle.license_plate || '',
    manufacturer: vehicle.manufacturer || '',
    model: vehicle.model || '',
    year: vehicle.year ?? '',
    department_id: String(vehicle.department_id ?? ''),
    status: vehicle.status || 'activo',
    vin: vehicle.vin || '',
    vehicle_price: vehicle.vehicle_price ?? '',
    purchase_date: vehicle.purchase_date || ''

})

const handleChange = (e) => {
    const { name, value } = e.target
    const updatedData = Object.assign({}, formData)

    updatedData[name] = value
    setFormData(updatedData)
}

const handleCancel = () => {
    setFormData({
        license_plate: vehicle.license_plate || '',
        manufacturer: vehicle.manufacturer || '',
        model: vehicle.model || '',
        year: vehicle.year ?? '',
        department_id: String(vehicle.department_id ?? ''),
        status: vehicle.status || 'activo',
        vin: vehicle.vin || '',
        vehicle_price: vehicle.vehicle_price ?? '',
        purchase_date: vehicle.purchase_date || ''
    })

    setIsEditing(false)
    setVinError('')
    setFormError('')
}

const handleSave = async (e) => {
    e.preventDefault()

    // const vin = formData.vin.trim().toUpperCase()

    // if (vin !== '' && !/^[A-HJ-NPR-Z0-9]{17}$/.test(vin)) {
    //     setVinError('El VIN debe contener 17 caracteres válidos.')
    //     return
    // }

    // setVinError('')

    if (!canEdit) return

    
    const requiredFields = [
        ['license_plate', 'la tablilla'],
        ['manufacturer', 'la marca'],
        ['model', 'el modelo'],
        ['year', 'el año'],
        ['vin', 'el VIN'],
    ]

    setFormError('')

    for (const [field, label] of requiredFields) {
        if (String(formData[field] ?? '').trim() === '') {
            setFormError(`Debe ingresar ${label} del vehículo.`)
            return
        }
    }

    if (
        formData.year !== '' &&
        (!Number.isInteger(Number(formData.year)) || Number(formData.year) <= 0)
    ) {
        setFormError('El año debe ser un número entero positivo.')
        return
    }

    
   if(
    formData.vehicle_price !== '' &&
    (!Number.isFinite(Number(formData.vehicle_price)) || Number(formData.vehicle_price) < 0)
   ) {
    setFormError('El precio de compra debe ser un número positivo.')
    return
   }
   
   if(
    formData.purchase_date && formData.purchase_date>
     new Date().toLocaleDateString('en-CA',{timeZone:'America/Puerto_Rico'})
   ){
    setFormError('La fecha de compra no puede ser en el futuro.')
    return
   }

    const vin = normalizeVin(formData.vin)

    if (!isValidVin(formData.vin)) {
        setVinError('El VIN debe contener 17 caracteres válidos.')
        return
    }
    setVinError('')

    if (formData.department_id === '' || !formData.status) {
        setFormError('Departamento o estado no seleccionado.')
        return
    }

    const updates = {
        license_plate: formData.license_plate.trim(),
        manufacturer: formData.manufacturer.trim(),
        model: formData.model.trim(),
        year: formData.year === '' ? null : Number(formData.year),
        department_id: Number(formData.department_id),
        vin: vin || null,
        vehicle_price: formData.vehicle_price === '' ? null : Number(formData.vehicle_price),
        purchase_date: formData.purchase_date || null,
        ...(STATUS_EDITABLE.includes(vehicle.status || 'activo') && { status: formData.status }),
    }

    const { data, error } = await supabase
        .from('vehicles')
        .update(updates)
        .eq('id', vehicle.id)
        .select('*, departments(name)')
        .single()

    if (error) {
        setFormError(`No se pudieron guardar los cambios del vehículo: ${error.message}`)
        return
    }

    onVehicleUpdated(data)
    setIsEditing(false)
}

const [departments, setDepartments] = useState([])

useEffect(() => {
async function loadDepartments() {
    const { data, error } = await supabase
    .from('departments')
    .select('id, name')
    .order('id')

    if (error) {
    return
    }

    setDepartments(data || [])
}

loadDepartments()
}, [])

const currentDepartment = departments.find(
    (d) => String(d.id) === String(vehicle.department_id)
)

const vehicleDetails = [
    ['Tablilla', vehicle.license_plate],
    ['Marca', vehicle.manufacturer],
    ['Modelo', vehicle.model],
    ['Año', vehicle.year],
    ['Departamento', currentDepartment?.name || 'No registrado'],
    ['Estado', statusLabel],
    ['Millaje total', vehicle.total_mileage !=null ? `${Number(vehicle.total_mileage).toLocaleString('en-US')} millas` : null],
    ['Precio de compra (USD)', vehicle.vehicle_price !=null ? Number(vehicle.vehicle_price).toLocaleString('en-US', { style: 'currency', currency: 'USD' }) : null],
    ['Fecha de compra', vehicle.purchase_date ? new Date(`${vehicle.purchase_date}T12:00:00`).toLocaleDateString('es-PR', {day: 'numeric', month: 'long', year: 'numeric'}) : null],
    ['ID', vehicle.id],
    ['VIN', vehicle.vin]
]

const editableFields = [
    ['Tablilla', 'license_plate', 'text'],
    ['Marca', 'manufacturer', 'text'],
    ['Modelo', 'model', 'text'],
    ['Año', 'year', 'number'],
    ['VIN', 'vin', 'text'],
    ['Precio de compra (USD)', 'vehicle_price', 'number'],
    ['Fecha de compra', 'purchase_date', 'date'],
    ['Departamento', 'department_id', 'select'],
    ['Estado', 'status', 'select']
]

useEffect(() => {
    async function checkPermission() {
        const { data: { user } } = await supabase.auth.getUser()

        if (!user) {
            setCanEdit(false)
            return
        }

        const { data: profile } = await supabase
            .from('profiles')
            .select('is_active')
            .eq('id', user.id)
            .maybeSingle()

        if (profile?.is_active !== true) {
            setCanEdit(false)
            return
        }


        const { data, error } = await supabase
            .from('user_permissions')
            .select('id')
            .eq('user_id', user.id)
            .eq('department_id', vehicle.department_id)
            .eq('can_update_vehicle', true)
            .limit(1)

        setCanEdit(!error && (data?.length ?? 0) > 0)
    }

    setCanEdit(false)
    checkPermission()
}, [vehicle.department_id])

return (
<section className="card vdi-information">
    <div className="vdi-general-header">
    <h2>Datos del vehículo</h2>
    {canEdit && (
        <button
            type="button"
            className="admin-button primary"
            onClick={() => setIsEditing(true)}>
            Editar
        </button>
    )}
    </div>

    <div className="vdi-details-grid">
    {vehicleDetails.map(([label, value]) => (
        <div className="vdi-detail" key={label} data-label={label}>
        <span className="vdi-label">{label}</span>
        <strong>{value ?? 'No registrado'}</strong>
        </div>
    ))}
    </div>

    {isEditing && canEdit && (
        <div className="vdi-modal-overlay">
            <div className="vdi-modal">
            <h2>Editar información del vehículo</h2>
            <form onSubmit={handleSave} noValidate>
                {formError && (
                    <p className="msg error" role="alert">
                        {formError}
                    </p>
                )}
                <div className="vdi-form-grid">
                {editableFields.map(([label, field, type]) => (
                    <label key={field}>
                    {label}
                    {type === 'select' && (
                        <select
                            name={field}
                            value={String(formData[field] ?? '')}
                            onChange={handleChange}
                            required
                            disabled={field === 'status' && !STATUS_EDITABLE.includes(vehicle.status || 'activo')}
                        >
                        {field === 'department_id'
                            ? <>
                                <option value="" disabled>Seleccionar departamento</option>
                                {departments.map((d) => (
                                    <option key={d.id} value={d.id}>{d.name}</option>
                                ))}
                            </>
                            : STATUS_EDITABLE.includes(vehicle.status || 'activo')
                            ? <>
                                <option value="activo">Activo</option>
                                <option value="fuera_de_servicio">Fuera de servicio</option>
                            </>
                            : <option value={formData.status}>{statusLabel}</option>
                             
                        }
                        </select>
                    )}
                    {field==='status' && (
                        <span className="vdi-field-help">
                        {vehicle.status === 'en_mantenimiento'
                        ? 'Lo controla el panel de mantenimiento, vuelve a activo al completar el mantenimiento.'
                        : vehicle.status === 'decomisado'
                        ? 'Use el botón Reactivar (solo administradores) para volver a activo.'
                        : 'En mantenimiento lo pone el taller; decomisado tiene su propio botón.'}
                        </span>
                    )}
                    {type !== 'select' && (
                    <>
                    <input
                        name={field}
                        type={type}
                        value={formData[field]}
                        onChange={handleChange}
                        {...(field === 'vehicle_price' ? {min: 0, step: '0.01'} : {})}
                        />
                    {field === 'vin' && vinError && (
                        <span className="error-message">{vinError}</span>
                        )}
                        
                    </>
                )}                     
                    </label>
                ))}
                </div>
                    <div className="vdi-form-actions">
                        <button
                            type="button"
                            className="admin-button secondary"
                            onClick={handleCancel} >
                                Cancelar
                        </button>

                        <button type="submit" className="admin-button primary">
                            Guardar cambios
                        </button>
                    </div>
            </form>
            </div>
        </div>
    )}
</section>
)}