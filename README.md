# Table Tennis Fantasy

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

## Dos ligas y actualización de resultados

La web incluye la Superdivisión masculina y la femenina. Cada equipo lleva la etiqueta **Masc** o **Fem**
y la pestaña Liga muestra las dos clasificaciones. Las dos ligas comparten jornadas (J1 a J18).

1. Supabase > SQL Editor: ejecuta `supabase/7_liga_femenina.sql` (después del 6). Añade la columna `liga`
   a los equipos, los 10 equipos femeninos y los 90 partidos femeninos. Adelanta el cierre de las jornadas 8-9 y 18
   al primer partido de cualquiera de las dos ligas.
2. Para cargar resultados tras una jornada: pestaña **Actions > Actualizar resultados > Run workflow**
   (o en local `python3 scripts/actualizar_resultados.py --jornadas 9`).
   - Sin `aplicar` solo genera `salida/actualizar.sql` e `informe.txt` (descárgalos del artefacto) para revisarlos.
   - Con `aplicar` escribe en Supabase. Necesita los secretos de repositorio `SUPABASE_URL` y `SUPABASE_SERVICE_KEY`
     (clave `service_role`; nunca la pongas en el código ni en `config.js`).
3. Cada acta se valida (sets, totales, marcador acumulado, marcador final). Los que fallan se omiten y se listan en el informe.
4. Los puntos de un partido aplazado cuentan en la jornada a la que pertenece el partido.

Primera ejecución: el script se probó con actas simuladas, no con el HTML real de la RFETM. Si el informe dice que
no reconoce las actas, descarga el artefacto `html/` y envíamelo para ajustar el lector.

## Plantilla, titulares, reserva y banquillo

- Cada usuario tiene una **plantilla de hasta 10 jugadores** (máximo 2 del mismo equipo real).
- Cada jornada coloca **4 titulares (2 jugadores y 2 jugadoras) y 1 reserva**. Los demás jugadores son el **banquillo** y no puntúan nunca.
- El reserva puntúa solo si un titular de su mismo sexo no juega ningún individual en una jornada cuyo encuentro ya se ha disputado. Sustituye a uno solo.
- Para activarlo, ejecuta `supabase/9_plantilla.sql` (borra las alineaciones actuales) y publica la web.

## Capitán y racha

- Entre sus 4 titulares, cada usuario puede marcar un **capitán** con el botón C de la tarjeta: sus puntos de esa jornada valen el doble.
- Cada jugador muestra un icono de **racha** con sus últimos 4 partidos individuales: flecha verde si ganó los 4, roja si perdió los 4, gris en cualquier otro caso (también con menos de 4 partidos jugados).
- Para activarlo, ejecuta `supabase/10_capitan_racha.sql` (después del 9). Rellena la racha de las jornadas 1 a 8 de los jugadores que ya existen.
- Para que las jugadoras tengan su historial completo, lanza el workflow Actualizar resultados con las jornadas `1 2 3 4 5 6 7 8`, primero sin "aplicar" y revisando el informe.

## Dinero y mercado de fichajes

`supabase/12_dinero.sql` (ejecutar después de `11_valoracion.sql`; **borra plantillas y alineaciones**).

- Cada usuario empieza con 100.000 € (`ajustes.dinero_inicial`).
- Precio de un jugador = `precio_base × e^(precio_pendiente/1000 × valoración)`, redondeado a 100 € (8.000 € con valoración 0, 119.000 € con 100). La valoración es fija, así que el precio no cambia.
- Cada punto de un jugador de tu alineación da `euros_por_punto` (1.000 €) para fichar. El capitán cuenta doble.
- Vender devuelve la mitad de lo pagado. El saldo nunca puede ser negativo: lo comprueba un trigger en la base de datos.
- Saldo = dinero inicial + dinero por puntos − precio pagado de la plantilla actual − pérdidas por ventas. Se consulta con `mi_saldo()`.
- Si el SQL todavía no está aplicado, la web funciona como antes (sin dinero).


## División de Honor y jornadas por fin de semana

