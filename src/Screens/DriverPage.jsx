
import { ArrowLeft, TriangleAlert, Wrench } from 'lucide-react'
import { useState } from 'react'


export default function DriverPage({ onBack }) {
  const [selectedForm, setSelectedForm] = useState(null)

  if (selectedForm) {
    return (
      <main className="login-page">
        <section className="welcome-card">
          <button
            type="button"
            className="driver-back btn"
            onClick={() => setSelectedForm(null)}
            aria-label="Volver a los formularios"
          >
            <ArrowLeft size={18} aria-hidden="true" />
          </button>

          <div className="welcome-intro">
            <h2>{selectedForm}</h2>
            <p>
              Aquí se integrará el formulario correspondiente.
            </p>
          </div>
        </section>
      </main>
    )
  }

  return (
    <main className="login-page">
      <section className="welcome-card">

        <button
          type="button"
          className="driver-back btn"
          onClick={onBack}
          aria-label="Volver al inicio"
        >
          <ArrowLeft size={18} aria-hidden="true" />
        </button>

        <div className="welcome-intro">
          <h2>Acceso para conductores</h2>
          <p>
            Seleccione el formulario que desea completar.
          </p>
        </div>

        <div className="welcome-options">

          <article className="welcome-option">
            <TriangleAlert size={32} aria-hidden="true" />

            <h3>Reporte de incidentes</h3>

            <p>
              Reporte incidentes relacionados con
              vehículos municipales.
            </p>

            <button
              type="button"
              className="btn"
              onClick={() => setSelectedForm('Reporte de incidentes')}
            >
              Acceder
            </button>
          </article>

          <article className="welcome-option">
            <Wrench size={32} aria-hidden="true" />

            <h3>Reporte de mantenimiento</h3>

            <p>
              Reporte necesidades de mantenimiento
              de vehículos municipales.
            </p>

            <button
              type="button"
              className="btn"
              onClick={() => setSelectedForm('Reporte de mantenimiento')}
            >
              Acceder
            </button>
          </article>

        </div>
      </section>
    </main>
  )

}


