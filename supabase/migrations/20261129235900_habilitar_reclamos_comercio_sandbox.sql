-- Habilita el flujo de reclamo en el entorno de pruebas y mantiene
-- las mismas reglas de seguridad en cualquier entorno donde se aplique.
-- No emite, reemplaza ni consume códigos; tampoco cambia titulares.

BEGIN;

CREATE SCHEMA IF NOT EXISTS private;

ALTER TABLE public.comercios
  ADD COLUMN IF NOT EXISTS rubro text;

CREATE TABLE IF NOT EXISTS private.comercio_codigos_reclamo (
  comercio_id uuid PRIMARY KEY
    REFERENCES public.comercios(id) ON DELETE CASCADE,
  codigo_hash bytea NOT NULL
    CHECK (pg_catalog.octet_length(codigo_hash) = 32),
  creado_en timestamptz NOT NULL DEFAULT pg_catalog.now()
);

CREATE TABLE IF NOT EXISTS private.comercio_reclamo_intentos (
  comercio_id uuid NOT NULL
    REFERENCES public.comercios(id) ON DELETE CASCADE,
  usuario_id uuid NOT NULL,
  intentos smallint NOT NULL DEFAULT 0
    CHECK (intentos BETWEEN 0 AND 5),
  ventana_inicio timestamptz NOT NULL DEFAULT pg_catalog.now(),
  bloqueado_hasta timestamptz,
  PRIMARY KEY (comercio_id, usuario_id)
);

ALTER TABLE private.comercio_codigos_reclamo ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.comercio_reclamo_intentos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.comercio_codigos_reclamo
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE private.comercio_reclamo_intentos
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.comercios_sin_reclamar()
RETURNS TABLE (id uuid, nombre text, localidad text, provincia text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT c.id, c.nombre::text, c.localidad::text, c.provincia::text
  FROM public.comercios AS c
  INNER JOIN private.comercio_codigos_reclamo AS k
    ON k.comercio_id = c.id
  WHERE c.propietario_id IS NULL
    AND EXISTS (
      SELECT 1
      FROM auth.users AS u
      WHERE u.id = auth.uid()
        AND u.email_confirmed_at IS NOT NULL
    )
  ORDER BY c.nombre;
$function$;

CREATE OR REPLACE FUNCTION public.reclamar_comercio(
  p_comercio_id uuid,
  p_codigo text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_email_confirmado timestamptz;
  v_hash bytea;
  v_intentos smallint;
  v_bloqueado_hasta timestamptz;
  v_reclamado boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false,
      'mensaje', 'Iniciá sesión con tu correo y contraseña para reclamar el comercio.'
    );
  END IF;

  SELECT u.email_confirmed_at
    INTO v_email_confirmado
  FROM auth.users AS u
  WHERE u.id = v_uid;

  IF v_email_confirmado IS NULL THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false,
      'mensaje', 'Primero confirmá tu correo electrónico para reclamar un comercio.'
    );
  END IF;

  IF p_comercio_id IS NULL
     OR p_codigo IS NULL
     OR p_codigo !~ '^[0-9A-Fa-f]{64}$' THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false,
      'mensaje', 'El código privado no es válido. Revisá los 64 caracteres e intentá nuevamente.'
    );
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.comercios AS c
    WHERE c.id = p_comercio_id
      AND c.propietario_id IS NULL
  ) THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false,
      'mensaje', 'No pudimos vincular el comercio: el código no coincide o el comercio ya tiene titular. Escribinos para revisarlo.'
    );
  END IF;

  SELECT a.intentos, a.bloqueado_hasta
    INTO v_intentos, v_bloqueado_hasta
  FROM private.comercio_reclamo_intentos AS a
  WHERE a.comercio_id = p_comercio_id
    AND a.usuario_id = v_uid
  FOR UPDATE;

  IF v_bloqueado_hasta IS NOT NULL
     AND v_bloqueado_hasta > pg_catalog.now() THEN
    RETURN pg_catalog.jsonb_build_object(
      'ok', false,
      'mensaje', 'Se alcanzó el límite de intentos. Esperá 30 minutos antes de volver a probar.'
    );
  END IF;

  SELECT k.codigo_hash
    INTO v_hash
  FROM private.comercio_codigos_reclamo AS k
  WHERE k.comercio_id = p_comercio_id;

  IF v_hash IS NOT NULL
     AND v_hash = pg_catalog.sha256(
       pg_catalog.convert_to(pg_catalog.lower(pg_catalog.btrim(p_codigo)), 'UTF8')
     ) THEN
    UPDATE public.comercios AS c
       SET propietario_id = v_uid
     WHERE c.id = p_comercio_id
       AND c.propietario_id IS NULL
    RETURNING true INTO v_reclamado;

    IF v_reclamado THEN
      DELETE FROM private.comercio_codigos_reclamo
      WHERE comercio_id = p_comercio_id;

      DELETE FROM private.comercio_reclamo_intentos
      WHERE comercio_id = p_comercio_id
        AND usuario_id = v_uid;

      RETURN pg_catalog.jsonb_build_object(
        'ok', true,
        'mensaje', 'Comercio vinculado correctamente a tu cuenta.'
      );
    END IF;
  END IF;

  INSERT INTO private.comercio_reclamo_intentos AS a
    (comercio_id, usuario_id, intentos, ventana_inicio, bloqueado_hasta)
  VALUES
    (p_comercio_id, v_uid, 1, pg_catalog.now(), NULL)
  ON CONFLICT (comercio_id, usuario_id) DO UPDATE
  SET intentos = CASE
        WHEN a.ventana_inicio
             < pg_catalog.now() - interval '15 minutes' THEN 1
        WHEN a.intentos >= 5 THEN 5
        ELSE a.intentos + 1
      END,
      ventana_inicio = CASE
        WHEN a.ventana_inicio
             < pg_catalog.now() - interval '15 minutes' THEN pg_catalog.now()
        ELSE a.ventana_inicio
      END,
      bloqueado_hasta = CASE
        WHEN CASE
          WHEN a.ventana_inicio
               < pg_catalog.now() - interval '15 minutes' THEN 1
          ELSE a.intentos + 1
        END >= 5
        THEN pg_catalog.now() + interval '30 minutes'
        ELSE NULL
      END
  RETURNING intentos, bloqueado_hasta
    INTO v_intentos, v_bloqueado_hasta;

  RETURN pg_catalog.jsonb_build_object(
    'ok', false,
    'mensaje', CASE
      WHEN v_bloqueado_hasta IS NOT NULL
        THEN 'Se alcanzó el límite de intentos. Esperá 30 minutos antes de volver a probar.'
      ELSE 'No pudimos vincular el comercio: el código no coincide o el comercio ya tiene titular. Escribinos para revisarlo.'
    END
  );
