-- Reseñas verificadas para compras completadas y servicios confirmados.
-- Esta migración se propone mediante PR; no se ejecuta en producción automáticamente.

create table public.resenas (
  id uuid primary key default gen_random_uuid(),
  comercio_id uuid not null references public.comercios(id) on delete restrict,
  pedido_id uuid unique references public.pedidos(id) on delete restrict,
  solicitud_servicio_id uuid unique references public.solicitudes_servicio(id) on delete restrict,
  comprador_id uuid references auth.users(id) on delete set null,
  nombre_cliente text not null check (char_length(nombre_cliente) between 1 and 120),
  calificacion smallint not null check (calificacion between 1 and 5),
  comentario text not null default '' check (char_length(comentario) <= 1000),
  respuesta_comercio text check (respuesta_comercio is null or char_length(respuesta_comercio) between 1 and 1000),
  respondida_at timestamptz,
  creada_at timestamptz not null default now(),
  actualizada_at timestamptz not null default now(),
  constraint resenas_una_operacion check (
    (pedido_id is not null and solicitud_servicio_id is null)
    or (pedido_id is null and solicitud_servicio_id is not null)
  )
);

create index resenas_comercio_creada_idx
  on public.resenas (comercio_id, creada_at desc);

create index resenas_comprador_id_idx
  on public.resenas (comprador_id)
  where comprador_id is not null;

alter table public.resenas enable row level security;

revoke all on table public.resenas from anon, authenticated;
-- Revocar también permisos por columna heredados: REVOKE ALL de tabla no los elimina.
revoke select (id, nombre_cliente, comentario, respondida_at, creada_at) on table public.resenas from anon;
grant select (comercio_id, calificacion, respuesta_comercio) on table public.resenas to anon;
grant select (id, comercio_id, nombre_cliente, calificacion, comentario, respuesta_comercio, respondida_at, creada_at) on table public.resenas to authenticated;

-- El acceso anónimo se limita a columnas públicas mediante grants.
create policy "Reseñas públicas visibles"
  on public.resenas for select
  to anon
  using (true);

-- El nombre completo sólo se puede consultar desde la sesión del dueño
-- del comercio al que pertenece la reseña.
create policy "Comercio consulta sus propias reseñas"
  on public.resenas for select
  to authenticated
  using (
    exists (
      select 1
      from public.comercios c
      where c.id = resenas.comercio_id
        and c.propietario_id = (select auth.uid())
    )
  );

create or replace view public.resumen_resenas_comercios
with (security_invoker = true)
as
select
  comercio_id,
  count(*)::bigint as cantidad_resenas,
  count(*) filter (where respuesta_comercio is null)::bigint as pendientes_respuesta,
  round(avg(calificacion)::numeric, 2) as promedio_estrellas
from public.resenas
group by comercio_id;

grant select on public.resumen_resenas_comercios to anon, authenticated;

-- La ficha pública recibe sólo un nombre abreviado; el nombre completo queda
-- disponible únicamente para el comercio autenticado en su panel privado.
-- Proyección pública separada: nunca contiene IDs de pedidos, servicios ni clientes.
-- El identificador técnico de reseña existe sólo para sincronización y no se concede por API.
create table public.resenas_publicas (
  resena_id uuid primary key,
  comercio_id uuid not null,
  nombre_publico text not null,
  calificacion smallint not null check (calificacion between 1 and 5),
  comentario text not null default '',
  respuesta_comercio text,
  creada_at timestamptz not null
);

create index resenas_publicas_comercio_creada_idx
  on public.resenas_publicas (comercio_id, creada_at desc);

alter table public.resenas_publicas enable row level security;
revoke all on table public.resenas_publicas from anon, authenticated;
grant select (comercio_id, nombre_publico, calificacion, comentario, respuesta_comercio, creada_at)
  on public.resenas_publicas to anon, authenticated;

create policy "Reseñas públicas anonimas visibles"
  on public.resenas_publicas for select to anon using (true);
