-- ============================================================
--  20. Alineación que se arrastra de una semana a la siguiente
--
--  · Ya no hay que programar una alineación para cada semana: la que pongas vale hasta que la cambies.
--    Una semana sin alineación propia hereda la de la anterior (vista alineacion_efectiva).
--  · Solo se puede editar entre el lunes a las 00:00 y el viernes a las 00:00 (hora de Madrid) de la semana en curso.
--    De viernes a lunes queda bloqueada. Las semanas pasadas son de consulta.
--  · fijar_alineacion(n): la primera vez que editas una semana, copia la heredada para poder modificarla.
--  · Al vender un jugador desaparece de la alineación vigente y de las futuras (las semanas cerradas conservan su historial).
--  · Los avisos y los puntos usan la alineación efectiva.
--  Ejecútalo entero en el SQL Editor, después de 19_semanas.sql. Se puede repetir sin problema.
-- ============================================================

-- Semanas que tienen alineación propia (aunque esté vacía).
create table if not exists public.alineaciones_fijadas (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jornada int not null references public.jornadas(n),
  primary key (user_id, jornada)
);
insert into public.alineaciones_fijadas (user_id, jornada)
  select distinct user_id, jornada from public.alineaciones on conflict do nothing;
alter table public.alineaciones_fijadas enable row level security;
drop policy if exists "leer alineaciones fijadas" on public.alineaciones_fijadas;
create policy "leer alineaciones fijadas" on public.alineaciones_fijadas for select to authenticated
  using (user_id = auth.uid() or now() >= (select j.cierre from public.jornadas j where j.n = jornada));
revoke all on public.alineaciones_fijadas from anon, authenticated;
grant select on public.alineaciones_fijadas to authenticated;

-- Quien inserta filas a mano (sin pasar por fijar_alineacion) también deja su semana marcada.
create or replace function public.marcar_fijada() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into alineaciones_fijadas (user_id, jornada) values (new.user_id, new.jornada) on conflict do nothing;
  return new;
end $$;
drop trigger if exists t_marcar_fijada on public.alineaciones;
create trigger t_marcar_fijada after insert on public.alineaciones for each row execute function public.marcar_fijada();

-- ============ VENTANA DE EDICIÓN: lunes 00:00 a viernes 00:00 ============
create or replace function public.jornada_editable(p_jornada int) returns boolean
language sql stable set search_path = public as $$
  select now() >= ((j.fin - 6)::timestamp at time zone 'Europe/Madrid') and now() < j.cierre
         and j.n >= (select valor from ajustes where clave = 'jornada_inicio')
    from jornadas j where j.n = p_jornada
$$;

-- Solo se aplica a quien llama desde la API (rol authenticated). Las funciones internas, que corren como propietario, quedan fuera.
create or replace function public.comprobar_ventana() returns trigger
language plpgsql set search_path = public as $$
declare n int := case when tg_op = 'DELETE' then old.jornada else new.jornada end;
begin
  if current_user in ('authenticated', 'anon') and not coalesce(public.jornada_editable(n), false) then
    raise exception 'La alineación solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
drop trigger if exists t_ventana_alineacion on public.alineaciones;
create trigger t_ventana_alineacion before insert or delete on public.alineaciones for each row execute function public.comprobar_ventana();

-- ============ COPIAR LA ALINEACIÓN HEREDADA ============
create or replace function public.materializar_alineacion(p_user uuid, p_jornada int, p_excluir text default null) returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.materializar_alineacion(uuid, int, text) from public, anon, authenticated;

create or replace function public.fijar_alineacion(p_jornada int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then
    raise exception 'La alineación solo se puede cambiar de lunes a viernes (00:00) de la semana en curso';
  end if;
  perform public.materializar_alineacion(auth.uid(), p_jornada);
end $$;
revoke all on function public.fijar_alineacion(int) from public, anon;
grant execute on function public.fijar_alineacion(int) to authenticated;

-- ============ ALINEACIÓN EFECTIVA (con herencia) ============
create or replace view public.alineacion_efectiva with (security_invoker = true) as
select u.user_id, j.n as jornada, a.jugador_id, a.rol, a.capitan
  from (select distinct user_id from public.alineaciones_fijadas) u
  cross join public.jornadas j
  join lateral (select max(f.jornada) as src from public.alineaciones_fijadas f where f.user_id = u.user_id and f.jornada <= j.n) s on true
  join public.alineaciones a on a.user_id = u.user_id and a.jornada = s.src;
grant select on public.alineacion_efectiva to authenticated;

-- ============ VENDER UN JUGADOR ============
create or replace function public.limpiar_plantilla() returns trigger
language plpgsql security definer set search_path = public as $$
declare t int;
begin
  select min(n) into t from jornadas where n >= (select valor from ajustes where clave = 'jornada_inicio') and now() < cierre;
  if t is not null then perform public.materializar_alineacion(old.user_id, t, old.jugador_id); end if;
  delete from alineaciones a using jornadas j
   where a.user_id = old.user_id and a.jugador_id = old.jugador_id and j.n = a.jornada and now() < j.cierre;
  return old;
end $$;

-- ============ CAPITÁN ============
create or replace function public.poner_capitan(p_jornada int, p_jugador text) returns void
language plpgsql security definer set search_path = public as $$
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
revoke execute on function public.poner_capitan(int, text) from public, anon;
grant execute on function public.poner_capitan(int, text) to authenticated;

-- ============ PUNTOS: con la alineación efectiva ============
create or replace view public.puntos_usuario as
with l as (
  select a.user_id, a.jornada, a.jugador_id, a.rol, a.capitan, e.liga, e.categoria,
         coalesce(r.jugados, 0) as jug, coalesce(r.ganados, 0) as gan,
         exists (select 1 from partidos m
                  where m.semana = a.jornada and j.equipo_id in (m.local, m.visitante)
                    and m.goles_local is not null and extract(isodow from m.fecha) >= 5) as equipo_jugo
    from alineacion_efectiva a
    join jugadores j on j.id = a.jugador_id
    join equipos e on e.id = j.equipo_id
    left join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
   where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio')
),
ausencias as (
  select distinct user_id, jornada, liga from l where rol = 'titular' and equipo_jugo and jug = 0
),
c as (
  select l.user_id, l.jornada, l.categoria, l.gan * case when l.capitan then 2 else 1 end as g
    from l
   where l.rol = 'titular'
      or exists (select 1 from ausencias x where x.user_id = l.user_id and x.jornada = l.jornada and x.liga = l.liga)
)
select p.id as user_id, p.nombre, c.jornada,
       sum(c.g) * (select valor from ajustes where clave = 'puntos_victoria') as puntos,
       round(sum(c.g * case when c.categoria = 'H' then (select valor from ajustes where clave = 'honor_puntos_pct') else 100 end)
             * (select valor from ajustes where clave = 'puntos_victoria')
             * coalesce((select valor from ajustes where clave = 'euros_por_punto'), 0) / 100.0)::integer as euros
  from c
  join perfiles p on p.id = c.user_id
 where p.sala_id is not null and p.sala_id = public.mi_sala()
 group by p.id, p.nombre, c.jornada;
grant select on public.puntos_usuario to authenticated;

-- ============ AVISOS con semanas W y alineación efectiva ============
create or replace function public.sincronizar_avisos() returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.sincronizar_avisos() from public, anon;
grant execute on function public.sincronizar_avisos() to authenticated;
