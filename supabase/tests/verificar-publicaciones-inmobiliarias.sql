-- Pruebas aisladas de publicaciones inmobiliarias.
-- Se ejecuta solo contra el PostgreSQL descartable de GitHub Actions.
BEGIN;

INSERT INTO public.comercios (id, nombre, propietario_id, localidad, provincia, telefono)
VALUES
  ('10000000-0000-4000-8000-000000000001', 'Inmobiliaria de prueba 1', '00000000-0000-4000-8000-000000000001', 'Moreno', 'Buenos Aires', '1111111111'),
  ('10000000-0000-4000-8000-000000000002', 'Inmobiliaria de prueba 2', '00000000-0000-4000-8000-000000000002', 'Moreno', 'Buenos Aires', '2222222222');

DO $test$
DECLARE
  v_result jsonb;
  v_property_id uuid;
BEGIN
  -- Usuario 1 puede publicar producto y servicio usando los argumentos históricos.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

  -- La tabla también debe rechazar inmuebles incompletos aunque no usen la RPC.
  BEGIN
    INSERT INTO public.productos (comercio_id,nombre,categoria,precio,moneda,disponible,tipo)
    VALUES ('10000000-0000-4000-8000-000000000001','Inmueble incompleto','Inmuebles',100,'ARS',true,'inmueble');
    RAISE EXCEPTION 'La tabla aceptó un inmueble sin operación ni tipo de propiedad.';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  -- Un alquiler directo tampoco puede omitir su periodicidad.
  BEGIN
    INSERT INTO public.productos (comercio_id,nombre,categoria,precio,moneda,disponible,tipo,operacion_inmueble,tipo_propiedad)
    VALUES ('10000000-0000-4000-8000-000000000001','Alquiler sin período','Inmuebles',100,'ARS',true,'inmueble','alquiler','departamento');
    RAISE EXCEPTION 'La tabla aceptó un alquiler sin periodicidad.';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  v_result := public.crear_publicacion(
    '10000000-0000-4000-8000-000000000001',
    'Producto de prueba',
    'No debe cambiar el flujo existente',
    'Ferretería',
    1200,
    'ARS',
    true,
    'producto'
  );
  IF v_result->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'No se pudo crear producto con argumentos anteriores: %', v_result;
  END IF;

  v_result := public.crear_publicacion(
    '10000000-0000-4000-8000-000000000001',
    'Servicio de prueba',
    'Servicio existente',
    'Electricista',
    NULL,
    'ARS',
    true,
    'servicio'
  );
  IF v_result->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'No se pudo crear servicio con argumentos anteriores: %', v_result;
  END IF;

  -- No puede publicar en un comercio ajeno.
  v_result := public.crear_publicacion(
    '10000000-0000-4000-8000-000000000002',
    'Publicación ajena',
    NULL,
    'Inmuebles',
    100,
    'ARS',
    true,
    'inmueble',
    'venta',
    NULL,
    'departamento'
  );
  IF v_result->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Se permitió publicar en un comercio ajeno: %', v_result;
  END IF;

  -- Venta: no requiere periodicidad.
  v_result := public.crear_publicacion(
    '10000000-0000-4000-8000-000000000001',
    'Departamento en venta',
    'Dos ambientes con balcón',
    'Inmuebles',
    85000,
    'USD',
    true,
    'inmueble',
    'venta',
    NULL,
    'departamento',
    2::smallint,
    1::smallint,
    1::smallint,
    55,
    48,
    'Centro, Moreno'
  );
  IF v_result->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'No se pudo crear inmueble en venta: %', v_result;
  END IF;
  v_property_id := (v_result->>'id')::uuid;

  -- Alquiler: rechaza una publicación sin periodicidad.
  v_result := public.crear_publicacion(
    '10000000-0000-4000-8000-000000000001',
    'Departamento en alquiler sin período',
    NULL,
    'Inmuebles',
    350000,
    'ARS',
    true,
    'inmueble',
    'alquiler',
    NULL,
    'departamento'
  );
  IF v_result->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Se aceptó un alquiler sin periodicidad: %', v_result;
  END IF;

  -- Alquiler mensual válido.
  v_result := public.crear_publicacion(
    '10000000-0000-4000-8000-000000000001',
    'Departamento en alquiler',
    'Tres ambientes',
    'Inmuebles',
    350000,
    'ARS',
    true,
    'inmueble',
    'alquiler',
    'mensual',
    'departamento',
    3::smallint,
    2::smallint,
    1::smallint,
    70,
    65,
    'Las Catonas, Moreno'
  );
  IF v_result->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'No se pudo crear inmueble en alquiler: %', v_result;
  END IF;

  -- Usuario 2 no puede editar la propiedad del usuario 1.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);
  v_result := public.actualizar_publicacion(
    v_property_id,
    'Intento de edición ajena',
    NULL,
    'Inmuebles',
    1,
    'USD',
    true,
    'inmueble',
    'venta',
    NULL,
    'departamento'
  );
  IF v_result->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Se permitió editar una propiedad ajena: %', v_result;
  END IF;

  -- El titular sí puede editar su inmueble.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);
  v_result := public.actualizar_publicacion(
    v_property_id,
    'Departamento actualizado',
    'Ficha corregida',
    'Inmuebles',
    87000,
    'USD',
    true,
    'inmueble',
    'venta',
    NULL,
    'departamento',
    2::smallint,
    1::smallint,
    1::smallint,
    55,
    48,
    'Centro, Moreno'
  );
  IF v_result->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'El titular no pudo editar su inmueble: %', v_result;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.productos
    WHERE id = v_property_id
      AND tipo = 'inmueble'
      AND operacion_inmueble = 'venta'
      AND periodo_alquiler IS NULL
      AND precio = 87000
  ) THEN
    RAISE EXCEPTION 'Los datos inmobiliarios no quedaron guardados correctamente.';
  END IF;
END;
$test$;

ROLLBACK;
