-- Verificaciones estructurales de reseñas.
-- Ejecutar ÚNICAMENTE en una base de pruebas después de aplicar
-- 20261129230000_resenas_verificadas.sql. No crea ni modifica datos.
-- Cada fallo genera una excepción y detiene la prueba.

do $tests$
declare
  v_options text[];
  v_config text[];
  v_service_review_definition text;
begin
  -- Tabla, RLS y restricción de una reseña por operación.
  if to_regclass('public.resenas') is null then
    raise exception 'FALLO: falta public.resenas';
  end if;

  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = 'public.resenas'::regclass) then
    raise exception 'FALLO: RLS no está habilitado en public.resenas';
  end if;

  if not exists (
    select 1 from pg_catalog.pg_constraint
    where conrelid = 'public.resenas'::regclass
      and conname = 'resenas_una_operacion'
  ) then
    raise exception 'FALLO: falta la restricción de operación única';
  end if;

  -- La lectura pública no debe revelar identificadores internos ni comprador.
  if has_column_privilege('anon', 'public.resenas', 'comprador_id', 'SELECT')
     or has_column_privilege('anon', 'public.resenas', 'pedido_id', 'SELECT')
     or has_column_privilege('anon', 'public.resenas', 'solicitud_servicio_id', 'SELECT') then
    raise exception 'FALLO: anon puede leer identificadores privados de reseñas';
  end if;

  if not has_column_privilege('anon', 'public.resenas', 'calificacion', 'SELECT')
     or not has_column_privilege('anon', 'public.resenas', 'respuesta_comercio', 'SELECT') then
    raise exception 'FALLO: faltan permisos públicos para mostrar reseñas';
  end if;

  -- El nombre completo nunca debe quedar expuesto por la tabla pública.
  if has_column_privilege('anon', 'public.resenas', 'nombre_cliente', 'SELECT') then
    raise exception 'FALLO: anon puede leer el nombre completo del cliente';
  end if;
  if has_column_privilege('anon', 'public.resenas', 'id', 'SELECT')
     or has_column_privilege('anon', 'public.resenas', 'comentario', 'SELECT')
     or has_column_privilege('anon', 'public.resenas', 'respondida_at', 'SELECT')
     or has_column_privilege('anon', 'public.resenas', 'creada_at', 'SELECT') then
    raise exception 'FALLO: anon puede consultar columnas internas de la tabla de reseñas';
  end if;
  if not has_column_privilege('anon', 'public.resenas', 'comercio_id', 'SELECT')
     or not has_column_privilege('anon', 'public.resenas', 'calificacion', 'SELECT')
     or not has_column_privilege('anon', 'public.resenas', 'respuesta_comercio', 'SELECT') then
    raise exception 'FALLO: faltan permisos mínimos para calcular el resumen público';
  end if;
  if not has_column_privilege('authenticated', 'public.resenas', 'nombre_cliente', 'SELECT') then
    raise exception 'FALLO: el comercio autenticado no puede ver el nombre en su panel privado';
  end if;
  if to_regclass('public.resenas_publicas') is null
     or not has_column_privilege('anon', 'public.resenas_publicas', 'nombre_publico', 'SELECT') then
    raise exception 'FALLO: falta la vista pública con nombre abreviado';
  end if;
  if has_column_privilege('anon', 'public.resenas_publicas', 'resena_id', 'SELECT')
     or has_column_privilege('anon', 'public.resenas_publicas', 'nombre_publico', 'SELECT') = false
     or has_column_privilege('anon', 'public.resenas_publicas', 'comercio_id', 'SELECT') = false then
    raise exception 'FALLO: la proyección pública expone IDs técnicos o no permite mostrar reseñas por comercio';
  end if;
  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = 'public.resenas_publicas'::regclass) then
    raise exception 'FALLO: RLS no está habilitado en la proyección pública de reseñas';
  end if;

  -- Los usuarios autenticados sólo pueden leer nombres completos de reseñas
  -- pertenecientes a comercios de los que son propietarios.
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'public'
      and tablename = 'resenas'
      and policyname = 'Reseñas públicas visibles'
      and roles @> array['anon']::name[]
      and not (roles @> array['authenticated']::name[])
  ) then
    raise exception 'FALLO: la política pública también concede lectura directa a usuarios autenticados';
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'public'
      and tablename = 'resenas'
      and policyname = 'Comercio consulta sus propias reseñas'
      and roles @> array['authenticated']::name[]
      and qual ilike '%propietario_id%'
  ) then
    raise exception 'FALLO: falta la política que limita el nombre completo al comercio propietario';
  end if;


  if not has_column_privilege('anon', 'public.resenas', 'comercio_id', 'SELECT')
     or not has_column_privilege('authenticated', 'public.resenas', 'comercio_id', 'SELECT') then
    raise exception 'FALLO: falta permiso de lectura de comercio_id para resumen y panel comercio';
  end if;

  -- Una reseña ya publicada debe seguir siendo consultable después de 90 días,
  -- siempre que el cliente presente el mismo token privado.
  if position('r.pedido_id = p.id' in pg_catalog.pg_get_functiondef(
       'public.obtener_resena_compra(uuid,text)'::regprocedure
     )) = 0
     or position('r.solicitud_servicio_id = s.id' in pg_catalog.pg_get_functiondef(
       'public.obtener_resena_servicio(uuid)'::regprocedure
     )) = 0 then
    raise exception 'FALLO: las consultas no contemplan reseñas existentes fuera de la ventana de 90 días';
  end if;

  -- Las consultas privadas de reseña deben validar token y no depender de SELECT sobre IDs internos.
  if not has_function_privilege('anon', 'public.obtener_resena_compra(uuid,text)', 'EXECUTE')
     or not has_function_privilege('anon', 'public.obtener_resena_servicio(uuid)', 'EXECUTE') then
    raise exception 'FALLO: el comprador no puede consultar su reseña con token privado';
  end if;
  if has_function_privilege('anon', 'public.obtener_resena_compra(uuid,text)', 'EXECUTE') = false then
    raise exception 'FALLO: falta RPC segura para consultar reseña de compra';
  end if;
  if has_column_privilege('anon', 'public.resenas', 'pedido_id', 'SELECT')
     or has_column_privilege('anon', 'public.resenas', 'solicitud_servicio_id', 'SELECT') then
    raise exception 'FALLO: las consultas públicas exponen IDs internos';
  end if;

  -- La vista debe respetar los permisos/RLS del rol que consulta.
  select c.reloptions into v_options
  from pg_catalog.pg_class c
  where c.oid = 'public.resumen_resenas_comercios'::regclass;

  if v_options is null or not ('security_invoker=true' = any(v_options)) then
    raise exception 'FALLO: la vista resumen no está configurada como security_invoker';
  end if;

  -- La reseña de servicio debe caducar 90 días después de completarse.
  select pg_catalog.pg_get_functiondef(
    'public.crear_resena_servicio(uuid,smallint,text)'::regprocedure
  ) into v_service_review_definition;

  if position('s.completado_at > pg_catalog.now() - interval ''90 days''' in v_service_review_definition) = 0
     or position('s.completado_at <= pg_catalog.now()' in v_service_review_definition) = 0 then
    raise exception 'FALLO: la reseña de servicio no limita su validez a 90 días desde la finalización';
  end if;

  -- Permisos deliberados: comprador por token, respuesta sólo autenticados.
  if not has_function_privilege('anon', 'public.crear_resena_compra(uuid,text,smallint,text)', 'EXECUTE') then
    raise exception 'FALLO: anon no puede enviar reseñas de compra con token';
  end if;
  if not has_function_privilege('anon', 'public.crear_resena_servicio(uuid,smallint,text)', 'EXECUTE') then
    raise exception 'FALLO: anon no puede enviar reseñas de servicio con token';
  end if;
  if has_function_privilege('anon', 'public.responder_resena(uuid,text)', 'EXECUTE') then
    raise exception 'FALLO: anon puede responder reseñas';
  end if;
  if not has_function_privilege('authenticated', 'public.responder_resena(uuid,text)', 'EXECUTE') then
    raise exception 'FALLO: el comercio autenticado no puede responder reseñas';
  end if;

  -- Las funciones SECURITY DEFINER deben fijar search_path vacío.
  if not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = 'public.crear_resena_compra(uuid,text,smallint,text)'::regprocedure
      and coalesce(p.proconfig, array[]::text[]) && array['search_path=', 'search_path=""']
  ) or not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = 'public.crear_resena_servicio(uuid,smallint,text)'::regprocedure
      and coalesce(p.proconfig, array[]::text[]) && array['search_path=', 'search_path=""']
  ) or not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = 'public.responder_resena(uuid,text)'::regprocedure
      and coalesce(p.proconfig, array[]::text[]) && array['search_path=', 'search_path=""']
  ) then
    raise exception 'FALLO: una función SECURITY DEFINER no fija search_path vacío';
  end if;

  if not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = 'public.obtener_resena_compra(uuid,text)'::regprocedure
      and coalesce(p.proconfig, array[]::text[]) && array['search_path=', 'search_path=""']
  ) or not exists (
    select 1 from pg_catalog.pg_proc p
    where p.oid = 'public.obtener_resena_servicio(uuid)'::regprocedure
      and coalesce(p.proconfig, array[]::text[]) && array['search_path=', 'search_path=""']
  ) then
    raise exception 'FALLO: una función de consulta privada no fija search_path vacío';
  end if;

  -- El trigger sólo debe existir y estar habilitado; la prueba funcional
  -- de extensión de token se realiza con pedidos de fixture en staging.
  if not exists (
    select 1
    from pg_catalog.pg_trigger t
    where t.tgrelid = 'public.pedidos'::regclass
      and t.tgname = 'trg_extender_token_seguimiento_para_resena'
      and not t.tgisinternal
      and t.tgenabled <> 'D'
  ) then
    raise exception 'FALLO: falta el trigger habilitado de extensión del token';
  end if;

  raise notice 'OK: estructura, RLS, privacidad, permisos, vista y trigger de reseñas verificados.';
end;
$tests$;
