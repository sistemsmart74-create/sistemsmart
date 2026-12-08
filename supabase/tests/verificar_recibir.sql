-- ════════════════════════════════════════════════════════════════════════════
-- Compras fase 3: recibir la ordenada (0022). Transacción + ROLLBACK.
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
create function prueba.pz(p_ref text) returns bigint language sql stable security definer as $$
  select id from piezas where referencia = p_ref and empresa_id = (select id from prueba.v where k = 'empA') $$;
create function prueba.lin(p_ref text) returns bigint language sql stable security definer as $$
  select l.id from cotizacion_lineas l join piezas p on p.id = l.pieza_id where p.referencia = p_ref order by l.id desc limit 1 $$;
create function prueba.bol(p_ref text, p_prov text) returns backorder_lineas language sql stable security definer as $$
  select l.* from backorder_lineas l join backorders b on b.id = l.backorder_id
   where l.pieza_id = prueba.pz(p_ref) and b.proveedor_id = prueba.id(p_prov) $$;
create function prueba.fac(x jsonb default '{}') returns jsonb language sql immutable as $fac$
  select '{"factura": "F-1", "dias_credito": 30, "descuento": 0, "ncf": "B0100000001", "itbis_proveedor": 0}'::jsonb || x $fac$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'almacen@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Almacén', 'alma', false, '{entradas}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Datos: 4 piezas, 2 proveedores (Tong Yang en USD, KPR en USD), una cotización con 3 piezas y sus respuestas.
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad) values
  ('PANTALLA DEL RH', '92102-D0000', 'reemplazo'), ('PANTALLA DEL LH', '92101-D0000', 'reemplazo'),
  ('BUMPER DELANTERO', '04711-T5R-A90ZZ', 'reemplazo'), ('COMPUERTA TRASERA', '1734597810', 'reemplazo');
insert into proveedores (nombre, origen, moneda) values ('Tong Yang Industry', 'importado', 'USD'), ('KPR Parts', 'importado', 'USD');
select prueba.guarda('ty', id) from proveedores where nombre = 'Tong Yang Industry';
select prueba.guarda('kpr', id) from proveedores where nombre = 'KPR Parts';
select prueba.guarda('cot', (cotizar_agregar(prueba.pz('92102-D0000'), 6) ->> 'cotizacion_id')::bigint);
select cotizar_agregar(prueba.pz('92101-D0000'), 6);
select cotizar_agregar(prueba.pz('04711-T5R-A90ZZ'), 10);
select pieza_proveedor_codigo(prueba.pz('92101-D0000'), prueba.id('ty'), 'HY4008718L');
select cotizacion_respuesta_cargar(prueba.id('cot'), prueba.id('ty'),
  '[{"referencia": "92102-D0000", "precio": 35.30}, {"referencia": "92101-D0000", "precio": 33}, {"referencia": "04711-T5R-A90ZZ", "precio": 50}]');
select cotizacion_respuesta_cargar(prueba.id('cot'), prueba.id('kpr'),
  '[{"referencia": "92102-D0000", "precio": 40}, {"referencia": "04711-T5R-A90ZZ", "precio": 45}]');

-- Margen anterior: la pantalla RH tiene 90 %; la LH no tiene compras anteriores. Hoy, precio de la RH 1,000.
select prueba.como(null);
insert into piezas_costos (pieza_id, empresa_id, costo, margen) values (prueba.pz('92102-D0000'), prueba.id('empA'), 1500, 90);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select cotizacion_adjudicar(prueba.id('cot'), jsonb_build_array(
  jsonb_build_object('linea_id', prueba.lin('92102-D0000'), 'proveedor_id', prueba.id('ty')),
  jsonb_build_object('linea_id', prueba.lin('92101-D0000'), 'proveedor_id', prueba.id('ty'))));
select prueba.guarda('bo', (select id from backorders where proveedor_id = prueba.id('ty')));

-- ══ EL BUSCADOR Y LA FICHA ══
select prueba.ok((select a_cotizar = 10 and en_backorder is null from piezas_buscar(p_referencia => '04711-T5R-A90ZZ'))
                 and (select en_backorder = 6 from piezas_buscar(p_referencia => '92102-D0000')),
                 'El buscador dice cuánto hay a cotizar y en backorder');
select prueba.ok((select string_agg(referencia, ',' order by referencia) from piezas_buscar(p_compras => 'backorder')) = '92101-D0000,92102-D0000',
                 'Filtro «BackOrder» del buscador');
