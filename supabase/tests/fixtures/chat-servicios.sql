-- Esquema mínimo aislado para probar las RPC del chat de servicios.
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$$;

CREATE TABLE public.comercios (
  id uuid PRIMARY KEY,
  propietario_id uuid NOT NULL
);
CREATE TABLE public.solicitudes_servicio (
  id uuid PRIMARY KEY,
  comercio_id uuid NOT NULL REFERENCES public.comercios(id),
  token_cliente_chat uuid NOT NULL UNIQUE,
  estado text NOT NULL DEFAULT 'pendiente',
  importe_acordado numeric,
  precio_propuesto_prestador numeric,
  precio_aceptado boolean NOT NULL DEFAULT false,
  llegada_prestador_at timestamptz,
  llegada_cliente_confirmada_at timestamptz,
  trabajo_terminado_prestador_at timestamptz,
  pago_cliente_confirmado_at timestamptz,
  pago_prestador_confirmado_at timestamptz
);
CREATE TABLE public.mensajes_servicio (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  solicitud_id uuid NOT NULL REFERENCES public.solicitudes_servicio(id),
  emisor text NOT NULL,
  contenido text NOT NULL,
  creado_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.comercios(id, propietario_id) VALUES
('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001'),
('10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002');
INSERT INTO public.solicitudes_servicio(id, comercio_id, token_cliente_chat) VALUES
('30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001'),
('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','40000000-0000-0000-0000-000000000002');

-- Reproducción de las funciones activas de prestador y lectura obtenidas del proyecto.
CREATE OR REPLACE FUNCTION public.enviar_mensaje_servicio_prestador(p_solicitud_id uuid, p_contenido text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Iniciá sesión'; END IF;
  IF length(trim(coalesce(p_contenido,'')))<1 OR length(p_contenido)>2000 THEN RAISE EXCEPTION 'Mensaje inválido'; END IF;
  SELECT s.id INTO v_id
  FROM public.solicitudes_servicio s
  JOIN public.comercios c ON c.id=s.comercio_id
  WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid();
  IF v_id IS NULL THEN RAISE EXCEPTION 'No tenés acceso a esta conversación'; END IF;
  INSERT INTO public.mensajes_servicio(solicitud_id,emisor,contenido)
  VALUES(v_id,'prestador',trim(p_contenido));
  RETURN jsonb_build_object('ok',true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.listar_mensajes_servicio(p_solicitud_id uuid, p_token uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_s public.solicitudes_servicio%rowtype; v_result jsonb;
BEGIN
  SELECT * INTO v_s FROM public.solicitudes_servicio
  WHERE id=p_solicitud_id AND token_cliente_chat=p_token;
  IF NOT FOUND AND auth.uid() IS NOT NULL THEN
    SELECT s.* INTO v_s
    FROM public.solicitudes_servicio s
    JOIN public.comercios c ON c.id=s.comercio_id
    WHERE s.id=p_solicitud_id AND c.propietario_id=auth.uid();
  END IF;
  IF v_s.id IS NULL THEN RAISE EXCEPTION 'No tenés acceso a esta conversación'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'emisor',m.emisor,'contenido',m.contenido,'creado_at',m.creado_at) ORDER BY m.creado_at),'[]'::jsonb)
  INTO v_result FROM public.mensajes_servicio m WHERE m.solicitud_id=p_solicitud_id;
  RETURN v_result;
END;
$function$;

-- Reproducción de la RPC de estado usada por la interfaz del cliente.
CREATE OR REPLACE FUNCTION public.obtener_estado_solicitud_cliente(p_solicitud_id uuid, p_token uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_s public.solicitudes_servicio%rowtype;
BEGIN
  SELECT * INTO v_s
  FROM public.solicitudes_servicio
  WHERE id=p_solicitud_id AND token_cliente_chat=p_token;
  IF NOT FOUND THEN RAISE EXCEPTION 'No tenés acceso a esta solicitud'; END IF;
  RETURN jsonb_build_object(
    'estado',v_s.estado,'precio_aceptado',v_s.precio_aceptado,
    'precio_propuesto_prestador',v_s.precio_propuesto_prestador,'importe_acordado',v_s.importe_acordado,
    'llegada_prestador_at',v_s.llegada_prestador_at,
    'llegada_cliente_confirmada_at',v_s.llegada_cliente_confirmada_at,
    'trabajo_terminado_prestador_at',v_s.trabajo_terminado_prestador_at,
    'pago_cliente_confirmado_at',v_s.pago_cliente_confirmado_at,
    'pago_prestador_confirmado_at',v_s.pago_prestador_confirmado_at
  );
END;
$function$;

GRANT USAGE ON SCHEMA public, auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listar_mensajes_servicio(uuid,uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.obtener_estado_solicitud_cliente(uuid,uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.enviar_mensaje_servicio_prestador(uuid,text) TO authenticated;
