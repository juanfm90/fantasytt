-- Reglas de la liga francesa. Ejecuta DESPUÉS de instalar.sql y ANTES de fr_2_calendario.sql. Se puede repetir.
--
-- Qué cambia respecto a la liga española:
--  · La jornada va de MIÉRCOLES a MARTES (en Francia se juega de viernes a martes) y solo existen las que tienen partidos.
--  · Se abre al día siguiente de terminar la anterior (columna nueva jornadas.abre) y se bloquea a las 00:00 (Madrid)
--    del día del primer partido (jornadas.cierre), sea el día que sea.
--  · Puntúan TODOS los partidos de la jornada, también los de lunes a jueves.
--  · La quiniela, la apuesta, el duelo, el entrenador y el patrocinador siguen esa misma apertura y cierre.
--  · Los avisos dicen "jornada 3" en lugar de la semana del año: dos jornadas pueden caer en la misma semana.
--  · Subastas: a igualdad de puntos y de % de victorias salen los de mayor valoración (en la primera tanda todos empatan a 0).
-- No borra datos. Los permisos de las funciones y vistas se conservan (create or replace).
begin;

alter table public.jornadas add column if not exists abre timestamptz;
update public.jornadas set abre = (fin - 6)::timestamp at time zone 'Europe/Madrid' where abre is null;   -- por si ya hubiera jornadas cargadas
alter table public.jornadas alter column abre set not null;
alter table public.jornadas drop constraint if exists jornadas_orden_check;
alter table public.jornadas add constraint jornadas_orden_check check (abre <= cierre and fin >= fecha);

create or replace function public.jornada_editable(p_jornada integer) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select now() >= j.abre and now() < j.cierre
         and j.n >= (select valor from ajustes where clave = 'jornada_inicio')
    from jornadas j where j.n = p_jornada
$$;

