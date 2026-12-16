-- Un reserva por sexo: ahora puedes tener 1 reserva masculino y 1 reserva femenino por jornada
-- (antes solo 1 en total). Ejecuta DESPUÉS de 12_dinero.sql. No borra datos.
-- La puntuación no cambia: el reserva puntúa solo si un titular de su mismo sexo no juega ningún individual.

create or replace function public.comprobar_alineacion() returns trigger
language plpgsql security definer set search_path = public as $$
declare ini int; cierre_j timestamptz; cuantos int; lg text;
begin
  select valor into ini from ajustes where clave = 'jornada_inicio';
  select j.cierre into cierre_j from jornadas j where j.n = new.jornada;
  if (select sala_id from perfiles where id = new.user_id) is null then
    raise exception 'Únete a una sala con un enlace de invitación para jugar';
  end if;
  if new.jornada < ini then
    raise exception 'El juego empieza en la jornada %', ini;
  end if;
  if cierre_j is null or now() >= cierre_j then
    raise exception 'La jornada % está cerrada', new.jornada;
  end if;
  if not exists (select 1 from plantilla where user_id = new.user_id and jugador_id = new.jugador_id) then
    raise exception 'Ese jugador no está en tu plantilla';
  end if;
  select e.liga into lg from jugadores j join equipos e on e.id = j.equipo_id where j.id = new.jugador_id;
  if new.rol = 'reserva' then
    select count(*) into cuantos from alineaciones a
      join jugadores j on j.id = a.jugador_id join equipos e on e.id = j.equipo_id
     where a.user_id = new.user_id and a.jornada = new.jornada and a.rol = 'reserva' and e.liga = lg;
    if cuantos >= 1 then
      raise exception 'Ya tienes un reserva % en esta jornada', case when lg = 'F' then 'femenino' else 'masculino' end;
    end if;
  else
    select count(*) into cuantos from alineaciones
      where user_id = new.user_id and jornada = new.jornada and rol = 'titular';
    if cuantos >= 4 then raise exception 'Máximo 4 titulares por jornada'; end if;
    select count(*) into cuantos from alineaciones a
      join jugadores j on j.id = a.jugador_id join equipos e on e.id = j.equipo_id
     where a.user_id = new.user_id and a.jornada = new.jornada and a.rol = 'titular' and e.liga = lg;
    if cuantos >= 2 then
      raise exception 'Máximo 2 titulares %', case when lg = 'F' then 'femeninas' else 'masculinos' end;
    end if;
  end if;
  return new;
end $$;