create policy "Reseñas públicas autenticadas visibles"
  on public.resenas_publicas for select to authenticated using (true);

create or replace function public.sincronizar_resena_publica()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_nombre text := pg_catalog.btrim(coalesce(new.nombre_cliente, ''));
begin
  if tg_op = 'DELETE' then
    delete from public.resenas_publicas where resena_id = old.id;
    return old;
  end if;

  insert into public.resenas_publicas (
    resena_id, comercio_id, nombre_publico, calificacion,
    comentario, respuesta_comercio, creada_at
  ) values (
    new.id,
    new.comercio_id,
    case
      when v_nombre = '' then 'Cliente'
      when position(' ' in v_nombre) = 0 then pg_catalog.left(v_nombre, 1) || '.'
      else pg_catalog.split_part(v_nombre, ' ', 1) || ' ' ||
        pg_catalog.upper(pg_catalog.left(pg_catalog.reverse(pg_catalog.split_part(pg_catalog.reverse(v_nombre), ' ', 1)), 1)) || '.'
    end,
    new.calificacion,
    new.comentario,
    new.respuesta_comercio,
    new.creada_at
  )
  on conflict (resena_id) do update set
    comercio_id = excluded.comercio_id,
    nombre_publico = excluded.nombre_publico,
    calificacion = excluded.calificacion,
    comentario = excluded.comentario,
    respuesta_comercio = excluded.respuesta_comercio,
    creada_at = excluded.creada_at;

  return new;
end;
$function$;

revoke all on function public.sincronizar_resena_publica() from public, anon, authenticated;

create trigger trg_sincronizar_resena_publica
after insert or update or delete on public.resenas
for each row execute function public.sincronizar_resena_publica();

insert into public.resenas_publicas (
  resena_id, comercio_id, nombre_publico, calificacion,
  comentario, respuesta_comercio, creada_at
)
select
  r.id,
  r.comercio_id,
  case
    when nullif(pg_catalog.btrim(r.nombre_cliente), '') is null then 'Cliente'
    when position(' ' in pg_catalog.btrim(r.nombre_cliente)) = 0
      then pg_catalog.left(pg_catalog.btrim(r.nombre_cliente), 1) || '.'
    else pg_catalog.split_part(pg_catalog.btrim(r.nombre_cliente), ' ', 1) || ' ' ||
      pg_catalog.upper(pg_catalog.left(pg_catalog.reverse(pg_catalog.split_part(pg_catalog.reverse(pg_catalog.btrim(r.nombre_cliente)), ' ', 1)), 1)) || '.'
  end,
  r.calificacion,
  r.comentario,
  r.respuesta_comercio,
  r.creada_at
from public.resenas r;

-- Extiende el acceso de seguimiento sólo después de completar el pedido,
-- para que el comprador pueda volver a dejar una reseña durante 90 días.
create or replace function public.extender_token_seguimiento_para_resena()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.estado = 'completado' and old.estado is distinct from new.estado then
    update public.checkout_tokens_privado
    set expira_at = case when expira_at > pg_catalog.now() + interval '90 days' then expira_at else pg_catalog.now() + interval '90 days' end
    where pedido_id = new.id;
  end if;
  return new;
end;
$function$;

drop trigger if exists trg_extender_token_seguimiento_para_resena on public.pedidos;
create trigger trg_extender_token_seguimiento_para_resena
after update of estado on public.pedidos
for each row execute function public.extender_token_seguimiento_para_resena();

revoke all on function public.extender_token_seguimiento_para_resena() from public, anon, authenticated;

