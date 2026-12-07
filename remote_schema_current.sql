


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."auditor_dashboard"("p_start" "date", "p_end" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare result jsonb;
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles
    where id = auth.uid() and is_global_viewer is true and is_active is true
  ) then
    raise exception 'Acceso exclusivo para visores globales' using errcode = '42501';
  end if;
  if p_start is null or p_end is null or p_start > p_end or p_end > current_date
     or p_start < current_date - interval '10 years' then
    raise exception 'Intervalo de fechas no válido' using errcode = '22023';
  end if;

  with department_totals as (
    select d.id, d.name, count(v.id)::integer as vehicle_count
    from public.departments d left join public.vehicles v on v.department_id = d.id
    group by d.id, d.name
  ),
  monthly as (
    select gs.month::date as month,
           coalesce(sum(fr.amount_dispatched) filter (
             where fr.dispatch_date >= gs.month::date
               and fr.dispatch_date < (gs.month + interval '1 month')::date
           ), 0)::numeric as total
    from generate_series(date_trunc('month', current_date) - interval '11 months',
                         date_trunc('month', current_date), interval '1 month') gs(month)
    left join public.fuel_register fr
      on fr.dispatch_date >= gs.month::date
     and fr.dispatch_date < (gs.month + interval '1 month')::date
    group by gs.month
  ),
  period_months as (
    select date_trunc('month', fr.dispatch_date)::date as month,
           sum(fr.amount_dispatched)::numeric as total
    from public.fuel_register fr
    where fr.dispatch_date between p_start and p_end
    group by 1
  )
  select jsonb_build_object(
    'departments', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'count', vehicle_count) order by name), '[]'::jsonb) from department_totals),
    'fuel_period', (select coalesce(jsonb_agg(jsonb_build_object('month', month, 'total', total) order by month), '[]'::jsonb) from period_months),
    'fuel_12_months', (select coalesce(jsonb_agg(jsonb_build_object('month', month, 'total', total) order by month), '[]'::jsonb) from monthly),
    'fuel_mean', (select coalesce(avg(total), 0) from monthly),
    'fuel_stddev', (select coalesce(stddev_pop(total), 0) from monthly)
  ) into result;
  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_dashboard"("p_start" "date", "p_end" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_decommission_candidates"("p_age_years" integer DEFAULT 10, "p_idle_days" integer DEFAULT 60, "p_mileage" integer DEFAULT 150000, "p_top" integer DEFAULT 20) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;

  if p_age_years is null or p_age_years < 1 or p_age_years > 100
     or p_idle_days is null or p_idle_days < 1 or p_idle_days > 3650
     or p_mileage is null or p_mileage < 1 or p_mileage > 10000000
     or p_top is null or p_top < 1 or p_top > 100 then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  with scoped as (
    select v.id, v.license_plate, v.manufacturer, v.model, v.year, v.department_id, v.is_active, v.total_mileage
    from public.vehicles v
    where global_view or v.department_id = own_department
  ), trips as (
    select d.vehicle_id, max(d.departure_date) as last_trip, max(d.arrival_mileage) as last_mileage
    from public.daily_register d
    join scoped s on s.id = d.vehicle_id
    group by d.vehicle_id
  ), inc as (
    select s.id as vehicle_id, count(*)::integer as incidents
    from scoped s
    join public.incident_reports ir
      on ir.vehicle_id = s.id
      or (ir.vehicle_id is null and upper(ir.plate) = upper(s.license_plate))
    where ir.created_at >= current_date - interval '12 months'
    group by s.id
  ), calc as (
    select s.id, s.license_plate, s.manufacturer, s.model, s.year, s.is_active,
           dep.name as department_name,
           case when s.year is null then null else extract(year from current_date)::integer - s.year end as age_years,
           t.last_trip,
           greatest(s.total_mileage, t.last_mileage) as mileage,
           coalesce(i.incidents, 0) as incidents
    from scoped s
    left join public.departments dep on dep.id = s.department_id
    left join trips t on t.vehicle_id = s.id
    left join inc i on i.vehicle_id = s.id
  ), flagged as (
    select c.*,
           coalesce(c.age_years >= p_age_years, false) as f_age,
           coalesce(c.last_trip < current_date - p_idle_days, false) as f_idle,
           coalesce(c.mileage >= p_mileage, false) as f_mileage,
           c.incidents > 0 as f_incidents,
           c.is_active is false as f_inactive
    from calc c
  ), scored as (
    select f.*, (f.f_age::integer + f.f_idle::integer + f.f_mileage::integer
                 + f.f_incidents::integer + f.f_inactive::integer) as score
    from flagged f
  ), top_rows as (
    select * from scored where score > 0
    order by score desc, age_years desc nulls last, license_plate
    limit p_top
  )
  select jsonb_build_object(
    'total_vehicles', (select count(*)::integer from scored),
    'with_points', (select count(*)::integer from scored where score > 0),
    'without_mileage', (select count(*)::integer from scored where mileage is null),
    'without_trips', (select count(*)::integer from scored where last_trip is null),
    'candidates', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', t.id,
        'plate', t.license_plate,
        'manufacturer', t.manufacturer,
        'model', t.model,
        'year', t.year,
        'department', t.department_name,
        'age_years', t.age_years,
        'mileage', t.mileage,
        'last_trip', t.last_trip,
        'incidents', t.incidents,
        'is_active', t.is_active,
        'f_age', t.f_age, 'f_idle', t.f_idle, 'f_mileage', t.f_mileage,
        'f_incidents', t.f_incidents, 'f_inactive', t.f_inactive,
        'score', t.score
      ) order by t.score desc, t.age_years desc nulls last, t.license_plate), '[]'::jsonb)
      from top_rows t
    )
  ) into result;

  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_decommission_candidates"("p_age_years" integer, "p_idle_days" integer, "p_mileage" integer, "p_top" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_departments"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;
  if not global_view then
    return jsonb_build_array(
      (select jsonb_build_object('id', d.id, 'name', d.name, 'count', (select count(*) from public.vehicles v where v.department_id = own_department)) from public.departments d where d.id = own_department),
      jsonb_build_object('id', 'rest', 'name', 'Resto de la Flota', 'count', (select count(*) from public.vehicles v where v.department_id <> own_department))
    );
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'count', d.vehicle_count) order by d.name, d.id), '[]'::jsonb)
    from (
      select dep.id, dep.name, count(v.id)::integer as vehicle_count
      from public.departments dep left join public.vehicles v on v.department_id = dep.id
      group by dep.id, dep.name
    ) d
  );
end;
$$;


