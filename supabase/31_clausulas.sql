-- ============================================================
-- Cláusulas de rescisión y ofertas de compra entre presidentes de una sala.
-- Ejecuta DESPUÉS de 30_patrocinadores.sql. Es seguro ejecutarlo varias veces.
--
-- CLÁUSULA   Cada jugador fichado lleva una cláusula visible para toda la sala.
--            · Cláusula = 150 % del mayor entre lo que pagaste y su valor de mercado, más lo que hayas blindado.
--            · Blindar = subirla pagando la subida entera (ese dinero se pierde). Tope: 300 % de ese valor.
--            · Un jugador recién fichado (subasta, compra, traspaso o cláusula) está protegido 7 días.
-- OFERTAS    Solo se puede ofertar con la alineación del rival ya visible: de viernes 00:00 hasta el domingo.
--            · Una oferta va del valor del jugador (más lo blindado) hasta su cláusula. Puede ser por cualquier jugador:
--              titular, banquillo o suplente.
--            · Pagar la cláusula entera es una oferta por ese importe: gana salvo que alguien más pague lo mismo antes que tú.
--            · Defensa: si el dueño blinda al jugador antes de resolver y tu oferta queda por debajo de su nuevo mínimo, se anula.
--            · TODO se resuelve al terminar la semana (lunes 00:00), para que nadie pierda puntos de partidos ya jugados.
--              Gana la oferta más alta; en empate, la primera. Quien no gana no pierde nada.
--            · El dinero de una oferta queda BLOQUEADO hasta la resolución (no puedes gastarlo en otra cosa).
--            · Máximo 3 ofertas pendientes y 1 cláusula por semana.
-- Los importes y plazos están en la tabla de ajustes. Los avisos llegan a la campana y los movimientos salen en la actividad.
-- ============================================================

insert into public.ajustes (clave, valor) values
  ('clausula_pct', 150), ('clausula_max_pct', 300), ('clausula_proteccion_dias', 7), ('clausula_max_semana', 1), ('ofertas_max', 3)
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
  jornada integer not null,                         -- la semana cuya alineación se vio al ofertar
  precio integer not null check (precio > 0),
  es_clausula boolean not null default false,       -- pagó la cláusula entera
  estado text not null default 'pendiente' check (estado in ('pendiente', 'ganada', 'perdida', 'retirada', 'anulada')),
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

-- ============ EL DINERO DE LAS OFERTAS PENDIENTES QUEDA BLOQUEADO ============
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
           coalesce((select sum(importe) from pujas where user_id = uid and estado = 'activa'), 0)::integer
             + coalesce((select sum(precio) from ofertas_compra where comprador = uid and estado = 'pendiente'), 0)::integer as res)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per - cos - res + porra, ing, gas, per from x
$$;
revoke all on function public.saldo_de(uuid) from public, anon, authenticated;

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

-- ============ VENTANA DE OFERTAS: alineación del rival visible (jornada cerrada) y partidos sin terminar ============
create or replace function public.ventana_ofertas()
returns table (jornada integer, resuelve timestamptz)
language sql stable security definer set search_path = public as $$
  select j.n, ((j.fin + 1)::timestamp at time zone 'Europe/Madrid')
    from jornadas j
   where now() >= j.cierre and now() < ((j.fin + 1)::timestamp at time zone 'Europe/Madrid')
   order by j.n limit 1
$$;
revoke all on function public.ventana_ofertas() from public, anon;
grant execute on function public.ventana_ofertas() to authenticated;

-- ============ OFERTAR (pagar la cláusula entera es ofertar su importe) ============
create or replace function public.hacer_oferta(p_jugador text, p_precio integer) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.hacer_oferta(text, integer) from public, anon;
grant execute on function public.hacer_oferta(text, integer) to authenticated;

create or replace function public.pagar_clausula(p_jugador text) returns void
language plpgsql security definer set search_path = public as $$
declare own uuid; sala uuid;
begin
  select sala_id into sala from perfiles where id = auth.uid();
  select p.user_id into own from plantilla p where p.jugador_id = p_jugador and p.exclusivo and p.sala_id = sala;
  if not found then raise exception 'Ese jugador no está fichado por nadie de tu sala: puedes ficharlo directamente'; end if;
  perform public.hacer_oferta(p_jugador, public.clausula_de(own, p_jugador));
end $$;
revoke all on function public.pagar_clausula(text) from public, anon;
grant execute on function public.pagar_clausula(text) to authenticated;

create or replace function public.retirar_oferta_compra(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update ofertas_compra set estado = 'retirada', cerrada = now() where id = p_id and comprador = auth.uid() and estado = 'pendiente';
end $$;
revoke all on function public.retirar_oferta_compra(bigint) from public, anon;
grant execute on function public.retirar_oferta_compra(bigint) to authenticated;

drop function if exists public.responder_oferta(bigint, boolean);
drop function if exists public.caducar_ofertas_compra();

-- ============ RESOLVER LAS OFERTAS AL TERMINAR LA SEMANA ============
-- Por cada jugador con ofertas pendientes de una semana ya terminada: gana la cláusula vigente cubierta, y si no, la oferta más alta
-- (en empate, la primera). El dinero de las demás se libera. Si el ganador ya no puede recibirlo (plantilla llena, tope por equipo...),
-- pasa al siguiente. La web la llama al cargar; no hace nada si no hay nada que resolver.
drop function if exists public.resolver_ofertas_compra();
create or replace function public.resolver_ofertas_compra() returns integer
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.resolver_ofertas_compra() from public, anon;
grant execute on function public.resolver_ofertas_compra() to authenticated;

drop function if exists public.ofertas_compra_mias();
-- Mis ofertas pendientes y cuántas hay sobre mis jugadores (sin decir quién ni cuánto).
create or replace function public.ofertas_compra_mias()
returns table (id bigint, tipo text, jugador_id text, precio integer, es_clausula boolean, vendedor_id uuid, vendedor text, resuelve timestamptz, clausula integer, cuantas integer)
language sql stable security definer set search_path = public as $$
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
revoke all on function public.ofertas_compra_mias() from public, anon;
grant execute on function public.ofertas_compra_mias() to authenticated;

-- ============ LA ACTIVIDAD ENTIENDE LAS CLÁUSULAS (la lectura no cambia: ya devuelve el tipo y el otro presidente) ============
