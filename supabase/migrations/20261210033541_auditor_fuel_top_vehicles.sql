-- Vehicles with the highest fuel spend in a date range (same access rules as auditor_fuel_v2).
create or replace function public.auditor_fuel_top_vehicles(
  p_start date, p_end date, p_department_id bigint default null, p_top integer default 10
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true;
  if not found or (not global_view and own_department is null) then
    raise exception 'Usuario activo con departamento requerido' using errcode = '42501';
  end if;
  if p_start is null or p_end is null or p_start > p_end or p_end > current_date
     or p_start < current_date - interval '10 years'
     or p_top is null or p_top not in (5, 10, 15)
     or (p_department_id is not null and p_department_id < 1) then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  if not global_view then
    if p_department_id is not null and p_department_id <> own_department then
      raise exception 'Departamento no autorizado' using errcode = '42501';
    end if;
    p_department_id := own_department;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', t.id, 'plate', t.license_plate, 'manufacturer', t.manufacturer, 'model', t.model,
           'department', t.department, 'total', t.total) order by t.total desc, t.id), '[]'::jsonb)
  into result
  from (
    select v.id, v.license_plate, v.manufacturer, v.model, d.name as department,
           sum(fr.amount_dispatched)::numeric as total
    from public.fuel_register fr
    join public.vehicles v on v.id = fr.vehicle_id
    left join public.departments d on d.id = v.department_id
    where fr.dispatch_date between p_start and p_end
      and (p_department_id is null or v.department_id = p_department_id)
    group by v.id, v.license_plate, v.manufacturer, v.model, d.name
    having sum(fr.amount_dispatched) > 0
    order by sum(fr.amount_dispatched) desc, v.id
    limit p_top
  ) t;

  return result;
end;
$$;
revoke all on function public.auditor_fuel_top_vehicles(date, date, bigint, integer) from public, anon;
grant execute on function public.auditor_fuel_top_vehicles(date, date, bigint, integer) to authenticated;