
import { Users, LogOut, ChevronRight, ArrowLeft } from 'lucide-react'
import './profile.css'

export default function Profile({
  activePage, profile, user, initials,
  displayName, roleLabel, navigate, onSignOut
}) {
  return (
    <div className="profile-page">

      {activePage === 'profile' && (
        <div className="section-heading profile-heading">
          <button
            type="button"
            className="btn-ghost"
            onClick={() => navigate('home')}
            aria-label="Volver al inicio"
          >
            <ArrowLeft size={18} />
          </button>
          <h1>Mi perfil</h1>
        </div>
      )}

      <div className="card">
        <div className="profile-summary">
          <span className="avatar">{initials}</span>

          <div className="profile-identity">
            <strong>
              {[profile?.first_name, profile?.last_name, profile?.second_last_name]
                .filter(Boolean).join(' ') || displayName}
            </strong>
            <p>{roleLabel}</p>
          </div>
        </div>

        {activePage === 'profileMenu' ? (
          <div className="profile-options">
            <button onClick={() => navigate('profile')}>
              <Users size={18} /> Mi perfil
              <ChevronRight size={18} />
            </button>

            <button className="profile-signout" onClick={onSignOut}>
              <LogOut size={18} /> Cerrar sesión
            </button>
          </div>
        ) : (
          <div className="profile-details">
            <h2>Información de la cuenta</h2>

            <div>
              <span>Correo electrónico</span>
              <strong>{user.email}</strong>
            </div>

            <div>
              <span>Departamento</span>
              <strong>
              {!profile
              ? 'No disponible'
              : profile.department_id == null
              ? 'Usuario no tiene departamento'
              : profile.departments?.name || 'No disponible'}
              </strong>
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
      </div>
    </div>
  )
}
