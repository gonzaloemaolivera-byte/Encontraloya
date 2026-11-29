\set ON_ERROR_STOP on

-- La migración debe preservar los registros existentes y cerrar accesos antiguos.
DO $$
BEGIN
  IF (SELECT count(*) FROM public.comercios) <> 7 THEN
    RAISE EXCEPTION 'Se alteró la cantidad inicial de comercios';
  END IF;
  IF (SELECT count(*) FROM public.productos) <> 4 THEN
    RAISE EXCEPTION 'Se alteró la cantidad inicial de productos';
  END IF;
  IF EXISTS (SELECT 1 FROM public.comercios WHERE codigo_vendedor IS NOT NULL) THEN
    RAISE EXCEPTION 'Quedó un código antiguo en la columna pública';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid = 'public.comercios'::regclass
      AND NOT tgisinternal
      AND tgname IN ('asignar_codigo_vendedor', 'generar_codigo_vinculacion')
  ) THEN
    RAISE EXCEPTION 'Sigue activo un disparador de códigos heredado';
  END IF;
  IF has_function_privilege('anon', 'public.vincular_comercio(text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.vincular_comercio(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'La RPC heredada sigue ejecutable';
  END IF;
  IF has_function_privilege('anon', 'public.generar_codigo_vendedor()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.generar_codigo_vendedor()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.generar_codigo_vinculacion()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.generar_codigo_vinculacion()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Una función de disparador heredada sigue ejecutable';
  END IF;
  IF has_table_privilege('anon', 'private.comercio_codigos_reclamo', 'SELECT')
     OR has_table_privilege('authenticated', 'private.comercio_codigos_reclamo', 'SELECT')
     OR has_table_privilege('anon', 'private.comercio_reclamo_intentos', 'SELECT')
     OR has_table_privilege('authenticated', 'private.comercio_reclamo_intentos', 'SELECT') THEN
    RAISE EXCEPTION 'Un rol de cliente puede leer tablas privadas';
  END IF;
  IF has_table_privilege('anon', 'public.encontralo_revision_telefonos_v1', 'SELECT')
     OR has_table_privilege('authenticated', 'public.encontralo_revision_telefonos_v1', 'SELECT') THEN
    RAISE EXCEPTION 'La vista interna de teléfonos sigue accesible por API';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'encontralo_revision_telefonos_v1'
      AND c.reloptions @> ARRAY['security_invoker=true']
  ) THEN
    RAISE EXCEPTION 'La vista interna no quedó como security_invoker';
  END IF;
  IF has_function_privilege('anon', 'public.reclamar_comercio(uuid,text)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.reclamar_comercio(uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Los permisos de reclamar_comercio no son correctos';
  END IF;
  IF has_function_privilege('anon', 'private.emitir_codigo_reclamo(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'private.emitir_codigo_reclamo(uuid)', 'EXECUTE')
     OR has_function_privilege('service_role', 'private.emitir_codigo_reclamo(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'La función administrativa de emisión quedó expuesta';
  END IF;
END;
$$;


-- La nueva puerta de emisión solo admite una sesión administrativa confirmada.
DO $$
BEGIN
  IF NOT has_function_privilege('authenticated', 'public.emitir_codigo_reclamo_administracion(uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.emitir_codigo_reclamo_administracion(uuid)', 'EXECUTE')
     OR has_function_privilege('service_role', 'public.emitir_codigo_reclamo_administracion(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Los permisos de emisión administrativa no son correctos';
  END IF;
END;
$$;

-- Una cuenta común no puede emitir aunque tenga sesión autenticada.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
BEGIN
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  BEGIN
    PERFORM public.emitir_codigo_reclamo_administracion(v_comercio);
    RAISE EXCEPTION 'Una cuenta no administradora pudo emitir un código';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$$;
RESET ROLE;

-- La cuenta administradora confirmada puede emitir; la prueba conserva la
-- respuesta en una tabla temporal y comprueba el hash fuera del rol cliente.
CREATE TEMP TABLE admin_issue_test (comercio_id uuid, token text);
GRANT INSERT ON admin_issue_test TO authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000004', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
  v_resultado jsonb;
  v_token text;
BEGIN
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  v_resultado := public.emitir_codigo_reclamo_administracion(v_comercio);
  v_token := v_resultado->>'codigo';
  IF v_resultado->>'ok' <> 'true' OR v_token !~ '^[0-9a-f]{64}, devuelve el token
-- una sola vez y almacena solo su SHA-256. La reemisión invalida el anterior.
CREATE TEMP TABLE token_emitido AS
SELECT private.emitir_codigo_reclamo(
  (SELECT id FROM public.comercios WHERE nombre = 'Comercio 7')
) AS token;

DO $$
DECLARE
  v_token text;
  v_comercio uuid;
  v_hash bytea;
BEGIN
  SELECT token INTO v_token FROM pg_temp.token_emitido;
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  SELECT codigo_hash INTO v_hash
    FROM private.comercio_codigos_reclamo
    WHERE comercio_id = v_comercio;

  IF v_token !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'El token emitido no tiene 256 bits en formato hexadecimal';
  END IF;
  IF v_hash IS DISTINCT FROM pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')) THEN
    RAISE EXCEPTION 'El hash almacenado no corresponde al token emitido';
  END IF;
END;
$$;

CREATE TEMP TABLE token_reemitido AS
SELECT private.emitir_codigo_reclamo(
  (SELECT id FROM public.comercios WHERE nombre = 'Comercio 7')
) AS token;

DO $$
DECLARE
  v_token text;
  v_comercio uuid;
  v_hash bytea;
BEGIN
  SELECT token INTO v_token FROM pg_temp.token_reemitido;
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  SELECT codigo_hash INTO v_hash
    FROM private.comercio_codigos_reclamo
    WHERE comercio_id = v_comercio;

  IF v_hash IS DISTINCT FROM pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')) THEN
    RAISE EXCEPTION 'La reemisión no reemplazó el hash anterior';
  END IF;
END;
$$;

DELETE FROM private.comercio_codigos_reclamo
WHERE comercio_id = (SELECT id FROM public.comercios WHERE nombre = 'Comercio 7');
DROP TABLE pg_temp.token_emitido;
DROP TABLE pg_temp.token_reemitido;

-- Dos comercios reciben hashes de tokens ficticios para probar el reclamo.
INSERT INTO private.comercio_codigos_reclamo (comercio_id, codigo_hash)
SELECT id, pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.repeat('a', 64), 'UTF8'))
FROM public.comercios WHERE nombre = 'Comercio 1';

INSERT INTO private.comercio_codigos_reclamo (comercio_id, codigo_hash)
SELECT id, pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.repeat('b', 64), 'UTF8'))
FROM public.comercios WHERE nombre = 'Comercio 2';

-- Una cuenta sin correo confirmado no puede enumerar comercios reclamables.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000003', false);
SET ROLE authenticated;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.comercios_sin_reclamar()) <> 0 THEN
    RAISE EXCEPTION 'Una cuenta sin confirmar pudo listar comercios';
  END IF;
