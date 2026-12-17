-- ============================================================
-- Cláusulas de rescisión y ofertas de compra entre presidentes de una sala.
-- Ejecuta DESPUÉS de 30_patrocinadores.sql. Es seguro ejecutarlo varias veces.
--
-- CLÁUSULA   Cada jugador fichado lleva una cláusula visible para toda la sala. Quien la paga se lo lleva, aunque su dueño
--            no quiera venderlo, y el dueño cobra la cláusula entera.
--            · Cláusula = 150 % del mayor entre lo que pagaste y su valor de mercado, más lo que hayas blindado.
--            · Blindar = subirla pagando la subida entera (ese dinero se pierde). Tope: 300 % de ese valor.
--            · Un jugador recién fichado (por subasta, compra, traspaso o cláusula) está protegido 7 días.
--            · Cada presidente puede pagar como mucho 1 cláusula cada 7 días.
-- OFERTA     Puedes ofrecer un precio por un jugador de otro presidente, de la mitad de su valor hasta justo por debajo de
--            su cláusula. El dueño acepta o rechaza; dura 48 horas. Si te rechaza, no puedes volver a ofrecer por ese jugador
--            en 48 horas. Máximo 3 ofertas pendientes a la vez. No reservan dinero: se comprueba al aceptar.
-- Los importes y plazos están en la tabla de ajustes. Los avisos llegan a la campana y los movimientos salen en la actividad.
-- ============================================================

insert into public.ajustes (clave, valor) values
  ('clausula_pct', 150), ('clausula_max_pct', 300), ('clausula_proteccion_dias', 7), ('clausula_max_semana', 1),
  ('oferta_horas', 48), ('ofertas_max', 3), ('oferta_espera_horas', 48)
on conflict (clave) do nothing;

alter table public.plantilla add column if not exists blindaje integer not null default 0 check (blindaje >= 0);

alter table public.actividad drop constraint if exists actividad_tipo_check;
alter table public.actividad add constraint actividad_tipo_check check (tipo in ('fichaje', 'subasta', 'traspaso', 'venta', 'clausula'));

create table if not exists public.ofertas_compra (
  id bigint generated always as identity primary key,
  sala_id uuid not null,
  comprador uuid not null references public.perfiles(id) on delete cascade,
  vendedor uuid not null references public.perfiles(id) on delete cascade,
  jugador_id text not null references public.jugadores(id) on delete cascade,
  precio integer not null check (precio > 0),
  estado text not null default 'pendiente' check (estado in ('pendiente', 'aceptada', 'rechazada', 'retirada', 'caducada')),
  creada timestamptz not null default now(),
  cerrada timestamptz
);
create unique index if not exists un_oferta_compra on public.ofertas_compra (comprador, jugador_id) where estado = 'pendiente';
alter table public.ofertas_compra enable row level security;
revoke all on public.ofertas_compra from anon, authenticated;

create table if not exists public.clausulazos (
  id bigint generated always as identity primary key,
  sala_id uuid not null,
  comprador uuid not null references public.perfiles(id) on delete cascade,
  vendedor uuid references public.perfiles(id) on delete set null,
  jugador_id text not null references public.jugadores(id) on delete cascade,
  importe integer not null,
  creado timestamptz not null default now()
);
alter table public.clausulazos enable row level security;
revoke all on public.clausulazos from anon, authenticated;

-- ============ CUÁNTO VALE LA CLÁUSULA ============
create or replace function public.clausula_base(p_user uuid, p_jugador text) returns integer
language sql stable security definer set search_path = public as $$
  select (round(greatest(pl.precio_pagado, public.precio_jugador(pl.jugador_id))
                * (select valor from ajustes where clave = 'clausula_pct') / 100.0 / 100) * 100)::integer
    from plantilla pl where pl.user_id = p_user and pl.jugador_id = p_jugador
$$;
create or replace function public.clausula_tope(p_user uuid, p_jugador text) returns integer
language sql stable security definer set search_path = public as $$
  select (round(greatest(pl.precio_pagado, public.precio_jugador(pl.jugador_id))
                * (select valor from ajustes where clave = 'clausula_max_pct') / 100.0 / 100) * 100)::integer
    from plantilla pl where pl.user_id = p_user and pl.jugador_id = p_jugador
