-- Encontralo Ya: recepción transaccional e idempotente de pagos Mercado Pago.
-- Esta migración se aplica únicamente después de verificar el esquema real.
BEGIN;

ALTER TABLE public.pagos
  ADD COLUMN IF NOT EXISTS referencia_externa text,
  ADD COLUMN IF NOT EXISTS idempotencia text,
  ADD COLUMN IF NOT EXISTS fecha_confirmacion timestamptz,
  ADD COLUMN IF NOT EXISTS actualizado_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS datos_operativos jsonb;

-- La base ya dispone de índices únicos globales para idempotencia y referencia
-- externa. No se crean índices duplicados sobre las mismas columnas.
-- Se amplía el CHECK existente para permitir registrar cobros duplicados
-- sin tratarlos como pagos aprobados ni confirmar el pedido dos veces.
ALTER TABLE public.pagos
  DROP CONSTRAINT IF EXISTS pagos_estado_check;

ALTER TABLE public.pagos
  ADD CONSTRAINT pagos_estado_check CHECK (
    estado = ANY (ARRAY[
      'pendiente'::text,
      'aprobado'::text,
      'rechazado'::text,
      'cancelado'::text,
      'reembolsado'::text,
      'reembolso_parcial'::text,
      'en_disputa'::text,
      'duplicado_revision'::text,
      'duplicado_reembolsado'::text
    ])
  );

-- No crear el índice a ciegas si la base ya contiene más de un pago aprobado.
DO $$
DECLARE
  v_duplicados bigint;
BEGIN
  SELECT count(*) INTO v_duplicados
  FROM (
    SELECT pedido_id
    FROM public.pagos
    WHERE proveedor = 'mercado_pago'
      AND estado = 'aprobado'
    GROUP BY pedido_id
    HAVING count(*) > 1
  ) duplicados;

  IF v_duplicados > 0 THEN
    RAISE EXCEPTION
      'Hay % pedidos con más de un pago Mercado Pago aprobado. Revisar antes de aplicar el índice.',
      v_duplicados;
  END IF;
END
$$;

CREATE UNIQUE INDEX IF NOT EXISTS pagos_un_aprobado_mp_por_pedido_uidx
  ON public.pagos (pedido_id)
  WHERE proveedor = 'mercado_pago'
    AND estado = 'aprobado';

COMMENT ON INDEX public.pagos_un_aprobado_mp_por_pedido_uidx IS
  'Garantiza como máximo un pago Mercado Pago aprobado por pedido, también ante concurrencia.';

