-- ============================================================
--  23. Ajustar el cierre de las subastas ya abiertas
--  Las subastas de la tanda 1 se crearon antes de pasar a jornadas semanales (19_semanas.sql) y guardaron
--  su fecha de cierre de entonces (unos 20 días). Esto las alinea con la regla actual: cierran el martes a las
--  00:00 tras el fin de la jornada de su tanda (la tanda 1, el martes 22 de diciembre a las 00:00).
--  Las pujas ya hechas se mantienen. Se puede repetir sin problema.
-- ============================================================
update public.subastas
   set cierra = public.tanda_cierra(tanda)
 where cierra > now() and abre <= now()
   and cierra is distinct from public.tanda_cierra(tanda);

-- Comprobación: debe salir la misma fecha de cierre (martes 22 dic 00:00, hora de Madrid) en todas las abiertas.
select tanda, jugador_id, cierra at time zone 'Europe/Madrid' as cierra_madrid
  from public.subastas where cierra > now() order by cierra, jugador_id;
