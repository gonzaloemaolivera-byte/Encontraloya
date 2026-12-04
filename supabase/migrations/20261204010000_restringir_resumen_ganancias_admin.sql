-- Seguridad: el resumen financiero no debe ser invocable por visitantes anonimos.
-- La funcion conserva su validacion interna del correo administrador.
BEGIN;

REVOKE ALL ON FUNCTION public.obtener_resumen_ganancias_admin()
  FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.obtener_resumen_ganancias_admin()
  TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;
