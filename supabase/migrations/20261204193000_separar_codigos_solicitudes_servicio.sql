-- Separación de credenciales para solicitudes de servicios.
-- Las solicitudes anteriores conservan compatibilidad con su código único histórico.
ALTER TABLE public.solicitudes_servicio
  ADD COLUMN IF NOT EXISTS requiere_token_confirmacion boolean NOT NULL DEFAULT false;
ALTER TABLE public.solicitudes_servicio
  ALTER COLUMN requiere_token_confirmacion SET DEFAULT true;

CREATE OR REPLACE FUNCTION public.crear_solicitud_servicio_v2(
 p_publicacion_id uuid, p_cliente_nombre text, p_cliente_telefono text, p_cliente_email text,
 p_detalle text, p_destino_direccion text, p_destino_localidad text,
 p_fecha_preferida timestamptz, p_precio_propuesto numeric
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_pub record; v_id uuid; v_token uuid; v_chat uuid; v_intentos integer;
begin
 if p_publicacion_id is null then raise exception 'Servicio inválido'; end if;
 if length(trim(coalesce(p_cliente_nombre,'')))<2 or length(p_cliente_nombre)>120 then raise exception 'Ingresá tu nombre'; end if;
 if length(regexp_replace(coalesce(p_cliente_telefono,''),'[^0-9]','','g'))<8 or length(p_cliente_telefono)>30 then raise exception 'Ingresá un teléfono válido'; end if;
 if length(trim(coalesce(p_detalle,'')))<5 or length(p_detalle)>2000 then raise exception 'Contanos qué trabajo necesitás'; end if;
 if length(trim(coalesce(p_destino_direccion,'')))<4 or length(p_destino_direccion)>250 then raise exception 'Ingresá la dirección donde se realizará el trabajo'; end if;
 if length(trim(coalesce(p_destino_localidad,'')))<2 or length(p_destino_localidad)>120 then raise exception 'Ingresá la localidad'; end if;
 if p_precio_propuesto is not null and (p_precio_propuesto<0 or p_precio_propuesto>100000000000) then raise exception 'Precio propuesto inválido'; end if;
 select count(*) into v_intentos from public.solicitudes_servicio where cliente_telefono=trim(p_cliente_telefono) and creado_at>now()-interval '10 minutes';
 if v_intentos>=5 then raise exception 'Ya enviaste varias solicitudes. Esperá unos minutos'; end if;
 select p.id,p.comercio_id into v_pub from public.productos p where p.id=p_publicacion_id and p.tipo='servicio' and p.disponible is true and p.comercio_id is not null;
 if not found then raise exception 'El servicio ya no está disponible'; end if;
 insert into public.solicitudes_servicio(publicacion_id,comercio_id,cliente_nombre,cliente_telefono,cliente_email,detalle,destino_direccion,destino_localidad,fecha_preferida,precio_propuesto_cliente,estado)
 values(v_pub.id,v_pub.comercio_id,trim(p_cliente_nombre),trim(p_cliente_telefono),nullif(trim(coalesce(p_cliente_email,'')),''),trim(p_detalle),trim(p_destino_direccion),trim(p_destino_localidad),p_fecha_preferida,p_precio_propuesto,case when p_precio_propuesto is null then 'pendiente' else 'negociando' end)
 returning id,token_confirmacion_cliente,token_cliente_chat into v_id,v_token,v_chat;
 insert into public.eventos_servicio(solicitud_id,actor,evento,detalle) values(v_id,'sistema','solicitud_creada',jsonb_build_object('precio_propuesto_cliente',p_precio_propuesto));
 return jsonb_build_object('ok',true,'solicitud_id',v_id,'token_confirmacion',v_token,'token_chat',v_chat);
end;$function$;

-- El código de conversación solo habilita lectura y mensajería.
CREATE OR REPLACE FUNCTION public.enviar_mensaje_servicio(p_token uuid, p_contenido text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype;
begin
 if length(trim(coalesce(p_contenido,'')))<1 or length(p_contenido)>2000 then raise exception 'Mensaje inválido'; end if;
 select * into v_s from public.solicitudes_servicio where token_cliente_chat=p_token for update;
 if not found then
   if auth.uid() is null then raise exception 'Acceso inválido'; end if;
   select s.* into v_s from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id where s.id=p_token::text::uuid and c.propietario_id=auth.uid();
 end if;
 if v_s.id is null then raise exception 'No tenés acceso a esta conversación'; end if;
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(v_s.id,'cliente',trim(p_contenido));
 return jsonb_build_object('ok',true);
end;$function$;

CREATE OR REPLACE FUNCTION public.listar_mensajes_servicio(p_solicitud_id uuid,p_token uuid DEFAULT NULL::uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_result jsonb;
begin
 select * into v_s from public.solicitudes_servicio where id=p_solicitud_id and token_cliente_chat=p_token;
 if not found and auth.uid() is not null then
  select s.* into v_s from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id where s.id=p_solicitud_id and c.propietario_id=auth.uid();
 end if;
 if v_s.id is null then raise exception 'No tenés acceso a esta conversación'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'emisor',m.emisor,'contenido',m.contenido,'creado_at',m.creado_at) order by m.creado_at),'[]'::jsonb)
 into v_result from public.mensajes_servicio m where m.solicitud_id=p_solicitud_id;
 return v_result;
