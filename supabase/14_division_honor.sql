-- División de Honor (3 grupos masculinos y 3 femeninos) y calendario por fin de semana.
-- Ejecuta DESPUÉS de 12_dinero.sql y 13_reservas_por_sexo.sql. Se puede repetir sin problema.
--
-- QUÉ CAMBIA
--  * equipos: nuevas columnas categoria ('S' Superdivisión, 'H' Honor) y grupo. 'liga' sigue siendo el sexo ('M'/'F').
--  * Las jornadas del juego pasan a ser SEMANAS (un fin de semana de partidos de cualquier liga).
--    Las jornadas 1 a 9 se quedan como están; de la 10 a la 22 se rehacen (la Superdivisión tiene 18 jornadas y la Honor 22).
--    Se BORRAN las alineaciones ya puestas para jornadas 10 o posteriores (cambian de fecha).
--  * partidos.semana: jornada del juego a la que cuenta cada partido (partidos.jornada sigue siendo la de su liga).
--  * Honor: el precio de los jugadores y el dinero por punto son la MITAD (ajustes honor_precio_pct y honor_puntos_pct).
--  * La valoración 0-100 se calcula con una escala propia para cada categoría.

-- ============ EQUIPOS ============
alter table public.equipos add column if not exists categoria text not null default 'S' check (categoria in ('S','H'));
alter table public.equipos add column if not exists grupo smallint;

