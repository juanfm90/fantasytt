-- Jornadas simples: si hay partidos, cerrado; si no, abierto. Ejecuta DESPUÉS de fr_10_informe.sql y del fr_2_calendario.sql nuevo (10 jornadas). Se puede repetir.
-- La regla está en datos/generar_francia.py: una jornada es una racha de días de partido, y un solo día de descanso no la corta.
-- Todo lleva el mismo reloj que la jornada:
--   · Se ABRE con ella: alineación, quiniela, apuesta, la tanda nueva de jugadores (tanda k = jornada k) y sus subastas.
--   · Se CIERRA al bloquearse: alineación, quiniela, apuesta y subastas; en ese momento se cobra el coste de alinear.
--   · Todo desde la J1.
-- Además arregla el aviso de resultados: salía al bloquearse la jornada, con 0 puntos, y ya no se corregía.
begin;
update public.ajustes set valor = 1 where clave in ('coste_jornada_inicio', 'porra_jornada_inicio', 'liberacion_inicio');

create or replace function public.tanda_abre(k integer) returns timestamp with time zone
language sql stable set search_path to 'public' as $$
  select case when k <= 1 then '-infinity'::timestamptz
              else (select abre from jornadas where n = (select valor from ajustes where clave = 'liberacion_inicio') + k - 1) end
$$;
create or replace function public.tanda_cierra(k integer) returns timestamp with time zone
language sql stable set search_path to 'public' as $$
  select cierre from jornadas where n = (select valor from ajustes where clave = 'liberacion_inicio') + k - 1
$$;
-- Las subastas que siguen abiertas pasan al cierre nuevo. Las pujas no se tocan.
update public.subastas set cierra = public.tanda_cierra(tanda) where cierra > now() and public.tanda_cierra(tanda) > now();

create or replace function public.sincronizar_avisos() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  uid uuid := auth.uid();
  ini int;
  r record;
begin
  if uid is null or not exists (select 1 from perfiles where id = uid and sala_id is not null) then return; end if;
  perform public.procesar_mercado();
  select valor into ini from ajustes where clave = 'jornada_inicio';

  -- Nueva tanda de liberación (la 1 arranca con el juego; solo avisamos de las siguientes, durante una semana).
  for r in select k, public.tanda_abre(k) as abre from generate_series(2, 10) k
            where public.tanda_abre(k) <= now() and public.tanda_abre(k) > now() - interval '7 days' loop
    insert into avisos (user_id, clave, tipo, titulo, texto, creado)
    values (uid, 'tanda-' || r.k, 'tanda', 'Nueva liberación de jugadores',
            'Se ha liberado la tanda ' || r.k || ': hay un 10 % más de jugadores a la venta. Los 3 mejores van a subasta.', r.abre)
    on conflict (user_id, clave) do nothing;
  end loop;

  -- Pujas resueltas.
  for r in select p.id, p.estado, p.importe, p.actualizada, j.nombre from pujas p join jugadores j on j.id = p.jugador_id
            where p.user_id = uid and p.estado <> 'activa' loop
    insert into avisos (user_id, clave, tipo, titulo, texto, creado)
    values (uid, 'puja-' || r.id, 'puja',
            case r.estado when 'ganada' then 'Ganaste la subasta de ' || r.nombre
                          when 'perdida' then 'Perdiste la puja por ' || r.nombre
                          else 'Subasta de ' || r.nombre || ': sin plaza' end,
            case r.estado when 'ganada' then 'Pagaste ' || public.fmt_eur(r.importe) || '. Ya está en tu plantilla, en el banquillo.'
                          when 'perdida' then 'Alguien pujó más. Los ' || public.fmt_eur(r.importe) || ' que tenías reservados vuelven a tu saldo.'
                          else 'Tu puja era la mejor, pero no tenías hueco en la plantilla. Se te devuelven los ' || public.fmt_eur(r.importe) || '.' end,
            r.actualizada)
    on conflict (user_id, clave) do nothing;
  end loop;

  -- La jornada cierra pronto y la alineación no está completa (menos de 4 titulares).
  for r in select j.n, j.cierre, (select count(*) from alineacion_efectiva a where a.user_id = uid and a.jornada = j.n and a.rol = 'titular') as tit, j.fecha
             from jornadas j where j.n >= ini and j.cierre > now() and j.cierre <= now() + interval '24 hours' loop
    if r.tit < 4 then
      insert into avisos (user_id, clave, tipo, titulo, texto)
      values (uid, case when r.cierre <= now() + interval '3 hours' then 'cierre3-' else 'cierre24-' end || r.n, 'cierre',
              'Se bloquea la alineación de la jornada ' || r.n || case when r.cierre <= now() + interval '3 hours' then ' en menos de 3 horas' else ' en menos de 24 horas' end,
              'Tu alineación tiene ' || r.tit || ' de 4 titulares. Complétala antes del bloqueo.')
      on conflict (user_id, clave) do nothing;
    end if;
  end loop;

  -- Resultados: cuando la jornada ha terminado y ya hay alguno. Si después llegan más, se corrige el aviso.
  for r in select pu.jornada, pu.puntos, pu.euros from puntos_usuario pu
            join jornadas j on j.n = pu.jornada
            where pu.user_id = uid and pu.jornada >= ini
              and now() >= ((j.fin + 1)::timestamp at time zone 'Europe/Madrid') and now() < ((j.fin + 15)::timestamp at time zone 'Europe/Madrid')
              and exists (select 1 from partidos m where m.semana = j.n and m.goles_local is not null) loop
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (uid, 'res-' || r.jornada, 'resultados', 'Resultados de la jornada ' || r.jornada,
            'Sumaste ' || r.puntos || ' puntos' || case when r.euros > 0 then ' y ganaste ' || public.fmt_eur(r.euros) || ' para fichar' else '' end || '.')
    on conflict (user_id, clave) do update set texto = excluded.texto, leido = false where avisos.texto is distinct from excluded.texto;
  end loop;
end $$;

-- Avisos de resultados de jornadas que aún no han terminado (los creó el fallo del patrocinador, ver fr_8_patrocinador.sql).
delete from public.avisos a where a.clave ~ '^res-[0-9]+$'
  and not exists (select 1 from public.jornadas j where j.n = substring(a.clave from 5)::integer and now() >= ((j.fin + 1)::timestamp at time zone 'Europe/Madrid'));
commit;
