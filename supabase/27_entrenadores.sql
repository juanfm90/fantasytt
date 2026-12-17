-- ============================================================
-- Entrenadores: un hueco más en tu equipo con un bonus pasivo.
-- Ejecuta DESPUÉS de 26_actividad.sql. Es seguro ejecutarlo varias veces.
--
--  contable   El Contable         Coste de convocatoria al 50 % (del 1 % al 0,5 %).
--  capitan    El Capitán de Hierro El capitán da x2,5 puntos al ganar (en lugar de x2).
--  ojeador    El Ojeador          Al vender al banco cobras el 60 % en lugar del 50 %.
--  cantera    El Cantera          División de Honor da un 25 % más de dinero: el 75 % en lugar del 50 %.
--  fisio      El Fisio            El suplente que sustituye no tiene costes de convocatoria.
--  estratega  El Estratega        El suplente que sustituye puntúa x1,5 en caso de jugar.
--
-- Reglas:
--  * Se elige (o se quita) entre el lunes 00:00 y el viernes 00:00, igual que la alineación, y se arrastra a las semanas siguientes.
--  * Solo se puede cambiar una vez por semana (así no vale ponerse El Ojeador, vender y quitárselo).
--  * Los efectos de puntos y costes usan el entrenador de cada semana. El Ojeador usa el de la semana en curso.
-- ============================================================

create table if not exists public.entrenadores_semana (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jornada int not null references public.jornadas(n),
  entrenador text check (entrenador in ('contable', 'capitan', 'ojeador', 'cantera', 'fisio', 'estratega')),   -- null = sin entrenador
  cambios int not null default 1,
  primary key (user_id, jornada)
);
alter table public.entrenadores_semana enable row level security;
drop policy if exists "leer entrenadores" on public.entrenadores_semana;
-- El tuyo siempre; el de los demás cuando la semana ya se ha bloqueado (igual que sus alineaciones).
create policy "leer entrenadores" on public.entrenadores_semana for select to authenticated
  using (user_id = auth.uid() or now() >= (select j.cierre from public.jornadas j where j.n = jornada));
revoke all on public.entrenadores_semana from anon, authenticated;
grant select on public.entrenadores_semana to authenticated;

-- Entrenador de un usuario en una semana: el último que eligió hasta esa semana (se hereda).
create or replace function public.entrenador_en(uid uuid, n int) returns text
language sql stable security definer set search_path = public as $$
  select e.entrenador from entrenadores_semana e where e.user_id = uid and e.jornada <= n order by e.jornada desc limit 1
$$;
revoke all on function public.entrenador_en(uuid, int) from public, anon, authenticated;

create or replace view public.entrenador_ef as
select u.user_id, j.n as jornada,
       (select e.entrenador from public.entrenadores_semana e where e.user_id = u.user_id and e.jornada <= j.n order by e.jornada desc limit 1) as entrenador
  from (select distinct user_id from public.entrenadores_semana) u
 cross join public.jornadas j;
revoke all on public.entrenador_ef from anon, authenticated;

-- ============ ELEGIR ENTRENADOR ============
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
    insert into entrenadores_semana (user_id, jornada, entrenador, cambios) values (uid, p_jornada, p_entrenador, 1);
  end if;
end $$;
revoke execute on function public.poner_entrenador(int, text) from public, anon;
grant execute on function public.poner_entrenador(int, text) to authenticated;

-- ============ VENTA AL BANCO: El Ojeador cobra el 60 % ============
-- Usa el entrenador de la semana en curso (la primera que todavía no se ha bloqueado).
create or replace function public.cobro_venta(uid uuid, pagado integer) returns integer
language sql stable security definer set search_path = public as $$
  select case when public.entrenador_en(uid, (select min(n) from jornadas
                                                where n >= (select valor from ajustes where clave = 'jornada_inicio') and now() < cierre)) = 'ojeador'
              then pagado * 60 / 100 else pagado / 2 end
$$;
revoke all on function public.cobro_venta(uuid, integer) from public, anon, authenticated;

create or replace function public.cobrar_venta() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if current_setting('fantasy.traspaso', true) = '1' then return old; end if;
  if exists (select 1 from perfiles where id = old.user_id) then   -- no apuntar ventas al borrar un usuario
    insert into ventas (user_id, jugador_id, perdida) values (old.user_id, old.jugador_id, old.precio_pagado - public.cobro_venta(old.user_id, old.precio_pagado));
  end if;
  return old;
end $$;

-- Lo que se apunta en la actividad de la sala es lo que cobró.
create or replace function public.apuntar_venta() returns trigger
language plpgsql security definer set search_path = public as $$
declare sala uuid; adm boolean;
begin
  if current_setting('fantasy.traspaso', true) = '1' then return old; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = old.user_id;
  if sala is null or coalesce(adm, false) then return old; end if;
  perform public.limpiar_actividad();
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe)
  values (sala, old.user_id, 'venta', old.jugador_id, public.cobro_venta(old.user_id, old.precio_pagado));
  return old;
end $$;

-- ============ PUNTOS Y COSTES CON EL ENTRENADOR DE CADA SEMANA ============
-- Las vistas se rehacen porque ganan una columna (coach) y no se puede añadir en medio.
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
       en.entrenador as coach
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

-- Multiplicador de cada jugador: capitán x2 (x2,5 con El Capitán de Hierro); suplente que sustituye x1,5 con El Estratega.
-- Dinero de Honor: el % de ajustes (50) o el 75 % con El Cantera.
create view public.puntos_base as
select c.user_id, c.jornada,
       round(sum(c.gan * case when c.capitan then (case when c.coach = 'capitan' then 2.5 else 2 end)
                              when c.rol = 'reserva' and c.coach = 'estratega' then 1.5 else 1 end)
             * (select valor from ajustes where clave = 'puntos_victoria'))::bigint as puntos,
       round(sum(c.gan * case when c.capitan then (case when c.coach = 'capitan' then 2.5 else 2 end)
                              when c.rol = 'reserva' and c.coach = 'estratega' then 1.5 else 1 end
                       * case when c.categoria = 'H' then (case when c.coach = 'cantera' then 75 else (select valor from ajustes where clave = 'honor_puntos_pct') end) else 100 end)
             * (select valor from ajustes where clave = 'puntos_victoria')
             * coalesce((select valor from ajustes where clave = 'euros_por_punto'), 0) / 100.0)::integer as euros
  from cuentan_base c
 where not c.roja
 group by c.user_id, c.jornada;
revoke all on public.puntos_base from anon, authenticated;

create view public.puntos_usuario as
select p.id as user_id, p.nombre, b.jornada, b.puntos, b.euros
  from puntos_base b
  join perfiles p on p.id = b.user_id
 where p.sala_id is not null and p.sala_id = public.mi_sala();
grant select on public.puntos_usuario to authenticated;

-- Costes: El Contable paga la mitad; con El Fisio el suplente que sustituye no cuesta.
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