ALTER FUNCTION "public"."auditor_departments"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_fuel_departments"("p_start" "date", "p_end" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;

  if p_start is null or p_end is null or p_start > p_end
     or p_end > current_date or p_start < current_date - interval '10 years' then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', x.department_id, 'name', x.department_name, 'total', x.total
  ) order by x.total desc, x.department_name), '[]'::jsonb)
  into result
  from (
    select d.id as department_id,
           coalesce(d.name, 'Sin departamento') as department_name,
           sum(fr.amount_dispatched)::numeric as total
    from public.fuel_register fr
    left join public.vehicles v on v.id = fr.vehicle_id
    left join public.departments d on d.id = v.department_id
    where (global_view or v.department_id = own_department)
      and fr.dispatch_date between p_start and p_end
    group by d.id, d.name
    having sum(fr.amount_dispatched) > 0
  ) x;

  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_fuel_departments"("p_start" "date", "p_end" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_fuel_v2"("p_start" "date", "p_end" "date", "p_department_id" bigint DEFAULT NULL::bigint, "p_top" integer DEFAULT NULL::integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;
  if p_start is null or p_end is null or p_start > p_end or p_end > current_date
    or p_start < current_date - interval '10 years' or (p_top is not null and p_top not in (5,10))
    or (p_department_id is not null and p_department_id < 1) then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  if not global_view then
    if p_department_id is not null and p_department_id <> own_department then
      raise exception 'Departamento no autorizado' using errcode = '42501';
    end if;
    p_department_id := own_department;
  end if;
  with eligible_vehicles as (
    select v.id from public.vehicles v
    where p_department_id is null or v.department_id = p_department_id
  ), ranked_vehicles as (
    select fr.vehicle_id, sum(fr.amount_dispatched) as total
    from public.fuel_register fr
    join eligible_vehicles ev on ev.id = fr.vehicle_id
    where fr.dispatch_date between p_start and p_end
    group by fr.vehicle_id
    order by total desc, fr.vehicle_id
    limit p_top
  ), selected_fuel as (
    select fr.dispatch_date, fr.amount_dispatched
    from public.fuel_register fr
    where (
      (p_department_id is null and p_top is null)
      or (p_top is null and fr.vehicle_id in (select id from eligible_vehicles))
      or (p_top is not null and fr.vehicle_id in (select vehicle_id from ranked_vehicles))
    )
  ), period_months as (
    select gs.month::date as month, coalesce(sum(sf.amount_dispatched),0)::numeric as total
    from pg_catalog.generate_series(date_trunc('month', p_start::timestamp), date_trunc('month', p_end::timestamp), interval '1 month') gs(month)
    left join selected_fuel sf on sf.dispatch_date >= gs.month::date and sf.dispatch_date < (gs.month + interval '1 month')::date and sf.dispatch_date between p_start and p_end
    group by gs.month
  ), last12 as (
    select gs.month::date as month, coalesce(sum(sf.amount_dispatched), 0)::numeric as total
    from pg_catalog.generate_series(
      date_trunc('month', current_date) - interval '11 months',
      date_trunc('month', current_date), interval '1 month'
    ) gs(month)
    left join selected_fuel sf on sf.dispatch_date >= gs.month::date
      and sf.dispatch_date < (gs.month + interval '1 month')::date
    group by gs.month
  ), average12 as (
    select avg(total)::numeric as mean, coalesce(var_pop(total), 0)::numeric as variance from last12
  )
  select jsonb_build_object(
    'fuel_period', (select coalesce(jsonb_agg(jsonb_build_object('month', month, 'total', total) order by month), '[]'::jsonb) from period_months),
    'fuel_variance_months', (select coalesce(jsonb_agg(jsonb_build_object('month', l.month, 'squared_deviation', power(l.total - a.mean, 2)) order by l.month), '[]'::jsonb) from last12 l cross join average12 a),
    'fuel_mean', (select mean from average12),
    'fuel_variance', (select variance from average12)
  ) into result;
  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_fuel_v2"("p_start" "date", "p_end" "date", "p_department_id" bigint, "p_top" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_keys"("p_start" "date", "p_end" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;

  if p_start is null or p_end is null or p_start > p_end or p_end > current_date
     or p_start < current_date - interval '10 years' then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  with loans as (
    select k.kr_date, k.return_unknown, k.has_signature, v.department_id
    from public.key_register k
    join public.vehicles v on v.id = k.vehicle_id
    where k.kr_date between p_start and p_end
      and (global_view or v.department_id = own_department)
  ), months as (
    select gs.month::date as month,
           count(l.kr_date)::integer as total,
           count(l.kr_date) filter (where l.return_unknown is true)::integer as unknown_return,
           count(l.kr_date) filter (where l.has_signature is not true)::integer as no_signature
    from pg_catalog.generate_series(
      date_trunc('month', p_start::timestamp), date_trunc('month', p_end::timestamp), interval '1 month'
    ) gs(month)
    left join loans l on l.kr_date >= gs.month::date
      and l.kr_date < (gs.month + interval '1 month')::date
    group by gs.month
  ), departments as (
    select d.id, d.name, count(*)::integer as total
    from loans l
    join public.departments d on d.id = l.department_id
    where global_view
    group by d.id, d.name
  )
  select jsonb_build_object(
    'loans_by_month', (
      select coalesce(jsonb_agg(jsonb_build_object('month', m.month, 'total', m.total) order by m.month), '[]'::jsonb)
      from months m
    ),
    'control_by_month', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'month', m.month, 'total', m.total, 'unknown_return', m.unknown_return, 'no_signature', m.no_signature
      ) order by m.month), '[]'::jsonb)
      from months m
    ),
    'by_department', (
      select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'total', x.total) order by x.total desc, x.name), '[]'::jsonb)
      from departments x
    )
  ) into result;

  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_keys"("p_start" "date", "p_end" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_keys_usage"("p_start" "date", "p_end" "date", "p_top" integer DEFAULT 20) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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

  with loans as (
    select k.vehicle_id, k.kr_date, k.driver_name, k.return_unknown, k.has_signature,
           case when k.return_unknown is not true and k.key_handover is not null
                then extract(epoch from (k.key_handover - k.key_pickup)) / 3600 end as hours,
           v.manufacturer, v.model, v.year, v.license_plate, v.department_id
    from public.key_register k
    join public.vehicles v on v.id = k.vehicle_id
    where k.kr_date between p_start and p_end
      and (global_view or v.department_id = own_department)
  ), by_vehicle as (
    select l.vehicle_id, min(l.manufacturer) as manufacturer, min(l.model) as model,
           min(l.year) as year, min(l.license_plate) as plate, min(d.name) as department,
           count(*)::integer as loans,
           round(coalesce(sum(l.hours), 0)::numeric, 1) as total_hours,
           round(avg(l.hours)::numeric, 1) as avg_hours,
           count(*) filter (where l.return_unknown is true)::integer as unknown_return,
           count(*) filter (where l.has_signature is not true)::integer as no_signature,
           max(l.kr_date) as last_loan
    from loans l
    left join public.departments d on d.id = l.department_id
    group by l.vehicle_id
    order by count(*) desc, l.vehicle_id
    limit p_top
  ), by_driver as (
    select min(trim(l.driver_name)) as driver,
           count(*)::integer as loans,
           count(distinct l.vehicle_id)::integer as vehicles,
           round(coalesce(sum(l.hours), 0)::numeric, 1) as total_hours,
           round(avg(l.hours)::numeric, 1) as avg_hours,
           count(*) filter (where l.return_unknown is true)::integer as unknown_return,
           count(*) filter (where l.has_signature is not true)::integer as no_signature,
           max(l.kr_date) as last_loan
    from loans l
    group by lower(trim(l.driver_name))
    order by count(*) desc, lower(trim(l.driver_name))
    limit p_top
  )
  select jsonb_build_object(
    'vehicles', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', v.vehicle_id, 'manufacturer', v.manufacturer, 'model', v.model, 'year', v.year,
        'plate', v.plate, 'department', v.department, 'loans', v.loans,
        'total_hours', v.total_hours, 'avg_hours', v.avg_hours,
        'unknown_return', v.unknown_return, 'no_signature', v.no_signature, 'last_loan', v.last_loan
      ) order by v.loans desc, v.vehicle_id), '[]'::jsonb) from by_vehicle v
    ),
    'drivers', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'driver', x.driver, 'loans', x.loans, 'vehicles', x.vehicles,
        'total_hours', x.total_hours, 'avg_hours', x.avg_hours,
        'unknown_return', x.unknown_return, 'no_signature', x.no_signature, 'last_loan', x.last_loan
      ) order by x.loans desc, lower(x.driver)), '[]'::jsonb) from by_driver x
    )
  ) into result;

  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_keys_usage"("p_start" "date", "p_end" "date", "p_top" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_maintenance_costs"("p_start" "date", "p_end" "date", "p_top" integer DEFAULT 10) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."auditor_maintenance_costs"("p_start" "date", "p_end" "date", "p_top" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auditor_maintenance_status"("p_start" "date", "p_end" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare result jsonb; global_view boolean; own_department bigint;
begin
  select p.is_global_viewer is true, p.department_id into global_view, own_department
  from public.profiles p where p.id = auth.uid() and p.is_active is true
    and (p.is_global_viewer is true or p.is_director is true);
  if not found or (not global_view and own_department is null) then
    raise exception 'Acceso restringido a directores y visores globales activos; los directores requieren departamento' using errcode = '42501';
  end if;

  if p_start is null or p_end is null or p_start > p_end or p_end > current_date
    or p_start < current_date - interval '10 years' then
    raise exception 'Filtros no válidos' using errcode = '22023';
  end if;

  with statuses(status, label, sort_order) as (
    values ('abierta'::text, 'Abierta'::text, 1),
           ('en_proceso'::text, 'En proceso'::text, 2),
           ('cerrada'::text, 'Cerrada'::text, 3)
  ), counts as (
    select case
      when m.status = 'nueva' then 'abierta'
      when m.status in ('agendada', 'en_taller', 'esperando_piezas') then 'en_proceso'
      when m.status in ('completada', 'cancelada') then 'cerrada'
    end as status, count(*)::integer as count
    from public.maintenance m
    join public.vehicles v on v.id = m.vehicle_id
    where (global_view or v.department_id = own_department)
      and m.created_at >= p_start::timestamptz
      and m.created_at < (p_end + 1)::timestamptz
    group by 1
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'status', s.status, 'label', s.label, 'count', coalesce(c.count, 0)
  ) order by s.sort_order), '[]'::jsonb)
  into result
  from statuses s left join counts c on c.status = s.status;

  return result;
end;
$$;


