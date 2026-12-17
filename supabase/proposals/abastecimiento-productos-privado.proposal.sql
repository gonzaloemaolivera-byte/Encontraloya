-- PROPUESTA NO EJECUTABLE EN PRODUCCION
-- Ubicacion deliberada fuera de supabase/migrations/.
-- Requiere revision, pruebas y aprobacion explicita antes de convertirse en migracion.
--
-- Guarda datos privados de abastecimiento. No agregar columnas de costo a
-- public.productos: esa tabla alimenta el catalogo publico.

begin;

create table if not exists private.abastecimiento_productos (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null unique
    references public.productos(id) on delete restrict,
  proveedor_comercio_id uuid
    references public.comercios(id) on delete restrict,

  costo_compra numeric(14,2) not null
    check (costo_compra > 0),
  moneda_costo text not null default 'ARS'
    check (moneda_costo in ('ARS','USD')),

  estado_disponibilidad text not null default 'por_confirmar'
    check (estado_disponibilidad in (
      'por_confirmar','disponible','sin_stock','pausado'
    )),
  modalidad_entrega text not null default 'por_acordar'
    check (modalidad_entrega in (
      'por_acordar','retiro','envio_por_comercio','despacho_directo'
    )),
  costo_envio_estimado numeric(14,2)
    check (costo_envio_estimado is null or costo_envio_estimado >= 0),
  moneda_envio text
    check (moneda_envio is null or moneda_envio in ('ARS','USD')),

  referencia_proveedor text,
  condiciones_privadas text,
  ultima_confirmacion_at timestamptz,
  creado_at timestamptz not null default now(),
  actualizado_at timestamptz not null default now(),

  constraint abastecimiento_envio_moneda_coherente
    check (costo_envio_estimado is null or moneda_envio is not null)
);

comment on table private.abastecimiento_productos is
  'Datos privados de costos y abastecimiento. Acceso solo mediante funciones de servidor autorizadas.';
comment on column private.abastecimiento_productos.costo_compra is
  'Costo privado acordado con el proveedor; nunca exponer en consultas publicas.';
comment on column private.abastecimiento_productos.condiciones_privadas is
  'Notas privadas de reserva, despacho, pago y condiciones con el proveedor.';

alter table private.abastecimiento_productos enable row level security;
alter table private.abastecimiento_productos force row level security;

-- Sin politicas para roles de aplicacion y sin acceso directo a la tabla.
-- Las futuras RPC SECURITY DEFINER deberan validar private.usuario_es_admin_encontralo_ya().
revoke all on table private.abastecimiento_productos
  from public, anon, authenticated, service_role;

commit;


-- RPC administrativa propuesta: consultar abastecimiento privado.
-- Solo usuarios autenticados que superen el helper administrativo.
create or replace function public.admin_listar_abastecimiento_producto(
  p_producto_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if auth.uid() is null
     or not private.usuario_es_admin_encontralo_ya() then
    raise exception 'Acceso reservado a administración'
      using errcode = '42501';
  end if;

  select coalesce(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'producto_id', p.id,
        'producto_nombre', p.nombre,
        'producto_precio_publico', p.precio,
        'producto_moneda_publica', p.moneda,
        'comercio_publicador_id', p.comercio_id,
        'proveedor_comercio_id', a.proveedor_comercio_id,
        'costo_compra', a.costo_compra,
        'moneda_costo', a.moneda_costo,
        'estado_disponibilidad', a.estado_disponibilidad,
        'modalidad_entrega', a.modalidad_entrega,
        'costo_envio_estimado', a.costo_envio_estimado,
        'moneda_envio', a.moneda_envio,
        'referencia_proveedor', a.referencia_proveedor,
        'condiciones_privadas', a.condiciones_privadas,
        'ultima_confirmacion_at', a.ultima_confirmacion_at,
        'actualizado_at', a.actualizado_at
      )
    ),
    '[]'::jsonb
  )
  into v_result
  from private.abastecimiento_productos a
  join public.productos p on p.id = a.producto_id
  where p.tipo = 'producto'
    and (p_producto_id is null or p.id = p_producto_id);

  return v_result;
end;
$function$;

