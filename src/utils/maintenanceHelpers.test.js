import {describe,it,expect} from 'vitest'
import * as h from './maintenanceHelpers'
describe('Maintenance',()=>{
 it('MT-UT-FE-01 defines open statuses',()=>expect(h.OPEN_STATUSES).toEqual(['nueva','agendada','en_taller','esperando_piezas']))
 it('MT-UT-FE-02 handles known and unknown status labels',()=>{expect(h.statusInfo('completada').tone).toBe('green');expect(h.statusInfo('unknown').tone).toBe('gray')})
 it.each([['nueva',['agendar','recibir','cancelar']],['agendada',['recibir','reagendar','cancelar']],['en_taller',['completar','piezas']],['esperando_piezas',['continuar','completar']],['completada',[]],['cancelada',[]]])('MT-UT-FE-03 transitions from %s',(s,a)=>expect(h.nextActions(s)).toEqual(a))
 it('MT-UT-FE-04 prioritizes urgent then scheduled without mutating input',()=>{const rows=[{id:1,created_at:'2026-12-01'},{id:2,scheduled_at:'2026-12-03'},{id:3,priority:'urgente'}];expect(h.sortRequests(rows).map(x=>x.id)).toEqual([3,2,1]);expect(rows[0].id).toBe(1)})
 it('MT-UT-FE-05 counts statuses including zero',()=>expect(h.countByStatus([{status:'nueva'},{status:'nueva'}])).toMatchObject({nueva:2,completada:0}))
 it('MT-UT-FE-06 validates schedule',()=>{expect(h.scheduleToIso('bad')).toBeNull();expect(h.scheduleToIso('')).toBeNull();expect(h.scheduleToIso('2026-12-01T12:00:00Z')).toBe('2026-12-01T12:00:00.000Z')})
 it('MT-UT-FE-07 formats elapsed time',()=>expect(h.timeAgo('2026-12-01T10:00:00Z',new Date('2026-12-01T12:00:00Z'))).toBe('hace 2 horas'))
 it('MT-UT-FE-08 requires notes, cost and valid mileage',()=>expect(h.validateCompletion({work_done:' ',cost:'',mileage:'-1'})).toEqual(expect.objectContaining({work_done:expect.any(String),cost:expect.any(String),mileage:expect.any(String)})))
 it('MT-UT-FE-09 accepts zero cost and optional mileage',()=>expect(h.validateCompletion({work_done:'Oil change',cost:'0',mileage:''})).toEqual({}))
 it('MT-UT-FE-10 aggregates current month costs',()=>expect(h.monthStats([{status:'completada',end_date:'2026-12-01',cost:'20.50'},{status:'completada',end_date:'2026-11-01',cost:99},{status:'cancelada'},{status:'nueva'}],new Date(2026,11,5))).toEqual({completed:1,total:3,cost:20.5}))
})