$$;
create or replace function public.clausula_de(p_user uuid, p_jugador text) returns integer
language sql stable security definer set search_path = public as $$
  select least(public.clausula_base(p_user, p_jugador) + pl.blindaje, public.clausula_tope(p_user, p_jugador))
    from plantilla pl where pl.user_id = p_user and pl.jugador_id = p_jugador
$$;
revoke all on function public.clausula_base(uuid, text), public.clausula_tope(uuid, text), public.clausula_de(uuid, text) from public, anon, authenticated;

-- Las cláusulas de mi sala (también las mías): para enseñarlas en el mercado y en la plantilla.
create or replace function public.clausulas_sala()
returns table (jugador_id text, user_id uuid, nombre text, clausula integer, tope integer, blindaje integer, protegido_hasta timestamptz)
language sql stable security definer set search_path = public as $$
  select p.jugador_id, p.user_id, pf.nombre, public.clausula_de(p.user_id, p.jugador_id), public.clausula_tope(p.user_id, p.jugador_id), p.blindaje,
         p.creado + ((select valor from ajustes where clave = 'clausula_proteccion_dias') * interval '1 day')
    from plantilla p join perfiles pf on pf.id = p.user_id
   where p.exclusivo and p.sala_id = public.mi_sala() and public.mi_sala() is not null
$$;
revoke all on function public.clausulas_sala() from public, anon;
grant execute on function public.clausulas_sala() to authenticated;

-- ============ MOVER UN JUGADOR ENTRE DOS PLANTILLAS (lo usan la cláusula y las ofertas aceptadas) ============
create or replace function public.mover_jugador(p_vendedor uuid, p_comprador uuid, p_jugador text, p_precio integer) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.mover_jugador(uuid, uuid, text, integer) from public, anon, authenticated;

-- ============ BLINDAR (subir la cláusula pagando la subida) ============
create or replace function public.blindar_jugador(p_jugador text, p_importe integer) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.blindar_jugador(text, integer) from public, anon;
grant execute on function public.blindar_jugador(text, integer) to authenticated;

-- ============ PAGAR LA CLÁUSULA ============
create or replace function public.pagar_clausula(p_jugador text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; comp text; own uuid; cre timestamptz; dias integer; usados integer; maxsem integer; cl integer; nom text; cid bigint;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin, nombre into sala, adm, comp from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no paga cláusulas'; end if;
  select p.user_id, p.creado into own, cre from plantilla p where p.jugador_id = p_jugador and p.exclusivo and p.sala_id = sala;
  if not found then raise exception 'Ese jugador no está fichado por nadie de tu sala: puedes ficharlo directamente'; end if;
  if own = uid then raise exception 'Ese jugador ya es tuyo'; end if;
  select valor into dias from ajustes where clave = 'clausula_proteccion_dias';
  if cre > now() - dias * interval '1 day' then
    raise exception 'Está protegido: lo fichó hace poco. Podrás pagar su cláusula el %', to_char((cre + dias * interval '1 day') at time zone 'Europe/Madrid', 'DD/MM "a las" HH24:MI');
  end if;
  select valor into maxsem from ajustes where clave = 'clausula_max_semana';
  select count(*) into usados from clausulazos where comprador = uid and creado > now() - interval '7 days';
  if usados >= maxsem then raise exception 'Solo puedes pagar % cláusula% cada 7 días', maxsem, case when maxsem = 1 then '' else 's' end; end if;
  cl := public.clausula_de(own, p_jugador);
  select nombre into nom from jugadores where id = p_jugador;
  perform public.mover_jugador(own, uid, p_jugador, cl);
  insert into clausulazos (sala_id, comprador, vendedor, jugador_id, importe) values (sala, uid, own, p_jugador, cl) returning id into cid;
  perform public.limpiar_actividad();
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id) values (sala, uid, 'clausula', p_jugador, cl, own);
  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (own, 'clausula-' || cid, 'traspaso', 'Te han fichado a ' || nom,
          comp || ' ha pagado su cláusula: ' || public.fmt_eur(cl) || '. El dinero ya está en tu saldo.')
  on conflict (user_id, clave) do nothing;
