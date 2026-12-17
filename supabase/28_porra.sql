-- ============================================================
-- Porra de la semana: quiniela y apuesta.
-- Ejecuta DESPUÉS de 27_entrenadores.sql. Es seguro ejecutarlo varias veces.
--
-- QUINIELA (gratis): cada semana, hasta 3 partidos elegidos al azar (los mismos para todos). Marcas quién gana en cada uno,
--   una sola vez; cada acierto da 'quiniela_premio' € (2.000). Un empate no acierta nadie.
-- APUESTA: un partido al azar (el mismo para todos). Apuestas al menos 'apuesta_minima' € (1.000) a quién gana, una sola vez.
--   Los que pierden pierden lo apostado; los que aciertan se reparten lo perdido en TU SALA, en proporción a lo que apostó cada uno
--   (y recuperan lo suyo). Si hay empate, o en tu sala solo hay apuestas de un lado, se devuelve todo.
-- Se juega de lunes 00:00 a viernes 00:00 (cuando se bloquea la alineación). Solo cuentan los partidos desde ese viernes.
-- El dinero de la apuesta se descuenta al apostar; premios y reparto se suman cuando hay resultado (todo se calcula solo).
-- ============================================================

insert into public.ajustes (clave, valor) values
  ('quiniela_premio', 2000), ('quiniela_partidos', 3), ('apuesta_minima', 1000), ('porra_jornada_inicio', 9)
on conflict (clave) do nothing;

-- ============ TABLAS ============
create table if not exists public.porra_partidos (
  semana int not null references public.jornadas(n),
  tipo text not null check (tipo in ('quiniela', 'apuesta')),
  jornada int not null,
  local text not null,
  primary key (semana, tipo, jornada, local),
  foreign key (jornada, local) references public.partidos(jornada, local) on delete cascade
);
create table if not exists public.quiniela_picks (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  semana int not null references public.jornadas(n),
  jornada int not null,
  local text not null,
  ganador text not null check (ganador in ('L', 'V')),
  creado timestamptz not null default now(),
  primary key (user_id, semana, jornada, local),
  foreign key (jornada, local) references public.partidos(jornada, local) on delete cascade
);
create table if not exists public.apuestas (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  semana int not null references public.jornadas(n),
  jornada int not null,
  local text not null,
  ganador text not null check (ganador in ('L', 'V')),
  importe integer not null check (importe > 0),
  creado timestamptz not null default now(),
  primary key (user_id, semana),
  foreign key (jornada, local) references public.partidos(jornada, local) on delete cascade
);
alter table public.porra_partidos enable row level security;
alter table public.quiniela_picks enable row level security;
alter table public.apuestas enable row level security;
revoke all on public.porra_partidos, public.quiniela_picks, public.apuestas from anon, authenticated;   -- solo desde las funciones de abajo

-- ============ DINERO: premios de la quiniela y reparto de las apuestas (se calcula solo con los resultados) ============
create or replace view public.quiniela_base as
select k.user_id, k.semana,
       count(*) filter (where k.ganador = case when m.goles_local > m.goles_visitante then 'L' when m.goles_local < m.goles_visitante then 'V' end)::integer as aciertos,
       (count(*) filter (where k.ganador = case when m.goles_local > m.goles_visitante then 'L' when m.goles_local < m.goles_visitante then 'V' end)
          * (select valor from ajustes where clave = 'quiniela_premio'))::integer as premio
  from quiniela_picks k
  join partidos m on m.jornada = k.jornada and m.local = k.local
 where m.goles_local is not null
 group by k.user_id, k.semana;
revoke all on public.quiniela_base from anon, authenticated;

-- pago: null mientras no hay resultado; con resultado, lo que recibe (0 si pierde).
create or replace view public.apuestas_base as
with a as (
  select ap.user_id, ap.semana, ap.ganador, ap.importe, p.sala_id,
         case when m.goles_local is null then null when m.goles_local > m.goles_visitante then 'L'
              when m.goles_local < m.goles_visitante then 'V' else 'E' end as res
    from apuestas ap
    join perfiles p on p.id = ap.user_id
    join partidos m on m.jornada = ap.jornada and m.local = ap.local
), t as (
  select a.*,
         sum(importe) filter (where ganador = res) over (partition by sala_id, semana) as bote_g,
         sum(importe) filter (where ganador <> res) over (partition by sala_id, semana) as bote_p
    from a
)
select user_id, semana, importe, ganador, res,
       case when res is null then null
            when res = 'E' or coalesce(bote_g, 0) = 0 or coalesce(bote_p, 0) = 0 then importe
            when ganador = res then importe + floor(importe::numeric * bote_p / bote_g)::integer
            else 0 end as pago
  from t;
