-- Doble o nada en el duelo. Ejecuta DESPUÉS de fr_11_jornadas.sql. Se puede repetir.
-- Con la jornada abierta, uno de los dos reta y el otro acepta o pasa (una vez por duelo). Si acepta, cada uno pone ajustes.duelo_reto:
-- quien gana cobra el premio y lo del otro; quien pierde se queda sin lo suyo; en tablas, cada uno recupera lo que puso.
-- Lo del que reta queda reservado hasta que contesten o se bloquee la jornada (saldo_de). Al aceptar se cobra a los dos en ventas ('reto-<jornada>').
begin;
insert into public.ajustes (clave, valor) values ('duelo_reto', 5000) on conflict (clave) do nothing;
alter table public.duelos add column if not exists reto text check (reto in ('pedido', 'aceptado', 'rechazado'));
alter table public.duelos add column if not exists reto_por uuid references public.perfiles(id) on delete set null;
alter table public.duelos add column if not exists reto_importe integer check (reto_importe > 0);
create index if not exists duelos_reto_por on public.duelos (reto_por) where reto_por is not null;
alter table public.actividad drop constraint if exists actividad_tipo_check;
alter table public.actividad drop constraint if exists actividad_jugador_check;
alter table public.actividad alter column jugador_id drop not null;   -- los retos no van de un jugador
alter table public.actividad add constraint actividad_jugador_check check (jugador_id is not null or tipo in ('reto', 'reto_si', 'reto_no'));
alter table public.actividad add constraint actividad_tipo_check check (tipo in ('fichaje', 'subasta', 'traspaso', 'venta', 'clausula', 'reto', 'reto_si', 'reto_no'));

create or replace function public.saldo_de(uid uuid) RETURNS TABLE(saldo integer, ingresos integer, gastado integer, perdido integer)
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
             + coalesce((select sum(precio) from ofertas_compra where comprador = uid and estado = 'pendiente'), 0)::integer
             + coalesce((select sum(d.reto_importe) from duelos d join jornadas j on j.n = d.jornada where d.reto_por = uid and d.reto = 'pedido' and now() < j.cierre), 0)::integer as res)   -- reto lanzado y sin contestar: reservado hasta que se bloquee la jornada
  select (select valor from ajustes where clave = 'dinero_inicial') + ing - gas - per - cos - res + porra, ing, gas, per from x
$$;

create or replace function public.resolver_duelos() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare d record; pa integer; pb integer; gan uuid; prem integer; empate integer; hechos integer := 0; media numeric; na text; nb text; bote integer;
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
    bote := case when d.reto = 'aceptado' then d.reto_importe else 0 end;   -- doble o nada: lo que puso cada uno al aceptarse
    update duelos set estado = 'resuelto', pts_a = pa, pts_b = pb, ganador = gan,
      premio_a = case when gan = d.a then prem + bote when gan is null and d.b is not null then empate else 0 end,
      premio_b = case when gan = d.b then prem + bote when gan is null and d.b is not null then empate else 0 end
     where id = d.id;
    insert into ventas (user_id, jugador_id, perdida)
    select x.u, 'duelo-' || d.jornada, -x.imp from (values (d.a, case when gan = d.a then prem when gan is null and d.b is not null then empate else 0 end),
                                                          (d.b, case when gan = d.b then prem when gan is null and d.b is not null then empate else 0 end)) as x(u, imp)
     where x.u is not null and x.imp > 0;
    insert into ventas (user_id, jugador_id, perdida)   -- quien gana recupera lo suyo y se lleva lo del otro; en tablas, cada uno lo suyo
    select x.u, 'reto-' || d.jornada, -(case when gan is null then bote else 2 * bote end) from (values (d.a), (d.b)) as x(u)
     where bote > 0 and (gan is null or gan = x.u);
    insert into avisos (user_id, clave, tipo, titulo, texto)
    select x.u, 'duelo-res-' || d.id, 'resultados',
           case when d.b is null then (case when gan = d.a then 'Has superado a la media' else 'No has superado a la media' end)
                when gan is null then 'Duelo en tablas' when gan = x.u then 'Has ganado el duelo' else 'Has perdido el duelo' end,
           case when d.b is null then 'Tus ' || pa || ' puntos contra una media de ' || pb || '.' || (case when gan = d.a then ' Cobras ' || public.fmt_eur(prem) || '.' else '' end)
                else na || ' ' || pa || ' - ' || pb || ' ' || nb || (case when gan is null then '. Cada uno cobra ' || public.fmt_eur(empate) || (case when bote > 0 then ' y recupera los ' || public.fmt_eur(bote) || ' del doble o nada.' else '.' end) when gan = x.u then '. Cobras ' || public.fmt_eur(prem + bote) || (case when bote > 0 then ' por el doble o nada.' else '.' end) when bote > 0 then '. Pierdes los ' || public.fmt_eur(bote) || ' del doble o nada.' else '.' end) end
      from (values (d.a), (d.b)) as x(u) where x.u is not null
    on conflict (user_id, clave) do nothing;
    hechos := hechos + 1;
  end loop;
  return hechos;
end $$;

drop function if exists public.duelos_sala();   -- cambia lo que devuelve
create function public.duelos_sala() returns table(id bigint, jornada integer, a uuid, a_nombre text, b uuid, b_nombre text, estado text, pts_a integer, pts_b integer, ganador uuid, premio_a integer, premio_b integer, reto text, reto_por uuid, reto_importe integer)
language sql stable security definer set search_path to 'public' as $$
  select d.id, d.jornada, d.a, pa.nombre, d.b, pb.nombre, d.estado, d.pts_a, d.pts_b, d.ganador, d.premio_a, d.premio_b, d.reto, d.reto_por, d.reto_importe
    from duelos d join perfiles pa on pa.id = d.a left join perfiles pb on pb.id = d.b
   where d.sala_id = (select sala_id from perfiles where id = auth.uid())
   order by d.jornada desc, d.id limit 400
