-- Staging-only RPC: list every commerce as a possible supplier.
-- This is separate from listar_comercios_reclamo_pruebas(), which intentionally
-- returns only businesses without an owner account for claim-code issuance.
create or replace function public.listar_comercios_proveedores_pruebas()
returns table(id uuid, nombre text)
language sql
stable
security definer
set search_path = ''
as $function$
  select c.id, c.nombre
  from public.comercios c
  where auth.uid() is not null
    and private.usuario_es_admin_encontralo_ya()
  order by c.nombre;
$function$;

alter function public.listar_comercios_proveedores_pruebas() owner to postgres;
revoke all on function public.listar_comercios_proveedores_pruebas() from public, anon, authenticated, service_role;
grant execute on function public.listar_comercios_proveedores_pruebas() to authenticated;