revoke all on public.apuestas_base from anon, authenticated;

-- ============ SALDO Y SEMANAS EN ROJO, AHORA CON LA PORRA ============
create or replace function public.saldo_de(uid uuid)
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language sql stable security definer set search_path = public as $$
  with x as (
    select coalesce((select sum(euros) from puntos_base where user_id = uid), 0)::integer as ing,
           coalesce((select sum(precio_pagado) from plantilla where user_id = uid), 0)::integer as gas,
           coalesce((select sum(perdida) from ventas where user_id = uid), 0)::integer as per,
           coalesce((select sum(importe) from costes_base where user_id = uid), 0)::integer as cos,
           coalesce((select sum(premio) from quiniela_base where user_id = uid), 0)::integer
             + coalesce((select sum(coalesce(pago, 0) - importe) from apuestas_base where user_id = uid), 0)::integer as porra,
           coalesce((select sum(importe) from pujas where user_id = uid and estado = 'activa'), 0)::integer as res)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per - cos - res + porra, ing, gas, per from x
$$;
revoke all on function public.saldo_de(uuid) from public, anon, authenticated;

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
             + coalesce((select sum(premio) from quiniela_base where user_id = u.user_id and semana < j.n), 0)
             + coalesce((select sum(coalesce(pago, 0)) from apuestas_base where user_id = u.user_id and semana < j.n), 0)
             - coalesce((select sum(importe) from apuestas_base where user_id = u.user_id and semana <= j.n), 0)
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

-- ============ ELEGIR LOS PARTIDOS DE LA SEMANA (los mismos para todos; se fijan la primera vez que se piden) ============
create or replace function public.porra_semana(p_semana int) returns void
language plpgsql security definer set search_path = public as $$
declare lim int := (select valor from ajustes where clave = 'quiniela_partidos');
begin
  if exists (select 1 from porra_partidos where semana = p_semana) then return; end if;
  perform pg_advisory_xact_lock(hashtext('porra' || p_semana::text));
  if exists (select 1 from porra_partidos where semana = p_semana) then return; end if;
  insert into porra_partidos (semana, tipo, jornada, local)
    select p_semana, 'quiniela', m.jornada, m.local
      from partidos m join jornadas j on j.n = m.semana
     where m.semana = p_semana and m.fecha >= j.fecha          -- solo partidos que empiezan después de que cierre la porra
     order by md5(p_semana::text || ':q:' || m.jornada::text || ':' || m.local)
     limit lim;
  insert into porra_partidos (semana, tipo, jornada, local)
    select p_semana, 'apuesta', m.jornada, m.local
      from partidos m join jornadas j on j.n = m.semana
     where m.semana = p_semana and m.fecha >= j.fecha
     order by exists (select 1 from porra_partidos q where q.semana = p_semana and q.tipo = 'quiniela' and q.jornada = m.jornada and q.local = m.local),   -- primero uno que no esté en la quiniela
              md5(p_semana::text || ':a:' || m.jornada::text || ':' || m.local)
     limit 1;
end $$;
revoke all on function public.porra_semana(int) from public, anon, authenticated;

-- ============ ESTADO DE UNA SEMANA PARA UN USUARIO ============
create or replace function public.porra_json(p_semana int, uid uuid) returns json
language plpgsql stable security definer set search_path = public as $$
declare j record; sala uuid; abierta boolean; cerr boolean; q json; ap record; res_ap text; ap_json json := null; v_hits integer; v_prem integer;
        mia json; lista json := null; sq json := null;
