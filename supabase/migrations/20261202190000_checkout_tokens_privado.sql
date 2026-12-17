-- Encontralo Ya: autorización privada y temporal del checkout.
-- Esta migración se incorpora al repositorio para que el esquema requerido
-- por crear-pedido, mp-create-preference y estado-pedido quede versionado.
-- No cambia comisiones, pedidos existentes ni credenciales de Mercado Pago.

BEGIN;

CREATE TABLE IF NOT EXISTS public.checkout_tokens_privado (
  pedido_id uuid PRIMARY KEY REFERENCES public.pedidos(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  expira_at timestamptz NOT NULL,
  creado_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.checkout_tokens_privado ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.checkout_tokens_privado FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.checkout_tokens_privado TO service_role;

CREATE INDEX IF NOT EXISTS checkout_tokens_privado_expira_idx
  ON public.checkout_tokens_privado (expira_at);

COMMIT;
