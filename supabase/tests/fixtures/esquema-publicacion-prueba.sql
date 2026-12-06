-- Fixture aislado para probar moderación de comercios. Sin datos reales.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE TABLE auth.users (id uuid PRIMARY KEY,email text NOT NULL,email_confirmed_at timestamptz);
INSERT INTO auth.users VALUES
('00000000-0000-4000-8000-000000000001','titular@example.test',now()),
('00000000-0000-4000-8000-000000000002','administracionencontraloya@gmail.com',now());
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid; $$;
GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;
CREATE FUNCTION private.usuario_es_admin_encontralo_ya()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
 SELECT EXISTS (SELECT 1 FROM auth.users u WHERE u.id=auth.uid()
 AND u.email_confirmed_at IS NOT NULL AND lower(u.email)='administracionencontraloya@gmail.com');
$$;
REVOKE ALL ON FUNCTION private.usuario_es_admin_encontralo_ya() FROM PUBLIC,anon,authenticated;
CREATE TABLE public.comercios (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), nombre text NOT NULL,
 propietario_id uuid REFERENCES auth.users(id),
 estado_publicacion text NOT NULL DEFAULT 'activo',
 created_at timestamptz NOT NULL DEFAULT now(),
 CONSTRAINT comercios_estado_publicacion_check CHECK (estado_publicacion IN ('activo','pausado','suspendido'))
);
CREATE TABLE public.productos (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),comercio_id uuid NOT NULL REFERENCES public.comercios(id),nombre text NOT NULL);
ALTER TABLE public.comercios ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.productos ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Comercios activos visibles publicamente" ON public.comercios FOR SELECT TO anon,authenticated USING (estado_publicacion='activo');
CREATE POLICY "Registro publico de comercios" ON public.comercios FOR INSERT TO anon WITH CHECK (true);\nCREATE POLICY "Propietarios crean sus comercios" ON public.comercios FOR INSERT TO authenticated WITH CHECK (propietario_id=auth.uid());
CREATE POLICY "Propietarios ven sus comercios" ON public.comercios FOR SELECT TO authenticated USING (propietario_id=auth.uid());
CREATE POLICY "Propietarios modifican sus comercios" ON public.comercios FOR UPDATE TO authenticated USING (propietario_id=auth.uid()) WITH CHECK (propietario_id=auth.uid());
CREATE POLICY "Productos de comercios activos visibles" ON public.productos FOR SELECT TO anon,authenticated USING (EXISTS (SELECT 1 FROM public.comercios c WHERE c.id=productos.comercio_id AND c.estado_publicacion='activo'));
GRANT USAGE ON SCHEMA public TO anon,authenticated;
GRANT SELECT ON public.comercios,public.productos TO anon,authenticated;
GRANT INSERT ON public.comercios TO anon;\nGRANT INSERT,UPDATE ON public.comercios TO authenticated;
INSERT INTO public.comercios(id,nombre,propietario_id,estado_publicacion) VALUES
('10000000-0000-4000-8000-000000000001','Comercio histórico activo','00000000-0000-4000-8000-000000000001','activo'),
('10000000-0000-4000-8000-000000000002','Comercio histórico pausado','00000000-0000-4000-8000-000000000001','pausado');
INSERT INTO public.productos(comercio_id,nombre) VALUES
('10000000-0000-4000-8000-000000000001','Producto visible'),
('10000000-0000-4000-8000-000000000002','Producto pausado');

-- Simula el trigger actualmente desplegado: antes de la nueva migración,
-- los inserts no administrativos se activan automáticamente.
CREATE FUNCTION private.proteger_estado_publicacion_comercio()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
BEGIN
 IF NOT private.usuario_es_admin_encontralo_ya() THEN
   IF TG_OP='INSERT' THEN NEW.estado_publicacion:='activo';
   ELSIF NEW.estado_publicacion IS DISTINCT FROM OLD.estado_publicacion THEN
     RAISE EXCEPTION 'Solo administración puede cambiar el estado.' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END;
$$;
CREATE TRIGGER proteger_estado_publicacion_comercio
BEFORE INSERT OR UPDATE OF estado_publicacion ON public.comercios
FOR EACH ROW EXECUTE FUNCTION private.proteger_estado_publicacion_comercio();
