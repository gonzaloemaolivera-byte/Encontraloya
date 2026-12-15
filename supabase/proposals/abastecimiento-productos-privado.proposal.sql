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
