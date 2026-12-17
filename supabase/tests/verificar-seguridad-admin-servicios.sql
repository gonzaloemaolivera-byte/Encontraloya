-- Pruebas de regresión para la migración de seguridad administrativa y servicios.
DO $$
DECLARE
  v_def text;
BEGIN
  IF has_function_privilege('anon', 'public.obtener_resumen_ganancias_admin()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FALLO: anon conserva ejecución del resumen financiero';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.obtener_resumen_ganancias_admin()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FALLO: authenticated perdió ejecución del resumen financiero';
  END IF;

  SELECT lower(pg_get_functiondef('public.obtener_resumen_ganancias_admin()'::regprocedure))
    INTO v_def;
  IF position('auth.uid() is null' IN v_def) = 0
     OR position('email_confirmed_at is not null' IN v_def) = 0 THEN
    RAISE EXCEPTION 'FALLO: el resumen financiero no exige usuario y correo confirmados';
  END IF;

  SELECT lower(pg_get_functiondef('public.aceptar_precio_servicio(uuid,numeric)'::regprocedure))
    INTO v_def;
  IF position('p_precio is null' IN v_def) = 0
     OR position('p_precio < 0' IN v_def) = 0
     OR position('estado is distinct from ''negociando''' IN v_def) = 0 THEN
    RAISE EXCEPTION 'FALLO: faltan validaciones de precio o estado en aceptar_precio_servicio';
  END IF;
END;
$$;

-- Las validaciones de importe deben ejecutarse antes de buscar un token.
DO $$
DECLARE
  v_case integer;
BEGIN
  FOR v_case IN 1..3 LOOP
    BEGIN
      IF v_case = 1 THEN
        PERFORM public.aceptar_precio_servicio(NULL, NULL);
      ELSIF v_case = 2 THEN
        PERFORM public.aceptar_precio_servicio(NULL, -1);
      ELSE
        PERFORM public.aceptar_precio_servicio(NULL, 100000000001);
      END IF;
      RAISE EXCEPTION 'FALLO: se aceptó un importe inválido (caso %)', v_case;
    EXCEPTION
      WHEN SQLSTATE '22023' THEN
        NULL;
    END;
  END LOOP;
END;
$$;