select prueba.ok((select string_agg(referencia, ',') from piezas_buscar(p_compras => 'cotizar')) = '04711-T5R-A90ZZ', 'Filtro «A cotizar»');

select prueba.guarda('oc', (backorder_ordenar(prueba.id('bo'), $j$[
  {"referencia": "92102-D0000", "cantidad": 6, "precio": 10}, {"referencia": "92101-D0000", "cantidad": 6, "precio": 20}]$j$,
  'INV-1', current_date + 20) ->> 'id')::bigint);
select prueba.ok((select en_camino = 6 and en_backorder = 0 from piezas_buscar(p_referencia => '92102-D0000'))
                 and (select count(*) = 2 from piezas_buscar(p_compras => 'en_camino')),
                 'Ordenada: el buscador la muestra en camino (filtro «Ordenadas»)');
select prueba.ok((select etapa = 'en_camino' and cantidad = 6 and costo = 10 and moneda = 'USD' and llegada = current_date + 20
                    from pieza_compras(prueba.pz('92102-D0000')) where etapa = 'en_camino'),
                 'La ficha de la pieza la muestra en camino con su llegada');
select prueba.ok((select margen_anterior = 90 and costo_moneda = 10 from ordenada_para_recibir(prueba.id('oc')) where referencia = '92102-D0000'),
                 'Para recibir: trae el precio del proveedor y el último margen');

-- ══ RECIBIR ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select ordenada_recibir(%s, 60)', prueba.id('oc')), 'costos', 'Sin «costos» no se recibe');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format('select ordenada_recibir(%s, null)', prueba.id('oc')), 'tasa del dólar', 'En dólares pide la tasa');
select prueba.falla(format('select ordenada_recibir(%s, 60, %L, %L)', prueba.id('oc'), '[]', prueba.fac()), 'no tiene margen anterior', 'Pieza sin margen anterior: pide margen o precio');
select prueba.falla(format($q$select ordenada_recibir(%s, 60, '[{"linea_id": %s, "cantidad": 7}, {"linea_id": %s, "margen": 80}]', %L)$q$, prueba.id('oc'),
                           (select linea_id from ordenada_para_recibir(prueba.id('oc')) where referencia = '92102-D0000'),
                           (select linea_id from ordenada_para_recibir(prueba.id('oc')) where referencia = '92101-D0000'), prueba.fac()),
                    'llegaron 7', 'No se recibe más de lo ordenado');
select prueba.ok((select estado = 'ordenada' from entradas where id = prueba.id('oc')), 'Si algo falla no se recibe nada');
create temp table prueba_lin as select * from ordenada_para_recibir(prueba.id('oc'));
grant select on prueba_lin to authenticated;
select prueba.ok((select (r ->> 'faltan')::int = 2 and (r ->> 'unidades')::int = 10 from ordenada_recibir(prueba.id('oc'), 60.5, jsonb_build_array(
                    jsonb_build_object('linea_id', (select linea_id from prueba_lin where referencia = '92102-D0000')),
                    jsonb_build_object('linea_id', (select linea_id from prueba_lin where referencia = '92101-D0000'), 'cantidad', 4, 'margen', 80)), prueba.fac()) r),
                 'Recibir: llegaron 6 + 4 (faltan 2)');
set constraints all immediate;
select prueba.ok((select estado = 'costeada' and tasa = 60.5 and enviada_en is not null from entradas where id = prueba.id('oc')), 'La orden queda recibida con la tasa del día');
select prueba.ok((select existencia = 6 from piezas where id = prueba.pz('92102-D0000')) and (select existencia = 4 from piezas where id = prueba.pz('92101-D0000')),
                 'Entra al inventario (kardex)');
select prueba.ok((select c.costo = 605 and c.margen = 90 and p.precio = 1149.50 from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('92102-D0000')),
                 'Costo = 10 × 60.50; se mantiene el último margen (90 %) y el precio se ajusta',
                 (select row(c.costo, c.margen, p.precio)::text from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('92102-D0000')));
select prueba.ok((select c.costo = 1210 and c.margen = 80 and p.precio = 2178 from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('92101-D0000')),
                 'La pieza nueva queda con el margen que puso el admin');
