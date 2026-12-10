-- ════════════════════════════════════════════════════════════════════════════
-- Marcas con código (una sola marca) y órdenes de compra. Transacción + ROLLBACK.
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
create function prueba.guarda(p_k text, p_id bigint) returns bigint language sql as $$
  insert into prueba.v values (p_k, p_id) on conflict (k) do update set id = excluded.id returning id
$$;
create function prueba.como(p_user uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  if p_user is not null then execute 'set local role authenticated'; end if;
end $$;
create function prueba.fac(x jsonb default '{}') returns jsonb language sql immutable as $fac$
  select '{"factura": "F-1", "dias_credito": 30, "descuento": 0, "ncf": "E310000000001", "itbis_pct": 0}'::jsonb || x $fac$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000003', 'almacen@a'),
  ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Almacén', 'alma', false, '{entradas}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{conduces}');

-- ── Marcas: código o nombre, una sola marca ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
with x as (insert into marcas (nombre, codigo) values ('Toyota', 'ty') returning id) insert into prueba.v select 'toyota', id from x;
select prueba.ok((select nombre || '|' || codigo from marcas where id = prueba.id('toyota')) = 'TOYOTA|TY', 'Marca con nombre y código, en mayúsculas');
select prueba.falla($$insert into marcas (nombre) values ('TY')$$, 'ya es el código de otra marca', 'No se crea «TY» como otra marca');
select prueba.falla($$insert into marcas (nombre, codigo) values ('TOYOTA MOTORS', 'Toyota')$$, 'ya es otra marca', 'Ni se usa «TOYOTA» como código de otra');
select piezas_importar('[{"fila": 2, "referencia": "A-1-R", "nombre": "BUMPER", "marca": "TY", "modelo": "HILUX"},
                         {"fila": 3, "referencia": "A-2-R", "nombre": "FARO", "marca": "toyota", "modelo": "HILUX"}]'::jsonb);
select prueba.ok((select count(*) from marcas) = 1 and (select count(distinct marca_id) from piezas) = 1,
                 'Al importar, «TY» y «toyota» van a la misma marca (no se crea otra)');
select prueba.ok((select count(*) from piezas_buscar(p_marca => 'ty')) = 2 and (select count(*) from piezas_buscar(p_marca => 'toyota')) = 2,
                 'El buscador encuentra la marca por código o por nombre');
select prueba.ok((select marca_codigo from piezas_buscar(p_referencia => 'A-1-R')) = 'TY', 'El buscador devuelve el código (para exportar igual que el archivo)');

-- Unir: ya existían HD y HONDA por separado
with x as (insert into marcas (nombre) values ('HD') returning id) insert into prueba.v select 'hd', id from x;
with x as (insert into marcas (nombre) values ('Honda') returning id) insert into prueba.v select 'honda', id from x;
insert into modelos (marca_id, nombre) values (prueba.id('hd'), 'Civic'), (prueba.id('hd'), 'Accord'), (prueba.id('honda'), 'Civic');
insert into modelos (marca_id, nombre, incluye) select prueba.id('hd'), 'CIVIC/ACCORD', array_agg(id order by id) from modelos where marca_id = prueba.id('hd');
insert into piezas (nombre, referencia, marca_id, modelo_id) values
  ('BUMPER CIVIC', 'H-1-R', prueba.id('hd'), (select id from modelos where marca_id = prueba.id('hd') and nombre = 'CIVIC')),
  ('FARO COMPARTIDO', 'H-2-R', prueba.id('hd'), (select id from modelos where nombre = 'CIVIC/ACCORD'));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select marca_unir(%s, %s)', prueba.id('hd'), prueba.id('honda')), 'No tiene permiso', 'Ventas no une marcas');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select marca_unir(prueba.id('hd'), prueba.id('honda'));
select prueba.ok((select codigo from marcas where id = prueba.id('honda')) = 'HD' and not exists (select 1 from marcas where id = prueba.id('hd')),
                 'Unir HD en HONDA: queda una sola marca, con código HD');
select prueba.ok((select count(*) from modelos where marca_id = prueba.id('honda') and nombre = 'CIVIC') = 1
                 and (select count(*) from piezas where marca_id = prueba.id('honda')) = 2,
                 'Los modelos repetidos se juntan y las piezas pasan a HONDA');
select prueba.ok((select string_agg(referencia, ',' order by referencia) from piezas_buscar(p_marca => 'hd', p_modelo => 'civic')) = 'H-1-R,H-2-R',
                 'El modelo combinado CIVIC/ACCORD sigue funcionando después de unir');

-- ── Órdenes de compra ──
insert into proveedores (nombre) values ('Importadora X');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select orden_guardar(null, null, null, null, %L)', jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 1))),
                    'No tiene permiso', 'Ventas no hace órdenes de compra');

-- Almacén arma el borrador con cantidades (sin costos)
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select orden_guardar(null, null, null, null, %L)', jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 1, 'costo', 5))),
                    'No tiene permiso para poner costos', 'Almacén sin el permiso no pone costos');
