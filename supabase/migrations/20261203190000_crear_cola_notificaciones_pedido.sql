-- Registro privado e idempotente de notificaciones de pedidos.
-- No modifica pedidos, pagos, comisiones ni el checkout.
create table public.notificaciones_pedido (
  id uuid primary key default gen_random_uuid(),
  pedido_id uuid not null references public.pedidos(id) on delete cascade,
  evento text not null check (evento in (
    'pedido_creado',
    'pedido_confirmado',
    'pedido_preparando',
    'pedido_listo',
    'pedido_enviado',
    'pedido_completado',
    'pedido_cancelado',
    'pago_aprobado',
    'pago_rechazado',
    'pago_reembolsado'
  )),
  destinatario_tipo text not null check (destinatario_tipo in ('comprador', 'comercio')),
  canal text not null check (canal in ('email', 'whatsapp')),
  destinatario text not null check (length(trim(destinatario)) between 3 and 254),
  clave_unica text not null unique,
  estado text not null default 'pendiente'
    check (estado in ('pendiente', 'enviado', 'error')),
  intentos integer not null default 0 check (intentos >= 0),
  proximo_intento_at timestamptz not null default now(),
  enviado_at timestamptz,
  ultimo_error text,
  creado_at timestamptz not null default now(),
  actualizado_at timestamptz not null default now()
);

create index notificaciones_pedido_pendientes_idx
  on public.notificaciones_pedido (proximo_intento_at, creado_at)
  where estado in ('pendiente', 'error');

create index notificaciones_pedido_pedido_idx
  on public.notificaciones_pedido (pedido_id, creado_at desc);

alter table public.notificaciones_pedido enable row level security;
revoke all on table public.notificaciones_pedido from anon, authenticated;
grant all on table public.notificaciones_pedido to service_role;

comment on table public.notificaciones_pedido is
  'Cola privada de avisos de pedidos. Solo accesible desde procesos de servidor con service_role; clave_unica evita envíos duplicados.';