select prueba.ok((select despachada = 4 and cantidad - despachada = 2 from prueba.bol('92101-D0000', 'ty')), 'Lo que no llegó vuelve al pendiente del backorder');
select prueba.ok((select count(*) = 1 from asientos where origen = 'compra' and origen_id = prueba.id('oc')), 'La compra tiene su asiento');
select prueba.ok((select etapa = 'recibida' and costo = 605 from pieza_compras(prueba.pz('92102-D0000')) where etapa = 'recibida')
                 and (select en_camino is null from piezas_buscar(p_referencia => '92102-D0000')),
                 'La ficha muestra la compra recibida y ya no está en camino');
select prueba.falla(format('select ordenada_recibir(%s, 60)', prueba.id('oc')), 'ya se recibió', 'No se recibe dos veces');

-- El precio lo puede poner el admin directo; otro usuario con «costos» recibe con el último margen.
select prueba.guarda('oc2', (backorder_ordenar(prueba.id('bo'), '[{"referencia": "92101-D0000", "cantidad": 2}]', 'INV-2', null) ->> 'id')::bigint);
select prueba.como(null);
update usuarios set permisos = '{entradas,costos}' where usuario = 'alma';
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select ordenada_recibir(prueba.id('oc2'), 70, jsonb_build_array(jsonb_build_object(
  'linea_id', (select l.id from entradas_lineas l where l.entrada_id = prueba.id('oc2')), 'margen', 300)), prueba.fac());
select prueba.ok((select c.costo = 2310 and c.margen = 80 and p.precio = 4158 from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('92101-D0000')),
                 'Quien no es admin no cambia el margen: se usa el último (80 %)',
                 (select row(c.costo, c.margen, p.precio)::text from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('92101-D0000')));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select backorder_agregar(prueba.id('ty'), prueba.pz('92101-D0000'), 1, 20);
select prueba.guarda('oc3', (backorder_ordenar(prueba.id('bo'), '[{"referencia": "92101-D0000", "cantidad": 1}]', 'INV-3', null) ->> 'id')::bigint);
select ordenada_recibir(prueba.id('oc3'), 70, jsonb_build_array(jsonb_build_object(
  'linea_id', (select l.id from entradas_lineas l where l.entrada_id = prueba.id('oc3')), 'precio', 2800)), prueba.fac());
select prueba.ok((select c.margen = 100 and p.precio = 2800 from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('92101-D0000')),
                 'El admin pone el precio: el margen sale de ese precio (100 %)');

-- ══ 0023: ORDEN EN DÓLARES (BORRADOR) ══
select prueba.guarda('usd', (orden_guardar(null, prueba.id('ty'), 'F-9', null,
  jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('1734597810'), 'cantidad', 2, 'costo', 15, 'margen', 50))) ->> 'id')::bigint);
select prueba.ok((select e.moneda = 'USD' and c.costo_moneda = 15 and c.costo_unitario is null and l.precio_nuevo is null and c.margen = 50
                    from entradas e join entradas_lineas l on l.entrada_id = e.id join entradas_costos c on c.linea_id = l.id where e.id = prueba.id('usd')),
                 'Proveedor en dólares: la orden se arma en US$ (costo en pesos y precio al darle entrada)');
select prueba.falla(format('select orden_enviar(%s)', prueba.id('usd')), 'Recibir orden de compra', 'Nada entra directo: toda compra pasa por «Recibir»');
select prueba.falla(format('select ordenada_recibir(%s, null, %L, %L)', prueba.id('usd'), '[]', prueba.fac()), 'tasa del dólar', 'En dólares no entra sin la tasa');
select ordenada_recibir(prueba.id('usd'), 60, '[]', prueba.fac());
set constraints all immediate;
select prueba.ok((select c.costo = 900 and c.margen = 50 and p.precio = 1350 and p.existencia = 2
                    from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('1734597810'))
                 and (select tasa = 60 and estado = 'costeada' from entradas where id = prueba.id('usd')),
                 'Al darle entrada: 15 US$ × 60 = 900, con el margen de la línea (50 %)');

-- ══ 0023: CORREGIR LA ORDENADA ══
select backorder_agregar(prueba.id('ty'), prueba.pz('92102-D0000'), 5, 10);
select prueba.guarda('oc4', (backorder_ordenar(prueba.id('bo'), '[{"referencia": "92102-D0000", "cantidad": 3}]', 'INV-4', null) ->> 'id')::bigint);
select ordenada_editar(prueba.id('oc4'), 'INV-4B', current_date + 5, 'corregida',
  jsonb_build_array(jsonb_build_object('linea_id', (select id from entradas_lineas where entrada_id = prueba.id('oc4')), 'cantidad', 5, 'precio', 12)));
