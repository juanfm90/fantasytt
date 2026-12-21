-- Valoración y precio SIEMPRE según los puntos FFTT. Ejecuta DESPUÉS de fr_2_calendario.sql y ANTES de fr_4_jugadores.sql. Se puede repetir.
--   · Valoración 0-100 = posición de los puntos FFTT en una escala fija por sexo (la misma en Pro A y Pro B).
--   · El precio sale de la valoración, como hasta ahora; en Pro B se paga la mitad porque también se puntúa la mitad.
--   · Al cambiar los puntos de un jugador (o su equipo), su valoración y su precio cambian solos. El % de victorias ya no interviene.
begin;
insert into public.ajustes (clave, valor) values
  ('fftt_min_m', 2400), ('fftt_max_m', 4500),   -- masculino: 2400 puntos o menos = 0; 4500 o más = 100
  ('fftt_min_f', 1900), ('fftt_max_f', 2950)    -- femenino
on conflict (clave) do nothing;

alter table public.jugadores add column if not exists puntos_fftt integer;
alter table public.jugadores add column if not exists fftt_provisional boolean not null default false;
comment on column public.jugadores.puntos_fftt is 'Puntos FFTT. De ellos salen la valoración y el precio.';
comment on column public.jugadores.fftt_provisional is 'true = puntos estimados por el puesto francés, a la espera del dato oficial.';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'jugadores_puntos_fftt_check') then
    alter table public.jugadores add constraint jugadores_puntos_fftt_check check (puntos_fftt between 0 and 10000);
  end if;
end $$;

create or replace function public.valor_fftt(puntos integer, sexo text) returns integer
language sql stable set search_path to 'public' as $$
  select greatest(0, least(100, round(100.0 * (coalesce(puntos, 0) - a.valor) / (b.valor - a.valor))))::integer
    from ajustes a, ajustes b
   where a.clave = 'fftt_min_' || lower(sexo) and b.clave = 'fftt_max_' || lower(sexo)
$$;

create or replace function public.jugador_valor_fftt() returns trigger
language plpgsql set search_path to 'public' as $$
begin
  new.valoracion := public.valor_fftt(new.puntos_fftt, (select e.liga from equipos e where e.id = new.equipo_id));
  return new;
end $$;

drop trigger if exists jugador_valor_fftt on public.jugadores;
create trigger jugador_valor_fftt before insert or update on public.jugadores
  for each row execute function public.jugador_valor_fftt();

-- Antes la calculaba con el % de victorias. Ahora solo vuelve a aplicar la escala (útil si cambias los ajustes fftt_*).
create or replace function public.fijar_valoraciones() returns integer
language plpgsql security definer set search_path to 'public' as $$
declare n integer;
begin
  update jugadores j set puntos_fftt = j.puntos_fftt
    from equipos e
   where e.id = j.equipo_id and j.valoracion is distinct from public.valor_fftt(j.puntos_fftt, e.liga);
  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.valor_fftt(integer, text), public.jugador_valor_fftt() from public, anon, authenticated;
grant execute on function public.valor_fftt(integer, text) to authenticated, service_role;
grant execute on function public.jugador_valor_fftt() to service_role;
select public.fijar_valoraciones();
commit;
