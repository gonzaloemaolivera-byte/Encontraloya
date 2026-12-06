-- Registro persistente de fechas estimadas de liquidación.
-- No representa dinero acreditado ni modifica pagos/comisiones existentes.
create table if not exists public.liquidaciones_esperadas_admin (
  id uuid primary key default gen_random_uuid(),
  fecha_estimada date not null,
  titulo text not null check (char_length(trim(titulo)) between 1 and 160),
  importe_referencia numeric(14,2) null check (importe_referencia is null or importe_referencia >= 0),
  moneda text not null default 'ARS' check (moneda = 'ARS'),
  estado_verificacion text not null default 'por_confirmar'
    check (estado_verificacion in ('por_confirmar','informada','acreditada','no_acreditada')),
  detalle text not null default '',
  origen text not null default 'administracion',
  referencia_externa text null,
  creado_at timestamptz not null default now(),
  actualizado_at timestamptz not null default now()
);
create index if not exists liquidaciones_esperadas_admin_fecha_idx
  on public.liquidaciones_esperadas_admin(fecha_estimada);
alter table public.liquidaciones_esperadas_admin enable row level security;
revoke all on public.liquidaciones_esperadas_admin from anon, authenticated;
grant all on public.liquidaciones_esperadas_admin to service_role;
create or replace function public.listar_liquidaciones_esperadas_admin()
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare v_email text;
begin
  v_email := lower(coalesce(auth.jwt() ->> 'email',''));
  if v_email <> 'administracionencontraloya@gmail.com' then
    raise exception 'No autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id',l.id,'fecha_estimada',l.fecha_estimada,'titulo',l.titulo,
      'importe_referencia',l.importe_referencia,'moneda',l.moneda,
      'estado_verificacion',l.estado_verificacion,'detalle',l.detalle,'origen',l.origen
    ) order by l.fecha_estimada,l.creado_at)
    from public.liquidaciones_esperadas_admin l
  ),'[]'::jsonb);
end;
$$;
revoke all on function public.listar_liquidaciones_esperadas_admin() from public, anon;
grant execute on function public.listar_liquidaciones_esperadas_admin() to authenticated, service_role;
insert into public.liquidaciones_esperadas_admin
(fecha_estimada,titulo,importe_referencia,estado_verificacion,detalle,origen)
values
('2026-12-14','Liquidación informada para el 14 de diciembre',null,'por_confirmar','Fecha comunicada por administración. Falta asociar la operación y confirmar el importe exacto.','registro_inicial'),
('2026-12-23','Liquidación informada para el 23 de diciembre',null,'por_confirmar','Fecha comunicada por administración. Falta asociar la operación y confirmar el importe exacto.','registro_inicial'),
('2026-12-24','Liquidación informada para el 24 de diciembre',null,'por_confirmar','Fecha comunicada para la compra de los 2 Jugos Clight (pedido #14). Importe y acreditación aún por confirmar.','registro_inicial')
on conflict do nothing;