END;
$$;
RESET ROLE;

-- La cuenta confirmada puede reclamar, crear y editar sus propios productos.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
  v_resultado jsonb;
  v_producto uuid;
  v_i integer;
BEGIN
  IF (SELECT count(*) FROM public.comercios_sin_reclamar()) <> 2 THEN
    RAISE EXCEPTION 'La lista de comercios pendientes no coincide';
  END IF;

  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 1';

  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('a', 64));
  IF v_resultado->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'No se pudo reclamar con un código válido: %', v_resultado;
  END IF;

  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('a', 64));
  IF v_resultado->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'El código pudo reutilizarse';
  END IF;

  IF (SELECT count(*) FROM public.datos_del_comercio()) <> 1 THEN
    RAISE EXCEPTION 'La cuenta no ve su comercio vinculado';
  END IF;

  v_resultado := public.crear_producto(
    v_comercio, 'Producto del titular', 'Descripción', 'Ferretería', 123.45, 'ARS', true
  );
  IF v_resultado->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'El titular no pudo crear su producto: %', v_resultado;
  END IF;
  v_producto := (v_resultado->>'id')::uuid;

  v_resultado := public.actualizar_producto(
    v_producto, 'Producto editado', 'Descripción editada', 'Ferretería', 150, 'ARS', true
  );
  IF v_resultado->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'El titular no pudo editar su producto: %', v_resultado;
  END IF;

  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 2';
  FOR v_i IN 1..5 LOOP
    v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('c', 64));
  END LOOP;
  IF v_resultado->>'mensaje' NOT LIKE 'Se alcanzó el límite de intentos%' THEN
    RAISE EXCEPTION 'No se activó el bloqueo al quinto intento: %', v_resultado;
  END IF;
  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('b', 64));
  IF v_resultado->>'mensaje' NOT LIKE 'Se alcanzó el límite de intentos%' THEN
    RAISE EXCEPTION 'El bloqueo no impidió un intento posterior';
  END IF;