end $$;
revoke all on function public.pagar_clausula(text) from public, anon;
grant execute on function public.pagar_clausula(text) to authenticated;

-- ============ OFERTAS DE COMPRA ============
create or replace function public.hacer_oferta(p_jugador text, p_precio integer) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; comp text; own uuid; nominal integer; minimo integer; cl integer; horas integer; maxp integer; espera integer; disp integer; nom text; oid bigint;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin, nombre into sala, adm, comp from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no hace ofertas'; end if;
  select p.user_id into own from plantilla p where p.jugador_id = p_jugador and p.exclusivo and p.sala_id = sala;
  if not found then raise exception 'Ese jugador no está fichado por nadie de tu sala: puedes ficharlo directamente'; end if;
  if own = uid then raise exception 'Ese jugador ya es tuyo'; end if;
  select valor into horas from ajustes where clave = 'oferta_horas';
  select valor into maxp from ajustes where clave = 'ofertas_max';
  select valor into espera from ajustes where clave = 'oferta_espera_horas';
  nominal := public.precio_jugador(p_jugador); minimo := (nominal + 1) / 2; cl := public.clausula_de(own, p_jugador);
  if p_precio is null or p_precio < minimo then raise exception 'La oferta mínima por este jugador es % €', minimo; end if;
  if p_precio >= cl then raise exception 'Con % € ya alcanzas su cláusula (% €): págala directamente', p_precio, cl; end if;
  perform pg_advisory_xact_lock(hashtext('oferta' || uid::text));
  update ofertas_compra set estado = 'caducada', cerrada = now() where estado = 'pendiente' and creada <= now() - horas * interval '1 hour' and comprador = uid;
  if exists (select 1 from ofertas_compra where comprador = uid and jugador_id = p_jugador and estado = 'rechazada' and cerrada > now() - espera * interval '1 hour') then
    raise exception 'Te han rechazado hace poco una oferta por este jugador: espera un poco para volver a ofrecer';
  end if;
  update ofertas_compra set estado = 'retirada', cerrada = now() where comprador = uid and jugador_id = p_jugador and estado = 'pendiente';   -- la nueva sustituye a la anterior
  if (select count(*) from ofertas_compra where comprador = uid and estado = 'pendiente') >= maxp then
    raise exception 'Ya tienes % ofertas pendientes: espera a que te respondan o retira alguna', maxp;
  end if;
  select saldo into disp from public.saldo_de(uid);
  if p_precio > disp then raise exception 'No tienes dinero suficiente: ofreces % € y tienes % €', p_precio, disp; end if;
  select nombre into nom from jugadores where id = p_jugador;
  insert into ofertas_compra (sala_id, comprador, vendedor, jugador_id, precio) values (sala, uid, own, p_jugador, p_precio) returning id into oid;
  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (own, 'oferta-' || oid, 'traspaso', 'Oferta por ' || nom,
          comp || ' te ofrece ' || public.fmt_eur(p_precio) || ' por él. Tienes ' || horas || ' horas para responder desde el Mercado.')
  on conflict (user_id, clave) do nothing;
end $$;
revoke all on function public.hacer_oferta(text, integer) from public, anon;
grant execute on function public.hacer_oferta(text, integer) to authenticated;