begin
  select * into j from jornadas where n = p_semana;
  select sala_id into sala from perfiles where id = uid;
  abierta := now() >= ((j.fin - 6)::timestamp at time zone 'Europe/Madrid') and now() < j.cierre;
  cerr := now() >= j.cierre;
  select json_agg(json_build_object('jornada', m.jornada, 'local', m.local, 'visitante', m.visitante, 'fecha', m.fecha,
           'gl', m.goles_local, 'gv', m.goles_visitante,
           'res', case when m.goles_local is null then null when m.goles_local > m.goles_visitante then 'L' when m.goles_local < m.goles_visitante then 'V' else 'E' end,
           'pick', (select k.ganador from quiniela_picks k where k.user_id = uid and k.semana = p_semana and k.jornada = m.jornada and k.local = m.local))
         order by m.fecha, m.local)
    into q
    from porra_partidos pp join partidos m on m.jornada = pp.jornada and m.local = pp.local
   where pp.semana = p_semana and pp.tipo = 'quiniela';
  select coalesce(b.aciertos, 0), coalesce(b.premio, 0) into v_hits, v_prem from quiniela_base b where b.user_id = uid and b.semana = p_semana;
  v_hits := coalesce(v_hits, 0); v_prem := coalesce(v_prem, 0);
  select m.jornada, m.local, m.visitante, m.fecha, m.goles_local as gl, m.goles_visitante as gv into ap
    from porra_partidos pp join partidos m on m.jornada = pp.jornada and m.local = pp.local
   where pp.semana = p_semana and pp.tipo = 'apuesta';
  if found then
    res_ap := case when ap.gl is null then null when ap.gl > ap.gv then 'L' when ap.gl < ap.gv then 'V' else 'E' end;
    select json_build_object('ganador', b.ganador, 'importe', b.importe, 'pago', b.pago) into mia from apuestas_base b where b.user_id = uid and b.semana = p_semana;
    if cerr then
      select json_agg(json_build_object('nombre', p.nombre, 'ganador', b.ganador, 'importe', b.importe, 'pago', b.pago) order by b.importe desc, p.nombre)
        into lista from apuestas_base b join perfiles p on p.id = b.user_id where p.sala_id = sala and b.semana = p_semana;
    end if;
    ap_json := json_build_object('jornada', ap.jornada, 'local', ap.local, 'visitante', ap.visitante, 'fecha', ap.fecha, 'gl', ap.gl, 'gv', ap.gv, 'res', res_ap,
      'bote_l', coalesce((select sum(a.importe) from apuestas a join perfiles p on p.id = a.user_id where p.sala_id = sala and a.semana = p_semana and a.ganador = 'L'), 0),
      'bote_v', coalesce((select sum(a.importe) from apuestas a join perfiles p on p.id = a.user_id where p.sala_id = sala and a.semana = p_semana and a.ganador = 'V'), 0),
      'mia', mia, 'apuestas', lista);
  end if;
  if cerr then
    select json_agg(json_build_object('nombre', x.nombre, 'aciertos', x.aciertos) order by x.aciertos desc, x.nombre) into sq
      from (select p.nombre, coalesce(b.aciertos, 0) as aciertos
              from (select distinct k.user_id from quiniela_picks k where k.semana = p_semana) u
              join perfiles p on p.id = u.user_id and p.sala_id = sala
              left join quiniela_base b on b.user_id = u.user_id and b.semana = p_semana) x;
  end if;
  return json_build_object('semana', p_semana, 'abierta', abierta, 'cerrada', cerr, 'cierre', j.cierre,
    'quiniela', coalesce(q, '[]'::json), 'enviada', exists (select 1 from quiniela_picks where user_id = uid and semana = p_semana),
    'aciertos', v_hits, 'premio', v_prem, 'apuesta', ap_json, 'sala_quiniela', sq);
end $$;
revoke all on function public.porra_json(int, uuid) from public, anon, authenticated;

create or replace function public.porra_estado() returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; ini int := (select valor from ajustes where clave = 'porra_jornada_inicio'); act int;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null or coalesce(adm, false) then return null; end if;
  select max(n) into act from jornadas where n >= ini and now() >= ((fin - 6)::timestamp at time zone 'Europe/Madrid');
  if act is null then return null; end if;
  perform public.porra_semana(act);
  return json_build_object('minimo', (select valor from ajustes where clave = 'apuesta_minima'),
    'premio_acierto', (select valor from ajustes where clave = 'quiniela_premio'),
    'actual', public.porra_json(act, uid),
    'anterior', case when act - 1 >= ini then public.porra_json(act - 1, uid) end);
