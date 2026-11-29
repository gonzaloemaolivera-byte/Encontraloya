-- Comisión general del 2% y tarifas negociables por comercio.
-- Los pedidos y comisiones ya existentes no se modifican.
BEGIN;

ALTER TABLE public.comercios
  ADD COLUMN IF NOT EXISTS porcentaje_comision numeric(5,2);

-- Impide que un comercio se asigne o modifique su propia comisión.
-- La única vía autorizada es la función administrativa que valida el email admin.
CREATE OR REPLACE FUNCTION private.proteger_porcentaje_comision_comercio()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.porcentaje_comision IS NOT NULL
       AND NOT private.usuario_es_admin_encontralo_ya() THEN
      RAISE EXCEPTION 'Solo administración puede asignar una comisión personalizada'
        USING ERRCODE = '42501';
    END IF;
  ELSIF NEW.porcentaje_comision IS DISTINCT FROM OLD.porcentaje_comision THEN
    IF NOT private.usuario_es_admin_encontralo_ya() THEN
      RAISE EXCEPTION 'Solo administración puede modificar la comisión del comercio'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.proteger_porcentaje_comision_comercio() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_proteger_porcentaje_comision_comercio ON public.comercios;
CREATE TRIGGER trg_proteger_porcentaje_comision_comercio
BEFORE INSERT OR UPDATE OF porcentaje_comision ON public.comercios
FOR EACH ROW
EXECUTE FUNCTION private.proteger_porcentaje_comision_comercio();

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

-- La comisión personalizada se determina directamente al crear cada pedido.