$$;
revoke all on function public.duelos_sala() from public, anon;
grant execute on function public.duelos_sala() to authenticated;

create or replace function public.retar_duelo(p_duelo bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
declare uid uuid := auth.uid(); d record; rv uuid; imp integer; disp integer;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  perform pg_advisory_xact_lock(hashtext(uid::text));   -- el mismo cerrojo que al fichar: no se gasta dos veces el mismo dinero
  select * into d from duelos where id = p_duelo and uid in (a, b) for update;
  if d.id is null then raise exception 'Ese duelo no es tuyo'; end if;
  if d.b is null then raise exception 'Esta jornada descansas: no hay a quien retar'; end if;
  if d.estado <> 'pendiente' or not coalesce(public.jornada_editable(d.jornada), false) then raise exception 'Solo se puede retar con la jornada abierta'; end if;
  if d.reto is not null then raise exception 'En este duelo ya se ha lanzado el doble o nada'; end if;
  select valor into imp from ajustes where clave = 'duelo_reto';
  select saldo into disp from public.saldo_de(uid);
  if imp > disp then raise exception 'No tienes dinero suficiente: el doble o nada cuesta % y tienes %', public.fmt_eur(imp), public.fmt_eur(disp); end if;
  rv := case when d.a = uid then d.b else d.a end;
  update duelos set reto = 'pedido', reto_por = uid, reto_importe = imp where id = d.id;
  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (rv, 'reto-' || d.id, 'traspaso', (select nombre from perfiles where id = uid) || ' te reta a doble o nada',
          'Cada uno pone ' || public.fmt_eur(imp) || ' y quien gane el duelo se lo lleva todo. Contesta en Equipo antes de que se bloquee la jornada.')
  on conflict (user_id, clave) do nothing;
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id) values (d.sala_id, uid, 'reto', null, imp, rv);
end $$;
revoke all on function public.retar_duelo(bigint) from public, anon;
grant execute on function public.retar_duelo(bigint) to authenticated;

create or replace function public.responder_reto(p_duelo bigint, p_acepta boolean) returns void
language plpgsql security definer set search_path to 'public' as $$
declare uid uuid := auth.uid(); d record; disp integer; quien text; u uuid;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  if p_acepta is null then raise exception 'Di si aceptas o no'; end if;
  select * into d from duelos where id = p_duelo and uid in (a, b);
  if d.id is null then raise exception 'Ese duelo no es tuyo'; end if;
  for u in select x from unnest(array[d.a, d.b]) x where x is not null order by hashtext(x::text) loop   -- primero los cerrojos del dinero, siempre en el mismo orden
    perform pg_advisory_xact_lock(hashtext(u::text));
  end loop;
  select * into d from duelos where id = p_duelo for update;
  if d.reto is distinct from 'pedido' then raise exception 'No hay ningún reto por contestar'; end if;
  if d.reto_por is null or d.reto_por = uid then raise exception 'Le toca contestar a tu rival'; end if;
  if d.estado <> 'pendiente' or not coalesce(public.jornada_editable(d.jornada), false) then raise exception 'La jornada ya está bloqueada: el reto ha caducado'; end if;
  if p_acepta then
    select saldo into disp from public.saldo_de(uid);
    if d.reto_importe > disp then raise exception 'No tienes dinero suficiente: el doble o nada cuesta % y tienes %', public.fmt_eur(d.reto_importe), public.fmt_eur(disp); end if;
    insert into ventas (user_id, jugador_id, perdida) values (d.a, 'reto-' || d.jornada, d.reto_importe), (d.b, 'reto-' || d.jornada, d.reto_importe);
  end if;
  update duelos set reto = case when p_acepta then 'aceptado' else 'rechazado' end where id = d.id;
  select nombre into quien from perfiles where id = uid;
  insert into avisos (user_id, clave, tipo, titulo, texto)
  values (d.reto_por, 'reto-res-' || d.id, 'traspaso', quien || case when p_acepta then ' acepta el doble o nada' else ' no acepta el doble o nada' end,
          case when p_acepta then 'Cada uno ha puesto ' || public.fmt_eur(d.reto_importe) || '. Quien gane el duelo se lo lleva todo.' else 'El duelo sigue como siempre y tus ' || public.fmt_eur(d.reto_importe) || ' vuelven a estar libres.' end)
  on conflict (user_id, clave) do nothing;
  insert into actividad (sala_id, user_id, tipo, jugador_id, importe, otro_id)
  values (d.sala_id, uid, case when p_acepta then 'reto_si' else 'reto_no' end, null, d.reto_importe, d.reto_por);
end $$;
revoke all on function public.responder_reto(bigint, boolean) from public, anon;
grant execute on function public.responder_reto(bigint, boolean) to authenticated;

-- Si uno de los dos borra su cuenta con el reto en marcha, el duelo desaparece y el otro recupera lo suyo.
create or replace function public.devolver_reto() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if old.reto = 'aceptado' and old.estado = 'pendiente' then
    delete from ventas where jugador_id = 'reto-' || old.jornada and user_id in (old.a, old.b);
  end if;
  return old;
end $$;
revoke all on function public.devolver_reto() from public, anon, authenticated;
drop trigger if exists t_devolver_reto on public.duelos;
create trigger t_devolver_reto after delete on public.duelos for each row execute function public.devolver_reto();
commit;
