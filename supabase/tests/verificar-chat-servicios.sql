-- Pruebas de autorización y separación de roles del chat.
-- Cliente anónimo: se prueba el permiso real de rol anon y su token privado.
SET ROLE anon;
SELECT set_config('request.jwt.claim.sub','',false);
SELECT public.enviar_mensaje_servicio(
  '40000000-0000-0000-0000-000000000001',
  'Mensaje de prueba del cliente'
);
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','',false);
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.mensajes_servicio
    WHERE solicitud_id='30000000-0000-0000-0000-000000000001'
      AND emisor='cliente' AND contenido='Mensaje de prueba del cliente'
  ) THEN RAISE EXCEPTION 'FALLO: el mensaje del cliente no quedó registrado correctamente'; END IF;
END
$$;

-- Token nulo e inválido deben rechazarse.
DO $$
BEGIN
  BEGIN
    PERFORM public.enviar_mensaje_servicio(NULL, 'No debe entrar');
    RAISE EXCEPTION 'FALLO: se aceptó token nulo';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='FALLO: se aceptó token nulo' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.enviar_mensaje_servicio('49999999-0000-0000-0000-000000000099', 'No debe entrar');
    RAISE EXCEPTION 'FALLO: se aceptó token inválido';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='FALLO: se aceptó token inválido' THEN RAISE; END IF;
  END;
END
$$;

-- Un titular autenticado no puede usar el ID de solicitud como token cliente.
DO $$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  BEGIN
    PERFORM public.enviar_mensaje_servicio('30000000-0000-0000-0000-000000000001','Suplantación');
    RAISE EXCEPTION 'FALLO: el titular pudo escribir como cliente';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='FALLO: el titular pudo escribir como cliente' THEN RAISE; END IF;
  END;
END
$$;

-- Prestador autenticado: se prueba el permiso real de rol authenticated.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
SELECT public.enviar_mensaje_servicio_prestador('30000000-0000-0000-0000-000000000001','Mensaje del prestador');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','',false);
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.mensajes_servicio
    WHERE solicitud_id='30000000-0000-0000-0000-000000000001'
      AND emisor='prestador' AND contenido='Mensaje del prestador'
  ) THEN RAISE EXCEPTION 'FALLO: no se registró el mensaje del prestador'; END IF;
END
$$;

-- Otro titular no puede escribir ni leer la conversación ajena.
DO $$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
  BEGIN
    PERFORM public.enviar_mensaje_servicio_prestador('30000000-0000-0000-0000-000000000001','Intrusión');
    RAISE EXCEPTION 'FALLO: un tercero pudo enviar mensaje';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='FALLO: un tercero pudo enviar mensaje' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.listar_mensajes_servicio('30000000-0000-0000-0000-000000000001',NULL);
    RAISE EXCEPTION 'FALLO: un tercero pudo leer la conversación';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='FALLO: un tercero pudo leer la conversación' THEN RAISE; END IF;
  END;
END
$$;

-- El cliente puede leer con su token; el prestador propietario puede leer con su sesión.
DO $$
DECLARE v_result jsonb;
BEGIN
  PERFORM set_config('request.jwt.claim.sub','',true);
  v_result := public.listar_mensajes_servicio(
    '30000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000001'
  );
  IF jsonb_array_length(v_result)<1 THEN RAISE EXCEPTION 'FALLO: el cliente no pudo leer'; END IF;
  PERFORM set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  v_result := public.listar_mensajes_servicio('30000000-0000-0000-0000-000000000001',NULL);
  IF jsonb_array_length(v_result)<1 THEN RAISE EXCEPTION 'FALLO: el prestador no pudo leer'; END IF;
END
$$;

-- El cliente también consulta el estado de su solicitud usando el token privado.
SET ROLE anon;
DO $$
DECLARE v_estado jsonb;
BEGIN
  v_estado := public.obtener_estado_solicitud_cliente(
    '30000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000001'
  );
  IF v_estado->>'estado' <> 'pendiente' THEN
    RAISE EXCEPTION 'FALLO: el cliente no recibió el estado esperado';
  END IF;
  BEGIN
    PERFORM public.obtener_estado_solicitud_cliente(
      '30000000-0000-0000-0000-000000000001',
      '49999999-0000-0000-0000-000000000099'
    );
    RAISE EXCEPTION 'FALLO: la RPC de estado aceptó un token incorrecto';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='FALLO: la RPC de estado aceptó un token incorrecto' THEN RAISE; END IF;
  END;
END
$$;
RESET ROLE;

SELECT 'OK: pruebas de seguridad del chat completadas' AS resultado;
