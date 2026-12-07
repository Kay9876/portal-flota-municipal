// @vitest-environment jsdom
import React from 'react'
import { describe,it,expect,vi,beforeEach,afterEach } from 'vitest'
import { render,screen,fireEvent,cleanup } from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import IncidentReport from '../Screens/incidentReport'
import {supabase} from '../supabaseClient'
vi.mock('../supabaseClient',()=>({supabase:{from:vi.fn()}}))
const insert=vi.fn()
beforeEach(()=>{vi.resetAllMocks();insert.mockResolvedValue({error:null});supabase.from.mockImplementation(table=>table==='departments'?{select:()=>({order:async()=>({data:[{id:7,name:'Works'}]})})}:{insert})})
afterEach(cleanup)
async function setup(){render(<IncidentReport/>);await screen.findByRole('option',{name:'Works'})}
function fill(){for(const [label,value] of [['Nombre del reportante',' Ana '],['Tablilla del vehículo',' ABC123 '],['Descripción del incidente',' Damage ']])fireEvent.change(screen.getByLabelText(label),{target:{value}})}
function submit(){fireEvent.click(screen.getByRole('button',{name:'Enviar Reporte'}))}
describe('Incident report',()=>{
 it('IR-UT-FE-01 rejects empty fields',async()=>{await setup();submit();expect(screen.getByText('Por favor completa todos los campos.')).toBeInTheDocument();expect(insert).not.toHaveBeenCalled()})
 it('IR-UT-FE-02 submits trimmed fields and department',async()=>{await setup();fill();fireEvent.change(screen.getByLabelText('Departamento del reportante'),{target:{value:'7'}});submit();expect(await screen.findByRole('status')).toHaveTextContent('Reporte enviado');expect(insert).toHaveBeenCalledWith({reporter_name:'Ana',plate:'ABC123',description:'Damage',reporter_department_id:7})})
 it('IR-UT-FE-03 displays database error',async()=>{insert.mockResolvedValue({error:{message:'denied'}});await setup();fill();submit();expect(await screen.findByText(/Error al enviar el reporte: denied/)).toBeInTheDocument()})
 it('IR-UT-FE-04 ignores honeypot submission',async()=>{await setup();fireEvent.change(document.querySelector('.ri-trap'),{target:{value:'bot'}});submit();expect(await screen.findByRole('status')).toBeInTheDocument();expect(insert).not.toHaveBeenCalled()})
})
