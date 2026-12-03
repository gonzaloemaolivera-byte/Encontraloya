-- Galería de hasta 8 fotos para publicaciones inmobiliarias.
-- Aditiva y compatible: conserva imagen_url como portada para clientes existentes.
ALTER TABLE public.productos
  ADD COLUMN IF NOT EXISTS imagen_url text,
  ADD COLUMN IF NOT EXISTS imagenes_urls jsonb NOT NULL DEFAULT '[]'::jsonb;

UPDATE public.productos
SET imagenes_urls = CASE
  WHEN imagen_url IS NOT NULL AND pg_catalog.btrim(imagen_url) <> ''
    THEN pg_catalog.jsonb_build_array(imagen_url)
  ELSE '[]'::jsonb
END
WHERE imagenes_urls = '[]'::jsonb
  AND imagen_url IS NOT NULL
  AND pg_catalog.btrim(imagen_url) <> '';

ALTER TABLE public.productos
  DROP CONSTRAINT IF EXISTS productos_imagenes_urls_array_check;
ALTER TABLE public.productos
  ADD CONSTRAINT productos_imagenes_urls_array_check
  CHECK (pg_catalog.jsonb_typeof(imagenes_urls) = 'array'
    AND pg_catalog.jsonb_array_length(imagenes_urls) <= 8);

CREATE OR REPLACE FUNCTION public.actualizar_galeria_publicacion(
  p_publicacion_id uuid,
  p_imagenes_urls jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_comercio_id uuid;
  v_count integer;
  v_distinct integer;
  v_invalid boolean;
BEGIN
  IF v_uid IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Iniciá sesión para actualizar las fotos.');
  END IF;

  IF p_imagenes_urls IS NULL OR pg_catalog.jsonb_typeof(p_imagenes_urls) <> 'array' THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La galería debe ser una lista de fotos.');
  END IF;

  v_count := pg_catalog.jsonb_array_length(p_imagenes_urls);
  IF v_count > 8 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Cada inmueble admite un máximo de 8 fotos.');
  END IF;

  SELECT p.comercio_id INTO v_comercio_id
  FROM public.productos p
  JOIN public.comercios c ON c.id = p.comercio_id
  WHERE p.id = p_publicacion_id
    AND p.tipo = 'inmueble'
    AND c.propietario_id = v_uid;

  IF v_comercio_id IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'No encontramos ese inmueble entre tus publicaciones.');
  END IF;

  SELECT count(DISTINCT e.value), coalesce(bool_or(
      pg_catalog.jsonb_typeof(e.value) <> 'string'
      OR pg_catalog.btrim(e.value #>> '{}') = ''
      OR pg_catalog.strpos((e.value #>> '{}'), '/storage/v1/object/public/productos/') = 0
      OR pg_catalog.split_part(e.value #>> '{}', '/storage/v1/object/public/productos/', 2)
         NOT LIKE v_comercio_id::text || '/' || p_publicacion_id::text || '/%'
    ), false)
  INTO v_distinct, v_invalid
  FROM pg_catalog.jsonb_array_elements(p_imagenes_urls) AS e(value);

  IF v_invalid OR v_distinct <> v_count THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Una o más fotos no pertenecen a este inmueble o están repetidas.');
  END IF;

  UPDATE public.productos
  SET imagenes_urls = p_imagenes_urls,
      imagen_url = CASE WHEN v_count > 0 THEN p_imagenes_urls ->> 0 ELSE NULL END
  WHERE id = p_publicacion_id AND comercio_id = v_comercio_id;

  RETURN pg_catalog.jsonb_build_object('ok', true, 'cantidad', v_count,
    'mensaje', 'Galería del inmueble actualizada.');
END;
$function$;

REVOKE ALL ON FUNCTION public.actualizar_galeria_publicacion(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.actualizar_galeria_publicacion(uuid, jsonb) TO authenticated, service_role;

COMMENT ON COLUMN public.productos.imagenes_urls IS 'Galería ordenada de hasta 8 fotos para inmuebles; la primera es la portada. imagen_url se mantiene sincronizada por compatibilidad.';
NOTIFY pgrst, 'reload schema';