ALTER FUNCTION "public"."auditor_maintenance_status"("p_start" "date", "p_end" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."fm_can_see_department"("dep" bigint) RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (select 1 from public.profiles where id = auth.uid() and coalesce(is_active, true) and (is_admin or is_global_viewer))
      or exists (select 1 from public.user_permissions up
                 where up.user_id = auth.uid() and up.department_id = dep and up.can_view_vehicle);
$$;


ALTER FUNCTION "public"."fm_can_see_department"("dep" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."fm_is_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (select 1 from public.profiles where id = auth.uid() and is_admin and coalesce(is_active, true));
$$;


ALTER FUNCTION "public"."fm_is_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."fuel_cost_by_day"("p_start" "date", "p_end" "date") RETURNS TABLE("day" "date", "department_id" bigint, "total" numeric)
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select fr.dispatch_date, v.department_id, sum(fr.amount_dispatched)::numeric
  from public.fuel_register fr
  join public.vehicles v on v.id = fr.vehicle_id
  where fr.dispatch_date between p_start and p_end
  group by fr.dispatch_date, v.department_id
  order by fr.dispatch_date;
$$;


ALTER FUNCTION "public"."fuel_cost_by_day"("p_start" "date", "p_end" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  insert into public.profiles (id, first_name, last_name)
  values (new.id,
          coalesce(new.raw_user_meta_data->>'first_name', ''),
          coalesce(new.raw_user_meta_data->>'last_name', ''));
  return new;
end $$;


ALTER FUNCTION "public"."handle_new_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."has_permission"("dept" bigint, "action" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select
    -- Regla original: fila en user_permissions para ese departamento
    exists (
      select 1 from public.user_permissions p
      where p.user_id = auth.uid()
        and p.department_id = dept
        and case action
              when 'view'   then p.can_view_vehicle
              when 'create' then p.can_create_vehicle
              when 'update' then p.can_update_vehicle
              else false
            end
    )
    -- Regla nueva: el auditor ve todos los departamentos (solo ver)
    or (
      action = 'view'
      and exists (
        select 1 from public.profiles pr
        where pr.id = auth.uid()
          and pr.is_global_viewer = true
          and pr.is_active is not false
      )
    );
$$;


ALTER FUNCTION "public"."has_permission"("dept" bigint, "action" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."incident_match_vehicle"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  new.plate := upper(regexp_replace(new.plate, '[^A-Za-z0-9]', '', 'g'));
  select id, department_id into new.vehicle_id, new.department_id from public.vehicles
   where upper(regexp_replace(license_plate, '[^A-Za-z0-9]', '', 'g')) = new.plate
   limit 1;
  new.status := 'nuevo';
  new.created_by := auth.uid();
  return new;
end $$;


ALTER FUNCTION "public"."incident_match_vehicle"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_active_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.is_admin is true
      and coalesce(p.is_active, true) is true
  );
$$;


ALTER FUNCTION "public"."is_active_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select coalesce((select is_admin from profiles where id = auth.uid()), false);
$$;


ALTER FUNCTION "public"."is_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_kiosk"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (select 1 from public.profiles
                 where id = auth.uid() and is_kiosk and coalesce(is_active, true));
$$;


ALTER FUNCTION "public"."is_kiosk"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_mechanic"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (select 1 from public.profiles
                 where id = auth.uid() and is_mechanic and coalesce(is_active, true));
$$;


ALTER FUNCTION "public"."is_mechanic"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."maintenance_after_status"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare open_count int;
begin
  if tg_op = 'INSERT' or new.status is distinct from old.status then
    insert into public.maintenance_events (maintenance_id, status, changed_by)
    values (new.id, new.status, coalesce(auth.uid(), new.created_by));
  end if;

  select count(*) into open_count from public.maintenance
  where vehicle_id = new.vehicle_id and status in ('en_taller', 'esperando_piezas');

  update public.vehicles
     set status = case when open_count > 0 then 'en_mantenimiento' else 'activo' end
   where id = new.vehicle_id and status in ('activo', 'en_mantenimiento');

  return new;
end $$;


ALTER FUNCTION "public"."maintenance_after_status"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."maintenance_set_dates"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  if new.status = 'en_taller' and new.start_date is null then new.start_date := current_date; end if;
  if new.status = 'completada' and new.end_date is null then new.end_date := current_date; end if;
  return new;
end $$;


ALTER FUNCTION "public"."maintenance_set_dates"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."queue_notification_event"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
DECLARE
    current_record jsonb;
    previous_record jsonb;
    event_id bigint;
    function_url text;
    notification_secret text;
    vehicle_plate text;
    vehicle_department bigint;
    month_start date;
    monthly_total numeric;
    historical_average numeric;
    historical_deviation numeric;
    historical_months integer;
    consumption_limit numeric;
BEGIN
    CASE TG_TABLE_NAME

        WHEN 'maintenance' THEN
            IF TG_OP = 'UPDATE' THEN
                IF NOT (
                    (
                        OLD.status IS DISTINCT FROM NEW.status
                        AND NEW.status IN (
                            'agendada',
                            'en_taller',
                            'esperando_piezas',
                            'completada',
                            'cancelada'
                        )
                    )
                    OR (
                        OLD.status = 'agendada'
                        AND NEW.status = 'agendada'
                        AND OLD.scheduled_at IS DISTINCT FROM NEW.scheduled_at
                        AND NEW.scheduled_at IS NOT NULL
                    )
                ) THEN
                    RETURN NEW;
                END IF;

                previous_record := jsonb_build_object(
                    'status', OLD.status,
                    'scheduled_at', OLD.scheduled_at
                );
            END IF;

            SELECT license_plate, department_id
            INTO vehicle_plate, vehicle_department
            FROM public.vehicles
            WHERE id = NEW.vehicle_id;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'vehicle_id', NEW.vehicle_id,
                'license_plate', vehicle_plate,
                'department_id', vehicle_department,
                'folio', NEW.folio,
                'status', NEW.status,
                'scheduled_at', NEW.scheduled_at,
                'assigned_to', NEW.assigned_to,
                'created_by', NEW.created_by,
                'priority', NEW.priority,
                'category', NEW.category,
                'description', NEW.description
            );

        WHEN 'incident_reports' THEN
            IF TG_OP = 'UPDATE' THEN
                IF OLD.status IS NOT DISTINCT FROM NEW.status
                    OR NEW.status <> 'revisado'
                THEN
                    RETURN NEW;
                END IF;

                previous_record := jsonb_build_object(
                    'status', OLD.status
                );
            END IF;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'plate', NEW.plate,
                'department_id', NEW.department_id,
                'created_by', NEW.created_by,
                'status', NEW.status,
                'description', NEW.description
            );

        WHEN 'vehicles' THEN
            IF TG_OP <> 'UPDATE' THEN
                RETURN NEW;
            END IF;

            IF OLD.status IS NOT DISTINCT FROM NEW.status
                OR NEW.status NOT IN (
                    'fuera_de_servicio',
                    'decomisado'
                )
            THEN
                RETURN NEW;
            END IF;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'license_plate', NEW.license_plate,
                'department_id', NEW.department_id,
                'status', NEW.status
            );

            previous_record := jsonb_build_object(
                'status', OLD.status
            );

        WHEN 'fuel_register' THEN
            IF NEW.vehicle_id IS NULL
                OR NEW.liters IS NULL
                OR NEW.liters <= 0
                OR NEW.dispatch_date IS NULL
            THEN
                RETURN NEW;
            END IF;

            month_start := date_trunc(
                'month', NEW.dispatch_date::timestamp
            )::date;

            IF month_start <> date_trunc(
                'month', now() AT TIME ZONE 'America/Puerto_Rico'
            )::date THEN
                RETURN NEW;
            END IF;

            PERFORM pg_catalog.pg_advisory_xact_lock(
                pg_catalog.hashtextextended(
                    'fuel_notification:' || NEW.vehicle_id::text,
                    0
                )
            );

            SELECT
                avg(monthly_liters),
                stddev_pop(monthly_liters),
                count(*)
            INTO
                historical_average,
                historical_deviation,
                historical_months
            FROM (
                SELECT sum(liters) AS monthly_liters
                FROM public.fuel_register
                WHERE vehicle_id = NEW.vehicle_id
                  AND dispatch_date >= month_start - interval '12 months'
                  AND dispatch_date < month_start
                GROUP BY date_trunc('month', dispatch_date::timestamp)
                HAVING sum(liters) > 0
            ) AS history;

            IF historical_months < 3 THEN
                RETURN NEW;
            END IF;

            consumption_limit :=
                historical_average + 2 * historical_deviation;

            SELECT coalesce(sum(liters), 0)
            INTO monthly_total
            FROM public.fuel_register
            WHERE vehicle_id = NEW.vehicle_id
              AND dispatch_date >= month_start
              AND dispatch_date < month_start + interval '1 month';

            IF monthly_total <= consumption_limit THEN
                RETURN NEW;
            END IF;

            SELECT license_plate, department_id
            INTO vehicle_plate, vehicle_department
            FROM public.vehicles
            WHERE id = NEW.vehicle_id;

            current_record := jsonb_build_object(
                'id', NEW.id,
                'vehicle_id', NEW.vehicle_id,
                'license_plate', vehicle_plate,
                'department_id', vehicle_department,
                'month', month_start,
                'monthly_liters', monthly_total,
                'consumption_limit', consumption_limit,
                'description', format(
                    'Consumo mensual registrado: %s litros. Promedio histórico: %s litros. Límite estimado: %s litros.',
                    round(monthly_total, 2),
                    round(historical_average, 2),
                    round(consumption_limit, 2)
                )
            );

        ELSE
            RETURN NEW;

    END CASE;

    INSERT INTO public.notification_outbox (
        source_table,
        record,
        old_record
    )
    VALUES (
        TG_TABLE_NAME,
        current_record,
        previous_record
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO event_id;

    IF event_id IS NULL THEN
        RETURN NEW;
    END IF;

    BEGIN
        SELECT decrypted_secret
        INTO function_url
        FROM vault.decrypted_secrets
        WHERE name = 'notification_function_url';

        SELECT decrypted_secret
        INTO notification_secret
        FROM vault.decrypted_secrets
        WHERE name = 'notification_secret';

        IF function_url IS NOT NULL
            AND notification_secret IS NOT NULL
        THEN
            PERFORM net.http_post(
                url := function_url,
                headers := jsonb_build_object(
                    'Content-Type', 'application/json',
                    'x-notification-secret', notification_secret
                ),
                body := jsonb_build_object(
                    'event_id', event_id
                ),
                timeout_milliseconds := 30000
            );
        END IF;

    EXCEPTION WHEN OTHERS THEN
        UPDATE public.notification_outbox
        SET status = 'failed',
            last_error = 'No se pudo despachar la notificación.'
        WHERE id = event_id;
    END;

    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."queue_notification_event"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rls_auto_enable"() RETURNS "event_trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION "public"."rls_auto_enable"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_is_active"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  new.is_active := new.status <> 'decomisado';
  return new;
end $$;


ALTER FUNCTION "public"."sync_is_active"() OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."daily_register" (
    "id" bigint NOT NULL,
    "scan_id" bigint,
    "vehicle_id" bigint NOT NULL,
    "departure_date" "date",
    "driver_name" "text",
    "user_department" "text",
    "destination" "text",
    "departure_time" time without time zone,
    "departure_mileage" integer,
    "arrival_time" time without time zone,
    "arrival_mileage" integer,
    "has_signature" boolean,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "user_department_id" bigint,
    "is_demo" boolean DEFAULT false NOT NULL,
    CONSTRAINT "daily_arrival_after_departure" CHECK (("arrival_mileage" >= "departure_mileage"))
);


ALTER TABLE "public"."daily_register" OWNER TO "postgres";


ALTER TABLE "public"."daily_register" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."daily_register_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."demo_vehicle_mileage_backup" (
    "vehicle_id" bigint,
    "total_mileage" numeric
);


