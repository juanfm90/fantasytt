-- ============================================================
-- Tácticas de la semana: se eligen junto al entrenador (gratis, todas las veces que quieras hasta el viernes 00:00).
-- Ejecuta DESPUÉS de 28_porra.sql. Es seguro ejecutarlo varias veces.
--
--  Equilibrada (por defecto)  Cada victoria da 3 puntos, perder no resta. Es como se ha jugado hasta ahora.
--  Ofensiva                   Cada victoria da 4 puntos, pero cada derrota resta 1.
--  Defensiva                  Cada victoria da 2 puntos, pero cada partido perdido suma 0,5 (nunca pierdes puntos).
--
-- Cuentan los partidos individuales de tus titulares (y del suplente que sustituye). Los multiplicadores (capitán, Estratega)
-- se aplican solo a los puntos de las victorias, no a lo que resta o suma una derrota.
-- Con Ofensiva una mala semana puede dar puntos negativos (y dinero negativo): ese es el riesgo.
-- Los valores están en décimas en la tabla de ajustes (40 = 4 puntos) por si hay que afinarlos.
-- ============================================================

insert into public.ajustes (clave, valor) values
  ('tactica_of_vic', 40), ('tactica_of_der', 10), ('tactica_de_vic', 20), ('tactica_de_jug', 5)
on conflict (clave) do nothing;

alter table public.entrenadores_semana add column if not exists tactica text check (tactica in ('ofensiva', 'defensiva'));   -- null = equilibrada

create or replace function public.tactica_en(uid uuid, n int) returns text
language sql stable security definer set search_path = public as $$
  select e.tactica from entrenadores_semana e where e.user_id = uid and e.jornada <= n order by e.jornada desc limit 1
$$;
revoke all on function public.tactica_en(uuid, int) from public, anon, authenticated;

-- La misma fila guarda el entrenador y la táctica de cada semana; se heredan hacia delante.
create or replace view public.entrenador_ef as
select u.user_id, j.n as jornada,
       (select e.entrenador from public.entrenadores_semana e where e.user_id = u.user_id and e.jornada <= j.n order by e.jornada desc limit 1) as entrenador,
       (select e.tactica from public.entrenadores_semana e where e.user_id = u.user_id and e.jornada <= j.n order by e.jornada desc limit 1) as tactica
  from (select distinct user_id from public.entrenadores_semana) u
 cross join public.jornadas j;
revoke all on public.entrenador_ef from anon, authenticated;

-- ============ ELEGIR ENTRENADOR (ahora conserva la táctica) ============
create or replace function public.poner_entrenador(p_jornada int, p_entrenador text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); fila record; heredado text;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  if p_entrenador is not null and p_entrenador not in ('contable', 'capitan', 'ojeador', 'cantera', 'fisio', 'estratega') then
    raise exception 'Ese entrenador no existe';
  end if;
  if exists (select 1 from perfiles where id = uid and es_admin) then raise exception 'La cuenta de administrador no elige entrenador'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'El entrenador solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  perform pg_advisory_xact_lock(hashtext('entrenador' || uid::text));
  select * into fila from entrenadores_semana where user_id = uid and jornada = p_jornada;
  if found then
    if fila.entrenador is not distinct from p_entrenador then return; end if;
    if fila.cambios >= 1 then raise exception 'Ya has cambiado de entrenador esta semana: puedes volver a hacerlo la semana que viene'; end if;
    update entrenadores_semana set entrenador = p_entrenador, cambios = cambios + 1 where user_id = uid and jornada = p_jornada;
  else
    heredado := public.entrenador_en(uid, p_jornada - 1);
    if heredado is not distinct from p_entrenador then return; end if;
    insert into entrenadores_semana (user_id, jornada, entrenador, cambios, tactica)
      values (uid, p_jornada, p_entrenador, 1, public.tactica_en(uid, p_jornada - 1));
  end if;
end $$;
revoke execute on function public.poner_entrenador(int, text) from public, anon;
grant execute on function public.poner_entrenador(int, text) to authenticated;

-- ============ ELEGIR TÁCTICA (sin límite de cambios hasta el viernes 00:00) ============
create or replace function public.poner_tactica(p_jornada int, p_tactica text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); fila record;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  if p_tactica is not null and p_tactica not in ('ofensiva', 'defensiva') then raise exception 'Esa táctica no existe'; end if;
  if exists (select 1 from perfiles where id = uid and es_admin) then raise exception 'La cuenta de administrador no elige táctica'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'La táctica solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  perform pg_advisory_xact_lock(hashtext('entrenador' || uid::text));
  select * into fila from entrenadores_semana where user_id = uid and jornada = p_jornada;
  if found then
    update entrenadores_semana set tactica = p_tactica where user_id = uid and jornada = p_jornada;
  else
    if public.tactica_en(uid, p_jornada - 1) is not distinct from p_tactica then return; end if;
    insert into entrenadores_semana (user_id, jornada, entrenador, cambios, tactica)
      values (uid, p_jornada, public.entrenador_en(uid, p_jornada - 1), 0, p_tactica);
  end if;
