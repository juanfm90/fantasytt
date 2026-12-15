-- Pestaña Liga y límite de jugadores por equipo.
-- Ejecuta DESPUÉS de 4_salas.sql. Se puede ejecutar más de una vez sin problema.

-- ============ 1) PARTIDOS DE LA LIGA ============
create table if not exists public.partidos (
  jornada int not null,
  fecha date not null,
  local text not null references public.equipos(id),
  visitante text not null references public.equipos(id),
  goles_local int,
  goles_visitante int,
  primary key (jornada, local),
  check ((goles_local is null) = (goles_visitante is null))
);
alter table public.partidos enable row level security;
drop policy if exists "leer partidos" on public.partidos;
create policy "leer partidos" on public.partidos for select using (true);
revoke all on public.partidos from anon, authenticated;
grant select on public.partidos to anon, authenticated;

insert into public.partidos (jornada, fecha, local, visitante, goles_local, goles_visitante) values
(1, '2026-10-02', 'alicante', 'olot', 2, 4),
(1, '2026-10-02', 'arteal', 'borges', 4, 1),
(1, '2026-10-02', 'priego', 'irun', 4, 0),
(1, '2026-10-02', 'lhospitalet', 'linares', 2, 4),
(1, '2026-10-03', 'santjosep', 'atletico', 3, 3),
(2, '2026-10-23', 'arteal', 'priego', 3, 3),
(2, '2026-10-23', 'alicante', 'santjosep', 4, 1),
(2, '2026-10-23', 'borges', 'lhospitalet', 4, 2),
(2, '2026-10-23', 'olot', 'atletico', 4, 0),
(2, '2026-10-23', 'irun', 'linares', 4, 0),
(3, '2026-10-30', 'santjosep', 'linares', 4, 0),
(3, '2026-10-30', 'alicante', 'arteal', 3, 3),
(3, '2026-10-30', 'atletico', 'irun', 2, 4),
(3, '2026-10-30', 'priego', 'borges', 3, 3),
(3, '2026-10-30', 'lhospitalet', 'olot', 3, 3),
(4, '2026-11-01', 'arteal', 'santjosep', 4, 1),
(4, '2026-11-01', 'olot', 'priego', 1, 4),
(4, '2026-11-01', 'borges', 'alicante', 4, 0),
(4, '2026-11-01', 'linares', 'atletico', 3, 3),
(4, '2026-11-01', 'irun', 'lhospitalet', 4, 1),
(5, '2026-11-06', 'lhospitalet', 'arteal', 1, 4),
(5, '2026-11-07', 'santjosep', 'irun', 0, 4),
(5, '2026-11-08', 'atletico', 'borges', 4, 0),
(5, '2026-11-11', 'priego', 'alicante', 4, 0),
(5, '2026-11-18', 'linares', 'olot', 3, 3),
(6, '2026-11-20', 'alicante', 'lhospitalet', 3, 3),
(6, '2026-11-20', 'borges', 'linares', 4, 2),
(6, '2026-11-20', 'priego', 'santjosep', 4, 2),
(6, '2026-11-20', 'olot', 'irun', 4, 1),
(6, '2026-11-25', 'arteal', 'atletico', 3, 3),
(7, '2026-11-26', 'irun', 'borges', 4, 0),
(7, '2026-11-27', 'linares', 'arteal', 1, 4),
(7, '2026-11-29', 'atletico', 'alicante', 2, 4),
(7, '2026-12-08', 'santjosep', 'olot', 1, 4),
(7, '2026-12-09', 'lhospitalet', 'priego', 3, 3),
(8, '2026-12-11', 'arteal', 'irun', 2, 4),
(8, '2026-12-11', 'alicante', 'linares', 4, 2),
(8, '2026-12-11', 'borges', 'olot', 1, 4),
(8, '2026-12-11', 'priego', 'atletico', 3, 3),
(8, '2026-12-11', 'lhospitalet', 'santjosep', 1, 4),
(9, '2027-01-08', 'olot', 'arteal', null, null),
(9, '2027-01-08', 'irun', 'alicante', null, null),
(9, '2027-01-08', 'linares', 'priego', null, null),
(9, '2027-01-09', 'santjosep', 'borges', null, null),
(9, '2027-01-10', 'atletico', 'lhospitalet', null, null),
(10, '2027-01-22', 'arteal', 'alicante', null, null),
(10, '2027-01-22', 'borges', 'priego', null, null),
(10, '2027-01-22', 'olot', 'lhospitalet', null, null),
(10, '2027-01-22', 'irun', 'atletico', null, null),
(10, '2027-01-22', 'linares', 'santjosep', null, null),
(11, '2027-01-24', 'atletico', 'linares', null, null),
(11, '2027-01-24', 'alicante', 'borges', null, null),
(11, '2027-01-24', 'priego', 'olot', null, null),
(11, '2027-01-24', 'santjosep', 'arteal', null, null),
(11, '2027-01-24', 'lhospitalet', 'irun', null, null),
(12, '2027-02-26', 'borges', 'arteal', null, null),
(12, '2027-02-26', 'olot', 'alicante', null, null),
(12, '2027-02-26', 'irun', 'priego', null, null),
(12, '2027-02-26', 'linares', 'lhospitalet', null, null),
(12, '2027-02-28', 'atletico', 'santjosep', null, null),
(13, '2027-03-12', 'santjosep', 'alicante', null, null),
(13, '2027-03-12', 'priego', 'arteal', null, null),
(13, '2027-03-12', 'lhospitalet', 'borges', null, null),
(13, '2027-03-12', 'linares', 'irun', null, null),
(13, '2027-03-14', 'atletico', 'olot', null, null),
(14, '2027-04-02', 'alicante', 'priego', null, null),
(14, '2027-04-02', 'arteal', 'lhospitalet', null, null),
(14, '2027-04-02', 'borges', 'atletico', null, null),
(14, '2027-04-02', 'olot', 'linares', null, null),
(14, '2027-04-02', 'irun', 'santjosep', null, null),
(15, '2027-04-16', 'santjosep', 'priego', null, null),
(15, '2027-04-16', 'atletico', 'arteal', null, null),
(15, '2027-04-16', 'lhospitalet', 'alicante', null, null),
(15, '2027-04-16', 'irun', 'olot', null, null),
(15, '2027-04-16', 'linares', 'borges', null, null),
(16, '2027-04-18', 'alicante', 'atletico', null, null),
(16, '2027-04-18', 'arteal', 'linares', null, null),
(16, '2027-04-18', 'priego', 'lhospitalet', null, null),
(16, '2027-04-18', 'olot', 'santjosep', null, null),
(16, '2027-04-18', 'borges', 'irun', null, null),
(17, '2027-04-23', 'olot', 'borges', null, null),
(17, '2027-04-23', 'irun', 'arteal', null, null),
(17, '2027-04-23', 'linares', 'alicante', null, null),
(17, '2027-04-24', 'santjosep', 'lhospitalet', null, null),
(17, '2027-04-25', 'atletico', 'priego', null, null),
(18, '2027-05-08', 'arteal', 'olot', null, null),
(18, '2027-05-08', 'priego', 'linares', null, null),
(18, '2027-05-08', 'lhospitalet', 'atletico', null, null),
(18, '2027-05-08', 'alicante', 'irun', null, null),
(18, '2027-05-08', 'borges', 'santjosep', null, null)
on conflict (jornada, local) do nothing;

