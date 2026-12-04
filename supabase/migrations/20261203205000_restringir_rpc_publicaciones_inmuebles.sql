-- Refuerzo de permisos: las RPC inmobiliarias solo son ejecutables por
-- usuarios autenticados y service_role, nunca por anon ni PUBLIC.
REVOKE ALL ON FUNCTION public.crear_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.actualizar_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.crear_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.actualizar_publicacion(uuid,text,text,text,numeric,text,boolean,text,text,text,text,smallint,smallint,smallint,numeric,numeric,text) TO authenticated, service_role;
