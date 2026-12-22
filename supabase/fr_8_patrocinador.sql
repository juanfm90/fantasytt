-- Arreglo: el patrocinador pagaba de golpe TODAS las jornadas de la temporada, también las que aún no se han jugado
-- (la alineación y el patrocinador se heredan hacia delante, y el Banco Ibérico e Inmobiliaria Valdés no dependen de resultados).
-- Desde ahora una jornada solo da puntos y dinero cuando ya se ha bloqueado, igual que el coste de convocatoria.
-- Solo cambia la vista puntos_base; no toca datos. Se puede repetir. Conserva los permisos (create or replace).
begin;
create or replace view public.puntos_base AS
 WITH p AS (
         SELECT c.user_id,
            c.jornada,
            c.categoria,
            c.coach,
            c.rol,
            c.gan,
            c.jug,
            c.patro,
            c.precio,
            ((((c.gan)::numeric *
                CASE
                    WHEN c.capitan THEN
                    CASE
                        WHEN (c.coach = 'capitan'::text) THEN 2.5
                        ELSE (2)::numeric
                    END
                    WHEN ((c.rol = 'reserva'::text) AND (c.coach = 'estratega'::text)) THEN 1.5
                    ELSE (1)::numeric
                END) *
                CASE c.tactica
                    WHEN 'ofensiva'::text THEN ((( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_of_vic'::text)))::numeric / 10.0)
                    WHEN 'defensiva'::text THEN ((( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_de_vic'::text)))::numeric / 10.0)
                    ELSE (( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'puntos_victoria'::text)))::numeric
                END) + ((GREATEST((c.jug - c.gan), 0))::numeric *
                CASE c.tactica
                    WHEN 'ofensiva'::text THEN (((- ( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_of_der'::text))))::numeric / 10.0)
                    WHEN 'defensiva'::text THEN ((( SELECT ajustes.valor
                       FROM public.ajustes
                      WHERE (ajustes.clave = 'tactica_de_jug'::text)))::numeric / 10.0)
                    ELSE (0)::numeric
                END)) AS pts
           FROM public.cuentan_base c
          WHERE (NOT c.roja) AND (now() >= ( SELECT jo.cierre FROM public.jornadas jo WHERE (jo.n = c.jornada)))
        )
 SELECT user_id,
    jornada,
    (round(sum(pts)))::bigint AS puntos,
    ((round(((sum((pts * (
        CASE
            WHEN (categoria = 'H'::text) THEN
            CASE
                WHEN (coach = 'cantera'::text) THEN 75
                ELSE ( SELECT ajustes.valor
                   FROM public.ajustes
                  WHERE (ajustes.clave = 'honor_puntos_pct'::text))
            END
            ELSE 100
        END)::numeric)) * (COALESCE(( SELECT ajustes.valor
           FROM public.ajustes
          WHERE (ajustes.clave = 'euros_por_punto'::text)), 0))::numeric) / 100.0)))::integer + (COALESCE(
        CASE max(patro)
            WHEN 'banco'::text THEN (( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_banco'::text)))::numeric
            WHEN 'sportline'::text THEN ((sum(gan) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_sportline'::text))))::numeric
            WHEN 'aegis'::text THEN ((sum(GREATEST((jug - gan), 0)) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_aegis'::text))))::numeric
            WHEN 'alcor'::text THEN ((count(*) FILTER (WHERE ((categoria = 'H'::text) AND (jug > 0))) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_alcor'::text))))::numeric
            WHEN 'valdes'::text THEN round((((COALESCE(sum(precio) FILTER (WHERE (rol = 'titular'::text)), (0)::bigint) * ( SELECT ajustes.valor
               FROM public.ajustes
              WHERE (ajustes.clave = 'pat_valdes'::text))))::numeric / 1000.0))
            ELSE NULL::numeric
        END, (0)::numeric))::integer) AS euros
   FROM p
  GROUP BY user_id, jornada;
commit;
