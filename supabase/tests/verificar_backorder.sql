-- ════════════════════════════════════════════════════════════════════════════
-- Compras fase 2: BackOrder → Ordenada (0021). Transacción + ROLLBACK.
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

-- ══ ENVIAR AL BACKORDER ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format($q$select cotizacion_adjudicar(%s, '[{"linea_id": %s, "proveedor_id": %s}]')$q$, prueba.id('cot'), prueba.lin('92102-D0000'), prueba.id('ty')),
                    'costos', 'Sin «costos» no se envía al backorder');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select (r ->> 'enviadas')::int = 2 and not (r ->> 'cotizacion_cerrada')::boolean
                    from cotizacion_adjudicar(prueba.id('cot'), jsonb_build_array(
                      jsonb_build_object('linea_id', prueba.lin('92102-D0000'), 'proveedor_id', prueba.id('ty')),
                      jsonb_build_object('linea_id', prueba.lin('92101-D0000'), 'proveedor_id', prueba.id('ty')))) r),
                 'Dos piezas al backorder de Tong Yang (la cotización sigue abierta: falta una)');
select prueba.ok((select count(*) = 1 and min(numero) = 1 and min(moneda) = 'USD' from backorders where proveedor_id = prueba.id('ty')),
                 'Tong Yang tiene un backorder abierto BO-00001 en su moneda');
select prueba.ok((select bc.precio = 35.30 from backorder_costos bc where bc.linea_id = (prueba.bol('92102-D0000', 'ty')).id),
                 'La pieza va con el precio que cotizó ese proveedor');
select prueba.falla(format('select cotizar_cambiar(%s, 3)', prueba.lin('92102-D0000')), 'backorder', 'Lo que ya está en el backorder no se cambia en la cotización');
select prueba.falla(format($q$select cotizacion_adjudicar(%s, '[{"linea_id": %s, "proveedor_id": %s}]')$q$, prueba.id('cot'), prueba.lin('92102-D0000'), prueba.id('kpr')),
                    'ya se envió', 'Una pieza no se envía dos veces');
select prueba.ok((select (r ->> 'cotizacion_cerrada')::boolean from cotizacion_adjudicar(prueba.id('cot'),
                    jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('04711-T5R-A90ZZ'), 'proveedor_id', prueba.id('kpr')))) r),
                 'El bumper (mejor precio) a KPR: con todas enviadas, avisa que la cotización se cerró');
select prueba.ok((select estado = 'cerrada' from cotizaciones where id = prueba.id('cot')), 'La cotización quedó cerrada');
-- Otra cotización: la misma pieza al mismo proveedor se suma en su backorder.
select prueba.guarda('cot2', (cotizar_agregar(prueba.pz('92102-D0000'), 4) ->> 'cotizacion_id')::bigint);
select cotizacion_adjudicar(prueba.id('cot2'), jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('92102-D0000'), 'proveedor_id', prueba.id('ty'))));
select prueba.ok((select cantidad = 10 from prueba.bol('92102-D0000', 'ty')) and (select count(*) = 1 from backorders where proveedor_id = prueba.id('ty')),
                 'La misma pieza al mismo backorder se suma (6 + 4)');
select backorder_agregar(prueba.id('ty'), prueba.pz('1734597810'), 3, 28, 'Color negro');
select prueba.guarda('bo', (select id from backorders where proveedor_id = prueba.id('ty')));
select prueba.ok((select count(*) = 3 and sum(pendiente) = 19 from backorder_detalle(prueba.id('bo'))),
                 'Agregar directo sin cotización: el backorder tiene 3 piezas y 19 pendientes');
select prueba.ok((select codigo = 'HY4008718L' and precio = 33 from backorder_detalle(prueba.id('bo')) where referencia = '92101-D0000'),
                 'El detalle trae el código del suplidor y el precio');

-- ══ CRUCE DEL PACKING LIST ══
select prueba.guarda('cruce', 0);
create temp table prueba_cruce as select backorder_cruzar(prueba.id('bo'), $j$[
  {"referencia": "92102-D0000", "cantidad": 8, "precio": 36},
  {"codigo": "hy4008718l", "cantidad": 6},
  {"referencia": "99999-X", "cantidad": 2, "precio": 5},
  {"referencia": "1734597810", "cantidad": ""}]$j$) as r;
select prueba.ok((select jsonb_array_length(r -> 'viene') = 2 from prueba_cruce), 'Viene: 2 piezas (por referencia y por código del suplidor)');
select prueba.ok((select (e ->> 'cambio_precio')::boolean and (e ->> 'precio')::numeric = 36 and (e ->> 'precio_acordado')::numeric = 35.30
                    from prueba_cruce, jsonb_array_elements(r -> 'viene') e where e ->> 'referencia' = '92102-D0000'),
                 'Avisa el cambio de precio (35.30 acordado, 36 en la factura)');
select prueba.ok((select (e ->> 'precio')::numeric = 33 from prueba_cruce, jsonb_array_elements(r -> 'viene') e where e ->> 'referencia' = '92101-D0000'),
                 'Sin precio en la factura se usa el acordado');
