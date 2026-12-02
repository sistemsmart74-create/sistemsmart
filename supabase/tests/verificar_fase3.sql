-- ════════════════════════════════════════════════════════════════════════════
-- Fase 3 · Importar catálogo, campos del superusuario, calidad opcional, referencia única.
-- Mismo formato que verificar_fase1.sql (transacción + ROLLBACK; resultado en prueba.r).
-- ════════════════════════════════════════════════════════════════════════════
create schema prueba;
create table prueba.r (n int, ok boolean, prueba text, detalle text);
create table prueba.v (k text primary key, id bigint);
grant usage on schema prueba to authenticated;
grant all on all tables in schema prueba to authenticated;
create function prueba.ok(c boolean, m text, d text default null) returns void language sql as $$
  insert into prueba.r select coalesce(max(n), 0) + 1, coalesce(c, false), m, d from prueba.r
$$;
create function prueba.falla(p_sql text, p_frag text, m text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
    perform prueba.ok(false, m, 'no dio error');
  exception when others then
    perform prueba.ok(sqlerrm ilike '%' || p_frag || '%', m, sqlerrm);
  end;
end $$;
create function prueba.id(p_k text) returns bigint language sql stable as $$ select id from prueba.v where k = p_k $$;
create function prueba.como(p_user uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  if p_user is not null then execute 'set local role authenticated'; end if;
end $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('cccccccc-0000-0000-0000-000000000001', 'super@plataforma');
insert into plataforma_admins values ('cccccccc-0000-0000-0000-000000000001');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{conduces,facturar}');

-- ── Importar ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select piezas_importar('[{"referencia":"X-1","nombre":"X"}]')$$, 'No tiene permiso', 'Ventas no importa');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla($$select piezas_importar('[{"referencia":"X-1","nombre":"", "fila": 9}]')$$, 'Fila 9', 'Fila sin nombre: dice cuál es');
select prueba.falla($$select piezas_importar('[{"referencia":"X-1","nombre":"X","anio_desde":2010,"anio_hasta":2005,"fila":4}]')$$,
                    'Fila 4', 'Rango de años al revés: dice la fila');
create temp table _r1 as select piezas_importar($$[
  {"fila": 8,  "referencia": "52119-0K010-R", "alterno": "52119-0K010", "nombre": "bumper  del", "marca": "TY", "modelo": "HILUX/ FORTUNER", "anio_desde": 2006, "anio_hasta": 2015, "ubicacion": "z-71"},
  {"fila": 9,  "referencia": "81105-0K010-G", "nombre": "PANTALLA DEL RH", "marca": "TY", "modelo": "HILUX", "anio_desde": 2006, "anio_hasta": 2008},
  {"fila": 10, "referencia": "195R-15", "nombre": "GOMA 195R15", "marca": null, "modelo": null},
  {"fila": 11, "referencia": "52119-0K010-R", "nombre": "REPETIDA", "marca": "TY", "modelo": "HILUX"},
  {"fila": 12, "referencia": "12335703-R", "alterno": "12335703", "nombre": "BUMPER TRASERO", "marca": "CV", "modelo": "TRAILBLAZER", "anio_desde": 2002, "anio_hasta": 2007, "ubicacion": "Z-08"}
]$$::jsonb) as r;
grant select on _r1 to authenticated;
select prueba.ok((select r from _r1) @> '{"filas": 4, "nuevas": 4, "actualizadas": 0, "marcas_nuevas": 2}',
                 'Importa 4 piezas nuevas (la repetida vale una vez) y crea 2 marcas', (select r::text from _r1));
select prueba.ok((select nombre || '|' || ubicacion || '|' || calidad from piezas where referencia = '52119-0K010-R') = 'BUMPER DEL|Z-71|reemplazo',
                 'Vale la primera fila de la repetida; calidad por sufijo; ubicación en mayúsculas');
select prueba.ok((select m.nombre from piezas p join modelos m on m.id = p.modelo_id where p.referencia = '52119-0K010-R') = 'HILUX/FORTUNER'
                 and (select cardinality(incluye) from modelos where nombre = 'HILUX/FORTUNER') = 2
                 and exists (select 1 from modelos where nombre = 'FORTUNER' and cardinality(incluye) = 0),
                 'HILUX/FORTUNER queda como modelo combinado y FORTUNER se crea como sencillo');
select prueba.ok((select count(*) from piezas_buscar(p_modelo => 'fortuner')) = 1
                 and (select count(*) from piezas_buscar(p_modelo => 'hilux')) = 2,
                 'Lo importado responde al buscador (Fortuner 1, Hilux 2)');
select prueba.ok((select calidad = 'reemplazo' and marca_id is null from piezas where referencia = '195R-15'),
                 'Sin sufijo: reemplazo; sin marca: queda sin marca');
select prueba.ok((select codigo_alterno from piezas where referencia = '12335703-R') = '12335703', 'Código alterno numérico como texto');
select prueba.ok((select count(*) from historial where tabla = 'piezas' and accion = 'crear') = 4, 'Cada pieza importada queda en el historial');

-- Segunda vez: actualiza solo lo que cambió; una celda vacía no borra
create temp table _r2 as select piezas_importar($$[
  {"fila": 8, "referencia": "52119-0k010-r ", "nombre": "BUMPER DELANTERO", "marca": "TY", "modelo": "HILUX/FORTUNER", "anio_desde": 2006, "anio_hasta": 2015},
  {"fila": 9, "referencia": "81105-0K010-G", "nombre": "PANTALLA DEL RH", "marca": "TY", "modelo": "HILUX", "anio_desde": 2006, "anio_hasta": 2008}
]$$::jsonb) as r;
grant select on _r2 to authenticated;
select prueba.ok((select r from _r2) @> '{"nuevas": 0, "actualizadas": 1, "sin_cambios": 1}',
                 'Al volver a subir: 1 actualizada, 1 sin cambios, ninguna nueva', (select r::text from _r2));
select prueba.ok((select nombre || '|' || ubicacion from piezas where referencia = '52119-0K010-R') = 'BUMPER DELANTERO|Z-71',
                 'Cambia el nombre y la ubicación vacía en el archivo no borra la que había');
select prueba.ok((select existencia + precio from piezas where referencia = '52119-0K010-R') = 0,
                 'La importación no toca existencia ni precio');

-- Referencia única y calidad opcional al crear a mano
select prueba.falla($$insert into piezas (nombre, referencia) values ('OTRA', '81105-0K010-G')$$, 'duplicate', 'La referencia no se repite en la empresa');
insert into piezas (nombre, referencia) values ('Aceite 20W50', 'ACE-20W50');
select prueba.ok((select calidad from piezas where referencia = 'ACE-20W50') = 'reemplazo', 'Sin guion ni G al final: reemplazo');
insert into piezas (nombre, referencia) values ('Guardalodo', '04630-SDA-A90G'), ('Otra', '04630-SDA-A90U');
select prueba.ok((select string_agg(calidad, ',' order by referencia) from piezas where referencia like '04630-SDA-A90%') = 'genuina,reemplazo',
                 'Sin guion: termina en G = genuina; termina en U = reemplazo');
insert into piezas (nombre, referencia, calidad) values ('Usada sin sufijo', 'USADA-1', 'usada');
select prueba.ok((select calidad from piezas where referencia = 'USADA-1') = 'usada', 'Sin guion, la calidad elegida a mano se respeta');
insert into piezas (nombre, referencia) values ('Casi igual', '81105-0K010G');
select prueba.ok((select count(*) from piezas_buscar(p_referencia => '81105-0K010')) = 2,
                 'Referencias casi iguales son piezas distintas y el buscador trae las dos');

-- ── Campos del superusuario ──
select prueba.falla(format('select plataforma_campos(%s, %L)', prueba.id('empA'), '{"marca": {"nombre": "Fabricante", "activo": true}}'),
                    'Solo el superusuario', 'El admin de la empresa no configura los campos');
select prueba.falla($$update empresas set campos = '{}'$$, 'permission denied', 'Ni los cambia por su cuenta');
select prueba.como('cccccccc-0000-0000-0000-000000000001');
select plataforma_campos(prueba.id('empA'), '{"calidad": {"nombre": "Calidad", "activo": false}, "articulo": {"singular": "Artículo", "plural": "Artículos"}}');
select prueba.ok((select campos -> 'calidad' ->> 'activo' = 'false' and campos -> 'articulo' ->> 'singular' = 'Artículo'
                    and campos -> 'marca' ->> 'nombre' = 'Marca' from empresas where id = prueba.id('empA')),
                 'El superusuario apaga Calidad y renombra Pieza → Artículo (lo demás queda igual)');
select prueba.ok((select count(*) from piezas) = 0, 'El superusuario no ve las piezas de la empresa');

-- ── 0003: existencia y precio desde el archivo ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select piezas_importar('[{"referencia":"X-1","nombre":"X","existencia":5}]', true)$$,
                    'Solo el administrador', 'Solo el admin carga existencia y precio');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
