-- Corrige el acceso a estadísticas de visitas y elimina EXECUTE anónimo
-- de una función administrativa financiera.
create or replace function public.obtener_estadisticas_visitas()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_today_date date := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  v_today_start timestamp with time zone;
  v_yesterday_start timestamp with time zone;
  v_email text;
  v_result jsonb;
begin
  v_today_start := v_today_date::timestamp at time zone 'America/Argentina/Buenos_Aires';

  if auth.uid() is null then
    raise exception 'Acceso no autorizado' using errcode = '42501';
  end if;

  select lower(u.email)
    into v_email
    from auth.users u
   where u.id = auth.uid()
     and u.email_confirmed_at is not null;

  if v_email is distinct from 'administracionencontraloya@gmail.com' then
    raise exception 'Acceso no autorizado' using errcode = '42501';
  end if;

  v_yesterday_start := v_today_start - interval '1 day';

  select jsonb_build_object(
    'total', (select count(*) from private.analytics_visitas),
    'hoy', (select count(*) from private.analytics_visitas where creado_at >= v_today_start and creado_at < v_today_start + interval '1 day'),
    'ayer', (select count(*) from private.analytics_visitas where creado_at >= v_yesterday_start and creado_at < v_today_start),
    'ultimos_7_dias', (select count(*) from private.analytics_visitas where creado_at >= v_today_start - interval '6 days' and creado_at < v_today_start + interval '1 day'),
    'ultimos_30_dias', (select count(*) from private.analytics_visitas where creado_at >= v_today_start - interval '29 days' and creado_at < v_today_start + interval '1 day'),
    'ultima_visita', (select max(creado_at) from private.analytics_visitas),
    'origenes', coalesce((select jsonb_agg(jsonb_build_object('origen', origen, 'visitas', cantidad) order by cantidad desc) from (
      select origen, count(*) as cantidad from private.analytics_visitas
      where creado_at >= v_today_start - interval '29 days'
        and creado_at < v_today_start + interval '1 day'
      group by origen
    ) s), '[]'::jsonb),
    'paginas', coalesce((select jsonb_agg(jsonb_build_object('pagina', pagina, 'visitas', cantidad) order by cantidad desc) from (
      select pagina, count(*) as cantidad from private.analytics_visitas
      where creado_at >= v_today_start - interval '29 days'
        and creado_at < v_today_start + interval '1 day'
      group by pagina
    ) p), '[]'::jsonb),
    'diarias', coalesce((select jsonb_agg(jsonb_build_object('fecha', to_char(dia, 'YYYY-MM-DD'), 'visitas', coalesce(cantidad, 0)) order by dia)
      from generate_series(
        (v_today_date - 29)::timestamp,
        v_today_date::timestamp,
        interval '1 day'
      ) dia
      left join (
        select (creado_at at time zone 'America/Argentina/Buenos_Aires')::date as fecha, count(*) as cantidad
        from private.analytics_visitas
        where creado_at >= v_today_start - interval '29 days'
          and creado_at < v_today_start + interval '1 day'
        group by 1
      ) x on x.fecha = dia::date
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$function$;

revoke all on function public.obtener_estadisticas_visitas() from public, anon;
grant execute on function public.obtener_estadisticas_visitas() to authenticated;

-- La función valida el correo en su cuerpo, pero no debe ser invocable
-- por el rol anon: sólo sesiones autenticadas pueden consultar el resumen.
revoke all on function public.obtener_resumen_ganancias_admin() from public, anon;
grant execute on function public.obtener_resumen_ganancias_admin() to authenticated;
