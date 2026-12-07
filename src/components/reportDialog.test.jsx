// @vitest-environment jsdom
import React from 'react'
import {describe,it,expect,vi,beforeEach,afterEach} from 'vitest'
import {render,screen,fireEvent,cleanup} from '@testing-library/react'
import ReportDialog from '../Screens/auditor/ReportDialog'
import {supabase} from '../supabaseClient'
import {pdf} from '@react-pdf/renderer'
vi.mock('../supabaseClient',()=>({supabase:{auth:{getUser:vi.fn()},rpc:vi.fn(),functions:{invoke:vi.fn()}}}))
vi.mock('@react-pdf/renderer',()=>({pdf:vi.fn(),StyleSheet:{create:x=>x},Document:'div',Page:'div',Text:'span',View:'div',Svg:'svg',Rect:'rect',Line:'line',Path:'path',Circle:'circle'}))
const filters={fuelStart:'2026-01-01',fuelEnd:'2026-01-02',fuelDepartment:'all',fuelTop:'all'}
beforeEach(()=>{vi.resetAllMocks();supabase.auth.getUser.mockResolvedValue({data:{user:{email:'test@example.com'}}});supabase.rpc.mockResolvedValue({data:[],error:null});pdf.mockReturnValue({toBlob:async()=>new Blob(['%PDF-test'],{type:'application/pdf'})});supabase.functions.invoke.mockResolvedValue({data:{id:'test-id'}})})
const dialogPrototype = HTMLDialogElement.prototype
const originalShowModal = Object.getOwnPropertyDescriptor(dialogPrototype, 'showModal')
const originalClose = Object.getOwnPropertyDescriptor(dialogPrototype, 'close')
beforeEach(()=>{
 Object.defineProperty(dialogPrototype, 'showModal', { configurable:true, writable:true, value:function(){this.setAttribute('open','')} })
 Object.defineProperty(dialogPrototype, 'close', { configurable:true, writable:true, value:function(){this.removeAttribute('open')} })
})
afterEach(()=>{
 cleanup()
 if(originalShowModal) Object.defineProperty(dialogPrototype,'showModal',originalShowModal)
 else delete dialogPrototype.showModal
 if(originalClose) Object.defineProperty(dialogPrototype,'close',originalClose)
 else delete dialogPrototype.close
 vi.restoreAllMocks()
})
function renderReport(element){
 render(element)
 fireEvent.click(screen.getByRole('button',{name:'Generar Reporte'}))
 expect(screen.getByRole('dialog').hasAttribute('open')).toBe(true)
}
function selectFuel(){fireEvent.click(screen.getByLabelText('Distribución de gastos de combustible'));fireEvent.click(screen.getByText('Generar y enviar PDF'))}
describe('Analytical report component',()=>{
 it('RP-UT-FE-01 disables send with no selection',()=>{renderReport(<ReportDialog isGlobalViewer filters={filters}/>);expect(screen.getByText('Generar y enviar PDF').disabled).toBe(true)})
 it('RP-UT-FE-02 hides global-only statistic from directors',()=>{renderReport(<ReportDialog isGlobalViewer={false} filters={filters}/>);expect(screen.queryByLabelText('Préstamos de llaves por departamento')).toBeNull()})
 it('RP-UT-FE-03 exposes global-only statistic to global viewer',()=>{renderReport(<ReportDialog isGlobalViewer filters={filters}/>);expect(screen.getByLabelText('Préstamos de llaves por departamento')).toBeTruthy()})
 it('RP-UT-FE-04 rejects missing authenticated email',async()=>{supabase.auth.getUser.mockResolvedValue({data:{user:null}});renderReport(<ReportDialog isGlobalViewer filters={filters}/>);selectFuel();expect((await screen.findByRole('alert')).textContent).toContain('No se pudo verificar la cuenta.');expect(supabase.functions.invoke).not.toHaveBeenCalled()})
 it('RP-UT-FE-05 rejects reversed dates before RPC',async()=>{renderReport(<ReportDialog isGlobalViewer filters={{...filters,fuelStart:'2026-01-03'}}/>);selectFuel();expect((await screen.findByRole('alert')).textContent).toContain('Revisa las fechas');expect(supabase.rpc).not.toHaveBeenCalled()})
 it('RP-UT-FE-06 stops when RPC fails',async()=>{supabase.rpc.mockResolvedValue({error:{message:'denied'}});renderReport(<ReportDialog isGlobalViewer filters={filters}/>);selectFuel();expect((await screen.findByRole('alert')).textContent).toContain('denied');expect(pdf).not.toHaveBeenCalled()})
 it('RP-UT-FE-07 sends generated PDF through Edge Function',async()=>{renderReport(<ReportDialog isGlobalViewer filters={filters}/>);selectFuel();expect((await screen.findByRole('status')).textContent).toContain('Reporte enviado');expect(supabase.rpc).toHaveBeenCalledWith('auditor_fuel_departments',{p_start:filters.fuelStart,p_end:filters.fuelEnd});expect(supabase.functions.invoke).toHaveBeenCalledWith('send-analytical-report',{body:expect.any(FormData)})})
 it('RP-UT-FE-08 rejects oversized PDF before sending',async()=>{pdf.mockReturnValue({toBlob:async()=>new Blob([new Uint8Array(4*1024*1024+1)])});renderReport(<ReportDialog isGlobalViewer filters={filters}/>);selectFuel();expect((await screen.findByRole('alert')).textContent).toContain('4 MB');expect(supabase.functions.invoke).not.toHaveBeenCalled()})
 it('RP-UT-FE-09 reports unconfirmed email delivery',async()=>{supabase.functions.invoke.mockResolvedValue({data:{}});renderReport(<ReportDialog isGlobalViewer filters={filters}/>);selectFuel();expect((await screen.findByRole('alert')).textContent).toContain('No se confirmó el envío')})
})
