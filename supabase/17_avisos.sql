-- ============================================================
--  17. Avisos (la campana de la cabecera)
--  Cada usuario tiene su bandeja. Los avisos se generan al entrar (y al cambiar de pestaña)
--  llamando a sincronizar_avisos(): es idempotente, la clave (user_id, clave) evita duplicados.
--  Tipos: tanda (nueva liberación), puja (ganada / perdida / sin plaza), cierre (la jornada cierra pronto
--  y tu alineación no está completa) y resultados (puntos y dinero de una jornada).
--  Ejecútalo entero en el SQL Editor de Supabase (se puede repetir sin problema).
-- ============================================================
create table if not exists public.avisos (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.perfiles(id) on delete cascade,
  clave text not null,
  tipo text not null check (tipo in ('tanda', 'puja', 'cierre', 'resultados')),
  titulo text not null,
  texto text not null default '',
  creado timestamptz not null default now(),
  leido boolean not null default false,
  unique (user_id, clave)
);
create index if not exists avisos_user_idx on public.avisos (user_id, creado desc);
alter table public.avisos enable row level security;

drop policy if exists "leer mis avisos" on public.avisos;
create policy "leer mis avisos" on public.avisos for select to authenticated using (user_id = auth.uid());
drop policy if exists "marcar mis avisos" on public.avisos;
create policy "marcar mis avisos" on public.avisos for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
revoke all on public.avisos from anon, authenticated;
grant select on public.avisos to authenticated;
grant update (leido) on public.avisos to authenticated;

create or replace function public.fmt_eur(n integer) returns text
language sql immutable as $$ select replace(to_char(n, 'FM999,999,999'), ',', '.') || ' €' $$;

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
  for r in select j.n, j.cierre, (select count(*) from alineaciones a where a.user_id = uid and a.jornada = j.n and a.rol = 'titular') as tit
             from jornadas j where j.n >= ini and j.cierre > now() and j.cierre <= now() + interval '24 hours' loop
    if r.tit < 4 then
      insert into avisos (user_id, clave, tipo, titulo, texto)
      values (uid, case when r.cierre <= now() + interval '3 hours' then 'cierre3-' else 'cierre24-' end || r.n, 'cierre',
              'Cierra la jornada ' || r.n || case when r.cierre <= now() + interval '3 hours' then ' en menos de 3 horas' else ' en menos de 24 horas' end,
              'Tu alineación tiene ' || r.tit || ' de 4 titulares. Complétala antes del cierre.')
      on conflict (user_id, clave) do nothing;
    end if;
  end loop;

  -- Resultados de las últimas jornadas.
  for r in select pu.jornada, pu.puntos, pu.euros from puntos_usuario pu
            join jornadas j on j.n = pu.jornada
            where pu.user_id = uid and j.cierre > now() - interval '14 days' loop
    insert into avisos (user_id, clave, tipo, titulo, texto)
    values (uid, 'res-' || r.jornada, 'resultados', 'Resultados de la jornada ' || r.jornada,
            'Sumaste ' || r.puntos || ' puntos' || case when r.euros > 0 then ' y ganaste ' || public.fmt_eur(r.euros) || ' para fichar' else '' end || '.')
    on conflict (user_id, clave) do nothing;
  end loop;
end $$;
revoke all on function public.sincronizar_avisos() from public, anon;
grant execute on function public.sincronizar_avisos() to authenticated;
