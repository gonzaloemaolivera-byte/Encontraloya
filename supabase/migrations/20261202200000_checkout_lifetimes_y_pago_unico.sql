-- Encontralo Ya: separar vencimientos de checkout/seguimiento y evitar
-- dos pagos Mercado Pago aprobados para un mismo pedido.
-- Esta migración solo modifica estructura/índices; no altera pagos ni pedidos.
-- Si ya existen dos pagos aprobados para un pedido, aborta para revisión manual.

BEGIN;

ALTER TABLE public.checkout_tokens_privado
  ADD COLUMN IF NOT EXISTS checkout_expira_at timestamptz,
  ADD COLUMN IF NOT EXISTS seguimiento_expira_at timestamptz;

-- Compatibilidad: conserva el vencimiento actual como vencimiento de seguimiento.
-- El código nuevo deberá establecer checkout_expira_at (corto) y
-- seguimiento_expira_at (largo) explícitamente al emitir cada token.
UPDATE public.checkout_tokens_privado
SET seguimiento_expira_at = expira_at
WHERE seguimiento_expira_at IS NULL;

COMMENT ON COLUMN public.checkout_tokens_privado.checkout_expira_at IS
  'Vencimiento breve que autoriza exclusivamente iniciar/reutilizar el checkout.';
COMMENT ON COLUMN public.checkout_tokens_privado.seguimiento_expira_at IS
  'Vencimiento independiente del código privado para consultar el estado del pedido.';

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


-- La consulta de estado usa el vencimiento de seguimiento, no el del checkout.
CREATE OR REPLACE FUNCTION public.consultar_estado_pedido(
  p_pedido_id uuid,
  p_token text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_token_hash text;
  v_result jsonb;
BEGIN
  IF p_pedido_id IS NULL OR p_token IS NULL
     OR p_token !~ '^[0-9a-fA-F]{64}$' THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false, 'mensaje', 'El código de seguimiento no es válido.'
    );
  END IF;

  v_token_hash := pg_catalog.encode(
    pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.lower(p_token), 'UTF8')),
    'hex'
  );

  IF NOT EXISTS (
    SELECT 1
    FROM public.checkout_tokens_privado t
    WHERE t.pedido_id = p_pedido_id
      AND t.token_hash = v_token_hash
      AND coalesce(t.seguimiento_expira_at, t.expira_at) > pg_catalog.now()
  ) THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false, 'mensaje', 'No pudimos validar el código de seguimiento de este pedido.'
    );
  END IF;

  SELECT pg_catalog.jsonb_build_object(
    'ok', true,
    'numero_pedido', p.numero_pedido,
    'estado', p.estado,
    'total', p.total,
    'moneda', p.moneda,
    'creado_at', p.creado_at,
    'actualizado_at', p.actualizado_at,
    'pago', (
      SELECT pg_catalog.jsonb_build_object(
        'estado', pg.estado,
        'medio_pago', pg.medio_pago,
        'importe', pg.importe,
        'moneda', pg.moneda,
        'creado_at', pg.creado_at,
        'actualizado_at', pg.actualizado_at
      )
      FROM public.pagos pg
      WHERE pg.pedido_id = p.id
      ORDER BY pg.creado_at DESC
      LIMIT 1
    ),
    'pagos', coalesce((
      SELECT pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'estado', pg.estado,
          'medio_pago', pg.medio_pago,
          'importe', pg.importe,
          'moneda', pg.moneda,
          'creado_at', pg.creado_at
        ) ORDER BY pg.creado_at
      )
      FROM public.pagos pg
      WHERE pg.pedido_id = p.id
    ), '[]'::jsonb)
  )
  INTO v_result
  FROM public.pedidos p
  WHERE p.id = p_pedido_id;

  IF v_result IS NULL THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false, 'mensaje', 'No encontramos el pedido.'
    );
  END IF;

  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.consultar_estado_pedido(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consultar_estado_pedido(uuid, text)
  TO service_role;


-- Mantiene el seguimiento extendido 90 días al completar el pedido, como
-- requiere el flujo de reseñas existente. Se actualizan ambas columnas para
-- conservar compatibilidad con funciones de reseñas que aún leen expira_at.
CREATE OR REPLACE FUNCTION public.extender_token_seguimiento_para_resena()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF NEW.estado = 'completado' AND OLD.estado IS DISTINCT FROM NEW.estado THEN
    UPDATE public.checkout_tokens_privado
    SET expira_at = CASE
          WHEN expira_at > pg_catalog.now() + interval '90 days'
            THEN expira_at
          ELSE pg_catalog.now() + interval '90 days'
        END,
        seguimiento_expira_at = CASE
          WHEN seguimiento_expira_at > pg_catalog.now() + interval '90 days'
            THEN seguimiento_expira_at
          ELSE pg_catalog.now() + interval '90 days'
        END
    WHERE pedido_id = NEW.id;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.extender_token_seguimiento_para_resena()
  FROM PUBLIC, anon, authenticated;

COMMIT;
 THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false, 'mensaje', 'El código de seguimiento no es válido.'
    );
  END IF;

  v_token_hash := pg_catalog.encode(
    pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.lower(p_token), 'UTF8')),
    'hex'
  );

  IF NOT EXISTS (
    SELECT 1
    FROM public.checkout_tokens_privado t
    WHERE t.pedido_id = p_pedido_id
      AND t.token_hash = v_token_hash
      AND coalesce(t.seguimiento_expira_at, t.expira_at) > pg_catalog.now()
  ) THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false, 'mensaje', 'No pudimos validar el código de seguimiento de este pedido.'
    );
  END IF;

  SELECT pg_catalog.jsonb_build_object(
    'ok', true,
    'numero_pedido', p.numero_pedido,
    'estado', p.estado,
    'total', p.total,
    'moneda', p.moneda,
    'creado_at', p.creado_at,
    'actualizado_at', p.actualizado_at,
    'pago', (
      SELECT pg_catalog.jsonb_build_object(
        'estado', pg.estado,
        'medio_pago', pg.medio_pago,
        'importe', pg.importe,
        'moneda', pg.moneda,
        'creado_at', pg.creado_at,
        'actualizado_at', pg.actualizado_at
      )
      FROM public.pagos pg
      WHERE pg.pedido_id = p.id
      ORDER BY pg.creado_at DESC
      LIMIT 1
    ),
    'pagos', coalesce((
      SELECT pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'estado', pg.estado,
          'medio_pago', pg.medio_pago,
          'importe', pg.importe,
          'moneda', pg.moneda,
          'creado_at', pg.creado_at
        ) ORDER BY pg.creado_at
      )
      FROM public.pagos pg
      WHERE pg.pedido_id = p.id
    ), '[]'::jsonb)
  )
  INTO v_result
  FROM public.pedidos p
  WHERE p.id = p_pedido_id;

  IF v_result IS NULL THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false, 'mensaje', 'No encontramos el pedido.'
    );
  END IF;

  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.consultar_estado_pedido(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consultar_estado_pedido(uuid, text)
  TO service_role;

COMMIT;
