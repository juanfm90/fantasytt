-- Informe del analista: un extra de pago por jornada (chollos del mercado y consejos para tu alineación). Ejecuta DESPUÉS de fr_9_precios.sql. Se puede repetir.
-- El contenido lo calcula la web con datos que ya son públicos. Aquí solo se cobra y se apunta quién lo tiene. Precio: ajustes.informe_precio.
begin;
insert into public.ajustes (clave, valor) values ('informe_precio', 2000) on conflict (clave) do nothing;
create table if not exists public.informes (
  user_id uuid not null references public.perfiles(id) on delete cascade,
  jornada integer not null references public.jornadas(n) on delete cascade,
  precio  integer not null check (precio >= 0),
  creado  timestamptz not null default now(),
  primary key (user_id, jornada)
);
comment on table public.informes is 'Informes del analista comprados: uno por presidente y jornada.';
alter table public.informes enable row level security;
drop policy if exists "leer mis informes" on public.informes;
create policy "leer mis informes" on public.informes for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.informes from public, anon, authenticated;
grant select on public.informes to authenticated;
grant all on public.informes to service_role;

create or replace function public.comprar_informe(p_jornada integer) returns void
language plpgsql security definer set search_path to 'public' as $$
declare uid uuid := auth.uid(); pr integer; disp integer; p record;
begin
  if uid is null then raise exception 'Inicia sesión'; end if;
  select es_admin, sala_id into p from perfiles where id = uid;
  if coalesce(p.es_admin, false) then raise exception 'La cuenta de administrador no compra informes'; end if;
  if p.sala_id is null then raise exception 'Primero entra en una sala'; end if;
  if not coalesce(public.jornada_editable(p_jornada), false) then raise exception 'El informe solo se puede comprar con la jornada abierta'; end if;
  perform pg_advisory_xact_lock(hashtext(uid::text));
  if exists (select 1 from informes where user_id = uid and jornada = p_jornada) then return; end if;   -- ya lo tiene: no se cobra dos veces
  select valor into pr from ajustes where clave = 'informe_precio';
  select saldo into disp from public.saldo_de(uid);
  if pr > disp then raise exception 'No tienes dinero suficiente: el informe cuesta % € y tienes % €', pr, disp; end if;
  insert into informes (user_id, jornada, precio) values (uid, p_jornada, pr);
  insert into ventas (user_id, jugador_id, perdida) values (uid, 'informe-' || p_jornada, pr);   -- como el blindaje: dinero gastado que no vuelve
end $$;
revoke all on function public.comprar_informe(integer) from public, anon;
grant execute on function public.comprar_informe(integer) to authenticated;
commit;
