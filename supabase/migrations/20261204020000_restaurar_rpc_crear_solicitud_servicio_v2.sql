-- Recupera en Preview y versiona la RPC pública para crear solicitudes de servicios.
-- Mantiene validaciones, rate limit por teléfono y tokens UUID de acceso del cliente.
CREATE OR REPLACE FUNCTION public.crear_solicitud_servicio_v2(
  p_publicacion_id uuid,
  p_cliente_nombre text,
  p_cliente_telefono text,
  p_cliente_email text,
  p_detalle text,
  p_destino_direccion text,
  p_destino_localidad text,
  p_fecha_preferida timestamptz,
  p_precio_propuesto numeric
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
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
 return jsonb_build_object('ok',true,'solicitud_id',v_id,'token_cliente',v_token,'token_chat',v_chat);
end;
$function$;

REVOKE ALL ON FUNCTION public.crear_solicitud_servicio_v2(uuid,text,text,text,text,text,text,timestamptz,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.crear_solicitud_servicio_v2(uuid,text,text,text,text,text,text,timestamptz,numeric) TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