ALTER TABLE "public"."demo_vehicle_mileage_backup" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."demo_vehicle_price_backup" (
    "vehicle_id" bigint,
    "vehicle_price" numeric(12,2),
    "purchase_date" "date"
);


ALTER TABLE "public"."demo_vehicle_price_backup" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."departments" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "name" "text"
);


ALTER TABLE "public"."departments" OWNER TO "postgres";


ALTER TABLE "public"."departments" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."departments_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."document_scans" (
    "id" bigint NOT NULL,
    "template_id" bigint NOT NULL,
    "vehicle_id" bigint,
    "file_path" "text" NOT NULL,
    "uploaded_by" "uuid" DEFAULT "auth"."uid"(),
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."document_scans" OWNER TO "postgres";


ALTER TABLE "public"."document_scans" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."document_scans_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."document_templates" (
    "id" bigint NOT NULL,
    "slug" "text" NOT NULL,
    "name" "text" NOT NULL,
    "description" "text",
    "target_table" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."document_templates" OWNER TO "postgres";


ALTER TABLE "public"."document_templates" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."document_templates_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."fuel" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "vehicle_id" bigint NOT NULL,
    "fuel_date" "date" NOT NULL,
    "liters" numeric NOT NULL,
    "cost" numeric NOT NULL,
    "fuel_type" "text",
    "supplier_name" "text",
    "driver_name" "text",
    "driver_license_num" "text",
    "vehicle_mileage" integer
);


ALTER TABLE "public"."fuel" OWNER TO "postgres";


ALTER TABLE "public"."fuel" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."fuel_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."fuel_register" (
    "id" bigint NOT NULL,
    "scan_id" bigint,
    "vehicle_id" bigint,
    "control_number" "text" NOT NULL,
    "fuel_type" "text" NOT NULL,
    "dispatch_date" "date" NOT NULL,
    "requesting_department" "text" NOT NULL,
    "amount_requested" numeric(10,2) NOT NULL,
    "requester_name" "text" NOT NULL,
    "requester_license" "text" NOT NULL,
    "plate_on_form" "text",
    "mileage" integer,
    "container_gallons" numeric(10,2),
    "container_equipment" "text",
    "authorized_by" "text" NOT NULL,
    "authorized_signature" boolean NOT NULL,
    "amount_dispatched" numeric(10,2) NOT NULL,
    "liters" numeric(10,2) NOT NULL,
    "employee_name" "text" NOT NULL,
    "employee_license" "text" NOT NULL,
    "employee_signature" boolean NOT NULL,
    "supplier_name" "text" NOT NULL,
    "supplier_signature" boolean NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."fuel_register" OWNER TO "postgres";


ALTER TABLE "public"."fuel_register" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."fuel_register_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."incident_reports" (
    "id" bigint NOT NULL,
    "reporter_name" "text" NOT NULL,
    "plate" "text" NOT NULL,
    "vehicle_id" bigint,
    "department_id" bigint,
    "reporter_department_id" bigint,
    "description" "text" NOT NULL,
    "status" "text" DEFAULT 'nuevo'::"text" NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "incident_reports_description_check" CHECK ((("char_length"("description") >= 5) AND ("char_length"("description") <= 2000))),
    CONSTRAINT "incident_reports_plate_check" CHECK ((("char_length"("plate") >= 2) AND ("char_length"("plate") <= 20))),
    CONSTRAINT "incident_reports_reporter_name_check" CHECK ((("char_length"("reporter_name") >= 2) AND ("char_length"("reporter_name") <= 120))),
    CONSTRAINT "incident_reports_status_check" CHECK (("status" = ANY (ARRAY['nuevo'::"text", 'revisado'::"text"])))
);


ALTER TABLE "public"."incident_reports" OWNER TO "postgres";


ALTER TABLE "public"."incident_reports" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."incident_reports_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."key_register" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "vehicle_id" bigint NOT NULL,
    "kr_date" "date" NOT NULL,
    "departure_time" time without time zone,
    "arrival_time" time without time zone,
    "driver_name" "text" NOT NULL,
    "driver_license_num" "text",
    "destination" "text",
    "passenger_name" "text",
    "user_department" "text",
    "key_pickup" timestamp with time zone NOT NULL,
    "key_handover" timestamp with time zone,
    "user_department_id" bigint,
    "has_signature" boolean DEFAULT false NOT NULL,
    "scan_id" bigint,
    "source" "text" DEFAULT 'papel'::"text" NOT NULL,
    "return_unknown" boolean DEFAULT false NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "signature_path" "text",
    "is_demo" boolean DEFAULT false NOT NULL,
    CONSTRAINT "key_register_source_check" CHECK (("source" = ANY (ARRAY['papel'::"text", 'manual'::"text"]))),
    CONSTRAINT "key_return_after_pickup" CHECK ((("key_handover" IS NULL) OR ("key_handover" >= "key_pickup")))
);


ALTER TABLE "public"."key_register" OWNER TO "postgres";