select prueba.guarda('oc', (orden_guardar(null, (select id from proveedores limit 1), 'FAC-77', null,
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 5),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-2-R'), 'cantidad', 2))) ->> 'id')::bigint);
select prueba.ok((select estado from entradas where id = prueba.id('oc')) = 'borrador'
                 and (select sum(existencia) from piezas where referencia in ('A-1-R', 'A-2-R')) = 0,
                 'La orden queda en borrador y NO toca el inventario');
select prueba.falla(format('select ordenada_recibir(%s, null, %L, %L)', prueba.id('oc'), '[]', prueba.fac()), 'de costos', 'Almacén sin costos no la recibe');

-- El admin pone costo y precio; el margen se calcula
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format('select orden_enviar(%s)', prueba.id('oc')), 'Recibir orden de compra', 'Nada se envía directo al inventario');
select prueba.falla(format('select ordenada_recibir(%s, null, %L, %L)', prueba.id('oc'), '[]', prueba.fac()), 'Falta el costo', 'Sin costo o precio no se recibe');
select orden_guardar(prueba.id('oc'), (select id from proveedores limit 1), 'FAC-77', 'Llegó completo',
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 5, 'costo', 1000, 'precio', 1300),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-2-R'), 'cantidad', 2, 'costo', 500, 'precio', 800)));
select prueba.ok((select total_costo || '|' || total_venta || '|' || unidades from vista_ordenes where id = prueba.id('oc')) = '6000.00|8100.00|7',
                 'La lista de órdenes da el costo total (6,000), la venta (8,100) y las unidades (7)');
select prueba.ok((select string_agg(c.margen::text, ',' order by c.costo_unitario desc) from entradas_costos c
                    join entradas_lineas l on l.id = c.linea_id where l.entrada_id = prueba.id('oc')) = '30.00,60.00',
                 'El margen se calcula solo (1000 → 1300 = 30 %; 500 → 800 = 60 %)');

-- Almacén edita la cantidad: los costos que puso el admin se conservan
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select orden_guardar(prueba.id('oc'), (select id from proveedores limit 1), 'FAC-77', 'Llegó completo',
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 6),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-2-R'), 'cantidad', 2)));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select total_costo from vista_ordenes where id = prueba.id('oc')) = 7000,
                 'Si Almacén cambia la cantidad, se conservan los costos del admin (6 × 1000 + 2 × 500)');

select ordenada_recibir(prueba.id('oc'), null, '[]', prueba.fac());
select prueba.ok((select string_agg(existencia || '/' || precio, ' ' order by referencia) from piezas where referencia in ('A-1-R', 'A-2-R'))
                 = '6/1300.00 2/800.00', 'Enviar al inventario: suma la existencia y pone el precio de venta');
select prueba.ok((select costo || '/' || margen from piezas_costos where pieza_id = (select id from piezas where referencia = 'A-1-R')) = '1000.00/30.00',
                 'Guarda costo y margen en la pieza');
select prueba.ok(exists (select 1 from movimientos where entrada_id = prueba.id('oc') and tipo = 'entrada' and motivo like 'Orden de compra%'),
                 'Queda en el kardex como entrada de la orden');
select prueba.falla(format('select ordenada_recibir(%s, null, %L, %L)', prueba.id('oc'), '[]', prueba.fac()), 'ya se recibió', 'Una orden no se recibe dos veces');
select prueba.falla(format('select orden_guardar(%s, null, null, null, %L)', prueba.id('oc'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 1))),
                    'ya se envió', 'Una orden enviada ya no se edita');

-- Segunda orden con otro costo: costo promedio
select prueba.guarda('oc2', (orden_guardar(null, (select id from proveedores limit 1), null, null,
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 6, 'costo', 1200, 'precio', 1500))) ->> 'id')::bigint);
select ordenada_recibir(prueba.id('oc2'), null, '[]', prueba.fac());
select prueba.ok((select costo || '/' || margen from piezas_costos where pieza_id = (select id from piezas where referencia = 'A-1-R')) = '1200.00/25.00'
                 and (select existencia || '/' || precio from piezas where referencia = 'A-1-R') = '12/1500.00',
                 'La pieza queda con el costo de la última compra (1200), su margen (25 %) y el precio nuevo');

-- Margen por pieza: costo + margen → el sistema calcula el precio
select prueba.guarda('oc4', (orden_guardar(null, (select id from proveedores limit 1), null, null, jsonb_build_array(
  jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-1-R'), 'cantidad', 1, 'costo', 1000, 'margen', 40),
  jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-2-R'), 'cantidad', 1, 'costo', 500, 'margen', 10))) ->> 'id')::bigint);
select prueba.ok((select string_agg(l.precio_nuevo::text, ',' order by c.costo_unitario desc) from entradas_lineas l
                    join entradas_costos c on c.linea_id = l.id where l.entrada_id = prueba.id('oc4')) = '1400.00,550.00',
                 'Cada pieza con su margen: 1000 + 40 % = 1,400; 500 + 10 % = 550');
select ordenada_recibir(prueba.id('oc4'), null, '[]', prueba.fac());
select prueba.ok((select string_agg(c.costo || '/' || c.margen || '/' || p.precio, ' ' order by p.referencia)
                    from piezas p join piezas_costos c on c.pieza_id = p.id where p.referencia in ('A-1-R', 'A-2-R'))
                 = '1000.00/40.00/1500.00 500.00/10.00/800.00',
                 'Al enviar, cada pieza guarda su costo y su margen; el precio sube, pero si baja queda el de hoy (0037: avisa)');

-- Descartar un borrador
select prueba.guarda('oc3', (orden_guardar(null, null, null, null,
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'A-2-R'), 'cantidad', 1))) ->> 'id')::bigint);
select orden_descartar(prueba.id('oc3'));
select prueba.ok((select estado from entradas where id = prueba.id('oc3')) = 'anulada'
                 and (select existencia from piezas where referencia = 'A-2-R') = 3, 'Descartar un borrador no toca el inventario');
select prueba.falla(format('select orden_descartar(%s)', prueba.id('oc')), 'Solo se descarta', 'Una orden enviada no se descarta');
select prueba.ok((select string_agg(numero::text, ',' order by numero) from entradas) = '1,2,3,4', 'Órdenes con número consecutivo');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) from vista_ordenes where total_costo is not null) = 0, 'Ventas no ve el costo de las órdenes');
select prueba.como(null);