- Además de la Superdivisión, el juego incluye la División de Honor (3 grupos masculinos y 3 femeninos). Se pueden mezclar jugadores de ambas ligas.
- En Honor el precio de los jugadores y el dinero por punto son la mitad (ajustes `honor_precio_pct` y `honor_puntos_pct`). La valoración 0-100 tiene una escala propia por categoría.
- Una **jornada del juego es un fin de semana** con partidos de cualquier liga; cada partido cuenta en la jornada en que se juega. El calendario está en `supabase/14_division_honor.sql` y en `FIN` de `scripts/actualizar_resultados.py` (deben coincidir).
- Orden de SQL: 12, 13 y después `14_division_honor.sql` (borra las alineaciones de jornadas 10 o posteriores).
- Cargar datos: workflow *Actualizar resultados* con las jornadas del juego (p. ej. `1 2 3 4 5 6 7 8` para el histórico de Honor, `categoria` = `H`). Primero con `aplicar` desmarcado y revisa el informe.
- `python3 scripts/hacer_demo.py` regenera `demo.html` (los datos de Honor de la demo son inventados).

## Fichajes exclusivos por sala

Un jugador solo puede estar en la plantilla de un entrenador de cada sala (`supabase/15_exclusividad.sql`). Si lo vende, queda libre y recupera la mitad de lo pagado. Los fichajes del administrador no cuentan. Si dos entrenadores fichan a la vez, el segundo recibe el aviso de que ya está fichado y el mercado se refresca. El script de SQL borra las plantillas, alineaciones y ventas actuales.

## Mercado por tandas y subastas

(`supabase/16_liberacion_subastas.sql`, después del 15.) Al empezar, todos los jugadores están ocultos en el mercado (carta gris con candado). Se reparten al azar en 10 tandas del 10 %, igual para todas las salas. La tanda 1 se libera al ejecutar el SQL y cada una de las siguientes cuando termina la jornada de la anterior (la tanda *k* corresponde a la jornada `liberacion_inicio + k - 1`, con `liberacion_inicio` = 8 en la tabla `ajustes`).

- Un jugador liberado se compra directamente: se lo queda el primero.
- Los 3 mejores de cada tanda (más puntos; a igualdad, mejor % de victorias) van a subasta hasta que acaba su jornada. La puja debe superar el valor del jugador, solo la ve quien puja y su importe queda reservado. Gana la más alta de cada sala (a igualdad, la primera) y paga lo que pujó. Si el ganador ya no tiene hueco, pasa a la siguiente puja; si nadie puja, el jugador pasa a compra directa.
- Las subastas se cierran solas la primera vez que alguien abre el mercado después de la hora de cierre. El script de resultados también ejecuta `procesar_mercado()`.
- Los administradores se saltan el ocultamiento y las subastas, igual que la exclusividad.
- En la demo puedes viajar en el tiempo con `demo.html?ahora=2027-01-08T10:00#sala=demo12345678`.

## Clasificación, alineaciones ajenas, ficha y resumen
- **Clasificación**: muestra los 5 primeros, tu fila bajo "Tu posición" si estás más abajo y "Mostrar más" (de 10 en 10). Los botones Total / J8 / J9… cambian entre la general y los puntos de cada jornada. En la general, las flechas ▲▼ comparan con el puesto antes de la última jornada. Los empates comparten puesto.
- **Alineaciones de los demás**: al tocar un entrenador se ve su alineación en las jornadas ya cerradas, con los puntos de cada jugador. La restricción real está en la base de datos (política `leer alineaciones`, `supabase/4_salas.sql`): solo se leen las de tu sala y después del cierre.
- **Ficha de jugador**: al tocar el nombre de una carta se abre su ficha (valoración, precio, % de victorias, puntos, quién lo tiene en tu sala e historial por jornada).
- **Resumen de jornada**: la primera vez que entras tras tener resultados nuevos se abre una ventana con tus puntos, el dinero ganado, tu mejor jugador y tu puesto. La jornada ya vista se guarda en el navegador. El informe de "Mi equipo" también muestra tu puesto.