create temp table _r3 as select piezas_importar($$[
  {"fila": 8, "referencia": "52119-0K010-R", "nombre": "BUMPER DELANTERO", "existencia": 3, "precio": 2588.23},
  {"fila": 9, "referencia": "NUEVA-1-G", "nombre": "PIEZA NUEVA", "existencia": 7, "precio": 100},
  {"fila": 10, "referencia": "195R-15", "nombre": "GOMA 195R15"}
]$$::jsonb, true) as r;
grant select on _r3 to authenticated;
select prueba.ok((select r from _r3) @> '{"nuevas": 1, "existencias": 2, "precios": 2}',
                 'Carga 2 existencias y 2 precios; la fila sin cantidad ni precio no cambia', (select r::text from _r3));
select prueba.ok((select existencia || '|' || precio from piezas where referencia = '52119-0K010-R') = '3|2588.23'
                 and (select existencia from piezas where referencia = 'NUEVA-1-G') = 7,
                 'Existencia y precio quedan como en el archivo');
select prueba.ok(exists (select 1 from movimientos m join piezas p on p.id = m.pieza_id
                          where p.referencia = '52119-0K010-R' and m.tipo = 'inicial' and m.d_existencia = 3 and m.motivo = 'Carga desde Excel'),
                 'La cantidad queda en el kardex como carga inicial');
