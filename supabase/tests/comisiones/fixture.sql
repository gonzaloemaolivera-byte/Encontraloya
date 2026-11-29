-- Esquema mínimo y descartable para probar exclusivamente la migración de comisiones.
-- No contiene datos reales ni credenciales de Supabase/Mercado Pago.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;

CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE auth.users (
  id uuid PRIMARY KEY,
  email text NOT NULL,
  email_confirmed_at timestamptz
);
INSERT INTO auth.users (id, email, email_confirmed_at) VALUES
('00000000-0000-4000-8000-000000000001','administracionencontraloya@gmail.com',now()),
('00000000-0000-4000-8000-000000000002','comercio@example.test',now());

CREATE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid; $$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;

CREATE FUNCTION private.usuario_es_admin_encontralo_ya()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM auth.users u
    WHERE u.id = auth.uid()
      AND u.email_confirmed_at IS NOT NULL
      AND lower(u.email) = 'administracionencontraloya@gmail.com'
  );
$$;

CREATE TABLE public.comercios (
  id uuid PRIMARY KEY,
  nombre text NOT NULL,
  rubro text,
  localidad text,
  provincia text,
  telefono text,
  contacto text,
  que_vende text,
  propietario_id uuid REFERENCES auth.users(id),
  estado_publicacion text DEFAULT 'activo',
  created_at timestamptz DEFAULT now()
);
CREATE TABLE public.configuracion_plataforma (
  id integer PRIMARY KEY,
  porcentaje_comision numeric(5,2) NOT NULL,
  actualizado_at timestamptz DEFAULT now()
);
INSERT INTO public.configuracion_plataforma(id, porcentaje_comision) VALUES (1,5.00);

CREATE TABLE public.productos (
  id uuid PRIMARY KEY,
  comercio_id uuid NOT NULL REFERENCES public.comercios(id),
  nombre text NOT NULL,
  descripcion text,
  precio numeric(14,2),
  moneda text DEFAULT 'ARS',
  disponible boolean DEFAULT true
);
CREATE TABLE public.checkout_intentos (
  id bigserial PRIMARY KEY,
  huella text NOT NULL,
  creado_at timestamptz DEFAULT now()
);
CREATE TABLE public.pedidos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  numero_pedido bigserial UNIQUE,
  comercio_id uuid NOT NULL REFERENCES public.comercios(id),
  comprador_id uuid,
  estado text NOT NULL,
  moneda text NOT NULL,
  subtotal numeric(14,2),
  costo_envio numeric(14,2),
  total numeric(14,2),
  comprador_nombre text,
  comprador_email text,
  comprador_telefono text,
  direccion_entrega text,
  notas text
);
CREATE TABLE public.pedido_productos (
  id bigserial PRIMARY KEY,
  pedido_id uuid NOT NULL REFERENCES public.pedidos(id),
  producto_id uuid NOT NULL REFERENCES public.productos(id),
  nombre_producto text NOT NULL,
  descripcion_producto text,
  cantidad numeric(12,2) NOT NULL,
  precio_unitario numeric(14,2) NOT NULL,
  subtotal numeric(14,2) NOT NULL
);
CREATE TABLE public.comisiones (
  id bigserial PRIMARY KEY,
  pedido_id uuid NOT NULL UNIQUE REFERENCES public.pedidos(id),
  porcentaje numeric(5,2) NOT NULL,
  base_calculo numeric(14,2) NOT NULL,
  importe_comision numeric(14,2) NOT NULL,
  moneda text NOT NULL,
  estado text NOT NULL,
  importe_cobrado numeric(14,2) NOT NULL DEFAULT 0
);
CREATE TABLE public.pagos (
  id bigserial PRIMARY KEY,
  pedido_id uuid NOT NULL REFERENCES public.pedidos(id),
  medio_pago text NOT NULL,
  proveedor text NOT NULL,
  estado text NOT NULL,
  importe numeric(14,2) NOT NULL,
  moneda text NOT NULL,
  datos_operativos jsonb
);

INSERT INTO public.comercios(id,nombre,propietario_id) VALUES
('00000000-0000-4000-8000-000000000101','Comercio general','00000000-0000-4000-8000-000000000002'),
('00000000-0000-4000-8000-000000000102','Comercio personalizado','00000000-0000-4000-8000-000000000002');
INSERT INTO public.productos(id,comercio_id,nombre,descripcion,precio,moneda,disponible) VALUES
('00000000-0000-4000-8000-000000000201','00000000-0000-4000-8000-000000000101','Producto de prueba','Producto general',10000,'ARS',true),
('00000000-0000-4000-8000-000000000202','00000000-0000-4000-8000-000000000102','Producto de prueba','Producto personalizado',10000,'ARS',true);

-- Comisión histórica que la migración debe conservar sin recalcular.
INSERT INTO public.pedidos(id,comercio_id,estado,moneda,subtotal,costo_envio,total,comprador_nombre,comprador_telefono)
VALUES ('00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000101','pendiente','ARS',5000,0,5000,'Pedido histórico','1112345678');
INSERT INTO public.comisiones(pedido_id,porcentaje,base_calculo,importe_comision,moneda,estado,importe_cobrado)
VALUES ('00000000-0000-4000-8000-000000000301',5,5000,250,'ARS','pendiente',0);

GRANT USAGE ON SCHEMA public, private TO anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated, service_role;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated, service_role;
