-- Aprobación administrativa de nuevos comercios.
-- Las filas existentes conservan su estado; los nuevos registros nacen pendientes.
-- Solo la cuenta administradora puede cambiar el estado de publicación.

alter table public.comercios
  alter column estado_publicacion set default 'pendiente';

alter table public.comercios
  drop constraint if exists comercios_estado_publicacion_check;

alter table public.comercios
  add constraint comercios_estado_publicacion_check
  check (estado_publicacion in ('pendiente','activo','rechazado','pausado','suspendido'));

create or replace function private.proteger_estado_publicacion_comercio()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.usuario_es_admin_encontralo_ya() then
    if tg_op = 'INSERT' then
      new.estado_publicacion := 'pendiente';
    elsif new.estado_publicacion is distinct from old.estado_publicacion then
      raise exception 'Solo administración puede cambiar el estado de publicación del comercio.'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.proteger_estado_publicacion_comercio() from public, anon, authenticated;

create or replace function public.administrar_estado_comercio(p_comercio_id uuid, p_estado text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_nombre text;
begin
  if not private.usuario_es_admin_encontralo_ya() then
    raise exception 'Acceso reservado a administración' using errcode = '42501';
  end if;

  if p_estado not in ('pendiente','activo','rechazado','pausado','suspendido') then
    raise exception 'Estado de comercio no válido.' using errcode = '22023';
  end if;

  update public.comercios
     set estado_publicacion = p_estado
   where id = p_comercio_id
   returning nombre into v_nombre;

  if not found then
    raise exception 'No encontramos ese comercio.' using errcode = 'P0002';
  end if;

  return jsonb_build_object('ok', true, 'nombre', v_nombre, 'estado', p_estado);
end;
$$;
revoke all on function public.administrar_estado_comercio(uuid,text) from public, anon;
grant execute on function public.administrar_estado_comercio(uuid,text) to authenticated;