create temp table _r4 as select piezas_importar($$[{"fila": 8, "referencia": "52119-0K010-R", "nombre": "BUMPER DELANTERO", "existencia": 3, "precio": 2588.23}]$$::jsonb, true) as r;
grant select on _r4 to authenticated;
select prueba.ok((select r from _r4) @> '{"existencias": 0, "precios": 0}', 'Subir lo mismo otra vez no mueve nada');
insert into clientes (nombre) values ('CLIENTE PRUEBA');
select conduce_crear((select id from clientes where nombre = 'CLIENTE PRUEBA'),
                     jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '52119-0K010-R'), 'cantidad', 2)));
select prueba.falla($$select piezas_importar('[{"fila": 30, "referencia": "52119-0K010-R", "nombre": "BUMPER DELANTERO", "existencia": 1}]', true)$$,
                    'Fila 30', 'No baja la existencia por debajo de lo retenido (dice la fila)');
select prueba.falla($$select piezas_importar('[{"fila": 31, "referencia": "52119-0K010-R", "nombre": "BUMPER DELANTERO", "existencia": -2}]', true)$$,
                    'negativos', 'No acepta existencia negativa');
select prueba.ok((select existencia from piezas where referencia = '52119-0K010-R') = 3, 'Si falla, no cambia nada (todo o nada)');

-- ── 0005: costo y margen en la carga inicial (margen sobre el costo) ──
create temp table _r5 as select piezas_importar($$[
  {"fila": 2, "referencia": "C-1-G", "nombre": "CON PRECIO Y COSTO", "existencia": 1, "precio": 1300, "costo": 1000},
  {"fila": 3, "referencia": "C-2-G", "nombre": "CON COSTO Y MARGEN", "existencia": 1, "costo": 1000, "margen": 40},
  {"fila": 4, "referencia": "C-3-G", "nombre": "LOS TRES", "existencia": 1, "precio": 2000, "costo": 1000, "margen": 25}
]$$::jsonb, true) as r;
grant select on _r5 to authenticated;
select prueba.ok((select r from _r5) @> '{"costos": 3, "precios": 3}', 'Carga 3 costos y 3 precios', (select r::text from _r5));
select prueba.ok((select string_agg(p.precio || '/' || c.costo || '/' || c.margen, ' ' order by p.referencia)
                    from piezas p join piezas_costos c on c.pieza_id = p.id where p.referencia like 'C-_-G')
                 = '1300.00/1000.00/30.00 1400.00/1000.00/40.00 2000.00/1000.00/25.00',
                 'Precio + costo → margen 30 %; costo + margen → precio 1,400; si trae los tres, se respetan');
select prueba.falla($$select piezas_importar('[{"fila": 5, "referencia": "C-4-G", "nombre": "X", "costo": -1}]', true)$$,
                    'Fila 5', 'Costo negativo: dice la fila');

select prueba.como(null);
