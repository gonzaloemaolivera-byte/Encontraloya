-- Recupera el ciclo de vida de solicitudes de servicios en Preview.
-- Definiciones cotejadas con producción; no incluye datos ni configuración de pagos.

CREATE OR REPLACE FUNCTION public.proponer_precio_servicio(p_solicitud_id uuid,p_precio numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Iniciá sesión'; END IF;
 IF p_precio IS NULL OR p_precio<0 OR p_precio>100000000000 THEN RAISE EXCEPTION 'Precio inválido'; END IF;
 SELECT s.* INTO v_s FROM public.solicitudes_servicio s JOIN public.comercios c ON c.id=s.comercio_id WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid() FOR UPDATE OF s;
 IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
 IF v_s.estado IN ('cancelado','en_revision','completado','trabajo_terminado','esperando_pago') THEN RAISE EXCEPTION 'No se puede modificar el precio en este estado'; END IF;
 UPDATE public.solicitudes_servicio SET precio_propuesto_prestador=p_precio,importe_acordado=p_precio,precio_aceptado=false,estado='negociando',actualizado_at=now() WHERE id=p_solicitud_id;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(p_solicitud_id,'prestador','Propuse un precio de $'||to_char(p_precio,'FM999G999G999G990D00')||' ARS. ¿Lo aceptás?');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento,detalle) VALUES(p_solicitud_id,'prestador','precio_propuesto',jsonb_build_object('precio',p_precio));
 RETURN jsonb_build_object('ok',true,'estado','negociando');
END;$$;

CREATE OR REPLACE FUNCTION public.aceptar_precio_servicio(p_token uuid,p_precio numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
 SELECT * INTO v_s FROM public.solicitudes_servicio WHERE token_cliente_chat=p_token OR token_confirmacion_cliente=p_token FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Código de acceso inválido'; END IF;
 IF v_s.estado='cancelado' THEN RAISE EXCEPTION 'La solicitud está cancelada'; END IF;
 IF p_precio IS NULL OR p_precio<0 OR p_precio>100000000000 THEN RAISE EXCEPTION 'Precio inválido'; END IF;
 IF v_s.precio_propuesto_prestador IS NOT NULL AND v_s.precio_propuesto_prestador<>p_precio THEN RAISE EXCEPTION 'El precio no coincide con la propuesta del prestador'; END IF;
 IF v_s.precio_propuesto_prestador IS NULL AND v_s.precio_propuesto_cliente IS NOT NULL AND v_s.precio_propuesto_cliente<>p_precio THEN RAISE EXCEPTION 'El precio no coincide con tu propuesta inicial'; END IF;
 UPDATE public.solicitudes_servicio SET importe_acordado=p_precio,precio_aceptado=true,estado='aceptado',actualizado_at=now() WHERE id=v_s.id;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(v_s.id,'cliente','Acepto el precio acordado de $'||to_char(p_precio,'FM999G999G999G990D00')||' ARS.');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento,detalle) VALUES(v_s.id,'cliente','precio_aceptado',jsonb_build_object('precio',p_precio));
 RETURN jsonb_build_object('ok',true,'estado','aceptado');
END;$$;

CREATE OR REPLACE FUNCTION public.aceptar_precio_propuesto_cliente(p_solicitud_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Iniciá sesión'; END IF;
 SELECT s.* INTO v_s FROM public.solicitudes_servicio s JOIN public.comercios c ON c.id=s.comercio_id WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid() FOR UPDATE OF s;
 IF NOT FOUND OR v_s.precio_propuesto_cliente IS NULL THEN RAISE EXCEPTION 'No hay un precio del cliente para aceptar'; END IF;
 IF v_s.estado IN ('cancelado','en_revision','completado') THEN RAISE EXCEPTION 'La solicitud está cerrada'; END IF;
 UPDATE public.solicitudes_servicio SET importe_acordado=precio_propuesto_cliente,precio_aceptado=true,estado='aceptado',actualizado_at=now() WHERE id=p_solicitud_id;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(p_solicitud_id,'prestador','Acepto el precio propuesto por el cliente de $'||to_char(v_s.precio_propuesto_cliente,'FM999G999G999G990D00')||' ARS.');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento,detalle) VALUES(p_solicitud_id,'prestador','precio_cliente_aceptado',jsonb_build_object('precio',v_s.precio_propuesto_cliente));
 RETURN jsonb_build_object('ok',true,'estado','aceptado');
