-- ============================================================
-- Actividad de la sala: un listado corto de lo que pasa en la sala.
-- Ejecuta DESPUÉS de 25_costes_semanales.sql. Es seguro ejecutarlo varias veces.
--
-- Se apunta solo (con triggers), sin tocar el resto de funciones:
--   fichaje  -> alguien ficha a un jugador libre (compra directa)
--   subasta  -> alguien gana una subasta
--   traspaso -> alguien compra a otro entrenador (aparecen los dos)
--   venta    -> alguien vende un jugador al banco
-- No se apuntan las pujas (son privadas hasta que se cierra la subasta) ni la cuenta de administrador.
-- ============================================================

create table if not exists public.actividad (
  id bigint generated always as identity primary key,
  sala_id uuid not null references public.salas(id) on delete cascade,
  user_id uuid not null references public.perfiles(id) on delete cascade,   -- quien protagoniza (en un traspaso, el comprador)
  tipo text not null check (tipo in ('fichaje', 'subasta', 'traspaso', 'venta')),
  jugador_id text not null references public.jugadores(id) on delete cascade,
  importe integer not null,
  otro_id uuid references public.perfiles(id) on delete set null,           -- en un traspaso, el vendedor
  creado timestamptz not null default now()
);
create index if not exists actividad_sala_creado on public.actividad (sala_id, creado desc);
alter table public.actividad enable row level security;
revoke all on public.actividad from anon, authenticated;   -- solo se lee con actividad_sala()

-- Limpieza: borra lo de más de 60 días, como mucho una vez al día (la primera vez que se apunta algo cada día).
-- Se acuerda del último día en ajustes ('actividad_limpieza' = días desde 1970); el update bloquea la fila, así que solo un proceso limpia.
insert into public.ajustes (clave, valor) values ('actividad_limpieza', 0) on conflict (clave) do nothing;
create or replace function public.limpiar_actividad() returns void
language plpgsql security definer set search_path = public as $$
declare hoy integer := current_date - date '1970-01-01';
begin
  update ajustes set valor = hoy where clave = 'actividad_limpieza' and valor < hoy;
  if found then delete from actividad where creado < now() - interval '60 days'; end if;
end $$;
revoke all on function public.limpiar_actividad() from public, anon, authenticated;

-- Fichajes (compra directa y subasta ganada). Los traspasos se apuntan al cerrarse la oferta.
create or replace function public.apuntar_fichaje() returns trigger
language plpgsql security definer set search_path = public as $$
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
drop trigger if exists t_actividad_fichaje on public.plantilla;
create trigger t_actividad_fichaje after insert on public.plantilla
  for each row execute function public.apuntar_fichaje();

-- Ventas al banco (el vendedor cobra la mitad de lo que pagó).
create or replace function public.apuntar_venta() returns trigger
language plpgsql security definer set search_path = public as $$
declare sala uuid; adm boolean;
begin
  if current_setting('fantasy.traspaso', true) = '1' then return old; end if;
  select sala_id, es_admin into sala, adm from perfiles where id = old.user_id;   -- si borran al usuario, ya no existe
  if sala is null or coalesce(adm, false) then return old; end if;
  perform public.limpiar_actividad();
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe)
  values (sala, old.user_id, 'venta', old.jugador_id, old.precio_pagado / 2);
  return old;
end $$;
drop trigger if exists t_actividad_venta on public.plantilla;
create trigger t_actividad_venta after delete on public.plantilla
  for each row execute function public.apuntar_venta();

-- Traspasos entre entrenadores.
create or replace function public.apuntar_traspaso() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.estado = 'vendida' and old.estado <> 'vendida' and new.comprador is not null then
    perform public.limpiar_actividad();
    insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id)
    values (new.sala_id, new.comprador, 'traspaso', new.jugador_id, new.precio, new.vendedor);
  end if;
  return new;
end $$;
drop trigger if exists t_actividad_traspaso on public.ofertas_venta;
create trigger t_actividad_traspaso after update of estado on public.ofertas_venta
  for each row execute function public.apuntar_traspaso();

-- Lo último que ha pasado en mi sala (máximo 50, de los últimos 30 días).
create or replace function public.actividad_sala(p_limite integer default 30)
returns table (id bigint, tipo text, user_id uuid, nombre text, jugador_id text, importe integer, otro_id uuid, otro text, creado timestamptz)
language sql stable security definer set search_path = public as $$
  select a.id, a.tipo, a.user_id, p.nombre, a.jugador_id, a.importe, a.otro_id, o.nombre, a.creado
    from actividad a
    join perfiles p on p.id = a.user_id
    left join perfiles o on o.id = a.otro_id
   where a.sala_id = (select sala_id from perfiles where id = auth.uid())
     and a.creado > now() - interval '30 days'
   order by a.creado desc, a.id desc
   limit least(greatest(coalesce(p_limite, 30), 1), 50)
$$;
revoke all on function public.actividad_sala(integer) from public, anon;
grant execute on function public.actividad_sala(integer) to authenticated;