insert into public.equipos (id, corto, nombre, liga, categoria, grupo) values
('hm1-fuencarral', 'Fuencarral', 'Fuencarral TM', 'M', 'H', 1),
('hm1-oroso', 'Oroso', 'Oroso TM Peluquería Tije', 'M', 'H', 1),
('hm1-one-vision-parla', 'One Vision Parla', 'One Vision Parla', 'M', 'H', 1),
('hm1-ubu-burgos', 'UBU Burgos', 'UBU TPF Burgos', 'M', 'H', 1),
('hm1-madrid-capital', 'Madrid Capital', 'Madrid Capital TM', 'M', 'H', 1),
('hm1-xfitness-drago', 'XFitness Drago', 'XFitness Drago-TT Sanse', 'M', 'H', 1),
('hm1-torrelavega', 'Torrelavega', 'ETM Torrelavega La Finca', 'M', 'H', 1),
('hm1-madrid-ctm', 'Madrid CTM', 'Madrid C.T.M.', 'M', 'H', 1),
('hm1-arteal', 'Arteal', 'Arteal', 'M', 'H', 1),
('hm1-vention-coslada', 'Vention Coslada', 'Vention Coslada', 'M', 'H', 1),
('hm1-progreso-mostoles', 'Progreso Móstoles', 'Progreso Móstoles Colegio Virgen de Europa', 'M', 'H', 1),
('hm1-visit-pontevedra', 'Visit Pontevedra', 'Visit Pontevedra', 'M', 'H', 1),
('hm2-l-escala', 'L''Escala', 'C.T.T C.E.R. L''Escala', 'M', 'H', 2),
('hm2-sant-cugat', 'Sant Cugat', 'UE Sant Cugat', 'M', 'H', 2),
('hm2-l-hospitalet', 'L''Hospitalet', 'CTT L''Hospitalet', 'M', 'H', 2),
('hm2-sosmatic-badalona', 'Sosmatic Badalona', 'Sosmatic Badalona', 'M', 'H', 2),
('hm2-mataro', 'Mataró', 'Centre Natació Mataró', 'M', 'H', 2),
('hm2-tramuntana-figueres', 'Tramuntana Figueres', 'Tramuntana Figueres', 'M', 'H', 2),
('hm2-palma-tennis-taula', 'Palma Tennis Taula', 'Club Palma Tennis Taula', 'M', 'H', 2),
('hm2-girbau-vic', 'Girbau Vic', 'Girbau Vic', 'M', 'H', 2),
('hm2-daruma', 'Daruma', 'Daruma Lluïsos de Gràcia', 'M', 'H', 2),
('hm2-xaloc-olesa', 'Xaloc Olesa', 'Blanxart Xaloc Olesa', 'M', 'H', 2),
('hm2-natacio-sabadell', 'Natació Sabadell', 'Club Natació Sabadell', 'M', 'H', 2),
('hm3-el-palmar', 'El Palmar', 'Club Círculo Cultural El Palmar', 'M', 'H', 3),
('hm3-temesa-ciudad-real', 'Temesa Ciudad Real', 'Lezama Demoliciones Temesa C.Real', 'M', 'H', 3),
('hm3-alcala', 'Alcalá', 'CTM Alcalá Impormalia', 'M', 'H', 3),
('hm3-novacartama', 'Novacartama', 'Novacartama TM', 'M', 'H', 3),
('hm3-pomares-elche', 'Pomares Elche', 'Francisco R. Pomares S.L. Elche', 'M', 'H', 3),
('hm3-tecnigen-linares', 'Tecnigen Linares', 'Tecnigen Linares', 'M', 'H', 3),
('hm3-sevilla-tm-city', 'Sevilla TM City', 'Sevilla Tenis de Mesa City', 'M', 'H', 3),
('hm3-vegas-del-genil', 'Vegas del Genil', 'CTM Vegas del Genil', 'M', 'H', 3),
('hm3-don-benito', 'Don Benito', 'Inspro Don Benito', 'M', 'H', 3),
('hm3-almendralejo', 'Almendralejo', 'Extremadura TM Almendralejo', 'M', 'H', 3),
('hm3-tabor-anavingo', 'Tabor Añavingo', 'CTM Tabor Añavingo', 'M', 'H', 3),
('hm3-talavera', 'Talavera', 'Cover-Raybe TM Talavera', 'M', 'H', 3),
('hf1-alcobendas', 'Alcobendas', 'Murprotec - Alcobendas TM', 'F', 'H', 1),
('hf1-illas-cies', 'Illas Cíes', 'Illas Cíes Tenis de Mesa', 'F', 'H', 1),
('hf1-collado-mediano', 'Collado Mediano', 'A.D. Collado Mediano', 'F', 'H', 1),
('hf1-luarca', 'Luarca', 'Luarca Tenis de Mesa', 'F', 'H', 1),
('hf1-la-atalaya', 'La Atalaya', 'La Atalaya Gijón TM', 'F', 'H', 1),
('hf1-irun-leka-enea', 'Irun Leka Enea', 'Irun Leka Enea CETD Sonia Etxazarreta', 'F', 'H', 1),
('hf1-ubu-teran', 'UBU Terán', 'UBU RM Terán Burgos', 'F', 'H', 1),
('hf1-naron', 'Narón', 'Cidade de Narón', 'F', 'H', 1),
('hf1-pontevedra', 'Pontevedra', 'Pontevedra T.M.', 'F', 'H', 1),
('hf1-san-amaro', 'San Amaro', 'Club del Mar de San Amaro', 'F', 'H', 1),
('hf2-l-hospitalet', 'L''Hospitalet', 'CTT L''Hospitalet', 'F', 'H', 2),
('hf2-ripollet', 'Ripollet', 'Autoescola Tatchepol Ripollet', 'F', 'H', 2),
('hf2-santa-eularia', 'Santa Eulària', 'Covicsa-CTT Santa Eulària', 'F', 'H', 2),
('hf2-falcons-sabadell', 'Falcons Sabadell', 'Falcons Sabadell - Smatsa Agora Grup', 'F', 'H', 2),
('hf2-xabia', 'Xàbia', 'CTT JL Pascual Xàbia', 'F', 'H', 2),
('hf2-sosmatic-badalona', 'Sosmatic Badalona', 'Sosmatic Badalona', 'F', 'H', 2),
('hf2-sant-cugat', 'Sant Cugat', 'UE Sant Cugat', 'F', 'H', 2),
('hf2-tramuntana-figueres', 'Tramuntana Figueres', 'CTT Tramuntana Figueres', 'F', 'H', 2),
('hf2-miro-ganxets', 'Miró Ganxets', 'Miró Ganxets', 'F', 'H', 2),
('hf2-els-amics', 'Els Amics', 'CTT Els Amics Terrassa', 'F', 'H', 2),
('hf3-tabor-arafo', 'Tabor-Arafo', 'Tabor-Arafo Somosidentidad', 'F', 'H', 3),
('hf3-museo-almendra', 'Museo Almendra', 'Museo de la Almendra Francisco Morales', 'F', 'H', 3),
('hf3-tecnigen-linares', 'Tecnigen Linares', 'Tecnigen Linares', 'F', 'H', 3),
('hf3-tigertruck', 'Tigertruck', 'Tigertruck Novacartama TM', 'F', 'H', 3),
('hf3-cartagena', 'Cartagena', 'Cartagena Féminas', 'F', 'H', 3),
('hf3-rivas', 'Rivas', 'C.D.T.M. Rivas', 'F', 'H', 3),
('hf3-vr-arena', 'VR Arena', 'VR Arena Linares', 'F', 'H', 3),
('hf3-madrid-ctm', 'Madrid CTM', 'Madrid C.T.M.', 'F', 'H', 3),
('hf3-jerez', 'Jerez', 'C.T.M. Jerez', 'F', 'H', 3),
('hf3-tarancon', 'Tarancón', 'MK Strategy Tenis de Mesa Tarancón', 'F', 'H', 3)
on conflict (id) do update set corto = excluded.corto, nombre = excluded.nombre, liga = excluded.liga, categoria = 'H', grupo = excluded.grupo;

