-- Solo para el proyecto Supabase sandbox usado por deploy previews.
-- No agregar este archivo a supabase/migrations ni ejecutarlo en producción.
-- El panel de preview necesita enumerar comercios ficticios sin titular.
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

REVOKE ALL ON FUNCTION public.listar_comercios_reclamo_pruebas()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.listar_comercios_reclamo_pruebas()
  TO authenticated;
