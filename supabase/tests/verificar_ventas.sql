-- ════════════════════════════════════════════════════════════════════════════
-- Ventas: buscar clientes (0007). Los conduces y facturas se prueban en verificar_fase1.sql.
-- ════════════════════════════════════════════════════════════════════════════
create schema prueba;
create table prueba.r (n int, ok boolean, prueba text, detalle text);
grant usage on schema prueba to authenticated;
grant all on all tables in schema prueba to authenticated;
create function prueba.ok(c boolean, m text, d text default null) returns void language sql as $$
  insert into prueba.r select coalesce(max(n), 0) + 1, coalesce(c, false), m, d from prueba.r
$$;
create function prueba.como(p_user uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  if p_user is not null then execute 'set local role authenticated'; end if;
end $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'b@b');
insert into empresas (slug, nombre) values ('emp-a', 'A'), ('emp-b', 'B');
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin) values
  ('aaaaaaaa-0000-0000-0000-000000000001', (select id from empresas where slug = 'emp-a'), 'Admin A', 'a', true),
  ('bbbbbbbb-0000-0000-0000-000000000001', (select id from empresas where slug = 'emp-b'), 'Admin B', 'b', true);

select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into clientes (nombre, telefono, rnc_cedula) values
  ('Taller El Primo', '809-555-0101', '001-1234567-8'), ('Auto Servicio Méndez', '(829) 555-0202', '131-00000-1'), ('Juan Pérez', null, null);
update clientes set activo = false where clave = 'JUAN PEREZ';
select prueba.ok((select count(*) from clientes_buscar('taller primo')) = 1, 'Por nombre: todas las palabras, en cualquier orden');
select prueba.ok((select count(*) from clientes_buscar('mendez')) = 1, 'Sin acentos ni mayúsculas');
select prueba.ok((select clave from clientes_buscar('2') limit 1) = 'AUTO SERVICIO MENDEZ', 'Por código (2): sale primero');
select prueba.ok((select clave from clientes_buscar('8295550202')) = 'AUTO SERVICIO MENDEZ', 'Por teléfono, sin guiones ni paréntesis');
select prueba.ok((select nombre from clientes_buscar('1234567')) = 'TALLER EL PRIMO', 'Por RNC o cédula');
select prueba.ok((select count(*) from clientes_buscar(null)) = 2 and (select count(*) from clientes_buscar(null, 30, true)) = 3,
                 'Sin texto: los activos; con inactivos: todos');
-- Plantilla del conduce (0008)
select prueba.ok((select plantilla_conduce ->> 'marca' from empresas) = 'true', 'La plantilla del conduce trae valores de inicio');
update empresas set plantilla_conduce = plantilla_conduce || '{"precios": true, "marca": false}';
select prueba.ok((select plantilla_conduce ->> 'precios' = 'true' and plantilla_conduce ->> 'marca' = 'false' from empresas),
                 'El admin cambia su plantilla del conduce');
select prueba.como(null);
insert into auth.users (id, email) values ('aaaaaaaa-0000-0000-0000-000000000002', 'v@a');
insert into usuarios (user_id, empresa_id, nombre, usuario, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000002', (select id from empresas where slug = 'emp-a'), 'Ventas A', 'v', '{conduces,facturar}');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
update empresas set plantilla_conduce = '{}';
select prueba.ok((select plantilla_conduce ->> 'precios' from empresas) = 'true', 'Ventas no cambia la plantilla (solo el admin)');

select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from clientes_buscar(null, 30, true)) = 0, 'Otra empresa no ve estos clientes');
update empresas set plantilla_conduce = '{}' where slug = 'emp-a';
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select plantilla_conduce ->> 'precios' from empresas) = 'true', 'Otra empresa no cambia la plantilla');
select prueba.como(null);