select prueba.ok((select e.documento = 'INV-4B' and e.llegada = current_date + 5 and l.cantidad = 5 and c.costo_moneda = 12
                    from entradas e join entradas_lineas l on l.entrada_id = e.id join entradas_costos c on c.linea_id = l.id where e.id = prueba.id('oc4'))
                 and (select despachada = cantidad from prueba.bol('92102-D0000', 'ty')),
                 'Corregir la ordenada: factura, llegada, cantidad y precio (el backorder se ajusta)');
select prueba.falla(format($q$select ordenada_editar(%s, 'X', null, null, '[{"linea_id": %s, "cantidad": 6}]')$q$, prueba.id('oc4'),
                           (select id from entradas_lineas where entrada_id = prueba.id('oc4'))), 'solo quedan', 'No pasa de lo que hay en el backorder');
select prueba.falla(format($q$select ordenada_editar(%s, 'X', null, null, '[{"linea_id": %s, "cantidad": 0}]')$q$, prueba.id('oc4'),
                           (select id from entradas_lineas where entrada_id = prueba.id('oc4'))), 'sin piezas', 'No queda una orden sin piezas');
select ordenada_editar(prueba.id('oc'), 'INV-1-OK', null, 'ya recibida');
select prueba.ok((select documento = 'INV-1-OK' from entradas where id = prueba.id('oc')), 'En la orden recibida se corrige la factura y las notas');
select prueba.falla(format($q$select ordenada_editar(%s, 'X', null, null, '[{"linea_id": 1, "cantidad": 1}]')$q$, prueba.id('oc')),
                    'ajuste de inventario', 'Lo recibido no cambia cantidades ni costos');

-- ══ 0023: CORREGIR EL PRECIO DE UNA RESPUESTA ══
select cotizacion_respuesta_cambiar(prueba.lin('04711-T5R-A90ZZ'), prueba.id('kpr'), 44);
select prueba.ok((select precio = 44 from cotizacion_respuestas where linea_id = prueba.lin('04711-T5R-A90ZZ') and proveedor_id = prueba.id('kpr')),
                 'Se corrige el precio que dio un proveedor');
select cotizacion_respuesta_cambiar(prueba.lin('04711-T5R-A90ZZ'), prueba.id('kpr'), null);
select prueba.ok((select count(*) = 0 from cotizacion_respuestas where linea_id = prueba.lin('04711-T5R-A90ZZ') and proveedor_id = prueba.id('kpr')),
                 'Precio vacío: se borra esa respuesta');
select prueba.falla(format('select cotizacion_respuesta_cambiar(%s, %s, 1)', prueba.lin('92102-D0000'), prueba.id('ty')), 'backorder',
                    'Lo que ya está en el backorder se corrige allí');

-- ══ 0023: EL PROVEEDOR PASA A DÓLARES ══
insert into proveedores (nombre, origen, moneda) values ('Local SRL', 'importado', 'DOP');
select prueba.guarda('loc', id) from proveedores where nombre = 'Local SRL';
select backorder_agregar(prueba.id('loc'), prueba.pz('1734597810'), 2, 30);
select prueba.guarda('lococ', (orden_guardar(null, prueba.id('loc'), null, null,
  jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('1734597810'), 'cantidad', 1, 'costo', 30, 'margen', 50))) ->> 'id')::bigint);
update proveedores set moneda = 'USD' where id = prueba.id('loc');
select prueba.ok((select moneda = 'USD' from backorders where proveedor_id = prueba.id('loc'))
                 and (select e.moneda = 'USD' and c.costo_moneda = 30 and c.costo_unitario is null and l.precio_nuevo is null
                        from entradas e join entradas_lineas l on l.entrada_id = e.id join entradas_costos c on c.linea_id = l.id where e.id = prueba.id('lococ')),
                 'Proveedor cambiado a dólares: su backorder abierto y su borrador pasan a US$');

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.falla(format('select ordenada_recibir(%s, 60)', prueba.id('oc2')), 'no existe', 'Otra empresa no recibe una orden ajena');
select prueba.falla(format('select pieza_compras(%s)', prueba.pz('92102-D0000')), 'no existe', 'Otra empresa no ve las compras de la pieza');
select prueba.falla(format('select ordenada_editar(%s, %L, null, null)', prueba.id('oc4'), 'X'), 'no existe', 'Otra empresa no corrige una orden ajena');
select prueba.como(null);
