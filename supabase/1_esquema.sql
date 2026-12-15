-- Fantasy Superdivisión: esquema, seguridad y reglas.
-- Pégalo entero en Supabase > SQL Editor > New query y pulsa Run.

-- ============ TABLAS ============
create table if not exists public.perfiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nombre text not null check (char_length(nombre) between 2 and 24),
  creado timestamptz not null default now()
);

create table if not exists public.equipos (
  id text primary key,
  corto text not null,
  nombre text not null
);

create table if not exists public.jugadores (
  id text primary key,
  nombre text not null,
  equipo_id text not null references public.equipos(id)
);

create table if not exists public.jornadas (
  n int primary key,
  fecha date not null,
  cierre timestamptz not null          -- a partir de este momento ya no se puede cambiar la alineación
);

create table if not exists public.resultados (
  jornada int not null references public.jornadas(n),
  jugador_id text not null references public.jugadores(id),
  jugados int not null check (jugados >= 0),
  ganados int not null check (ganados >= 0 and ganados <= jugados),
  primary key (jornada, jugador_id)
);

create table if not exists public.alineaciones (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jornada int not null references public.jornadas(n),
  jugador_id text not null references public.jugadores(id),
  creado timestamptz not null default now(),
  primary key (user_id, jornada, jugador_id)
);

create table if not exists public.ajustes (
  clave text primary key,
  valor int not null
);
insert into public.ajustes (clave, valor) values ('jornada_inicio', 8), ('puntos_victoria', 3), ('max_jugadores', 5)
on conflict (clave) do nothing;

-- ============ REGLAS DE LA ALINEACIÓN ============
-- Máximo de jugadores por usuario y jornada, y solo antes del cierre.
create or replace function public.comprobar_alineacion() returns trigger
language plpgsql security definer set search_path = public as $$
declare maxj int; ini int; cierre_j timestamptz; cuantos int;
begin
  select valor into maxj from ajustes where clave = 'max_jugadores';
  select valor into ini  from ajustes where clave = 'jornada_inicio';
  select j.cierre into cierre_j from jornadas j where j.n = new.jornada;
  if new.jornada < ini then
    raise exception 'El juego empieza en la jornada %', ini;
  end if;
  if cierre_j is null or now() >= cierre_j then
    raise exception 'La jornada % está cerrada', new.jornada;
  end if;
  select count(*) into cuantos from alineaciones
    where user_id = new.user_id and jornada = new.jornada;
  if cuantos >= maxj then
    raise exception 'Máximo % jugadores por jornada', maxj;
  end if;
  return new;
end $$;

drop trigger if exists t_comprobar_alineacion on public.alineaciones;
create trigger t_comprobar_alineacion before insert on public.alineaciones
  for each row execute function public.comprobar_alineacion();

-- ============ CLASIFICACIÓN (solo datos agregados) ============
-- Puntos por usuario y jornada. Solo existen filas de jornadas con resultados.
create or replace view public.puntos_usuario as
select p.id as user_id, p.nombre, a.jornada,
       sum(r.ganados) * (select valor from ajustes where clave = 'puntos_victoria') as puntos
from alineaciones a
join perfiles p on p.id = a.user_id
join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio')
group by p.id, p.nombre, a.jornada;

-- ============ SEGURIDAD (RLS) ============
alter table public.perfiles     enable row level security;
alter table public.equipos      enable row level security;
alter table public.jugadores    enable row level security;
alter table public.jornadas     enable row level security;
alter table public.resultados   enable row level security;
alter table public.alineaciones enable row level security;
alter table public.ajustes      enable row level security;

-- Datos públicos de la liga: lectura para cualquiera, escritura solo desde el panel de Supabase.
create policy "leer equipos"    on public.equipos    for select using (true);
create policy "leer jugadores"  on public.jugadores  for select using (true);
create policy "leer jornadas"   on public.jornadas   for select using (true);
create policy "leer resultados" on public.resultados for select using (true);
create policy "leer ajustes"    on public.ajustes    for select using (true);

-- Perfiles: los usuarios con sesión ven los nombres; cada uno crea y edita el suyo.
create policy "leer perfiles"   on public.perfiles for select to authenticated using (true);
create policy "crear mi perfil" on public.perfiles for insert to authenticated with check (id = auth.uid());
create policy "editar mi perfil" on public.perfiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- Alineaciones: la tuya siempre; las de los demás solo cuando la jornada ya está cerrada.
create policy "leer alineaciones" on public.alineaciones for select to authenticated
  using (user_id = auth.uid()
         or now() >= (select j.cierre from public.jornadas j where j.n = jornada));
create policy "poner jugador" on public.alineaciones for insert to authenticated
  with check (user_id = auth.uid());
create policy "quitar jugador" on public.alineaciones for delete to authenticated
  using (user_id = auth.uid() and now() < (select j.cierre from public.jornadas j where j.n = jornada));

-- ============ PERMISOS DE LA API ============
revoke all on all tables in schema public from anon, authenticated;
grant select on public.equipos, public.jugadores, public.jornadas, public.resultados, public.ajustes to anon, authenticated;
grant select, insert, update on public.perfiles to authenticated;
grant select, insert, delete on public.alineaciones to authenticated;
grant select on public.puntos_usuario to authenticated;
