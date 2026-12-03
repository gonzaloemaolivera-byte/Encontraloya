-- Extiende las RPC seguras de publicaciones para aceptar inmuebles.
-- Mantiene los argumentos anteriores y agrega campos opcionales al final.
-- No ejecuta esta migración automáticamente: se aplica tras revisión del PR.

DROP FUNCTION IF EXISTS public.crear_publicacion(uuid, text, text, text, numeric, text, boolean, text);
DROP FUNCTION IF EXISTS public.actualizar_publicacion(uuid, text, text, text, numeric, text, boolean, text);

CREATE FUNCTION public.crear_publicacion(
  p_comercio_id uuid,
  p_nombre text,
  p_descripcion text,
  p_categoria text,
  p_precio numeric,
  p_moneda text,
  p_disponible boolean,
  p_tipo text,
  p_operacion_inmueble text DEFAULT NULL,
  p_periodo_alquiler text DEFAULT NULL,
  p_tipo_propiedad text DEFAULT NULL,
  p_ambientes smallint DEFAULT NULL,
  p_dormitorios smallint DEFAULT NULL,
  p_banos smallint DEFAULT NULL,
  p_superficie_total_m2 numeric DEFAULT NULL,
  p_superficie_cubierta_m2 numeric DEFAULT NULL,
  p_ubicacion_referencia text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_id uuid;
  v_moneda text := pg_catalog.upper(pg_catalog.btrim(coalesce(p_moneda, 'ARS')));
  v_tipo text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_tipo, 'producto')));
  v_operacion text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_operacion_inmueble, '')));
  v_periodo text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_periodo_alquiler, '')));
  v_propiedad text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_tipo_propiedad, '')));
BEGIN
  IF v_uid IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Iniciá sesión para publicar.');
  END IF;
  IF p_comercio_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.comercios c
    WHERE c.id = p_comercio_id AND c.propietario_id = v_uid
  ) THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Solo podés publicar en tus propios comercios o actividades.');
  END IF;
  IF v_tipo NOT IN ('producto','servicio','inmueble') THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí producto, servicio o inmueble.');
  END IF;
  IF p_nombre IS NULL OR pg_catalog.length(pg_catalog.btrim(p_nombre)) NOT BETWEEN 2 AND 120 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'El nombre debe tener entre 2 y 120 caracteres.');
  END IF;
  IF p_descripcion IS NOT NULL AND pg_catalog.length(p_descripcion) > 500 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La descripción no puede superar los 500 caracteres.');
  END IF;
  IF p_categoria IS NOT NULL AND pg_catalog.length(p_categoria) > 80 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La categoría no puede superar los 80 caracteres.');
  END IF;
  IF p_precio IS NOT NULL AND (p_precio < 0 OR p_precio > 999999999999.99) THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Revisá el precio ingresado.');
  END IF;
  IF v_moneda NOT IN ('ARS','USD') THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La moneda debe ser ARS o USD.');
  END IF;

  IF v_tipo = 'inmueble' THEN
    IF v_operacion NOT IN ('venta','alquiler') THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí si el inmueble está en venta o alquiler.');
    END IF;
    IF v_operacion = 'alquiler' AND v_periodo NOT IN ('mensual','semanal','diario','temporario') THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí la periodicidad del alquiler.');
    END IF;
    IF v_operacion = 'venta' THEN v_periodo := ''; END IF;
    IF v_propiedad NOT IN ('departamento','casa_duplex','terreno','local_comercial','campo') THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí un tipo de inmueble válido.');
    END IF;
    IF p_ubicacion_referencia IS NOT NULL AND pg_catalog.length(pg_catalog.btrim(p_ubicacion_referencia)) > 160 THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La referencia de ubicación no puede superar los 160 caracteres.');
    END IF;
    IF (p_ambientes IS NOT NULL AND p_ambientes NOT BETWEEN 0 AND 100)
      OR (p_dormitorios IS NOT NULL AND p_dormitorios NOT BETWEEN 0 AND 100)
      OR (p_banos IS NOT NULL AND p_banos NOT BETWEEN 0 AND 100)
      OR (p_superficie_total_m2 IS NOT NULL AND p_superficie_total_m2 <= 0)
      OR (p_superficie_cubierta_m2 IS NOT NULL AND p_superficie_cubierta_m2 <= 0)
      OR (p_superficie_total_m2 IS NOT NULL AND p_superficie_cubierta_m2 IS NOT NULL AND p_superficie_cubierta_m2 > p_superficie_total_m2) THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Revisá ambientes, dormitorios, baños y superficies.');
    END IF;
  ELSE
    v_operacion := '';
    v_periodo := '';
    v_propiedad := '';
    p_ambientes := NULL;
    p_dormitorios := NULL;
    p_banos := NULL;
    p_superficie_total_m2 := NULL;
    p_superficie_cubierta_m2 := NULL;
    p_ubicacion_referencia := NULL;
  END IF;

  INSERT INTO public.productos
    (comercio_id,nombre,descripcion,categoria,precio,moneda,disponible,tipo,
     operacion_inmueble,periodo_alquiler,tipo_propiedad,ambientes,dormitorios,banos,
     superficie_total_m2,superficie_cubierta_m2,ubicacion_referencia)
  VALUES
    (p_comercio_id,pg_catalog.btrim(p_nombre),
     nullif(pg_catalog.btrim(coalesce(p_descripcion,'')),''),
     CASE WHEN v_tipo='inmueble' THEN 'Inmuebles' ELSE nullif(pg_catalog.btrim(coalesce(p_categoria,'')),'') END,
     CASE WHEN p_precio IS NULL THEN NULL ELSE pg_catalog.round(p_precio,2) END,
     v_moneda,coalesce(p_disponible,true),v_tipo,
     nullif(v_operacion,''),nullif(v_periodo,''),nullif(v_propiedad,''),p_ambientes,p_dormitorios,p_banos,
     p_superficie_total_m2,p_superficie_cubierta_m2,
     nullif(pg_catalog.btrim(coalesce(p_ubicacion_referencia,'')),''))
  RETURNING id INTO v_id;

  RETURN pg_catalog.jsonb_build_object(
    'ok',true,'id',v_id,'tipo',v_tipo,
    'mensaje',CASE WHEN v_tipo='servicio' THEN 'Servicio publicado en Encontralo Ya.'
      WHEN v_tipo='inmueble' THEN 'Inmueble publicado en Encontralo Ya.'
      ELSE 'Producto publicado en el catálogo.' END
  );