END;$$;

CREATE OR REPLACE FUNCTION public.marcar_llegada_prestador(p_solicitud_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Iniciá sesión'; END IF;
 SELECT s.* INTO v_s FROM public.solicitudes_servicio s JOIN public.comercios c ON c.id=s.comercio_id WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid() FOR UPDATE OF s;
 IF NOT FOUND OR NOT v_s.precio_aceptado THEN RAISE EXCEPTION 'Solicitud no encontrada o precio sin aceptar'; END IF;
 IF v_s.estado NOT IN ('aceptado','en_camino') THEN RAISE EXCEPTION 'No se puede marcar llegada en este estado'; END IF;
 UPDATE public.solicitudes_servicio SET llegada_prestador_at=coalesce(llegada_prestador_at,now()),estado='llego_destino',actualizado_at=now() WHERE id=p_solicitud_id;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(p_solicitud_id,'prestador','Ya llegué al destino. ¿Me avisás cuando estés listo/a?');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento) VALUES(p_solicitud_id,'prestador','prestador_llego');
 RETURN jsonb_build_object('ok',true,'estado','llego_destino');
END;$$;

CREATE OR REPLACE FUNCTION public.confirmar_llegada_cliente(p_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
 SELECT * INTO v_s FROM public.solicitudes_servicio WHERE token_cliente_chat=p_token OR token_confirmacion_cliente=p_token FOR UPDATE;
 IF NOT FOUND OR v_s.llegada_prestador_at IS NULL THEN RAISE EXCEPTION 'No hay una llegada para confirmar'; END IF;
 IF v_s.estado IN ('cancelado','en_revision','completado') THEN RAISE EXCEPTION 'La solicitud está cerrada o en revisión'; END IF;
 UPDATE public.solicitudes_servicio SET llegada_cliente_confirmada_at=coalesce(llegada_cliente_confirmada_at,now()),estado='trabajando',actualizado_at=now() WHERE id=v_s.id;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(v_s.id,'cliente','Confirmo que el prestador llegó al destino.');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento) VALUES(v_s.id,'cliente','llegada_confirmada_cliente');
 RETURN jsonb_build_object('ok',true,'estado','trabajando');
END;$$;

CREATE OR REPLACE FUNCTION public.marcar_trabajo_terminado_prestador(p_solicitud_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Iniciá sesión'; END IF;
 SELECT s.* INTO v_s FROM public.solicitudes_servicio s JOIN public.comercios c ON c.id=s.comercio_id WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid() FOR UPDATE OF s;
 IF NOT FOUND OR v_s.llegada_cliente_confirmada_at IS NULL THEN RAISE EXCEPTION 'El cliente debe confirmar la llegada primero'; END IF;
 IF v_s.estado IN ('cancelado','en_revision','completado') THEN RAISE EXCEPTION 'La solicitud está cerrada o en revisión'; END IF;
 IF NOT v_s.precio_aceptado THEN RAISE EXCEPTION 'El precio debe estar acordado'; END IF;
 UPDATE public.solicitudes_servicio SET trabajo_terminado_prestador_at=coalesce(trabajo_terminado_prestador_at,now()),estado='trabajo_terminado',actualizado_at=now() WHERE id=p_solicitud_id;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(p_solicitud_id,'prestador','Trabajo terminado. ¿Podés confirmar la finalización y el pago?');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento) VALUES(p_solicitud_id,'prestador','trabajo_terminado_prestador');
 RETURN jsonb_build_object('ok',true,'estado','trabajo_terminado');
