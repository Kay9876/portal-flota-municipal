// @vitest-environment jsdom
import React from 'react'
import {describe,it,expect,vi,beforeEach,afterEach} from 'vitest'
import {render,screen,fireEvent,cleanup} from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import ReportIssue from '../Screens/reportIssue'
import {supabase} from '../supabaseClient'
vi.mock('../supabaseClient',()=>({supabase:{functions:{invoke:vi.fn()}}}))
beforeEach(()=>vi.resetAllMocks());afterEach(cleanup)
function fill(){for(const [id,value] of Object.entries({plate:'ABC123',reporter_name:'Ana',reporter_phone:'7875550100',description:'Brake problem'}))fireEvent.change(document.getElementById(id),{target:{value}});fireEvent.click(document.querySelector('input[name="category"][value="frenos"]'));fireEvent.click(document.querySelector('input[name="vehicle_usable"][value="si"]'))}
function submit(){fireEvent.click(screen.getByRole('button',{name:'Enviar reporte'}))}
describe('Maintenance request',()=>{
 it('MR-UT-FE-01 rejects incomplete form',()=>{render(<ReportIssue/>);submit();expect(screen.getByText(/Por favor corrija/)).toBeInTheDocument();expect(supabase.functions.invoke).not.toHaveBeenCalled()})
 it('MR-UT-FE-02 sends public request payload',async()=>{supabase.functions.invoke.mockResolvedValue({data:{folio:'TEST-1',status:'nueva'},error:null});render(<ReportIssue/>);fill();submit();expect(await screen.findByRole('status')).toHaveTextContent('Reporte enviado correctamente');const [name,{body}]=supabase.functions.invoke.mock.calls[0];expect(name).toBe('request-maintenance');expect(body.get('plate')).toBe('ABC123');expect(body.get('category')).toBe('frenos');expect(body.get('vehicle_usable')).toBe('true')})
 it('MR-UT-FE-03 displays duplicate response',async()=>{supabase.functions.invoke.mockResolvedValue({data:{folio:'TEST-1',status:'nueva',duplicate:true},error:null});render(<ReportIssue/>);fill();submit();expect(await screen.findByRole('status')).toHaveTextContent('Reporte duplicado')})
 it('MR-UT-FE-04 displays backend error',async()=>{supabase.functions.invoke.mockResolvedValue({data:{error:'Vehículo no encontrado'},error:null});render(<ReportIssue/>);fill();submit();expect(await screen.findByText(/Error al enviar el reporte: Vehículo no encontrado/)).toBeInTheDocument()})
})