END;
$$;
RESET ROLE;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM private.comercio_codigos_reclamo k
    JOIN public.comercios c ON c.id = k.comercio_id
    WHERE c.nombre = 'Comercio 1'
  ) THEN
    RAISE EXCEPTION 'El hash no se consumió después del reclamo';
  END IF;
END;
$$;

-- Otra cuenta no puede reclamar un comercio asignado ni editar productos ajenos.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
  v_producto uuid;
  v_resultado jsonb;
BEGIN
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 1';
  SELECT id INTO v_producto FROM public.productos WHERE nombre = 'Producto editado';

  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('a', 64));
  IF v_resultado->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Una segunda cuenta reclamó un comercio asignado';
  END IF;

  v_resultado := public.actualizar_producto(
    v_producto, 'Intento ajeno', '', 'Otros', 1, 'ARS', true
  );
  IF v_resultado->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Una segunda cuenta pudo editar un producto ajeno';
  END IF;
END;
$$;
RESET ROLE;

-- El catálogo público sigue leyendo los productos existentes.
SET ROLE anon;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.productos) <> 5 THEN
    RAISE EXCEPTION 'La lectura pública del catálogo dejó de funcionar';
  END IF;
END;
$$;

-- El alta pública sigue funcionando y no genera códigos heredados.
DO $$
DECLARE
  v_codigo text;
BEGIN
  INSERT INTO public.comercios (nombre, rubro, localidad, provincia, telefono)
  VALUES ('Nuevo registro de prueba', 'Otros', 'Moreno', 'Buenos Aires', '1122223333')
  RETURNING codigo_vendedor INTO v_codigo;

  IF v_codigo IS NOT NULL THEN
    RAISE EXCEPTION 'El alta pública volvió a generar codigo_vendedor';
  END IF;
END;
$$;
RESET ROLE;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.comercios) <> 8 THEN
    RAISE EXCEPTION 'Cantidad final de comercios inesperada';
  END IF;
  IF (SELECT count(*) FROM public.productos) <> 5 THEN
    RAISE EXCEPTION 'Cantidad final de productos inesperada';
  END IF;
  RAISE NOTICE 'OK: migración, emisión de tokens, permisos, reclamo, bloqueo, catálogo y alta pública';
END;
$$;
 THEN
    RAISE EXCEPTION 'La emisión administrativa no devolvió un token válido';
  END IF;
  INSERT INTO pg_temp.admin_issue_test VALUES (v_comercio, v_token);
END;
$$;
RESET ROLE;

DO $$
DECLARE
  v_comercio uuid;
  v_token text;
  v_hash bytea;
BEGIN
  SELECT comercio_id, token INTO v_comercio, v_token FROM pg_temp.admin_issue_test;
  SELECT codigo_hash INTO v_hash
    FROM private.comercio_codigos_reclamo
    WHERE comercio_id = v_comercio;
  IF v_hash IS DISTINCT FROM pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')) THEN
    RAISE EXCEPTION 'La puerta administrativa no guardó únicamente el hash correcto';
  END IF;
  DELETE FROM private.comercio_codigos_reclamo WHERE comercio_id = v_comercio;
END;
$$;
DROP TABLE pg_temp.admin_issue_test;