-- ============ JORNADAS = SEMANAS ============
-- 'fin' es el último día (incluido) de la jornada; un partido cuenta en la primera jornada cuyo 'fin' sea >= su fecha.
-- 'cierre' es el primer día con partidos de esa semana (00:00, hora de Madrid), como hasta ahora.
alter table public.jornadas add column if not exists fin date;
update public.jornadas j set fin = v.fin::date
  from (values (1,'2026-10-11'),(2,'2026-10-25'),(3,'2026-10-31'),(4,'2026-11-01'),(5,'2026-11-15'),(6,'2026-11-22'),(7,'2026-12-10'),
               (8,'2027-01-06'),(9,'2027-01-10')) as v(n, fin)
 where j.n = v.n;

delete from public.alineaciones where jornada >= 10;
delete from public.resultados  where jornada >= 10;
delete from public.jornadas    where n >= 10;
insert into public.jornadas (n, fecha, cierre, fin)
select n, f::date, (f::timestamp at time zone 'Europe/Madrid'), fin::date from (values
  (10, '2027-01-16', '2027-01-17'),
  (11, '2027-01-22', '2027-01-24'),
  (12, '2027-01-28', '2027-01-31'),
  (13, '2027-02-20', '2027-02-21'),
  (14, '2027-02-26', '2027-02-28'),
  (15, '2027-03-06', '2027-03-07'),
  (16, '2027-03-12', '2027-03-14'),
  (17, '2027-04-02', '2027-04-04'),
  (18, '2027-04-10', '2027-04-11'),
  (19, '2027-04-16', '2027-04-18'),
  (20, '2027-04-23', '2027-04-25'),
  (21, '2027-05-01', '2027-05-02'),
  (22, '2027-05-07', '2027-06-30')
) as t(n, f, fin);

create or replace function public.semana_de(f date) returns integer
language sql stable set search_path = public as $$
  select min(n) from jornadas where fin >= f
$$;

