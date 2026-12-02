\set ON_ERROR_STOP on

DO $$
DECLARE
  v_stats regprocedure := 'public.obtener_estadisticas_visitas()'::regprocedure;
  v_finance regprocedure := 'public.obtener_resumen_ganancias_admin()'::regprocedure;
  v_result jsonb;
BEGIN
  IF has_function_privilege('anon', v_stats, 'EXECUTE') THEN
    RAISE EXCEPTION 'anon no debe poder ejecutar obtener_estadisticas_visitas';
  END IF;
  IF NOT has_function_privilege('authenticated', v_stats, 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated debe poder ejecutar obtener_estadisticas_visitas';
  END IF;
  IF has_function_privilege('anon', v_finance, 'EXECUTE') THEN
    RAISE EXCEPTION 'anon no debe poder ejecutar obtener_resumen_ganancias_admin';
  END IF;
  IF NOT has_function_privilege('authenticated', v_finance, 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated debe conservar EXECUTE en resumen financiero';
  END IF;
END;
$$;

-- La cuenta administrativa confirmada puede consultar y recibe rangos correctos.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
DO $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.obtener_estadisticas_visitas();
  IF (v_result->>'total')::integer <> 4 THEN
    RAISE EXCEPTION 'Total esperado 4; recibido %', v_result->>'total';
  END IF;
  IF (v_result->>'hoy')::integer <> 1 THEN
    RAISE EXCEPTION 'Hoy esperado 1; recibido %', v_result->>'hoy';
  END IF;
  IF (v_result->>'ayer')::integer <> 1 THEN
    RAISE EXCEPTION 'Ayer esperado 1; recibido %', v_result->>'ayer';
  END IF;
  IF (v_result->>'ultimos_7_dias')::integer <> 2 THEN
    RAISE EXCEPTION 'Últimos 7 días esperado 2; recibido %', v_result->>'ultimos_7_dias';
  END IF;
  IF (v_result->>'ultimos_30_dias')::integer <> 4 THEN
    RAISE EXCEPTION 'Últimos 30 días esperado 4; recibido %', v_result->>'ultimos_30_dias';
  END IF;
  IF jsonb_array_length(v_result->'diarias') <> 30 THEN
    RAISE EXCEPTION 'El gráfico debe devolver 30 días';
  END IF;
END;
$$;

-- Usuario común autenticado: la función debe rechazarlo.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.obtener_estadisticas_visitas();
    RAISE EXCEPTION 'La consulta debía rechazarse para usuario común';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$$;

-- Usuario sin correo confirmado: también debe ser rechazado.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000003', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.obtener_estadisticas_visitas();
    RAISE EXCEPTION 'La consulta debía rechazarse para usuario sin confirmar';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$$;
RESET ROLE;

-- La función de estadísticas debe ser invocable sólo por authenticated.
DO $$
BEGIN
  IF has_function_privilege('anon', 'public.obtener_estadisticas_visitas()', 'EXECUTE') THEN
    RAISE EXCEPTION 'El permiso anon sigue presente';
  END IF;
  RAISE NOTICE 'Pruebas de permisos, autenticación, fechas y gráfico completadas.';
END;
$$;