-- La nueva puerta de emisión solo admite una sesión administrativa confirmada.
DO $$
BEGIN
  IF NOT has_function_privilege('authenticated', 'public.emitir_codigo_reclamo_administracion(uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.emitir_codigo_reclamo_administracion(uuid)', 'EXECUTE')
     OR has_function_privilege('service_role', 'public.emitir_codigo_reclamo_administracion(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Los permisos de emisión administrativa no son correctos';
  END IF;
END;
$$;

-- Una cuenta común no puede emitir aunque tenga sesión autenticada.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
BEGIN
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  BEGIN
    PERFORM public.emitir_codigo_reclamo_administracion(v_comercio);
    RAISE EXCEPTION 'Una cuenta no administradora pudo emitir un código';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$$;
RESET ROLE;

-- La cuenta administradora confirmada puede emitir; el token se guarda
-- temporalmente para comprobar el hash fuera del rol cliente.
CREATE TEMP TABLE admin_issue_test (comercio_id uuid, token text);
GRANT INSERT ON admin_issue_test TO authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000004', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
  v_resultado jsonb;
  v_token text;
BEGIN
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  v_resultado := public.emitir_codigo_reclamo_administracion(v_comercio);
  v_token := v_resultado->>'codigo';
  IF v_resultado->>'ok' <> 'true' OR v_token !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'La emisión administrativa no devolvió un token válido';
  END IF;
  INSERT INTO pg_temp.admin_issue_test VALUES (v_comercio, v_token);
END;
$$;
RESET ROLE;

DO $$
DECLARE
  v_comercio uuid;
  v_token text;
  v_hash bytea;
BEGIN
  SELECT comercio_id, token INTO v_comercio, v_token FROM pg_temp.admin_issue_test;
  SELECT codigo_hash INTO v_hash
    FROM private.comercio_codigos_reclamo
    WHERE comercio_id = v_comercio;
  IF v_hash IS DISTINCT FROM pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')) THEN
    RAISE EXCEPTION 'La puerta administrativa no guardó únicamente el hash correcto';
  END IF;
  DELETE FROM private.comercio_codigos_reclamo WHERE comercio_id = v_comercio;
END;
$$;
DROP TABLE pg_temp.admin_issue_test;

-- La emisión administrativa genera 32 bytes aleatorios, devuelve el token
-- una sola vez y almacena solo su SHA-256. La reemisión invalida el anterior.
CREATE TEMP TABLE token_emitido AS
SELECT private.emitir_codigo_reclamo(
  (SELECT id FROM public.comercios WHERE nombre = 'Comercio 7')
) AS token;

DO $$
DECLARE
  v_token text;
  v_comercio uuid;
  v_hash bytea;
BEGIN
  SELECT token INTO v_token FROM pg_temp.token_emitido;
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  SELECT codigo_hash INTO v_hash
    FROM private.comercio_codigos_reclamo
    WHERE comercio_id = v_comercio;

  IF v_token !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'El token emitido no tiene 256 bits en formato hexadecimal';
  END IF;
  IF v_hash IS DISTINCT FROM pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')) THEN
    RAISE EXCEPTION 'El hash almacenado no corresponde al token emitido';
  END IF;
END;
$$;

CREATE TEMP TABLE token_reemitido AS
SELECT private.emitir_codigo_reclamo(
  (SELECT id FROM public.comercios WHERE nombre = 'Comercio 7')
) AS token;

DO $$
DECLARE
  v_token text;
  v_comercio uuid;
  v_hash bytea;
BEGIN
  SELECT token INTO v_token FROM pg_temp.token_reemitido;
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 7';
  SELECT codigo_hash INTO v_hash
    FROM private.comercio_codigos_reclamo
    WHERE comercio_id = v_comercio;

  IF v_hash IS DISTINCT FROM pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')) THEN
    RAISE EXCEPTION 'La reemisión no reemplazó el hash anterior';
  END IF;
END;
$$;

DELETE FROM private.comercio_codigos_reclamo
WHERE comercio_id = (SELECT id FROM public.comercios WHERE nombre = 'Comercio 7');
DROP TABLE pg_temp.token_emitido;
DROP TABLE pg_temp.token_reemitido;

-- Dos comercios reciben hashes de tokens ficticios para probar el reclamo.
INSERT INTO private.comercio_codigos_reclamo (comercio_id, codigo_hash)
SELECT id, pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.repeat('a', 64), 'UTF8'))
FROM public.comercios WHERE nombre = 'Comercio 1';

INSERT INTO private.comercio_codigos_reclamo (comercio_id, codigo_hash)
SELECT id, pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.repeat('b', 64), 'UTF8'))
FROM public.comercios WHERE nombre = 'Comercio 2';

-- Una cuenta sin correo confirmado no puede enumerar comercios reclamables.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000003', false);
SET ROLE authenticated;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.comercios_sin_reclamar()) <> 0 THEN
    RAISE EXCEPTION 'Una cuenta sin confirmar pudo listar comercios';
  END IF;
END;
$$;
RESET ROLE;

-- La cuenta confirmada puede reclamar, crear y editar sus propios productos.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
  v_resultado jsonb;
  v_producto uuid;
  v_i integer;