END;$$;

CREATE OR REPLACE FUNCTION public.confirmar_trabajo_pagado_cliente(p_token uuid,p_importe numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype; v_pct numeric(5,2);
BEGIN
 IF p_token IS NULL OR p_importe IS NULL OR p_importe<0 THEN RAISE EXCEPTION 'Datos de confirmación inválidos'; END IF;
 SELECT * INTO v_s FROM public.solicitudes_servicio WHERE token_cliente_chat=p_token OR token_confirmacion_cliente=p_token FOR UPDATE;
 IF NOT FOUND OR v_s.trabajo_terminado_prestador_at IS NULL THEN RAISE EXCEPTION 'El prestador todavía no marcó el trabajo terminado'; END IF;
 IF v_s.estado IN ('cancelado','en_revision') THEN RAISE EXCEPTION 'La solicitud está cancelada o en revisión'; END IF;
 IF v_s.importe_acordado IS DISTINCT FROM p_importe THEN RAISE EXCEPTION 'El importe no coincide con el precio acordado'; END IF;
 UPDATE public.solicitudes_servicio SET trabajo_terminado_cliente_at=coalesce(trabajo_terminado_cliente_at,now()),pago_cliente_confirmado_at=coalesce(pago_cliente_confirmado_at,now()),cliente_confirmo=true,cliente_confirmo_at=now(),estado=CASE WHEN pago_prestador_confirmado_at IS NULL THEN 'esperando_pago' ELSE 'completado' END,actualizado_at=now() WHERE id=v_s.id RETURNING * INTO v_s;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(v_s.id,'cliente','Confirmo: trabajo terminado y pagado.');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento,detalle) VALUES(v_s.id,'cliente','cliente_confirma_trabajo_y_pago',jsonb_build_object('importe',p_importe));
 IF v_s.pago_prestador_confirmado_at IS NOT NULL AND v_s.completado_at IS NULL THEN
  SELECT porcentaje_comision INTO v_pct FROM public.configuracion_plataforma WHERE id=1;
  IF v_pct IS NULL OR v_pct<0 OR v_pct>100 THEN RAISE EXCEPTION 'No se pudo validar la comisión'; END IF;
  UPDATE public.solicitudes_servicio SET porcentaje_comision=v_pct,base_comision=v_s.importe_acordado,importe_comision=round(v_s.importe_acordado*v_pct/100,2),comision_estado='pendiente',completado_at=now(),estado='completado',actualizado_at=now() WHERE id=v_s.id;
 END IF;
 RETURN jsonb_build_object('ok',true,'estado',CASE WHEN v_s.pago_prestador_confirmado_at IS NULL THEN 'esperando_confirmacion_pago_prestador' ELSE 'completado' END);
END;$$;

CREATE OR REPLACE FUNCTION public.confirmar_pago_recibido_prestador(p_solicitud_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype; v_pct numeric(5,2);
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Iniciá sesión'; END IF;
 SELECT s.* INTO v_s FROM public.solicitudes_servicio s JOIN public.comercios c ON c.id=s.comercio_id WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid() FOR UPDATE OF s;
 IF NOT FOUND OR v_s.pago_cliente_confirmado_at IS NULL THEN RAISE EXCEPTION 'El cliente todavía no confirmó el pago'; END IF;
 IF v_s.estado IN ('cancelado','en_revision') THEN RAISE EXCEPTION 'La solicitud está cancelada o en revisión'; END IF;
 UPDATE public.solicitudes_servicio SET pago_prestador_confirmado_at=coalesce(pago_prestador_confirmado_at,now()),prestador_confirmo=true,prestador_confirmo_at=now(),estado='completado',actualizado_at=now() WHERE id=v_s.id RETURNING * INTO v_s;
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(v_s.id,'prestador','Confirmo que recibí el pago.');
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento) VALUES(v_s.id,'prestador','prestador_confirma_pago_recibido');
 IF v_s.completado_at IS NULL THEN
  SELECT porcentaje_comision INTO v_pct FROM public.configuracion_plataforma WHERE id=1;
  IF v_pct IS NULL OR v_pct<0 OR v_pct>100 THEN RAISE EXCEPTION 'No se pudo validar la comisión'; END IF;
  UPDATE public.solicitudes_servicio SET porcentaje_comision=v_pct,base_comision=v_s.importe_acordado,importe_comision=round(v_s.importe_acordado*v_pct/100,2),comision_estado='pendiente',completado_at=now(),estado='completado',actualizado_at=now() WHERE id=v_s.id;
 END IF;
 RETURN jsonb_build_object('ok',true,'estado','completado');
