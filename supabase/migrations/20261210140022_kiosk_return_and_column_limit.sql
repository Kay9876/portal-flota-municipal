-- Key kiosk fixes (pgTAP KK-UT-DB-16 and KK-UT-DB-19).
--
drop policy if exists kiosk_select_keys on public.key_register;
create policy kiosk_select_keys on public.key_register
for select to authenticated
using (public.is_kiosk() and (key_handover is null or key_handover > now() - interval '5 minutes'));

create or replace function public.kiosk_limit_key_updates()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_kiosk()
     and (to_jsonb(new) - 'key_handover' - 'return_mileage') is distinct from (to_jsonb(old) - 'key_handover' - 'return_mileage') then
    raise exception 'Una cuenta de kiosco solo puede registrar la devolución de la llave.' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_kiosk_limit_key_updates on public.key_register;
create trigger trg_kiosk_limit_key_updates
before update on public.key_register
for each row execute function public.kiosk_limit_key_updates();

-- Undo if the migration has to be reverted 
drop trigger if exists trg_kiosk_limit_key_updates on public.key_register;
drop function if exists public.kiosk_limit_key_updates();
drop policy if exists kiosk_select_keys on public.key_register;
create policy kiosk_select_keys on public.key_register
for select to authenticated
using (public.is_kiosk() and (key_handover is null));