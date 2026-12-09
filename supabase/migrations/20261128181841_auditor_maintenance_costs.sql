create or replace function public.auditor_maintenance_costs(p_start date, p_end date, p_top integer default 10)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;

  if p_start is null or p_end is null or p_start > p_end or p_end > current_date
     or p_start < current_date - interval '10 years'
     or p_top is null or p_top < 1 or p_top > 200 then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  with done as (
    select m.id, m.vehicle_id, m.cost,
           coalesce(m.end_date, m.start_date, (m.created_at at time zone 'America/Puerto_Rico')::date) as eff_date,
           case when m.end_date is not null and m.start_date is not null and m.end_date >= m.start_date
                then m.end_date - m.start_date end as days_in_service,
           v.manufacturer, v.model, v.year, v.license_plate, v.department_id
    from public.maintenance m
    join public.vehicles v on v.id = m.vehicle_id
    where m.status = 'completada'
      and (global_view or v.department_id = own_department)
  ), in_range as (
    select * from done where eff_date between p_start and p_end
  ), months as (
    select gs.month::date as month,
           round(coalesce(sum(r.cost), 0)::numeric, 2) as total_cost,
           count(r.id)::integer as requests
    from pg_catalog.generate_series(
      date_trunc('month', p_start::timestamp), date_trunc('month', p_end::timestamp), interval '1 month'
    ) gs(month)
    left join in_range r on r.eff_date >= gs.month::date
      and r.eff_date < (gs.month + interval '1 month')::date
    group by gs.month
  ), by_vehicle as (
    select r.vehicle_id, min(r.manufacturer) as manufacturer, min(r.model) as model,
           min(r.year) as year, min(r.license_plate) as plate, min(d.name) as department,
           count(*)::integer as requests,
           round(sum(r.cost)::numeric, 2) as total_cost,
           round(avg(r.cost)::numeric, 2) as avg_cost,
           max(r.eff_date) as last_service
    from in_range r
    left join public.departments d on d.id = r.department_id
    group by r.vehicle_id
    order by sum(r.cost) desc, r.vehicle_id
    limit p_top
  )
  select jsonb_build_object(
    'summary', jsonb_build_object(
      'total_cost', (select round(coalesce(sum(cost), 0)::numeric, 2) from in_range),
      'requests', (select count(*) from in_range),
      'vehicles', (select count(distinct vehicle_id) from in_range),
      'avg_cost', (select round(avg(cost)::numeric, 2) from in_range),
      'avg_days', (select round(avg(days_in_service)::numeric, 1) from in_range)
    ),
    'cost_by_month', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'month', m.month, 'total_cost', m.total_cost, 'requests', m.requests
      ) order by m.month), '[]'::jsonb) from months m
    ),
    'vehicles', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', v.vehicle_id, 'manufacturer', v.manufacturer, 'model', v.model, 'year', v.year,
        'plate', v.plate, 'department', v.department, 'requests', v.requests,
        'total_cost', v.total_cost, 'avg_cost', v.avg_cost, 'last_service', v.last_service
      ) order by v.total_cost desc, v.vehicle_id), '[]'::jsonb) from by_vehicle v
    )
  ) into result;

  return result;
end;
$$;

revoke all on function public.auditor_maintenance_costs(date, date, integer) from public, anon;
grant execute on function public.auditor_maintenance_costs(date, date, integer) to authenticated;