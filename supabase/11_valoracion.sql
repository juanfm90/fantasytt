-- Valoración fija de cada jugador (0-100). Se calcula UNA vez y no cambia con los resultados nuevos.
-- Fórmula: % de victorias de toda la liga, suavizado con 8 partidos "medios" y escalado entre el peor (0) y el mejor (100).
-- Si algún día quieres recalcularlas todas: update public.jugadores set valoracion = null; select public.fijar_valoraciones();

alter table public.jugadores add column if not exists valoracion smallint check (valoracion between 0 and 100);

create or replace function public.fijar_valoraciones() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  with st as (
    select j.id, coalesce(sum(r.jugados), 0) as jug, coalesce(sum(r.ganados), 0) as gan
    from jugadores j left join resultados r on r.jugador_id = j.id group by j.id),
  g as (select case when sum(jug) > 0 then sum(gan)::numeric / sum(jug) else 0.5 end as mu from st),
  raw as (select st.id, (st.gan + 8 * g.mu) / (st.jug + 8) as r from st, g),
  mm as (select min(r) as lo, max(r) as hi from raw)
  update jugadores j
     set valoracion = case when mm.hi > mm.lo then round(100 * (raw.r - mm.lo) / (mm.hi - mm.lo)) else 50 end
    from raw, mm
   where raw.id = j.id and j.valoracion is null;   -- solo rellena los que no tienen valoración
  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.fijar_valoraciones() from public, anon, authenticated;

select public.fijar_valoraciones() as jugadores_valorados;