create or replace function public.responder_oferta(p_id bigint, p_acepta boolean) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); o record; horas integer; nom text; resp text; sala uuid;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select valor into horas from ajustes where clave = 'oferta_horas';
  select * into o from ofertas_compra where id = p_id for update;
  if not found or o.vendedor <> uid or o.estado <> 'pendiente' then raise exception 'Esa oferta ya no está disponible'; end if;
  if o.creada <= now() - horas * interval '1 hour' then
    update ofertas_compra set estado = 'caducada', cerrada = now() where id = o.id;
    raise exception 'Esa oferta ha caducado';
  end if;
  select nombre into nom from jugadores where id = o.jugador_id;
  select nombre into resp from perfiles where id = uid;
  if not coalesce(p_acepta, false) then
    update ofertas_compra set estado = 'rechazada', cerrada = now() where id = o.id;
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (o.comprador, 'oferta-no-' || o.id, 'traspaso', 'Oferta rechazada por ' || nom, resp || ' ha rechazado tu oferta de ' || public.fmt_eur(o.precio) || '.')
    on conflict (user_id, clave) do nothing;
    return;
  end if;
  begin
    perform public.mover_jugador(uid, o.comprador, o.jugador_id, o.precio);
  exception when others then
    raise exception 'No se puede cerrar la oferta: %', sqlerrm;
  end;
  update ofertas_compra set estado = 'aceptada', cerrada = now() where id = o.id;
  perform public.limpiar_actividad();
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id) values (o.sala_id, o.comprador, 'traspaso', o.jugador_id, o.precio, uid);
  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (o.comprador, 'oferta-si-' || o.id, 'traspaso', nom || ' es tuyo', resp || ' ha aceptado tu oferta de ' || public.fmt_eur(o.precio) || '. Ya está en tu plantilla.')
  on conflict (user_id, clave) do nothing;
end $$;
revoke all on function public.responder_oferta(bigint, boolean) from public, anon;
grant execute on function public.responder_oferta(bigint, boolean) to authenticated;

create or replace function public.retirar_oferta_compra(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update ofertas_compra set estado = 'retirada', cerrada = now() where id = p_id and comprador = auth.uid() and estado = 'pendiente';
end $$;
revoke all on function public.retirar_oferta_compra(bigint) from public, anon;
grant execute on function public.retirar_oferta_compra(bigint) to authenticated;

-- Marca como caducadas las de más de 48 h y avisa a quien las puso. La web la llama al cargar.
create or replace function public.caducar_ofertas_compra() returns void
language plpgsql security definer set search_path = public as $$
declare r record; horas integer;
begin
  if auth.uid() is null then return; end if;
  select valor into horas from ajustes where clave = 'oferta_horas';
  for r in update ofertas_compra set estado = 'caducada', cerrada = now()
            where estado = 'pendiente' and creada <= now() - horas * interval '1 hour'
              and sala_id = (select sala_id from perfiles where id = auth.uid())
          returning id, comprador, jugador_id, precio loop
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (r.comprador, 'oferta-caduca-' || r.id, 'traspaso',
            'Ha caducado tu oferta por ' || coalesce((select nombre from jugadores where id = r.jugador_id), 'un jugador'),
            'No te respondieron en ' || horas || ' horas. Tu oferta de ' || public.fmt_eur(r.precio) || ' ya no vale.')
    on conflict (user_id, clave) do nothing;
  end loop;
end $$;
revoke all on function public.caducar_ofertas_compra() from public, anon;
grant execute on function public.caducar_ofertas_compra() to authenticated;

-- Mis ofertas pendientes: las que me hacen y las que hago.
create or replace function public.ofertas_compra_mias()
returns table (id bigint, jugador_id text, precio integer, comprador_id uuid, comprador text, vendedor_id uuid, vendedor text, creada timestamptz, caduca timestamptz, clausula integer)
language sql stable security definer set search_path = public as $$
  select o.id, o.jugador_id, o.precio, o.comprador, c.nombre, o.vendedor, v.nombre, o.creada,
         o.creada + ((select valor from ajustes where clave = 'oferta_horas') * interval '1 hour'),
         public.clausula_de(o.vendedor, o.jugador_id)
    from ofertas_compra o
    join perfiles c on c.id = o.comprador join perfiles v on v.id = o.vendedor
   where o.estado = 'pendiente' and (o.comprador = auth.uid() or o.vendedor = auth.uid())
     and o.creada > now() - (select valor from ajustes where clave = 'oferta_horas') * interval '1 hour'
   order by o.creada desc
$$;
revoke all on function public.ofertas_compra_mias() from public, anon;
grant execute on function public.ofertas_compra_mias() to authenticated;

-- ============ LA ACTIVIDAD ENTIENDE LAS CLÁUSULAS (la lectura no cambia: ya devuelve el tipo y el otro presidente) ============
