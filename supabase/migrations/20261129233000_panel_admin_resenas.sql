-- Vista global de reseñas para el panel privado de administración.
-- No modifica pedidos, pagos, comercios ni reseñas existentes.
create or replace function public.listar_resenas_administracion()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if auth.uid() is null
     or not coalesce(private.usuario_es_admin_encontralo_ya(), false) then
    raise exception 'Acceso reservado a administración' using errcode = '42501';
  end if;

  select pg_catalog.jsonb_build_object(
    'total', count(*)::bigint,
    'promedio', coalesce(pg_catalog.round(pg_catalog.avg(r.calificacion)::numeric, 2), 0),
    'pendientes', count(*) filter (where r.respuesta_comercio is null)::bigint,
    'items', coalesce(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'comercio_id', r.comercio_id,
          'comercio', c.nombre,
          'localidad', c.localidad,
          'nombre_publico', rp.nombre_publico,
          'calificacion', r.calificacion,
          'comentario', r.comentario,
          'respuesta_comercio', r.respuesta_comercio,
          'creada_at', r.creada_at
        ) order by r.creada_at desc
      ),
      '[]'::jsonb
    )
  )
  into v_result
  from public.resenas r
  join public.comercios c on c.id = r.comercio_id
  left join public.resenas_publicas rp on rp.resena_id = r.id;

  return coalesce(v_result, pg_catalog.jsonb_build_object(
    'total', 0, 'promedio', 0, 'pendientes', 0, 'items', '[]'::jsonb
  ));
end;
$function$;

revoke all on function public.listar_resenas_administracion() from public, anon;
grant execute on function public.listar_resenas_administracion() to authenticated;
