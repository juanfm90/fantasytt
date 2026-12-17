-- ============================================================
-- Sobres de liberación: mercado_estado() devuelve ademas la tanda actual y la tanda de cada jugador ya liberado,
-- y cada subasta indica su tanda. Asi la web puede mostrar "sobres" con los jugadores nuevos de cada liberacion.
-- Es seguro ejecutarlo varias veces. La web sigue funcionando igual si aun no lo has ejecutado (los sobres no aparecen).
-- Ejecutalo en el SQL Editor de Supabase, despues de 23_cierre_subastas_abiertas.sql.
-- ============================================================
create or replace function public.mercado_estado() returns json
language plpgsql security definer set search_path = public as $$
begin
  perform public.procesar_mercado();
  return json_build_object(
    'ahora', now(),
    'tanda', (select coalesce(max(k), 0) from generate_series(1, 10) k where public.tanda_abre(k) <= now()),
    'liberados', coalesce((select json_agg(json_build_object('j', l.jugador_id, 't', l.tanda)) from liberacion l where public.tanda_abre(l.tanda) <= now()), '[]'::json),
    'ocultos', coalesce((select json_agg(l.jugador_id) from liberacion l where public.tanda_abre(l.tanda) > now()), '[]'::json),
    'proxima', (select min(a) from (select public.tanda_abre(k) as a from generate_series(1, 10) k) x where a > now()),
    'subastas', coalesce((
      select json_agg(json_build_object('jugador_id', s.jugador_id, 'tanda', s.tanda, 'cierra', s.cierra, 'minimo', public.precio_jugador(s.jugador_id),
               'mi_puja', (select pu.importe from pujas pu where pu.user_id = auth.uid() and pu.jugador_id = s.jugador_id and pu.estado = 'activa'))
             order by s.cierra, s.jugador_id)
        from subastas s where s.abre <= now() and s.cierra > now()), '[]'::json),
    'mis_pujas', coalesce((
      select json_agg(json_build_object('jugador_id', q.jugador_id, 'importe', q.importe, 'estado', q.estado) order by q.actualizada desc)
        from (select * from pujas where user_id = auth.uid() and estado <> 'activa' order by actualizada desc limit 10) q), '[]'::json)
  );
end $$;
revoke all on function public.mercado_estado() from public, anon;
grant execute on function public.mercado_estado() to authenticated;
