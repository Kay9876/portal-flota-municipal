import {describe,it,expect} from 'vitest'
import * as h from './dashboardHelper'
const vehicles=[{id:1,department_id:2,license_plate:'B',is_active:true,is_in_maintenance:true},{id:2,department_id:3,license_plate:'A',is_active:false},{id:3,department_id:2}]
const range={start:'2026-12-01',end:'2026-12-03'}
const loan={vehicle_id:1,key_pickup:'2026-12-01T12:00:00Z',key_handover:null,kr_date:'2026-12-01'}
describe('Dashboard',()=>{
 it('DS-UT-FE-01 filters department IDs',()=>{expect(h.filterByDepartment(vehicles,'2').map(v=>v.id)).toEqual([1,3]);expect(h.filterByDepartment(vehicles,'')).toEqual(vehicles)})
 it('DS-UT-FE-02 counts fleet and workshop',()=>{expect(h.countFleet(vehicles)).toEqual({total:3,active:2,outOfService:1});expect(h.countInWorkshop(vehicles)).toBe(1)})
 it('DS-UT-FE-03 counts distinct outstanding keys in scope',()=>expect(h.countKeysOut(vehicles,[loan,loan,{...loan,vehicle_id:99},{...loan,vehicle_id:2,key_handover:loan.key_pickup,return_unknown:true}])).toBe(2))
 it('DS-UT-FE-04 uses Puerto Rico date at UTC midnight',()=>{const now=new Date('2026-12-02T02:00:00Z');expect(h.todayInPuertoRico(now)).toBe('2026-12-01');expect(h.yesterdayInPuertoRico(now)).toBe('2026-11-30');expect(h.lastDaysRange(3,now)).toEqual({start:'2026-11-29',end:'2026-12-01'})})
 it('DS-UT-FE-05 counts yesterday outstanding records',()=>expect(h.countKeysNotReturnedYesterday(vehicles,[loan,{...loan,vehicle_id:99}],new Date('2026-12-02T12:00:00Z'))).toBe(1))
 it('DS-UT-FE-06 handles leap day and year boundaries',()=>{expect(h.addDays('2024-03-01',-1)).toBe('2024-02-29');expect(h.addDays('2026-12-31',1)).toBe('2027-01-01')})
 it('DS-UT-FE-07 ranks trips with deterministic tie break',()=>{expect(h.topVehicleByDepartures(vehicles,[{vehicle_id:1,departure_date:range.start},{vehicle_id:2,departure_date:range.end},{vehicle_id:1,departure_date:'2026-11-30'}],range)).toEqual({vehicle:vehicles[1],count:1});expect(h.topVehicleByDepartures(vehicles,[],range)).toBeNull()})
 it('DS-UT-FE-08 retains oldest outstanding loan per vehicle',()=>expect(h.keysOutList(vehicles,[{...loan,key_pickup:'2026-12-02T12:00:00Z'},loan])).toEqual([{vehicle:vehicles[0],driver_name:'',key_pickup:loan.key_pickup}]))
 it('DS-UT-FE-09 filters incidents and limits latest',()=>{const a={reporter_department_id:2,created_at:'2026-12-01T12:00:00Z'},b={reporter_department_id:3,created_at:'2026-12-03T12:00:00Z'};expect(h.incidentsForDepartment([a,b],'2')).toEqual([a]);expect(h.recentIncidents([a,b],range,1)).toEqual({count:2,latest:[b]})})
 it('DS-UT-FE-10 aggregates daily fuel with zero-filled dates',()=>expect(h.fuelCostFromDaily([{day:range.start,department_id:2,total:'5.5'},{day:range.start,department_id:2,total:2},{day:range.end,department_id:3,total:99}],'2',range)).toEqual({points:[{date:range.start,total:7.5},{date:'2026-12-02',total:0},{date:range.end,total:0}],total:7.5}))
})
