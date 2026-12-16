-- Mercado por tandas: los jugadores empiezan ocultos y se liberan poco a poco. Los 3 mejores de cada tanda se subastan.
-- Ejecuta DESPUÉS de 15_exclusividad.sql. No borra nada.
--
-- Reglas:
--  * Los jugadores se reparten al azar en 10 tandas del 10 % cada una (el reparto es el mismo para todas las salas).
--  * La tanda 1 se libera al ejecutar este script. Cada tanda siguiente se libera cuando termina la jornada de la anterior.
--    Tanda k pertenece a la jornada (liberacion_inicio + k - 1) y su subasta cierra al terminar esa jornada (día 'fin', 24:00 de Madrid).
--  * Un jugador oculto no se puede fichar ni ver. Uno liberado se ficha por compra directa: gana el primero que lo compra.
--  * Los 3 mejores de cada tanda (más puntos; a igualdad, mejor % de victorias) van a SUBASTA hasta el cierre de su jornada:
--      - La puja tiene que superar el valor del jugador. Solo la ves tú (pujas cerradas).
--      - Al cerrar, gana la puja más alta de cada sala (a igualdad, la primera) y paga lo que pujó.
--      - El dinero de tus pujas queda reservado y no lo puedes gastar. Si pierdes, se libera.
--      - Si nadie puja, o el ganador ya no tiene hueco (plantilla llena, tope por equipo), pasa al siguiente o se libera como los demás.
--  * Las subastas se cierran solas la primera vez que alguien entra al mercado después de la hora de cierre.
--  * Las cuentas de administrador (pruebas) se saltan estas reglas, como en el resto del juego.

-- ============ AJUSTES ============
insert into public.ajustes (clave, valor) values ('liberacion_inicio', 8) on conflict (clave) do nothing;   -- jornada de la tanda 1

-- ============ TABLAS ============
create table if not exists public.liberacion (
  jugador_id text primary key references public.jugadores(id) on delete cascade,
  tanda smallint not null check (tanda between 1 and 10)
);
create table if not exists public.subastas (
  jugador_id text primary key references public.jugadores(id) on delete cascade,
  tanda smallint not null,
  abre timestamptz not null,
  cierra timestamptz not null
);
create table if not exists public.pujas (
  id bigint generated always as identity primary key,
  sala_id uuid not null,
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jugador_id text not null references public.jugadores(id) on delete cascade,
  importe integer not null check (importe > 0),
  estado text not null default 'activa' check (estado in ('activa', 'ganada', 'perdida', 'sin_plaza')),
  creada timestamptz not null default now(),
  actualizada timestamptz not null default now(),
  unique (user_id, jugador_id)
);
create index if not exists pujas_sala_jugador on public.pujas (sala_id, jugador_id);
alter table public.liberacion enable row level security;
alter table public.subastas   enable row level security;
alter table public.pujas      enable row level security;
revoke all on public.liberacion, public.subastas, public.pujas from anon, authenticated;   -- solo desde las funciones de abajo

-- Reparto al azar en 10 tandas iguales. Los jugadores que ya están en alguna plantilla (pruebas) quedan liberados.
insert into public.liberacion (jugador_id, tanda)
select id, ntile(10) over (order by md5(id || 'fantasy-superdivision-2026'))
  from public.jugadores
on conflict (jugador_id) do nothing;
update public.liberacion set tanda = 1 where jugador_id in (select jugador_id from public.plantilla);

-- ============ CALENDARIO DE TANDAS ============
create or replace function public.tanda_cierra(k integer) returns timestamptz
language sql stable set search_path = public as $$
  select ((fin + 1)::timestamp at time zone 'Europe/Madrid')
    from jornadas where n = (select valor from ajustes where clave = 'liberacion_inicio') + k - 1
$$;
create or replace function public.tanda_abre(k integer) returns timestamptz
language sql stable set search_path = public as $$
  select case when k <= 1 then '-infinity'::timestamptz else public.tanda_cierra(k - 1) end
$$;
create or replace function public.jugador_oculto(pid text) returns boolean
language sql stable set search_path = public as $$
  select coalesce((select public.tanda_abre(l.tanda) > now() from liberacion l where l.jugador_id = pid), false)
