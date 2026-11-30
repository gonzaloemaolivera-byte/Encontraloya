-- Refuerza el acceso al resumen financiero administrativo y la aceptación de precios de servicios.
-- No modifica registros existentes, pedidos, pagos, comisiones ni credenciales.

CREATE OR REPLACE FUNCTION public.obtener_resumen_ganancias_admin()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_email text;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Acceso no autorizado' USING ERRCODE = '42501';
  END IF;

  SELECT lower(u.email)
    INTO v_email
    FROM auth.users AS u
   WHERE u.id = auth.uid()
     AND u.email_confirmed_at IS NOT NULL;

  IF v_email IS DISTINCT FROM 'administracionencontraloya@gmail.com' THEN
    RAISE EXCEPTION 'No autorizado' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'porcentaje_actual', coalesce(
      (SELECT porcentaje_comision FROM public.configuracion_plataforma WHERE id = 1),
      5
    ),
    'total_ventas_registradas', coalesce(sum(c.base_calculo), 0),
    'comision_generada', coalesce(sum(c.importe_comision), 0),
    'comision_acreditada', coalesce(sum(c.importe_cobrado), 0),
    'comision_pendiente', coalesce(sum(
      CASE WHEN c.estado IN ('pendiente', 'devengada')
        THEN greatest(c.importe_comision - c.importe_cobrado, 0)
        ELSE 0 END
    ), 0),
    'operaciones', coalesce((
      SELECT jsonb_agg(x.item ORDER BY x.creado_at DESC)
      FROM (
        SELECT jsonb_build_object(
          'pedido_id', c2.pedido_id,
          'fecha', c2.creado_at,
          'porcentaje', c2.porcentaje,
          'base', c2.base_calculo,
          'comision', c2.importe_comision,
          'estado_comision', c2.estado,
          'importe_acreditado', c2.importe_cobrado,
          'estado_pago', p.estado,
          'fecha_pago', p.fecha_confirmacion
        ) AS item, c2.creado_at
        FROM public.comisiones AS c2
        LEFT JOIN public.pagos AS p
          ON p.pedido_id = c2.pedido_id
         AND p.proveedor = 'mercado_pago'
        ORDER BY c2.creado_at DESC
        LIMIT 100
      ) AS x
    ), '[]'::jsonb)
  )
  INTO v_result
  FROM public.comisiones AS c;

  RETURN coalesce(v_result, '{}'::jsonb);
END;
$function$;

-- El resumen financiero solo puede invocarse con una sesión autenticada.
REVOKE ALL ON FUNCTION public.obtener_resumen_ganancias_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.obtener_resumen_ganancias_admin() TO authenticated;


CREATE OR REPLACE FUNCTION public.aceptar_precio_servicio(p_token uuid, p_precio numeric)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_s public.solicitudes_servicio%ROWTYPE;
BEGIN
  -- Mismos límites que las funciones que crean y proponen precios de servicios.
  IF p_precio IS NULL OR p_precio < 0 OR p_precio > 100000000000 THEN
    RAISE EXCEPTION 'Precio inválido' USING ERRCODE = '22023';
  END IF;

  SELECT *
    INTO v_s
    FROM public.solicitudes_servicio
   WHERE token_cliente_chat = p_token
      OR token_confirmacion_cliente = p_token
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Código de acceso inválido' USING ERRCODE = '42501';
  END IF;

  -- Solo se acepta un precio mientras la solicitud está en negociación.
  -- Esto impide reabrir o alterar solicitudes ya canceladas/finalizadas.
  IF v_s.estado IS DISTINCT FROM 'negociando' THEN
    RAISE EXCEPTION 'La solicitud no está en condiciones de aceptar un precio' USING ERRCODE = '22023';
  END IF;

  IF v_s.precio_propuesto_prestador IS NOT NULL
     AND v_s.precio_propuesto_prestador <> p_precio THEN
    RAISE EXCEPTION 'El precio no coincide con la propuesta del prestador';
  END IF;

  IF v_s.precio_propuesto_prestador IS NULL
     AND v_s.precio_propuesto_cliente IS NOT NULL
     AND v_s.precio_propuesto_cliente <> p_precio THEN
    RAISE EXCEPTION 'El precio no coincide con tu propuesta inicial';
  END IF;

  IF v_s.precio_propuesto_prestador IS NULL
     AND v_s.precio_propuesto_cliente IS NULL THEN
    RAISE EXCEPTION 'Todavía no hay un precio propuesto para aceptar';
  END IF;

  UPDATE public.solicitudes_servicio
     SET importe_acordado = p_precio,
         precio_aceptado = true,
         estado = 'aceptado',
         actualizado_at = now()
   WHERE id = v_s.id;

  INSERT INTO public.mensajes_servicio(solicitud_id, emisor, contenido)
  VALUES (
    v_s.id,
    'cliente',
    'Acepto el precio acordado de $' || to_char(p_precio, 'FM999G999G999G990D00') || ' ARS.'
  );

  INSERT INTO public.eventos_servicio(solicitud_id, actor, evento, detalle)
  VALUES (v_s.id, 'cliente', 'precio_aceptado', jsonb_build_object('precio', p_precio));

  RETURN jsonb_build_object('ok', true, 'estado', 'aceptado');
END;
$function$;
