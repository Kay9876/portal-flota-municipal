import { describe,it,expect } from 'vitest'
import * as h from './keyHelpers'
const row=(extra={})=>({...h.emptyRow(),driver_name:'Ana',pickup_date:'2026-12-01',pickup_time:'08:00',return_time:'10:00',...extra})
describe('Key register',()=>{
 it('KR-UT-FE-01 creates blank independent rows',()=>{expect(h.isBlankRow(h.emptyRow())).toBe(true);expect(h.emptyRow().key).not.toBe(h.emptyRow().key)})
 it('KR-UT-FE-02 uses Puerto Rico offset',()=>{expect(h.toTimestamp('2026-12-01','08:00')).toBe('2026-12-01T08:00:00-04:00');expect(h.toTimestamp('2026-12-01','')).toBe('2026-12-01T00:00:00-04:00');expect(h.toTimestamp('','08:00')).toBeNull()})
 it('KR-UT-FE-03 normalizes scanned fields',()=>{expect(h.aiToRow('12/1/26','date')).toBe('2026-12-01');expect(h.aiToRow('8:00','time')).toBe('08:00');expect(h.aiToRow('123-456','integer')).toBe('123456');expect(h.aiToRow('TRUE','boolean')).toBe(true)})
 it('KR-UT-FE-04 resolves scanned department',()=>{const [r]=h.recordsToRows([{dept:'Publicas'}],[{key:'dept',db_column:'user_department',data_type:'text'}],[{id:2,name:'Públicas'}]);expect(r.user_department_id).toBe('2')})
 it('KR-UT-FE-05 builds manual return payload',()=>expect(h.rowsToPayload([h.emptyRow(),row()], '3',null)).toEqual([expect.objectContaining({vehicle_id:3,driver_name:'ANA',return_unknown:false,source:'manual',key_handover:'2026-12-01T10:00:00-04:00'})]))
 it('KR-UT-FE-06 marks unknown return and paper source',()=>{const [r]=h.rowsToPayload([row({return_time:''})],3,9);expect(r).toMatchObject({return_unknown:true,source:'papel',scan_id:9});expect(r.key_handover).toBe(r.key_pickup)})
 it('KR-UT-FE-07 copies date and department only',()=>expect(h.nextRow(row({user_department_id:'2'}))).toMatchObject({pickup_date:'2026-12-01',user_department_id:'2',driver_name:'',pickup_time:''}))
 it('KR-UT-FE-08 accepts valid loan',()=>expect(h.validateRows([row()])).toEqual({errors:{},warnings:[]}))
 it('KR-UT-FE-09 rejects return before pickup',()=>expect(h.validateRows([row({return_time:'07:00'})]).errors[0].return_time).toBeDefined())
 it('KR-UT-FE-10 requires driver and pickup date/time',()=>expect(h.validateRows([row({driver_name:'',pickup_date:'',pickup_time:''})]).errors[0]).toEqual(expect.objectContaining({driver_name:expect.any(String),pickup_date:expect.any(String),pickup_time:expect.any(String)})))
 it('KR-UT-FE-11 warns on missing return and department mismatch',()=>expect(h.validateRows([row({return_time:'',user_department_id:'2'})],{department_id:1}).warnings).toHaveLength(2))
 it('KR-UT-FE-12 warns on long and overlapping loans',()=>{expect(h.validateRows([row({return_time:'21:00'})]).warnings[0]).toMatch(/12 horas/);expect(h.validateRows([row(),row({pickup_time:'09:00',return_time:'11:00'})]).warnings[0]).toMatch(/solapamiento/)})
})
