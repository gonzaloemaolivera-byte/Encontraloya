-- Recupera RPC de mensajería de solicitudes de servicios.
-- Los clientes acceden mediante token UUID; los prestadores mediante propiedad del comercio.
CREATE OR REPLACE FUNCTION public.enviar_mensaje_servicio(p_token uuid,p_contenido text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
declare v_s public.solicitudes_servicio%rowtype;
begin
 if length(trim(coalesce(p_contenido,'')))<1 or length(p_contenido)>2000 then raise exception 'Mensaje inválido'; end if;
 select * into v_s from public.solicitudes_servicio where token_cliente_chat=p_token or token_confirmacion_cliente=p_token for update;
 if not found then
   if auth.uid() is null then raise exception 'Acceso inválido'; end if;
   select s.* into v_s from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id where s.id=p_token::text::uuid and c.propietario_id=auth.uid();
 end if;
 if v_s.id is null then raise exception 'No tenés acceso a esta conversación'; end if;
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(v_s.id,'cliente',trim(p_contenido));
 return jsonb_build_object('ok',true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.enviar_mensaje_servicio_prestador(p_solicitud_id uuid,p_contenido text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
declare v_id uuid;
begin
 if auth.uid() is null then raise exception 'Iniciá sesión'; end if;
 if length(trim(coalesce(p_contenido,'')))<1 or length(p_contenido)>2000 then raise exception 'Mensaje inválido'; end if;
 select s.id into v_id from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id
 where s.id=p_solicitud_id and c.propietario_id=auth.uid();
 if v_id is null then raise exception 'No tenés acceso a esta conversación'; end if;
 insert into public.mensajes_servicio(solicitud_id,emisor,contenido) values(v_id,'prestador',trim(p_contenido));
 return jsonb_build_object('ok',true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.listar_mensajes_servicio(p_solicitud_id uuid,p_token uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
declare v_s public.solicitudes_servicio%rowtype; v_result jsonb;
begin
 select * into v_s from public.solicitudes_servicio where id=p_solicitud_id and (token_cliente_chat=p_token or token_confirmacion_cliente=p_token);
 if not found and auth.uid() is not null then
  select s.* into v_s from public.solicitudes_servicio s join public.comercios c on c.id=s.comercio_id where s.id=p_solicitud_id and c.propietario_id=auth.uid();
 end if;
 if v_s.id is null then raise exception 'No tenés acceso a esta conversación'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'emisor',m.emisor,'contenido',m.contenido,'creado_at',m.creado_at) order by m.creado_at),'[]'::jsonb)
 into v_result from public.mensajes_servicio m where m.solicitud_id=p_solicitud_id;
 return v_result;
end;
$function$;

REVOKE ALL ON FUNCTION public.enviar_mensaje_servicio(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.enviar_mensaje_servicio(uuid,text) TO anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.enviar_mensaje_servicio_prestador(uuid,text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.enviar_mensaje_servicio_prestador(uuid,text) FROM anon;
GRANT EXECUTE ON FUNCTION public.enviar_mensaje_servicio_prestador(uuid,text) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.listar_mensajes_servicio(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.listar_mensajes_servicio(uuid,uuid) TO anon,authenticated,service_role;
NOTIFY pgrst,'reload schema';
