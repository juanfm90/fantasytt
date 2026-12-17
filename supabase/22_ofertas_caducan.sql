-- ============================================================
--  22. Las ofertas de venta caducan a los 7 días
--  Una oferta puesta a la venta entre entrenadores dura 7 días desde que se publica (o se vuelve a publicar).
--  Pasado ese tiempo deja de verse y de poder comprarse, y el vendedor recibe un aviso. El jugador sigue siendo
--  suyo; puede volver a ofrecerlo cuando quiera (eso reinicia los 7 días).
--  Ejecútalo entero en el SQL Editor (después de 18_traspasos.sql). Se puede repetir sin problema.
-- ============================================================

-- Ofertas de mi sala: solo las que no han caducado, con su fecha de caducidad.
drop function if exists public.ofertas_sala();
create or replace function public.ofertas_sala()
returns table (id bigint, jugador_id text, precio integer, vendedor_id uuid, vendedor text, creada timestamptz, caduca timestamptz)
language sql stable security definer set search_path = public as $$
  select o.id, o.jugador_id, o.precio, o.vendedor, p.nombre, o.creada, o.creada + interval '7 days'
    from ofertas_venta o join perfiles p on p.id = o.vendedor
   where o.estado = 'activa' and o.creada > now() - interval '7 days'
     and o.sala_id = (select sala_id from perfiles where id = auth.uid())
   order by o.creada desc
$$;
revoke all on function public.ofertas_sala() from public, anon;
grant execute on function public.ofertas_sala() to authenticated;

-- Comprar: una oferta caducada ya no se puede comprar.
create or replace function public.comprar_jugador(p_oferta bigint) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.comprar_jugador(bigint) from public, anon;
grant execute on function public.comprar_jugador(bigint) to authenticated;

-- Retira las ofertas caducadas de mi sala y avisa a quien las puso. La web la llama al cargar las ofertas.
create or replace function public.caducar_ofertas() returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.caducar_ofertas() from public, anon;
grant execute on function public.caducar_ofertas() to authenticated;
