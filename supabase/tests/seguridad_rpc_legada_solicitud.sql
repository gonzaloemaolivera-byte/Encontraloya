-- Verifica que el endpoint heredado no quede disponible para clientes.
DO $$
DECLARE
  v_funcion regprocedure := to_regprocedure('public.crear_solicitud_servicio(uuid,text,text,text,text)');
BEGIN
  IF v_funcion IS NOT NULL THEN
    IF has_function_privilege('anon', v_funcion, 'EXECUTE') THEN
      RAISE EXCEPTION 'FALLO: anon conserva EXECUTE sobre crear_solicitud_servicio';
    END IF;
    IF has_function_privilege('authenticated', v_funcion, 'EXECUTE') THEN
      RAISE EXCEPTION 'FALLO: authenticated conserva EXECUTE sobre crear_solicitud_servicio';
    END IF;
    IF NOT has_function_privilege('service_role', v_funcion, 'EXECUTE') THEN
      RAISE EXCEPTION 'FALLO: service_role perdió EXECUTE sobre crear_solicitud_servicio';
    END IF;
  ELSE
    RAISE NOTICE 'La RPC heredada no existe en este entorno; no hay endpoint que restringir.';
  END IF;
END
$$;
