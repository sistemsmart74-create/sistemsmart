-- ════════════════════════════════════════════════════════════════════════════
-- Compras fase 1: proveedores, código del suplidor y cotizaciones (0020). Transacción + ROLLBACK.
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
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'almacen@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'ventas@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Almacén', 'alma', false, '{entradas}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Ventas', 'ventas', false, '{clientes,conduces,facturar}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Datos: 3 piezas con existencia, un proveedor importado en USD, una venta este mes.
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad) values
  ('PANTALLA DEL RH', '92102-D0000', 'reemplazo'), ('PANTALLA DEL LH', '92101-D0000', 'reemplazo'), ('BUMPER DELANTERO', '04711-T5R-A90ZZ', 'reemplazo');
select entrada_registrar(jsonb_agg(jsonb_build_object('pieza_id', id, 'cantidad', 10, 'costo', 1000, 'margen', 100))) from piezas;
insert into proveedores (nombre, origen, moneda, pais, contacto, dias_credito) values ('Tong Yang Industry', 'importado', 'USD', 'Taiwán', 'Amy', 30);
insert into proveedores (nombre) values ('KPR Parts');
select prueba.guarda('ty', id) from proveedores where nombre = 'Tong Yang Industry';
select prueba.guarda('kpr', id) from proveedores where nombre = 'KPR Parts';
select prueba.ok((select origen = 'importado' and moneda = 'USD' and dias_credito = 30 from proveedores where id = prueba.id('ty')),
                 'El proveedor guarda origen, moneda y días de crédito');
select prueba.guarda('caja', (cuenta_crear('Caja', 'caja') ->> 'id')::bigint);
insert into clientes (nombre) values ('Consumidor');
select conduce_facturar((conduce_crear((select id from clientes limit 1),
         jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('92102-D0000'), 'cantidad', 3))) ->> 'id')::bigint,
       'contado', 'efectivo', prueba.id('caja'));

-- ══ LISTA «A COTIZAR» ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select cotizar_agregar(%s, 6)', prueba.pz('92102-D0000')), 'permiso', 'Sin permiso de compras no cotiza');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select cotizar_agregar(%s, 0)', prueba.pz('92102-D0000')), 'mayor que cero', 'Pide una cantidad');
select prueba.guarda('cot', (cotizar_agregar(prueba.pz('92102-D0000'), 6) ->> 'cotizacion_id')::bigint);
select cotizar_agregar(prueba.pz('92101-D0000'), 6);
select prueba.ok((select (r ->> 'antes')::int = 6 and (r ->> 'cotizacion_id')::bigint = prueba.id('cot') from cotizar_agregar(prueba.pz('92102-D0000'), 8) r),
                 'Agregar una pieza que ya está cambia su cantidad (y avisa la anterior) en la misma lista');
select prueba.ok((select count(*) = 2 and sum(cantidad) = 14 from cotizacion_lineas where cotizacion_id = prueba.id('cot')), 'La lista tiene 2 piezas');
select prueba.ok((select numero = 1 and estado = 'abierta' from cotizaciones where id = prueba.id('cot')), 'Una sola cotización abierta, numerada');
select prueba.ok((select ventas_12m = 3 and ventas_meses[12] = 3 and existencia = 7 and costo is null
                    from cotizacion_detalle(prueba.id('cot')) where referencia = '92102-D0000'),
                 'El detalle trae ventas de 12 meses (por mes) y existencia; sin «costos» no trae el costo',
                 (select ventas_12m || ' ' || ventas_meses::text || ' ' || existencia from cotizacion_detalle(prueba.id('cot')) where referencia = '92102-D0000'));
select prueba.guarda('l3', (cotizar_agregar(prueba.pz('04711-T5R-A90ZZ'), 5) ->> 'linea_id')::bigint);
select cotizar_cambiar(prueba.id('l3'), 4, 'Preguntar color');
select prueba.ok((select cantidad = 4 and notas = 'Preguntar color' from cotizacion_lineas where id = prueba.id('l3')), 'Cambiar cantidad y nota');
select prueba.falla('insert into cotizacion_lineas (cotizacion_id, empresa_id, pieza_id, cantidad) values (1, 1, 1, 1)', 'permission', 'La web no escribe la lista directo');

