-- Evolución del precio: guarda un apunte cada vez que cambia el precio de un jugador. Ejecuta DESPUÉS de fr_8_patrocinador.sql. Se puede repetir.
-- Empieza a contar desde el día en que se ejecuta: no hay datos anteriores. Como mucho, un apunte por jugador y día (el último).
begin;
create table if not exists public.precios (
  jugador_id text not null references public.jugadores(id) on delete cascade on update cascade,
  desde      date not null default (now() at time zone 'Europe/Madrid')::date,
  precio     integer not null check (precio >= 0),
  puntos     integer,
  primary key (jugador_id, desde)
);
comment on table public.precios is 'Historial de precios: el precio que tiene cada jugador a partir de cada fecha.';
alter table public.precios enable row level security;
drop policy if exists "leer precios" on public.precios;
create policy "leer precios" on public.precios for select using (true);
revoke all on public.precios from public, anon, authenticated;
grant select on public.precios to anon, authenticated;
grant all on public.precios to service_role;

create or replace function public.apunta_precio() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare nuevo integer := public.precio_jugador(new.id); ultimo integer;
begin
  select precio into ultimo from precios where jugador_id = new.id order by desde desc limit 1;
  if ultimo is distinct from nuevo then
    insert into precios (jugador_id, precio, puntos) values (new.id, nuevo, new.puntos_fftt)
    on conflict (jugador_id, desde) do update set precio = excluded.precio, puntos = excluded.puntos;
  end if;
  return null;
end $$;
revoke all on function public.apunta_precio() from public, anon, authenticated;
drop trigger if exists apunta_precio on public.jugadores;
create trigger apunta_precio after insert or update on public.jugadores
  for each row execute function public.apunta_precio();

insert into public.precios (jugador_id, precio, puntos)
  select j.id, public.precio_jugador(j.id), j.puntos_fftt from public.jugadores j
   where not exists (select 1 from public.precios p where p.jugador_id = j.id);
commit;
