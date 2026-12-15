-- Plantilla de 10 jugadores y alineación de 4 titulares + 1 reserva por jornada.
-- Ejecuta DESPUÉS de 7_liga_femenina.sql. Borra las alineaciones actuales (eran de prueba).
--
-- Reglas:
--  * Plantilla: hasta 10 jugadores por usuario, máximo 2 del mismo equipo real.
--  * Cada jornada: 4 titulares (2 chicos y 2 chicas) y 1 reserva, todos de tu plantilla.
--    Los demás jugadores de la plantilla son el banquillo y no puntúan.
--  * El reserva puntúa solo si un titular de su mismo sexo no juega ningún individual
--    en una jornada cuyo encuentro ya se ha disputado. Sustituye a uno solo.

-- ============ AJUSTES ============
insert into public.ajustes (clave, valor) values ('max_plantilla', 10) on conflict (clave) do nothing;
update public.ajustes set valor = 5 where clave = 'max_jugadores';

-- ============ TABLAS ============
delete from public.alineaciones;

create table if not exists public.plantilla (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jugador_id text not null references public.jugadores(id),
  creado timestamptz not null default now(),
  primary key (user_id, jugador_id)
);

alter table public.alineaciones add column if not exists rol text not null default 'titular';
alter table public.alineaciones drop constraint if exists alineaciones_rol_check;
alter table public.alineaciones add constraint alineaciones_rol_check check (rol in ('titular', 'reserva'));

-- ============ SEGURIDAD ============
alter table public.plantilla enable row level security;
drop policy if exists "leer mi plantilla" on public.plantilla;
create policy "leer mi plantilla" on public.plantilla for select to authenticated using (user_id = auth.uid());
drop policy if exists "fichar en mi plantilla" on public.plantilla;
create policy "fichar en mi plantilla" on public.plantilla for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "quitar de mi plantilla" on public.plantilla;
create policy "quitar de mi plantilla" on public.plantilla for delete to authenticated using (user_id = auth.uid());
revoke all on public.plantilla from anon, authenticated;
grant select, insert, delete on public.plantilla to authenticated;

-- ============ REGLAS DE LA PLANTILLA ============
create or replace function public.comprobar_plantilla() returns trigger
language plpgsql security definer set search_path = public as $$
declare maxp int; maxe int; cuantos int; mismo int; eq text;
begin
  select valor into maxp from ajustes where clave = 'max_plantilla';
  select valor into maxe from ajustes where clave = 'max_por_equipo';
  if (select sala_id from perfiles where id = new.user_id) is null then
    raise exception 'Únete a una sala con un enlace de invitación para jugar';
  end if;
  select count(*) into cuantos from plantilla where user_id = new.user_id;
  if cuantos >= maxp then
    raise exception 'La plantilla admite como máximo % jugadores', maxp;
  end if;
  select equipo_id into eq from jugadores where id = new.jugador_id;
  select count(*) into mismo from plantilla p join jugadores j on j.id = p.jugador_id
    where p.user_id = new.user_id and j.equipo_id = eq;
  if mismo >= maxe then
    raise exception 'Máximo % jugadores del mismo equipo en tu plantilla', maxe;
  end if;
  return new;
end $$;
drop trigger if exists t_comprobar_plantilla on public.plantilla;
create trigger t_comprobar_plantilla before insert on public.plantilla
  for each row execute function public.comprobar_plantilla();

-- Al quitar a alguien de la plantilla desaparece de las alineaciones aún abiertas.
-- Las jornadas ya cerradas conservan su historial.
create or replace function public.limpiar_plantilla() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from alineaciones a
   using jornadas j
   where a.user_id = old.user_id and a.jugador_id = old.jugador_id
     and j.n = a.jornada and now() < j.cierre;
  return old;
end $$;
drop trigger if exists t_limpiar_plantilla on public.plantilla;
create trigger t_limpiar_plantilla before delete on public.plantilla
  for each row execute function public.limpiar_plantilla();

-- ============ REGLAS DE LA ALINEACIÓN ============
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
  if new.rol = 'reserva' then
    select count(*) into cuantos from alineaciones
      where user_id = new.user_id and jornada = new.jornada and rol = 'reserva';
    if cuantos >= 1 then raise exception 'Ya tienes un reserva en esta jornada'; end if;
  else
    select count(*) into cuantos from alineaciones
      where user_id = new.user_id and jornada = new.jornada and rol = 'titular';
    if cuantos >= 4 then raise exception 'Máximo 4 titulares por jornada'; end if;
    select e.liga into lg from jugadores j join equipos e on e.id = j.equipo_id where j.id = new.jugador_id;
    select count(*) into cuantos from alineaciones a
      join jugadores j on j.id = a.jugador_id join equipos e on e.id = j.equipo_id
     where a.user_id = new.user_id and a.jornada = new.jornada and a.rol = 'titular' and e.liga = lg;
    if cuantos >= 2 then
      raise exception 'Máximo 2 titulares %', case when lg = 'F' then 'femeninas' else 'masculinos' end;
    end if;
  end if;
  return new;
end $$;

-- ============ PUNTOS ============
create or replace view public.puntos_usuario as
with l as (
  select a.user_id, a.jornada, a.jugador_id, a.rol, e.liga,
         coalesce(r.jugados, 0) as jug, coalesce(r.ganados, 0) as gan,
         exists (select 1 from partidos m
                  where m.jornada = a.jornada and j.equipo_id in (m.local, m.visitante)
                    and m.goles_local is not null) as equipo_jugo
    from alineaciones a
    join jugadores j on j.id = a.jugador_id
    join equipos e on e.id = j.equipo_id
    left join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
   where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio')
),
ausencias as (
  select distinct user_id, jornada, liga from l where rol = 'titular' and equipo_jugo and jug = 0
)
select p.id as user_id, p.nombre, l.jornada,
       sum(l.gan) filter (where l.rol = 'titular'
                          or exists (select 1 from ausencias x
                                      where x.user_id = l.user_id and x.jornada = l.jornada and x.liga = l.liga))
         * (select valor from ajustes where clave = 'puntos_victoria') as puntos
  from l
  join perfiles p on p.id = l.user_id
 where p.sala_id is not null and p.sala_id = public.mi_sala()
 group by p.id, p.nombre, l.jornada;