select prueba.ok((select jsonb_agg(e ->> 'referencia' || ':' || (e ->> 'queda') order by e ->> 'referencia') = '["1734597810:3", "92102-D0000:2"]'::jsonb
                    from prueba_cruce, jsonb_array_elements(r -> 'queda') e),
                 'Se queda: 2 pantallas RH y las 3 compuertas para el próximo contenedor',
                 (select (r -> 'queda')::text from prueba_cruce));
select prueba.ok((select r -> 'no_encontradas' -> 0 ->> 'referencia' = '99999-X' from prueba_cruce), 'Avisa lo que no está pendiente en el backorder');
select prueba.ok((select count(*) = 0 from entradas), 'El cruce no escribe nada');

-- ══ ORDENADA ══
select prueba.falla(format($q$select backorder_ordenar(%s, '[{"referencia": "92102-D0000", "cantidad": 11}]', 'INV-1', null)$q$, prueba.id('bo')),
                    'más de lo pendiente', 'Si viene más de lo pendiente no se crea nada');
select prueba.falla(format($q$select backorder_ordenar(%s, '[{"referencia": "92102-D0000", "cantidad": 1}]', '', null)$q$, prueba.id('bo')),
                    'número de la factura', 'Pide el número de la factura o packing list');
select prueba.guarda('oc', (backorder_ordenar(prueba.id('bo'), $j$[
  {"referencia": "92102-D0000", "cantidad": 8, "precio": 36}, {"codigo": "HY4008718L", "cantidad": 6}, {"referencia": "99999-X", "cantidad": 2}]$j$,
  'INV-2026-118', current_date + 30, 'Contenedor 1') ->> 'id')::bigint);
select prueba.ok((select estado = 'ordenada' and moneda = 'USD' and documento = 'INV-2026-118' and llegada = current_date + 30 and backorder_id = prueba.id('bo')
                    from entradas where id = prueba.id('oc')),
                 'Se crea la orden de compra ORDENADA (en camino) en dólares con su factura y llegada');
select prueba.ok((select count(*) = 2 and sum(l.cantidad) = 14 and sum(l.cantidad * c.costo_moneda) = 8 * 36 + 6 * 33 and bool_and(c.costo_unitario is null)
                    from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = prueba.id('oc')),
                 'La orden trae lo que viene con el precio en USD (el costo en pesos se pone al recibir)');
select prueba.ok((select despachada = 8 from prueba.bol('92102-D0000', 'ty')) and (select sum(pendiente) = 5 from backorder_detalle(prueba.id('bo'))),
                 'El backorder descuenta lo que viene: quedan 5 pendientes');
select prueba.ok((select unidades_pendientes = 5 and unidades_despachadas = 14 and monto_pendiente = 2 * 35.30 + 3 * 28 from vista_backorders where id = prueba.id('bo')),
                 'La lista de backorders resume pendientes, despachadas y monto pendiente');
select prueba.ok((select total_moneda = 486 and estado = 'ordenada' from vista_ordenes where id = prueba.id('oc')), 'La lista de órdenes muestra el total en dólares');
select prueba.falla(format('select orden_enviar(%s)', prueba.id('oc')), 'Recibir orden de compra', 'Una ordenada no entra al inventario por el camino del borrador');
select prueba.falla(format('select backorder_cambiar(%s, 7, 35.30)', (prueba.bol('92102-D0000', 'ty')).id), 'despacharon', 'La cantidad no baja de lo ya despachado');
select backorder_quitar((prueba.bol('1734597810', 'ty')).id);
select prueba.ok((select count(*) = 0 from backorder_lineas where pieza_id = prueba.pz('1734597810')), 'Quitar una pieza sin nada despachado');
select backorder_quitar((prueba.bol('92102-D0000', 'ty')).id);
select prueba.ok((select cantidad = 8 and despachada = 8 from prueba.bol('92102-D0000', 'ty')), 'Quitar lo pendiente deja lo ya despachado');

-- ══ ANULAR LA ORDENADA ══
select prueba.falla(format('select ordenada_anular(%s, %L)', prueba.id('oc'), ''), 'motivo', 'Anular pide motivo');
select ordenada_anular(prueba.id('oc'), 'El proveedor canceló el contenedor');
select prueba.ok((select estado = 'anulada' from entradas where id = prueba.id('oc'))
                 and (select despachada = 0 from prueba.bol('92102-D0000', 'ty')) and (select despachada = 0 from prueba.bol('92101-D0000', 'ty')),
                 'Anular la ordenada devuelve todo al pendiente del backorder');
select prueba.falla('update backorder_lineas set despachada = 0', 'permission', 'La web no escribe el backorder directo');

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from backorders) + (select count(*) from backorder_lineas) + (select count(*) from vista_backorders) = 0,
                 'Otra empresa no ve los backorders');
select prueba.falla(format('select backorder_detalle(%s)', prueba.id('bo')), 'no existe', 'Otra empresa no ve el detalle');
select prueba.falla(format($q$select backorder_ordenar(%s, '[{"referencia": "92101-D0000", "cantidad": 1}]', 'X', null)$q$, prueba.id('bo')),
                    'no existe', 'Otra empresa no ordena un backorder ajeno');
select prueba.como(null);
