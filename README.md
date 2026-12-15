# Fantasy Superdivisión

Juego tipo Comunio con los jugadores de la Superdivisión masculina de tenis de mesa 2026-27.

## Reglas
- Hasta 5 jugadores por usuario y jornada, con un máximo de 2 del mismo equipo. Se puede cambiar de una jornada a otra.
- Partido individual ganado = 3 puntos. Perdido o no jugado = 0.
- El juego arranca en la jornada 8: sus puntos son el punto de partida y se acumulan desde ahí.
- Varios usuarios pueden tener a los mismos jugadores. Sin presupuesto, mercado ni fichajes.
- Se juega en una sala privada: solo el administrador las crea y se entra con su enlace (`#sala=codigo`). Cada usuario está en una sola sala y solo ve su clasificación.
- Las alineaciones de otros usuarios de tu sala se ven cuando la jornada se cierra.

## Archivos
- `index.html`: la web conectada a Supabase (registro, alineaciones compartidas, clasificación).
- `config.js`: URL y clave pública (publishable) de Supabase. Es seguro publicarla; la protección la dan las reglas RLS.
- `supabase/`: scripts SQL que se ejecutan en orden en el SQL Editor: `1_esquema`, `2_datos`, `3_borrar_pruebas` (opcional), `4_salas`, `5_hacerme_admin` (poniendo tu correo) y `6_liga_y_limite`.
- `local.html` + `datos/`: prototipo sin servidor, guarda en el navegador. Solo para probar reglas.

## Modo demo (sin conexión)
Abre `demo.html`: usa una base de datos simulada que se guarda en tu navegador, sin Supabase ni internet. Cuenta admin: `admin@demo.es` / `admin123`. Sala de ejemplo: `demo.html#sala=demo12345678`. Solo sirve para probar el flujo; no comprueba el SQL ni la seguridad reales.

## Probarlo
Abre `index.html` en el navegador. En Supabase, Authentication > Sign In / Providers > Email,
desactiva "Confirm email" para que los registros no necesiten enviar correos.

## Salas
El administrador crea salas en la pestaña Admin, copia el enlace y se lo manda a sus amigos. Pueden regenerar el enlace, renombrar, quitar miembros o borrar la sala.

## Cargar una jornada nueva
1. Tabla `partidos`: rellena `goles_local` y `goles_visitante` de cada encuentro (alimenta la pestaña Liga).
2. Tabla `resultados`: una fila por jugador con `jornada`, `jugador_id`, `jugados`, `ganados` (alimenta los puntos del juego).
Los puntos de la clasificación se calculan solos.

## Publicar en GitHub Pages
Sube estos archivos a un repositorio y activa Pages (Settings > Pages > Deploy from a branch > main / root).

Fuente de los resultados: actas oficiales de la RFETM. Proyecto de aficionados, sin premios.
