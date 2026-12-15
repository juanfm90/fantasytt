-- Ejecútalo DESPUÉS de registrarte en la web con tu cuenta.
-- Cambia el correo por el tuyo (el mismo con el que te registraste).
update public.perfiles
set es_admin = true
where id = (select id from auth.users where email = 'TU_CORREO@ejemplo.com');
-- Debe decir "UPDATE 1". Si dice "UPDATE 0", el correo no coincide o aún no has creado tu perfil en la web.