END;
$function$;

-- Listado exclusivo para administración: el panel usa esta RPC solo en preview.
-- No expone comercios ni propietarios a cuentas comerciales comunes.
CREATE OR REPLACE FUNCTION public.listar_comercios_reclamo_pruebas()
RETURNS TABLE (
  id uuid,
  nombre text,
  localidad text,
  provincia text,
  propietario_id uuid
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT c.id, c.nombre::text, c.localidad::text, c.provincia::text, c.propietario_id
  FROM public.comercios AS c
  WHERE private.usuario_es_admin_encontralo_ya()
    AND c.propietario_id IS NULL
  ORDER BY c.nombre;
$function$;

CREATE OR REPLACE FUNCTION public.datos_del_comercio()
RETURNS TABLE (
  id uuid,
  nombre text,
  localidad text,
  provincia text,
  rubro text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT
    c.id,
    c.nombre::text,
    c.localidad::text,
    c.provincia::text,
    c.rubro::text
  FROM public.comercios AS c
  WHERE c.propietario_id = auth.uid()
  ORDER BY c.nombre;
$function$;

REVOKE ALL ON FUNCTION public.listar_comercios_reclamo_pruebas()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.listar_comercios_reclamo_pruebas()
  TO authenticated;

REVOKE ALL ON FUNCTION public.comercios_sin_reclamar()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.reclamar_comercio(uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.datos_del_comercio()
  FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.comercios_sin_reclamar()
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.reclamar_comercio(uuid, text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.datos_del_comercio()
  TO authenticated;

COMMIT;