## Avisos (campana)
`supabase/17_avisos.sql` (después del 16) crea la tabla `avisos` y la función `sincronizar_avisos()`. La app la llama al entrar, al cambiar de pestaña y al volver a la página. Es idempotente (clave única por usuario y aviso) y genera: nueva tanda de liberación (durante una semana), puja ganada / perdida / sin plaza, cierre de jornada en menos de 24 h o 3 h con la alineación incompleta, y resultados de las últimas jornadas. Sin el SQL la campana simplemente no aparece con avisos y el resto de la web funciona.

## Traspasos entre entrenadores
`supabase/18_traspasos.sql` (después del 17). En **Mercado**, debajo de las subastas, el módulo "Mercado entre entrenadores" muestra los jugadores que otros de tu sala han puesto a la venta (con botón Comprar en dos pasos) y la lista de tus jugadores, cada uno con un precio y el botón "Poner en venta" (o "Retirar" si ya está ofrecido). Reglas:
- Precio fijo entre la mitad y el triple del valor del jugador (evita regalos y pasar dinero entre amigos). El primero que paga se lo queda.
- Compra: hay que tener dinero, hueco en la plantilla y no pasar el tope por equipo. Si algo falla, no pasa nada (todo ocurre en una transacción).
- El vendedor cobra el precio completo (se apunta en `ventas` como pérdida = lo que pagó − precio, que puede ser negativa) y recibe un aviso en la campana. El jugador sale de sus alineaciones abiertas; las jornadas cerradas conservan su historial.
- La exclusividad por sala se mantiene (el jugador pasa de un dueño a otro). Si el vendedor lo vende al banco, la oferta se retira sola.
- Las ofertas son visibles solo para la sala del vendedor (se leen con `ofertas_sala()`; la tabla no es accesible directamente).

## Jornadas semanales (supabase/19_semanas.sql)

- Desde la J8 cada jornada es una semana (lunes a domingo), igual para todas las ligas. La alineación se cierra el viernes a las 00:00 (Madrid) y queda bloqueada hasta el lunes.
- Solo puntúan los partidos de viernes a domingo. Los de lunes a jueves cuentan para las estadísticas del jugador (columnas `jug_ap` y `gan_ap` de `resultados`, usadas en PJ/PG y valoración) y para la clasificación de la liga, pero no dan puntos ni hacen entrar al reserva. En la Liga salen sombreados con «no puntúa: partido aplazado».
- Pestaña **Partidos**: lo que se juega cada fin de semana en todas las categorías, con tus jugadores marcados (titular, reserva o sin alinear).
- Las subastas de cada tanda cierran el martes a las 00:00, para dar tiempo a cargar los resultados del domingo. Las subastas ya abiertas conservan su fecha.
- **Al ejecutar el SQL 19** se borran las alineaciones de la J9 en adelante y los resultados de la J8 en adelante. Después, lanza el workflow de resultados con jornadas `7 8`.

## Semanas del año y alineación que se arrastra (supabase/20_alineacion_semanal.sql)

- La jornada del juego se muestra como semana ISO del año: W51, W52, W53, W01… (la Liga conserva sus propias jornadas J1…J18).
- No hay que programar cada semana: la alineación que pones vale hasta que la cambies. Una semana sin alineación propia repite la anterior (`alineacion_efectiva`).
- Se edita de lunes 00:00 a viernes 00:00 (Madrid). De viernes a lunes queda bloqueada. Mi equipo muestra la semana en curso y un historial de solo consulta de las anteriores; «Resultados de la última semana» recoge lo que sumó cada jugador.
- Al vender o traspasar a un jugador desaparece de la alineación vigente y de las futuras; las semanas cerradas conservan su historial.
- Partidos: los encuentros con jugadores tuyos salen destacados en naranja (titular, reserva o sin alinear) y se puede filtrar «Con mis jugadores».
- Jugadores: tus jugadores aparecen resaltados con la etiqueta «Tuyo», con filtro «Solo mis jugadores».
- Mercado: lo que otros entrenadores de tu sala han puesto en venta aparece arriba, con compra directa, y la pestaña muestra cuántas ofertas hay.
- Ejecuta el SQL 20 después del 19. Las alineaciones ya existentes se marcan como fijadas y siguen valiendo.