-- Para cargar un resultado nuevo: Table Editor > partidos > rellena goles_local y goles_visitante.

-- ============ 2) MÁXIMO DE JUGADORES DEL MISMO EQUIPO ============
insert into public.ajustes (clave, valor) values ('max_por_equipo', 2) on conflict (clave) do nothing;

create or replace function public.comprobar_alineacion() returns trigger
language plpgsql security definer set search_path = public as $$
declare maxj int; maxe int; ini int; cierre_j timestamptz; cuantos int; mismo int; eq text;
begin
  select valor into maxj from ajustes where clave = 'max_jugadores';
  select valor into maxe from ajustes where clave = 'max_por_equipo';
  select valor into ini  from ajustes where clave = 'jornada_inicio';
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
  select count(*) into cuantos from alineaciones
    where user_id = new.user_id and jornada = new.jornada;
  if cuantos >= maxj then
    raise exception 'Máximo % jugadores por jornada', maxj;
  end if;
  select equipo_id into eq from jugadores where id = new.jugador_id;
  select count(*) into mismo from alineaciones a join jugadores j on j.id = a.jugador_id
    where a.user_id = new.user_id and a.jornada = new.jornada and j.equipo_id = eq;
  if mismo >= maxe then
    raise exception 'Máximo % jugadores del mismo equipo', maxe;
  end if;
  return new;
end $$;
