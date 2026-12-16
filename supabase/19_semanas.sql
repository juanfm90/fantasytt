-- ============================================================
--  19. Jornadas = semanas (lunes a domingo). Solo puntúan los partidos de viernes a domingo.
--
--  Reglas nuevas:
--   · Una jornada del juego es una semana de lunes a domingo. Todas las ligas coinciden siempre.
--   · La alineación se puede cambiar hasta el viernes a las 00:00 (hora de Madrid). Se bloquea de viernes a domingo.
--   · Solo puntúan los partidos jugados de viernes a domingo. Los de lunes a jueves (aplazados o sueltos) no dan puntos
--     pero SÍ cuentan en las estadísticas del jugador (jugados, ganados, valoración): columnas nuevas jug_ap / gan_ap.
--   · La jornada 8 pasa a ser la semana del 14 al 20 de diciembre (se bloquea el viernes 18 a las 00:00).
--     Los partidos del 7 al 13 de diciembre (incluida la J8 de Superdivisión del 11) quedan en la jornada 7, previa al juego.
--   · Mercado: la tanda k se libera / cierra con la jornada 8+k-1, y las subastas cierran el martes a las 00:00
--     (2 días tras el domingo) para dar tiempo a cargar los resultados del fin de semana. Las subastas YA abiertas
--     (tanda 1) conservan su fecha de cierre.
--
--  ATENCIÓN: borra las alineaciones de las jornadas 9 en adelante (eran de las semanas largas antiguas) y los
--  resultados de la jornada 8 en adelante. Después, lanza el workflow "Actualizar resultados" con jornadas "7 8"
--  (sin categoría, todas) para volver a cargarlos.
--  Ejecútalo entero en el SQL Editor, después de 18_traspasos.sql. La parte que borra solo se ejecuta la primera vez.
-- ============================================================

-- ============ ESTADÍSTICAS DE PARTIDOS FUERA DE FRANJA ============
alter table public.resultados add column if not exists jug_ap integer not null default 0;
alter table public.resultados add column if not exists gan_ap integer not null default 0;

-- ============ JORNADAS SEMANALES ============
do $$
begin
  if (select fecha from public.jornadas where n = 9) is distinct from date '2026-12-25' then
    delete from public.alineaciones where jornada >= 9;
    delete from public.resultados  where jornada >= 8;
    delete from public.jornadas    where n >= 9;
    update public.jornadas set fin = date '2026-12-13' where n = 7;
    update public.jornadas set fecha = date '2026-12-18', cierre = (timestamp '2026-12-18 00:00' at time zone 'Europe/Madrid'), fin = date '2026-12-20' where n = 8;
    -- J9 en adelante: un viernes cada 7 días (fecha = viernes, cierre = viernes 00:00, fin = domingo) hasta finales de junio.
    insert into public.jornadas (n, fecha, cierre, fin)
    select 8 + k, d, (d::timestamp at time zone 'Europe/Madrid'), d + 2
      from generate_series(1, 27) k, lateral (select (date '2026-12-18' + 7 * k) as d) x;
  end if;
end $$;

-- Cada partido cuenta en la jornada (semana) de su fecha.
update public.partidos set semana = public.semana_de(fecha) where fecha >= date '2026-12-07';

-- ============ MERCADO: LAS SUBASTAS CIERRAN EL MARTES A LAS 00:00 ============
create or replace function public.tanda_cierra(k integer) returns timestamptz
language sql stable set search_path = public as $$
  select ((fin + 2)::timestamp at time zone 'Europe/Madrid')
    from jornadas where n = (select valor from ajustes where clave = 'liberacion_inicio') + k - 1
$$;

-- ============ VALORACIÓN: CUENTAN TODOS LOS PARTIDOS ============
create or replace function public.fijar_valoraciones() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  with st as (
    select j.id, e.categoria as cat, coalesce(sum(r.jugados + r.jug_ap), 0) as jug, coalesce(sum(r.ganados + r.gan_ap), 0) as gan
    from jugadores j join equipos e on e.id = j.equipo_id left join resultados r on r.jugador_id = j.id group by j.id, e.categoria),
  g as (select cat, case when sum(jug) > 0 then sum(gan)::numeric / sum(jug) else 0.5 end as mu from st group by cat),
  raw as (select st.id, st.cat, (st.gan + 8 * g.mu) / (st.jug + 8) as r from st join g on g.cat = st.cat),
  mm as (select cat, min(r) as lo, max(r) as hi from raw group by cat)
  update jugadores j
     set valoracion = case when mm.hi > mm.lo then round(100 * (raw.r - mm.lo) / (mm.hi - mm.lo)) else 50 end
    from raw join mm on mm.cat = raw.cat
   where raw.id = j.id and j.valoracion is null;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.fijar_valoraciones() from public, anon, authenticated;

-- ============ PUNTOS: SOLO PARTIDOS DE VIERNES A DOMINGO ============
-- Igual que antes; la única diferencia: para saber si el equipo de un titular "jugó" (y por tanto si entra su reserva)
-- solo se miran los partidos de viernes a domingo (isodow 5, 6 y 7).
create or replace view public.puntos_usuario as
with l as (
  select a.user_id, a.jornada, a.jugador_id, a.rol, a.capitan, e.liga, e.categoria,
         coalesce(r.jugados, 0) as jug, coalesce(r.ganados, 0) as gan,
         exists (select 1 from partidos m
                  where m.semana = a.jornada and j.equipo_id in (m.local, m.visitante)
                    and m.goles_local is not null and extract(isodow from m.fecha) >= 5) as equipo_jugo
    from alineaciones a
    join jugadores j on j.id = a.jugador_id
    join equipos e on e.id = j.equipo_id
    left join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
   where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio')
),
ausencias as (
  select distinct user_id, jornada, liga from l where rol = 'titular' and equipo_jugo and jug = 0
),
c as (
  select l.user_id, l.jornada, l.categoria, l.gan * case when l.capitan then 2 else 1 end as g
    from l
   where l.rol = 'titular'
      or exists (select 1 from ausencias x where x.user_id = l.user_id and x.jornada = l.jornada and x.liga = l.liga)
)
select p.id as user_id, p.nombre, c.jornada,
       sum(c.g) * (select valor from ajustes where clave = 'puntos_victoria') as puntos,
       round(sum(c.g * case when c.categoria = 'H' then (select valor from ajustes where clave = 'honor_puntos_pct') else 100 end)
             * (select valor from ajustes where clave = 'puntos_victoria')
             * coalesce((select valor from ajustes where clave = 'euros_por_punto'), 0) / 100.0)::integer as euros
  from c
  join perfiles p on p.id = c.user_id
 where p.sala_id is not null and p.sala_id = public.mi_sala()
 group by p.id, p.nombre, c.jornada;
grant select on public.puntos_usuario to authenticated;
