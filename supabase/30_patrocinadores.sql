-- ============================================================
-- Patrocinadores: ingresos extra en euros que eliges (gratis) y que se arrastran de una semana a otra.
-- Ejecuta DESPUÉS de 29_tacticas.sql. Es seguro ejecutarlo varias veces.
--
--  Banco Ibérico          4.000 € fijos cada semana, pase lo que pase.
--  Sportline              1.500 € por cada victoria de tus jugadores que puntúan.
--  Mutua Aegis            1.500 € por cada partido que pierdan (compensa el riesgo de la táctica Ofensiva).
--  Supermercados Alcor    2.000 € por cada jugador de División de Honor que juegue (compensa que Honor da la mitad de dinero).
--  Inmobiliaria Valdés    el 2 % del precio de tus titulares (premia las plantillas con estrellas).
--
-- Un único cambio por semana, de lunes a viernes (00:00). Como el dinero de los puntos, solo se cobra con alineación
-- y no se cobra en una semana roja. Los importes están en la tabla de ajustes (pat_valdes en décimas de %: 20 = 2 %).
-- ============================================================

insert into public.ajustes (clave, valor) values
  ('pat_banco', 4000), ('pat_sportline', 1500), ('pat_aegis', 1500), ('pat_alcor', 2000), ('pat_valdes', 20)
on conflict (clave) do nothing;

create table if not exists public.patrocinio_semana (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jornada int not null references public.jornadas(n),
  patrocinador text check (patrocinador in ('banco', 'sportline', 'aegis', 'alcor', 'valdes')),   -- null = sin patrocinador
  cambios int not null default 1,
  primary key (user_id, jornada)
);
alter table public.patrocinio_semana enable row level security;
drop policy if exists "leer patrocinio" on public.patrocinio_semana;
create policy "leer patrocinio" on public.patrocinio_semana for select to authenticated
  using (user_id = auth.uid() or now() >= (select j.cierre from public.jornadas j where j.n = jornada));
revoke all on public.patrocinio_semana from anon, authenticated;
grant select on public.patrocinio_semana to authenticated;

create or replace function public.patrocinador_en(uid uuid, n int) returns text
language sql stable security definer set search_path = public as $$
  select e.patrocinador from patrocinio_semana e where e.user_id = uid and e.jornada <= n order by e.jornada desc limit 1
$$;
revoke all on function public.patrocinador_en(uuid, int) from public, anon, authenticated;

create or replace view public.patrocinador_ef as
select u.user_id, j.n as jornada,
       (select e.patrocinador from public.patrocinio_semana e where e.user_id = u.user_id and e.jornada <= j.n order by e.jornada desc limit 1) as patrocinador
  from (select distinct user_id from public.patrocinio_semana) u
 cross join public.jornadas j;
revoke all on public.patrocinador_ef from anon, authenticated;

create or replace function public.poner_patrocinador(p_jornada int, p_patrocinador text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); fila record;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  if p_patrocinador is not null and p_patrocinador not in ('banco', 'sportline', 'aegis', 'alcor', 'valdes') then
    raise exception 'Ese patrocinador no existe';
  end if;
  if exists (select 1 from perfiles where id = uid and es_admin) then raise exception 'La cuenta de administrador no elige patrocinador'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'El patrocinador solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  perform pg_advisory_xact_lock(hashtext('patrocinio' || uid::text));
  select * into fila from patrocinio_semana where user_id = uid and jornada = p_jornada;
  if found then
    if fila.patrocinador is not distinct from p_patrocinador then return; end if;
    if fila.cambios >= 1 then raise exception 'Ya has cambiado de patrocinador esta semana: puedes volver a hacerlo la semana que viene'; end if;
    update patrocinio_semana set patrocinador = p_patrocinador, cambios = cambios + 1 where user_id = uid and jornada = p_jornada;
  else
    if public.patrocinador_en(uid, p_jornada - 1) is not distinct from p_patrocinador then return; end if;
    insert into patrocinio_semana (user_id, jornada, patrocinador, cambios) values (uid, p_jornada, p_patrocinador, 1);
  end if;
end $$;
revoke execute on function public.poner_patrocinador(int, text) from public, anon;
grant execute on function public.poner_patrocinador(int, text) to authenticated;

-- ============ DINERO DE LOS PATROCINADORES (dentro del dinero de cada semana) ============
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
       en.entrenador as coach, en.tactica as tactica, pa.patrocinador as patro, public.precio_jugador(a.jugador_id) as precio
  from alineacion_efectiva a
  join jugadores j on j.id = a.jugador_id
  join equipos e on e.id = j.equipo_id
  left join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
  left join entrenador_ef en on en.user_id = a.user_id and en.jornada = a.jornada
  left join patrocinador_ef pa on pa.user_id = a.user_id and pa.jornada = a.jornada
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
  select c.user_id, c.jornada, c.categoria, c.coach, c.rol, c.gan, c.jug, c.patro, c.precio,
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
             * coalesce((select valor from ajustes where clave = 'euros_por_punto'), 0) / 100.0)::integer
       + coalesce(case max(patro)
           when 'banco' then (select valor from ajustes where clave = 'pat_banco')
           when 'sportline' then sum(gan) * (select valor from ajustes where clave = 'pat_sportline')
           when 'aegis' then sum(greatest(jug - gan, 0)) * (select valor from ajustes where clave = 'pat_aegis')
           when 'alcor' then count(*) filter (where categoria = 'H' and jug > 0) * (select valor from ajustes where clave = 'pat_alcor')
           when 'valdes' then round(coalesce(sum(precio) filter (where rol = 'titular'), 0) * (select valor from ajustes where clave = 'pat_valdes') / 1000.0)
         end, 0)::integer as euros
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
