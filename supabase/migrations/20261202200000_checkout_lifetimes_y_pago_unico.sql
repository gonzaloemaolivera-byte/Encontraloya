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

COMMIT;