ALTER TABLE "public"."key_register" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."key_register_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE SEQUENCE IF NOT EXISTS "public"."maintenance_folio_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE "public"."maintenance_folio_seq" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."maintenance" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "vehicle_id" bigint NOT NULL,
    "start_date" "date",
    "end_date" "date",
    "location" "text",
    "description" "text",
    "cost" numeric DEFAULT '0'::numeric NOT NULL,
    "folio" "text" DEFAULT ("nextval"('"public"."maintenance_folio_seq"'::"regclass"))::"text",
    "status" "text" DEFAULT 'nueva'::"text" NOT NULL,
    "category" "text",
    "vehicle_usable" boolean,
    "priority" "text" DEFAULT 'normal'::"text" NOT NULL,
    "reporter_name" "text",
    "reporter_phone" "text",
    "department_id" bigint,
    "photo_path" "text",
    "scheduled_at" timestamp with time zone,
    "assigned_to" "uuid",
    "work_done" "text",
    "mileage" integer,
    "source" "text" DEFAULT 'interno'::"text" NOT NULL,
    "created_by" "uuid",
    "is_demo" boolean DEFAULT false NOT NULL,
    CONSTRAINT "maintenance_category_check" CHECK (("category" = ANY (ARRAY['gomas'::"text", 'frenos'::"text", 'motor'::"text", 'electrico'::"text", 'ac'::"text", 'golpe'::"text", 'otro'::"text"]))),
    CONSTRAINT "maintenance_priority_check" CHECK (("priority" = ANY (ARRAY['normal'::"text", 'urgente'::"text"]))),
    CONSTRAINT "maintenance_source_check" CHECK (("source" = ANY (ARRAY['publico'::"text", 'interno'::"text", 'papel'::"text"]))),
    CONSTRAINT "maintenance_status_check" CHECK (("status" = ANY (ARRAY['nueva'::"text", 'agendada'::"text", 'en_taller'::"text", 'esperando_piezas'::"text", 'completada'::"text", 'cancelada'::"text"])))
);


ALTER TABLE "public"."maintenance" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."maintenance_documents" (
    "id" bigint NOT NULL,
    "maintenance_id" bigint NOT NULL,
    "file_path" "text" NOT NULL,
    "doc_type" "text" DEFAULT 'factura'::"text" NOT NULL,
    "uploaded_by" "uuid" DEFAULT "auth"."uid"(),
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "maintenance_documents_doc_type_check" CHECK (("doc_type" = ANY (ARRAY['factura'::"text", 'cotizacion'::"text", 'foto'::"text", 'otro'::"text"])))
);


ALTER TABLE "public"."maintenance_documents" OWNER TO "postgres";


ALTER TABLE "public"."maintenance_documents" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."maintenance_documents_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."maintenance_events" (
    "id" bigint NOT NULL,
    "maintenance_id" bigint NOT NULL,
    "status" "text" NOT NULL,
    "changed_by" "uuid",
    "changed_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."maintenance_events" OWNER TO "postgres";


ALTER TABLE "public"."maintenance_events" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."maintenance_events_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE "public"."maintenance" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."maintenance_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."maintenance_rate_limit" (
    "id" bigint NOT NULL,
    "ip" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."maintenance_rate_limit" OWNER TO "postgres";


ALTER TABLE "public"."maintenance_rate_limit" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."maintenance_rate_limit_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."notification_outbox" (
    "id" bigint NOT NULL,
    "source_table" "text" NOT NULL,
    "record" "jsonb" NOT NULL,
    "old_record" "jsonb",
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "processed_at" timestamp with time zone,
    "last_error" "text",
    CONSTRAINT "notification_outbox_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'processing'::"text", 'sent'::"text", 'failed'::"text"])))
);


ALTER TABLE "public"."notification_outbox" OWNER TO "postgres";


ALTER TABLE "public"."notification_outbox" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."notification_outbox_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "first_name" "text" NOT NULL,
    "last_name" "text",
    "second_last_name" "text",
    "department_id" bigint,
    "is_admin" boolean DEFAULT false,
    "is_global_viewer" boolean DEFAULT false,
    "is_active" boolean DEFAULT true,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "is_mechanic" boolean DEFAULT false NOT NULL,
    "is_director" boolean DEFAULT false,
    "is_kiosk" boolean DEFAULT false NOT NULL
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."template_columns" (
    "id" bigint NOT NULL,
    "template_id" bigint NOT NULL,
    "sort_order" integer NOT NULL,
    "key" "text" NOT NULL,
    "label" "text" NOT NULL,
    "description" "text",
    "data_type" "text" NOT NULL,
    "db_column" "text" NOT NULL,
    "required" boolean DEFAULT false NOT NULL
);


ALTER TABLE "public"."template_columns" OWNER TO "postgres";


ALTER TABLE "public"."template_columns" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."template_columns_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."template_instructions" (
    "id" bigint NOT NULL,
    "template_id" bigint NOT NULL,
    "sort_order" integer NOT NULL,
    "text" "text" NOT NULL
);


ALTER TABLE "public"."template_instructions" OWNER TO "postgres";


ALTER TABLE "public"."template_instructions" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."template_instructions_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."user_permissions" (
    "id" bigint NOT NULL,
    "user_id" "uuid",
    "department_id" bigint,
    "can_view_vehicle" boolean,
    "can_create_vehicle" boolean,
    "can_update_vehicle" boolean,
    "granted_by" "uuid",
    "granted_at" timestamp with time zone
);


ALTER TABLE "public"."user_permissions" OWNER TO "postgres";


ALTER TABLE "public"."user_permissions" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."user_permissions_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."vehicles" (
    "id" bigint NOT NULL,
    "department_id" bigint NOT NULL,
    "manufacturer" "text",
    "model" "text",
    "year" smallint,
    "license_plate" "text" NOT NULL,
    "is_active" boolean DEFAULT true,
    "total_mileage" numeric,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "image_path" "text",
    "vin" "text",
    "is_in_maintenance" boolean DEFAULT false NOT NULL,
    "status" "text" DEFAULT 'activo'::"text" NOT NULL,
    "vehicle_price" numeric(12,2),
    "purchase_date" "date",
    CONSTRAINT "vehicles_status_check" CHECK (("status" = ANY (ARRAY['activo'::"text", 'en_mantenimiento'::"text", 'fuera_de_servicio'::"text", 'decomisado'::"text"]))),
    CONSTRAINT "vehicles_vehicle_price_nonnegative" CHECK ((("vehicle_price" IS NULL) OR ("vehicle_price" >= (0)::numeric)))
);


ALTER TABLE "public"."vehicles" OWNER TO "postgres";


ALTER TABLE "public"."vehicles" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."vehicles_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_register_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_unique_trip" UNIQUE ("vehicle_id", "departure_date", "departure_time");



ALTER TABLE ONLY "public"."departments"
    ADD CONSTRAINT "departments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."document_scans"
    ADD CONSTRAINT "document_scans_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."document_templates"
    ADD CONSTRAINT "document_templates_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."document_templates"
    ADD CONSTRAINT "document_templates_slug_key" UNIQUE ("slug");



ALTER TABLE ONLY "public"."fuel"
    ADD CONSTRAINT "fuel_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."fuel_register"
    ADD CONSTRAINT "fuel_register_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_no_overlap" EXCLUDE USING "gist" ("vehicle_id" WITH =, "tstzrange"("key_pickup", COALESCE("key_handover", 'infinity'::timestamp with time zone), '[)'::"text") WITH &&);



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_unique_pickup" UNIQUE ("vehicle_id", "key_pickup");



ALTER TABLE ONLY "public"."maintenance_documents"
    ADD CONSTRAINT "maintenance_documents_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."maintenance_events"
    ADD CONSTRAINT "maintenance_events_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_folio_key" UNIQUE ("folio");



ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."maintenance_rate_limit"
    ADD CONSTRAINT "maintenance_rate_limit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."notification_outbox"
    ADD CONSTRAINT "notification_outbox_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."template_columns"
    ADD CONSTRAINT "template_columns_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."template_instructions"
    ADD CONSTRAINT "template_instructions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."user_permissions"
    ADD CONSTRAINT "user_permissions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."vehicles"
    ADD CONSTRAINT "vehicles_license_plate_key" UNIQUE ("license_plate");



ALTER TABLE ONLY "public"."vehicles"
    ADD CONSTRAINT "vehicles_pkey" PRIMARY KEY ("id");



CREATE INDEX "daily_register_vehicle_idx" ON "public"."daily_register" USING "btree" ("vehicle_id");



CREATE INDEX "document_scans_vehicle_idx" ON "public"."document_scans" USING "btree" ("vehicle_id");



CREATE UNIQUE INDEX "fuel_register_control_number_key" ON "public"."fuel_register" USING "btree" ("control_number");



CREATE INDEX "fuel_register_vehicle_idx" ON "public"."fuel_register" USING "btree" ("vehicle_id");



CREATE INDEX "key_register_vehicle_pickup" ON "public"."key_register" USING "btree" ("vehicle_id", "key_pickup");



CREATE UNIQUE INDEX "maintenance_one_open" ON "public"."maintenance" USING "btree" ("vehicle_id", "category") WHERE ("status" <> ALL (ARRAY['completada'::"text", 'cancelada'::"text"]));



CREATE INDEX "maintenance_rate_limit_ip" ON "public"."maintenance_rate_limit" USING "btree" ("ip", "created_at");



CREATE UNIQUE INDEX "notification_fuel_month_unique" ON "public"."notification_outbox" USING "btree" ((("record" ->> 'vehicle_id'::"text")), (("record" ->> 'month'::"text"))) WHERE ("source_table" = 'fuel_register'::"text");



