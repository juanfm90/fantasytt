-- ============================================================
-- Reacciones con emoticonos en la actividad de la sala (el "muro"). Ejecuta DESPUÉS de 32_duelos.sql.
-- Es seguro ejecutarlo varias veces.
--
-- Cada presidente puede dejar UNA reacción por movimiento (👏 🔥 😂 😱 💸 😭). Tocar la misma la quita; tocar otra la cambia.
-- No se puede reaccionar a los propios movimientos. Solo emoticonos, sin texto. Se borran con el movimiento (60 días).
-- ============================================================

create table if not exists public.reacciones (
  actividad_id bigint not null references public.actividad(id) on delete cascade,
  user_id uuid not null references public.perfiles(id) on delete cascade,
  emoji text not null check (emoji in ('👏', '🔥', '😂', '😱', '💸', '😭')),
  creado timestamptz not null default now(),
  primary key (actividad_id, user_id)
);
alter table public.reacciones enable row level security;
revoke all on public.reacciones from anon, authenticated;   -- solo con las funciones de abajo

-- reaccionar(movimiento, emoji): pone, cambia o quita (si es la misma) tu reacción. Devuelve la que queda ('' si la quitas).
create or replace function public.reaccionar(p_actividad bigint, p_emoji text)
returns text language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); mi_sala uuid; a record; actual text;
begin
  if yo is null then raise exception 'Inicia sesión'; end if;
  select sala_id into mi_sala from perfiles where id = yo and not coalesce(es_admin, false);
  if mi_sala is null then raise exception 'No puedes reaccionar'; end if;
  select * into a from actividad where id = p_actividad and sala_id = mi_sala;
  if not found then raise exception 'Ese movimiento ya no está'; end if;
  if a.user_id = yo then raise exception 'No puedes reaccionar a tus propios movimientos'; end if;
  select emoji into actual from reacciones where actividad_id = p_actividad and user_id = yo;
  if p_emoji is null or p_emoji = '' or p_emoji = actual then
    delete from reacciones where actividad_id = p_actividad and user_id = yo;
    return '';
  end if;
  if p_emoji not in ('👏', '🔥', '😂', '😱', '💸', '😭') then raise exception 'Reacción no válida'; end if;
  insert into reacciones (actividad_id, user_id, emoji) values (p_actividad, yo, p_emoji)
    on conflict (actividad_id, user_id) do update set emoji = excluded.emoji, creado = now();
  return p_emoji;
end $$;
revoke all on function public.reaccionar(bigint, text) from public, anon;
grant execute on function public.reaccionar(bigint, text) to authenticated;

-- reacciones_sala(): las reacciones de los últimos movimientos de tu sala, con el nombre de quien reaccionó.
create or replace function public.reacciones_sala()
returns table (actividad_id bigint, emoji text, user_id uuid, nombre text)
language sql stable security definer set search_path = public as $$
  select r.actividad_id, r.emoji, r.user_id, p.nombre
    from reacciones r
    join actividad a on a.id = r.actividad_id
    join perfiles p on p.id = r.user_id
   where a.sala_id = (select sala_id from perfiles where id = auth.uid())
     and a.creado > now() - interval '30 days'
   order by r.creado
$$;
revoke all on function public.reacciones_sala() from public, anon;
grant execute on function public.reacciones_sala() to authenticated;
