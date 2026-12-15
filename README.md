# Fantasy Superdivisión

Juego tipo Comunio con los jugadores de la Superdivisión masculina de tenis de mesa 2026-27.

## Reglas
- Hasta 5 jugadores por usuario y jornada. Se puede cambiar de una jornada a otra.
- Partido individual ganado = 3 puntos. Perdido o no jugado = 0.
- El juego arranca en la jornada 8: sus puntos son el punto de partida y se acumulan desde ahí.
- Varios usuarios pueden tener a los mismos jugadores. Sin presupuesto, mercado ni fichajes.
- Las alineaciones de otros usuarios se ven cuando la jornada se cierra.

## Archivos
- `index.html`: la web conectada a Supabase (registro, alineaciones compartidas, clasificación).
- `config.js`: URL y clave pública (publishable) de Supabase. Es seguro publicarla; la protección la dan las reglas RLS.
- `supabase/1_esquema.sql` y `supabase/2_datos.sql`: tablas, seguridad y datos iniciales (se ejecutan una vez en el SQL Editor).
- `local.html` + `datos/`: prototipo sin servidor, guarda en el navegador. Solo para probar reglas.

## Probarlo
Abre `index.html` en el navegador. En Supabase, Authentication > Sign In / Providers > Email,
desactiva "Confirm email" para que los registros no necesiten enviar correos.

## Cargar una jornada nueva
En Supabase > Table Editor > `resultados`: una fila por jugador con `jornada`, `jugador_id`, `jugados`, `ganados`.
Los puntos de la clasificación se calculan solos.

## Publicar en GitHub Pages
Sube estos archivos a un repositorio y activa Pages (Settings > Pages > Deploy from a branch > main / root).

Fuente de los resultados: actas oficiales de la RFETM. Proyecto de aficionados, sin premios.
