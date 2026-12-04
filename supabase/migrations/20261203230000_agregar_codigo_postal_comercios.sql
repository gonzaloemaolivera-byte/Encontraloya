alter table public.comercios
  add column if not exists codigo_postal text;

alter table public.comercios
  add constraint comercios_codigo_postal_formato_check
  check (
    codigo_postal is null
    or codigo_postal ~* '^([0-9]{4}|[A-Z][0-9]{4}[A-Z]{3})$'
  );

grant select (codigo_postal) on public.comercios to anon, authenticated;

comment on column public.comercios.codigo_postal is
  'Código postal argentino del domicilio o zona base del comercio; opcional y no equivale a dirección exacta.';
