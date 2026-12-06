-- Conciliación Marketplace atómica: solo confirma comisiones respaldadas
-- por el reporte oficial de ventas de Mercado Pago.
BEGIN;

CREATE OR REPLACE FUNCTION public.registrar_conciliacion_marketplace(
  p_pedido_id uuid,
  p_payment_id text,
  p_collector_id text,
  p_statement_id text,
  p_transaction_amount numeric,
  p_marketplace_fee numeric,
  p_net_received numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_pago public.pagos%ROWTYPE;
  v_comision public.comisiones%ROWTYPE;
  v_operational jsonb;
  v_now timestamptz := pg_catalog.now();
BEGIN
  IF p_pedido_id IS NULL OR p_payment_id IS NULL OR p_collector_id IS NULL
     OR p_statement_id IS NULL OR p_transaction_amount IS NULL
     OR p_transaction_amount <= 0 OR p_marketplace_fee IS NULL
     OR p_marketplace_fee < 0 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'reason', 'invalid_arguments');
  END IF;

  SELECT * INTO v_pago
  FROM public.pagos
  WHERE pedido_id = p_pedido_id AND proveedor = 'mercado_pago'
  FOR UPDATE;

  IF NOT FOUND OR v_pago.estado <> 'aprobado' THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'reason', 'approved_payment_not_found');
  END IF;

  v_operational := coalesce(v_pago.datos_operativos, '{}'::jsonb);
  IF v_operational->>'payment_id' IS DISTINCT FROM p_payment_id
     OR v_operational->>'collector_id' IS DISTINCT FROM p_collector_id
     OR abs(v_pago.importe - p_transaction_amount) > 0.01 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'reason', 'payment_identity_mismatch');
  END IF;

  SELECT * INTO v_comision
  FROM public.comisiones
  WHERE pedido_id = p_pedido_id
  FOR UPDATE;

  IF NOT FOUND OR abs(v_comision.importe_comision - p_marketplace_fee) > 0.01 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'reason', 'commission_amount_mismatch');
  END IF;

  UPDATE public.pagos
  SET datos_operativos = v_operational || pg_catalog.jsonb_build_object(
        'marketplace_fee_payment_response', p_marketplace_fee,
        'marketplace_fee_verification', 'reported_by_marketplace_sales_report',
        'marketplace_sales_report_statement_id', p_statement_id,
        'marketplace_sales_report_collector_id', p_collector_id,
        'marketplace_sales_report_net_received', p_net_received,
        'marketplace_sales_report_reconciled_at', v_now
      ),
      actualizado_at = v_now
  WHERE id = v_pago.id;

  UPDATE public.comisiones
  SET estado = 'cobrada',
      importe_cobrado = p_marketplace_fee,
      actualizado_at = v_now
  WHERE id = v_comision.id;

  RETURN pg_catalog.jsonb_build_object(
    'ok', true,
    'pedido_id', p_pedido_id,
    'importe_cobrado', p_marketplace_fee,
    'net_received_amount', p_net_received
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_conciliacion_marketplace(uuid, text, text, text, numeric, numeric, numeric)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.registrar_conciliacion_marketplace(uuid, text, text, text, numeric, numeric, numeric)
  TO service_role;

COMMIT;
