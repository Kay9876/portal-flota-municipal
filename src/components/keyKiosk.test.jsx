// @vitest-environment jsdom
import React from 'react'
import {describe,it,expect,vi,beforeEach,afterEach} from 'vitest'
import {render,screen,fireEvent,cleanup,act,waitFor} from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import KeyKiosk from '../Screens/keyKiosk'
import {supabase} from '../supabaseClient'
const camera=vi.hoisted(()=>({start:vi.fn(),clear:vi.fn(),stop:vi.fn()}))
vi.mock('html5-qrcode',()=>({Html5Qrcode:class {start=camera.start;clear=camera.clear;stop=camera.stop;isScanning=false}}))
vi.mock('../supabaseClient',()=>({supabase:{from:vi.fn()}}))
const lookup=vi.fn(),update=vi.fn(),finish=vi.fn()
const loan={id:9,driver_name:'Ana',key_pickup:'2026-01-01T12:00:00Z'}
beforeEach(()=>{vi.resetAllMocks();camera.start.mockResolvedValue(undefined);lookup.mockResolvedValue({data:loan,error:null});finish.mockResolvedValue({data:[{id:9}],error:null});update.mockReturnValue({eq:()=>({is:()=>({select:finish})})});supabase.from.mockImplementation(table=>table==='vehicles'?{select:async()=>({data:[{id:1,license_plate:'ABC123',manufacturer:'Ford',model:'Test'}]})}:table==='departments'?{select:()=>({order:async()=>({data:[]})})}:{select:()=>({eq:()=>({is:()=>({maybeSingle:lookup})})}),update})})
afterEach(cleanup)
async function setup(){await act(async()=>{render(<KeyKiosk/>)});await waitFor(()=>expect(camera.start).toHaveBeenCalled())}
function manual(value){fireEvent.change(screen.getByLabelText(/ingrese la matrícula/),{target:{value}});fireEvent.click(screen.getByRole('button',{name:'Escanear'}))}
describe('Key kiosk',()=>{
 it('KK-UT-FE-01 rejects unknown plate',async()=>{await setup();manual('bad');expect(screen.getByText(/matrícula BAD no encontrado/)).toBeInTheDocument();expect(lookup).not.toHaveBeenCalled()})
 it('KK-UT-FE-02 normalizes manual plate and returns key',async()=>{await setup();manual('abc-123');expect(await screen.findByText('DEVOLUCIÓN DE LLAVE')).toBeInTheDocument();fireEvent.click(screen.getByRole('button',{name:'Registrar devolución'}));expect(await screen.findByText(/Devolución de llaves registrada para ABC123/)).toBeInTheDocument();expect(update).toHaveBeenCalledWith({key_handover:expect.any(String)})})
 it('KK-UT-FE-03 handles QR callback', async () => {
    await setup()

    const callback = camera.start.mock.calls.at(-1)[2]

    await act(async () => {
        callback('ABC123')
    })

    expect(
        await screen.findByText('DEVOLUCIÓN DE LLAVE')
    ).toBeInTheDocument()

    expect(lookup).toHaveBeenCalled()
})
 it('KK-UT-FE-04 handles camera denial',async()=>{camera.start.mockRejectedValue(new Error('denied'));await setup();expect(await screen.findByText(/No se pudo acceder a la cámara/)).toBeInTheDocument()})
 it('KK-UT-FE-05 detects already returned key',async()=>{finish.mockResolvedValue({data:[],error:null});await setup();manual('ABC123');fireEvent.click(await screen.findByRole('button',{name:'Registrar devolución'}));expect(await screen.findByText(/Es posible que ya se haya registrado previamente/)).toBeInTheDocument()})
})
