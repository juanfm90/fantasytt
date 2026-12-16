-- ============================================================
--  18. Traspasos entre entrenadores de una sala
--  Un entrenador pone a la venta a uno de sus jugadores a un precio fijo. El primero de su sala que pague ese
--  precio se lo queda. Reglas:
--   · El precio va de la mitad al triple del valor del jugador (evita regalos y pasar dinero entre amigos).
--   · Quien compra necesita dinero, hueco en la plantilla y no pasar el tope por equipo.
--   · El vendedor cobra el precio íntegro. Se apunta en `ventas` como "pérdida" = lo que pagó - precio (puede ser negativa).
--   · El jugador deja las alineaciones aún abiertas del vendedor (las jornadas cerradas conservan su historial).
--   · Si el vendedor lo vende al banco, o lo cede, la oferta se retira sola.
--  Ejecútalo entero en el SQL Editor (después de 17_avisos.sql). Se puede repetir sin problema.
-- ============================================================
create table if not exists public.ofertas_venta (
  id bigint generated always as identity primary key,
  sala_id uuid not null,
  vendedor uuid not null references public.perfiles(id) on delete cascade,
  jugador_id text not null references public.jugadores(id) on delete cascade,
  precio integer not null check (precio > 0),
  estado text not null default 'activa' check (estado in ('activa', 'vendida', 'retirada')),
  comprador uuid references public.perfiles(id) on delete set null,
  creada timestamptz not null default now(),
  cerrada timestamptz
);
create unique index if not exists un_oferta_activa on public.ofertas_venta (vendedor, jugador_id) where estado = 'activa';
alter table public.ofertas_venta enable row level security;
revoke all on public.ofertas_venta from anon, authenticated;   -- solo se toca desde las funciones de abajo

-- Un tipo de aviso más: traspaso.
alter table public.avisos drop constraint if exists avisos_tipo_check;
alter table public.avisos add constraint avisos_tipo_check check (tipo in ('tanda', 'puja', 'cierre', 'resultados', 'traspaso'));

-- Al ceder un jugador no se aplica la venta al banco (el vendedor cobra el precio de la oferta).
create or replace function public.cobrar_venta() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if current_setting('fantasy.traspaso', true) = '1' then return old; end if;
  if exists (select 1 from perfiles where id = old.user_id) then   -- no apuntar ventas al borrar un usuario
    insert into ventas (user_id, jugador_id, perdida) values (old.user_id, old.jugador_id, old.precio_pagado - old.precio_pagado / 2);
  end if;
  return old;
end $$;

-- Si el jugador sale de la plantilla (venta al banco), sus ofertas activas se retiran.
create or replace function public.retirar_ofertas_al_salir() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update ofertas_venta set estado = 'retirada', cerrada = now()
   where vendedor = old.user_id and jugador_id = old.jugador_id and estado = 'activa';
  return old;
end $$;
drop trigger if exists t_retirar_ofertas on public.plantilla;
create trigger t_retirar_ofertas after delete on public.plantilla
  for each row execute function public.retirar_ofertas_al_salir();

-- ============ OFERTAS DE MI SALA ============
create or replace function public.ofertas_sala()
returns table (id bigint, jugador_id text, precio integer, vendedor_id uuid, vendedor text, creada timestamptz)
language sql stable security definer set search_path = public as $$
  select o.id, o.jugador_id, o.precio, o.vendedor, p.nombre, o.creada
    from ofertas_venta o join perfiles p on p.id = o.vendedor
   where o.estado = 'activa' and o.sala_id = (select sala_id from perfiles where id = auth.uid())
   order by o.creada desc
$$;
revoke all on function public.ofertas_sala() from public, anon;
grant execute on function public.ofertas_sala() to authenticated;

-- ============ OFRECER Y RETIRAR ============
create or replace function public.ofrecer_jugador(p_jugador text, p_precio integer) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.ofrecer_jugador(text, integer) from public, anon;
grant execute on function public.ofrecer_jugador(text, integer) to authenticated;

create or replace function public.retirar_oferta(p_jugador text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update ofertas_venta set estado = 'retirada', cerrada = now()
   where vendedor = auth.uid() and jugador_id = p_jugador and estado = 'activa';
end $$;
revoke all on function public.retirar_oferta(text) from public, anon;
grant execute on function public.retirar_oferta(text) to authenticated;

-- ============ COMPRAR ============
create or replace function public.comprar_jugador(p_oferta bigint) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sala uuid; adm boolean; o record; disp integer; pagado integer; nom text; comp text;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select sala_id, es_admin, nombre into sala, adm, comp from perfiles where id = uid;
  if sala is null then raise exception 'Únete a una sala con un enlace de invitación para jugar'; end if;
  if coalesce(adm, false) then raise exception 'La cuenta de administrador no hace traspasos'; end if;
  select * into o from ofertas_venta where id = p_oferta for update;
  if not found or o.estado <> 'activa' or o.sala_id <> sala then raise exception 'Esa oferta ya no está disponible'; end if;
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
