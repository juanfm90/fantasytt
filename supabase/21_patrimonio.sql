-- 21_patrimonio.sql — Desempate del ranking: gana quien más dinero tenga entre efectivo y valor de sus jugadores.
-- Devuelve el patrimonio de cada entrenador de MI sala (efectivo + precio de mercado de su plantilla actual).
-- Ejecuta DESPUÉS de 20_alineacion_semanal.sql. Se puede ejecutar más de una vez.
create or replace function public.patrimonios_sala()
returns table (user_id uuid, patrimonio integer)
language sql stable security definer set search_path = public as $$
  select p.id,
         ( (select saldo from public.saldo_de(p.id))
           + coalesce((select sum(public.precio_jugador(pl.jugador_id)) from plantilla pl where pl.user_id = p.id), 0)
         )::integer
  from perfiles p
  where p.sala_id is not null
    and p.sala_id = (select sala_id from perfiles where id = auth.uid())
$$;
revoke all on function public.patrimonios_sala() from public, anon;
grant execute on function public.patrimonios_sala() to authenticated;