END;
$function$;

CREATE FUNCTION public.actualizar_publicacion(
  p_publicacion_id uuid,
  p_nombre text,
  p_descripcion text,
  p_categoria text,
  p_precio numeric,
  p_moneda text,
  p_disponible boolean,
  p_tipo text,
  p_operacion_inmueble text DEFAULT NULL,
  p_periodo_alquiler text DEFAULT NULL,
  p_tipo_propiedad text DEFAULT NULL,
  p_ambientes smallint DEFAULT NULL,
  p_dormitorios smallint DEFAULT NULL,
  p_banos smallint DEFAULT NULL,
  p_superficie_total_m2 numeric DEFAULT NULL,
  p_superficie_cubierta_m2 numeric DEFAULT NULL,
  p_ubicacion_referencia text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_id uuid;
  v_moneda text := pg_catalog.upper(pg_catalog.btrim(coalesce(p_moneda, 'ARS')));
  v_tipo text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_tipo, 'producto')));
  v_operacion text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_operacion_inmueble, '')));
  v_periodo text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_periodo_alquiler, '')));
  v_propiedad text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_tipo_propiedad, '')));
BEGIN
  IF v_uid IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Iniciá sesión para editar publicaciones.');
  END IF;
  IF v_tipo NOT IN ('producto','servicio','inmueble') THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí producto, servicio o inmueble.');
  END IF;
  IF p_nombre IS NULL OR pg_catalog.length(pg_catalog.btrim(p_nombre)) NOT BETWEEN 2 AND 120 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'El nombre debe tener entre 2 y 120 caracteres.');
  END IF;
  IF p_descripcion IS NOT NULL AND pg_catalog.length(p_descripcion) > 500 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La descripción no puede superar los 500 caracteres.');
  END IF;
  IF p_categoria IS NOT NULL AND pg_catalog.length(p_categoria) > 80 THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La categoría no puede superar los 80 caracteres.');
  END IF;
  IF p_precio IS NOT NULL AND (p_precio < 0 OR p_precio > 999999999999.99) THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Revisá el precio ingresado.');
  END IF;
  IF v_moneda NOT IN ('ARS','USD') THEN
    RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La moneda debe ser ARS o USD.');
  END IF;

  IF v_tipo = 'inmueble' THEN
    IF v_operacion NOT IN ('venta','alquiler') THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí si el inmueble está en venta o alquiler.');
    END IF;
    IF v_operacion = 'alquiler' AND v_periodo NOT IN ('mensual','semanal','diario','temporario') THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí la periodicidad del alquiler.');
    END IF;
    IF v_operacion = 'venta' THEN v_periodo := ''; END IF;
    IF v_propiedad NOT IN ('departamento','casa_duplex','terreno','local_comercial','campo') THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Elegí un tipo de inmueble válido.');
    END IF;
    IF p_ubicacion_referencia IS NOT NULL AND pg_catalog.length(pg_catalog.btrim(p_ubicacion_referencia)) > 160 THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'La referencia de ubicación no puede superar los 160 caracteres.');
    END IF;
    IF (p_ambientes IS NOT NULL AND p_ambientes NOT BETWEEN 0 AND 100)
      OR (p_dormitorios IS NOT NULL AND p_dormitorios NOT BETWEEN 0 AND 100)
      OR (p_banos IS NOT NULL AND p_banos NOT BETWEEN 0 AND 100)
      OR (p_superficie_total_m2 IS NOT NULL AND p_superficie_total_m2 <= 0)
      OR (p_superficie_cubierta_m2 IS NOT NULL AND p_superficie_cubierta_m2 <= 0)
      OR (p_superficie_total_m2 IS NOT NULL AND p_superficie_cubierta_m2 IS NOT NULL AND p_superficie_cubierta_m2 > p_superficie_total_m2) THEN
      RETURN pg_catalog.jsonb_build_object('ok', false, 'mensaje', 'Revisá ambientes, dormitorios, baños y superficies.');
    END IF;
  ELSE
    v_operacion := '';
    v_periodo := '';
    v_propiedad := '';
    p_ambientes := NULL;
    p_dormitorios := NULL;
    p_banos := NULL;
    p_superficie_total_m2 := NULL;
    p_superficie_cubierta_m2 := NULL;
    p_ubicacion_referencia := NULL;
  END IF;

  UPDATE public.productos p
     SET nombre=pg_catalog.btrim(p_nombre),
         descripcion=nullif(pg_catalog.btrim(coalesce(p_descripcion,'')),''),
         categoria=CASE WHEN v_tipo='inmueble' THEN 'Inmuebles' ELSE nullif(pg_catalog.btrim(coalesce(p_categoria,'')),'') END,
         precio=CASE WHEN p_precio IS NULL THEN NULL ELSE pg_catalog.round(p_precio,2) END,
         moneda=v_moneda,
         disponible=coalesce(p_disponible,true),
         tipo=v_tipo,
         operacion_inmueble=nullif(v_operacion,''),
         periodo_alquiler=nullif(v_periodo,''),
         tipo_propiedad=nullif(v_propiedad,''),
         ambientes=p_ambientes,
         dormitorios=p_dormitorios,
         banos=p_banos,
         superficie_total_m2=p_superficie_total_m2,
         superficie_cubierta_m2=p_superficie_cubierta_m2,
         ubicacion_referencia=nullif(pg_catalog.btrim(coalesce(p_ubicacion_referencia,'')),'')
   WHERE p.id=p_publicacion_id
     AND EXISTS (
       SELECT 1 FROM public.comercios c
       WHERE c.id=p.comercio_id AND c.propietario_id=v_uid
     )
  RETURNING p.id INTO v_id;

  IF v_id IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('ok',false,'mensaje','No encontramos esa publicación entre tus actividades.');
  END IF;

  RETURN pg_catalog.jsonb_build_object('ok',true,'id',v_id,'tipo',v_tipo,'mensaje','Publicación actualizada.');
END;
$function$;

REVOKE ALL ON FUNCTION public.crear_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.actualizar_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.crear_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.actualizar_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.crear_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.actualizar_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) TO service_role;

NOTIFY pgrst, 'reload schema';