CREATE UNIQUE INDEX "vehicles_vin_key" ON "public"."vehicles" USING "btree" ("vin");



CREATE OR REPLACE TRIGGER "notification_fuel" AFTER INSERT ON "public"."fuel_register" FOR EACH ROW EXECUTE FUNCTION "public"."queue_notification_event"();



CREATE OR REPLACE TRIGGER "notification_incident" AFTER INSERT OR UPDATE ON "public"."incident_reports" FOR EACH ROW EXECUTE FUNCTION "public"."queue_notification_event"();



CREATE OR REPLACE TRIGGER "notification_maintenance" AFTER INSERT OR UPDATE ON "public"."maintenance" FOR EACH ROW EXECUTE FUNCTION "public"."queue_notification_event"();



CREATE OR REPLACE TRIGGER "notification_vehicle" AFTER UPDATE ON "public"."vehicles" FOR EACH ROW EXECUTE FUNCTION "public"."queue_notification_event"();



CREATE OR REPLACE TRIGGER "trg_incident_match_vehicle" BEFORE INSERT ON "public"."incident_reports" FOR EACH ROW EXECUTE FUNCTION "public"."incident_match_vehicle"();



CREATE OR REPLACE TRIGGER "trg_maintenance_after_status" AFTER INSERT OR UPDATE OF "status" ON "public"."maintenance" FOR EACH ROW EXECUTE FUNCTION "public"."maintenance_after_status"();



CREATE OR REPLACE TRIGGER "trg_maintenance_dates" BEFORE INSERT OR UPDATE OF "status" ON "public"."maintenance" FOR EACH ROW EXECUTE FUNCTION "public"."maintenance_set_dates"();



CREATE OR REPLACE TRIGGER "trg_sync_is_active" BEFORE INSERT OR UPDATE OF "status" ON "public"."vehicles" FOR EACH ROW EXECUTE FUNCTION "public"."sync_is_active"();



ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_register_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_register_scan_id_fkey" FOREIGN KEY ("scan_id") REFERENCES "public"."document_scans"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_register_user_department_id_fkey" FOREIGN KEY ("user_department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."daily_register"
    ADD CONSTRAINT "daily_register_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."document_scans"
    ADD CONSTRAINT "document_scans_template_id_fkey" FOREIGN KEY ("template_id") REFERENCES "public"."document_templates"("id");



ALTER TABLE ONLY "public"."document_scans"
    ADD CONSTRAINT "document_scans_uploaded_by_fkey" FOREIGN KEY ("uploaded_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."document_scans"
    ADD CONSTRAINT "document_scans_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."fuel_register"
    ADD CONSTRAINT "fuel_register_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."fuel_register"
    ADD CONSTRAINT "fuel_register_scan_id_fkey" FOREIGN KEY ("scan_id") REFERENCES "public"."document_scans"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."fuel_register"
    ADD CONSTRAINT "fuel_register_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."fuel"
    ADD CONSTRAINT "fuel_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_reporter_department_id_fkey" FOREIGN KEY ("reporter_department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."incident_reports"
    ADD CONSTRAINT "incident_reports_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_scan_id_fkey" FOREIGN KEY ("scan_id") REFERENCES "public"."document_scans"("id");



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_user_department_id_fkey" FOREIGN KEY ("user_department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."key_register"
    ADD CONSTRAINT "key_register_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_assigned_to_fkey" FOREIGN KEY ("assigned_to") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."maintenance_documents"
    ADD CONSTRAINT "maintenance_documents_maintenance_id_fkey" FOREIGN KEY ("maintenance_id") REFERENCES "public"."maintenance"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."maintenance_documents"
    ADD CONSTRAINT "maintenance_documents_uploaded_by_fkey" FOREIGN KEY ("uploaded_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."maintenance_events"
    ADD CONSTRAINT "maintenance_events_maintenance_id_fkey" FOREIGN KEY ("maintenance_id") REFERENCES "public"."maintenance"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."maintenance"
    ADD CONSTRAINT "maintenance_vehicle_id_fkey" FOREIGN KEY ("vehicle_id") REFERENCES "public"."vehicles"("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."template_columns"
    ADD CONSTRAINT "template_columns_template_id_fkey" FOREIGN KEY ("template_id") REFERENCES "public"."document_templates"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."template_instructions"
    ADD CONSTRAINT "template_instructions_template_id_fkey" FOREIGN KEY ("template_id") REFERENCES "public"."document_templates"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."user_permissions"
    ADD CONSTRAINT "user_permissions_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."user_permissions"
    ADD CONSTRAINT "user_permissions_granted_by_fkey" FOREIGN KEY ("granted_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."user_permissions"
    ADD CONSTRAINT "user_permissions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."vehicles"
    ADD CONSTRAINT "vehicles_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."vehicles"
    ADD CONSTRAINT "vehicles_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");



CREATE POLICY "Admins can create departments" ON "public"."departments" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles"
  WHERE (("profiles"."id" = "auth"."uid"()) AND ("profiles"."is_admin" = true) AND ("profiles"."is_active" = true)))));



CREATE POLICY "columns_admin" ON "public"."template_columns" TO "authenticated" USING ("public"."fm_is_admin"()) WITH CHECK ("public"."fm_is_admin"());



CREATE POLICY "columns_read" ON "public"."template_columns" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "daily_admin_delete" ON "public"."daily_register" FOR DELETE TO "authenticated" USING ("public"."fm_is_admin"());



CREATE POLICY "daily_admin_update" ON "public"."daily_register" FOR UPDATE TO "authenticated" USING ("public"."fm_is_admin"()) WITH CHECK ("public"."fm_is_admin"());



CREATE POLICY "daily_insert" ON "public"."daily_register" FOR INSERT TO "authenticated" WITH CHECK ((("created_by" = "auth"."uid"()) AND "public"."fm_can_see_department"(( SELECT "v"."department_id"
   FROM "public"."vehicles" "v"
  WHERE ("v"."id" = "daily_register"."vehicle_id")))));



ALTER TABLE "public"."daily_register" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "daily_select" ON "public"."daily_register" FOR SELECT TO "authenticated" USING ((("created_by" = "auth"."uid"()) OR "public"."fm_can_see_department"(( SELECT "v"."department_id"
   FROM "public"."vehicles" "v"
  WHERE ("v"."id" = "daily_register"."vehicle_id"))) OR (("user_department_id" IS NOT NULL) AND "public"."fm_can_see_department"("user_department_id"))));



ALTER TABLE "public"."demo_vehicle_mileage_backup" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."demo_vehicle_price_backup" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "dep_admin" ON "public"."departments" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "dep_select" ON "public"."departments" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."departments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "departments_admin_delete" ON "public"."departments" FOR DELETE TO "authenticated" USING ("public"."is_active_admin"());



CREATE POLICY "departments_admin_insert" ON "public"."departments" FOR INSERT TO "authenticated" WITH CHECK ("public"."is_active_admin"());



CREATE POLICY "departments_admin_update" ON "public"."departments" FOR UPDATE TO "authenticated" USING ("public"."is_active_admin"()) WITH CHECK ("public"."is_active_admin"());



CREATE POLICY "departments_authenticated_select" ON "public"."departments" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "departments_public_read" ON "public"."departments" FOR SELECT TO "anon" USING (true);



ALTER TABLE "public"."document_scans" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."document_templates" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."fuel" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fuel_admin_delete" ON "public"."fuel_register" FOR DELETE TO "authenticated" USING ("public"."fm_is_admin"());



CREATE POLICY "fuel_admin_update" ON "public"."fuel_register" FOR UPDATE TO "authenticated" USING ("public"."fm_is_admin"()) WITH CHECK ("public"."fm_is_admin"());



CREATE POLICY "fuel_insert" ON "public"."fuel_register" FOR INSERT TO "authenticated" WITH CHECK ((("created_by" = "auth"."uid"()) AND "public"."fm_can_see_department"(( SELECT "v"."department_id"
   FROM "public"."vehicles" "v"
  WHERE ("v"."id" = "fuel_register"."vehicle_id")))));



ALTER TABLE "public"."fuel_register" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fuel_select" ON "public"."fuel_register" FOR SELECT TO "authenticated" USING ((("created_by" = "auth"."uid"()) OR "public"."fm_can_see_department"(( SELECT "v"."department_id"
   FROM "public"."vehicles" "v"
  WHERE ("v"."id" = "fuel_register"."vehicle_id")))));



CREATE POLICY "incident_insert" ON "public"."incident_reports" FOR INSERT TO "authenticated", "anon" WITH CHECK (true);



