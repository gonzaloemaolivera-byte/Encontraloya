-- Fixture exclusivo para probar la migración de estadísticas.
-- Sólo contiene usuarios y visitas ficticias; se ejecuta en PostgreSQL descartable.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;

CREATE SCHEMA auth;
CREATE SCHEMA private;

GRANT USAGE ON SCHEMA public TO anon, authenticated;

CREATE TABLE auth.users (
  id uuid PRIMARY KEY,
  email text NOT NULL,
  email_confirmed_at timestamptz
);

INSERT INTO auth.users (id, email, email_confirmed_at) VALUES
('00000000-0000-4000-8000-000000000001', 'administracionencontraloya@gmail.com', now()),
('00000000-0000-4000-8000-000000000002', 'usuario@example.test', now()),
('00000000-0000-4000-8000-000000000003', 'sinconfirmar@example.test', NULL);

CREATE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;

GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;

CREATE TABLE private.analytics_visitas (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  creado_at timestamptz NOT NULL,
  origen text,
  pagina text
);

INSERT INTO private.analytics_visitas (creado_at, origen, pagina) VALUES
(now(), 'whatsapp', '/'),
(now() - interval '1 day', 'instagram', '/comercios'),
(now() - interval '8 days', 'directo', '/'),
(now() - interval '20 days', 'facebook', '/productos');

-- Stub para comprobar los permisos de ejecución de la función financiera.
CREATE FUNCTION public.obtener_resumen_ganancias_admin()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$ SELECT '{}'::jsonb; $$;
