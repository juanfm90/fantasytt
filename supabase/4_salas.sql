-- Salas privadas: cada usuario juega en una sola sala y solo ve la clasificación de esa sala.
-- Solo el administrador crea salas. Ejecuta DESPUÉS de 1_esquema.sql, 2_datos.sql y 3_borrar_pruebas.sql.

-- ============ TABLAS ============
create table if not exists public.salas (
  id uuid primary key default gen_random_uuid(),
  nombre text not null check (char_length(nombre) between 2 and 40),
  codigo text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 12),
  creado timestamptz not null default now()
);

alter table public.perfiles
  add column if not exists sala_id uuid references public.salas(id) on delete set null,
  add column if not exists es_admin boolean not null default false;

-- ============ FUNCIONES AUXILIARES (para las reglas de seguridad) ============
create or replace function public.mi_sala() returns uuid
language sql stable security definer set search_path = public as $$
  select sala_id from perfiles where id = auth.uid()
$$;

create or replace function public.es_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select es_admin from perfiles where id = auth.uid()), false)
$$;

create or replace function public.misma_sala(uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from perfiles p
    where p.id = uid and p.sala_id is not null
      and p.sala_id = (select sala_id from perfiles where id = auth.uid())
  )
$$;

-- ============ SEGURIDAD ============
alter table public.salas enable row level security;
revoke all on public.salas from anon, authenticated;

-- Perfiles: ves el tuyo, los de tu sala y (si eres admin) todos.
drop policy if exists "leer perfiles" on public.perfiles;
drop policy if exists "crear mi perfil" on public.perfiles;
drop policy if exists "editar mi perfil" on public.perfiles;
create policy "leer perfiles" on public.perfiles for select to authenticated
  using (id = auth.uid() or public.misma_sala(id) or public.es_admin());
create policy "crear mi perfil" on public.perfiles for insert to authenticated
  with check (id = auth.uid());
create policy "editar mi nombre" on public.perfiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
-- Nadie puede ponerse a sí mismo en una sala ni hacerse administrador desde la web.
revoke insert, update on public.perfiles from authenticated;
grant insert (id, nombre) on public.perfiles to authenticated;
grant update (nombre) on public.perfiles to authenticated;

-- Salas: solo ves tu sala (nombre). El código del enlace solo lo ve el administrador, por funciones.
drop policy if exists "leer mi sala" on public.salas;
create policy "leer mi sala" on public.salas for select to authenticated
  using (id = public.mi_sala() or public.es_admin());
grant select (id, nombre) on public.salas to authenticated;

-- Alineaciones de otros: solo de tu sala y cuando la jornada ya está cerrada.
drop policy if exists "leer alineaciones" on public.alineaciones;
create policy "leer alineaciones" on public.alineaciones for select to authenticated
  using (user_id = auth.uid()
         or (public.misma_sala(user_id)
             and now() >= (select j.cierre from public.jornadas j where j.n = jornada)));

-- Para poner alineación hay que estar en una sala.
create or replace function public.comprobar_alineacion() returns trigger
language plpgsql security definer set search_path = public as $$
declare maxj int; ini int; cierre_j timestamptz; cuantos int;
begin
  select valor into maxj from ajustes where clave = 'max_jugadores';
  select valor into ini  from ajustes where clave = 'jornada_inicio';
  select j.cierre into cierre_j from jornadas j where j.n = new.jornada;
  if (select sala_id from perfiles where id = new.user_id) is null then
    raise exception 'Únete a una sala con un enlace de invitación para jugar';
  end if;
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

-- Clasificación: solo los usuarios de TU sala.
create or replace view public.puntos_usuario as
select p.id as user_id, p.nombre, a.jornada,
       sum(r.ganados) * (select valor from ajustes where clave = 'puntos_victoria') as puntos
from alineaciones a
join perfiles p on p.id = a.user_id
join resultados r on r.jornada = a.jornada and r.jugador_id = a.jugador_id
where a.jornada >= (select valor from ajustes where clave = 'jornada_inicio')
  and p.sala_id is not null
  and p.sala_id = public.mi_sala()
group by p.id, p.nombre, a.jornada;

-- ============ FUNCIONES PARA USUARIOS ============
-- Nombre de una sala a partir del código del enlace (para enseñar "Te han invitado a ...").
create or replace function public.info_sala(p_codigo text) returns text
language sql stable security definer set search_path = public as $$
  select nombre from salas where codigo = lower(trim(p_codigo))
$$;

-- Unirse a una sala con el código del enlace. Solo se puede estar en una.
create or replace function public.unirse_sala(p_codigo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare s uuid; actual uuid;
begin
  if auth.uid() is null then raise exception 'Inicia sesión primero'; end if;
  select sala_id into actual from perfiles where id = auth.uid();
  if not found then raise exception 'Primero crea tu perfil'; end if;
  if actual is not null then raise exception 'Ya estás en una sala'; end if;
  select id into s from salas where codigo = lower(trim(p_codigo));
  if s is null then raise exception 'El enlace de la sala no es válido'; end if;
  update perfiles set sala_id = s where id = auth.uid();
  return s;
end $$;

-- ============ FUNCIONES DEL ADMINISTRADOR ============
create or replace function public.crear_sala(p_nombre text)
returns table (sala_id uuid, sala_nombre text, sala_codigo text)
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador puede crear salas'; end if;
  return query insert into salas (nombre) values (trim(p_nombre))
    returning salas.id, salas.nombre, salas.codigo;
end $$;

create or replace function public.admin_salas()
returns table (sala_id uuid, sala_nombre text, sala_codigo text, miembros bigint, creada timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  return query
    select s.id, s.nombre, s.codigo,
           (select count(*) from perfiles p where p.sala_id = s.id),
           s.creado
    from salas s order by s.creado;
end $$;

create or replace function public.admin_regenerar_codigo(p_sala uuid) returns text
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  c := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
  update salas set codigo = c where id = p_sala;
  if not found then raise exception 'Sala no encontrada'; end if;
  return c;
end $$;

create or replace function public.admin_renombrar_sala(p_sala uuid, p_nombre text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  update salas set nombre = trim(p_nombre) where id = p_sala;
end $$;

create or replace function public.admin_borrar_sala(p_sala uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  delete from salas where id = p_sala;   -- sus miembros quedan sin sala
end $$;

create or replace function public.admin_quitar_miembro(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  update perfiles set sala_id = null where id = p_user;
end $$;

-- ============ PERMISOS DE EJECUCIÓN ============
revoke execute on function
  public.mi_sala(), public.es_admin(), public.misma_sala(uuid), public.unirse_sala(text),
  public.crear_sala(text), public.admin_salas(), public.admin_regenerar_codigo(uuid),
  public.admin_renombrar_sala(uuid, text), public.admin_borrar_sala(uuid), public.admin_quitar_miembro(uuid)
  from public, anon;
grant execute on function
  public.mi_sala(), public.es_admin(), public.misma_sala(uuid), public.unirse_sala(text),
  public.crear_sala(text), public.admin_salas(), public.admin_regenerar_codigo(uuid),
  public.admin_renombrar_sala(uuid, text), public.admin_borrar_sala(uuid), public.admin_quitar_miembro(uuid)
  to authenticated;
revoke execute on function public.info_sala(text) from public;
grant execute on function public.info_sala(text) to anon, authenticated;