CREATE OR REPLACE FUNCTION public.registrar_pago_mercado_pago_seguro(p_evento jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_pedido_id uuid;
  v_comercio_id uuid;
  v_pago_id text;
  v_seller_id text;
  v_estado_mp text;
  v_estado_nuevo text;
  v_importe numeric(14,2);
  v_marketplace_fee numeric(14,2);
  v_total numeric(14,2);
  v_moneda text;
  v_live boolean;
  v_datos jsonb;
  v_pedido public.pedidos%rowtype;
  v_comision public.comisiones%rowtype;
  v_pago_actual public.pagos%rowtype;
  v_otro_aprobado boolean := false;
  v_es_duplicado boolean := false;
  v_estado_anterior text;
  v_pago_existia boolean := false;
  v_pago_confirmo_pedido boolean := false;
  v_pago_cobro_comision boolean := false;
BEGIN
  IF jsonb_typeof(p_evento) <> 'object' THEN
    RAISE EXCEPTION 'Evento inválido';
  END IF;

  v_pedido_id := (p_evento->>'pedido_id')::uuid;
  v_comercio_id := (p_evento->>'comercio_id')::uuid;
  v_pago_id := nullif(trim(p_evento->>'payment_id'), '');
  v_seller_id := nullif(trim(p_evento->>'seller_id'), '');
  v_estado_mp := lower(coalesce(p_evento->>'payment_status',''));
  v_importe := (p_evento->>'importe')::numeric;
  v_marketplace_fee := nullif(p_evento->>'marketplace_fee','')::numeric;
  v_moneda := upper(coalesce(p_evento->>'moneda',''));
  v_live := (p_evento->>'live_mode')::boolean;
  v_datos := coalesce(p_evento->'datos_operativos','{}'::jsonb);

  IF v_pedido_id IS NULL OR v_comercio_id IS NULL OR v_pago_id IS NULL
     OR v_seller_id IS NULL OR v_importe IS NULL OR v_importe <= 0
     OR v_moneda <> 'ARS' OR v_live IS NULL THEN
    RAISE EXCEPTION 'Datos del pago incompletos o inválidos';
  END IF;

  v_estado_nuevo := CASE v_estado_mp
    WHEN 'approved' THEN 'aprobado'
    WHEN 'pending' THEN 'pendiente'
    WHEN 'in_process' THEN 'pendiente'
    WHEN 'authorized' THEN 'pendiente'
    WHEN 'rejected' THEN 'rechazado'
    WHEN 'cancelled' THEN 'cancelado'
    WHEN 'refunded' THEN 'reembolsado'
    WHEN 'charged_back' THEN 'reembolsado'
    WHEN 'in_mediation' THEN 'en_disputa'
    -- Un reembolso parcial requiere consultar el endpoint de devoluciones
    -- y calcular el importe efectivamente devuelto; se deriva a revisión.
    WHEN 'partially_refunded' THEN 'en_disputa'
    ELSE NULL
  END;
  IF v_estado_nuevo IS NULL THEN
    RAISE EXCEPTION 'Estado de Mercado Pago no reconocido';
  END IF;

  -- Serializa todos los pagos del mismo pedido, incluso si Mercado Pago
  -- notifica simultáneamente dos IDs de pago diferentes.
  SELECT * INTO v_pedido
  FROM public.pedidos
  WHERE id = v_pedido_id
  FOR UPDATE;
  IF NOT FOUND OR v_pedido.comercio_id <> v_comercio_id THEN
    RAISE EXCEPTION 'El pedido no corresponde al comercio';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.conexiones_mercado_pago c
    JOIN public.mercado_pago_tokens_privado t ON t.comercio_id = c.comercio_id
    WHERE c.comercio_id = v_comercio_id
      AND c.estado = 'conectado'
      AND c.usuario_mercado_pago_id = v_seller_id
      AND t.usuario_mercado_pago_id = v_seller_id
      AND t.live_mode = v_live
  ) THEN
    RAISE EXCEPTION 'La cuenta Mercado Pago no coincide con el comercio';
  END IF;

  v_total := v_pedido.total;
  IF v_pedido.moneda <> 'ARS' OR abs(v_importe - v_total) > 0.01 THEN
    RAISE EXCEPTION 'El importe del pago no coincide con el pedido';
  END IF;

  SELECT * INTO v_comision
  FROM public.comisiones
  WHERE pedido_id = v_pedido_id
  FOR UPDATE;
  IF NOT FOUND OR v_comision.moneda <> 'ARS'
     OR abs(v_comision.base_calculo - v_total) > 0.01
     OR v_comision.importe_comision < 0
     OR v_comision.importe_comision > v_total THEN
    RAISE EXCEPTION 'La comisión del pedido no es válida';
  END IF;

  SELECT * INTO v_pago_actual
  FROM public.pagos
  WHERE proveedor = 'mercado_pago'
    AND referencia_externa = v_pago_id
  FOR UPDATE;

  v_pago_existia := FOUND;
  v_estado_anterior := v_pago_actual.estado;
  -- Recupera si este ID de pago fue el que confirmó la venta y liquidó
  -- la comisión. Compatibilidad: un registro que ya estaba aprobado antes
  -- de esta versión se considera previamente aplicado.
  v_pago_confirmo_pedido :=
    coalesce(v_pago_actual.datos_operativos->>'pedido_confirmado_por_este_pago' = 'true', false)
    OR (v_pago_existia AND v_estado_anterior = 'aprobado');
  v_pago_cobro_comision :=
    coalesce(v_pago_actual.datos_operativos->>'comision_cobrada_por_este_pago' = 'true', false)
    OR (v_pago_existia AND v_estado_anterior = 'aprobado');
  IF v_pago_existia AND v_pago_actual.pedido_id <> v_pedido_id THEN
    RAISE EXCEPTION 'El pago ya está asociado a otro pedido';
  END IF;

  IF v_pago_existia AND v_estado_anterior IN ('duplicado_revision','duplicado_reembolsado') THEN
    v_es_duplicado := true;
  ELSIF v_estado_nuevo = 'aprobado'
        AND (NOT v_pago_existia OR v_estado_anterior IS DISTINCT FROM 'aprobado') THEN
    -- También detecta el segundo cobro cuando primero había llegado como pendiente.
    -- Un pago aprobado que quedó en revisión por diferencia de comisión
    -- o disputa también representa dinero potencialmente capturado. No permitir
    -- que otro ID de pago confirme el mismo pedido hasta resolverlo.
    SELECT EXISTS (
      SELECT 1 FROM public.pagos p
      WHERE p.pedido_id = v_pedido_id
        AND p.proveedor = 'mercado_pago'
        AND p.estado IN ('aprobado', 'en_disputa')
        AND p.referencia_externa <> v_pago_id
    ) INTO v_otro_aprobado;
    v_es_duplicado := v_otro_aprobado;
  END IF;

  IF v_estado_anterior = 'duplicado_reembolsado' THEN
    v_es_duplicado := true;
    v_estado_nuevo := 'duplicado_reembolsado';
  ELSIF v_es_duplicado THEN
    IF v_estado_nuevo = 'reembolsado' THEN
      v_estado_nuevo := 'duplicado_reembolsado';
    ELSE
      v_estado_nuevo := 'duplicado_revision';
    END IF;
  ELSIF v_estado_anterior = 'reembolsado' AND v_estado_nuevo <> 'reembolsado' THEN
    -- Una notificación atrasada nunca puede revertir un reembolso/contracargo.
    v_estado_nuevo := 'reembolsado';
  ELSIF v_estado_anterior = 'aprobado' AND v_estado_nuevo NOT IN ('aprobado','reembolsado','en_disputa') THEN
    -- Una notificación vieja nunca puede degradar un pago aprobado.
    -- Una disputa real sí se conserva para revisión sin revertir automáticamente la comisión.
    v_estado_nuevo := 'aprobado';
  END IF;

  -- Un pago aprobado que llega cuando el pedido ya no está pendiente
  -- puede ser un pago tardío o una segunda vía de cobro (por ejemplo, efectivo
  -- confirmado antes). Se registra para revisión: no confirmar ni cobrar comisión.
  IF v_estado_nuevo = 'aprobado'
     AND v_estado_anterior IS DISTINCT FROM 'aprobado'
     AND NOT v_es_duplicado
     AND NOT v_pago_confirmo_pedido
     AND v_pedido.estado <> 'pendiente' THEN
    v_estado_nuevo := 'en_disputa';
  END IF;

  -- No confirmar una operación si Mercado Pago no devuelve exactamente la
  -- comisión que se guardó para el pedido. El pago queda en revisión y no
  -- liquida la comisión ni confirma el pedido automáticamente.
  IF v_estado_nuevo = 'aprobado'
     AND v_estado_anterior IS DISTINCT FROM 'aprobado'
     AND NOT v_pago_confirmo_pedido
     AND (v_marketplace_fee IS NULL
          OR abs(v_marketplace_fee - v_comision.importe_comision) > 0.01) THEN
    v_estado_nuevo := 'en_disputa';
  END IF;

  IF v_estado_nuevo = 'aprobado' AND NOT v_es_duplicado THEN
    v_pago_confirmo_pedido := true;
    v_pago_cobro_comision := true;
  END IF;

  v_datos := v_datos || jsonb_build_object(
    'pedido_confirmado_por_este_pago', v_pago_confirmo_pedido,
    'comision_cobrada_por_este_pago', v_pago_cobro_comision,
    'marketplace_fee_recibida', v_marketplace_fee,
    'marketplace_fee_esperada', v_comision.importe_comision,
    'marketplace_fee_validada',
      (v_marketplace_fee IS NOT NULL
       AND abs(v_marketplace_fee - v_comision.importe_comision) <= 0.01),
    'payment_id', v_pago_id,
    'payment_status', v_estado_mp,
    'live_mode', v_live,
    'incidencia_pago_duplicado', v_es_duplicado,
    'pedido_estado_al_recibir_pago', v_pedido.estado,
    'incidencia_pedido_no_pendiente', (v_pedido.estado <> 'pendiente'),
    'actualizado_at', now()
  );

  IF v_pago_existia THEN
    UPDATE public.pagos
    SET estado = v_estado_nuevo,
        importe = v_importe,
        moneda = v_moneda,
        fecha_confirmacion = CASE
          WHEN v_estado_nuevo = 'aprobado' THEN coalesce(fecha_confirmacion, nullif(p_evento->>'fecha_aprobacion','')::timestamptz, now())
          ELSE fecha_confirmacion
        END,
        datos_operativos = coalesce(datos_operativos,'{}'::jsonb) || v_datos,
        actualizado_at = now()
    WHERE proveedor = 'mercado_pago'
      AND referencia_externa = v_pago_id;
  ELSE
    INSERT INTO public.pagos (
      pedido_id, medio_pago, proveedor, estado, importe, moneda,
      referencia_externa, idempotencia, fecha_confirmacion,
      datos_operativos, actualizado_at
    ) VALUES (
      v_pedido_id, 'mercado_pago', 'mercado_pago', v_estado_nuevo,
      v_importe, v_moneda, v_pago_id, 'mp-payment-' || v_pago_id,
      CASE WHEN v_estado_nuevo = 'aprobado' THEN coalesce(nullif(p_evento->>'fecha_aprobacion','')::timestamptz, now()) ELSE NULL END,
      v_datos, now()
    );
  END IF;

  IF v_estado_nuevo = 'aprobado' AND NOT v_es_duplicado
     AND v_estado_anterior IS DISTINCT FROM 'aprobado' THEN
    UPDATE public.pedidos
    SET estado = CASE WHEN estado = 'pendiente' THEN 'confirmado' ELSE estado END,
        actualizado_at = now()
    WHERE id = v_pedido_id;

    UPDATE public.comisiones
    SET estado = 'cobrada',
        importe_cobrado = importe_comision,
        actualizado_at = now()
    WHERE pedido_id = v_pedido_id;
  ELSIF v_estado_nuevo = 'reembolsado'
        AND v_estado_anterior IN ('aprobado', 'en_disputa') THEN
    -- Solo revertir la venta/comisión si este ID de pago las había aplicado.
    -- Un cobro tardío, duplicado o retenido en disputa puede reembolsarse sin
    -- deshacer el pedido original confirmado por otro medio.
    IF v_pago_confirmo_pedido THEN
      UPDATE public.pedidos
      SET estado = 'reembolsado', actualizado_at = now()
      WHERE id = v_pedido_id;
    END IF;

    IF v_pago_cobro_comision THEN
      UPDATE public.comisiones
      SET estado = 'revertida',
          importe_cobrado = 0,
          actualizado_at = now()
      WHERE pedido_id = v_pedido_id;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'pedido_id', v_pedido_id,
    'payment_id', v_pago_id,
    'estado', v_estado_nuevo,
    'duplicado', v_es_duplicado
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_pago_mercado_pago_seguro(jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.registrar_pago_mercado_pago_seguro(jsonb)
  TO service_role;

COMMIT;