create or replace function public.comprobar_ventana() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare n int := case when tg_op = 'DELETE' then old.jornada else new.jornada end;
begin
  if current_user in ('authenticated', 'anon') and not coalesce(public.jornada_editable(n), false) then
    raise exception 'La alineación solo se puede cambiar mientras la jornada está abierta';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create or replace function public.fijar_alineacion(p_jornada integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'La alineación solo se puede cambiar mientras la jornada está abierta';
  end if;
  perform public.materializar_alineacion(auth.uid(), p_jornada);
end $$;

create or replace function public.poner_capitan(p_jornada integer, p_jugador text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'La alineación solo se puede cambiar mientras la jornada está abierta';
  end if;
  if p_jugador is not null and not exists (
       select 1 from alineaciones where user_id = auth.uid() and jornada = p_jornada and jugador_id = p_jugador and rol = 'titular') then
    raise exception 'El capitán debe ser uno de tus 4 titulares';
  end if;
  update alineaciones set capitan = false where user_id = auth.uid() and jornada = p_jornada and capitan;
  if p_jugador is not null then
    update alineaciones set capitan = true where user_id = auth.uid() and jornada = p_jornada and jugador_id = p_jugador;
  end if;
end $$;

create or replace function public.poner_entrenador(p_jornada integer, p_entrenador text, p_tactica text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); fila record; h_ent text; h_tac text;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  if p_entrenador is not null and p_entrenador not in ('contable', 'capitan', 'ojeador', 'cantera', 'fisio', 'estratega') then
    raise exception 'Ese entrenador no existe';
  end if;
  if p_tactica is not null and p_tactica not in ('ofensiva', 'defensiva') then raise exception 'Esa táctica no existe'; end if;
  if exists (select 1 from perfiles where id = uid and es_admin) then raise exception 'La cuenta de administrador no elige entrenador'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'El entrenador y la táctica solo se pueden cambiar mientras la jornada está abierta';
  end if;
  perform pg_advisory_xact_lock(hashtext('entrenador' || uid::text));
  select * into fila from entrenadores_semana where user_id = uid and jornada = p_jornada;
  if found then
    if fila.entrenador is not distinct from p_entrenador and fila.tactica is not distinct from p_tactica then return; end if;
    if fila.cambios >= 1 then raise exception 'Ya has cambiado de entrenador o de táctica en esta jornada: puedes volver a hacerlo en la siguiente'; end if;
    update entrenadores_semana set entrenador = p_entrenador, tactica = p_tactica, cambios = cambios + 1 where user_id = uid and jornada = p_jornada;
  else
    h_ent := public.entrenador_en(uid, p_jornada - 1); h_tac := public.tactica_en(uid, p_jornada - 1);
    if h_ent is not distinct from p_entrenador and h_tac is not distinct from p_tactica then return; end if;
    insert into entrenadores_semana (user_id, jornada, entrenador, cambios, tactica) values (uid, p_jornada, p_entrenador, 1, p_tactica);
  end if;
end $$;

create or replace function public.poner_patrocinador(p_jornada integer, p_patrocinador text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); fila record;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  if p_patrocinador is not null and p_patrocinador not in ('banco', 'sportline', 'aegis', 'alcor', 'valdes') then
    raise exception 'Ese patrocinador no existe';
  end if;
  if exists (select 1 from perfiles where id = uid and es_admin) then raise exception 'La cuenta de administrador no elige patrocinador'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'El patrocinador solo se puede cambiar mientras la jornada está abierta';
  end if;
  perform pg_advisory_xact_lock(hashtext('patrocinio' || uid::text));
  select * into fila from patrocinio_semana where user_id = uid and jornada = p_jornada;
  if found then
    if fila.patrocinador is not distinct from p_patrocinador then return; end if;
    if fila.cambios >= 1 then raise exception 'Ya has cambiado de patrocinador en esta jornada: puedes volver a hacerlo en la siguiente'; end if;
    update patrocinio_semana set patrocinador = p_patrocinador, cambios = cambios + 1 where user_id = uid and jornada = p_jornada;
  else
    if public.patrocinador_en(uid, p_jornada - 1) is not distinct from p_patrocinador then return; end if;
    insert into patrocinio_semana (user_id, jornada, patrocinador, cambios) values (uid, p_jornada, p_patrocinador, 1);
  end if;
end $$;

create or replace function public.apostar(p_semana integer, p_ganador text, p_importe integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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
     or now() < j.abre or now() >= j.cierre then
    raise exception 'La apuesta de esa jornada no está abierta';
  end if;
  perform pg_advisory_xact_lock(hashtext(uid::text));   -- el mismo cerrojo que al fichar: no se gasta dos veces el mismo dinero
  perform public.porra_semana(p_semana);
  select pp.jornada, pp.local into m from porra_partidos pp where pp.semana = p_semana and pp.tipo = 'apuesta';
  if not found then raise exception 'Todavía no hay partido para la apuesta'; end if;
  if exists (select 1 from apuestas where user_id = uid and semana = p_semana) then raise exception 'Ya has apostado en esta jornada'; end if;
  select saldo into disp from public.saldo_de(uid);
  if p_importe > disp then raise exception 'No tienes dinero suficiente: apuestas % € y tienes % €', p_importe, disp; end if;
  insert into apuestas (user_id, semana, jornada, local, ganador, importe) values (uid, p_semana, m.jornada, m.local, p_ganador, p_importe);
end $$;

create or replace function public.enviar_quiniela(p_semana integer, p_picks json) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; j record; total int; v_n int;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no juega la quiniela'; end if;
  select * into j from jornadas where n = p_semana;
  if not found or p_semana < (select valor from ajustes where clave = 'porra_jornada_inicio')
     or now() < j.abre or now() >= j.cierre then
    raise exception 'La quiniela de esa jornada no está abierta';
  end if;
  perform pg_advisory_xact_lock(hashtext('quiniela' || uid::text));
  perform public.porra_semana(p_semana);
  if exists (select 1 from quiniela_picks where user_id = uid and semana = p_semana) then raise exception 'Ya has enviado tu quiniela de esta jornada'; end if;
  select count(*) into total from porra_partidos where semana = p_semana and tipo = 'quiniela';
  if total = 0 then raise exception 'Todavía no hay partidos para la quiniela'; end if;
  select count(*) into v_n from json_to_recordset(p_picks) as x(jornada int, local text, ganador text)
   where x.ganador in ('L', 'V') and exists (select 1 from porra_partidos pp where pp.semana = p_semana and pp.tipo = 'quiniela' and pp.jornada = x.jornada and pp.local = x.local);
  if v_n <> total or json_array_length(p_picks) <> total then raise exception 'Marca quién gana en los % partidos de la quiniela', total; end if;
  insert into quiniela_picks (user_id, semana, jornada, local, ganador)
    select uid, p_semana, x.jornada, x.local, x.ganador from json_to_recordset(p_picks) as x(jornada int, local text, ganador text);
end $$;

create or replace function public.porra_estado() RETURNS json
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; ini int := (select valor from ajustes where clave = 'porra_jornada_inicio'); act int;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null or coalesce(adm, false) then return null; end if;
  select max(n) into act from jornadas where n >= ini and now() >= abre;
  if act is null then return null; end if;
  perform public.porra_semana(act);
  return json_build_object('minimo', (select valor from ajustes where clave = 'apuesta_minima'),
    'premio_acierto', (select valor from ajustes where clave = 'quiniela_premio'),
    'actual', public.porra_json(act, uid),
    'anterior', case when act - 1 >= ini then public.porra_json(act - 1, uid) end);
end $$;

create or replace function public.porra_json(p_semana integer, uid uuid) RETURNS json
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare j record; sala uuid; abierta boolean; cerr boolean; q json; ap record; res_ap text; ap_json json := null; v_hits integer; v_prem integer;
        mia json; lista json := null; sq json := null;
begin
  select * into j from jornadas where n = p_semana;
  select sala_id into sala from perfiles where id = uid;
  abierta := now() >= j.abre and now() < j.cierre;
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

create or replace function public.asegurar_duelos() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; j integer; arr uuid[]; u uuid; p uuid; bye uuid; cuantos integer; resto uuid[]; mejor uuid[] := '{}'; mejorc integer := 1000000; cand uuid[]; costek integer; k integer; i integer;
begin
  if uid is null then return; end if;
  select sala_id into sala from perfiles where id = uid;
  if sala is null then return; end if;
  select jo.n into j from jornadas jo
   where now() >= jo.abre and now() < jo.cierre and jo.n >= coalesce((select valor from ajustes where clave = 'jornada_inicio'), 1)
   order by jo.n limit 1;
  if j is null then return; end if;
  perform pg_advisory_xact_lock(hashtext('duelos' || sala::text));
  if exists (select 1 from duelos where sala_id = sala and jornada = j) then return; end if;
  select coalesce(array_agg(id order by md5(id::text || j::text)), '{}') into arr from perfiles where sala_id = sala and not coalesce(es_admin, false);
  cuantos := coalesce(array_length(arr, 1), 0);
  if cuantos < 2 then return; end if;
  if cuantos % 2 = 1 then   -- descansa quien menos ha descansado
    select x into bye from unnest(arr) with ordinality as t(x, o)
     order by (select count(*) from duelos d where d.sala_id = sala and d.a = x and d.b is null), o limit 1;
    arr := array_remove(arr, bye);
    insert into duelos (sala_id, jornada, a, b) values (sala, j, bye, null);
  end if;
  resto := arr;
  -- Varios intentos con orden distinto: nos quedamos con el reparto que menos rivales repite.
  for k in 1..40 loop
    select coalesce(array_agg(x order by md5(x::text || j::text || k::text)), '{}') into arr from unnest(resto) as x;
    cand := '{}'; costek := 0;
    while coalesce(array_length(arr, 1), 0) > 0 loop
      u := arr[1]; arr := arr[2:array_length(arr, 1)];
      select x into p from unnest(arr) with ordinality as t(x, o)
       order by (select count(*) from duelos d where d.sala_id = sala and ((d.a = u and d.b = x) or (d.a = x and d.b = u))), o limit 1;
      costek := costek + (select count(*) from duelos d where d.sala_id = sala and ((d.a = u and d.b = p) or (d.a = p and d.b = u)));
      arr := array_remove(arr, p); cand := cand || u || p;
    end loop;
    if costek < mejorc then mejorc := costek; mejor := cand; end if;
    exit when mejorc = 0;
  end loop;
  for i in 1..coalesce(array_length(mejor, 1), 0) / 2 loop
    insert into duelos (sala_id, jornada, a, b) values (sala, j, mejor[2 * i - 1], mejor[2 * i]);
  end loop;
  insert into avisos (user_id, clave, tipo, titulo, texto)
  select d.a, 'duelo-' || j, 'resultados', 'Duelo de la jornada',
         case when d.b is null then 'En esta jornada descansas: tus puntos se comparan con la media de la sala.' else 'En esta jornada te toca contra ' || (select nombre from perfiles where id = d.b) || '. Gana quien sume más puntos.' end
    from duelos d where d.sala_id = sala and d.jornada = j on conflict (user_id, clave) do nothing;
  insert into avisos (user_id, clave, tipo, titulo, texto)
  select d.b, 'duelo-' || j, 'resultados', 'Duelo de la jornada', 'En esta jornada te toca contra ' || (select nombre from perfiles where id = d.a) || '. Gana quien sume más puntos.'
    from duelos d where d.sala_id = sala and d.jornada = j and d.b is not null on conflict (user_id, clave) do nothing;
end $$;

create or replace function public.hacer_oferta(p_jugador text, p_precio integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; comp text; own uuid; cre timestamptz; dias integer; nominal integer; minimo integer; cl integer; maxp integer;
        maxsem integer; usados integer; disp integer; nom text; jor integer; resuelve timestamptz; esc boolean; bl integer;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin, nombre into sala, adm, comp from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no hace ofertas'; end if;
  select v.jornada, v.resuelve into jor, resuelve from public.ventana_ofertas() v;
  if jor is null then raise exception 'Solo puedes ofertar con la alineación del rival a la vista: desde que se bloquea la jornada hasta que termina'; end if;
  select p.user_id, p.creado, p.blindaje into own, cre, bl from plantilla p where p.jugador_id = p_jugador and p.exclusivo and p.sala_id = sala;
  if not found then raise exception 'Ese jugador no está fichado por nadie de tu sala: puedes ficharlo directamente'; end if;
  if own = uid then raise exception 'Ese jugador ya es tuyo'; end if;
  select valor into dias from ajustes where clave = 'clausula_proteccion_dias';
  if cre > now() - dias * interval '1 day' then
    raise exception 'Está protegido: lo fichó hace poco. Podrás ofertar por él el %', to_char((cre + dias * interval '1 day') at time zone 'Europe/Madrid', 'DD/MM "a las" HH24:MI');
  end if;
  select valor into maxp from ajustes where clave = 'ofertas_max';
  select valor into maxsem from ajustes where clave = 'clausula_max_semana';
  nominal := public.precio_jugador(p_jugador); minimo := nominal + bl; cl := public.clausula_de(own, p_jugador);
  if p_precio is null or p_precio < minimo then raise exception 'La oferta mínima por este jugador es % €', minimo; end if;
  if p_precio > cl then raise exception 'Su cláusula es % €: no hace falta ofrecer más', cl; end if;
  esc := p_precio >= cl;
  perform pg_advisory_xact_lock(hashtext('oferta' || uid::text));
  update ofertas_compra set estado = 'retirada', cerrada = now() where comprador = uid and jugador_id = p_jugador and estado = 'pendiente';   -- la nueva sustituye a la anterior
  if (select count(*) from ofertas_compra where comprador = uid and estado = 'pendiente') >= maxp then
    raise exception 'Ya tienes % ofertas pendientes: retira alguna o espera a que se resuelvan', maxp;
  end if;
  if esc then
    select count(*) into usados from ofertas_compra where comprador = uid and es_clausula and estado in ('pendiente', 'ganada') and jornada = jor;
    if usados >= maxsem then raise exception 'Solo puedes pagar % cláusula% por jornada', maxsem, case when maxsem = 1 then '' else 's' end; end if;
  end if;
  select saldo into disp from public.saldo_de(uid);
  if p_precio > disp then raise exception 'No tienes dinero suficiente: ofreces % € y tienes % € libres', p_precio, disp; end if;
  select nombre into nom from jugadores where id = p_jugador;
  insert into ofertas_compra (sala_id, comprador, vendedor, jugador_id, jornada, precio, es_clausula) values (sala, uid, own, p_jugador, jor, p_precio, esc);
  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (own, 'oferta-' || jor || '-' || p_jugador, 'traspaso', 'Quieren a ' || nom,
          'Alguien ha ofertado por él. Se resuelve el ' || to_char(resuelve at time zone 'Europe/Madrid', 'DD/MM "a las" HH24:MI') || '. Si quieres defenderlo, sube su cláusula antes.')
  on conflict (user_id, clave) do nothing;
end $$;

create or replace function public.procesar_mercado() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare k integer; ini integer; r record; b record;
begin
  perform pg_advisory_xact_lock(hashtext('procesar_mercado'));
  select valor into ini from ajustes where clave = 'jornada_inicio';

  -- 1) Tandas ya liberadas: los 3 mejores pasan a subasta
  for k in 1..10 loop
    if tanda_abre(k) is null or tanda_abre(k) > now() then exit; end if;
    if not exists (select 1 from subastas where tanda = k) then
      insert into subastas (jugador_id, tanda, abre, cierra)
      select x.jugador_id, k, tanda_abre(k), tanda_cierra(k)
        from (select l.jugador_id,
                     coalesce((select sum(re.ganados) from resultados re where re.jugador_id = l.jugador_id and re.jornada >= ini), 0) as gan,
                     coalesce((select sum(re.jugados) from resultados re where re.jugador_id = l.jugador_id and re.jornada >= ini), 0) as jug
                from liberacion l
               where l.tanda = k and not exists (select 1 from plantilla p where p.jugador_id = l.jugador_id)) x
       order by x.gan desc, case when x.jug = 0 then 0 else x.gan::numeric / x.jug end desc,
                (select j.valoracion from jugadores j where j.id = x.jugador_id) desc nulls last, x.jugador_id
       limit 3
      on conflict (jugador_id) do nothing;
    end if;
  end loop;

  -- 2) Subastas cerradas: gana la puja más alta de cada sala que todavía tenga hueco
  for r in select distinct p.sala_id, p.jugador_id
             from pujas p join subastas s on s.jugador_id = p.jugador_id
            where p.estado = 'activa' and s.cierra <= now() loop
    for b in select * from pujas
              where sala_id = r.sala_id and jugador_id = r.jugador_id and estado = 'activa'
              order by importe desc, actualizada asc, id loop
      begin
        perform set_config('fantasy.subasta', '1', true);
        insert into plantilla (user_id, jugador_id, precio_pagado) values (b.user_id, b.jugador_id, b.importe);
        perform set_config('fantasy.subasta', '0', true);
        update pujas set estado = 'ganada' where id = b.id;
        exit;
      exception when others then
        perform set_config('fantasy.subasta', '0', true);
        update pujas set estado = 'sin_plaza' where id = b.id;   -- plantilla llena, tope por equipo, etc.
      end;
    end loop;
    update pujas set estado = 'perdida' where sala_id = r.sala_id and jugador_id = r.jugador_id and estado = 'activa';
  end loop;
end $$;

create or replace function public.sincronizar_avisos() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  uid uuid := auth.uid();
  ini int;
  r record;
begin
  if uid is null or not exists (select 1 from perfiles where id = uid and sala_id is not null) then return; end if;
  perform public.procesar_mercado();
  select valor into ini from ajustes where clave = 'jornada_inicio';

  -- Nueva tanda de liberación (la 1 arranca con el juego; solo avisamos de las siguientes, durante una semana).
  for r in select k, public.tanda_abre(k) as abre from generate_series(2, 10) k
            where public.tanda_abre(k) <= now() and public.tanda_abre(k) > now() - interval '7 days' loop
    insert into avisos (user_id, clave, tipo, titulo, texto, creado)
    values (uid, 'tanda-' || r.k, 'tanda', 'Nueva liberación de jugadores',
            'Se ha liberado la tanda ' || r.k || ': hay un 10 % más de jugadores a la venta. Los 3 mejores van a subasta.', r.abre)
    on conflict (user_id, clave) do nothing;
  end loop;

  -- Pujas resueltas.
  for r in select p.id, p.estado, p.importe, p.actualizada, j.nombre from pujas p join jugadores j on j.id = p.jugador_id
            where p.user_id = uid and p.estado <> 'activa' loop
    insert into avisos (user_id, clave, tipo, titulo, texto, creado)
    values (uid, 'puja-' || r.id, 'puja',
            case r.estado when 'ganada' then 'Ganaste la subasta de ' || r.nombre
                          when 'perdida' then 'Perdiste la puja por ' || r.nombre
                          else 'Subasta de ' || r.nombre || ': sin plaza' end,
            case r.estado when 'ganada' then 'Pagaste ' || public.fmt_eur(r.importe) || '. Ya está en tu plantilla, en el banquillo.'
                          when 'perdida' then 'Alguien pujó más. Los ' || public.fmt_eur(r.importe) || ' que tenías reservados vuelven a tu saldo.'
                          else 'Tu puja era la mejor, pero no tenías hueco en la plantilla. Se te devuelven los ' || public.fmt_eur(r.importe) || '.' end,
            r.actualizada)
    on conflict (user_id, clave) do nothing;
  end loop;

  -- La jornada cierra pronto y la alineación no está completa (menos de 4 titulares).
  for r in select j.n, j.cierre, (select count(*) from alineacion_efectiva a where a.user_id = uid and a.jornada = j.n and a.rol = 'titular') as tit, j.fecha
             from jornadas j where j.n >= ini and j.cierre > now() and j.cierre <= now() + interval '24 hours' loop
    if r.tit < 4 then
      insert into avisos (user_id, clave, tipo, titulo, texto)
      values (uid, case when r.cierre <= now() + interval '3 hours' then 'cierre3-' else 'cierre24-' end || r.n, 'cierre',
              'Se bloquea la alineación de la jornada ' || r.n || case when r.cierre <= now() + interval '3 hours' then ' en menos de 3 horas' else ' en menos de 24 horas' end,
              'Tu alineación tiene ' || r.tit || ' de 4 titulares. Complétala antes del bloqueo.')
      on conflict (user_id, clave) do nothing;
    end if;
  end loop;

  -- Resultados de las últimas jornadas.
  for r in select pu.jornada, pu.puntos, pu.euros, j.fecha from puntos_usuario pu
            join jornadas j on j.n = pu.jornada
            where pu.user_id = uid and j.cierre > now() - interval '14 days' loop
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (uid, 'res-' || r.jornada, 'resultados', 'Resultados de la jornada ' || r.jornada,
            'Sumaste ' || r.puntos || ' puntos' || case when r.euros > 0 then ' y ganaste ' || public.fmt_eur(r.euros) || ' para fichar' else '' end || '.')
    on conflict (user_id, clave) do nothing;
  end loop;
end $$;

-- Un titular cuenta como ausente si su equipo ha jugado CUALQUIER partido de la jornada (antes, solo de viernes a domingo).
create or replace view public.lineas_base AS
 SELECT a.user_id,
    a.jornada,
    a.jugador_id,
    a.rol,
    a.capitan,
    e.liga,
    e.categoria,
    COALESCE(r.jugados, 0) AS jug,
    COALESCE(r.ganados, 0) AS gan,
    (EXISTS ( SELECT 1
           FROM public.partidos m
          WHERE ((m.semana = a.jornada) AND ((j.equipo_id = m.local) OR (j.equipo_id = m.visitante)) AND (m.goles_local IS NOT NULL)))) AS equipo_jugo,
    en.entrenador AS coach,
    en.tactica,
    pa.patrocinador AS patro,
    public.precio_jugador(a.jugador_id) AS precio
   FROM (((((public.alineacion_efectiva a
     JOIN public.jugadores j ON ((j.id = a.jugador_id)))
     JOIN public.equipos e ON ((e.id = j.equipo_id)))
     LEFT JOIN public.resultados r ON (((r.jornada = a.jornada) AND (r.jugador_id = a.jugador_id))))
     LEFT JOIN public.entrenador_ef en ON (((en.user_id = a.user_id) AND (en.jornada = a.jornada))))
     LEFT JOIN public.patrocinador_ef pa ON (((pa.user_id = a.user_id) AND (pa.jornada = a.jornada))))
  WHERE (a.jornada >= ( SELECT ajustes.valor
           FROM public.ajustes
          WHERE (ajustes.clave = 'jornada_inicio'::text)));

commit;
