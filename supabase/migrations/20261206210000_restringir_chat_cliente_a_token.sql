-- El chat del cliente solo puede escribir usando su token privado.
-- Los mensajes del prestador se envian por enviar_mensaje_servicio_prestador(),
-- que valida la propiedad del comercio contra auth.uid().
CREATE OR REPLACE FUNCTION public.enviar_mensaje_servicio(
  p_token uuid,
  p_contenido text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_s public.solicitudes_servicio%rowtype;
  v_contenido text;
BEGIN
  v_contenido := trim(coalesce(p_contenido, ''));

  IF p_token IS NULL THEN
    RAISE EXCEPTION 'Acceso inválido';
  END IF;

  IF length(v_contenido) < 1 OR length(p_contenido) > 2000 THEN
    RAISE EXCEPTION 'Mensaje inválido';
  END IF;

  SELECT *
    INTO v_s
    FROM public.solicitudes_servicio
   WHERE token_cliente_chat = p_token
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No tenés acceso a esta conversación';
  END IF;

  INSERT INTO public.mensajes_servicio (solicitud_id, emisor, contenido)
  VALUES (v_s.id, 'cliente', v_contenido);

  RETURN jsonb_build_object('ok', true);
END;
$function$;

COMMENT ON FUNCTION public.enviar_mensaje_servicio(uuid, text) IS
'Envio de mensajes del cliente mediante token_cliente_chat (no requiere sesion autenticada). Los prestadores deben usar enviar_mensaje_servicio_prestador().';
