-- Encontralo Ya: soporte inicial para publicaciones inmobiliarias.
-- Cambio aditivo: conserva las publicaciones existentes y no modifica datos de comercios.
ALTER TABLE public.productos
  ADD COLUMN IF NOT EXISTS operacion_inmueble text,
  ADD COLUMN IF NOT EXISTS periodo_alquiler text,
  ADD COLUMN IF NOT EXISTS tipo_propiedad text,
  ADD COLUMN IF NOT EXISTS ambientes smallint,
  ADD COLUMN IF NOT EXISTS dormitorios smallint,
  ADD COLUMN IF NOT EXISTS banos smallint,
  ADD COLUMN IF NOT EXISTS superficie_total_m2 numeric(12,2),
  ADD COLUMN IF NOT EXISTS superficie_cubierta_m2 numeric(12,2),
  ADD COLUMN IF NOT EXISTS ubicacion_referencia text;

ALTER TABLE public.productos
  DROP CONSTRAINT IF EXISTS productos_tipo_check;

ALTER TABLE public.productos
  ADD CONSTRAINT productos_tipo_check
  CHECK (tipo = ANY (ARRAY['producto'::text, 'servicio'::text, 'inmueble'::text]));

ALTER TABLE public.productos
  DROP CONSTRAINT IF EXISTS productos_inmueble_datos_check;

ALTER TABLE public.productos
  ADD CONSTRAINT productos_inmueble_datos_check
  CHECK (
    (
      tipo = 'inmueble'
      AND operacion_inmueble IS NOT NULL
      AND operacion_inmueble IN ('venta', 'alquiler')
      AND tipo_propiedad IS NOT NULL
      AND tipo_propiedad IN ('departamento', 'casa_duplex', 'terreno', 'local_comercial', 'campo')
      AND (
        (operacion_inmueble = 'alquiler' AND periodo_alquiler IS NOT NULL AND periodo_alquiler IN ('mensual','semanal','diario','temporario'))
        OR
        (operacion_inmueble = 'venta' AND periodo_alquiler IS NULL)
      )
    )
    OR
    (
      tipo <> 'inmueble'
      AND operacion_inmueble IS NULL
      AND periodo_alquiler IS NULL
      AND tipo_propiedad IS NULL
      AND ambientes IS NULL
      AND dormitorios IS NULL
      AND banos IS NULL
      AND superficie_total_m2 IS NULL
      AND superficie_cubierta_m2 IS NULL
      AND ubicacion_referencia IS NULL
    )
  );

ALTER TABLE public.productos
  DROP CONSTRAINT IF EXISTS productos_inmueble_medidas_check;

ALTER TABLE public.productos
  ADD CONSTRAINT productos_inmueble_medidas_check
  CHECK (
    (ambientes IS NULL OR ambientes BETWEEN 0 AND 100)
    AND (dormitorios IS NULL OR dormitorios BETWEEN 0 AND 100)
    AND (banos IS NULL OR banos BETWEEN 0 AND 100)
    AND (superficie_total_m2 IS NULL OR superficie_total_m2 > 0)
    AND (superficie_cubierta_m2 IS NULL OR superficie_cubierta_m2 > 0)
    AND (
      superficie_total_m2 IS NULL
      OR superficie_cubierta_m2 IS NULL
      OR superficie_cubierta_m2 <= superficie_total_m2
    )
  );

CREATE INDEX IF NOT EXISTS productos_inmuebles_busqueda_idx
  ON public.productos (operacion_inmueble, tipo_propiedad, categoria)
  WHERE tipo = 'inmueble' AND disponible = true;

COMMENT ON COLUMN public.productos.operacion_inmueble IS 'Operación inmobiliaria: venta o alquiler. Solo para publicaciones tipo inmueble.';
COMMENT ON COLUMN public.productos.tipo_propiedad IS 'Tipo de inmueble: departamento, casa_duplex, terreno, local_comercial o campo.';
COMMENT ON COLUMN public.productos.ubicacion_referencia IS 'Referencia aproximada de ubicación; no publicar domicilio exacto por defecto.';
