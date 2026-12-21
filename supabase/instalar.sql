-- ============================================================
--  INSTALACIÓN DESDE CERO en un proyecto de Supabase NUEVO Y VACÍO.
--
--  Sustituye a los archivos 1 a 33: deja la misma estructura final, sin equipos, jugadores ni calendario españoles.
--  Pégalo entero en SQL Editor > New query y pulsa Run. Va en una transacción: si algo falla, no queda nada a medias.
--  NO sirve para actualizar el proyecto español: si detecta que el juego ya está instalado, se detiene sin tocar nada.
--
--  Novedades respecto a los archivos 1 a 33:
--   · Tabla competiciones y columna competicion en equipos y salas (por ahora solo 'FR').
--     Todavía NO filtra nada: el mercado, la porra y la web tratan todo como una sola competición.
--   · equipos.categoria: 'S' = primera división (Pro A), 'H' = segunda (Pro B, a mitad de precio y de dinero).
--   · El juego empieza en la jornada 1 (jornada_inicio, liberacion_inicio); porra desde la 2 y costes desde la 4.
--   · Permisos explícitos, también para service_role (el script de resultados).
--
--  Faltan por cargar: jornadas, equipos, jugadores, partidos y el reparto en tandas (tabla liberacion).
-- ============================================================
begin;

do $$
begin
  if to_regclass('public.perfiles') is not null or to_regclass('public.jugadores') is not null then
    raise exception 'El juego ya está instalado en este proyecto: no se ha cambiado nada';
  end if;
end $$;

set local check_function_bodies = false;
set local client_min_messages = warning;

-- ############ ESTRUCTURA ############

-- schema: public

-- comment: SCHEMA public

-- function: actividad_sala(integer)

CREATE FUNCTION public.actividad_sala(p_limite integer DEFAULT 30) RETURNS TABLE(id bigint, tipo text, user_id uuid, nombre text, jugador_id text, importe integer, otro_id uuid, otro text, creado timestamp with time zone)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select a.id, a.tipo, a.user_id, p.nombre, a.jugador_id, a.importe, a.otro_id, o.nombre, a.creado
    from actividad a
    join perfiles p on p.id = a.user_id
    left join perfiles o on o.id = a.otro_id
   where a.sala_id = (select sala_id from perfiles where id = auth.uid())
     and a.creado > now() - interval '30 days'
   order by a.creado desc, a.id desc
   limit least(greatest(coalesce(p_limite, 30), 1), 50)
$$;

-- function: admin_borrar_sala(uuid)