create or replace function public.crear_resena_compra(
  p_pedido_id uuid,
  p_checkout_token text,
  p_calificacion smallint,
  p_comentario text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_p public.pedidos%rowtype;
  v_id uuid;
  v_token_hash text;
  v_comment text := pg_catalog.btrim(coalesce(p_comentario, ''));
begin
  if p_pedido_id is null or p_checkout_token is null
     or p_checkout_token !~ '^[0-9a-fA-F]{64}$' then
    raise exception 'Código de seguimiento inválido';
  end if;
  if p_calificacion is null or p_calificacion < 1 or p_calificacion > 5 then
    raise exception 'La calificación debe ser de 1 a 5 estrellas';
  end if;
  if pg_catalog.char_length(v_comment) > 1000 then raise exception 'El comentario supera los 1000 caracteres'; end if;

  v_token_hash := pg_catalog.encode(
    pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.lower(p_checkout_token), 'UTF8')),
    'hex'
  );

  select p.* into v_p
  from public.pedidos p
  join public.checkout_tokens_privado t on t.pedido_id = p.id
  where p.id = p_pedido_id
    and p.estado = 'completado'
    and t.token_hash = v_token_hash
    and t.expira_at > pg_catalog.now()
  for share of p;

  if not found then raise exception 'Solo podés reseñar un pedido completado con su código de seguimiento válido'; end if;

  insert into public.resenas (
    comercio_id, pedido_id, comprador_id, nombre_cliente, calificacion, comentario
  ) values (
    v_p.comercio_id, v_p.id, v_p.comprador_id,
    coalesce(nullif(pg_catalog.btrim(v_p.comprador_nombre), ''), 'Cliente'),
    p_calificacion, v_comment
  )
  returning id into v_id;

  return pg_catalog.jsonb_build_object('ok', true, 'resena_id', v_id);
exception
  when unique_violation then raise exception 'Esta compra ya tiene una reseña';
end;
$function$;

