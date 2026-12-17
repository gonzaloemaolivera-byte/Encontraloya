-- Seguridad: la configuración global de comisiones no debe ser accesible
-- directamente desde clientes anon/authenticated.
-- Las funciones SECURITY DEFINER propiedad de postgres continúan operando
-- con sus permisos de propietario y validaciones internas existentes.
-- No modifica el porcentaje configurado ni registros históricos.

BEGIN;

REVOKE ALL PRIVILEGES ON TABLE public.configuracion_plataforma
  FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
