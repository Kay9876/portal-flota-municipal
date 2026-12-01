import { Users, Settings, LogOut, ChevronRight } from 'lucide-react'
import './profile.css'

export default function Profile({
  activePage, profile, user, initials,
  displayName, roleLabel, navigate, onSignOut
}) {
  return (
    <div className="profile-page">
      <div className="profile-summary">
        <span className="avatar">{initials}</span>
        <strong>{displayName}</strong>
        <p>{roleLabel}</p>
      </div>

      {activePage === 'profileMenu' ? (
        <div className="profile-options">
          <button onClick={() => navigate('profile')}>
            <Users size={18} /> Mi información
            <ChevronRight size={18} />
          </button>

          <button onClick={() => navigate('accountSettings')}>
            <Settings size={18} /> Configuración
            <ChevronRight size={18} />
          </button>
        </div>
      ) : (
        <div className="profile-details">
          <h2>Información de la cuenta</h2>

          <div>
            <span>Nombre completo</span>
            <strong>
              {[profile?.first_name, profile?.last_name, profile?.second_last_name]
                .filter(Boolean).join(' ') || 'No registrado'}
            </strong>
          </div>

          <div>
            <span>Correo electrónico</span>
            <strong>{user.email}</strong>
          </div>

          <div>
            <span>Departamento</span>
            <strong>{profile?.departments?.name || 'No disponible'}</strong>
          </div>

          <div>
            <span>Rol</span>
            <strong>{roleLabel}</strong>
          </div>

          <div>
            <span>Estado de la cuenta</span>
            {profile?.is_active == null ? 'No disponible' : (
              <span className={`pill ${profile.is_active ? 'on' : 'off'}`}>
                {profile.is_active ? 'Activa' : 'Inactiva'}
              </span>
            )}
          </div>
        </div>
      )}

      <div className="profile-options">
        <button className="profile-signout" onClick={onSignOut}>
          <LogOut size={18} /> Cerrar sesión
        </button>
      </div>
    </div>
  )
}