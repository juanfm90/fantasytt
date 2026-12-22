-- Fichados que aún no han jugado. GENERADO por datos/generar_jugadores.py desde fichados_fr.txt: no lo edites a mano.
-- Ejecuta DESPUÉS de fr_5_perfil.sql. Se puede repetir: no toca a nadie que ya exista. 41 jugadores, todos con puntos provisionales
-- (estimados por su puesto francés); el lector de resultados pone los oficiales cuando juegan su primer partido.
begin;
create temp table fichados_nuevos on commit drop as
select v.* from (values
  ('fr-wen-ruibo', 'Ruibo Wen', 'fam-hennebont', 4417, 19, 'diestro'),
  ('fr-qihao-zhou', 'Zhou Qihao', 'fam-hennebont', 4384, 29, 'diestro'),
  ('fr-xu-yingbin', 'Yingbin Xu', 'fam-roanne', 4187, 25, 'diestro'),
  ('fr-ishiy-vitor-seiji', 'Vitor Seiji Ishiy', 'fam-chartres', 4056, 31, 'diestro'),
  ('fr-rolland-jules', 'Jules Rolland', 'fam-thorigne', 3635, 26, 'diestro'),
  ('fr-park-gyuhyeon', 'Gyuhyeon Park', 'fam-bruille', 3288, 21, 'zurdo'),
  ('fr-ollivier-brice', 'Brice Ollivier', 'fam-romagne', 2680, 44, 'diestro'),
  ('fr-jover-sebastien', 'Sebastien Jover', 'fam-stdenis', 2640, 51, 'diestro'),
  ('fr-liu-zhao', 'Zhao Liu', 'fam-rouen', 2576, 23, 'diestro'),
  ('fr-bergstrom-linda', 'Linda Bergstrom', 'faf-stquentin', 2735, 31, 'diestro'),
  ('fr-zhu-chengzhu', 'Chengzhu Zhu', 'faf-stdenis', 2690, 29, 'diestro'),
  ('fr-varady-barbora', 'Barbora Varady', 'faf-stquentin', 2552, 34, 'zurdo'),
  ('fr-grundisch-carole', 'Carole Grundisch', 'faf-joue', 2493, 40, 'diestro'),
  ('fr-matelova-hana', 'Hana Matelova', 'faf-etival', 2487, 36, 'diestro'),
  ('fr-chitale-diya', 'Diya Chitale', 'faf-stpierre', 2475, 23, 'diestro'),
  ('fr-chi-ge', 'Ge Chi', 'faf-joue', 2380, 27, 'zurdo'),
  ('fr-gao-yuxin', 'Yuxin Gao', 'faf-stdenis', 2276, 19, 'diestro'),
  ('fr-zhang-sofia', 'Sofia Zhang', 'faf-quevilly', 2216, 27, 'zurdo'),
  ('fr-pfefer-laura', 'Laura Pfefer', 'faf-quevilly', 2078, 30, 'diestro'),
  ('fr-cassin-alexandre', 'Alexandre Cassin', 'fbm-frejus', 3464, 28, 'diestro'),
  ('fr-gardos-robert', 'Robert Gardos', 'fbm-amiens', 3445, 47, 'diestro'),
  ('fr-hung-jing-kai', 'Jing-Kai Hung', 'fbm-pontoise', 3307, 19, 'diestro'),
  ('fr-kou-lei', 'Lei Kou', 'fbm-miramas', 3276, 39, 'diestro'),
  ('fr-cifuentes-horacio', 'Horacio Cifuentes', 'fbm-amiens', 3193, 28, 'diestro'),
  ('fr-zhmudenko-yaroslav', 'Yaroslav Zhmudenko', 'fbm-lille', 3011, 38, 'diestro'),
  ('fr-angles-enzo', 'Enzo Angles', 'fbm-compiegne', 3028, 31, 'zurdo'),
  ('fr-lorentz-romain', 'Romain Lorentz', 'fbm-caen', 2839, 33, 'diestro'),
  ('fr-omotayo-olajide-adeyemi', 'Olajide Adeyemi Omotayo', 'fbm-lehavre', 2796, 31, 'diestro'),
  ('fr-caballero-carlos', 'Carlos Caballero', 'fbm-boulogne', 2794, 29, 'diestro'),
  ('fr-eriksson-anders', 'Anders Eriksson', 'fbm-compiegne', 2717, 30, 'diestro'),
  ('fr-manhani-junior-humberto', 'Humberto Manhani Junior', 'fbm-lehavre', 2687, 37, 'diestro'),
  ('fr-szita-marton', 'Marton Szita', 'fbm-lille', 2658, 41, 'diestro'),
  ('fr-samouillan-michael', 'Michael Samouillan', 'fbm-courbevoie', 2621, 36, 'diestro'),
  ('fr-santos-li-tiago', 'Tiago Santos Li', 'fbm-frejus', 2526, 24, 'diestro'),
  ('fr-tao-chong', 'Chong Tao', 'fbm-miramas', 2515, 24, 'diestro'),
  ('fr-rodriguez-javier-benito', 'Javier Benito Rodriguez', 'fbm-proville', 2486, 31, 'diestro'),
  ('fr-liu-yu-hua', 'Yu-Hua Liu', 'fbf-paris13', 2204, 31, 'diestro'),
  ('fr-altinkaya-sibel', 'Sibel Altinkaya', 'fbf-argentan', 2274, 33, 'diestro'),
  ('fr-chung-rheann', 'Rheann Chung', 'fbf-stpierre2', 1940, 41, 'diestro'),
  ('fr-de-meyer-kathe', 'Kathe De Meyer', 'fbf-leers', 1817, 17, 'diestro'),
  ('fr-zhu-fang', 'Fang Zhu', 'fbf-paris13', 1716, 53, 'diestro')
) v(id, nombre, equipo_id, puntos, edad, mano) where not exists (select 1 from public.jugadores j where j.id = v.id);

insert into public.jugadores (id, nombre, equipo_id, puntos_fftt, fftt_provisional, edad, mano)
select id, nombre, equipo_id, puntos, true, edad, mano from fichados_nuevos;

-- Reparto en las 10 tandas. La 1 ya está abierta y sus subastas elegidas: solo entran 4 que no superen al mejor jugador libre de esa tanda.
with libre as (
  select coalesce(max(j.valoracion), 0) as tope from public.liberacion l join public.jugadores j on j.id = l.jugador_id
   where l.tanda = 1 and not exists (select 1 from public.subastas s where s.jugador_id = l.jugador_id)
), primeros as (
  select n.id from fichados_nuevos n join public.jugadores j on j.id = n.id, libre
   where j.valoracion <= libre.tope order by md5(n.id || 'fr-2026') limit 4
)
insert into public.liberacion (jugador_id, tanda)
select id, 1 from primeros
union all
select id, 1 + ntile(9) over (order by md5(id || 'fr-2026')) from fichados_nuevos where id not in (select id from primeros)
on conflict (jugador_id) do nothing;
commit;
