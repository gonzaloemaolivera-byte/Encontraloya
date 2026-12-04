-- Cierra el endpoint heredado de solicitudes de servicio.
-- El frontend vigente utiliza crear_solicitud_servicio_v2.
-- La función antigua no existe en Preview, por eso esta migración es condicional.
BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.crear_solicitud_servicio(uuid,text,text,text,text)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.crear_solicitud_servicio(uuid,text,text,text,text) FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.crear_solicitud_servicio(uuid,text,text,text,text) TO service_role';
  END IF;
END
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;
