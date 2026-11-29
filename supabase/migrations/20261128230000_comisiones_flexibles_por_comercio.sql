-- Comisión general del 2% y tarifas negociables por comercio.
-- Los pedidos y comisiones ya existentes no se modifican.
BEGIN;

ALTER TABLE public.comercios
  ADD COLUMN IF NOT EXISTS porcentaje_comision numeric(5,2);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'comercios_porcentaje_comision_rango'
      AND conrelid = 'public.comercios'::regclass
  ) THEN
    ALTER TABLE public.comercios
      ADD CONSTRAINT comercios_porcentaje_comision_rango
      CHECK (porcentaje_comision IS NULL OR (porcentaje_comision >= 0 AND porcentaje_comision <= 50));
  END IF;
END $$;

UPDATE public.configuracion_plataforma
SET porcentaje_comision = 2.00, actualizado_at = now()
WHERE id = 1;

CREATE OR REPLACE FUNCTION public.obtener_comision_plataforma()
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT coalesce(
    (SELECT porcentaje_comision / 100
     FROM public.configuracion_plataforma
     WHERE id = 1),
    0.02::numeric
  );
$function$;

-- El disparador reemplaza el porcentaje global por el acordado con el comercio
-- justo antes de guardar la comisión de cada pedido.
CREATE OR REPLACE FUNCTION private.aplicar_comision_comercio_pedido()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_porcentaje numeric(5,2);
BEGIN
  SELECT coalesce(c.porcentaje_comision, cfg.porcentaje_comision)
    INTO v_porcentaje
    FROM public.pedidos p
    JOIN public.comercios c ON c.id = p.comercio_id
    CROSS JOIN public.configuracion_plataforma cfg
   WHERE p.id = NEW.pedido_id
     AND cfg.id = 1;

  IF v_porcentaje IS NULL OR v_porcentaje < 0 OR v_porcentaje > 50 THEN
    RAISE EXCEPTION 'No se pudo validar la comisión del comercio';
  END IF;

  NEW.porcentaje := v_porcentaje;
  NEW.importe_comision := round(NEW.base_calculo * v_porcentaje / 100, 2);
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_aplicar_comision_comercio_pedido ON public.comisiones;
CREATE TRIGGER trg_aplicar_comision_comercio_pedido
BEFORE INSERT ON public.comisiones
FOR EACH ROW
EXECUTE FUNCTION private.aplicar_comision_comercio_pedido();

REVOKE ALL ON FUNCTION private.aplicar_comision_comercio_pedido() FROM PUBLIC, anon, authenticated;

-- Devuelve al checkout el porcentaje real aplicado por el disparador.
CREATE OR REPLACE FUNCTION public.crear_pedido_marketplace_con_pago(
  p_comercio_id uuid,
  p_items jsonb,
  p_comprador_nombre text,
  p_comprador_email text,
  p_comprador_telefono text,
  p_direccion_entrega text,
  p_notas text,
  p_huella text,
  p_medio_pago text
)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_result jsonb;
  v_pedido_id uuid;
  v_total numeric(14,2);
  v_porcentaje numeric(5,2);
  v_importe_comision numeric(14,2);
BEGIN
  IF p_medio_pago NOT IN ('efectivo', 'mercado_pago') THEN
    RAISE EXCEPTION 'Medio de pago no válido';
  END IF;

  v_result := public.crear_pedido_marketplace(
    p_comercio_id, p_items, p_comprador_nombre, p_comprador_email,
    p_comprador_telefono, p_direccion_entrega, p_notas, p_huella
  );

  IF coalesce((v_result->>'ok')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'No se pudo crear el pedido';
  END IF;

  v_pedido_id := (v_result->>'pedido_id')::uuid;
  v_total := (v_result->>'total')::numeric;

  SELECT porcentaje, importe_comision
    INTO v_porcentaje, v_importe_comision
    FROM public.comisiones
   WHERE pedido_id = v_pedido_id;

  IF p_medio_pago = 'efectivo' THEN
    INSERT INTO public.pagos (
      pedido_id, medio_pago, proveedor, estado, importe, moneda, datos_operativos
    ) VALUES (
      v_pedido_id, 'efectivo', 'manual', 'pendiente', v_total, 'ARS',
      jsonb_build_object('modalidad', 'al_retirar_o_recibir')
    );
  END IF;

  RETURN (v_result - 'comision_porcentaje' - 'comision_estimativa') || jsonb_build_object(
    'medio_pago', p_medio_pago,
    'estado_pago', 'pendiente',
    'comision_porcentaje', v_porcentaje,
    'comision_estimativa', v_importe_comision
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.listar_comercios_administracion()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF NOT private.usuario_es_admin_encontralo_ya() THEN
    RAISE EXCEPTION 'Acceso reservado a administración' USING errcode = '42501';
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', c.id,
    'nombre', c.nombre,
    'rubro', c.rubro,
    'localidad', c.localidad,
    'provincia', c.provincia,
    'telefono', c.telefono,
    'contacto', c.contacto,
    'que_vende', c.que_vende,
    'propietario_id', c.propietario_id,
    'estado_publicacion', c.estado_publicacion,
    'fecha', c.created_at,
    'productos_total', (SELECT count(*)::integer FROM public.productos p WHERE p.comercio_id = c.id),
    'porcentaje_comision', c.porcentaje_comision,
    'comision_general', cfg.porcentaje_comision,
    'comision_efectiva', coalesce(c.porcentaje_comision, cfg.porcentaje_comision)
  ) ORDER BY c.created_at DESC), '[]'::jsonb)
    INTO v_result
    FROM public.comercios c
    CROSS JOIN public.configuracion_plataforma cfg
   WHERE cfg.id = 1;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.administrar_comision_comercio(
  p_comercio_id uuid,
  p_porcentaje numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_nombre text;
  v_general numeric(5,2);
BEGIN
  IF NOT private.usuario_es_admin_encontralo_ya() THEN
    RAISE EXCEPTION 'Acceso reservado a administración' USING errcode = '42501';
  END IF;

  IF p_comercio_id IS NULL THEN
    RAISE EXCEPTION 'Comercio inválido' USING errcode = '22023';
  END IF;
  IF p_porcentaje IS NOT NULL AND (p_porcentaje < 0 OR p_porcentaje > 50) THEN
    RAISE EXCEPTION 'La comisión debe estar entre 0% y 50%.' USING errcode = '22023';
  END IF;

  UPDATE public.comercios
     SET porcentaje_comision = p_porcentaje
   WHERE id = p_comercio_id
   RETURNING nombre INTO v_nombre;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No encontramos ese comercio.' USING errcode = 'P0002';
  END IF;

  SELECT porcentaje_comision INTO v_general
    FROM public.configuracion_plataforma WHERE id = 1;

  RETURN jsonb_build_object(
    'ok', true,
    'nombre', v_nombre,
    'porcentaje_personalizado', p_porcentaje,
    'porcentaje_efectivo', coalesce(p_porcentaje, v_general)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.administrar_comision_comercio(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.administrar_comision_comercio(uuid, numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.listar_comercios_administracion() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.listar_comercios_administracion() TO authenticated;

COMMIT;
