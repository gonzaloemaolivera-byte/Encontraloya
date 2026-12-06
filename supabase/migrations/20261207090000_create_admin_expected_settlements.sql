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
  actualizado_at timestamptz not null default now(),
  constraint liquidaciones_esperadas_admin_fecha_titulo_key unique (fecha_estimada,titulo)
);
create index if not exists liquidaciones_esperadas_admin_fecha_idx
  on public.liquidaciones_esperadas_admin(fecha_estimada);
alter table public.liquidaciones_esperadas_admin enable row level security;
revoke all on public.liquidaciones_esperadas_admin from anon, authenticated;
grant select on public.liquidaciones_esperadas_admin to authenticated;
drop policy if exists liquidaciones_esperadas_admin_solo_admin_select on public.liquidaciones_esperadas_admin;
create policy liquidaciones_esperadas_admin_solo_admin_select
  on public.liquidaciones_esperadas_admin
  for select to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com');

create or replace function public.listar_liquidaciones_esperadas_admin()
returns jsonb
language sql
stable
security invoker
set search_path = public, auth
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',l.id,
    'fecha_estimada',l.fecha_estimada,
    'titulo',l.titulo,
    'importe_referencia',l.importe_referencia,
    'moneda',l.moneda,
    'estado_verificacion',l.estado_verificacion,
    'detalle',l.detalle,
    'origen',l.origen
  ) order by l.fecha_estimada,l.creado_at),'[]'::jsonb)
  from public.liquidaciones_esperadas_admin l;
$$;
revoke all on function public.listar_liquidaciones_esperadas_admin() from public, anon;
grant execute on function public.listar_liquidaciones_esperadas_admin() to authenticated;

insert into public.liquidaciones_esperadas_admin
(fecha_estimada,titulo,importe_referencia,estado_verificacion,detalle,origen)
values
('2026-12-14','Liquidación informada para el 14 de diciembre',null,'por_confirmar','Fecha comunicada por administración. Falta asociar la operación y confirmar el importe exacto.','registro_inicial'),
('2026-12-23','Liquidación informada para el 23 de diciembre',null,'por_confirmar','Fecha comunicada por administración. Falta asociar la operación y confirmar el importe exacto.','registro_inicial'),
('2026-12-24','Liquidación informada para el 24 de diciembre',null,'por_confirmar','Fecha comunicada para la compra de los 2 Jugos Clight (pedido #14). Importe y acreditación aún por confirmar.','registro_inicial')
on conflict (fecha_estimada,titulo) do nothing;

-- Permitir al administrador gestionar exclusivamente el calendario estimado.
-- El estado "acreditada" es una declaración manual auditada, no reemplaza conciliación MP.
create policy liquidaciones_esperadas_admin_solo_admin_insert
  on public.liquidaciones_esperadas_admin
  for insert to authenticated
  with check (
    lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com'
    and estado_verificacion in ('por_confirmar','informada','acreditada','no_acreditada')
  );
create policy liquidaciones_esperadas_admin_solo_admin_update
  on public.liquidaciones_esperadas_admin
  for update to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com')
  with check (lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com');
grant insert, update on public.liquidaciones_esperadas_admin to authenticated;

-- Evitar que el panel permita declarar manualmente una acreditación.
drop policy if exists liquidaciones_esperadas_admin_solo_admin_insert on public.liquidaciones_esperadas_admin;
drop policy if exists liquidaciones_esperadas_admin_solo_admin_update on public.liquidaciones_esperadas_admin;
create policy liquidaciones_esperadas_admin_solo_admin_insert
  on public.liquidaciones_esperadas_admin for insert to authenticated
  with check (
    lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com'
    and estado_verificacion in ('por_confirmar','informada','no_acreditada')
  );
create policy liquidaciones_esperadas_admin_solo_admin_update
  on public.liquidaciones_esperadas_admin for update to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com')
  with check (
    lower(coalesce(auth.jwt() ->> 'email','')) = 'administracionencontraloya@gmail.com'
    and estado_verificacion in ('por_confirmar','informada','no_acreditada')
  );