-- ============ PARTIDOS: A QUÉ JORNADA DEL JUEGO CUENTA CADA UNO ============
alter table public.partidos add column if not exists semana integer;
-- Superdivisión: las jornadas anteriores a 8 cuentan en su propia jornada; desde la 8, según la fecha.
update public.partidos p set semana = case when p.jornada < 8 then p.jornada else public.semana_de(p.fecha) end
 where p.semana is null or p.jornada >= 8;
create or replace function public.rellenar_semana() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.semana is null then new.semana := public.semana_de(new.fecha); end if;
  return new;
end $$;
drop trigger if exists t_rellenar_semana on public.partidos;
create trigger t_rellenar_semana before insert on public.partidos for each row execute function public.rellenar_semana();

-- ============ VALORACIÓN: UNA ESCALA POR CATEGORÍA ============
-- Misma fórmula de siempre (% de victorias suavizado con 8 partidos "medios", entre el peor=0 y el mejor=100),
-- pero Superdivisión y Honor se escalan por separado. Solo rellena los que no tienen valoración.
create or replace function public.fijar_valoraciones() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  with st as (
    select j.id, e.categoria as cat, coalesce(sum(r.jugados), 0) as jug, coalesce(sum(r.ganados), 0) as gan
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

-- ============ PRECIO Y DINERO DE HONOR (LA MITAD) ============
insert into public.ajustes (clave, valor) values ('honor_precio_pct', 50), ('honor_puntos_pct', 50)
on conflict (clave) do nothing;

create or replace function public.precio_jugador(pid text) returns integer
language plpgsql stable set search_path = public as $$
declare v integer; cat text; base integer;
begin
  select j.valoracion, e.categoria into v, cat from jugadores j join equipos e on e.id = j.equipo_id where j.id = pid;
  base := public.precio_de(coalesce(v, 0));
  if cat = 'H' then
    return (round(base * (select valor from ajustes where clave = 'honor_precio_pct') / 100.0 / 100.0) * 100)::integer;
  end if;
  return base;
end $$;

create or replace function public.pagar_fichaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare precio integer; s integer;
begin
  perform pg_advisory_xact_lock(hashtext(new.user_id::text));   -- evita gastar dos veces el mismo dinero
  if (select valoracion from jugadores where id = new.jugador_id) is null then perform public.fijar_valoraciones(); end if;
  precio := public.precio_jugador(new.jugador_id);
  select saldo into s from public.saldo_de(new.user_id);
  if precio > s then
    raise exception 'No tienes dinero suficiente: cuesta % € y tienes % €', precio, s;
  end if;
  new.precio_pagado := precio;
  return new;
end $$;

-- ============ PUNTOS Y DINERO GANADO ============
-- Igual que antes (capitán x2, reserva que entra por un titular de su sexo que no juega), pero:
--  * el partido cuenta en la jornada del juego en que se juega (partidos.semana);
--  * 'euros' = dinero ganado: en Honor cada punto vale la mitad.
create or replace view public.puntos_usuario as
with l as (
  select a.user_id, a.jornada, a.jugador_id, a.rol, a.capitan, e.liga, e.categoria,
         coalesce(r.jugados, 0) as jug, coalesce(r.ganados, 0) as gan,
         exists (select 1 from partidos m
                  where m.semana = a.jornada and j.equipo_id in (m.local, m.visitante)
                    and m.goles_local is not null) as equipo_jugo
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

create or replace function public.saldo_de(uid uuid)
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language sql stable security definer set search_path = public as $$
  with x as (
    select coalesce((select sum(euros) from puntos_usuario where user_id = uid), 0)::integer as ing,
           coalesce((select sum(precio_pagado) from plantilla where user_id = uid), 0)::integer as gas,
           coalesce((select sum(perdida) from ventas where user_id = uid), 0)::integer as per)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per, ing, gas, per from x
$$;
revoke all on function public.saldo_de(uuid) from public, anon, authenticated;

grant select on public.puntos_usuario to authenticated;