end $$;
revoke execute on function public.poner_tactica(int, text) from public, anon;
grant execute on function public.poner_tactica(int, text) to authenticated;

-- ============ PUNTOS CON LA TÁCTICA DE CADA SEMANA ============
drop view if exists public.puntos_usuario;
drop view if exists public.puntos_base;
drop view if exists public.costes_base;
drop view if exists public.cuentan_base;
drop view if exists public.lineas_base;

create view public.lineas_base as
select a.user_id, a.jornada, a.jugador_id, a.rol, a.capitan, e.liga, e.categoria,
       coalesce(r.jugados, 0) as jug, coalesce(r.ganados, 0) as gan,
       exists (select 1 from partidos m
                where m.semana = a.jornada and j.equipo_id in (m.local, m.visitante)
                  and m.goles_local is not null and extract(isodow from m.fecha) >= 5) as equipo_jugo,
       en.entrenador as coach, en.tactica as tactica
  from alineacion_efectiva a
  join jugadores j on j.id = a.jugador_id
  join equipos e on e.id = j.equipo_id
  left join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
  left join entrenador_ef en on en.user_id = a.user_id and en.jornada = a.jornada
 where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio');
revoke all on public.lineas_base from anon, authenticated;

create view public.cuentan_base as
select l.*, exists (select 1 from semanas_rojas z where z.user_id = l.user_id and z.jornada = l.jornada) as roja
  from lineas_base l
 where l.rol = 'titular'
    or exists (select 1 from lineas_base x
                where x.user_id = l.user_id and x.jornada = l.jornada and x.liga = l.liga
                  and x.rol = 'titular' and x.equipo_jugo and x.jug = 0);
revoke all on public.cuentan_base from anon, authenticated;

-- Puntos de cada jugador = victorias x multiplicador x puntos por victoria de la táctica + derrotas x lo que suma o resta la táctica.
create view public.puntos_base as
with p as (
  select c.user_id, c.jornada, c.categoria, c.coach,
         c.gan * case when c.capitan then (case when c.coach = 'capitan' then 2.5 else 2 end)
                      when c.rol = 'reserva' and c.coach = 'estratega' then 1.5 else 1 end
              * case c.tactica when 'ofensiva' then (select valor from ajustes where clave = 'tactica_of_vic') / 10.0
                               when 'defensiva' then (select valor from ajustes where clave = 'tactica_de_vic') / 10.0
                               else (select valor from ajustes where clave = 'puntos_victoria') end
         + greatest(c.jug - c.gan, 0)
              * case c.tactica when 'ofensiva' then -(select valor from ajustes where clave = 'tactica_of_der') / 10.0
                               when 'defensiva' then (select valor from ajustes where clave = 'tactica_de_jug') / 10.0
                               else 0 end as pts
    from cuentan_base c
   where not c.roja
)
select user_id, jornada,
       round(sum(pts))::bigint as puntos,
       round(sum(pts * case when categoria = 'H' then (case when coach = 'cantera' then 75 else (select valor from ajustes where clave = 'honor_puntos_pct') end) else 100 end)
             * coalesce((select valor from ajustes where clave = 'euros_por_punto'), 0) / 100.0)::integer as euros
  from p
 group by user_id, jornada;
revoke all on public.puntos_base from anon, authenticated;

create view public.puntos_usuario as
select p.id as user_id, p.nombre, b.jornada, b.puntos, b.euros
  from puntos_base b
  join perfiles p on p.id = b.user_id
 where p.sala_id is not null and p.sala_id = public.mi_sala();
grant select on public.puntos_usuario to authenticated;

create view public.costes_base as
select u.user_id, u.jornada, u.jugador_id, u.rol,
       round(public.precio_jugador(u.jugador_id) * (select valor from ajustes where clave = 'coste_semanal_pct')
             * (case when u.coach = 'contable' then 0.5 else 1 end) / 100.0)::integer as importe
  from (
    select l.user_id, l.jornada, l.jugador_id, l.rol, l.coach
      from lineas_base l join jornadas j on j.n = l.jornada
     where l.rol = 'titular' and now() >= j.cierre and l.jornada >= (select valor from ajustes where clave = 'coste_jornada_inicio')
    union all
    select c.user_id, c.jornada, c.jugador_id, c.rol, c.coach
      from cuentan_base c join jornadas j on j.n = c.jornada
     where c.rol = 'reserva' and not c.roja and c.coach is distinct from 'fisio'
       and now() >= j.cierre and c.jornada >= (select valor from ajustes where clave = 'coste_jornada_inicio')
  ) u;
revoke all on public.costes_base from anon, authenticated;
