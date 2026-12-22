-- Escudo de presidente: texto "forma.dibujo.color1.color2.simbolo" (p. ej. clasico.banda.5.2.rayo). Se puede repetir.
-- Cada uno cambia solo el suyo (política "editar mi nombre": id = auth.uid()) y lo ve su sala (política "leer perfiles").
begin;
alter table public.perfiles add column if not exists escudo text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'perfiles_escudo_check') then
    alter table public.perfiles add constraint perfiles_escudo_check check (escudo ~ '^[a-z]{3,12}\.[a-z]{3,12}\.[0-9]{1,2}\.[0-9]{1,2}\.[a-z]{3,12}$');
  end if;
end $$;
grant update (escudo) on public.perfiles to authenticated;
commit;