ALTER TABLE "public"."incident_reports" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "incident_select" ON "public"."incident_reports" FOR SELECT TO "authenticated" USING (((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."is_admin" OR "p"."is_global_viewer")))) OR (EXISTS ( SELECT 1
   FROM "public"."user_permissions" "up"
  WHERE (("up"."user_id" = "auth"."uid"()) AND "up"."can_view_vehicle" AND ("up"."department_id" = ANY (ARRAY["incident_reports"."department_id", "incident_reports"."reporter_department_id"])))))));



CREATE POLICY "incident_update" ON "public"."incident_reports" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."is_admin" OR "p"."is_mechanic")))));



CREATE POLICY "insert_key_register" ON "public"."key_register" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."vehicles" "v"
  WHERE (("v"."id" = "key_register"."vehicle_id") AND "public"."has_permission"("v"."department_id", 'update'::"text")))));



CREATE POLICY "instructions_admin" ON "public"."template_instructions" TO "authenticated" USING ("public"."fm_is_admin"()) WITH CHECK ("public"."fm_is_admin"());



CREATE POLICY "instructions_read" ON "public"."template_instructions" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."key_register" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "kiosk_insert_keys" ON "public"."key_register" FOR INSERT TO "authenticated" WITH CHECK (("public"."is_kiosk"() AND ("created_by" = "auth"."uid"())));



CREATE POLICY "kiosk_read_departments" ON "public"."departments" FOR SELECT TO "authenticated" USING ("public"."is_kiosk"());



CREATE POLICY "kiosk_read_vehicles" ON "public"."vehicles" FOR SELECT TO "authenticated" USING ("public"."is_kiosk"());



CREATE POLICY "kiosk_return_keys" ON "public"."key_register" FOR UPDATE TO "authenticated" USING (("public"."is_kiosk"() AND ("key_handover" IS NULL))) WITH CHECK ("public"."is_kiosk"());



CREATE POLICY "kiosk_select_keys" ON "public"."key_register" FOR SELECT TO "authenticated" USING (("public"."is_kiosk"() AND ("key_handover" IS NULL)));



ALTER TABLE "public"."maintenance" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "maintenance_docs_insert" ON "public"."maintenance_documents" FOR INSERT WITH CHECK (("public"."is_mechanic"() OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND "p"."is_admin")))));



CREATE POLICY "maintenance_docs_select" ON "public"."maintenance_documents" FOR SELECT USING ((EXISTS ( SELECT 1
   FROM "public"."maintenance" "m"
  WHERE ("m"."id" = "maintenance_documents"."maintenance_id"))));



ALTER TABLE "public"."maintenance_documents" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."maintenance_events" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "maintenance_events_select" ON "public"."maintenance_events" FOR SELECT USING ((EXISTS ( SELECT 1
   FROM "public"."maintenance" "m"
  WHERE ("m"."id" = "maintenance_events"."maintenance_id"))));



ALTER TABLE "public"."maintenance_rate_limit" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "maintenance_select" ON "public"."maintenance" FOR SELECT USING (("public"."is_mechanic"() OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."is_admin" OR "p"."is_global_viewer")))) OR (EXISTS ( SELECT 1
   FROM ("public"."vehicles" "v"
     JOIN "public"."user_permissions" "up" ON (("up"."department_id" = "v"."department_id")))
  WHERE (("v"."id" = "maintenance"."vehicle_id") AND ("up"."user_id" = "auth"."uid"()) AND "up"."can_view_vehicle")))));



CREATE POLICY "maintenance_update" ON "public"."maintenance" FOR UPDATE USING (("public"."is_mechanic"() OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND "p"."is_admin")))));



ALTER TABLE "public"."notification_outbox" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "perm_admin" ON "public"."user_permissions" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "perm_select" ON "public"."user_permissions" FOR SELECT TO "authenticated" USING ((("user_id" = "auth"."uid"()) OR "public"."is_admin"()));



CREATE POLICY "permissions_admin_delete" ON "public"."user_permissions" FOR DELETE TO "authenticated" USING ("public"."is_active_admin"());



CREATE POLICY "permissions_admin_insert" ON "public"."user_permissions" FOR INSERT TO "authenticated" WITH CHECK (("public"."is_active_admin"() AND (("granted_by" IS NULL) OR ("granted_by" = "auth"."uid"()))));



CREATE POLICY "permissions_admin_update" ON "public"."user_permissions" FOR UPDATE TO "authenticated" USING ("public"."is_active_admin"()) WITH CHECK (("public"."is_active_admin"() AND (("granted_by" IS NULL) OR ("granted_by" = "auth"."uid"()))));



CREATE POLICY "permissions_select_self_or_admin" ON "public"."user_permissions" FOR SELECT TO "authenticated" USING ((("user_id" = "auth"."uid"()) OR "public"."is_active_admin"()));



CREATE POLICY "prof_admin" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "prof_select" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("id" = "auth"."uid"()) OR "public"."is_admin"()));



ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles_admin_insert" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK ("public"."is_active_admin"());



CREATE POLICY "profiles_admin_update" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ("public"."is_active_admin"()) WITH CHECK ("public"."is_active_admin"());



CREATE POLICY "profiles_select_self_or_admin" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("id" = "auth"."uid"()) OR "public"."is_active_admin"()));



CREATE POLICY "scans_insert" ON "public"."document_scans" FOR INSERT TO "authenticated" WITH CHECK (("uploaded_by" = "auth"."uid"()));



CREATE POLICY "scans_select" ON "public"."document_scans" FOR SELECT TO "authenticated" USING ((("uploaded_by" = "auth"."uid"()) OR "public"."fm_is_admin"() OR (("vehicle_id" IS NOT NULL) AND "public"."fm_can_see_department"(( SELECT "v"."department_id"
   FROM "public"."vehicles" "v"
  WHERE ("v"."id" = "document_scans"."vehicle_id"))))));



CREATE POLICY "scans_update" ON "public"."document_scans" FOR UPDATE TO "authenticated" USING ((("uploaded_by" = "auth"."uid"()) OR "public"."fm_is_admin"())) WITH CHECK ((("uploaded_by" = "auth"."uid"()) OR "public"."fm_is_admin"()));



CREATE POLICY "select_fuel" ON "public"."fuel" FOR SELECT TO "authenticated" USING (("public"."is_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."vehicles" "v"
  WHERE (("v"."id" = "fuel"."vehicle_id") AND "public"."has_permission"("v"."department_id", 'view'::"text"))))));



CREATE POLICY "select_key_register" ON "public"."key_register" FOR SELECT TO "authenticated" USING (("public"."is_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."vehicles" "v"
  WHERE (("v"."id" = "key_register"."vehicle_id") AND "public"."has_permission"("v"."department_id", 'view'::"text"))))));



CREATE POLICY "select_maintenance" ON "public"."maintenance" FOR SELECT TO "authenticated" USING (("public"."is_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."vehicles" "v"
  WHERE (("v"."id" = "maintenance"."vehicle_id") AND "public"."has_permission"("v"."department_id", 'view'::"text"))))));



ALTER TABLE "public"."template_columns" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."template_instructions" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "templates_admin" ON "public"."document_templates" TO "authenticated" USING ("public"."fm_is_admin"()) WITH CHECK ("public"."fm_is_admin"());



CREATE POLICY "templates_read" ON "public"."document_templates" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."user_permissions" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "veh_insert" ON "public"."vehicles" FOR INSERT TO "authenticated" WITH CHECK (("public"."is_admin"() OR "public"."has_permission"("department_id", 'create'::"text")));



CREATE POLICY "veh_select" ON "public"."vehicles" FOR SELECT TO "authenticated" USING (("public"."is_admin"() OR "public"."has_permission"("department_id", 'view'::"text")));



CREATE POLICY "veh_update" ON "public"."vehicles" FOR UPDATE TO "authenticated" USING (("public"."is_admin"() OR "public"."has_permission"("department_id", 'update'::"text")));



