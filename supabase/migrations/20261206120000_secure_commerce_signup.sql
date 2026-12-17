-- Security hardening: prevent unauthenticated direct commerce creation.
-- Existing authenticated owner flow remains governed by the RLS policy
-- "Propietarios crean sus comercios" (propietario_id = auth.uid()).
-- This migration intentionally does not alter existing commerce rows,
-- ownership, publication state, triggers, or product data.

DROP POLICY IF EXISTS "Registro publico de comercios" ON public.comercios;

REVOKE INSERT ON TABLE public.comercios FROM anon;

-- Keep the authenticated role's existing INSERT grant and owner-scoped RLS
-- policy intact. No grants are added to anon or authenticated here.
