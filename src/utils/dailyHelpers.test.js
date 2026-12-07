import { describe, it, expect } from 'vitest'
import * as h from './dailyHelpers'
const row = (extra={}) => ({...h.emptyRow(), departure_date:'2026-12-01',driver_name:' Ana ',departure_mileage:'100',arrival_mileage:'120',...extra})
describe('Daily register',()=>{
 it('DR-UT-FE-01 initializes independent blank rows',()=>{const a=h.emptyRow(),b=h.emptyRow();expect(h.isBlankRow(a)).toBe(true);expect(a.key).not.toBe(b.key);expect(a.ai).not.toBe(b.ai)})
 it('DR-UT-FE-02 normalizes scanned values',()=>{expect(h.aiToRow('1,234','integer')).toBe('1234');expect(h.aiToRow('8:05','time')).toBe('08:05');expect(h.aiToRow('12/1/26','date')).toBe('2026-12-01');expect(h.aiToRow('false','boolean')).toBe(false);expect(h.aiToRow('bad','date')).toBeNull()})
 it('DR-UT-FE-03 resolves departments and flags doubtful fields',()=>{const [r]=h.recordsToRows([{dept:' Obras Publicas ',campos_dudosos:['dept']}],[{key:'dept',db_column:'user_department',data_type:'text'}],[{id:7,name:'Obras Públicas'}]);expect(r.user_department_id).toBe('7');expect(r.doubtful).toContain('user_department');expect(r.ai).toContain('user_department_id')})
 it('DR-UT-FE-04 flags unmatched department',()=>{const [r]=h.recordsToRows([{dept:'Unknown'}],[{key:'dept',db_column:'user_department',data_type:'text'}],[]);expect(r.doubtful).toContain('user_department_id')})
 it('DR-UT-FE-05 builds payload and excludes blank rows',()=>{expect(h.rowsToPayload([h.emptyRow(),row()], '4',null)).toEqual([expect.objectContaining({vehicle_id:4,scan_id:null,driver_name:'ANA',departure_mileage:100,arrival_mileage:120,destination:null})])})
 it('DR-UT-FE-06 copies only shared fields to next row',()=>{expect(h.nextRow(row({user_department_id:'7'}))).toMatchObject({departure_date:'2026-12-01',user_department_id:'7',driver_name:'',arrival_mileage:''})})
 it('DR-UT-FE-07 accepts valid trip',()=>expect(h.validateRows([row()],{total_mileage:100})).toEqual({errors:{},warnings:[]}))
 it('DR-UT-FE-08 rejects missing fields and reversed mileage',()=>{expect(h.validateRows([row({departure_date:'',driver_name:' ',arrival_mileage:'99'})]).errors[0]).toEqual(expect.objectContaining({departure_date:expect.any(String),driver_name:expect.any(String),arrival_mileage:expect.any(String)}))})
 it('DR-UT-FE-09 warns on time reversal and excessive distance',()=>expect(h.validateRows([row({departure_time:'15:00',arrival_time:'08:00',arrival_mileage:'401'})]).warnings).toHaveLength(2))
 it('DR-UT-FE-10 warns on discontinuous mileage',()=>expect(h.validateRows([row(),row({departure_mileage:'130',arrival_mileage:'140'})],{total_mileage:100}).warnings).toHaveLength(1))
})
