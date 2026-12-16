-- Dinero y mercado de fichajes.
-- Ejecuta DESPUÉS de 11_valoracion.sql. BORRA las plantillas y alineaciones actuales (eran de prueba).
--
-- Reglas:
--  * Cada usuario empieza con 'dinero_inicial' euros.
--  * Fichar a un jugador cuesta según su valoración (fija): precio = base * e^(pendiente/1000 * valoración), redondeado a 100 €.
--  * Cada punto que consigue un jugador de tu alineación (titular, o reserva que entra; el capitán cuenta doble)
--    te da 'euros_por_punto' euros.
--  * Al vender, recibes la MITAD de lo que pagaste.
--  * El dinero nunca puede ser negativo: no se puede fichar sin saldo suficiente.
-- Saldo = dinero inicial + dinero por puntos - lo que pagaste por tu plantilla actual - lo que perdiste en tus ventas.
-- (Al vender, el jugador deja de contar como gasto y se apunta la pérdida: así recuperas justo la mitad.)

-- ============ AJUSTES ============
insert into public.ajustes (clave, valor) values
  ('dinero_inicial', 100000), ('euros_por_punto', 1000), ('precio_base', 8000), ('precio_pendiente', 27)
on conflict (clave) do nothing;

-- ============ TABLAS ============
alter table public.plantilla add column if not exists precio_pagado integer not null default 0;

create table if not exists public.ventas (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  jugador_id text not null,
  perdida integer not null,        -- lo que pierdes en la venta (la mitad de lo que pagaste)
  creado timestamptz not null default now()
);
alter table public.ventas enable row level security;
revoke all on public.ventas from anon, authenticated;   -- solo se toca desde las funciones de abajo

-- ============ EMPEZAR DE CERO ============
drop trigger if exists t_cobrar_venta on public.plantilla;   -- por si se ejecuta el script dos veces
delete from public.alineaciones;
delete from public.plantilla;
delete from public.ventas;

-- ============ PRECIO Y SALDO ============
create or replace function public.precio_de(v integer) returns integer
language sql stable set search_path = public as $$
  select (round(
    (select valor from ajustes where clave = 'precio_base')
    * exp((select valor from ajustes where clave = 'precio_pendiente') / 1000.0 * v) / 100.0) * 100)::integer
$$;

create or replace function public.saldo_de(uid uuid)
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language sql stable security definer set search_path = public as $$
  with x as (
    select coalesce((select sum(puntos) from puntos_usuario where user_id = uid), 0)::integer
             * (select valor from ajustes where clave = 'euros_por_punto') as ing,
           coalesce((select sum(precio_pagado) from plantilla where user_id = uid), 0)::integer as gas,
           coalesce((select sum(perdida) from ventas where user_id = uid), 0)::integer as per)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per, ing, gas, per from x
$$;
revoke all on function public.saldo_de(uuid) from public, anon, authenticated;

create or replace function public.mi_saldo()
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language sql stable security definer set search_path = public as $$
  select * from public.saldo_de(auth.uid())
$$;
revoke all on function public.mi_saldo() from public, anon;
grant execute on function public.mi_saldo() to authenticated;

-- ============ COBRAR AL FICHAR ============
create or replace function public.pagar_fichaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare v integer; precio integer; s integer;
begin
  perform pg_advisory_xact_lock(hashtext(new.user_id::text));   -- evita gastar dos veces el mismo dinero
  select valoracion into v from jugadores where id = new.jugador_id;
  if v is null then
    perform public.fijar_valoraciones();
    select valoracion into v from jugadores where id = new.jugador_id;
  end if;
  precio := public.precio_de(coalesce(v, 0));
  select saldo into s from public.saldo_de(new.user_id);
  if precio > s then
    raise exception 'No tienes dinero suficiente: cuesta % € y tienes % €', precio, s;
  end if;
  new.precio_pagado := precio;
  return new;
end $$;
drop trigger if exists t_pagar_fichaje on public.plantilla;
create trigger t_pagar_fichaje before insert on public.plantilla
  for each row execute function public.pagar_fichaje();

-- ============ VENDER: DEVUELVE LA MITAD ============
create or replace function public.cobrar_venta() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from perfiles where id = old.user_id) then   -- no apuntar ventas al borrar un usuario
    insert into ventas (user_id, jugador_id, perdida) values (old.user_id, old.jugador_id, old.precio_pagado - old.precio_pagado / 2);
  end if;
  return old;
end $$;
drop trigger if exists t_cobrar_venta on public.plantilla;
create trigger t_cobrar_venta before delete on public.plantilla
  for each row execute function public.cobrar_venta();