end;$function$;

CREATE OR REPLACE FUNCTION public.obtener_estado_solicitud_cliente(p_solicitud_id uuid,p_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype;
begin
 select * into v_s from public.solicitudes_servicio where id=p_solicitud_id and token_cliente_chat=p_token;
 if not found then raise exception 'No tenés acceso a esta solicitud'; end if;
 return jsonb_build_object(
  'estado',v_s.estado,'precio_aceptado',v_s.precio_aceptado,
  'precio_propuesto_prestador',v_s.precio_propuesto_prestador,'importe_acordado',v_s.importe_acordado,
  'llegada_prestador_at',v_s.llegada_prestador_at,
  'llegada_cliente_confirmada_at',v_s.llegada_cliente_confirmada_at,
  'trabajo_terminado_prestador_at',v_s.trabajo_terminado_prestador_at,
  'pago_cliente_confirmado_at',v_s.pago_cliente_confirmado_at,
  'pago_prestador_confirmado_at',v_s.pago_prestador_confirmado_at
 );
end;$function$;

-- Acciones del cliente: código de confirmación para solicitudes nuevas;
-- el código antiguo sigue habilitado únicamente en solicitudes preexistentes.
CREATE OR REPLACE FUNCTION public.aceptar_precio_servicio(p_token uuid,p_precio numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype;
begin
 select * into v_s from public.solicitudes_servicio
 where token_confirmacion_cliente=p_token or (requiere_token_confirmacion=false and token_cliente_chat=p_token)
 for update;
 if not found then raise exception 'Código de confirmación inválido'; end if;
 if v_s.estado='cancelado' then raise exception 'La solicitud está cancelada'; end if;
 if v_s.precio_propuesto_prestador is not null and v_s.precio_propuesto_prestador<>p_precio then raise exception 'El precio no coincide con la propuesta del prestador'; end if;
 if v_s.precio_propuesto_prestador is null and v_s.precio_propuesto_cliente is not null and v_s.precio_propuesto_cliente<>p_precio then raise exception 'El precio no coincide con tu propuesta inicial'; end if;
 update public.solicitudes_servicio set importe_acordado=p_precio,precio_aceptado=true,estado='aceptado',actualizado_at=now() where id=v_s.id;
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(v_s.id,'cliente','Acepto el precio acordado de $'||to_char(p_precio,'FM999G999G999G990D00')||' ARS.');
 insert into public.eventos_servicio(solicitud_id,actor,evento,detalle) values(v_s.id,'cliente','precio_aceptado',jsonb_build_object('precio',p_precio));
 return jsonb_build_object('ok',true,'estado','aceptado');
end;$function$;

CREATE OR REPLACE FUNCTION public.confirmar_llegada_cliente(p_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype;
begin
 select * into v_s from public.solicitudes_servicio
 where token_confirmacion_cliente=p_token or (requiere_token_confirmacion=false and token_cliente_chat=p_token)
 for update;
 if not found or v_s.llegada_prestador_at is null then raise exception 'No hay una llegada para confirmar'; end if;
 if v_s.estado in ('cancelado','en_revision','completado') then raise exception 'La solicitud está cerrada o en revisión'; end if;
 update public.solicitudes_servicio set llegada_cliente_confirmada_at=coalesce(llegada_cliente_confirmada_at,now()),estado='trabajando',actualizado_at=now() where id=v_s.id;
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(v_s.id,'cliente','Confirmo que el prestador llegó al destino.');
 insert into public.eventos_servicio(solicitud_id,actor,evento) values(v_s.id,'cliente','llegada_confirmada_cliente');
 return jsonb_build_object('ok',true,'estado','trabajando');
end;$function$;

CREATE OR REPLACE FUNCTION public.confirmar_trabajo_pagado_cliente(p_token uuid,p_importe numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_pct numeric(5,2);
begin
 if p_token is null or p_importe is null or p_importe<0 then raise exception 'Datos de confirmación inválidos'; end if;
 select * into v_s from public.solicitudes_servicio
 where token_confirmacion_cliente=p_token or (requiere_token_confirmacion=false and token_cliente_chat=p_token)
 for update;
 if not found or v_s.trabajo_terminado_prestador_at is null then raise exception 'El prestador todavía no marcó el trabajo terminado'; end if;
 if v_s.estado in ('cancelado','en_revision') then raise exception 'La solicitud está cancelada o en revisión'; end if;
 if v_s.importe_acordado is distinct from p_importe then raise exception 'El importe no coincide con el precio acordado'; end if;
 update public.solicitudes_servicio set trabajo_terminado_cliente_at=coalesce(trabajo_terminado_cliente_at,now()),pago_cliente_confirmado_at=coalesce(pago_cliente_confirmado_at,now()),cliente_confirmo=true,cliente_confirmo_at=now(),estado=case when pago_prestador_confirmado_at is null then 'esperando_pago' else 'completado' end,actualizado_at=now() where id=v_s.id returning * into v_s;
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(v_s.id,'cliente','Confirmo: trabajo terminado y pagado.');
 insert into public.eventos_servicio(solicitud_id,actor,evento,detalle) values(v_s.id,'cliente','cliente_confirma_trabajo_y_pago',jsonb_build_object('importe',p_importe));
 if v_s.pago_prestador_confirmado_at is not null and v_s.completado_at is null then
   select porcentaje_comision into v_pct from public.configuracion_plataforma where id=1;
   if v_pct is null or v_pct<0 or v_pct>100 then raise exception 'No se pudo validar la comisión'; end if;
   update public.solicitudes_servicio set porcentaje_comision=v_pct,base_comision=v_s.importe_acordado,importe_comision=round(v_s.importe_acordado*v_pct/100,2),comision_estado='pendiente',completado_at=now(),estado='completado',actualizado_at=now() where id=v_s.id;
 end if;
 return jsonb_build_object('ok',true,'estado',case when v_s.pago_prestador_confirmado_at is null then 'esperando_confirmacion_pago_prestador' else 'completado' end);
end;$function$;

CREATE OR REPLACE FUNCTION public.cancelar_solicitud_servicio(p_solicitud_id uuid,p_token uuid,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_actor text;
begin
 select * into v_s from public.solicitudes_servicio
 where id=p_solicitud_id and (token_confirmacion_cliente=p_token or (requiere_token_confirmacion=false and token_cliente_chat=p_token))
 for update;
 if found then v_actor='cliente';
 else
  if auth.uid() is null then raise exception 'Acceso inválido'; end if;
  select s.* into v_s from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id where s.id=p_solicitud_id and c.propietario_id=auth.uid() for update of s;
  if not found then raise exception 'No tenés acceso a esta solicitud'; end if;
  v_actor='prestador';
 end if;
 if v_s.estado in ('completado','cancelado','en_revision') then raise exception 'La solicitud ya está cerrada'; end if;
 if v_s.llegada_prestador_at is not null then raise exception 'Después de la llegada, usá Reportar problema para dejar constancia y pedir revisión'; end if;
 update public.solicitudes_servicio set estado='cancelado',cancelado_por=v_actor,motivo_cancelacion=left(trim(coalesce(p_motivo,'')),500),actualizado_at=now() where id=p_solicitud_id;
 insert into public.eventos_servicio(solicitud_id,actor,evento,detalle) values(p_solicitud_id,v_actor,'solicitud_cancelada',jsonb_build_object('motivo',left(trim(coalesce(p_motivo,'')),500)));
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(p_solicitud_id,v_actor,'Solicitud cancelada. Motivo: '||left(trim(coalesce(p_motivo,'')),500));
 return jsonb_build_object('ok',true,'estado','cancelado');
end;$function$;

CREATE OR REPLACE FUNCTION public.reportar_problema_servicio(p_solicitud_id uuid,p_token uuid,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_actor text;
begin
 if length(trim(coalesce(p_motivo,'')))<5 or length(p_motivo)>1000 then raise exception 'Contanos brevemente qué pasó'; end if;
 select * into v_s from public.solicitudes_servicio
 where id=p_solicitud_id and (token_confirmacion_cliente=p_token or (requiere_token_confirmacion=false and token_cliente_chat=p_token))
 for update;
 if found then v_actor='cliente';
 else
  if auth.uid() is null then raise exception 'Acceso inválido'; end if;
  select s.* into v_s from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id where s.id=p_solicitud_id and c.propietario_id=auth.uid() for update of s;
  if not found then raise exception 'No tenés acceso a esta solicitud'; end if;
  v_actor='prestador';
 end if;
 if v_s.estado in ('completado','cancelado') then raise exception 'La solicitud ya está cerrada'; end if;
 update public.solicitudes_servicio set estado='en_revision',motivo_cancelacion=left(trim(p_motivo),500),actualizado_at=now() where id=p_solicitud_id;
 insert into public.eventos_servicio(solicitud_id,actor,evento,detalle) values(p_solicitud_id,v_actor,'problema_reportado',jsonb_build_object('motivo',left(trim(p_motivo),500)));
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(p_solicitud_id,v_actor,'Se reportó un problema y la solicitud quedó en revisión: '||left(trim(p_motivo),500));
 return jsonb_build_object('ok',true,'estado','en_revision');
end;$function$;

CREATE OR REPLACE FUNCTION public.crear_resena_servicio(p_token_confirmacion uuid,p_calificacion smallint,p_comentario text DEFAULT ''::text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_id uuid; v_comment text:=pg_catalog.btrim(coalesce(p_comentario,''));
begin
 if p_token_confirmacion is null then raise exception 'Código de confirmación inválido'; end if;
 if p_calificacion is null or p_calificacion<1 or p_calificacion>5 then raise exception 'La calificación debe ser de 1 a 5 estrellas'; end if;
 if pg_catalog.char_length(v_comment)>1000 then raise exception 'El comentario supera los 1000 caracteres'; end if;
 select s.* into v_s from public.solicitudes_servicio s
 where (s.token_confirmacion_cliente=p_token_confirmacion or (s.requiere_token_confirmacion=false and s.token_cliente_chat=p_token_confirmacion))
 and s.estado='completado' and s.completado_at is not null and s.completado_at<=pg_catalog.now()
 and s.completado_at>pg_catalog.now()-interval '90 days' and s.cliente_confirmo=true and s.prestador_confirmo=true
 for share;
 if not found then raise exception 'La reseña solo está habilitada para un servicio completado y confirmado'; end if;
 insert into public.resenas(comercio_id,solicitud_servicio_id,nombre_cliente,calificacion,comentario)
 values(v_s.comercio_id,v_s.id,coalesce(nullif(pg_catalog.btrim(v_s.cliente_nombre),''),'Cliente'),p_calificacion,v_comment)
 returning id into v_id;
 return pg_catalog.jsonb_build_object('ok',true,'resena_id',v_id);
exception when unique_violation then raise exception 'Este servicio ya tiene una reseña';
end;$function$;

CREATE OR REPLACE FUNCTION public.obtener_resena_servicio(p_token_confirmacion uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_resena jsonb;
begin
 if p_token_confirmacion is null then raise exception 'Código de confirmación inválido'; end if;
 select s.* into v_s from public.solicitudes_servicio s
 where (s.token_confirmacion_cliente=p_token_confirmacion or (s.requiere_token_confirmacion=false and s.token_cliente_chat=p_token_confirmacion))
 and s.estado='completado' and s.completado_at is not null and s.completado_at<=pg_catalog.now()
 and (s.completado_at>pg_catalog.now()-interval '90 days' or exists(select 1 from public.resenas r where r.solicitud_servicio_id=s.id))
 and s.cliente_confirmo=true and s.prestador_confirmo=true
 for share;
 if not found then raise exception 'No se pudo validar el código del servicio completado'; end if;
 select pg_catalog.jsonb_build_object('calificacion',r.calificacion,'comentario',r.comentario,'respuesta_comercio',r.respuesta_comercio)
 into v_resena from public.resenas r where r.solicitud_servicio_id=v_s.id;
 return pg_catalog.jsonb_build_object('ok',true,'resena',v_resena);
end;$function$;

NOTIFY pgrst, 'reload schema';
