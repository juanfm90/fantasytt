-- Borra TODOS los usuarios de prueba y, en cascada, sus perfiles y alineaciones.
-- No toca jugadores, jornadas ni resultados. No se puede deshacer.
-- Ejecútalo primero, una sola vez.
delete from auth.users;