END;$$;

CREATE OR REPLACE FUNCTION public.cancelar_solicitud_servicio(p_solicitud_id uuid,p_token uuid,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE v_s public.solicitudes_servicio%rowtype; v_actor text;
BEGIN
 SELECT * INTO v_s FROM public.solicitudes_servicio WHERE id=p_solicitud_id AND (token_cliente_chat=p_token OR token_confirmacion_cliente=p_token) FOR UPDATE;
 IF FOUND THEN v_actor='cliente';
 ELSE
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acceso inválido'; END IF;
  SELECT s.* INTO v_s FROM public.solicitudes_servicio s JOIN public.comercios c ON c.id=s.comercio_id WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid() FOR UPDATE OF s;
  IF NOT FOUND THEN RAISE EXCEPTION 'No tenés acceso a esta solicitud'; END IF;
  v_actor='prestador';
 END IF;
 IF v_s.estado IN ('completado','cancelado','en_revision') THEN RAISE EXCEPTION 'La solicitud ya está cerrada'; END IF;
 IF v_s.llegada_prestador_at IS NOT NULL THEN RAISE EXCEPTION 'Después de la llegada, usá Reportar problema para dejar constancia y pedir revisión'; END IF;
 UPDATE public.solicitudes_servicio SET estado='cancelado',cancelado_por=v_actor,motivo_cancelacion=left(trim(coalesce(p_motivo,'')),500),actualizado_at=now() WHERE id=p_solicitud_id;
 INSERT INTO public.eventos_servicio(solicitud_id,actor,evento,detalle) VALUES(p_solicitud_id,v_actor,'solicitud_cancelada',jsonb_build_object('motivo',left(trim(coalesce(p_motivo,'')),500)));
 INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido) VALUES(p_solicitud_id,v_actor,'Solicitud cancelada. Motivo: '||left(trim(coalesce(p_motivo,'')),500));
 RETURN jsonb_build_object('ok',true,'estado','cancelado');
END;$$;

REVOKE ALL ON FUNCTION public.proponer_precio_servicio(uuid,numeric) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.proponer_precio_servicio(uuid,numeric) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.aceptar_precio_servicio(uuid,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.aceptar_precio_servicio(uuid,numeric) TO anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.aceptar_precio_propuesto_cliente(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.aceptar_precio_propuesto_cliente(uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.marcar_llegada_prestador(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.marcar_llegada_prestador(uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.confirmar_llegada_cliente(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.confirmar_llegada_cliente(uuid) TO anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.marcar_trabajo_terminado_prestador(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.marcar_trabajo_terminado_prestador(uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.confirmar_trabajo_pagado_cliente(uuid,numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.confirmar_trabajo_pagado_cliente(uuid,numeric) TO anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.confirmar_pago_recibido_prestador(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.confirmar_pago_recibido_prestador(uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.cancelar_solicitud_servicio(uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.cancelar_solicitud_servicio(uuid,uuid,text) TO anon,authenticated,service_role;
NOTIFY pgrst,'reload schema';
