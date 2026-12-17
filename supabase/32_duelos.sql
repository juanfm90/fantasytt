-- ============================================================
-- Duelo semanal de presidentes. Ejecuta DESPUÉS de 31_clausulas.sql. Es seguro ejecutarlo varias veces.
--
-- Cada lunes (cuando se abre la alineación) cada presidente de la sala tiene un rival. Se empareja evitando repetir
-- rival mientras sea posible. Si la sala es impar, uno descansa y compara sus puntos con la media de la sala.
-- Gana quien suma más puntos esa semana y cobra `duelo_premio`; en tablas cada uno cobra `duelo_empate`.
-- Se resuelve cuando ya hay resultados de la semana (a partir del martes). No hay clasificación: solo dinero y avisos.
-- El premio se apunta en `ventas` con pérdida negativa, como las demás ganancias, para no tocar la fórmula del saldo.
-- ============================================================

insert into public.ajustes (clave, valor) values ('duelo_premio', 5000), ('duelo_empate', 2500) on conflict (clave) do nothing;

create table if not exists public.duelos (
  id bigint generated always as identity primary key,
  sala_id uuid not null,
  jornada integer not null,
  a uuid not null references public.perfiles(id) on delete cascade,
  b uuid references public.perfiles(id) on delete cascade,      -- null: descansa y se compara con la media de la sala
  estado text not null default 'pendiente' check (estado in ('pendiente', 'resuelto')),
  pts_a integer, pts_b integer,
  ganador uuid,                                                  -- null en tablas
  premio_a integer not null default 0, premio_b integer not null default 0,
  creado timestamptz not null default now(),
  unique (sala_id, jornada, a)
);
alter table public.duelos enable row level security;
revoke all on public.duelos from anon, authenticated;

-- Empareja la semana en curso (lunes 00:00 a viernes 00:00) si aún no está hecho. La web lo llama al cargar.
create or replace function public.asegurar_duelos() returns void
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.asegurar_duelos() from public, anon;
grant execute on function public.asegurar_duelos() to authenticated;

-- Resuelve los duelos de semanas ya jugadas con resultados cargados. Devuelve cuántos ha resuelto.
create or replace function public.resolver_duelos() returns integer
language plpgsql security definer set search_path = public as $$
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
revoke all on function public.resolver_duelos() from public, anon;
grant execute on function public.resolver_duelos() to authenticated;

-- Duelos de mi sala (para la tarjeta de Equipo y el resumen semanal).
create or replace function public.duelos_sala()
returns table (id bigint, jornada integer, a uuid, a_nombre text, b uuid, b_nombre text, estado text, pts_a integer, pts_b integer, ganador uuid, premio_a integer, premio_b integer)
language sql stable security definer set search_path = public as $$
  select d.id, d.jornada, d.a, pa.nombre, d.b, pb.nombre, d.estado, d.pts_a, d.pts_b, d.ganador, d.premio_a, d.premio_b
    from duelos d join perfiles pa on pa.id = d.a left join perfiles pb on pb.id = d.b
   where d.sala_id = (select sala_id from perfiles where id = auth.uid())
   order by d.jornada desc, d.id limit 400
$$;
revoke all on function public.duelos_sala() from public, anon;
grant execute on function public.duelos_sala() to authenticated;
