-- ============================================================
-- Coste semanal por convocatoria.
-- Ejecuta DESPUÉS de 24_sobres.sql. Es seguro ejecutarlo varias veces.
--
-- Reglas:
--  * Cada semana (desde la jornada 'coste_jornada_inicio', la W01) pagas el 'coste_semanal_pct' % del precio de
--    cada jugador convocado: los titulares siempre y el suplente solo si sustituye a un titular. El banquillo nunca paga.
--  * Se paga por la convocatoria de la semana, juegue los partidos que juegue. Solo pagas por los jugadores que tenías
--    en tu alineación esa semana (es decir, desde que los fichas).
--  * Los titulares se cobran al bloquearse la alineación (viernes 00:00); el suplente, cuando se sabe que sustituye (con los resultados).
--  * Si al bloquearse la alineación tu dinero queda en números rojos (negativo, ya con el coste de esa semana),
--    esa semana no puntúa ni da dinero. El coste de los titulares se paga igualmente.
-- ============================================================

-- ============ AJUSTES ============
insert into public.ajustes (clave, valor) values ('coste_semanal_pct', 1), ('coste_jornada_inicio', 11)
on conflict (clave) do nothing;

-- ============ SEMANAS EN NÚMEROS ROJOS ============
create table if not exists public.semanas_cerradas (
  jornada int primary key references public.jornadas(n),
  creado timestamptz not null default now()
);
create table if not exists public.semanas_rojas (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jornada int not null references public.jornadas(n),
  caja integer not null,            -- dinero que tenía al bloquearse la alineación (negativo)
  primary key (user_id, jornada)
);
alter table public.semanas_cerradas enable row level security;
alter table public.semanas_rojas enable row level security;
revoke all on public.semanas_cerradas, public.semanas_rojas from anon, authenticated;   -- solo desde las funciones de abajo

-- ============ LÍNEAS DE ALINEACIÓN CON SUS RESULTADOS (interna, sin filtro de sala) ============
create or replace view public.lineas_base as
select a.user_id, a.jornada, a.jugador_id, a.rol, a.capitan, e.liga, e.categoria,
       coalesce(r.jugados, 0) as jug, coalesce(r.ganados, 0) as gan,
       exists (select 1 from partidos m
                where m.semana = a.jornada and j.equipo_id in (m.local, m.visitante)
                  and m.goles_local is not null and extract(isodow from m.fecha) >= 5) as equipo_jugo
  from alineacion_efectiva a
  join jugadores j on j.id = a.jugador_id
  join equipos e on e.id = j.equipo_id
  left join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
 where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio');
revoke all on public.lineas_base from anon, authenticated;

-- Quién cuenta cada semana: los titulares y el suplente que sustituye a un titular que no jugó ninguno de sus individuales.
create or replace view public.cuentan_base as
select l.*, exists (select 1 from semanas_rojas z where z.user_id = l.user_id and z.jornada = l.jornada) as roja
  from lineas_base l
 where l.rol = 'titular'
    or exists (select 1 from lineas_base x
                where x.user_id = l.user_id and x.jornada = l.jornada and x.liga = l.liga
                  and x.rol = 'titular' and x.equipo_jugo and x.jug = 0);
revoke all on public.cuentan_base from anon, authenticated;

-- Puntos y dinero por semana de todos los usuarios (las semanas en números rojos no puntúan).
create or replace view public.puntos_base as
select c.user_id, c.jornada,
       sum(c.gan * case when c.capitan then 2 else 1 end) * (select valor from ajustes where clave = 'puntos_victoria') as puntos,
       round(sum(c.gan * case when c.capitan then 2 else 1 end * case when c.categoria = 'H' then (select valor from ajustes where clave = 'honor_puntos_pct') else 100 end)
             * (select valor from ajustes where clave = 'puntos_victoria')
             * coalesce((select valor from ajustes where clave = 'euros_por_punto'), 0) / 100.0)::integer as euros
  from cuentan_base c
 where not c.roja
 group by c.user_id, c.jornada;
revoke all on public.puntos_base from anon, authenticated;

-- Lo mismo que antes para la web: solo mi sala.
create or replace view public.puntos_usuario as
select p.id as user_id, p.nombre, b.jornada, b.puntos, b.euros
  from puntos_base b
  join perfiles p on p.id = b.user_id
 where p.sala_id is not null and p.sala_id = public.mi_sala();
grant select on public.puntos_usuario to authenticated;

-- ============ COSTES DE CONVOCATORIA ============
create or replace view public.costes_base as
select u.user_id, u.jornada, u.jugador_id, u.rol,
       round(public.precio_jugador(u.jugador_id) * (select valor from ajustes where clave = 'coste_semanal_pct') / 100.0)::integer as importe
  from (
    select l.user_id, l.jornada, l.jugador_id, l.rol
      from lineas_base l join jornadas j on j.n = l.jornada
     where l.rol = 'titular' and now() >= j.cierre and l.jornada >= (select valor from ajustes where clave = 'coste_jornada_inicio')
    union all
    select c.user_id, c.jornada, c.jugador_id, c.rol
      from cuentan_base c join jornadas j on j.n = c.jornada
     where c.rol = 'reserva' and not c.roja and now() >= j.cierre and c.jornada >= (select valor from ajustes where clave = 'coste_jornada_inicio')
  ) u;
