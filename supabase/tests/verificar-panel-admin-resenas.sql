-- Verificación estructural de la consulta global de reseñas.
do $$
declare
  v_def text;
begin
  if to_regprocedure('public.listar_resenas_administracion()') is null then
    raise exception 'Falta listar_resenas_administracion()';
  end if;

  select pg_get_functiondef('public.listar_resenas_administracion()'::regprocedure)
    into v_def;

  if position('usuario_es_admin_encontralo_ya' in v_def) = 0 then
    raise exception 'La consulta global no valida el rol de administración';
  end if;

  if has_function_privilege('anon', 'public.listar_resenas_administracion()', 'EXECUTE') then
    raise exception 'anon no debe ejecutar la consulta global de reseñas';
  end if;

  if not has_function_privilege('authenticated', 'public.listar_resenas_administracion()', 'EXECUTE') then
    raise exception 'authenticated debe poder invocar la RPC protegida';
  end if;
end;
$$;