end $$;
revoke all on function public.porra_estado() from public, anon;
grant execute on function public.porra_estado() to authenticated;

-- ============ ENVIAR LA QUINIELA (una sola vez) ============
-- p_picks: [{"jornada": 12, "local": "olot", "ganador": "L"}, ...] con TODOS los partidos de la quiniela.
create or replace function public.enviar_quiniela(p_semana int, p_picks json) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; j record; total int; v_n int;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no juega la quiniela'; end if;
  select * into j from jornadas where n = p_semana;
  if not found or p_semana < (select valor from ajustes where clave = 'porra_jornada_inicio')
     or now() < ((j.fin - 6)::timestamp at time zone 'Europe/Madrid') or now() >= j.cierre then
    raise exception 'La quiniela de esa semana no está abierta';
  end if;
  perform pg_advisory_xact_lock(hashtext('quiniela' || uid::text));
  perform public.porra_semana(p_semana);
  if exists (select 1 from quiniela_picks where user_id = uid and semana = p_semana) then raise exception 'Ya has enviado tu quiniela de esta semana'; end if;
  select count(*) into total from porra_partidos where semana = p_semana and tipo = 'quiniela';
  if total = 0 then raise exception 'Todavía no hay partidos para la quiniela'; end if;
  select count(*) into v_n from json_to_recordset(p_picks) as x(jornada int, local text, ganador text)
   where x.ganador in ('L', 'V') and exists (select 1 from porra_partidos pp where pp.semana = p_semana and pp.tipo = 'quiniela' and pp.jornada = x.jornada and pp.local = x.local);
  if v_n <> total or json_array_length(p_picks) <> total then raise exception 'Marca quién gana en los % partidos de la quiniela', total; end if;
  insert into quiniela_picks (user_id, semana, jornada, local, ganador)
    select uid, p_semana, x.jornada, x.local, x.ganador from json_to_recordset(p_picks) as x(jornada int, local text, ganador text);
end $$;
revoke execute on function public.enviar_quiniela(int, json) from public, anon;
grant execute on function public.enviar_quiniela(int, json) to authenticated;

-- ============ APOSTAR (una sola vez, el dinero se descuenta al momento) ============
create or replace function public.apostar(p_semana int, p_ganador text, p_importe integer) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; j record; m record; minimo int := (select valor from ajustes where clave = 'apuesta_minima'); disp int;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no apuesta'; end if;
  if p_ganador is null or p_ganador not in ('L', 'V') then raise exception 'Elige el equipo ganador'; end if;
  if p_importe is null or p_importe < minimo then raise exception 'La apuesta mínima es de % €', minimo; end if;
  select * into j from jornadas where n = p_semana;
  if not found or p_semana < (select valor from ajustes where clave = 'porra_jornada_inicio')
     or now() < ((j.fin - 6)::timestamp at time zone 'Europe/Madrid') or now() >= j.cierre then
    raise exception 'La apuesta de esa semana no está abierta';
  end if;
  perform pg_advisory_xact_lock(hashtext(uid::text));   -- el mismo cerrojo que al fichar: no se gasta dos veces el mismo dinero
  perform public.porra_semana(p_semana);
  select pp.jornada, pp.local into m from porra_partidos pp where pp.semana = p_semana and pp.tipo = 'apuesta';
  if not found then raise exception 'Todavía no hay partido para la apuesta'; end if;
  if exists (select 1 from apuestas where user_id = uid and semana = p_semana) then raise exception 'Ya has apostado esta semana'; end if;
  select saldo into disp from public.saldo_de(uid);
  if p_importe > disp then raise exception 'No tienes dinero suficiente: apuestas % € y tienes % €', p_importe, disp; end if;
  insert into apuestas (user_id, semana, jornada, local, ganador, importe) values (uid, p_semana, m.jornada, m.local, p_ganador, p_importe);
end $$;
revoke execute on function public.apostar(int, text, integer) from public, anon;
grant execute on function public.apostar(int, text, integer) to authenticated;
