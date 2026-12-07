// @vitest-environment jsdom
import React from 'react'
import {describe,it,expect,vi,afterEach} from 'vitest'
import {render,screen,cleanup,fireEvent} from '@testing-library/react'
import KeyLabels from '../Screens/keyLabels'
import QRCode from 'qrcode'
import {supabase} from '../supabaseClient'
vi.mock('qrcode',()=>({default:{toDataURL:vi.fn()}}))
vi.mock('../supabaseClient',()=>({supabase:{from:vi.fn()}}))
afterEach(()=>{cleanup();vi.restoreAllMocks()})
describe('QR key labels',()=>{
 it('QR-UT-FE-01 generates labels only for vehicles with plates',async()=>{
  supabase.from.mockReturnValue({select:()=>({order:async()=>({data:[{id:1,license_plate:'ABC123'},{id:2,license_plate:null}]})})})
  QRCode.toDataURL.mockResolvedValue('data:image/png;base64,AA==')
  render(<KeyLabels/>);expect(await screen.findByAltText('Código QR para ABC123')).toBeTruthy();expect(QRCode.toDataURL).toHaveBeenCalledWith('ABC123',{margin:2,width:300});expect(QRCode.toDataURL).toHaveBeenCalledTimes(1)
 })
 it('QR-UT-FE-02 prints and closes',()=>{
  supabase.from.mockReturnValue({select:()=>({order:async()=>({data:[]})})});const print=vi.spyOn(window,'print').mockImplementation(()=>{});const close=vi.fn();render(<KeyLabels onDone={close}/>);fireEvent.click(screen.getByText('Imprimir'));fireEvent.click(screen.getByText('Cerrar'));expect(print).toHaveBeenCalledOnce();expect(close).toHaveBeenCalledOnce()
 })
})