CREATE FUNCTION public.admin_borrar_sala(p_sala uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  delete from salas where id = p_sala;   -- sus miembros quedan sin sala
end $$;

-- function: admin_quitar_miembro(uuid)

CREATE FUNCTION public.admin_quitar_miembro(p_user uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  update perfiles set sala_id = null where id = p_user;
end $$;

-- function: admin_regenerar_codigo(uuid)

CREATE FUNCTION public.admin_regenerar_codigo(p_sala uuid) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare c text;
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  c := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
  update salas set codigo = c where id = p_sala;
  if not found then raise exception 'Sala no encontrada'; end if;
  return c;
end $$;

-- function: admin_renombrar_sala(uuid, text)

CREATE FUNCTION public.admin_renombrar_sala(p_sala uuid, p_nombre text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  update salas set nombre = trim(p_nombre) where id = p_sala;
end $$;

-- function: admin_salas()

CREATE FUNCTION public.admin_salas() RETURNS TABLE(sala_id uuid, sala_nombre text, sala_codigo text, miembros bigint, creada timestamp with time zone)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  return query
    select s.id, s.nombre, s.codigo,
           (select count(*) from perfiles p where p.sala_id = s.id),
           s.creado
    from salas s order by s.creado;
end $$;

-- function: apostar(integer, text, integer)

CREATE FUNCTION public.apostar(p_semana integer, p_ganador text, p_importe integer) RETURNS void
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

-- function: apuntar_fichaje()

CREATE FUNCTION public.apuntar_fichaje() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare sala uuid; adm boolean;
begin
  if current_setting('fantasy.traspaso', true) = '1' then return new; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = new.user_id;
  if sala is null or coalesce(adm, false) then return new; end if;
  perform public.limpiar_actividad();
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe)
  values (sala, new.user_id, case when current_setting('fantasy.subasta', true) = '1' then 'subasta' else 'fichaje' end,
          new.jugador_id, new.precio_pagado);
  return new;
end $$;

-- function: apuntar_traspaso()

CREATE FUNCTION public.apuntar_traspaso() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.estado = 'vendida' and old.estado <> 'vendida' and new.comprador is not null then
    perform public.limpiar_actividad();
    insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id)
    values (new.sala_id, new.comprador, 'traspaso', new.jugador_id, new.precio, new.vendedor);
  end if;
  return new;
end $$;

-- function: apuntar_venta()

CREATE FUNCTION public.apuntar_venta() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: asegurar_duelos()

CREATE FUNCTION public.asegurar_duelos() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; j integer; arr uuid[]; u uuid; p uuid; bye uuid; cuantos integer; resto uuid[]; mejor uuid[] := '{}'; mejorc integer := 1000000; cand uuid[]; costek integer; k integer; i integer;
begin
  if uid is null then return; end if;
  select sala_id into sala from perfiles where id = uid;
  if sala is null then return; end if;
  select jo.n into j from jornadas jo
   where now() >= jo.cierre - interval '4 days' and now() < jo.cierre and jo.n >= coalesce((select valor from ajustes where clave = 'jornada_inicio'), 1)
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
  select d.a, 'duelo-' || j, 'resultados', 'Duelo de la semana',
         case when d.b is null then 'Esta semana descansas: tus puntos se comparan con la media de la sala.' else 'Esta semana te toca contra ' || (select nombre from perfiles where id = d.b) || '. Gana quien sume más puntos.' end
    from duelos d where d.sala_id = sala and d.jornada = j on conflict (user_id, clave) do nothing;
  insert into avisos (user_id, clave, tipo, titulo, texto)
  select d.b, 'duelo-' || j, 'resultados', 'Duelo de la semana', 'Esta semana te toca contra ' || (select nombre from perfiles where id = d.a) || '. Gana quien sume más puntos.'
    from duelos d where d.sala_id = sala and d.jornada = j and d.b is not null on conflict (user_id, clave) do nothing;
end $$;

-- function: blindar_jugador(text, integer)

CREATE FUNCTION public.blindar_jugador(p_jugador text, p_importe integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); adm boolean; imp integer; cl integer; tope integer; disp integer;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select es_admin into adm from perfiles where id = uid;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no blinda jugadores'; end if;
  perform pg_advisory_xact_lock(hashtext(uid::text));
  if not exists (select 1 from plantilla where user_id = uid and jugador_id = p_jugador) then raise exception 'Ese jugador no está en tu plantilla'; end if;
  imp := (round(coalesce(p_importe, 0) / 100.0) * 100)::integer;
  if imp < 1000 then raise exception 'Blindar cuesta como mínimo 1.000 €'; end if;
  cl := public.clausula_de(uid, p_jugador); tope := public.clausula_tope(uid, p_jugador);
  if cl >= tope then raise exception 'Ya está blindado al máximo (% €)', tope; end if;
  if cl + imp > tope then raise exception 'La cláusula no puede pasar de % €: como mucho puedes subirla % €', tope, tope - cl; end if;
  select saldo into disp from public.saldo_de(uid);
  if imp > disp then raise exception 'No tienes dinero suficiente: blindar cuesta % € y tienes % €', imp, disp; end if;
  update plantilla set blindaje = blindaje + imp where user_id = uid and jugador_id = p_jugador;
  insert into ventas (user_id, jugador_id, perdida) values (uid, p_jugador, imp);   -- el dinero del blindaje se pierde (cuenta como pérdida)
end $$;

-- function: caducar_ofertas()

CREATE FUNCTION public.caducar_ofertas() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record;
begin
  if auth.uid() is null then return; end if;
  for r in update ofertas_venta set estado = 'retirada', cerrada = now()
            where estado = 'activa' and creada <= now() - interval '7 days'
              and sala_id = (select sala_id from perfiles where id = auth.uid())
          returning id, vendedor, jugador_id, precio loop
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (r.vendedor, 'traspaso-caduca-' || r.id, 'traspaso',
            'Ha caducado tu oferta de ' || coalesce((select nombre from jugadores where id = r.jugador_id), 'un jugador'),
            'Nadie lo compró en 7 días por ' || public.fmt_eur(r.precio) || '. Sigue en tu plantilla; puedes volver a ofrecerlo desde su menú.')
    on conflict (user_id, clave) do nothing;
  end loop;
end $$;

-- function: cerrar_semanas()

CREATE FUNCTION public.cerrar_semanas() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: clausula_base(uuid, text)

CREATE FUNCTION public.clausula_base(p_user uuid, p_jugador text) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select (round(greatest(pl.precio_pagado, public.precio_jugador(pl.jugador_id))
                * (select valor from ajustes where clave = 'clausula_pct') / 100.0 / 100) * 100)::integer
    from plantilla pl where pl.user_id = p_user and pl.jugador_id = p_jugador
$$;

-- function: clausula_de(uuid, text)

CREATE FUNCTION public.clausula_de(p_user uuid, p_jugador text) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select least(public.clausula_base(p_user, p_jugador) + pl.blindaje, public.clausula_tope(p_user, p_jugador))
    from plantilla pl where pl.user_id = p_user and pl.jugador_id = p_jugador
$$;

-- function: clausula_tope(uuid, text)

CREATE FUNCTION public.clausula_tope(p_user uuid, p_jugador text) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select (round(greatest(pl.precio_pagado, public.precio_jugador(pl.jugador_id))
                * (select valor from ajustes where clave = 'clausula_max_pct') / 100.0 / 100) * 100)::integer
    from plantilla pl where pl.user_id = p_user and pl.jugador_id = p_jugador
$$;

-- function: clausulas_sala()

CREATE FUNCTION public.clausulas_sala() RETURNS TABLE(jugador_id text, user_id uuid, nombre text, clausula integer, tope integer, blindaje integer, protegido_hasta timestamp with time zone)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select p.jugador_id, p.user_id, pf.nombre, public.clausula_de(p.user_id, p.jugador_id), public.clausula_tope(p.user_id, p.jugador_id), p.blindaje,
         p.creado + ((select valor from ajustes where clave = 'clausula_proteccion_dias') * interval '1 day')
    from plantilla p join perfiles pf on pf.id = p.user_id
   where p.exclusivo and p.sala_id = public.mi_sala() and public.mi_sala() is not null
$$;

-- function: cobrar_venta()

CREATE FUNCTION public.cobrar_venta() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if current_setting('fantasy.traspaso', true) = '1' then return old; end if;
  if exists (select 1 from perfiles where id = old.user_id) then   -- no apuntar ventas al borrar un usuario
    insert into ventas (user_id, jugador_id, perdida) values (old.user_id, old.jugador_id, old.precio_pagado - public.cobro_venta(old.user_id, old.precio_pagado));
  end if;
  return old;
end $$;

-- function: cobro_venta(uuid, integer)

CREATE FUNCTION public.cobro_venta(uid uuid, pagado integer) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select case when public.entrenador_en(uid, (select min(n) from jornadas
                                                where n >= (select valor from ajustes where clave = 'jornada_inicio') and now() < cierre)) = 'ojeador'
              then pagado * 60 / 100 else pagado / 2 end
$$;

-- function: comprar_jugador(bigint)

CREATE FUNCTION public.comprar_jugador(p_oferta bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; o record; disp integer; pagado integer; nom text; comp text;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin, nombre into sala, adm, comp from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no hace traspasos'; end if;
  select * into o from ofertas_venta where id = p_oferta for update;
  if not found or o.estado <> 'activa' or o.sala_id <> sala or o.creada <= now() - interval '7 days' then raise exception 'Esa oferta ya no está disponible'; end if;
  if o.vendedor = uid then raise exception 'No puedes comprar a tu propio jugador'; end if;
  -- Bloqueos en orden fijo para que dos traspasos cruzados no se queden esperando el uno al otro.
  if uid::text < o.vendedor::text then
    perform pg_advisory_xact_lock(hashtext(uid::text)); perform pg_advisory_xact_lock(hashtext(o.vendedor::text));
  else
    perform pg_advisory_xact_lock(hashtext(o.vendedor::text)); perform pg_advisory_xact_lock(hashtext(uid::text));
  end if;
  select precio_pagado into pagado from plantilla where user_id = o.vendedor and jugador_id = o.jugador_id;
  if not found then raise exception 'Esa oferta ya no está disponible'; end if;
  select saldo into disp from public.saldo_de(uid);
  if o.precio > disp then raise exception 'No tienes dinero suficiente: cuesta % € y tienes % €', o.precio, disp; end if;
  select nombre into nom from jugadores where id = o.jugador_id;

  update ofertas_venta set estado = 'vendida', comprador = uid, cerrada = now() where id = o.id;   -- antes de borrar: así no se marca como retirada
  perform set_config('fantasy.traspaso', '1', true);
  perform set_config('fantasy.subasta', '1', true);      -- no cobra al precio de mercado: el precio es el de la oferta
  delete from plantilla where user_id = o.vendedor and jugador_id = o.jugador_id;
  insert into ventas (user_id, jugador_id, perdida) values (o.vendedor, o.jugador_id, pagado - o.precio);
  insert into plantilla (user_id, jugador_id, precio_pagado) values (uid, o.jugador_id, o.precio);   -- aquí saltan: plantilla llena, tope por equipo...
  perform set_config('fantasy.traspaso', '0', true);
  perform set_config('fantasy.subasta', '0', true);

  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (o.vendedor, 'traspaso-' || o.id, 'traspaso', 'Has vendido a ' || nom,
          comp || ' ha pagado ' || public.fmt_eur(o.precio) || ' por él. El dinero ya está en tu saldo.')
  on conflict (user_id, clave) do nothing;
end $$;

-- function: comprobar_alineacion()

CREATE FUNCTION public.comprobar_alineacion() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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
  select e.liga into lg from jugadores j join equipos e on e.id = j.equipo_id where j.id = new.jugador_id;
  if new.rol = 'reserva' then
    select count(*) into cuantos from alineaciones a
      join jugadores j on j.id = a.jugador_id join equipos e on e.id = j.equipo_id
     where a.user_id = new.user_id and a.jornada = new.jornada and a.rol = 'reserva' and e.liga = lg;
    if cuantos >= 1 then
      raise exception 'Ya tienes un reserva % en esta jornada', case when lg = 'F' then 'femenino' else 'masculino' end;
    end if;
  else
    select count(*) into cuantos from alineaciones
      where user_id = new.user_id and jornada = new.jornada and rol = 'titular';
    if cuantos >= 4 then raise exception 'Máximo 4 titulares por jornada'; end if;
    select count(*) into cuantos from alineaciones a
      join jugadores j on j.id = a.jugador_id join equipos e on e.id = j.equipo_id
     where a.user_id = new.user_id and a.jornada = new.jornada and a.rol = 'titular' and e.liga = lg;
    if cuantos >= 2 then
      raise exception 'Máximo 2 titulares %', case when lg = 'F' then 'femeninas' else 'masculinos' end;
    end if;
  end if;
  return new;
end $$;

-- function: comprobar_plantilla()

CREATE FUNCTION public.comprobar_plantilla() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: comprobar_ventana()

CREATE FUNCTION public.comprobar_ventana() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare n int := case when tg_op = 'DELETE' then old.jornada else new.jornada end;
begin
  if current_user in ('authenticated', 'anon') and not coalesce(public.jornada_editable(n), false) then
    raise exception 'La alineación solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

-- function: crear_sala(text)

CREATE FUNCTION public.crear_sala(p_nombre text) RETURNS TABLE(sala_id uuid, sala_nombre text, sala_codigo text)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador puede crear salas'; end if;
  return query insert into salas (nombre) values (trim(p_nombre))
    returning salas.id, salas.nombre, salas.codigo;
end $$;

-- function: disponibilidad_fichaje()

CREATE FUNCTION public.disponibilidad_fichaje() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare adm boolean;
begin
  if current_setting('fantasy.subasta', true) = '1' then return new; end if;
  perform public.procesar_mercado();   -- por si había una subasta cerrada sin resolver
  select es_admin into adm from perfiles where id = new.user_id;
  if coalesce(adm, false) then return new; end if;
  if public.jugador_oculto(new.jugador_id) then
    raise exception 'Ese jugador todavía está oculto: se liberará más adelante';
  end if;
  if exists (select 1 from subastas s where s.jugador_id = new.jugador_id and s.cierra > now()) then
    raise exception 'Ese jugador está en subasta: haz una puja';
  end if;
  return new;
end $$;

-- function: duelos_sala()

CREATE FUNCTION public.duelos_sala() RETURNS TABLE(id bigint, jornada integer, a uuid, a_nombre text, b uuid, b_nombre text, estado text, pts_a integer, pts_b integer, ganador uuid, premio_a integer, premio_b integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select d.id, d.jornada, d.a, pa.nombre, d.b, pb.nombre, d.estado, d.pts_a, d.pts_b, d.ganador, d.premio_a, d.premio_b
    from duelos d join perfiles pa on pa.id = d.a left join perfiles pb on pb.id = d.b
   where d.sala_id = (select sala_id from perfiles where id = auth.uid())
   order by d.jornada desc, d.id limit 400
$$;

-- function: entrenador_en(uuid, integer)

CREATE FUNCTION public.entrenador_en(uid uuid, n integer) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select e.entrenador from entrenadores_semana e where e.user_id = uid and e.jornada <= n order by e.jornada desc limit 1
$$;

-- function: enviar_quiniela(integer, json)

CREATE FUNCTION public.enviar_quiniela(p_semana integer, p_picks json) RETURNS void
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

-- function: es_admin()

CREATE FUNCTION public.es_admin() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce((select es_admin from perfiles where id = auth.uid()), false)
$$;

-- function: exclusividad_fichaje()

CREATE FUNCTION public.exclusividad_fichaje() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare sala uuid; admin boolean; dueno text;
begin
  select sala_id, es_admin into sala, admin from perfiles where id = new.user_id;
  new.sala_id := sala;
  new.exclusivo := sala is not null and not coalesce(admin, false);
  if new.exclusivo then
    perform pg_advisory_xact_lock(hashtext(sala::text || new.jugador_id));   -- dos fichajes a la vez: solo gana uno
    select pf.nombre into dueno from plantilla p join perfiles pf on pf.id = p.user_id
     where p.sala_id = sala and p.jugador_id = new.jugador_id and p.exclusivo limit 1;
    if dueno is not null then
      raise exception 'Ese jugador ya ha sido fichado por % en tu sala', dueno;
    end if;
  end if;
  return new;
end $$;

-- function: fichados_sala()

CREATE FUNCTION public.fichados_sala() RETURNS TABLE(jugador_id text, entrenador text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select p.jugador_id, pf.nombre
    from plantilla p join perfiles pf on pf.id = p.user_id
   where p.exclusivo and p.sala_id = public.mi_sala() and public.mi_sala() is not null
$$;

-- function: fijar_alineacion(integer)

CREATE FUNCTION public.fijar_alineacion(p_jornada integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'La alineación solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  perform public.materializar_alineacion(auth.uid(), p_jornada);
end $$;

-- function: fijar_valoraciones()

CREATE FUNCTION public.fijar_valoraciones() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n integer;
begin
  with st as (
    select j.id, e.categoria as cat, coalesce(sum(r.jugados + r.jug_ap), 0) as jug, coalesce(sum(r.ganados + r.gan_ap), 0) as gan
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

-- function: fmt_eur(integer)

CREATE FUNCTION public.fmt_eur(n integer) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select replace(to_char(n, 'FM999,999,999'), ',', '.') || ' €' $$;

-- function: hacer_oferta(text, integer)

CREATE FUNCTION public.hacer_oferta(p_jugador text, p_precio integer) RETURNS void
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
  if jor is null then raise exception 'Solo puedes ofertar con la alineación del rival a la vista: desde el viernes a las 00:00 hasta el domingo'; end if;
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
    if usados >= maxsem then raise exception 'Solo puedes pagar % cláusula% por semana', maxsem, case when maxsem = 1 then '' else 's' end; end if;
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

-- function: info_sala(text)

CREATE FUNCTION public.info_sala(p_codigo text) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select nombre from salas where codigo = lower(trim(p_codigo))
$$;

-- function: jornada_editable(integer)

CREATE FUNCTION public.jornada_editable(p_jornada integer) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select now() >= ((j.fin - 6)::timestamp at time zone 'Europe/Madrid') and now() < j.cierre
         and j.n >= (select valor from ajustes where clave = 'jornada_inicio')
    from jornadas j where j.n = p_jornada
$$;

-- function: jugador_oculto(text)

CREATE FUNCTION public.jugador_oculto(pid text) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select coalesce((select public.tanda_abre(l.tanda) > now() from liberacion l where l.jugador_id = pid), false)
$$;

-- function: limpiar_actividad()

CREATE FUNCTION public.limpiar_actividad() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare hoy integer := current_date - date '1970-01-01';
begin
  update ajustes set valor = hoy where clave = 'actividad_limpieza' and valor < hoy;
  if found then delete from actividad where creado < now() - interval '60 days'; end if;
end $$;

-- function: limpiar_plantilla()

CREATE FUNCTION public.limpiar_plantilla() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare t int;
begin
  select min(n) into t from jornadas where n >= (select valor from ajustes where clave = 'jornada_inicio') and now() < cierre;
  if t is not null then perform public.materializar_alineacion(old.user_id, t, old.jugador_id); end if;
  delete from alineaciones a using jornadas j
   where a.user_id = old.user_id and a.jugador_id = old.jugador_id and j.n = a.jornada and now() < j.cierre;
  return old;
end $$;

-- function: marcar_fijada()

CREATE FUNCTION public.marcar_fijada() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into alineaciones_fijadas (user_id, jornada) values (new.user_id, new.jornada) on conflict do nothing;
  return new;
end $$;

-- function: materializar_alineacion(uuid, integer, text)

CREATE FUNCTION public.materializar_alineacion(p_user uuid, p_jornada integer, p_excluir text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare src int;
begin
  if exists (select 1 from alineaciones_fijadas where user_id = p_user and jornada = p_jornada) then return; end if;
  select max(jornada) into src from alineaciones_fijadas where user_id = p_user and jornada < p_jornada;
  insert into alineaciones_fijadas (user_id, jornada) values (p_user, p_jornada) on conflict do nothing;
  if src is null then return; end if;
  insert into alineaciones (user_id, jornada, jugador_id, rol, capitan)
    select a.user_id, p_jornada, a.jugador_id, a.rol, a.capitan
      from alineaciones a
     where a.user_id = p_user and a.jornada = src
       and a.jugador_id is distinct from p_excluir
       and exists (select 1 from plantilla p where p.user_id = a.user_id and p.jugador_id = a.jugador_id)
     order by (a.rol = 'titular') desc;
end $$;

-- function: mercado_estado()

CREATE FUNCTION public.mercado_estado() RETURNS json
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: mi_sala()

CREATE FUNCTION public.mi_sala() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select sala_id from perfiles where id = auth.uid()
$$;

-- function: mi_saldo()

CREATE FUNCTION public.mi_saldo() RETURNS TABLE(saldo integer, ingresos integer, gastado integer, perdido integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public.procesar_mercado();
  return query select * from public.saldo_de(auth.uid());
end $$;

-- function: misma_sala(uuid)

CREATE FUNCTION public.misma_sala(uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select exists (
    select 1 from perfiles p
    where p.id = uid and p.sala_id is not null
      and p.sala_id = (select sala_id from perfiles where id = auth.uid())
  )
$$;

-- function: mover_jugador(uuid, uuid, text, integer)

CREATE FUNCTION public.mover_jugador(p_vendedor uuid, p_comprador uuid, p_jugador text, p_precio integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare pagado integer; disp integer;
begin
  -- Bloqueos en orden fijo para que dos movimientos cruzados no se esperen el uno al otro.
  if p_comprador::text < p_vendedor::text then
    perform pg_advisory_xact_lock(hashtext(p_comprador::text)); perform pg_advisory_xact_lock(hashtext(p_vendedor::text));
  else
    perform pg_advisory_xact_lock(hashtext(p_vendedor::text)); perform pg_advisory_xact_lock(hashtext(p_comprador::text));
  end if;
  select precio_pagado into pagado from plantilla where user_id = p_vendedor and jugador_id = p_jugador;
  if not found then raise exception 'Ese jugador ya no está en esa plantilla'; end if;
  select saldo into disp from public.saldo_de(p_comprador);
  if p_precio > disp then raise exception 'No tienes dinero suficiente: cuesta % € y tienes % €', p_precio, disp; end if;
  perform set_config('fantasy.traspaso', '1', true);
  perform set_config('fantasy.subasta', '1', true);
  delete from plantilla where user_id = p_vendedor and jugador_id = p_jugador;
  insert into ventas (user_id, jugador_id, perdida) values (p_vendedor, p_jugador, pagado - p_precio);
  insert into plantilla (user_id, jugador_id, precio_pagado) values (p_comprador, p_jugador, p_precio);   -- aquí saltan: plantilla llena, tope por equipo...
  perform set_config('fantasy.traspaso', '0', true);
  perform set_config('fantasy.subasta', '0', true);
  -- Las ofertas de compra pendientes sobre ese jugador a su antiguo dueño ya no tienen sentido.
  update ofertas_compra set estado = 'retirada', cerrada = now() where jugador_id = p_jugador and vendedor = p_vendedor and estado = 'pendiente';
end $$;

-- function: ofertas_compra_mias()

CREATE FUNCTION public.ofertas_compra_mias() RETURNS TABLE(id bigint, tipo text, jugador_id text, precio integer, es_clausula boolean, vendedor_id uuid, vendedor text, resuelve timestamp with time zone, clausula integer, cuantas integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select o.id, 'mia'::text, o.jugador_id, o.precio, o.es_clausula, o.vendedor, v.nombre,
         ((j.fin + 1)::timestamp at time zone 'Europe/Madrid'), public.clausula_de(o.vendedor, o.jugador_id), 1
    from ofertas_compra o join perfiles v on v.id = o.vendedor join jornadas j on j.n = o.jornada
   where o.estado = 'pendiente' and o.comprador = auth.uid()
  union all
  select 0::bigint, 'recibida'::text, o.jugador_id, null::integer, false, o.vendedor, null::text,
         min((j.fin + 1)::timestamp at time zone 'Europe/Madrid'), public.clausula_de(o.vendedor, o.jugador_id), count(*)::integer
    from ofertas_compra o join jornadas j on j.n = o.jornada
   where o.estado = 'pendiente' and o.vendedor = auth.uid()
   group by o.jugador_id, o.vendedor
$$;

-- function: ofertas_sala()

CREATE FUNCTION public.ofertas_sala() RETURNS TABLE(id bigint, jugador_id text, precio integer, vendedor_id uuid, vendedor text, creada timestamp with time zone, caduca timestamp with time zone)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select o.id, o.jugador_id, o.precio, o.vendedor, p.nombre, o.creada, o.creada + interval '7 days'
    from ofertas_venta o join perfiles p on p.id = o.vendedor
   where o.estado = 'activa' and o.creada > now() - interval '7 days'
     and o.sala_id = (select sala_id from perfiles where id = auth.uid())
   order by o.creada desc
$$;

-- function: ofrecer_jugador(text, integer)

CREATE FUNCTION public.ofrecer_jugador(p_jugador text, p_precio integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; nominal integer; minimo integer; maximo integer;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no hace traspasos'; end if;
  if not exists (select 1 from plantilla where user_id = uid and jugador_id = p_jugador) then
    raise exception 'Ese jugador no está en tu plantilla';
  end if;
  nominal := public.precio_jugador(p_jugador);
  minimo := (nominal + 1) / 2; maximo := nominal * 3;
  if p_precio is null or p_precio < minimo or p_precio > maximo then
    raise exception 'El precio tiene que estar entre % € y % € (de la mitad al triple de su valor)', minimo, maximo;
  end if;
  update ofertas_venta set precio = p_precio, creada = now()
   where vendedor = uid and jugador_id = p_jugador and estado = 'activa';
  if not found then
    insert into ofertas_venta (sala_id, vendedor, jugador_id, precio) values (sala, uid, p_jugador, p_precio);
  end if;
end $$;

-- function: pagar_clausula(text)

CREATE FUNCTION public.pagar_clausula(p_jugador text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare own uuid; sala uuid;
begin
  select sala_id into sala from perfiles where id = auth.uid();
  select p.user_id into own from plantilla p where p.jugador_id = p_jugador and p.exclusivo and p.sala_id = sala;
  if not found then raise exception 'Ese jugador no está fichado por nadie de tu sala: puedes ficharlo directamente'; end if;
  perform public.hacer_oferta(p_jugador, public.clausula_de(own, p_jugador));
end $$;

-- function: pagar_fichaje()

CREATE FUNCTION public.pagar_fichaje() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare precio integer; s integer;
begin
  if current_setting('fantasy.subasta', true) = '1' then return new; end if;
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

-- function: patrimonios_sala()

CREATE FUNCTION public.patrimonios_sala() RETURNS TABLE(user_id uuid, patrimonio integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select p.id,
         ( (select saldo from public.saldo_de(p.id))
           + coalesce((select sum(public.precio_jugador(pl.jugador_id)) from plantilla pl where pl.user_id = p.id), 0)
         )::integer
  from perfiles p
  where p.sala_id is not null
    and p.sala_id = (select sala_id from perfiles where id = auth.uid())
$$;

-- function: patrocinador_en(uuid, integer)

CREATE FUNCTION public.patrocinador_en(uid uuid, n integer) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select e.patrocinador from patrocinio_semana e where e.user_id = uid and e.jornada <= n order by e.jornada desc limit 1
$$;

-- function: poner_capitan(integer, text)

CREATE FUNCTION public.poner_capitan(p_jornada integer, p_jugador text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'La alineación solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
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

-- function: poner_entrenador(integer, text, text)

CREATE FUNCTION public.poner_entrenador(p_jornada integer, p_entrenador text, p_tactica text DEFAULT NULL::text) RETURNS void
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
    raise exception 'El entrenador y la táctica solo se pueden cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  perform pg_advisory_xact_lock(hashtext('entrenador' || uid::text));
  select * into fila from entrenadores_semana where user_id = uid and jornada = p_jornada;
  if found then
    if fila.entrenador is not distinct from p_entrenador and fila.tactica is not distinct from p_tactica then return; end if;
    if fila.cambios >= 1 then raise exception 'Ya has cambiado de entrenador o de táctica esta semana: puedes volver a hacerlo la semana que viene'; end if;
    update entrenadores_semana set entrenador = p_entrenador, tactica = p_tactica, cambios = cambios + 1 where user_id = uid and jornada = p_jornada;
  else
    h_ent := public.entrenador_en(uid, p_jornada - 1); h_tac := public.tactica_en(uid, p_jornada - 1);
    if h_ent is not distinct from p_entrenador and h_tac is not distinct from p_tactica then return; end if;
    insert into entrenadores_semana (user_id, jornada, entrenador, cambios, tactica) values (uid, p_jornada, p_entrenador, 1, p_tactica);
  end if;
end $$;

-- function: poner_patrocinador(integer, text)

CREATE FUNCTION public.poner_patrocinador(p_jornada integer, p_patrocinador text) RETURNS void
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

-- function: porra_estado()

CREATE FUNCTION public.porra_estado() RETURNS json
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: porra_json(integer, uuid)

CREATE FUNCTION public.porra_json(p_semana integer, uid uuid) RETURNS json
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: porra_semana(integer)

CREATE FUNCTION public.porra_semana(p_semana integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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

-- function: precio_de(integer)

CREATE FUNCTION public.precio_de(v integer) RETURNS integer
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select (round(
    (select valor from ajustes where clave = 'precio_base')
    * exp((select valor from ajustes where clave = 'precio_pendiente') / 1000.0 * v) / 100.0) * 100)::integer
$$;

-- function: precio_jugador(text)

CREATE FUNCTION public.precio_jugador(pid text) RETURNS integer
    LANGUAGE plpgsql STABLE
    SET search_path TO 'public'
    AS $$
declare v integer; cat text; base integer;
begin
  select j.valoracion, e.categoria into v, cat from jugadores j join equipos e on e.id = j.equipo_id where j.id = pid;
  base := public.precio_de(coalesce(v, 0));
  if cat = 'H' then
    return (round(base * (select valor from ajustes where clave = 'honor_precio_pct') / 100.0 / 100.0) * 100)::integer;
  end if;
  return base;
end $$;

-- function: procesar_mercado()

CREATE FUNCTION public.procesar_mercado() RETURNS void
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
       order by x.gan desc, case when x.jug = 0 then 0 else x.gan::numeric / x.jug end desc, x.jugador_id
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

-- function: pujar(text, integer)

CREATE FUNCTION public.pujar(pid text, cantidad integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; s record; minimo integer; actual integer; disp integer;
        maxp integer; maxe integer; cuantos integer; mismo integer; eq text;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  perform public.procesar_mercado();
  select sala_id, es_admin into sala, adm from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador ficha directamente, no puja'; end if;
  select * into s from subastas where jugador_id = pid;
  if not found or s.abre > now() or s.cierra <= now() then raise exception 'Ese jugador no está en subasta'; end if;
  minimo := public.precio_jugador(pid);
  if cantidad is null or cantidad <= minimo then
    raise exception 'La puja tiene que superar el valor del jugador (% €)', minimo;
  end if;
  perform pg_advisory_xact_lock(hashtext(uid::text));
  if exists (select 1 from plantilla where user_id = uid and jugador_id = pid)
     or exists (select 1 from plantilla where sala_id = sala and jugador_id = pid and exclusivo) then
    raise exception 'Ese jugador ya ha sido fichado en tu sala';
  end if;
  select importe into actual from pujas where user_id = uid and jugador_id = pid and estado = 'activa';
  if actual is not null and cantidad <= actual then
    raise exception 'Tu puja actual es de % €: tienes que subirla', actual;
  end if;
  select saldo into disp from public.saldo_de(uid);
  if cantidad > disp + coalesce(actual, 0) then
    raise exception 'No tienes dinero suficiente: pujas % € y tienes % € disponibles', cantidad, disp + coalesce(actual, 0);
  end if;
  select valor into maxp from ajustes where clave = 'max_plantilla';
  select valor into maxe from ajustes where clave = 'max_por_equipo';
  select count(*) into cuantos from plantilla where user_id = uid;
  if cuantos >= maxp then raise exception 'Tu plantilla ya tiene % jugadores', maxp; end if;
  select equipo_id into eq from jugadores where id = pid;
  select count(*) into mismo from plantilla p join jugadores j on j.id = p.jugador_id where p.user_id = uid and j.equipo_id = eq;
  if mismo >= maxe then raise exception 'Máximo % jugadores del mismo equipo en tu plantilla', maxe; end if;
  insert into pujas (sala_id, user_id, jugador_id, importe) values (sala, uid, pid, cantidad)
  on conflict (user_id, jugador_id) do update set importe = excluded.importe, actualizada = now() where pujas.estado = 'activa';
end $$;

-- function: reaccionar(bigint, text)

CREATE FUNCTION public.reaccionar(p_actividad bigint, p_emoji text) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare yo uuid := auth.uid(); mi_sala uuid; a record; actual text;
begin
  if yo is null then raise exception 'Inicia sesión'; end if;
  select sala_id into mi_sala from perfiles where id = yo and not coalesce(es_admin, false);
  if mi_sala is null then raise exception 'No puedes reaccionar'; end if;
  select * into a from actividad where id = p_actividad and sala_id = mi_sala;
  if not found then raise exception 'Ese movimiento ya no está'; end if;
  if a.user_id = yo then raise exception 'No puedes reaccionar a tus propios movimientos'; end if;
  select emoji into actual from reacciones where actividad_id = p_actividad and user_id = yo;
  if p_emoji is null or p_emoji = '' or p_emoji = actual then
    delete from reacciones where actividad_id = p_actividad and user_id = yo;
    return '';
  end if;
  if p_emoji not in ('👏', '🔥', '😂', '😱', '💸', '😭') then raise exception 'Reacción no válida'; end if;
  insert into reacciones (actividad_id, user_id, emoji) values (p_actividad, yo, p_emoji)
    on conflict (actividad_id, user_id) do update set emoji = excluded.emoji, creado = now();
  return p_emoji;
end $$;

-- function: reacciones_sala()

CREATE FUNCTION public.reacciones_sala() RETURNS TABLE(actividad_id bigint, emoji text, user_id uuid, nombre text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select r.actividad_id, r.emoji, r.user_id, p.nombre
    from reacciones r
    join actividad a on a.id = r.actividad_id
    join perfiles p on p.id = r.user_id
   where a.sala_id = (select sala_id from perfiles where id = auth.uid())
     and a.creado > now() - interval '30 days'
   order by r.creado
$$;

-- function: rellenar_semana()

CREATE FUNCTION public.rellenar_semana() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if new.semana is null then new.semana := public.semana_de(new.fecha); end if;
  return new;
end $$;

-- function: resolver_duelos()

CREATE FUNCTION public.resolver_duelos() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare d record; pa integer; pb integer; gan uuid; prem integer; empate integer; hechos integer := 0; media numeric; na text; nb text;
begin
  if auth.uid() is null then return 0; end if;
  if not pg_try_advisory_xact_lock(hashtext('resolver_duelos')) then return 0; end if;
  select valor into prem from ajustes where clave = 'duelo_premio';
  select valor into empate from ajustes where clave = 'duelo_empate';
  for d in select du.* from duelos du join jornadas j on j.n = du.jornada
            where du.estado = 'pendiente' and now() >= ((coalesce(j.fin, j.fecha) + 2)::timestamp at time zone 'Europe/Madrid')
              and exists (select 1 from resultados r where r.jornada = du.jornada)
            order by du.id for update of du loop
    pa := coalesce((select puntos from puntos_base where user_id = d.a and jornada = d.jornada), 0);
    if d.b is null then
      select coalesce(avg(coalesce((select puntos from puntos_base where user_id = p.id and jornada = d.jornada), 0)), 0) into media
        from perfiles p where p.sala_id = d.sala_id and not coalesce(p.es_admin, false);
      pb := round(media);
      gan := case when pa > media then d.a end;
    else
      pb := coalesce((select puntos from puntos_base where user_id = d.b and jornada = d.jornada), 0);
      gan := case when pa > pb then d.a when pb > pa then d.b end;
    end if;
    select nombre into na from perfiles where id = d.a;
    select nombre into nb from perfiles where id = d.b;
    update duelos set estado = 'resuelto', pts_a = pa, pts_b = pb, ganador = gan,
      premio_a = case when gan = d.a then prem when gan is null and d.b is not null then empate else 0 end,
      premio_b = case when gan = d.b then prem when gan is null and d.b is not null then empate else 0 end
     where id = d.id;
    insert into ventas (user_id, jugador_id, perdida)
    select x.u, 'duelo-' || d.jornada, -x.imp from (values (d.a, case when gan = d.a then prem when gan is null and d.b is not null then empate else 0 end),
                                                          (d.b, case when gan = d.b then prem when gan is null and d.b is not null then empate else 0 end)) as x(u, imp)
     where x.u is not null and x.imp > 0;
    insert into avisos (user_id, clave, tipo, titulo, texto)
    select x.u, 'duelo-res-' || d.id, 'resultados',
           case when d.b is null then (case when gan = d.a then 'Has superado a la media' else 'No has superado a la media' end)
                when gan is null then 'Duelo en tablas' when gan = x.u then 'Has ganado el duelo' else 'Has perdido el duelo' end,
           case when d.b is null then 'Tus ' || pa || ' puntos contra una media de ' || pb || '.' || (case when gan = d.a then ' Cobras ' || public.fmt_eur(prem) || '.' else '' end)
                else na || ' ' || pa || ' - ' || pb || ' ' || nb || (case when gan is null then '. Cada uno cobra ' || public.fmt_eur(empate) || '.' when gan = x.u then '. Cobras ' || public.fmt_eur(prem) || '.' else '.' end) end
      from (values (d.a), (d.b)) as x(u) where x.u is not null
    on conflict (user_id, clave) do nothing;
    hechos := hechos + 1;
  end loop;
  return hechos;
end $$;

-- function: resolver_ofertas_compra()

CREATE FUNCTION public.resolver_ofertas_compra() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare g record; o record; nom text; vend text; ok boolean; hechos integer := 0;
begin
  if auth.uid() is null then return 0; end if;
  if not pg_try_advisory_xact_lock(hashtext('resolver_ofertas')) then return 0; end if;
  for g in select distinct oc.jugador_id, oc.jornada from ofertas_compra oc join jornadas j on j.n = oc.jornada
            where oc.estado = 'pendiente' and now() >= ((j.fin + 1)::timestamp at time zone 'Europe/Madrid') order by oc.jornada loop
    select nombre into nom from jugadores where id = g.jugador_id;
    ok := false;
    for o in select oc.*, (oc.vendedor = (select p.user_id from plantilla p where p.jugador_id = g.jugador_id and p.exclusivo and p.sala_id = oc.sala_id)) as sigue
               from ofertas_compra oc
              where oc.jugador_id = g.jugador_id and oc.jornada = g.jornada and oc.estado = 'pendiente'
              order by oc.precio desc, oc.es_clausula desc, oc.id loop
      if ok then
        update ofertas_compra set estado = 'perdida', cerrada = now() where id = o.id;
        insert into avisos (user_id, clave, tipo, titulo, texto)
        values (o.comprador, 'oferta-perdida-' || o.id, 'traspaso', 'No has conseguido a ' || nom, 'Otra oferta fue más alta. Tus ' || public.fmt_eur(o.precio) || ' vuelven a estar libres.')
        on conflict (user_id, clave) do nothing;
      elsif not coalesce(o.sigue, false) then
        update ofertas_compra set estado = 'anulada', cerrada = now() where id = o.id;
      elsif o.precio < public.precio_jugador(o.jugador_id) + coalesce((select p.blindaje from plantilla p where p.user_id = o.vendedor and p.jugador_id = o.jugador_id), 0) then
        update ofertas_compra set estado = 'anulada', cerrada = now() where id = o.id;      -- el dueño lo blindó por encima de tu oferta
        insert into avisos (user_id, clave, tipo, titulo, texto)
        values (o.comprador, 'oferta-blindado-' || o.id, 'traspaso', nom || ' se ha blindado', 'Su dueño subió la cláusula y tu oferta de ' || public.fmt_eur(o.precio) || ' se queda corta. Tu dinero vuelve a estar libre.')
        on conflict (user_id, clave) do nothing;
      else
        update ofertas_compra set estado = 'ganada', cerrada = now() where id = o.id;      -- libera el bloqueo para poder cobrar
        begin
          perform public.mover_jugador(o.vendedor, o.comprador, o.jugador_id, o.precio);
          ok := true;
        exception when others then
          update ofertas_compra set estado = 'anulada', cerrada = now() where id = o.id;
          insert into avisos (user_id, clave, tipo, titulo, texto)
          values (o.comprador, 'oferta-anulada-' || o.id, 'traspaso', 'No se ha podido cerrar la oferta por ' || nom, sqlerrm)
          on conflict (user_id, clave) do nothing;
        end;
        if ok then
          hechos := hechos + 1;
          select nombre into vend from perfiles where id = o.comprador;
          perform public.limpiar_actividad();
          insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id)
          values (o.sala_id, o.comprador, case when o.es_clausula then 'clausula' else 'traspaso' end, o.jugador_id, o.precio, o.vendedor);
          if o.es_clausula then insert into clausulazos (sala_id, comprador, vendedor, jugador_id, importe) values (o.sala_id, o.comprador, o.vendedor, o.jugador_id, o.precio); end if;
          insert into avisos (user_id, clave, tipo, titulo, texto)
          values (o.comprador, 'oferta-ganada-' || o.id, 'traspaso', nom || ' es tuyo', 'Tu oferta de ' || public.fmt_eur(o.precio) || ' ha ganado. Ya está en tu plantilla.')
          on conflict (user_id, clave) do nothing;
          insert into avisos (user_id, clave, tipo, titulo, texto)
          values (o.vendedor, 'oferta-vendido-' || o.id, 'traspaso', 'Te han fichado a ' || nom, vend || ' se lo lleva por ' || public.fmt_eur(o.precio) || (case when o.es_clausula then ' (cláusula)' else '' end) || '. El dinero ya está en tu saldo.')
          on conflict (user_id, clave) do nothing;
        end if;
      end if;
    end loop;
  end loop;
  return hechos;
end $$;

-- function: retirar_oferta(text)

CREATE FUNCTION public.retirar_oferta(p_jugador text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  update ofertas_venta set estado = 'retirada', cerrada = now()
   where vendedor = auth.uid() and jugador_id = p_jugador and estado = 'activa';
end $$;

-- function: retirar_oferta_compra(bigint)

CREATE FUNCTION public.retirar_oferta_compra(p_id bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  update ofertas_compra set estado = 'retirada', cerrada = now() where id = p_id and comprador = auth.uid() and estado = 'pendiente';
end $$;

-- function: retirar_ofertas_al_salir()

CREATE FUNCTION public.retirar_ofertas_al_salir() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  update ofertas_venta set estado = 'retirada', cerrada = now()
   where vendedor = old.user_id and jugador_id = old.jugador_id and estado = 'activa';
  return old;
end $$;

-- function: retirar_puja(text)

CREATE FUNCTION public.retirar_puja(pid text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform public.procesar_mercado();
  delete from pujas p using subastas s
   where p.user_id = auth.uid() and p.jugador_id = pid and p.estado = 'activa' and s.jugador_id = p.jugador_id and s.cierra > now();
end $$;

-- function: saldo_de(uuid)

CREATE FUNCTION public.saldo_de(uid uuid) RETURNS TABLE(saldo integer, ingresos integer, gastado integer, perdido integer)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  with x as (
    select coalesce((select sum(euros) from puntos_base where user_id = uid), 0)::integer as ing,
           coalesce((select sum(precio_pagado) from plantilla where user_id = uid), 0)::integer as gas,
           coalesce((select sum(perdida) from ventas where user_id = uid), 0)::integer as per,
           coalesce((select sum(importe) from costes_base where user_id = uid), 0)::integer as cos,
           coalesce((select sum(premio) from quiniela_base where user_id = uid), 0)::integer
             + coalesce((select sum(coalesce(pago, 0) - importe) from apuestas_base where user_id = uid), 0)::integer as porra,
           coalesce((select sum(importe) from pujas where user_id = uid and estado = 'activa'), 0)::integer
             + coalesce((select sum(precio) from ofertas_compra where comprador = uid and estado = 'pendiente'), 0)::integer as res)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per - cos - res + porra, ing, gas, per from x
$$;

-- function: semana_de(date)

CREATE FUNCTION public.semana_de(f date) RETURNS integer
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select min(n) from jornadas where fin >= f
$$;

-- function: sincronizar_avisos()

CREATE FUNCTION public.sincronizar_avisos() RETURNS void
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
              'Se bloquea la alineación de la W' || to_char(r.fecha, 'IW') || case when r.cierre <= now() + interval '3 hours' then ' en menos de 3 horas' else ' en menos de 24 horas' end,
              'Tu alineación tiene ' || r.tit || ' de 4 titulares. Complétala antes del bloqueo.')
      on conflict (user_id, clave) do nothing;
    end if;
  end loop;

  -- Resultados de las últimas jornadas.
  for r in select pu.jornada, pu.puntos, pu.euros, j.fecha from puntos_usuario pu
            join jornadas j on j.n = pu.jornada
            where pu.user_id = uid and j.cierre > now() - interval '14 days' loop
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (uid, 'res-' || r.jornada, 'resultados', 'Resultados de la W' || to_char(r.fecha, 'IW'),
            'Sumaste ' || r.puntos || ' puntos' || case when r.euros > 0 then ' y ganaste ' || public.fmt_eur(r.euros) || ' para fichar' else '' end || '.')
    on conflict (user_id, clave) do nothing;
  end loop;
end $$;

-- function: tactica_en(uuid, integer)

CREATE FUNCTION public.tactica_en(uid uuid, n integer) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select e.tactica from entrenadores_semana e where e.user_id = uid and e.jornada <= n order by e.jornada desc limit 1
$$;

-- function: tanda_abre(integer)

CREATE FUNCTION public.tanda_abre(k integer) RETURNS timestamp with time zone
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select case when k <= 1 then '-infinity'::timestamptz else public.tanda_cierra(k - 1) end
$$;

-- function: tanda_cierra(integer)

CREATE FUNCTION public.tanda_cierra(k integer) RETURNS timestamp with time zone
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select ((fin + 2)::timestamp at time zone 'Europe/Madrid')
    from jornadas where n = (select valor from ajustes where clave = 'liberacion_inicio') + k - 1
$$;

-- function: unirse_sala(text)

CREATE FUNCTION public.unirse_sala(p_codigo text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare s uuid; actual uuid;
begin
  if auth.uid() is null then raise exception 'Inicia sesión primero'; end if;
  select sala_id into actual from perfiles where id = auth.uid();
  if not found then raise exception 'Primero crea tu perfil'; end if;
  if actual is not null then raise exception 'Ya estás en una sala'; end if;
  select id into s from salas where codigo = lower(trim(p_codigo));
  if s is null then raise exception 'El enlace de la sala no es válido'; end if;
  update perfiles set sala_id = s where id = auth.uid();
  return s;
end $$;

-- function: ventana_ofertas()

CREATE FUNCTION public.ventana_ofertas() RETURNS TABLE(jornada integer, resuelve timestamp with time zone)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select j.n, ((j.fin + 1)::timestamp at time zone 'Europe/Madrid')
    from jornadas j
   where now() >= j.cierre and now() < ((j.fin + 1)::timestamp at time zone 'Europe/Madrid')
   order by j.n limit 1
$$;

-- table: actividad

CREATE TABLE public.actividad (
    id bigint NOT NULL,
    sala_id uuid NOT NULL,
    user_id uuid NOT NULL,
    tipo text NOT NULL,
    jugador_id text NOT NULL,
    importe integer NOT NULL,
    otro_id uuid,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT actividad_tipo_check CHECK ((tipo = ANY (ARRAY['fichaje'::text, 'subasta'::text, 'traspaso'::text, 'venta'::text, 'clausula'::text])))
);

-- sequence: actividad_id_seq

ALTER TABLE public.actividad ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.actividad_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- table: ajustes

CREATE TABLE public.ajustes (
    clave text NOT NULL,
    valor integer NOT NULL
);

-- table: alineaciones

CREATE TABLE public.alineaciones (
    user_id uuid NOT NULL,
    jornada integer NOT NULL,
    jugador_id text NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    rol text DEFAULT 'titular'::text NOT NULL,
    capitan boolean DEFAULT false NOT NULL,
    CONSTRAINT alineaciones_rol_check CHECK ((rol = ANY (ARRAY['titular'::text, 'reserva'::text]))),
    CONSTRAINT capitan_solo_titular CHECK (((NOT capitan) OR (rol = 'titular'::text)))
);

-- table: alineaciones_fijadas

CREATE TABLE public.alineaciones_fijadas (
    user_id uuid NOT NULL,
    jornada integer NOT NULL
);

-- table: jornadas

CREATE TABLE public.jornadas (
    n integer NOT NULL,
    fecha date NOT NULL,
    cierre timestamp with time zone NOT NULL,
    fin date
);

-- view: alineacion_efectiva

CREATE VIEW public.alineacion_efectiva WITH (security_invoker='true') AS
 SELECT u.user_id,
    j.n AS jornada,
    a.jugador_id,
    a.rol,
    a.capitan
   FROM (((( SELECT DISTINCT alineaciones_fijadas.user_id
           FROM public.alineaciones_fijadas) u
     CROSS JOIN public.jornadas j)
     JOIN LATERAL ( SELECT max(f.jornada) AS src
           FROM public.alineaciones_fijadas f
          WHERE ((f.user_id = u.user_id) AND (f.jornada <= j.n))) s ON (true))
     JOIN public.alineaciones a ON (((a.user_id = u.user_id) AND (a.jornada = s.src))));

-- table: apuestas

CREATE TABLE public.apuestas (
    user_id uuid NOT NULL,
    semana integer NOT NULL,
    jornada integer NOT NULL,
    local text NOT NULL,
    ganador text NOT NULL,
    importe integer NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT apuestas_ganador_check CHECK ((ganador = ANY (ARRAY['L'::text, 'V'::text]))),
    CONSTRAINT apuestas_importe_check CHECK ((importe > 0))
);

-- table: partidos

CREATE TABLE public.partidos (
    jornada integer NOT NULL,
    fecha date NOT NULL,
    local text NOT NULL,
    visitante text NOT NULL,
    goles_local integer,
    goles_visitante integer,
    semana integer,
    CONSTRAINT partidos_check CHECK (((goles_local IS NULL) = (goles_visitante IS NULL)))
);

-- table: perfiles

CREATE TABLE public.perfiles (
    id uuid NOT NULL,
    nombre text NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    sala_id uuid,
    es_admin boolean DEFAULT false NOT NULL,
    CONSTRAINT perfiles_nombre_check CHECK (((char_length(nombre) >= 2) AND (char_length(nombre) <= 24)))
);

-- view: apuestas_base

CREATE VIEW public.apuestas_base AS
 WITH a AS (
         SELECT ap.user_id,
            ap.semana,
            ap.ganador,
            ap.importe,
            p.sala_id,
                CASE
                    WHEN (m.goles_local IS NULL) THEN NULL::text
                    WHEN (m.goles_local > m.goles_visitante) THEN 'L'::text
                    WHEN (m.goles_local < m.goles_visitante) THEN 'V'::text
                    ELSE 'E'::text
                END AS res
           FROM ((public.apuestas ap
             JOIN public.perfiles p ON ((p.id = ap.user_id)))
             JOIN public.partidos m ON (((m.jornada = ap.jornada) AND (m.local = ap.local))))
        ), t AS (
         SELECT a.user_id,
            a.semana,
            a.ganador,
            a.importe,
            a.sala_id,
            a.res,
            sum(a.importe) FILTER (WHERE (a.ganador = a.res)) OVER (PARTITION BY a.sala_id, a.semana) AS bote_g,
            sum(a.importe) FILTER (WHERE (a.ganador <> a.res)) OVER (PARTITION BY a.sala_id, a.semana) AS bote_p
           FROM a
        )
 SELECT user_id,
    semana,
    importe,
    ganador,
    res,
        CASE
            WHEN (res IS NULL) THEN NULL::integer
            WHEN ((res = 'E'::text) OR (COALESCE(bote_g, (0)::bigint) = 0) OR (COALESCE(bote_p, (0)::bigint) = 0)) THEN importe
            WHEN (ganador = res) THEN (importe + (floor((((importe)::numeric * (bote_p)::numeric) / (bote_g)::numeric)))::integer)
            ELSE 0
        END AS pago
   FROM t;

-- table: avisos

CREATE TABLE public.avisos (
    id bigint NOT NULL,
    user_id uuid NOT NULL,
    clave text NOT NULL,
    tipo text NOT NULL,
    titulo text NOT NULL,
    texto text DEFAULT ''::text NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    leido boolean DEFAULT false NOT NULL,
    CONSTRAINT avisos_tipo_check CHECK ((tipo = ANY (ARRAY['tanda'::text, 'puja'::text, 'cierre'::text, 'resultados'::text, 'traspaso'::text])))
);

-- sequence: avisos_id_seq

ALTER TABLE public.avisos ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.avisos_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- table: clausulazos

CREATE TABLE public.clausulazos (
    id bigint NOT NULL,
    sala_id uuid NOT NULL,
    comprador uuid NOT NULL,
    vendedor uuid,
    jugador_id text NOT NULL,
    importe integer NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL
);

-- sequence: clausulazos_id_seq

ALTER TABLE public.clausulazos ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.clausulazos_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- table: entrenadores_semana

CREATE TABLE public.entrenadores_semana (
    user_id uuid NOT NULL,
    jornada integer NOT NULL,
    entrenador text,
    cambios integer DEFAULT 1 NOT NULL,
    tactica text,
    CONSTRAINT entrenadores_semana_entrenador_check CHECK ((entrenador = ANY (ARRAY['contable'::text, 'capitan'::text, 'ojeador'::text, 'cantera'::text, 'fisio'::text, 'estratega'::text]))),
    CONSTRAINT entrenadores_semana_tactica_check CHECK ((tactica = ANY (ARRAY['ofensiva'::text, 'defensiva'::text])))
);

-- view: entrenador_ef

CREATE VIEW public.entrenador_ef AS
 SELECT u.user_id,
    j.n AS jornada,
    ( SELECT e.entrenador
           FROM public.entrenadores_semana e
          WHERE ((e.user_id = u.user_id) AND (e.jornada <= j.n))
          ORDER BY e.jornada DESC
         LIMIT 1) AS entrenador,
    ( SELECT e.tactica
           FROM public.entrenadores_semana e
          WHERE ((e.user_id = u.user_id) AND (e.jornada <= j.n))
          ORDER BY e.jornada DESC
         LIMIT 1) AS tactica
   FROM (( SELECT DISTINCT entrenadores_semana.user_id
           FROM public.entrenadores_semana) u
     CROSS JOIN public.jornadas j);

-- table: equipos

CREATE TABLE public.equipos (
    id text NOT NULL,
    corto text NOT NULL,
    nombre text NOT NULL,
    liga text DEFAULT 'M'::text NOT NULL,
    categoria text DEFAULT 'S'::text NOT NULL,
    grupo smallint,
    CONSTRAINT equipos_categoria_check CHECK ((categoria = ANY (ARRAY['S'::text, 'H'::text]))),
    CONSTRAINT equipos_liga_check CHECK ((liga = ANY (ARRAY['M'::text, 'F'::text])))
);

-- table: jugadores

CREATE TABLE public.jugadores (
    id text NOT NULL,
    nombre text NOT NULL,
    equipo_id text NOT NULL,
    valoracion smallint,
    CONSTRAINT jugadores_valoracion_check CHECK (((valoracion >= 0) AND (valoracion <= 100)))
);

-- table: patrocinio_semana

CREATE TABLE public.patrocinio_semana (
    user_id uuid NOT NULL,
    jornada integer NOT NULL,
    patrocinador text,
    cambios integer DEFAULT 1 NOT NULL,
    CONSTRAINT patrocinio_semana_patrocinador_check CHECK ((patrocinador = ANY (ARRAY['banco'::text, 'sportline'::text, 'aegis'::text, 'alcor'::text, 'valdes'::text])))
);

-- view: patrocinador_ef

CREATE VIEW public.patrocinador_ef AS
 SELECT u.user_id,
    j.n AS jornada,
    ( SELECT e.patrocinador
           FROM public.patrocinio_semana e
          WHERE ((e.user_id = u.user_id) AND (e.jornada <= j.n))
          ORDER BY e.jornada DESC
         LIMIT 1) AS patrocinador
   FROM (( SELECT DISTINCT patrocinio_semana.user_id
           FROM public.patrocinio_semana) u
     CROSS JOIN public.jornadas j);

-- table: resultados

CREATE TABLE public.resultados (
    jornada integer NOT NULL,
    jugador_id text NOT NULL,
    jugados integer NOT NULL,
    ganados integer NOT NULL,
    racha text DEFAULT ''::text NOT NULL,
    jug_ap integer DEFAULT 0 NOT NULL,
    gan_ap integer DEFAULT 0 NOT NULL,
    CONSTRAINT resultados_check CHECK (((ganados >= 0) AND (ganados <= jugados))),
    CONSTRAINT resultados_jugados_check CHECK ((jugados >= 0))
);

-- view: lineas_base

CREATE VIEW public.lineas_base AS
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
          WHERE ((m.semana = a.jornada) AND ((j.equipo_id = m.local) OR (j.equipo_id = m.visitante)) AND (m.goles_local IS NOT NULL) AND (EXTRACT(isodow FROM m.fecha) >= (5)::numeric)))) AS equipo_jugo,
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

-- table: semanas_rojas

CREATE TABLE public.semanas_rojas (
    user_id uuid NOT NULL,
    jornada integer NOT NULL,
    caja integer NOT NULL
);

-- view: cuentan_base

CREATE VIEW public.cuentan_base AS
 SELECT user_id,
    jornada,
    jugador_id,
    rol,
    capitan,
    liga,
    categoria,
    jug,
    gan,
    equipo_jugo,
    coach,
    tactica,
    patro,
    precio,
    (EXISTS ( SELECT 1
           FROM public.semanas_rojas z
          WHERE ((z.user_id = l.user_id) AND (z.jornada = l.jornada)))) AS roja
   FROM public.lineas_base l
  WHERE ((rol = 'titular'::text) OR (EXISTS ( SELECT 1
           FROM public.lineas_base x
          WHERE ((x.user_id = l.user_id) AND (x.jornada = l.jornada) AND (x.liga = l.liga) AND (x.rol = 'titular'::text) AND x.equipo_jugo AND (x.jug = 0)))));

-- view: costes_base

CREATE VIEW public.costes_base AS
 SELECT user_id,
    jornada,
    jugador_id,
    rol,
    (round(((((public.precio_jugador(jugador_id) * ( SELECT ajustes.valor
           FROM public.ajustes
          WHERE (ajustes.clave = 'coste_semanal_pct'::text))))::numeric *
        CASE
            WHEN (coach = 'contable'::text) THEN 0.5
            ELSE (1)::numeric
        END) / 100.0)))::integer AS importe
   FROM ( SELECT l.user_id,
            l.jornada,
            l.jugador_id,
            l.rol,
            l.coach
           FROM (public.lineas_base l
             JOIN public.jornadas j ON ((j.n = l.jornada)))
          WHERE ((l.rol = 'titular'::text) AND (now() >= j.cierre) AND (l.jornada >= ( SELECT ajustes.valor
                   FROM public.ajustes
                  WHERE (ajustes.clave = 'coste_jornada_inicio'::text))))
        UNION ALL
         SELECT c.user_id,
            c.jornada,
            c.jugador_id,
            c.rol,
            c.coach
           FROM (public.cuentan_base c
             JOIN public.jornadas j ON ((j.n = c.jornada)))
          WHERE ((c.rol = 'reserva'::text) AND (NOT c.roja) AND (c.coach IS DISTINCT FROM 'fisio'::text) AND (now() >= j.cierre) AND (c.jornada >= ( SELECT ajustes.valor
                   FROM public.ajustes
                  WHERE (ajustes.clave = 'coste_jornada_inicio'::text))))) u;

-- table: duelos

CREATE TABLE public.duelos (
    id bigint NOT NULL,
    sala_id uuid NOT NULL,
    jornada integer NOT NULL,
    a uuid NOT NULL,
    b uuid,
    estado text DEFAULT 'pendiente'::text NOT NULL,
    pts_a integer,
    pts_b integer,
    ganador uuid,
    premio_a integer DEFAULT 0 NOT NULL,
    premio_b integer DEFAULT 0 NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT duelos_estado_check CHECK ((estado = ANY (ARRAY['pendiente'::text, 'resuelto'::text])))
);

-- sequence: duelos_id_seq

ALTER TABLE public.duelos ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.duelos_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- table: liberacion

CREATE TABLE public.liberacion (
    jugador_id text NOT NULL,
    tanda smallint NOT NULL,
    CONSTRAINT liberacion_tanda_check CHECK (((tanda >= 1) AND (tanda <= 10)))
);

-- table: ofertas_compra

CREATE TABLE public.ofertas_compra (
    id bigint NOT NULL,
    sala_id uuid NOT NULL,
    comprador uuid NOT NULL,
    vendedor uuid NOT NULL,
    jugador_id text NOT NULL,
    jornada integer NOT NULL,
    precio integer NOT NULL,
    es_clausula boolean DEFAULT false NOT NULL,
    estado text DEFAULT 'pendiente'::text NOT NULL,
    creada timestamp with time zone DEFAULT now() NOT NULL,
    cerrada timestamp with time zone,
    CONSTRAINT ofertas_compra_estado_check CHECK ((estado = ANY (ARRAY['pendiente'::text, 'ganada'::text, 'perdida'::text, 'retirada'::text, 'anulada'::text]))),
    CONSTRAINT ofertas_compra_precio_check CHECK ((precio > 0))
);

-- sequence: ofertas_compra_id_seq

ALTER TABLE public.ofertas_compra ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.ofertas_compra_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- table: ofertas_venta

CREATE TABLE public.ofertas_venta (
    id bigint NOT NULL,
    sala_id uuid NOT NULL,
    vendedor uuid NOT NULL,
    jugador_id text NOT NULL,
    precio integer NOT NULL,
    estado text DEFAULT 'activa'::text NOT NULL,
    comprador uuid,
    creada timestamp with time zone DEFAULT now() NOT NULL,
    cerrada timestamp with time zone,
    CONSTRAINT ofertas_venta_estado_check CHECK ((estado = ANY (ARRAY['activa'::text, 'vendida'::text, 'retirada'::text]))),
    CONSTRAINT ofertas_venta_precio_check CHECK ((precio > 0))
);

-- sequence: ofertas_venta_id_seq

ALTER TABLE public.ofertas_venta ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.ofertas_venta_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- table: plantilla

CREATE TABLE public.plantilla (
    user_id uuid NOT NULL,
    jugador_id text NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    precio_pagado integer DEFAULT 0 NOT NULL,
    sala_id uuid,
    exclusivo boolean DEFAULT false NOT NULL,
    blindaje integer DEFAULT 0 NOT NULL,
    CONSTRAINT plantilla_blindaje_check CHECK ((blindaje >= 0))
);

-- table: porra_partidos

CREATE TABLE public.porra_partidos (
    semana integer NOT NULL,
    tipo text NOT NULL,
    jornada integer NOT NULL,
    local text NOT NULL,
    CONSTRAINT porra_partidos_tipo_check CHECK ((tipo = ANY (ARRAY['quiniela'::text, 'apuesta'::text])))
);

-- table: pujas

CREATE TABLE public.pujas (
    id bigint NOT NULL,
    sala_id uuid NOT NULL,
    user_id uuid NOT NULL,
    jugador_id text NOT NULL,
    importe integer NOT NULL,
    estado text DEFAULT 'activa'::text NOT NULL,
    creada timestamp with time zone DEFAULT now() NOT NULL,
    actualizada timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT pujas_estado_check CHECK ((estado = ANY (ARRAY['activa'::text, 'ganada'::text, 'perdida'::text, 'sin_plaza'::text]))),
    CONSTRAINT pujas_importe_check CHECK ((importe > 0))
);

-- sequence: pujas_id_seq

ALTER TABLE public.pujas ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.pujas_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- view: puntos_base

CREATE VIEW public.puntos_base AS
 WITH p AS (
         SELECT c.user_id,
            c.jornada,
            c.categoria,
            c.coach,
            c.rol,
            c.gan,
            c.jug,
            c.patro,
            c.precio,
            ((((c.gan)::numeric *
                CASE
                    WHEN c.capitan THEN
                    CASE
                        WHEN (c.coach = 'capitan'::text) THEN 2.5
                        ELSE (2)::numeric
                    END
                    WHEN ((c.rol = 'reserva'::text) AND (c.coach = 'estratega'::text)) THEN 1.5
                    ELSE (1)::numeric
                END) *
                CASE c.tactica
                    WHEN 'ofensiva'::text THEN ((( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_of_vic'::text)))::numeric / 10.0)
                    WHEN 'defensiva'::text THEN ((( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_de_vic'::text)))::numeric / 10.0)
                    ELSE (( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'puntos_victoria'::text)))::numeric
                END) + ((GREATEST((c.jug - c.gan), 0))::numeric *
                CASE c.tactica
                    WHEN 'ofensiva'::text THEN (((- ( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_of_der'::text))))::numeric / 10.0)
                    WHEN 'defensiva'::text THEN ((( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_de_jug'::text)))::numeric / 10.0)
                    ELSE (0)::numeric
                END)) AS pts
           FROM public.cuentan_base c
          WHERE (NOT c.roja)
        )
 SELECT user_id,
    jornada,
    (round(sum(pts)))::bigint AS puntos,
    ((round(((sum((pts * (
        CASE
            WHEN (categoria = 'H'::text) THEN
            CASE
                WHEN (coach = 'cantera'::text) THEN 75
                ELSE ( SELECT ajustes.valor
                   FROM public.ajustes
                  WHERE (ajustes.clave = 'honor_puntos_pct'::text))
            END
            ELSE 100
        END)::numeric)) * (COALESCE(( SELECT ajustes.valor
           FROM public.ajustes
          WHERE (ajustes.clave = 'euros_por_punto'::text)), 0))::numeric) / 100.0)))::integer + (COALESCE(
        CASE max(patro)
            WHEN 'banco'::text THEN (( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_banco'::text)))::numeric
            WHEN 'sportline'::text THEN ((sum(gan) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_sportline'::text))))::numeric
            WHEN 'aegis'::text THEN ((sum(GREATEST((jug - gan), 0)) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_aegis'::text))))::numeric
            WHEN 'alcor'::text THEN ((count(*) FILTER (WHERE ((categoria = 'H'::text) AND (jug > 0))) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_alcor'::text))))::numeric
            WHEN 'valdes'::text THEN round((((COALESCE(sum(precio) FILTER (WHERE (rol = 'titular'::text)), (0)::bigint) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_valdes'::text))))::numeric / 1000.0))
            ELSE NULL::numeric
        END, (0)::numeric))::integer) AS euros
   FROM p
  GROUP BY user_id, jornada;

-- view: puntos_usuario

CREATE VIEW public.puntos_usuario AS
 SELECT p.id AS user_id,
    p.nombre,
    b.jornada,
    b.puntos,
    b.euros
   FROM (public.puntos_base b
     JOIN public.perfiles p ON ((p.id = b.user_id)))
  WHERE ((p.sala_id IS NOT NULL) AND (p.sala_id = public.mi_sala()));

-- table: quiniela_picks

CREATE TABLE public.quiniela_picks (
    user_id uuid NOT NULL,
    semana integer NOT NULL,
    jornada integer NOT NULL,
    local text NOT NULL,
    ganador text NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT quiniela_picks_ganador_check CHECK ((ganador = ANY (ARRAY['L'::text, 'V'::text])))
);

-- view: quiniela_base

CREATE VIEW public.quiniela_base AS
 SELECT k.user_id,
    k.semana,
    (count(*) FILTER (WHERE (k.ganador =
        CASE
            WHEN (m.goles_local > m.goles_visitante) THEN 'L'::text
            WHEN (m.goles_local < m.goles_visitante) THEN 'V'::text
            ELSE NULL::text
        END)))::integer AS aciertos,
    ((count(*) FILTER (WHERE (k.ganador =
        CASE
            WHEN (m.goles_local > m.goles_visitante) THEN 'L'::text
            WHEN (m.goles_local < m.goles_visitante) THEN 'V'::text
            ELSE NULL::text
        END)) * ( SELECT ajustes.valor
           FROM public.ajustes
          WHERE (ajustes.clave = 'quiniela_premio'::text))))::integer AS premio
   FROM (public.quiniela_picks k
     JOIN public.partidos m ON (((m.jornada = k.jornada) AND (m.local = k.local))))
  WHERE (m.goles_local IS NOT NULL)
  GROUP BY k.user_id, k.semana;

-- table: reacciones

CREATE TABLE public.reacciones (
    actividad_id bigint NOT NULL,
    user_id uuid NOT NULL,
    emoji text NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT reacciones_emoji_check CHECK ((emoji = ANY (ARRAY['👏'::text, '🔥'::text, '😂'::text, '😱'::text, '💸'::text, '😭'::text])))
);

-- table: salas

CREATE TABLE public.salas (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    nombre text NOT NULL,
    codigo text DEFAULT substr(replace((gen_random_uuid())::text, '-'::text, ''::text), 1, 12) NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT salas_nombre_check CHECK (((char_length(nombre) >= 2) AND (char_length(nombre) <= 40)))
);

-- table: semanas_cerradas

CREATE TABLE public.semanas_cerradas (
    jornada integer NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL
);

-- table: subastas

CREATE TABLE public.subastas (
    jugador_id text NOT NULL,
    tanda smallint NOT NULL,
    abre timestamp with time zone NOT NULL,
    cierra timestamp with time zone NOT NULL
);

-- table: ventas

CREATE TABLE public.ventas (
    id bigint NOT NULL,
    user_id uuid NOT NULL,
    jugador_id text NOT NULL,
    perdida integer NOT NULL,
    creado timestamp with time zone DEFAULT now() NOT NULL
);

-- sequence: ventas_id_seq

ALTER TABLE public.ventas ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.ventas_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);

-- constraint: actividad actividad_pkey

ALTER TABLE ONLY public.actividad
    ADD CONSTRAINT actividad_pkey PRIMARY KEY (id);

-- constraint: ajustes ajustes_pkey

ALTER TABLE ONLY public.ajustes
    ADD CONSTRAINT ajustes_pkey PRIMARY KEY (clave);

-- constraint: alineaciones_fijadas alineaciones_fijadas_pkey

ALTER TABLE ONLY public.alineaciones_fijadas
    ADD CONSTRAINT alineaciones_fijadas_pkey PRIMARY KEY (user_id, jornada);

-- constraint: alineaciones alineaciones_pkey

ALTER TABLE ONLY public.alineaciones
    ADD CONSTRAINT alineaciones_pkey PRIMARY KEY (user_id, jornada, jugador_id);

-- constraint: apuestas apuestas_pkey

ALTER TABLE ONLY public.apuestas
    ADD CONSTRAINT apuestas_pkey PRIMARY KEY (user_id, semana);

-- constraint: avisos avisos_pkey

ALTER TABLE ONLY public.avisos
    ADD CONSTRAINT avisos_pkey PRIMARY KEY (id);

-- constraint: avisos avisos_user_id_clave_key

ALTER TABLE ONLY public.avisos
    ADD CONSTRAINT avisos_user_id_clave_key UNIQUE (user_id, clave);

-- constraint: clausulazos clausulazos_pkey

ALTER TABLE ONLY public.clausulazos
    ADD CONSTRAINT clausulazos_pkey PRIMARY KEY (id);

-- constraint: duelos duelos_pkey

ALTER TABLE ONLY public.duelos
    ADD CONSTRAINT duelos_pkey PRIMARY KEY (id);

-- constraint: duelos duelos_sala_id_jornada_a_key

ALTER TABLE ONLY public.duelos
    ADD CONSTRAINT duelos_sala_id_jornada_a_key UNIQUE (sala_id, jornada, a);

-- constraint: entrenadores_semana entrenadores_semana_pkey

ALTER TABLE ONLY public.entrenadores_semana
    ADD CONSTRAINT entrenadores_semana_pkey PRIMARY KEY (user_id, jornada);

-- constraint: equipos equipos_pkey

ALTER TABLE ONLY public.equipos
    ADD CONSTRAINT equipos_pkey PRIMARY KEY (id);

-- constraint: jornadas jornadas_pkey

ALTER TABLE ONLY public.jornadas
    ADD CONSTRAINT jornadas_pkey PRIMARY KEY (n);

-- constraint: jugadores jugadores_pkey

ALTER TABLE ONLY public.jugadores
    ADD CONSTRAINT jugadores_pkey PRIMARY KEY (id);

-- constraint: liberacion liberacion_pkey

ALTER TABLE ONLY public.liberacion
    ADD CONSTRAINT liberacion_pkey PRIMARY KEY (jugador_id);

-- constraint: ofertas_compra ofertas_compra_pkey

ALTER TABLE ONLY public.ofertas_compra
    ADD CONSTRAINT ofertas_compra_pkey PRIMARY KEY (id);

-- constraint: ofertas_venta ofertas_venta_pkey

ALTER TABLE ONLY public.ofertas_venta
    ADD CONSTRAINT ofertas_venta_pkey PRIMARY KEY (id);

-- constraint: partidos partidos_pkey

ALTER TABLE ONLY public.partidos
    ADD CONSTRAINT partidos_pkey PRIMARY KEY (jornada, local);

-- constraint: patrocinio_semana patrocinio_semana_pkey

ALTER TABLE ONLY public.patrocinio_semana
    ADD CONSTRAINT patrocinio_semana_pkey PRIMARY KEY (user_id, jornada);

-- constraint: perfiles perfiles_pkey

ALTER TABLE ONLY public.perfiles
    ADD CONSTRAINT perfiles_pkey PRIMARY KEY (id);

-- constraint: plantilla plantilla_pkey

ALTER TABLE ONLY public.plantilla
    ADD CONSTRAINT plantilla_pkey PRIMARY KEY (user_id, jugador_id);

-- constraint: porra_partidos porra_partidos_pkey

ALTER TABLE ONLY public.porra_partidos
    ADD CONSTRAINT porra_partidos_pkey PRIMARY KEY (semana, tipo, jornada, local);

-- constraint: pujas pujas_pkey

ALTER TABLE ONLY public.pujas
    ADD CONSTRAINT pujas_pkey PRIMARY KEY (id);

-- constraint: pujas pujas_user_id_jugador_id_key

ALTER TABLE ONLY public.pujas
    ADD CONSTRAINT pujas_user_id_jugador_id_key UNIQUE (user_id, jugador_id);

-- constraint: quiniela_picks quiniela_picks_pkey

ALTER TABLE ONLY public.quiniela_picks
    ADD CONSTRAINT quiniela_picks_pkey PRIMARY KEY (user_id, semana, jornada, local);

-- constraint: reacciones reacciones_pkey

ALTER TABLE ONLY public.reacciones
    ADD CONSTRAINT reacciones_pkey PRIMARY KEY (actividad_id, user_id);

-- constraint: resultados resultados_pkey

ALTER TABLE ONLY public.resultados
    ADD CONSTRAINT resultados_pkey PRIMARY KEY (jornada, jugador_id);

-- constraint: salas salas_codigo_key

ALTER TABLE ONLY public.salas
    ADD CONSTRAINT salas_codigo_key UNIQUE (codigo);

-- constraint: salas salas_pkey

ALTER TABLE ONLY public.salas
    ADD CONSTRAINT salas_pkey PRIMARY KEY (id);

-- constraint: semanas_cerradas semanas_cerradas_pkey

ALTER TABLE ONLY public.semanas_cerradas
    ADD CONSTRAINT semanas_cerradas_pkey PRIMARY KEY (jornada);

-- constraint: semanas_rojas semanas_rojas_pkey

ALTER TABLE ONLY public.semanas_rojas
    ADD CONSTRAINT semanas_rojas_pkey PRIMARY KEY (user_id, jornada);

-- constraint: subastas subastas_pkey

ALTER TABLE ONLY public.subastas
    ADD CONSTRAINT subastas_pkey PRIMARY KEY (jugador_id);

-- constraint: ventas ventas_pkey

ALTER TABLE ONLY public.ventas
    ADD CONSTRAINT ventas_pkey PRIMARY KEY (id);

-- index: actividad_sala_creado

CREATE INDEX actividad_sala_creado ON public.actividad USING btree (sala_id, creado DESC);

-- index: avisos_user_idx

CREATE INDEX avisos_user_idx ON public.avisos USING btree (user_id, creado DESC);

-- index: pujas_sala_jugador

CREATE INDEX pujas_sala_jugador ON public.pujas USING btree (sala_id, jugador_id);

-- index: un_capitan_por_jornada

CREATE UNIQUE INDEX un_capitan_por_jornada ON public.alineaciones USING btree (user_id, jornada) WHERE capitan;

-- index: un_dueno_por_sala

CREATE UNIQUE INDEX un_dueno_por_sala ON public.plantilla USING btree (sala_id, jugador_id) WHERE exclusivo;

-- index: un_oferta_activa

CREATE UNIQUE INDEX un_oferta_activa ON public.ofertas_venta USING btree (vendedor, jugador_id) WHERE (estado = 'activa'::text);

-- index: un_oferta_compra

CREATE UNIQUE INDEX un_oferta_compra ON public.ofertas_compra USING btree (comprador, jugador_id) WHERE (estado = 'pendiente'::text);

-- trigger: plantilla t_actividad_fichaje

CREATE TRIGGER t_actividad_fichaje AFTER INSERT ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.apuntar_fichaje();

-- trigger: ofertas_venta t_actividad_traspaso

CREATE TRIGGER t_actividad_traspaso AFTER UPDATE OF estado ON public.ofertas_venta FOR EACH ROW EXECUTE FUNCTION public.apuntar_traspaso();

-- trigger: plantilla t_actividad_venta

CREATE TRIGGER t_actividad_venta AFTER DELETE ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.apuntar_venta();

-- trigger: plantilla t_cobrar_venta

CREATE TRIGGER t_cobrar_venta BEFORE DELETE ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.cobrar_venta();

-- trigger: alineaciones t_comprobar_alineacion

CREATE TRIGGER t_comprobar_alineacion BEFORE INSERT ON public.alineaciones FOR EACH ROW EXECUTE FUNCTION public.comprobar_alineacion();

-- trigger: plantilla t_comprobar_plantilla

CREATE TRIGGER t_comprobar_plantilla BEFORE INSERT ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.comprobar_plantilla();

-- trigger: plantilla t_disponibilidad

CREATE TRIGGER t_disponibilidad BEFORE INSERT ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.disponibilidad_fichaje();

-- trigger: plantilla t_exclusividad

CREATE TRIGGER t_exclusividad BEFORE INSERT ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.exclusividad_fichaje();

-- trigger: plantilla t_limpiar_plantilla

CREATE TRIGGER t_limpiar_plantilla BEFORE DELETE ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.limpiar_plantilla();

-- trigger: alineaciones t_marcar_fijada

CREATE TRIGGER t_marcar_fijada AFTER INSERT ON public.alineaciones FOR EACH ROW EXECUTE FUNCTION public.marcar_fijada();

-- trigger: plantilla t_pagar_fichaje

CREATE TRIGGER t_pagar_fichaje BEFORE INSERT ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.pagar_fichaje();

-- trigger: partidos t_rellenar_semana

CREATE TRIGGER t_rellenar_semana BEFORE INSERT ON public.partidos FOR EACH ROW EXECUTE FUNCTION public.rellenar_semana();

-- trigger: plantilla t_retirar_ofertas

CREATE TRIGGER t_retirar_ofertas AFTER DELETE ON public.plantilla FOR EACH ROW EXECUTE FUNCTION public.retirar_ofertas_al_salir();

-- trigger: alineaciones t_ventana_alineacion

CREATE TRIGGER t_ventana_alineacion BEFORE INSERT OR DELETE ON public.alineaciones FOR EACH ROW EXECUTE FUNCTION public.comprobar_ventana();

-- fk constraint: actividad actividad_jugador_id_fkey

ALTER TABLE ONLY public.actividad
    ADD CONSTRAINT actividad_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- fk constraint: actividad actividad_otro_id_fkey

ALTER TABLE ONLY public.actividad
    ADD CONSTRAINT actividad_otro_id_fkey FOREIGN KEY (otro_id) REFERENCES public.perfiles(id) ON DELETE SET NULL;

-- fk constraint: actividad actividad_sala_id_fkey

ALTER TABLE ONLY public.actividad
    ADD CONSTRAINT actividad_sala_id_fkey FOREIGN KEY (sala_id) REFERENCES public.salas(id) ON DELETE CASCADE;

-- fk constraint: actividad actividad_user_id_fkey

ALTER TABLE ONLY public.actividad
    ADD CONSTRAINT actividad_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: alineaciones_fijadas alineaciones_fijadas_jornada_fkey

ALTER TABLE ONLY public.alineaciones_fijadas
    ADD CONSTRAINT alineaciones_fijadas_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: alineaciones_fijadas alineaciones_fijadas_user_id_fkey

ALTER TABLE ONLY public.alineaciones_fijadas
    ADD CONSTRAINT alineaciones_fijadas_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: alineaciones alineaciones_jornada_fkey

ALTER TABLE ONLY public.alineaciones
    ADD CONSTRAINT alineaciones_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: alineaciones alineaciones_jugador_id_fkey

ALTER TABLE ONLY public.alineaciones
    ADD CONSTRAINT alineaciones_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id);

-- fk constraint: alineaciones alineaciones_user_id_fkey

ALTER TABLE ONLY public.alineaciones
    ADD CONSTRAINT alineaciones_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: apuestas apuestas_jornada_local_fkey

ALTER TABLE ONLY public.apuestas
    ADD CONSTRAINT apuestas_jornada_local_fkey FOREIGN KEY (jornada, local) REFERENCES public.partidos(jornada, local) ON DELETE CASCADE;

-- fk constraint: apuestas apuestas_semana_fkey

ALTER TABLE ONLY public.apuestas
    ADD CONSTRAINT apuestas_semana_fkey FOREIGN KEY (semana) REFERENCES public.jornadas(n);

-- fk constraint: apuestas apuestas_user_id_fkey

ALTER TABLE ONLY public.apuestas
    ADD CONSTRAINT apuestas_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: avisos avisos_user_id_fkey

ALTER TABLE ONLY public.avisos
    ADD CONSTRAINT avisos_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: clausulazos clausulazos_comprador_fkey

ALTER TABLE ONLY public.clausulazos
    ADD CONSTRAINT clausulazos_comprador_fkey FOREIGN KEY (comprador) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: clausulazos clausulazos_jugador_id_fkey

ALTER TABLE ONLY public.clausulazos
    ADD CONSTRAINT clausulazos_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- fk constraint: clausulazos clausulazos_vendedor_fkey

ALTER TABLE ONLY public.clausulazos
    ADD CONSTRAINT clausulazos_vendedor_fkey FOREIGN KEY (vendedor) REFERENCES public.perfiles(id) ON DELETE SET NULL;

-- fk constraint: duelos duelos_a_fkey

ALTER TABLE ONLY public.duelos
    ADD CONSTRAINT duelos_a_fkey FOREIGN KEY (a) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: duelos duelos_b_fkey

ALTER TABLE ONLY public.duelos
    ADD CONSTRAINT duelos_b_fkey FOREIGN KEY (b) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: entrenadores_semana entrenadores_semana_jornada_fkey

ALTER TABLE ONLY public.entrenadores_semana
    ADD CONSTRAINT entrenadores_semana_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: entrenadores_semana entrenadores_semana_user_id_fkey

ALTER TABLE ONLY public.entrenadores_semana
    ADD CONSTRAINT entrenadores_semana_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: jugadores jugadores_equipo_id_fkey

ALTER TABLE ONLY public.jugadores
    ADD CONSTRAINT jugadores_equipo_id_fkey FOREIGN KEY (equipo_id) REFERENCES public.equipos(id);

-- fk constraint: liberacion liberacion_jugador_id_fkey

ALTER TABLE ONLY public.liberacion
    ADD CONSTRAINT liberacion_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- fk constraint: ofertas_compra ofertas_compra_comprador_fkey

ALTER TABLE ONLY public.ofertas_compra
    ADD CONSTRAINT ofertas_compra_comprador_fkey FOREIGN KEY (comprador) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: ofertas_compra ofertas_compra_jugador_id_fkey

ALTER TABLE ONLY public.ofertas_compra
    ADD CONSTRAINT ofertas_compra_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- fk constraint: ofertas_compra ofertas_compra_vendedor_fkey

ALTER TABLE ONLY public.ofertas_compra
    ADD CONSTRAINT ofertas_compra_vendedor_fkey FOREIGN KEY (vendedor) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: ofertas_venta ofertas_venta_comprador_fkey

ALTER TABLE ONLY public.ofertas_venta
    ADD CONSTRAINT ofertas_venta_comprador_fkey FOREIGN KEY (comprador) REFERENCES public.perfiles(id) ON DELETE SET NULL;

-- fk constraint: ofertas_venta ofertas_venta_jugador_id_fkey

ALTER TABLE ONLY public.ofertas_venta
    ADD CONSTRAINT ofertas_venta_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- fk constraint: ofertas_venta ofertas_venta_vendedor_fkey

ALTER TABLE ONLY public.ofertas_venta
    ADD CONSTRAINT ofertas_venta_vendedor_fkey FOREIGN KEY (vendedor) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: partidos partidos_local_fkey

ALTER TABLE ONLY public.partidos
    ADD CONSTRAINT partidos_local_fkey FOREIGN KEY (local) REFERENCES public.equipos(id);

-- fk constraint: partidos partidos_visitante_fkey

ALTER TABLE ONLY public.partidos
    ADD CONSTRAINT partidos_visitante_fkey FOREIGN KEY (visitante) REFERENCES public.equipos(id);

-- fk constraint: patrocinio_semana patrocinio_semana_jornada_fkey

ALTER TABLE ONLY public.patrocinio_semana
    ADD CONSTRAINT patrocinio_semana_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: patrocinio_semana patrocinio_semana_user_id_fkey

ALTER TABLE ONLY public.patrocinio_semana
    ADD CONSTRAINT patrocinio_semana_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: perfiles perfiles_id_fkey

ALTER TABLE ONLY public.perfiles
    ADD CONSTRAINT perfiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;

-- fk constraint: perfiles perfiles_sala_id_fkey

ALTER TABLE ONLY public.perfiles
    ADD CONSTRAINT perfiles_sala_id_fkey FOREIGN KEY (sala_id) REFERENCES public.salas(id) ON DELETE SET NULL;

-- fk constraint: plantilla plantilla_jugador_id_fkey

ALTER TABLE ONLY public.plantilla
    ADD CONSTRAINT plantilla_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id);

-- fk constraint: plantilla plantilla_user_id_fkey

ALTER TABLE ONLY public.plantilla
    ADD CONSTRAINT plantilla_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: porra_partidos porra_partidos_jornada_local_fkey

ALTER TABLE ONLY public.porra_partidos
    ADD CONSTRAINT porra_partidos_jornada_local_fkey FOREIGN KEY (jornada, local) REFERENCES public.partidos(jornada, local) ON DELETE CASCADE;

-- fk constraint: porra_partidos porra_partidos_semana_fkey

ALTER TABLE ONLY public.porra_partidos
    ADD CONSTRAINT porra_partidos_semana_fkey FOREIGN KEY (semana) REFERENCES public.jornadas(n);

-- fk constraint: pujas pujas_jugador_id_fkey

ALTER TABLE ONLY public.pujas
    ADD CONSTRAINT pujas_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- fk constraint: pujas pujas_user_id_fkey

ALTER TABLE ONLY public.pujas
    ADD CONSTRAINT pujas_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: quiniela_picks quiniela_picks_jornada_local_fkey

ALTER TABLE ONLY public.quiniela_picks
    ADD CONSTRAINT quiniela_picks_jornada_local_fkey FOREIGN KEY (jornada, local) REFERENCES public.partidos(jornada, local) ON DELETE CASCADE;

-- fk constraint: quiniela_picks quiniela_picks_semana_fkey

ALTER TABLE ONLY public.quiniela_picks
    ADD CONSTRAINT quiniela_picks_semana_fkey FOREIGN KEY (semana) REFERENCES public.jornadas(n);

-- fk constraint: quiniela_picks quiniela_picks_user_id_fkey

ALTER TABLE ONLY public.quiniela_picks
    ADD CONSTRAINT quiniela_picks_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: reacciones reacciones_actividad_id_fkey

ALTER TABLE ONLY public.reacciones
    ADD CONSTRAINT reacciones_actividad_id_fkey FOREIGN KEY (actividad_id) REFERENCES public.actividad(id) ON DELETE CASCADE;

-- fk constraint: reacciones reacciones_user_id_fkey

ALTER TABLE ONLY public.reacciones
    ADD CONSTRAINT reacciones_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: resultados resultados_jornada_fkey

ALTER TABLE ONLY public.resultados
    ADD CONSTRAINT resultados_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: resultados resultados_jugador_id_fkey

ALTER TABLE ONLY public.resultados
    ADD CONSTRAINT resultados_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id);

-- fk constraint: semanas_cerradas semanas_cerradas_jornada_fkey

ALTER TABLE ONLY public.semanas_cerradas
    ADD CONSTRAINT semanas_cerradas_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: semanas_rojas semanas_rojas_jornada_fkey

ALTER TABLE ONLY public.semanas_rojas
    ADD CONSTRAINT semanas_rojas_jornada_fkey FOREIGN KEY (jornada) REFERENCES public.jornadas(n);

-- fk constraint: semanas_rojas semanas_rojas_user_id_fkey

ALTER TABLE ONLY public.semanas_rojas
    ADD CONSTRAINT semanas_rojas_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;

-- fk constraint: subastas subastas_jugador_id_fkey

ALTER TABLE ONLY public.subastas
    ADD CONSTRAINT subastas_jugador_id_fkey FOREIGN KEY (jugador_id) REFERENCES public.jugadores(id) ON DELETE CASCADE;

-- row security: actividad

ALTER TABLE public.actividad ENABLE ROW LEVEL SECURITY;

-- row security: ajustes

ALTER TABLE public.ajustes ENABLE ROW LEVEL SECURITY;

-- row security: alineaciones

ALTER TABLE public.alineaciones ENABLE ROW LEVEL SECURITY;

-- row security: alineaciones_fijadas

ALTER TABLE public.alineaciones_fijadas ENABLE ROW LEVEL SECURITY;

-- row security: apuestas

ALTER TABLE public.apuestas ENABLE ROW LEVEL SECURITY;

-- row security: avisos

ALTER TABLE public.avisos ENABLE ROW LEVEL SECURITY;

-- row security: clausulazos

ALTER TABLE public.clausulazos ENABLE ROW LEVEL SECURITY;

-- policy: perfiles crear mi perfil

CREATE POLICY "crear mi perfil" ON public.perfiles FOR INSERT TO authenticated WITH CHECK ((id = auth.uid()));

-- row security: duelos

ALTER TABLE public.duelos ENABLE ROW LEVEL SECURITY;

-- policy: perfiles editar mi nombre

CREATE POLICY "editar mi nombre" ON public.perfiles FOR UPDATE TO authenticated USING ((id = auth.uid())) WITH CHECK ((id = auth.uid()));

-- row security: entrenadores_semana

ALTER TABLE public.entrenadores_semana ENABLE ROW LEVEL SECURITY;

-- row security: equipos

ALTER TABLE public.equipos ENABLE ROW LEVEL SECURITY;

-- policy: plantilla fichar en mi plantilla

CREATE POLICY "fichar en mi plantilla" ON public.plantilla FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));

-- row security: jornadas

ALTER TABLE public.jornadas ENABLE ROW LEVEL SECURITY;

-- row security: jugadores

ALTER TABLE public.jugadores ENABLE ROW LEVEL SECURITY;

-- policy: ajustes leer ajustes

CREATE POLICY "leer ajustes" ON public.ajustes FOR SELECT USING (true);

-- policy: alineaciones leer alineaciones

CREATE POLICY "leer alineaciones" ON public.alineaciones FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (public.misma_sala(user_id) AND (now() >= ( SELECT j.cierre
   FROM public.jornadas j
  WHERE (j.n = alineaciones.jornada))))));

-- policy: alineaciones_fijadas leer alineaciones fijadas

CREATE POLICY "leer alineaciones fijadas" ON public.alineaciones_fijadas FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (now() >= ( SELECT j.cierre
   FROM public.jornadas j
  WHERE (j.n = alineaciones_fijadas.jornada)))));

-- policy: entrenadores_semana leer entrenadores

CREATE POLICY "leer entrenadores" ON public.entrenadores_semana FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (now() >= ( SELECT j.cierre
   FROM public.jornadas j
  WHERE (j.n = entrenadores_semana.jornada)))));

-- policy: equipos leer equipos

CREATE POLICY "leer equipos" ON public.equipos FOR SELECT USING (true);

-- policy: jornadas leer jornadas

CREATE POLICY "leer jornadas" ON public.jornadas FOR SELECT USING (true);

-- policy: jugadores leer jugadores

CREATE POLICY "leer jugadores" ON public.jugadores FOR SELECT USING (true);

-- policy: plantilla leer mi plantilla

CREATE POLICY "leer mi plantilla" ON public.plantilla FOR SELECT TO authenticated USING ((user_id = auth.uid()));

-- policy: salas leer mi sala

CREATE POLICY "leer mi sala" ON public.salas FOR SELECT TO authenticated USING (((id = public.mi_sala()) OR public.es_admin()));

-- policy: avisos leer mis avisos

CREATE POLICY "leer mis avisos" ON public.avisos FOR SELECT TO authenticated USING ((user_id = auth.uid()));

-- policy: partidos leer partidos

CREATE POLICY "leer partidos" ON public.partidos FOR SELECT USING (true);

-- policy: patrocinio_semana leer patrocinio

CREATE POLICY "leer patrocinio" ON public.patrocinio_semana FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (now() >= ( SELECT j.cierre
   FROM public.jornadas j
  WHERE (j.n = patrocinio_semana.jornada)))));

-- policy: perfiles leer perfiles

CREATE POLICY "leer perfiles" ON public.perfiles FOR SELECT TO authenticated USING (((id = auth.uid()) OR public.misma_sala(id) OR public.es_admin()));

-- policy: resultados leer resultados

CREATE POLICY "leer resultados" ON public.resultados FOR SELECT USING (true);

-- row security: liberacion

ALTER TABLE public.liberacion ENABLE ROW LEVEL SECURITY;

-- policy: avisos marcar mis avisos

CREATE POLICY "marcar mis avisos" ON public.avisos FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));

-- row security: ofertas_compra

ALTER TABLE public.ofertas_compra ENABLE ROW LEVEL SECURITY;

-- row security: ofertas_venta

ALTER TABLE public.ofertas_venta ENABLE ROW LEVEL SECURITY;

-- row security: partidos

ALTER TABLE public.partidos ENABLE ROW LEVEL SECURITY;

-- row security: patrocinio_semana

ALTER TABLE public.patrocinio_semana ENABLE ROW LEVEL SECURITY;

-- row security: perfiles

ALTER TABLE public.perfiles ENABLE ROW LEVEL SECURITY;

-- row security: plantilla

ALTER TABLE public.plantilla ENABLE ROW LEVEL SECURITY;

-- policy: alineaciones poner jugador

CREATE POLICY "poner jugador" ON public.alineaciones FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));

-- row security: porra_partidos

ALTER TABLE public.porra_partidos ENABLE ROW LEVEL SECURITY;

-- row security: pujas

ALTER TABLE public.pujas ENABLE ROW LEVEL SECURITY;

-- row security: quiniela_picks

ALTER TABLE public.quiniela_picks ENABLE ROW LEVEL SECURITY;

-- policy: plantilla quitar de mi plantilla

CREATE POLICY "quitar de mi plantilla" ON public.plantilla FOR DELETE TO authenticated USING ((user_id = auth.uid()));

-- policy: alineaciones quitar jugador

CREATE POLICY "quitar jugador" ON public.alineaciones FOR DELETE TO authenticated USING (((user_id = auth.uid()) AND (now() < ( SELECT j.cierre
   FROM public.jornadas j
  WHERE (j.n = alineaciones.jornada)))));

-- row security: reacciones

ALTER TABLE public.reacciones ENABLE ROW LEVEL SECURITY;

-- row security: resultados

ALTER TABLE public.resultados ENABLE ROW LEVEL SECURITY;

-- row security: salas

ALTER TABLE public.salas ENABLE ROW LEVEL SECURITY;

-- row security: semanas_cerradas

ALTER TABLE public.semanas_cerradas ENABLE ROW LEVEL SECURITY;

-- row security: semanas_rojas

ALTER TABLE public.semanas_rojas ENABLE ROW LEVEL SECURITY;

-- row security: subastas

ALTER TABLE public.subastas ENABLE ROW LEVEL SECURITY;

-- row security: ventas

ALTER TABLE public.ventas ENABLE ROW LEVEL SECURITY;

-- ############ COMPETICIONES ############
create table public.competiciones (
  id text primary key check (id ~ '^[A-Z]{2}$'),
  nombre text not null
);
alter table public.competiciones enable row level security;
create policy "leer competiciones" on public.competiciones for select using (true);
insert into public.competiciones (id, nombre) values ('FR', 'Francia');
alter table public.equipos add column competicion text not null default 'FR' references public.competiciones(id);
alter table public.salas   add column competicion text not null default 'FR' references public.competiciones(id);

-- ############ AJUSTES ############
insert into public.ajustes (clave, valor) values
  ('actividad_limpieza', 0),
  ('apuesta_minima', 1000),
  ('clausula_max_pct', 300),
  ('clausula_max_semana', 1),
  ('clausula_pct', 150),
  ('clausula_proteccion_dias', 7),
  ('coste_jornada_inicio', 4),
  ('coste_semanal_pct', 1),
  ('dinero_inicial', 100000),
  ('duelo_empate', 2500),
  ('duelo_premio', 5000),
  ('euros_por_punto', 1000),
  ('honor_precio_pct', 50),
  ('honor_puntos_pct', 50),
  ('jornada_inicio', 1),
  ('liberacion_inicio', 1),
  ('max_jugadores', 5),
  ('max_plantilla', 10),
  ('max_por_equipo', 2),
  ('ofertas_max', 3),
  ('pat_aegis', 1500),
  ('pat_alcor', 2000),
  ('pat_banco', 4000),
  ('pat_sportline', 1500),
  ('pat_valdes', 20),
  ('porra_jornada_inicio', 2),
  ('precio_base', 8000),
  ('precio_pendiente', 27),
  ('puntos_victoria', 3),
  ('quiniela_partidos', 3),
  ('quiniela_premio', 2000),
  ('tactica_de_jug', 5),
  ('tactica_de_vic', 20),
  ('tactica_of_der', 10),
  ('tactica_of_vic', 40);

-- ############ PERMISOS ############
-- Primero se quita todo y después se da solo lo necesario, sea cual sea la configuración del proyecto.
revoke all on all tables    in schema public from public, anon, authenticated;
revoke all on all sequences in schema public from public, anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;

grant usage on schema public to anon, authenticated, service_role;
grant select on public.competiciones to anon, authenticated;
grant select on public.ajustes to anon;
grant select on public.ajustes to authenticated;
grant select on public.alineacion_efectiva to authenticated;
grant delete, insert, select on public.alineaciones to authenticated;
grant select on public.alineaciones_fijadas to authenticated;
grant select on public.avisos to authenticated;
grant select on public.entrenadores_semana to authenticated;
grant select on public.equipos to anon;
grant select on public.equipos to authenticated;
grant select on public.jornadas to anon;
grant select on public.jornadas to authenticated;
grant select on public.jugadores to anon;
grant select on public.jugadores to authenticated;
grant select on public.partidos to anon;
grant select on public.partidos to authenticated;
grant select on public.patrocinio_semana to authenticated;
grant select on public.perfiles to authenticated;
grant delete, insert, select on public.plantilla to authenticated;
grant select on public.puntos_usuario to authenticated;
grant select on public.resultados to anon;
grant select on public.resultados to authenticated;
grant update (leido) on public.avisos to authenticated;
grant insert (id, nombre) on public.perfiles to authenticated;
grant update (nombre) on public.perfiles to authenticated;
grant select (id, nombre, competicion) on public.salas to authenticated;

grant execute on function public.actividad_sala(integer) to authenticated;
grant execute on function public.admin_borrar_sala(uuid) to authenticated;
grant execute on function public.admin_quitar_miembro(uuid) to authenticated;
grant execute on function public.admin_regenerar_codigo(uuid) to authenticated;
grant execute on function public.admin_renombrar_sala(uuid,text) to authenticated;
grant execute on function public.admin_salas() to authenticated;
grant execute on function public.apostar(integer,text,integer) to authenticated;
grant execute on function public.asegurar_duelos() to authenticated;
grant execute on function public.blindar_jugador(text,integer) to authenticated;
grant execute on function public.caducar_ofertas() to authenticated;
grant execute on function public.clausulas_sala() to authenticated;
grant execute on function public.comprar_jugador(bigint) to authenticated;
grant execute on function public.crear_sala(text) to authenticated;
grant execute on function public.duelos_sala() to authenticated;
grant execute on function public.enviar_quiniela(integer,json) to authenticated;
grant execute on function public.es_admin() to authenticated;
grant execute on function public.fichados_sala() to authenticated;
grant execute on function public.fijar_alineacion(integer) to authenticated;
grant execute on function public.fmt_eur(integer) to anon, authenticated;
grant execute on function public.hacer_oferta(text,integer) to authenticated;
grant execute on function public.info_sala(text) to anon, authenticated;
grant execute on function public.jornada_editable(integer) to anon, authenticated;
grant execute on function public.jugador_oculto(text) to anon, authenticated;
grant execute on function public.mercado_estado() to authenticated;
grant execute on function public.mi_sala() to authenticated;
grant execute on function public.mi_saldo() to authenticated;
grant execute on function public.misma_sala(uuid) to authenticated;
grant execute on function public.ofertas_compra_mias() to authenticated;
grant execute on function public.ofertas_sala() to authenticated;
grant execute on function public.ofrecer_jugador(text,integer) to authenticated;
grant execute on function public.pagar_clausula(text) to authenticated;
grant execute on function public.patrimonios_sala() to authenticated;
grant execute on function public.poner_capitan(integer,text) to authenticated;
grant execute on function public.poner_entrenador(integer,text,text) to authenticated;
grant execute on function public.poner_patrocinador(integer,text) to authenticated;
grant execute on function public.porra_estado() to authenticated;
grant execute on function public.precio_de(integer) to anon, authenticated;
grant execute on function public.precio_jugador(text) to anon, authenticated;
grant execute on function public.pujar(text,integer) to authenticated;
grant execute on function public.reaccionar(bigint,text) to authenticated;
grant execute on function public.reacciones_sala() to authenticated;
grant execute on function public.resolver_duelos() to authenticated;
grant execute on function public.resolver_ofertas_compra() to authenticated;
grant execute on function public.retirar_oferta(text) to authenticated;
grant execute on function public.retirar_oferta_compra(bigint) to authenticated;
grant execute on function public.retirar_puja(text) to authenticated;
grant execute on function public.semana_de(date) to anon, authenticated;
grant execute on function public.sincronizar_avisos() to authenticated;
grant execute on function public.tanda_abre(integer) to anon, authenticated;
grant execute on function public.tanda_cierra(integer) to anon, authenticated;
grant execute on function public.unirse_sala(text) to authenticated;
grant execute on function public.ventana_ofertas() to authenticated;

grant all on all tables    in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all functions in schema public to service_role;

commit;

-- Comprobación: debe salir 30 tablas, 30 con RLS y 35 ajustes.
select count(*) as tablas, count(*) filter (where relrowsecurity) as con_rls, (select count(*) from public.ajustes) as ajustes
  from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r';