ALTER TABLE "public"."vehicles" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_dashboard"("p_start" "date", "p_end" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_dashboard"("p_start" "date", "p_end" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_dashboard"("p_start" "date", "p_end" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_decommission_candidates"("p_age_years" integer, "p_idle_days" integer, "p_mileage" integer, "p_top" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_decommission_candidates"("p_age_years" integer, "p_idle_days" integer, "p_mileage" integer, "p_top" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_decommission_candidates"("p_age_years" integer, "p_idle_days" integer, "p_mileage" integer, "p_top" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_departments"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_departments"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_departments"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_fuel_departments"("p_start" "date", "p_end" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_fuel_departments"("p_start" "date", "p_end" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_fuel_departments"("p_start" "date", "p_end" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_fuel_v2"("p_start" "date", "p_end" "date", "p_department_id" bigint, "p_top" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_fuel_v2"("p_start" "date", "p_end" "date", "p_department_id" bigint, "p_top" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_fuel_v2"("p_start" "date", "p_end" "date", "p_department_id" bigint, "p_top" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_keys"("p_start" "date", "p_end" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_keys"("p_start" "date", "p_end" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_keys"("p_start" "date", "p_end" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_keys_usage"("p_start" "date", "p_end" "date", "p_top" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_keys_usage"("p_start" "date", "p_end" "date", "p_top" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_keys_usage"("p_start" "date", "p_end" "date", "p_top" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_maintenance_costs"("p_start" "date", "p_end" "date", "p_top" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_maintenance_costs"("p_start" "date", "p_end" "date", "p_top" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_maintenance_costs"("p_start" "date", "p_end" "date", "p_top" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."auditor_maintenance_status"("p_start" "date", "p_end" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auditor_maintenance_status"("p_start" "date", "p_end" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."auditor_maintenance_status"("p_start" "date", "p_end" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."fm_can_see_department"("dep" bigint) TO "anon";
GRANT ALL ON FUNCTION "public"."fm_can_see_department"("dep" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."fm_can_see_department"("dep" bigint) TO "service_role";



GRANT ALL ON FUNCTION "public"."fm_is_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."fm_is_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."fm_is_admin"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."fuel_cost_by_day"("p_start" "date", "p_end" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."fuel_cost_by_day"("p_start" "date", "p_end" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."fuel_cost_by_day"("p_start" "date", "p_end" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "service_role";



GRANT ALL ON FUNCTION "public"."has_permission"("dept" bigint, "action" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."has_permission"("dept" bigint, "action" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."has_permission"("dept" bigint, "action" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."incident_match_vehicle"() TO "anon";
GRANT ALL ON FUNCTION "public"."incident_match_vehicle"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."incident_match_vehicle"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."is_active_admin"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_active_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_active_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_active_admin"() TO "service_role";



GRANT ALL ON FUNCTION "public"."is_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_admin"() TO "service_role";



GRANT ALL ON FUNCTION "public"."is_kiosk"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_kiosk"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_kiosk"() TO "service_role";



GRANT ALL ON FUNCTION "public"."is_mechanic"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_mechanic"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_mechanic"() TO "service_role";



GRANT ALL ON FUNCTION "public"."maintenance_after_status"() TO "anon";
GRANT ALL ON FUNCTION "public"."maintenance_after_status"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."maintenance_after_status"() TO "service_role";



GRANT ALL ON FUNCTION "public"."maintenance_set_dates"() TO "anon";
GRANT ALL ON FUNCTION "public"."maintenance_set_dates"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."maintenance_set_dates"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."queue_notification_event"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."queue_notification_event"() TO "service_role";



GRANT ALL ON FUNCTION "public"."rls_auto_enable"() TO "anon";
GRANT ALL ON FUNCTION "public"."rls_auto_enable"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."rls_auto_enable"() TO "service_role";



GRANT ALL ON FUNCTION "public"."sync_is_active"() TO "anon";
GRANT ALL ON FUNCTION "public"."sync_is_active"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."sync_is_active"() TO "service_role";



GRANT ALL ON TABLE "public"."daily_register" TO "anon";
GRANT ALL ON TABLE "public"."daily_register" TO "authenticated";
GRANT ALL ON TABLE "public"."daily_register" TO "service_role";



GRANT ALL ON SEQUENCE "public"."daily_register_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."daily_register_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."daily_register_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."demo_vehicle_mileage_backup" TO "anon";
GRANT ALL ON TABLE "public"."demo_vehicle_mileage_backup" TO "authenticated";
GRANT ALL ON TABLE "public"."demo_vehicle_mileage_backup" TO "service_role";



GRANT ALL ON TABLE "public"."demo_vehicle_price_backup" TO "anon";
GRANT ALL ON TABLE "public"."demo_vehicle_price_backup" TO "authenticated";
GRANT ALL ON TABLE "public"."demo_vehicle_price_backup" TO "service_role";



GRANT ALL ON TABLE "public"."departments" TO "anon";
GRANT ALL ON TABLE "public"."departments" TO "authenticated";
GRANT ALL ON TABLE "public"."departments" TO "service_role";



GRANT ALL ON SEQUENCE "public"."departments_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."departments_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."departments_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."document_scans" TO "anon";
GRANT ALL ON TABLE "public"."document_scans" TO "authenticated";
GRANT ALL ON TABLE "public"."document_scans" TO "service_role";



GRANT ALL ON SEQUENCE "public"."document_scans_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."document_scans_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."document_scans_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."document_templates" TO "anon";
GRANT ALL ON TABLE "public"."document_templates" TO "authenticated";
GRANT ALL ON TABLE "public"."document_templates" TO "service_role";



GRANT ALL ON SEQUENCE "public"."document_templates_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."document_templates_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."document_templates_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."fuel" TO "anon";
GRANT ALL ON TABLE "public"."fuel" TO "authenticated";
GRANT ALL ON TABLE "public"."fuel" TO "service_role";



GRANT ALL ON SEQUENCE "public"."fuel_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."fuel_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."fuel_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."fuel_register" TO "anon";
GRANT ALL ON TABLE "public"."fuel_register" TO "authenticated";
GRANT ALL ON TABLE "public"."fuel_register" TO "service_role";



GRANT ALL ON SEQUENCE "public"."fuel_register_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."fuel_register_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."fuel_register_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."incident_reports" TO "anon";
GRANT ALL ON TABLE "public"."incident_reports" TO "authenticated";
GRANT ALL ON TABLE "public"."incident_reports" TO "service_role";



GRANT ALL ON SEQUENCE "public"."incident_reports_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."incident_reports_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."incident_reports_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."key_register" TO "anon";
GRANT ALL ON TABLE "public"."key_register" TO "authenticated";
GRANT ALL ON TABLE "public"."key_register" TO "service_role";



GRANT ALL ON SEQUENCE "public"."key_register_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."key_register_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."key_register_id_seq" TO "service_role";



GRANT ALL ON SEQUENCE "public"."maintenance_folio_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."maintenance_folio_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."maintenance_folio_seq" TO "service_role";



GRANT ALL ON TABLE "public"."maintenance" TO "anon";
GRANT ALL ON TABLE "public"."maintenance" TO "authenticated";
GRANT ALL ON TABLE "public"."maintenance" TO "service_role";



GRANT ALL ON TABLE "public"."maintenance_documents" TO "anon";
GRANT ALL ON TABLE "public"."maintenance_documents" TO "authenticated";
GRANT ALL ON TABLE "public"."maintenance_documents" TO "service_role";



GRANT ALL ON SEQUENCE "public"."maintenance_documents_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."maintenance_documents_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."maintenance_documents_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."maintenance_events" TO "anon";
GRANT ALL ON TABLE "public"."maintenance_events" TO "authenticated";
GRANT ALL ON TABLE "public"."maintenance_events" TO "service_role";



GRANT ALL ON SEQUENCE "public"."maintenance_events_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."maintenance_events_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."maintenance_events_id_seq" TO "service_role";



GRANT ALL ON SEQUENCE "public"."maintenance_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."maintenance_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."maintenance_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."maintenance_rate_limit" TO "anon";
GRANT ALL ON TABLE "public"."maintenance_rate_limit" TO "authenticated";
GRANT ALL ON TABLE "public"."maintenance_rate_limit" TO "service_role";



GRANT ALL ON SEQUENCE "public"."maintenance_rate_limit_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."maintenance_rate_limit_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."maintenance_rate_limit_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."notification_outbox" TO "service_role";



GRANT ALL ON SEQUENCE "public"."notification_outbox_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."notification_outbox_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."notification_outbox_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "anon";
GRANT ALL ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."template_columns" TO "anon";
GRANT ALL ON TABLE "public"."template_columns" TO "authenticated";
GRANT ALL ON TABLE "public"."template_columns" TO "service_role";



GRANT ALL ON SEQUENCE "public"."template_columns_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."template_columns_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."template_columns_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."template_instructions" TO "anon";
GRANT ALL ON TABLE "public"."template_instructions" TO "authenticated";
GRANT ALL ON TABLE "public"."template_instructions" TO "service_role";



GRANT ALL ON SEQUENCE "public"."template_instructions_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."template_instructions_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."template_instructions_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."user_permissions" TO "anon";
GRANT ALL ON TABLE "public"."user_permissions" TO "authenticated";
GRANT ALL ON TABLE "public"."user_permissions" TO "service_role";



GRANT ALL ON SEQUENCE "public"."user_permissions_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."user_permissions_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."user_permissions_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."vehicles" TO "anon";
GRANT ALL ON TABLE "public"."vehicles" TO "authenticated";
GRANT ALL ON TABLE "public"."vehicles" TO "service_role";



GRANT ALL ON SEQUENCE "public"."vehicles_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."vehicles_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."vehicles_id_seq" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";