-- Reemplaza el creador actual para devolver la tarifa efectiva del comercio.
CREATE OR REPLACE FUNCTION public.crear_pedido_marketplace(p_comercio_id uuid, p_items jsonb, p_comprador_nombre text, p_comprador_email text, p_comprador_telefono text, p_direccion_entrega text DEFAULT NULL::text, p_notas text DEFAULT NULL::text, p_huella text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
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
begin
  if p_comercio_id is null then raise exception 'Comercio inválido'; end if;
  if coalesce(length(trim(p_comprador_nombre)),0) < 2 or length(p_comprador_nombre)>120 then
    raise exception 'Ingresá tu nombre';
  end if;
  if coalesce(length(trim(p_comprador_telefono)),0) < 8 or length(p_comprador_telefono)>30 then
    raise exception 'Ingresá un teléfono válido';
  end if;
  if p_comprador_email is not null and length(p_comprador_email)>160 then
    raise exception 'Correo demasiado largo';
  end if;
  if p_direccion_entrega is not null and length(p_direccion_entrega)>300 then
    raise exception 'Dirección demasiado larga';
  end if;
  if p_notas is not null and length(p_notas)>1000 then
    raise exception 'Las notas son demasiado largas';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 or jsonb_array_length(p_items)>30 then
    raise exception 'El pedido debe incluir entre 1 y 30 productos';
  end if;

  if not exists (select 1 from comercios c where c.id=p_comercio_id) then
    raise exception 'El comercio no existe';
  end if;

  if p_huella is not null then
    delete from checkout_intentos where creado_at < now() - interval '1 day';
    select count(*) into v_intentos
      from checkout_intentos
      where huella=p_huella and creado_at > now() - interval '10 minutes';
    if v_intentos >= 5 then raise exception 'Demasiados intentos. Esperá unos minutos e intentá nuevamente'; end if;
    insert into checkout_intentos(huella) values (p_huella);
  end if;

  v_subtotal := 0;
  select count(*) into v_items_count from jsonb_array_elements(p_items);
  if v_items_count < 1 then raise exception 'El pedido está vacío'; end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    if coalesce(v_item.value->>'producto_id','') !~* '^[0-9a-f-]{36}$' then
      raise exception 'Producto inválido';
    end if;
    begin
      v_cantidad := (v_item.value->>'cantidad')::numeric;
    exception when others then
      raise exception 'Cantidad inválida';
    end;
    if v_cantidad <= 0 or v_cantidad > 999 then raise exception 'Cantidad fuera de rango'; end if;

    select * into v_producto
      from productos
      where id=(v_item.value->>'producto_id')::uuid
        and comercio_id=p_comercio_id
        and disponible is true
      for share;
    if not found then raise exception 'Uno de los productos ya no está disponible'; end if;
    if v_producto.precio is null or v_producto.precio <= 0 then
      raise exception 'Un producto requiere consultar precio y no puede comprarse desde el carrito';
    end if;
    if coalesce(v_producto.moneda,'ARS') <> 'ARS' then
      raise exception 'Por ahora los pedidos se procesan en pesos argentinos';
    end if;
    v_subtotal := v_subtotal + round(v_cantidad * v_producto.precio,2);
  end loop;

  select coalesce(c.porcentaje_comision, cfg.porcentaje_comision)
    into v_comision_pct
    from public.comercios c
    cross join public.configuracion_plataforma cfg
    where c.id = p_comercio_id
      and cfg.id = 1;
  if v_comision_pct is null or v_comision_pct < 0 or v_comision_pct > 50 then
    raise exception 'No se pudo validar la comisión del comercio';
  end if;

  insert into pedidos(
    comercio_id, comprador_id, estado, moneda, subtotal, costo_envio, total,
    comprador_nombre, comprador_email, comprador_telefono, direccion_entrega, notas
  ) values (
    p_comercio_id, null, 'pendiente', 'ARS', v_subtotal, 0, v_subtotal,
    trim(p_comprador_nombre), nullif(trim(coalesce(p_comprador_email,'')),''),
    trim(p_comprador_telefono), nullif(trim(coalesce(p_direccion_entrega,'')),''),
    nullif(trim(coalesce(p_notas,'')),'')
  )
  returning id, numero_pedido into v_pedido_id, v_numero;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_cantidad := (v_item.value->>'cantidad')::numeric;
    select * into v_producto
      from productos
      where id=(v_item.value->>'producto_id')::uuid
        and comercio_id=p_comercio_id
        and disponible is true
      for share;
    insert into pedido_productos(
      pedido_id, producto_id, nombre_producto, descripcion_producto,
      cantidad, precio_unitario, subtotal
    ) values (
      v_pedido_id, v_producto.id, v_producto.nombre, v_producto.descripcion,
      v_cantidad, v_producto.precio, round(v_cantidad * v_producto.precio,2)
    );
  end loop;

  v_comision := round(v_subtotal * v_comision_pct / 100,2);
  insert into comisiones(pedido_id, porcentaje, base_calculo, importe_comision, moneda, estado, importe_cobrado)
  values (v_pedido_id, v_comision_pct, v_subtotal, v_comision, 'ARS', 'pendiente', 0);

  -- Lee el registro de comisión para devolver el importe exacto guardado.
  select porcentaje, importe_comision
    into v_comision_pct, v_comision
    from public.comisiones
    where pedido_id = v_pedido_id;

  return jsonb_build_object(
    'ok', true,
    'pedido_id', v_pedido_id,
    'numero_pedido', v_numero,
    'subtotal', v_subtotal,
    'total', v_subtotal,
    'comision_porcentaje', v_comision_pct,
    'comision_estimativa', v_comision,
    'estado', 'pendiente'
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.crear_pedido_marketplace_con_pago(p_comercio_id uuid, p_items jsonb, p_comprador_nombre text, p_comprador_email text, p_comprador_telefono text, p_direccion_entrega text, p_notas text, p_huella text, p_medio_pago text)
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

  select porcentaje, importe_comision
    into v_porcentaje, v_importe_comision
    from public.comisiones
    where pedido_id = v_pedido_id;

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
 SET search_path TO ''
AS $function$
declare
  v_result jsonb;
begin
  if not private.usuario_es_admin_encontralo_ya() then
    raise exception 'Acceso reservado a administración' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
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
    'productos_total', (select count(*)::integer from public.productos p where p.comercio_id = c.id),
    'porcentaje_comision', c.porcentaje_comision,
    'comision_general', cfg.porcentaje_comision,
    'comision_efectiva', coalesce(c.porcentaje_comision, cfg.porcentaje_comision)
  ) order by c.created_at desc), '[]'::jsonb)
  into v_result
  from public.comercios c
  cross join public.configuracion_plataforma cfg
  where cfg.id = 1;

  return v_result;
end;
$function$;


CREATE OR REPLACE FUNCTION public.administrar_comision_comercio(
  p_comercio_id uuid,
  p_porcentaje numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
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
    RAISE EXCEPTION 'La comisión debe estar entre 0%% y 50%%.' USING errcode = '22023';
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
