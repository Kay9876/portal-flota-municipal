
import { ClipboardList, LockKeyhole } from 'lucide-react'
import escudoLogo from 'url:../assets/escudoVA.png'

export default function WelcomePage({ onLogin, onDriver }) {
  return (
    <main className="login-page">
      <section className="welcome-card">
        <div className="brand">
          <div className="login-logo">
            <img
              src={escudoLogo}
              alt="Escudo del Municipio de Vega Alta"
            />
          </div>

          <h1>Portal de Flota Municipal</h1>
          <p>Municipio Autónomo de Vega Alta</p>
        </div>

        <div className="welcome-intro">
          <h2>Bienvenido/a</h2>
          <p>Seleccione cómo desea acceder al portal.</p>
        </div>

        <div className="welcome-options">
          <article className="welcome-option">
            <ClipboardList size={32} aria-hidden="true" />

            <h3>Conductor</h3>
            <p>
              Acceda a los formularios disponibles
              sin iniciar sesión.
            </p>

            <button
              type="button"
              className="btn"
              onClick={onDriver}
            >
              Acceder
            </button>
          </article>

          <article className="welcome-option">
            <LockKeyhole size={32} aria-hidden="true" />

            <h3>Personal autorizado</h3>
            <p>
              Inicie sesión para acceder a las
              funciones administrativas del portal.
            </p>

            <button
              type="button"
              className="btn"
              onClick={onLogin}
            >
              Iniciar sesión
            </button>
          </article>
        </div>
      </section>
    </main>
  )
}
