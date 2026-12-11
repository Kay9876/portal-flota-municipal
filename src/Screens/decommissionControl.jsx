import {useEffect, useState} from 'react'
import {supabase} from '../supabaseClient'
import {Ban, RotateCcw, Loader2, CheckCircle2} from 'lucide-react'

export default function DecommissionControl({vehicle, onChanged}){
    const [perm, setPerm]=useState({admin: false, decommision: false})
    const [mode, setMode]=useState(null)
    const [reason, setReason]=useState('')
    const [busy, setBusy]=useState(false)
    const [error,setError]=useState('')

    useEffect(()=>{
        let alive=true
        async function checkPermission(){
            const {data:{user}}=await supabase.auth.getUser()
            if(!user) return
            const[profile,permissions]=await Promise.all([
                supabase.from('profiles').select('is_active,is_admin').eq('id',user.id).maybeSingle(),
                supabase.from('user_permissions').select('id').eq('user_id',user.id).eq('department_id',vehicle.department_id).eq('can_decommission_vehicle', true).limit(1)
            ])
            if(!alive) return
            const active=profile.data?.is_active===true
            setPerm({admin: active && profile.data?.is_admin===true, decommision: active && (permissions.data?.length??0)>0})
        }
        checkPermission()
        return ()=>{alive=false}
    }, [vehicle.department_id])

    const isDecommissioned=vehicle.status==='decomisado'
    const showDecommission=!isDecommissioned&&(perm.admin||perm.decommision)
    const showReactivate=isDecommissioned&&(perm.admin)
    if(!showDecommission&&!showReactivate) return null

    function close(){
        setMode(null)
        setReason('')
        setError('')
    }

    async function handleSubmit(e){
        e.preventDefault()
        setError('')
        if(mode==='decommission'&&!reason.trim()){
            setError('Por favor escribe la razón para decomisar el vehículo.')
            return
        }
        setBusy(true)
        const{error: rpcError}= mode ==='decommission' ?
            await supabase.rpc('fm_decommission_vehicle',{p_vehicle: vehicle.id, p_reason: reason.trim()})
            : await supabase.from('vehicles').update({status: 'activo'}).eq('id', vehicle.id)
        setBusy(false)
        if(rpcError){
            setError(rpcError.message)
            return
        }
        close()
        onChanged?.()
    }

    return (
        <>
        {showDecommission && (
            <button type="button" className="admin-button secondary vdi-danger" onClick={()=>setMode('decommission')}>
                <Ban size={16} aria-hidden="true"/>Decomisar
            </button>

        )}
        {showReactivate && (
            <button type="button" className="admin-button secondary" onClick={()=>setMode('reactivate')}>
                <RotateCcw size={16} aria-hidden="true"/>Reactivar
            </button>
        )}

        {mode && (
            <div className="vdi-modal-overlay">
                <div className="vdi-modal" role="dialog" aria-modal="true" aria-labelledby="dc-title">
                    <h2 id="dc-title">
                        {mode==='decommission' ? `Decomisar ${vehicle.license_plate}` : `Reactivar ${vehicle.license_plate}`}
                    </h2>
                    <form onSubmit={handleSubmit} noValidate>
                        {mode==='decommission' ? (
                            <>
                            <p>El vehículo sale de la flota: ya no aparecerá en la lista principal ni se podrá sacar en el kiosco. <strong>
                                Su historial no se borrará</strong>
                                </p>
                            <label className="vdi-dc-field">
                                Motivo *
                            <textarea value={reason} onChange={e=>setReason(e.target.value)} 
                            rows={3}
                            maxLength={300}
                            placeholder="Ej. Vehículo dañado irreparablemente, vehículo perdido, vehículo vendido, etc."
                            autoFocus
                            />
                            </label>
                            </>
                        ) : (
                            <p>El vehículo volverá a la flota como <strong>activo</strong>. Se borrará la fecha y el motivo del decomiso.</p>
                        )}
                        {error && <p className="msg error" role="alert">{error}</p>}

                        <div className="vdi-form-actions">
                            <button type="button" className="admin-button secondary" onClick={close} disabled={busy}>Cancelar</button>
                            <button type="submit" className={'admin-button primary' + (mode==='decommission' ? ' vdi-danger-solid' : '') } disabled={busy}>
                                {busy ? <Loader2 size={16} className="av-spin" aria-hidden="true"/> : mode==='decommission' ? 'Decomisar' : 'Reactivar vehículo'}
                            </button>
                        </div>
                    </form>
                </div>
            </div>
        )}
        </>
    )
}