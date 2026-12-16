-- Fichajes exclusivos por sala: un jugador solo puede estar en la plantilla de UN entrenador de cada sala.
-- Si lo vende, queda libre para los demás (y recupera la mitad de lo que pagó, como siempre).
-- Los fichajes del administrador no cuentan (es una cuenta de pruebas): no bloquean a nadie ni se bloquean.
-- Ejecuta DESPUÉS de 14_division_honor.sql. BORRA todas las plantillas, alineaciones y ventas actuales (eran de prueba).

-- ============ EMPEZAR DE CERO ============
drop trigger if exists t_cobrar_venta on public.plantilla;   -- para que borrar no apunte "ventas"
delete from public.alineaciones;
delete from public.plantilla;
delete from public.ventas;
create trigger t_cobrar_venta before delete on public.plantilla
  for each row execute function public.cobrar_venta();

-- ============ EXCLUSIVIDAD ============
alter table public.plantilla add column if not exists sala_id uuid;
alter table public.plantilla add column if not exists exclusivo boolean not null default false;   -- false = fichaje del administrador
drop index if exists public.un_dueno_por_sala;
create unique index un_dueno_por_sala on public.plantilla (sala_id, jugador_id) where exclusivo;

create or replace function public.exclusividad_fichaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare sala uuid; admin boolean; dueno text;
begin
  select sala_id, es_admin into sala, admin from perfiles where id = new.user_id;
  new.sala_id := sala;
  new.exclusivo := sala is not null and not coalesce(admin, false);
  if new.exclusivo then
    perform pg_advisory_xact_lock(hashtext(sala::text || new.jugador_id));   -- dos fichajes a la vez: solo gana uno
    select pf.nombre into dueno from plantilla p join perfiles pf on pf.id = p.user_id
     where p.sala_id = sala and p.jugador_id = new.jugador_id and p.exclusivo limit 1;
    if dueno is not null then
      raise exception 'Ese jugador ya ha sido fichado por % en tu sala', dueno;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists t_exclusividad on public.plantilla;
create trigger t_exclusividad before insert on public.plantilla
  for each row execute function public.exclusividad_fichaje();   -- se ejecuta antes que el cobro (t_pagar_fichaje) por orden alfabético

-- ============ QUIÉN TIENE A QUIÉN (para marcar el mercado) ============
create or replace function public.fichados_sala()
returns table (jugador_id text, entrenador text)
language sql stable security definer set search_path = public as $$
  select p.jugador_id, pf.nombre
    from plantilla p join perfiles pf on pf.id = p.user_id
   where p.exclusivo and p.sala_id = public.mi_sala() and public.mi_sala() is not null
$$;
revoke all on function public.fichados_sala() from public, anon;
grant execute on function public.fichados_sala() to authenticated;