$$;

-- ============ SALDO: lo reservado en pujas no se puede gastar ============
create or replace function public.saldo_de(uid uuid)
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language sql stable security definer set search_path = public as $$
  with x as (
    select coalesce((select sum(euros) from puntos_usuario where user_id = uid), 0)::integer as ing,
           coalesce((select sum(precio_pagado) from plantilla where user_id = uid), 0)::integer as gas,
           coalesce((select sum(perdida) from ventas where user_id = uid), 0)::integer as per,
           coalesce((select sum(importe) from pujas where user_id = uid and estado = 'activa'), 0)::integer as res)
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per - res, ing, gas, per from x
$$;
revoke all on function public.saldo_de(uuid) from public, anon, authenticated;

-- Al cobrar un fichaje ganado en subasta, el precio es la puja (ya estaba reservada).
create or replace function public.pagar_fichaje() returns trigger
language plpgsql security definer set search_path = public as $$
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

-- ============ ABRIR TANDAS Y CERRAR SUBASTAS (se llama sola) ============
create or replace function public.procesar_mercado() returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.procesar_mercado() from public, anon, authenticated;

-- ============ COMPRA DIRECTA: solo jugadores liberados y fuera de subasta ============
create or replace function public.disponibilidad_fichaje() returns trigger
language plpgsql security definer set search_path = public as $$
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
drop trigger if exists t_disponibilidad on public.plantilla;
create trigger t_disponibilidad before insert on public.plantilla
  for each row execute function public.disponibilidad_fichaje();

-- ============ PUJAR ============
create or replace function public.pujar(pid text, cantidad integer) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.pujar(text, integer) from public, anon;
grant execute on function public.pujar(text, integer) to authenticated;

create or replace function public.retirar_puja(pid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.procesar_mercado();
  delete from pujas p using subastas s
   where p.user_id = auth.uid() and p.jugador_id = pid and p.estado = 'activa' and s.jugador_id = p.jugador_id and s.cierra > now();
end $$;
revoke all on function public.retirar_puja(text) from public, anon;
grant execute on function public.retirar_puja(text) to authenticated;

-- ============ ESTADO DEL MERCADO PARA LA WEB ============
create or replace function public.mercado_estado() returns json
language plpgsql security definer set search_path = public as $$
begin
  perform public.procesar_mercado();
  return json_build_object(
    'ahora', now(),
    'ocultos', coalesce((select json_agg(l.jugador_id) from liberacion l where public.tanda_abre(l.tanda) > now()), '[]'::json),
    'proxima', (select min(a) from (select public.tanda_abre(k) as a from generate_series(1, 10) k) x where a > now()),
    'subastas', coalesce((
      select json_agg(json_build_object('jugador_id', s.jugador_id, 'cierra', s.cierra, 'minimo', public.precio_jugador(s.jugador_id),
               'mi_puja', (select pu.importe from pujas pu where pu.user_id = auth.uid() and pu.jugador_id = s.jugador_id and pu.estado = 'activa'))
             order by s.cierra, s.jugador_id)
        from subastas s where s.abre <= now() and s.cierra > now()), '[]'::json),
    'mis_pujas', coalesce((
      select json_agg(json_build_object('jugador_id', q.jugador_id, 'importe', q.importe, 'estado', q.estado) order by q.actualizada desc)
        from (select * from pujas where user_id = auth.uid() and estado <> 'activa' order by actualizada desc limit 10) q), '[]'::json)
  );
end $$;
revoke all on function public.mercado_estado() from public, anon;
grant execute on function public.mercado_estado() to authenticated;

-- mi_saldo cierra antes las subastas vencidas, para que el dinero reservado ya esté devuelto o gastado
create or replace function public.mi_saldo()
returns table (saldo integer, ingresos integer, gastado integer, perdido integer)
language plpgsql security definer set search_path = public as $$
begin
  perform public.procesar_mercado();
  return query select * from public.saldo_de(auth.uid());
end $$;
revoke all on function public.mi_saldo() from public, anon;
grant execute on function public.mi_saldo() to authenticated;

-- ============ ARRANQUE: abre la tanda 1 y sortea sus 3 subastas ============
select public.procesar_mercado();