BEGIN
  IF (SELECT count(*) FROM public.comercios_sin_reclamar()) <> 2 THEN
    RAISE EXCEPTION 'La lista de comercios pendientes no coincide';
  END IF;

  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 1';

  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('a', 64));
  IF v_resultado->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'No se pudo reclamar con un código válido: %', v_resultado;
  END IF;

  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('a', 64));
  IF v_resultado->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'El código pudo reutilizarse';
  END IF;

  IF (SELECT count(*) FROM public.datos_del_comercio()) <> 1 THEN
    RAISE EXCEPTION 'La cuenta no ve su comercio vinculado';
  END IF;

  v_resultado := public.crear_producto(
    v_comercio, 'Producto del titular', 'Descripción', 'Ferretería', 123.45, 'ARS', true
  );
  IF v_resultado->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'El titular no pudo crear su producto: %', v_resultado;
  END IF;
  v_producto := (v_resultado->>'id')::uuid;

  v_resultado := public.actualizar_producto(
    v_producto, 'Producto editado', 'Descripción editada', 'Ferretería', 150, 'ARS', true
  );
  IF v_resultado->>'ok' <> 'true' THEN
    RAISE EXCEPTION 'El titular no pudo editar su producto: %', v_resultado;
  END IF;

  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 2';
  FOR v_i IN 1..5 LOOP
    v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('c', 64));
  END LOOP;
  IF v_resultado->>'mensaje' NOT LIKE 'Se alcanzó el límite de intentos%' THEN
    RAISE EXCEPTION 'No se activó el bloqueo al quinto intento: %', v_resultado;
  END IF;
  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('b', 64));
  IF v_resultado->>'mensaje' NOT LIKE 'Se alcanzó el límite de intentos%' THEN
    RAISE EXCEPTION 'El bloqueo no impidió un intento posterior';
  END IF;
END;
$$;
RESET ROLE;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM private.comercio_codigos_reclamo k
    JOIN public.comercios c ON c.id = k.comercio_id
    WHERE c.nombre = 'Comercio 1'
  ) THEN
    RAISE EXCEPTION 'El hash no se consumió después del reclamo';
  END IF;
END;
$$;

-- Otra cuenta no puede reclamar un comercio asignado ni editar productos ajenos.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_comercio uuid;
  v_producto uuid;
  v_resultado jsonb;
BEGIN
  SELECT id INTO v_comercio FROM public.comercios WHERE nombre = 'Comercio 1';
  SELECT id INTO v_producto FROM public.productos WHERE nombre = 'Producto editado';

  v_resultado := public.reclamar_comercio(v_comercio, pg_catalog.repeat('a', 64));
  IF v_resultado->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Una segunda cuenta reclamó un comercio asignado';
  END IF;

  v_resultado := public.actualizar_producto(
    v_producto, 'Intento ajeno', '', 'Otros', 1, 'ARS', true
  );
  IF v_resultado->>'ok' <> 'false' THEN
    RAISE EXCEPTION 'Una segunda cuenta pudo editar un producto ajeno';
  END IF;
END;
$$;
RESET ROLE;

-- El catálogo público sigue leyendo los productos existentes.
SET ROLE anon;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.productos) <> 5 THEN
    RAISE EXCEPTION 'La lectura pública del catálogo dejó de funcionar';
  END IF;
END;
$$;

-- El alta pública sigue funcionando y no genera códigos heredados.
DO $$
DECLARE
  v_codigo text;
BEGIN
  INSERT INTO public.comercios (nombre, rubro, localidad, provincia, telefono)
  VALUES ('Nuevo registro de prueba', 'Otros', 'Moreno', 'Buenos Aires', '1122223333')
  RETURNING codigo_vendedor INTO v_codigo;

  IF v_codigo IS NOT NULL THEN
    RAISE EXCEPTION 'El alta pública volvió a generar codigo_vendedor';
  END IF;
END;
$$;
RESET ROLE;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.comercios) <> 8 THEN
    RAISE EXCEPTION 'Cantidad final de comercios inesperada';
  END IF;
  IF (SELECT count(*) FROM public.productos) <> 5 THEN
    RAISE EXCEPTION 'Cantidad final de productos inesperada';
  END IF;
  RAISE NOTICE 'OK: migración, emisión de tokens, permisos, reclamo, bloqueo, catálogo y alta pública';
END;
$$;
