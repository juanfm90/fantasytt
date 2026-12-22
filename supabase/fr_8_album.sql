-- Álbum de cromos: cada presidente guarda para siempre qué jugadores ha tenido alguna vez en su plantilla.
-- Se rellena solo (disparador al entrar un jugador en una plantilla: compra, subasta, oferta o cláusula). Nadie puede escribir a mano.
begin;
create table if not exists public.album (
  user_id    uuid not null references public.perfiles(id) on delete cascade,
  jugador_id text not null references public.jugadores(id) on delete cascade,
  creado     timestamptz not null default now(),
  primary key (user_id, jugador_id)
);
alter table public.album enable row level security;
revoke all on public.album from anon, authenticated;
grant select on public.album to authenticated;
drop policy if exists "leer mi album" on public.album;
create policy "leer mi album" on public.album for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.pegar_cromo() returns trigger
  language plpgsql security definer set search_path to 'public' as $$
begin
  insert into album (user_id, jugador_id) values (new.user_id, new.jugador_id) on conflict do nothing;
  return new;
end $$;
revoke all on function public.pegar_cromo() from public, anon, authenticated;
drop trigger if exists t_pegar_cromo on public.plantilla;
create trigger t_pegar_cromo after insert on public.plantilla for each row execute function public.pegar_cromo();

-- Lo que ya se ha tenido hasta hoy: plantillas actuales, fichajes de la actividad y jugadores vendidos.
insert into public.album (user_id, jugador_id, creado)
select user_id, jugador_id, min(creado) from (
  select user_id, jugador_id, creado from public.plantilla
  union all select user_id, jugador_id, creado from public.actividad
  union all select user_id, jugador_id, creado from public.ventas) x
 where exists (select 1 from public.perfiles p where p.id = x.user_id) and exists (select 1 from public.jugadores j where j.id = x.jugador_id)
 group by 1, 2
on conflict do nothing;
commit;