-- RPC administrativa propuesta: alta/actualización del registro privado.
-- La disponibilidad comienza por confirmar; solo se marca disponible cuando
-- administración confirma explícitamente el abastecimiento con el proveedor.
create or replace function public.admin_guardar_abastecimiento_producto(
  p_producto_id uuid,
  p_proveedor_comercio_id uuid,
  p_costo_compra numeric,
  p_moneda_costo text default 'ARS',
  p_estado_disponibilidad text default 'por_confirmar',
  p_modalidad_entrega text default 'por_acordar',
  p_costo_envio_estimado numeric default null,
  p_moneda_envio text default null,
  p_referencia_proveedor text default null,
  p_condiciones_privadas text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
  v_confirmacion timestamptz;
begin
  if auth.uid() is null
     or not private.usuario_es_admin_encontralo_ya() then
    raise exception 'Acceso reservado a administración'
      using errcode = '42501';
  end if;

  if p_producto_id is null
     or p_costo_compra is null
     or p_costo_compra <= 0
     or p_moneda_costo is null
     or p_moneda_costo not in ('ARS','USD')
     or p_estado_disponibilidad is null
     or p_estado_disponibilidad not in ('por_confirmar','disponible','sin_stock','pausado')
     or p_modalidad_entrega is null
     or p_modalidad_entrega not in ('por_acordar','retiro','envio_por_comercio','despacho_directo')
     or (p_costo_envio_estimado is not null and p_costo_envio_estimado < 0)
     or (p_costo_envio_estimado is not null and (p_moneda_envio is null or p_moneda_envio not in ('ARS','USD')))
     or (p_costo_envio_estimado is null and p_moneda_envio is not null) then
    raise exception 'Datos de abastecimiento inválidos'
      using errcode = '22023';
  end if;

  if not exists (
    select 1
    from public.productos p
    where p.id = p_producto_id
      and p.tipo = 'producto'
  ) then
    raise exception 'El registro indicado no es un producto físico válido'
      using errcode = '22023';
  end if;

  if p_proveedor_comercio_id is not null
     and not exists (
       select 1 from public.comercios c
       where c.id = p_proveedor_comercio_id
     ) then
    raise exception 'No encontramos el comercio proveedor'
      using errcode = '22023';
  end if;

  select a.ultima_confirmacion_at
    into v_confirmacion
  from private.abastecimiento_productos a
  where a.producto_id = p_producto_id;

  if p_estado_disponibilidad in ('disponible','sin_stock') then
    v_confirmacion := pg_catalog.now();
  end if;

  insert into private.abastecimiento_productos (
    producto_id,
    proveedor_comercio_id,
    costo_compra,
    moneda_costo,
    estado_disponibilidad,
    modalidad_entrega,
    costo_envio_estimado,
    moneda_envio,
    referencia_proveedor,
    condiciones_privadas,
    ultima_confirmacion_at,
    actualizado_at
  )
  values (
    p_producto_id,
    p_proveedor_comercio_id,
    p_costo_compra,
    p_moneda_costo,
    p_estado_disponibilidad,
    p_modalidad_entrega,
    p_costo_envio_estimado,
    p_moneda_envio,
    nullif(pg_catalog.btrim(p_referencia_proveedor), ''),
    nullif(pg_catalog.btrim(p_condiciones_privadas), ''),
    v_confirmacion,
    pg_catalog.now()
  )
  on conflict (producto_id) do update set
    proveedor_comercio_id = excluded.proveedor_comercio_id,
    costo_compra = excluded.costo_compra,
    moneda_costo = excluded.moneda_costo,
    estado_disponibilidad = excluded.estado_disponibilidad,
    modalidad_entrega = excluded.modalidad_entrega,
    costo_envio_estimado = excluded.costo_envio_estimado,
    moneda_envio = excluded.moneda_envio,
    referencia_proveedor = excluded.referencia_proveedor,
    condiciones_privadas = excluded.condiciones_privadas,
    ultima_confirmacion_at = case
      when excluded.estado_disponibilidad in ('disponible','sin_stock')
        then excluded.ultima_confirmacion_at
      else private.abastecimiento_productos.ultima_confirmacion_at
    end,
    actualizado_at = pg_catalog.now()
  returning id into v_id;

  return pg_catalog.jsonb_build_object(
    'ok', true,
    'abastecimiento_id', v_id,
    'producto_id', p_producto_id,
    'estado_disponibilidad', p_estado_disponibilidad
  );
end;
$function$;

-- El acceso de ejecución se limita a sesiones autenticadas. La comprobación
-- real de administrador se repite dentro de cada RPC; no confiar en el cliente.
revoke all on function public.admin_listar_abastecimiento_producto(uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.admin_guardar_abastecimiento_producto(
  uuid,uuid,numeric,text,text,text,numeric,text,text,text
) from public, anon, authenticated, service_role;

grant execute on function public.admin_listar_abastecimiento_producto(uuid)
  to authenticated;
grant execute on function public.admin_guardar_abastecimiento_producto(
  uuid,uuid,numeric,text,text,text,numeric,text,text,text
) to authenticated;

-- Pruebas requeridas en entorno aislado antes de migrar:
-- 1. anon: ambas RPC deben rechazar la llamada.
-- 2. authenticated no administrador: ambas RPC deben rechazar la llamada.
-- 3. administrador: puede guardar y consultar solo filas con p.tipo='producto'.
-- 4. anon/authenticated: SELECT directo sobre private.abastecimiento_productos debe fallar.
-- 5. El JSON de RPC pública existente de catálogo/pedidos nunca debe incluir costo,
--    moneda_costo, condiciones_privadas ni margen.
-- 6. Confirmar que un producto servicio/inmueble no puede guardar abastecimiento.
-- 7. Verificar permisos efectivos del propietario de las funciones en staging.