-- ══ CÓDIGO DEL SUPLIDOR Y RESPUESTAS ══
select pieza_proveedor_codigo(prueba.pz('92101-D0000'), prueba.id('ty'), 'hy4008718l');
select prueba.ok((select codigo = 'HY4008718L' from piezas_proveedor where pieza_id = prueba.pz('92101-D0000')), 'Guarda el código del suplidor en mayúsculas');
select prueba.falla(format($q$select cotizacion_respuesta_cargar(%s, %s, '[{"referencia": "92102-D0000", "precio": 10}]')$q$, prueba.id('cot'), prueba.id('ty')),
                    'permiso', 'Cargar precios de proveedores pide «costos»');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select (r ->> 'cargadas')::int = 2 and (r ->> 'sin_precio')::int = 1 and r -> 'no_encontradas' = '["99999-X"]'::jsonb and (r ->> 'codigos')::int = 1
                    from cotizacion_respuesta_cargar(prueba.id('cot'), prueba.id('ty'), $j$[
                      {"referencia": "92102-D0000", "codigo": "HY4008718R", "precio": "35.30", "disponible": 6},
                      {"codigo": "hy4008718l", "precio": 33},
                      {"referencia": "04711-T5R-A90ZZ", "precio": ""},
                      {"referencia": "99999-X", "precio": 5}]$j$) r),
                 'La respuesta cruza por referencia y por código del suplidor; avisa lo que no reconoce y lo que vino sin precio');
select prueba.ok((select codigo = 'HY4008718R' from piezas_proveedor where pieza_id = prueba.pz('92102-D0000') and proveedor_id = prueba.id('ty')),
                 'El código que trae el Excel del proveedor queda guardado para la próxima');
select prueba.ok((select precio = 35.30 and moneda = 'USD' and disponible = 6 from cotizacion_respuestas r join cotizacion_lineas l on l.id = r.linea_id
                   where l.pieza_id = prueba.pz('92102-D0000') and r.proveedor_id = prueba.id('ty')),
                 'El precio queda en la moneda del proveedor');
select cotizacion_respuesta_cargar(prueba.id('cot'), prueba.id('ty'), '[{"referencia": "92102-D0000", "precio": 30}]');
select prueba.ok((select count(*) = 1 and min(precio) = 30 from cotizacion_respuestas where proveedor_id = prueba.id('ty')),
                 'Volver a cargar el mismo proveedor reemplaza su respuesta');
select cotizacion_respuesta_cargar(prueba.id('cot'), prueba.id('kpr'), '[{"referencia": "92102-D0000", "precio": 1500}]');
select prueba.ok((select count(*) = 2 from cotizacion_respuestas where cotizacion_id = prueba.id('cot')), 'Cada proveedor tiene su respuesta');
select prueba.ok((select costo = 1000 and codigos ->> prueba.id('ty')::text = 'HY4008718R' from cotizacion_detalle(prueba.id('cot')) where referencia = '92102-D0000'),
                 'Con «costos» el detalle trae el último costo y los códigos de cada proveedor');
select prueba.falla(format($q$select cotizacion_respuesta_cargar(%s, %s, '[{"referencia": "92102-D0000", "precio": "abc"}]')$q$, prueba.id('cot'), prueba.id('kpr')),
                    'no es un número', 'Un precio que no es número se rechaza (todo o nada)');
select prueba.ok((select precio = 1500 from cotizacion_respuestas where proveedor_id = prueba.id('kpr')), 'Lo rechazado no borra la respuesta anterior');

-- ══ QUITAR, CERRAR Y OTRA LISTA ══
select cotizar_quitar(prueba.id('l3'));
select prueba.ok((select count(*) = 2 from cotizacion_lineas where cotizacion_id = prueba.id('cot')), 'Quitar una pieza de la lista');
select cotizacion_cerrar(prueba.id('cot'));
select prueba.falla(format('select cotizar_cambiar(%s, 1)', (select min(id) from cotizacion_lineas where cotizacion_id = prueba.id('cot'))), 'cerrada',
                    'Una cotización cerrada no se cambia');
select prueba.ok((select (r ->> 'numero')::int = 2 from cotizar_agregar(prueba.pz('04711-T5R-A90ZZ'), 5) r), 'Lo próximo que se agrega empieza la cotización 2');

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from cotizaciones) + (select count(*) from cotizacion_lineas) + (select count(*) from cotizacion_respuestas)
                 + (select count(*) from piezas_proveedor) = 0, 'Otra empresa no ve cotizaciones, respuestas ni códigos');
select prueba.falla(format('select cotizar_agregar(%s, 1)', prueba.pz('92102-D0000')), 'no existe', 'Otra empresa no cotiza piezas ajenas');
select prueba.falla(format('select cotizacion_detalle(%s)', prueba.id('cot')), 'no existe', 'Otra empresa no ve el detalle');
select prueba.como(null);
