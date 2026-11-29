\set ON_ERROR_STOP on

-- 1. La migración debe dejar 2% general y preservar la comisión histórica.
DO $$
BEGIN
  IF (SELECT porcentaje_comision FROM public.configuracion_plataforma WHERE id=1) <> 2.00 THEN
    RAISE EXCEPTION 'La comisión general no quedó en 2%%';
  END IF;
  IF (SELECT porcentaje FROM public.comisiones WHERE pedido_id='00000000-0000-4000-8000-000000000301') <> 5.00
     OR (SELECT importe_comision FROM public.comisiones WHERE pedido_id='00000000-0000-4000-8000-000000000301') <> 250.00 THEN
    RAISE EXCEPTION 'La comisión histórica fue alterada';
  END IF;
END $$;

-- 2. Solo administración puede fijar una comisión personalizada.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
DO $$
BEGIN
  BEGIN
    UPDATE public.comercios SET porcentaje_comision=1.00
    WHERE id='00000000-0000-4000-8000-000000000101';
    RAISE EXCEPTION 'FALLO: un comercio pudo cambiar su propia comisión';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END $$;
RESET ROLE;

-- 3. Administración puede establecer 1%, y puede volver a la tarifa general.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SELECT public.administrar_comision_comercio('00000000-0000-4000-8000-000000000102',1.00);
RESET ROLE;

-- 4. Pedidos nuevos calculan 2% general y 1% personalizado sobre $10.000.
DO $$
DECLARE
  v_general jsonb;
  v_personalizado jsonb;
BEGIN
  v_general := public.crear_pedido_marketplace(
    '00000000-0000-4000-8000-000000000101',
    '[{"producto_id":"00000000-0000-4000-8000-000000000201","cantidad":1}]'::jsonb,
    'Comprador General','general@example.test','1112345678',NULL,NULL,NULL
  );
  IF (v_general->>'comision_porcentaje')::numeric <> 2.00
     OR (v_general->>'comision_estimativa')::numeric <> 200.00 THEN
    RAISE EXCEPTION 'Cálculo general incorrecto: %',v_general;
  END IF;

  v_personalizado := public.crear_pedido_marketplace(
    '00000000-0000-4000-8000-000000000102',
    '[{"producto_id":"00000000-0000-4000-8000-000000000202","cantidad":1}]'::jsonb,
    'Comprador Personalizado','personalizado@example.test','1112345678',NULL,NULL,NULL
  );
  IF (v_personalizado->>'comision_porcentaje')::numeric <> 1.00
     OR (v_personalizado->>'comision_estimativa')::numeric <> 100.00 THEN
    RAISE EXCEPTION 'Cálculo personalizado incorrecto: %',v_personalizado;
  END IF;
END $$;

-- 5. Rechaza valores fuera del rango permitido.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
DO $$
BEGIN
  BEGIN
    PERFORM public.administrar_comision_comercio('00000000-0000-4000-8000-000000000102',51.00);
    RAISE EXCEPTION 'FALLO: se aceptó una comisión superior al 50%%';
  EXCEPTION WHEN invalid_parameter_value THEN
    NULL;
  END;
  PERFORM public.administrar_comision_comercio('00000000-0000-4000-8000-000000000102',NULL);
END $$;
RESET ROLE;

DO $$
BEGIN
  IF (SELECT porcentaje_comision FROM public.comercios WHERE id='00000000-0000-4000-8000-000000000102') IS NOT NULL THEN
    RAISE EXCEPTION 'No se restauró la tarifa general';
  END IF;
  IF (SELECT porcentaje_comision FROM public.configuracion_plataforma WHERE id=1) <> 2.00 THEN
    RAISE EXCEPTION 'La tarifa general cambió inesperadamente';
  END IF;
END $$;

SELECT 'OK: migración de comisiones, permisos, cálculo general/personalizado e históricos' AS resultado;
