-- Edad y mano de cada jugador, para su ficha. Ejecuta DESPUÉS de fr_4_jugadores.sql y ANTES de publicar la web que las usa. Se puede repetir.
-- Los datos los rellena el workflow «Actualizar resultados» con la opción plantillas.
begin;
alter table public.jugadores add column if not exists edad smallint;
alter table public.jugadores add column if not exists mano text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'jugadores_edad_check') then
    alter table public.jugadores add constraint jugadores_edad_check check (edad between 5 and 99);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'jugadores_mano_check') then
    alter table public.jugadores add constraint jugadores_mano_check check (mano in ('diestro', 'zurdo'));
  end if;
end $$;
commit;
