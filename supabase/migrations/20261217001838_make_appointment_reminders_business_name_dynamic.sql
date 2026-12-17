-- Make appointment reminder messages use each business's configured name.
-- This trigger remains SECURITY INVOKER; table RLS continues to enforce ownership.
create or replace function public.ap_generar_recordatorio_turno()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
declare
  v_clienta public.ap_clientas%rowtype;
  v_servicio text;
  v_comercio text;
begin
  if tg_op = 'UPDATE' then
    if new.estado not in ('pendiente','confirmado') then
      update public.ap_recordatorios_turnos
      set estado='cancelado', updated_at=now()
      where turno_id=new.id and estado='pendiente';
      return new;
    end if;
  end if;

  select * into v_clienta
  from public.ap_clientas
  where id=new.clienta_id and comercio_id=new.comercio_id;

  if not found
     or not v_clienta.whatsapp_recordatorios
     or nullif(regexp_replace(coalesce(v_clienta.telefono,''),'\D','','g'),'') is null then
    update public.ap_recordatorios_turnos
    set estado='omitido', updated_at=now()
    where turno_id=new.id and estado='pendiente';
    return new;
  end if;

  select nombre into v_servicio
  from public.ap_servicios
  where id=new.servicio_id and comercio_id=new.comercio_id;

  select nombre into v_comercio
  from public.comercios
  where id=new.comercio_id;

  insert into public.ap_recordatorios_turnos
    (comercio_id,turno_id,clienta_id,programado_para,mensaje,estado)
  values
    (new.comercio_id,new.id,new.clienta_id,new.fecha_inicio-interval '24 hours',
     'Hola, '||v_clienta.nombre||' ✨ Te recordamos tu turno en '||
     coalesce(nullif(trim(v_comercio),''),'tu negocio')||
     case when v_servicio is null then '' else ' para '||v_servicio end||', el '||
     to_char(new.fecha_inicio at time zone 'America/Argentina/Buenos_Aires','DD/MM/YYYY')||
     ' a las '||
     to_char(new.fecha_inicio at time zone 'America/Argentina/Buenos_Aires','HH24:MI')||
     '. ¡Te esperamos!',
     case when new.fecha_inicio-interval '24 hours'<=now() then 'omitido' else 'pendiente' end)
  on conflict(turno_id,canal) do update
  set clienta_id=excluded.clienta_id,
      programado_para=excluded.programado_para,
      mensaje=excluded.mensaje,
      estado=case when ap_recordatorios_turnos.estado='enviado'
                  then 'enviado' else excluded.estado end,
      updated_at=now();

  return new;
end;
$function$;
