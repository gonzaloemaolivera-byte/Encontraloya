-- Emisión de códigos de reclamo desde el panel de administración.
-- El token se devuelve una sola vez al administrador autenticado; la tabla
-- privada conserva únicamente SHA-256. No modifica comercios ni códigos existentes.

BEGIN;

CREATE OR REPLACE FUNCTION public.emitir_codigo_reclamo_administracion(
  p_comercio_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_nombre text;
  v_token text;
BEGIN
  -- La identidad se valida en el servidor contra auth.users confirmado.
  IF NOT private.usuario_es_admin_encontralo_ya() THEN
    RAISE EXCEPTION 'Acceso reservado a administración'
      USING errcode = '42501';
  END IF;

  IF p_comercio_id IS NULL THEN
    RAISE EXCEPTION 'Seleccioná un comercio válido.'
      USING errcode = '22023';
  END IF;

  -- Bloquea el registro durante la emisión y evita emitir para un comercio
  -- que ya tenga titular. La función privada vuelve a comprobar esta condición.
  SELECT c.nombre
    INTO v_nombre
  FROM public.comercios AS c
  WHERE c.id = p_comercio_id
    AND c.propietario_id IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'El comercio no existe o ya tiene titular.'
      USING errcode = 'P0002';
  END IF;

  v_token := private.emitir_codigo_reclamo(p_comercio_id);

  -- El token aparece únicamente en la respuesta al administrador autorizado.
  -- No debe escribirse en logs, analítica ni almacenamiento del navegador.
  RETURN pg_catalog.jsonb_build_object(
    'ok', true,
    'comercio', v_nombre,
    'codigo', v_token,
    'mensaje', 'Código generado. Copialo y entregalo directamente al titular; no se volverá a mostrar.'
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.emitir_codigo_reclamo_administracion(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.emitir_codigo_reclamo_administracion(uuid)
  TO authenticated;

COMMIT;