revoke all on public.costes_base from anon, authenticated;

-- ============ SALDO: ahora también descuenta los costes ============
create or replace function public.saldo_de(uid uuid)
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language sql stable security definer set search_path = public as $$
  with x as (
    select coalesce((select sum(euros) from puntos_base where user_id = uid), 0)::integer as ing,
           coalesce((select sum(precio_pagado) from plantilla where user_id = uid), 0)::integer as gas,
           coalesce((select sum(perdida) from ventas where user_id = uid), 0)::integer as per,
           coalesce((select sum(importe) from costes_base where user_id = uid), 0)::integer as cos,
           coalesce((select sum(importe) from pujas where user_id = uid and estado = 'activa'), 0)::integer as res)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per - cos - res, ing, gas, per from x
$$;
revoke all on function public.saldo_de(uuid) from public, anon, authenticated;

-- ============ CERRAR SEMANAS: congela quién está en números rojos al bloquearse la alineación ============
-- Se llama sola desde mercado_estado(); si quieres que no dependa de que alguien abra la web, puedes programarla (ver el final).
create or replace function public.cerrar_semanas() returns void
language plpgsql security definer set search_path = public as $$
declare j record; u record; caja integer; ini integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('cerrar_semanas')) then return; end if;
  select valor into ini from ajustes where clave = 'coste_jornada_inicio';
  for j in select n from jornadas
            where n >= ini and now() >= cierre and n not in (select jornada from semanas_cerradas)
            order by n loop
    for u in select distinct user_id from costes_base where jornada = j.n loop
      select (select valor from ajustes where clave = 'dinero_inicial')
             + coalesce((select sum(euros) from puntos_base where user_id = u.user_id and jornada < j.n), 0)
             - coalesce((select sum(precio_pagado) from plantilla where user_id = u.user_id), 0)
             - coalesce((select sum(perdida) from ventas where user_id = u.user_id), 0)
             - coalesce((select sum(importe) from costes_base where user_id = u.user_id and jornada <= j.n), 0)
        into caja;
      if caja < 0 then
        insert into semanas_rojas (user_id, jornada, caja) values (u.user_id, j.n, caja) on conflict do nothing;
      end if;
    end loop;
    insert into semanas_cerradas (jornada) values (j.n) on conflict do nothing;
  end loop;
end $$;
revoke all on public.semanas_cerradas from anon, authenticated;
revoke execute on function public.cerrar_semanas() from public, anon, authenticated;

-- ============ MERCADO_ESTADO: cierra semanas y devuelve mis costes y mis semanas en rojo ============
create or replace function public.mercado_estado() returns json
language plpgsql security definer set search_path = public as $$
begin
  perform public.procesar_mercado();
  perform public.cerrar_semanas();
  return json_build_object(
    'ahora', now(),
    'tanda', (select coalesce(max(k), 0) from generate_series(1, 10) k where public.tanda_abre(k) <= now()),
    'liberados', coalesce((select json_agg(json_build_object('j', l.jugador_id, 't', l.tanda)) from liberacion l where public.tanda_abre(l.tanda) <= now()), '[]'::json),
    'ocultos', coalesce((select json_agg(l.jugador_id) from liberacion l where public.tanda_abre(l.tanda) > now()), '[]'::json),
    'proxima', (select min(a) from (select public.tanda_abre(k) as a from generate_series(1, 10) k) x where a > now()),
    'subastas', coalesce((
      select json_agg(json_build_object('jugador_id', s.jugador_id, 'tanda', s.tanda, 'cierra', s.cierra, 'minimo', public.precio_jugador(s.jugador_id),
               'mi_puja', (select pu.importe from pujas pu where pu.user_id = auth.uid() and pu.jugador_id = s.jugador_id and pu.estado = 'activa'))
             order by s.cierra, s.jugador_id)
        from subastas s where s.abre <= now() and s.cierra > now()), '[]'::json),
    'mis_pujas', coalesce((
      select json_agg(json_build_object('jugador_id', q.jugador_id, 'importe', q.importe, 'estado', q.estado) order by q.actualizada desc)
        from (select * from pujas where user_id = auth.uid() and estado <> 'activa' order by actualizada desc limit 10) q), '[]'::json),
    'rojas', coalesce((select json_agg(z.jornada order by z.jornada) from semanas_rojas z where z.user_id = auth.uid()), '[]'::json),
    'costes', coalesce((select json_agg(json_build_object('jornada', c.jornada, 'jugador_id', c.jugador_id, 'rol', c.rol, 'importe', c.importe) order by c.jornada, c.rol desc, c.jugador_id)
                          from costes_base c where c.user_id = auth.uid()), '[]'::json)
  );
end $$;
revoke all on function public.mercado_estado() from public, anon;
grant execute on function public.mercado_estado() to authenticated;

-- Opcional: que la semana se cierre aunque nadie abra la web, con pg_cron (Database > Extensions > pg_cron):
--   select cron.schedule('cerrar-semanas', '*/10 * * * *', $$ select public.cerrar_semanas() $$);
