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
-- Reemplaza el creador actual para devolver el porcentaje final realmente
-- aplicado por el trigger (incluida la tarifa personalizada del comercio).
CREATE OR REPLACE FUNCTION public.crear_pedido_marketplace(
  p_comercio_id uuid,
  p_items jsonb,
  p_comprador_nombre text,
  p_comprador_email text,
  p_comprador_telefono text,
  p_direccion_entrega text DEFAULT NULL::text,
  p_notas text DEFAULT NULL::text,
  p_huella text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_pedido_id uuid;
  v_numero bigint;
  v_subtotal numeric(14,2);
  v_comision_pct numeric(5,2);
  v_comision numeric(14,2);
  v_item record;
  v_cantidad numeric(12,2);
  v_producto productos%rowtype;
  v_items_count integer;
  v_intentos integer;
BEGIN
  IF p_comercio_id IS NULL THEN RAISE EXCEPTION 'Comercio inválido'; END IF;
  IF coalesce(length(trim(p_comprador_nombre)),0) < 2 OR length(p_comprador_nombre)>120 THEN
    RAISE EXCEPTION 'Ingresá tu nombre';
  END IF;
  IF coalesce(length(trim(p_comprador_telefono)),0) < 8 OR length(p_comprador_telefono)>30 THEN
    RAISE EXCEPTION 'Ingresá un teléfono válido';
  END IF;
  IF p_comprador_email IS NOT NULL AND length(p_comprador_email)>160 THEN
    RAISE EXCEPTION 'Correo demasiado largo';
  END IF;
  IF p_direccion_entrega IS NOT NULL AND length(p_direccion_entrega)>300 THEN
    RAISE EXCEPTION 'Dirección demasiado larga';
  END IF;
  IF p_notas IS NOT NULL AND length(p_notas)>1000 THEN
    RAISE EXCEPTION 'Las notas son demasiado largas';
  END IF;
  IF jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) < 1 OR jsonb_array_length(p_items)>30 THEN
    RAISE EXCEPTION 'El pedido debe incluir entre 1 y 30 productos';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.comercios c WHERE c.id=p_comercio_id) THEN
    RAISE EXCEPTION 'El comercio no existe';
  END IF;

  IF p_huella IS NOT NULL THEN
    DELETE FROM public.checkout_intentos WHERE creado_at < now() - interval '1 day';
    SELECT count(*) INTO v_intentos
      FROM public.checkout_intentos
      WHERE huella=p_huella AND creado_at > now() - interval '10 minutes';
    IF v_intentos >= 5 THEN RAISE EXCEPTION 'Demasiados intentos. Esperá unos minutos e intentá nuevamente'; END IF;
    INSERT INTO public.checkout_intentos(huella) VALUES (p_huella);
  END IF;

  v_subtotal := 0;
  SELECT count(*) INTO v_items_count FROM jsonb_array_elements(p_items);
  IF v_items_count < 1 THEN RAISE EXCEPTION 'El pedido está vacío'; END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    IF coalesce(v_item.value->>'producto_id','') !~* '^[0-9a-f-]{36}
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
 THEN
      RAISE EXCEPTION 'Producto inválido';
    END IF;
    BEGIN
      v_cantidad := (v_item.value->>'cantidad')::numeric;
    EXCEPTION WHEN others THEN
      RAISE EXCEPTION 'Cantidad inválida';
    END;
    IF v_cantidad <= 0 OR v_cantidad > 999 THEN RAISE EXCEPTION 'Cantidad fuera de rango'; END IF;

    SELECT * INTO v_producto
      FROM public.productos
      WHERE id=(v_item.value->>'producto_id')::uuid
        AND comercio_id=p_comercio_id
        AND disponible IS TRUE
      FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Uno de los productos ya no está disponible'; END IF;
    IF v_producto.precio IS NULL OR v_producto.precio <= 0 THEN
      RAISE EXCEPTION 'Un producto requiere consultar precio y no puede comprarse desde el carrito';
    END IF;
    IF coalesce(v_producto.moneda,'ARS') <> 'ARS' THEN
      RAISE EXCEPTION 'Por ahora los pedidos se procesan en pesos argentinos';
    END IF;
    v_subtotal := v_subtotal + round(v_cantidad * v_producto.precio,2);
  END LOOP;

  SELECT porcentaje_comision INTO v_comision_pct
    FROM public.configuracion_plataforma WHERE id=1;
  IF v_comision_pct IS NULL OR v_comision_pct < 0 OR v_comision_pct > 100 THEN
    RAISE EXCEPTION 'No se pudo validar la comisión de la plataforma';
  END IF;

  INSERT INTO public.pedidos(
    comercio_id, comprador_id, estado, moneda, subtotal, costo_envio, total,
    comprador_nombre, comprador_email, comprador_telefono, direccion_entrega, notas
  ) VALUES (
    p_comercio_id, NULL, 'pendiente', 'ARS', v_subtotal, 0, v_subtotal,
    trim(p_comprador_nombre), nullif(trim(coalesce(p_comprador_email,'')),''),
    trim(p_comprador_telefono), nullif(trim(coalesce(p_direccion_entrega,'')),''),
    nullif(trim(coalesce(p_notas,'')),'')
  )
  RETURNING id, numero_pedido INTO v_pedido_id, v_numero;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items)
  LOOP
    v_cantidad := (v_item.value->>'cantidad')::numeric;
    SELECT * INTO v_producto
      FROM public.productos
      WHERE id=(v_item.value->>'producto_id')::uuid
        AND comercio_id=p_comercio_id
        AND disponible IS TRUE
      FOR SHARE;
    INSERT INTO public.pedido_productos(
      pedido_id, producto_id, nombre_producto, descripcion_producto,
      cantidad, precio_unitario, subtotal
    ) VALUES (
      v_pedido_id, v_producto.id, v_producto.nombre, v_producto.descripcion,
      v_cantidad, v_producto.precio, round(v_cantidad * v_producto.precio,2)
    );
  END LOOP;

  v_comision := round(v_subtotal * v_comision_pct / 100,2);
  INSERT INTO public.comisiones(pedido_id, porcentaje, base_calculo, importe_comision, moneda, estado, importe_cobrado)
  VALUES (v_pedido_id, v_comision_pct, v_subtotal, v_comision, 'ARS', 'pendiente', 0);

  -- Lee de la fila ya ajustada por el trigger para no informar 2% si el comercio
  -- tiene, por ejemplo, un acuerdo personalizado del 1%.
  SELECT porcentaje, importe_comision
    INTO v_comision_pct, v_comision
    FROM public.comisiones
    WHERE pedido_id = v_pedido_id;

  RETURN jsonb_build_object(
    'ok', true,
    'pedido_id', v_pedido_id,
    'numero_pedido', v_numero,
    'subtotal', v_subtotal,
    'total', v_subtotal,
    'comision_porcentaje', v_comision_pct,
    'comision_estimativa', v_comision,
    'estado', 'pendiente'
  );
END;
$function$;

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
