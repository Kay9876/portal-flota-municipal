// @vitest-environment jsdom
import React from 'react'
import {describe,it,expect,vi,beforeEach,afterEach} from 'vitest'
import {render,screen,fireEvent,cleanup,waitFor,within,act} from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import AuditorPanel from '../Screens/auditor/AuditorPanel'
import {supabase} from '../supabaseClient'
vi.mock('../supabaseClient',()=>({supabase:{rpc:vi.fn()}}))
vi.mock('../Screens/auditor/ReportDialog',()=>({default:()=>null}))
vi.mock('recharts',()=>{const stub=()=>null;return Object.fromEntries(['ResponsiveContainer','BarChart','Bar','PieChart','Pie','Cell','LineChart','Line','XAxis','YAxis','CartesianGrid','Tooltip','ReferenceLine','ReferenceArea','Legend'].map(k=>[k,stub]))})
beforeEach(()=>{vi.resetAllMocks();supabase.rpc.mockImplementation(async name=>({data:name==='auditor_departments'?[{id:7,name:'Works',count:1}]:['auditor_fuel_departments','auditor_maintenance_status'].includes(name)?[]:null,error:null}))});afterEach(cleanup)
const calls=name=>supabase.rpc.mock.calls.filter(([n])=>n===name)
async function setup(global=true){await act(async()=>{render(<AuditorPanel isGlobalViewer={global}/>)});await waitFor(()=>expect(calls('auditor_fuel_v2')).toHaveLength(1));return within(screen.getByText('2. Combustible').closest('details'))}
describe('Analytical panel filters',()=>{
 it('AP-UT-FE-01 loads all eight analytical RPCs',async()=>{await setup();for(const name of ['auditor_departments','auditor_fuel_v2','auditor_fuel_departments','auditor_keys','auditor_keys_usage','auditor_maintenance_status','auditor_maintenance_costs','auditor_decommission_candidates'])expect(calls(name)).toHaveLength(1)})
 it('AP-UT-FE-02 hides department selector from director',async()=>{const fuel=await setup(false);expect(fuel.queryByLabelText('Departamento')).toBeNull();expect(calls('auditor_fuel_v2')[0][1].p_department_id).toBeNull();expect(screen.getByText(/Mi departamento/)).toBeInTheDocument()})
 it('AP-UT-FE-03 department and top filters do not reload fuel distribution',async()=>{const fuel=await setup();fireEvent.change(fuel.getByLabelText('Departamento'),{target:{value:'7'}});await waitFor(()=>expect(calls('auditor_fuel_v2').at(-1)[1].p_department_id).toBe(7));fireEvent.change(fuel.getByLabelText('Vehículos'),{target:{value:'5'}});await waitFor(()=>expect(calls('auditor_fuel_v2').at(-1)[1].p_top).toBe(5));expect(calls('auditor_fuel_departments')).toHaveLength(1)})
 it('AP-UT-FE-04 threshold does not reload RPCs',async()=>{const fuel=await setup();const before=supabase.rpc.mock.calls.length;fireEvent.change(fuel.getByLabelText(/Límite de gasto mensual/),{target:{value:'500'}});expect(supabase.rpc.mock.calls).toHaveLength(before)})
 it('AP-UT-FE-05 invalid date range does not call fuel RPC',async()=>{const fuel=await setup();fireEvent.change(fuel.getByLabelText('Desde'),{target:{value:'2099-01-01'}});expect(await fuel.findByRole('alert')).toHaveTextContent('Selecciona un intervalo válido');expect(calls('auditor_fuel_v2')).toHaveLength(1);expect(calls('auditor_fuel_departments')).toHaveLength(1)})
})