create or replace function public.crear_resena_servicio(
  p_token_confirmacion uuid,
  p_calificacion smallint,
  p_comentario text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_s public.solicitudes_servicio%rowtype;
  v_id uuid;
  v_comment text := pg_catalog.btrim(coalesce(p_comentario, ''));
begin
  if p_token_confirmacion is null then raise exception 'Código de confirmación inválido'; end if;
  if p_calificacion is null or p_calificacion < 1 or p_calificacion > 5 then
    raise exception 'La calificación debe ser de 1 a 5 estrellas';
  end if;
  if pg_catalog.char_length(v_comment) > 1000 then raise exception 'El comentario supera los 1000 caracteres'; end if;

  select s.* into v_s
  from public.solicitudes_servicio s
  where (s.token_confirmacion_cliente = p_token_confirmacion or s.token_cliente_chat = p_token_confirmacion)
    and s.estado = 'completado'
    and s.completado_at is not null
    and s.completado_at <= pg_catalog.now()
    and s.completado_at > pg_catalog.now() - interval '90 days'
    and s.cliente_confirmo = true
    and s.prestador_confirmo = true
  for share;

  if not found then raise exception 'La reseña solo está habilitada para un servicio completado y confirmado'; end if;

  insert into public.resenas (
    comercio_id, solicitud_servicio_id, nombre_cliente, calificacion, comentario
  ) values (
    v_s.comercio_id, v_s.id,
    coalesce(nullif(pg_catalog.btrim(v_s.cliente_nombre), ''), 'Cliente'),
    p_calificacion, v_comment
  )
  returning id into v_id;

  return pg_catalog.jsonb_build_object('ok', true, 'resena_id', v_id);
exception
  when unique_violation then raise exception 'Este servicio ya tiene una reseña';
end;
$function$;

create or replace function public.responder_resena(
  p_resena_id uuid,
  p_respuesta text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_response text := pg_catalog.btrim(coalesce(p_respuesta, ''));
  v_id uuid;
begin
  if auth.uid() is null then raise exception 'Iniciá sesión para responder'; end if;
  if v_response = '' or pg_catalog.char_length(v_response) > 1000 then
    raise exception 'La respuesta debe tener entre 1 y 1000 caracteres';
  end if;

  update public.resenas r
  set respuesta_comercio = v_response,
      respondida_at = now(),
      actualizada_at = now()
  from public.comercios c
  where r.id = p_resena_id
    and c.id = r.comercio_id
    and c.propietario_id = auth.uid()
  returning r.id into v_id;

  if v_id is null then raise exception 'No tenés permiso para responder esta reseña'; end if;
  return pg_catalog.jsonb_build_object('ok', true, 'resena_id', v_id);
end;
$function$;


-- Consultas seguras para que cada cliente recupere su propia reseña.
-- Nunca se exponen los IDs internos mediante SELECT público: se exige el token privado.
create or replace function public.obtener_resena_compra(
  p_pedido_id uuid,
  p_checkout_token text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_token_hash text;
  v_resena jsonb;
begin
  if p_pedido_id is null or p_checkout_token is null
     or p_checkout_token !~ '^[0-9a-fA-F]{64}$' then
    raise exception 'Código de seguimiento inválido';
  end if;

  v_token_hash := pg_catalog.encode(
    pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.lower(p_checkout_token), 'UTF8')),
    'hex'
  );

  if not exists (
    select 1
    from public.pedidos p
    join public.checkout_tokens_privado t on t.pedido_id = p.id
    where p.id = p_pedido_id
      and p.estado = 'completado'
      and t.token_hash = v_token_hash
      and (
        t.expira_at > pg_catalog.now()
        or exists (
          select 1 from public.resenas r
          where r.pedido_id = p.id
        )
      )
  ) then
    raise exception 'No se pudo validar el código del pedido completado';
  end if;

  select pg_catalog.jsonb_build_object(
    'calificacion', r.calificacion,
    'comentario', r.comentario,
    'respuesta_comercio', r.respuesta_comercio
  ) into v_resena
  from public.resenas r
  where r.pedido_id = p_pedido_id;

  return pg_catalog.jsonb_build_object('ok', true, 'resena', v_resena);
end;
$function$;

create or replace function public.obtener_resena_servicio(
  p_token_confirmacion uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_s public.solicitudes_servicio%rowtype;
  v_resena jsonb;
begin
  if p_token_confirmacion is null then
    raise exception 'Código de confirmación inválido';
  end if;

  select s.* into v_s
  from public.solicitudes_servicio s
  where (s.token_confirmacion_cliente = p_token_confirmacion or s.token_cliente_chat = p_token_confirmacion)
    and s.estado = 'completado'
    and s.completado_at is not null
    and s.completado_at <= pg_catalog.now()
    and (
      s.completado_at > pg_catalog.now() - interval '90 days'
      or exists (
        select 1 from public.resenas r
        where r.solicitud_servicio_id = s.id
      )
    )
    and s.cliente_confirmo = true
    and s.prestador_confirmo = true
  for share;

  if not found then
    raise exception 'No se pudo validar el código del servicio completado';
  end if;

  select pg_catalog.jsonb_build_object(
    'calificacion', r.calificacion,
    'comentario', r.comentario,
    'respuesta_comercio', r.respuesta_comercio
  ) into v_resena
  from public.resenas r
  where r.solicitud_servicio_id = v_s.id;

  return pg_catalog.jsonb_build_object('ok', true, 'resena', v_resena);
end;
$function$;
revoke all on function public.obtener_resena_compra(uuid,text) from public;
revoke all on function public.obtener_resena_servicio(uuid) from public;
grant execute on function public.obtener_resena_compra(uuid,text) to anon, authenticated;
grant execute on function public.obtener_resena_servicio(uuid) to anon, authenticated;

revoke all on function public.crear_resena_compra(uuid, text, smallint, text) from public, anon;
revoke all on function public.crear_resena_servicio(uuid, smallint, text) from public;
revoke all on function public.responder_resena(uuid, text) from public, anon;
grant execute on function public.crear_resena_compra(uuid, text, smallint, text) to anon, authenticated;
grant execute on function public.crear_resena_servicio(uuid, smallint, text) to anon, authenticated;
grant execute on function public.responder_resena(uuid, text) to authenticated;
