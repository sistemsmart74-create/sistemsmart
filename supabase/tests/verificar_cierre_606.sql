-- ════════════════════════════════════════════════════════════════════════════
-- 0024: conciliación por lote (con caja chica), Formato 606 y cierre de caja diario. Transacción + ROLLBACK.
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
grant execute on all functions in schema prueba to authenticated;
create function prueba.fila606(r jsonb, p_lista text, p_origen text, p_id bigint) returns jsonb language sql as $$
  select x from jsonb_array_elements(r -> p_lista) x where x ->> 'origen' = p_origen and (x ->> 'id')::bigint = p_id
$$;
grant execute on function prueba.fila606(jsonb, text, text, bigint) to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'caja@a'), ('aaaaaaaa-0000-0000-0000-000000000004', 'fin@a'),
  ('aaaaaaaa-0000-0000-0000-000000000005', 'alma@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{clientes,conduces,facturar}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Caja', 'caja', false, '{cobros,gastos}'),
  ('aaaaaaaa-0000-0000-0000-000000000004', prueba.id('empA'), 'Finanzas', 'fin', false, '{finanzas}'),
  ('aaaaaaaa-0000-0000-0000-000000000005', prueba.id('empA'), 'Almacén', 'alma', false, '{entradas}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Datos: banco con 100,000; proveedor con RNC; compra con NCF en el documento; clientes.
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('banco', (cuenta_crear('Banco Popular', 'banco', '123', 100000) ->> 'id')::bigint);
insert into proveedores (nombre, rnc) values ('Suplidor SRL', '131-00000-1');
insert into piezas (nombre, referencia, calidad) values ('BUMPER', 'B-1-G', 'genuina'), ('FARO', 'F-1-R', 'reemplazo');
select prueba.guarda('compra', (entrada_registrar(
  (select jsonb_agg(jsonb_build_object('pieza_id', id, 'cantidad', 10, 'costo', 100, 'margen', 100)) from piezas),
  (select id from proveedores where nombre = 'Suplidor SRL'), 'B0100000123') ->> 'id')::bigint);
insert into clientes (nombre, credito_limite, credito_dias) values ('Taller Uno', 100000, 30);
insert into clientes (nombre) values ('Contado Dos');
select prueba.guarda('cli1', id) from clientes where codigo = 1;
select prueba.guarda('cli2', id) from clientes where codigo = 2;

-- ══ CONCILIACIÓN ══
select prueba.guarda('cc', (caja_chica_abrir(1000) ->> 'id')::bigint);
select caja_chica_egreso(prueba.id('cc'), 'Suministros', 'Papel', 300);
select caja_chica_reponer(prueba.id('cc'), null, 'transferencia', prueba.id('banco'));
select prueba.ok((select count(*) = 1 and min(monto) = -300 from vista_cuenta_movimientos
                   where cuenta_id = prueba.id('banco') and tipo = 'caja_chica'),
                 'La reposición de caja chica pagada desde el banco sale en los movimientos del banco');
select prueba.ok((select saldo = 99700 from vista_cuentas where id = prueba.id('banco')),
                 'El saldo del banco descuenta la reposición', (select saldo::text from vista_cuentas where id = prueba.id('banco')));
select prueba.guarda('alq', (gasto_registrar('Alquiler', 'Alquiler del local', 25000, prueba.id('banco'), 'transferencia') ->> 'id')::bigint);

select prueba.guarda('conc', (conciliacion_iniciar(prueba.id('banco'), current_date - 1, current_date, 70000) ->> 'id')::bigint);
select prueba.ok((select count(*) = 2 and bool_or(documento_numero like 'CC-%') from conciliaciones_items where conciliacion_id = prueba.id('conc')),
                 'La conciliación trae el gasto y la reposición de caja chica',
                 (select string_agg(documento_numero || ' ' || monto, ', ') from conciliaciones_items where conciliacion_id = prueba.id('conc')));
select prueba.ok((select (r ->> 'saldo_anterior')::numeric = 100000 and (r ->> 'saldo_sistema')::numeric = 74700
                    from conciliacion_iniciar(prueba.id('banco'), current_date - 1, current_date, 70000) r),
                 'Devuelve el saldo al empezar el período (100,000) y el del sistema (74,700)');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.ok(conciliacion_marcar_varios((select array_agg(id) from conciliaciones_items where conciliacion_id = prueba.id('conc')), 'aclarado') = 2,
                 'Marcar varios: devuelve cuántas marcó');
select prueba.ok((select bool_and(estado = 'aclarado' and aclarado_por is not null) from conciliaciones_items where conciliacion_id = prueba.id('conc')),
                 'Marcar varios: aclara el grupo seleccionado de una vez');
select conciliacion_marcar_varios((select array_agg(id) from conciliaciones_items where conciliacion_id = prueba.id('conc')), 'pendiente');
select prueba.ok((select bool_and(estado = 'pendiente' and aclarado_en is null) from conciliaciones_items where conciliacion_id = prueba.id('conc')),
                 'Marcar varios: vuelve el grupo a pendiente');
select prueba.falla('select conciliacion_marcar_varios(array[]::bigint[], ''aclarado'')', 'al menos un', 'Sin selección no marca nada');
select prueba.falla(format('select conciliacion_marcar_varios(%L::bigint[], ''raro'')', (select array_agg(id) from conciliaciones_items where conciliacion_id = prueba.id('conc'))),
                    'inválido', 'Estado no válido');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select conciliacion_marcar_varios(%L::bigint[])', (select array_agg(id) from conciliaciones_items where conciliacion_id = prueba.id('conc'))),
                    'permiso', 'Sin permiso de finanzas no marca');
select prueba.como(null);
select prueba.guarda('it1', min(id)) from conciliaciones_items where conciliacion_id = prueba.id('conc');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.falla(format('select conciliacion_marcar_varios(array[%s]::bigint[])', prueba.id('it1')),
                    'no existe', 'Otra empresa no marca líneas ajenas');

-- ══ 606 ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select gasto_registrar(%L, %L, 1180, %s, %L, null, null, null, %L, %L)', 'Electricidad', 'Luz', prueba.id('banco'), 'transferencia', '101000001', 'B01-123'),
                    'NCF no es válido', 'NCF con formato malo no se acepta');
select prueba.falla(format('select gasto_registrar(%L, %L, 1180, %s, %L, null, null, null, %L, %L)', 'Electricidad', 'Luz', prueba.id('banco'), 'transferencia', '1234', 'B0100000001'),
                    '9 dígitos', 'RNC con largo malo no se acepta');
select prueba.falla(format('select gasto_registrar(%L, %L, 1180, %s, %L, null, null, null, %L, %L, %L, 2000)', 'Electricidad', 'Luz', prueba.id('banco'), 'transferencia', '101000001', 'B0100000001', '02'),
                    'ITBIS', 'El ITBIS no pasa del monto');
select prueba.guarda('luz', (gasto_registrar('Electricidad', 'Luz de noviembre', 1180, prueba.id('banco'), 'transferencia', null, 'Edesur', null,
                                             '101-00000-1', 'b01 0000 0001', null, 180) ->> 'id')::bigint);
select prueba.ok((select rnc = '101000001' and ncf = 'B0100000001' and tipo_gasto = '02' and itbis = 180 from gastos where id = prueba.id('luz')),
                 'El gasto guarda RNC y NCF limpios, el tipo propuesto por la categoría y el ITBIS');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
create temp table r606 as select dgii_606(to_char(current_date, 'YYYYMM')) as r;
grant select on r606 to authenticated;
select prueba.ok((select (x ->> 'total')::numeric = 1000 and (x ->> 'itbis')::numeric = 180 and (x ->> 'servicios')::numeric = 1000 and x ->> 'forma_pago' = '02'
                         and x ->> 'tipo_id' = '1' and x ->> 'fecha' = to_char(current_date, 'YYYYMMDD')
                    from r606, prueba.fila606(r, 'filas', 'gasto', prueba.id('luz')) x),
                 '606: el gasto con NCF y RNC va al archivo (monto sin ITBIS, servicios, forma de pago 02)',
                 (select prueba.fila606(r, 'filas', 'gasto', prueba.id('luz'))::text from r606));
select prueba.ok((select x ->> 'falta' = 'Sin NCF' and x ->> 'tipo' = '03' from r606, prueba.fila606(r, 'pendientes', 'gasto', prueba.id('alq')) x),
                 '606: el gasto sin NCF sale aparte (pendiente) con su tipo propuesto (alquiler = 03)');
select prueba.ok((select x ->> 'ncf' = 'B0100000123' and x ->> 'rnc' = '131000001' and (x ->> 'bienes')::numeric = 2000 and x ->> 'forma_pago' = '04'
                    from r606, prueba.fila606(r, 'filas', 'compra', prueba.id('compra')) x),
                 '606: la compra recibida toma el NCF del documento y el RNC del proveedor; sin pagar = crédito (04)',
                 (select prueba.fila606(r, 'filas', 'compra', prueba.id('compra'))::text from r606));

select prueba.falla(format($$select fiscal_606_editar('gasto', %s, '{"ncf": "B0100000002"}', 'corrige')$$, prueba.id('alq')),
                    'Solo el administrador', 'Solo el administrador corrige el 606');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format($$select fiscal_606_editar('gasto', %s, '{"ncf": "B0100000002"}', '')$$, prueba.id('alq')), 'motivo', 'Corregir pide motivo');
select prueba.falla(format($$select fiscal_606_editar('gasto', %s, '{"ncf": "X1"}', 'corrige')$$, prueba.id('alq')), 'NCF no es válido', 'Corregir valida el NCF');
select fiscal_606_editar('gasto', prueba.id('alq'), '{"ncf": "B0100000002", "rnc": "001-1234567-8", "nombre": "Inmobiliaria X"}', 'Faltaba la factura del alquiler');
select prueba.ok((select x ->> 'ncf' = 'B0100000002' and x ->> 'tipo_id' = '2' and x ->> 'nombre' = 'Inmobiliaria X'
                    from prueba.fila606(dgii_606(to_char(current_date, 'YYYYMM')), 'filas', 'gasto', prueba.id('alq')) x),
                 'Corregido, el gasto pasa al archivo del 606');
select prueba.ok((select count(*) = 1 and min(motivo) = 'Faltaba la factura del alquiler' and min(antes ->> 'ncf') is null
                    from fiscal_606_cambios where doc_id = prueba.id('alq')),
                 'La corrección queda en la bitácora con lo de antes y el motivo');
select prueba.falla(format($$select fiscal_606_editar('gasto', %s, '{"ncf": "B0100000002"}', 'otra vez')$$, prueba.id('alq')), 'No cambió', 'Sin cambios no guarda');
select fiscal_606_editar('compra', prueba.id('compra'), '{"itbis": 360, "tipo": "09"}', 'ITBIS de la factura del suplidor');
select prueba.ok((select (x ->> 'itbis')::numeric = 360 from prueba.fila606(dgii_606(to_char(current_date, 'YYYYMM')), 'filas', 'compra', prueba.id('compra')) x),
                 'El administrador corrige el ITBIS de la compra');
-- Contabilidad: el asiento del gasto separa el ITBIS; corregir el ITBIS deja su asiento; anular reversa todo.
set constraints all immediate;
select prueba.como(null);
create function prueba.mov(p_origen text, p_clave text, p_doc bigint) returns numeric language sql as $$
  select coalesce(sum(l.debe - l.haber), 0) from asiento_lineas l join asientos a on a.id = l.asiento_id
    join cuentas_contables c on c.id = l.cuenta_id
   where a.origen = p_origen and a.origen_id = p_doc and coalesce(c.clave_sistema, '') like p_clave
$$;
grant execute on function prueba.mov(text, text, bigint) to authenticated;
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok(prueba.mov('gasto', 'itbis_compras', prueba.id('luz')) = 180 and prueba.mov('gasto', 'gasto:%', prueba.id('luz')) = 1000
                 and (select sum(l.debe) = sum(l.haber) and sum(l.haber) = 1180 from asiento_lineas l join asientos a on a.id = l.asiento_id
                       where a.origen = 'gasto' and a.origen_id = prueba.id('luz')),
                 'Asiento del gasto: Dr. gasto 1,000 + Dr. ITBIS pagado 180 / Cr. banco 1,180',
                 prueba.mov('gasto', 'itbis_compras', prueba.id('luz'))::text || ' / ' || prueba.mov('gasto', 'gasto:%', prueba.id('luz'))::text);
select prueba.ok(prueba.mov('gasto', 'itbis_compras', prueba.id('alq')) = 0 and (select count(*) = 0 from asientos where origen = 'gasto_itbis'),
                 'Gasto sin ITBIS: todo al gasto; corregir solo el NCF no hace asiento');
select fiscal_606_editar('gasto', prueba.id('luz'), '{"itbis": 200}', 'El ITBIS de la factura era 200');
set constraints all immediate;
select prueba.ok((select sum(l.debe - l.haber) filter (where c.clave_sistema = 'itbis_compras') = 20
                     and sum(l.debe - l.haber) filter (where c.clave_sistema like 'gasto:%') = -20
                    from asiento_lineas l join asientos a on a.id = l.asiento_id join cuentas_contables c on c.id = l.cuenta_id
                   where a.origen = 'gasto_itbis'),
                 'Corregir el ITBIS de un gasto asentado hace el asiento por la diferencia (Dr. ITBIS 20 / Cr. gasto 20)');
select gasto_anular(prueba.id('luz'), 'Factura duplicada');
set constraints all immediate;
select prueba.ok((select coalesce(sum(l.debe - l.haber), 0) = 0 from asiento_lineas l join asientos a on a.id = l.asiento_id
                    join cuentas_contables c on c.id = l.cuenta_id
                   where c.clave_sistema = 'itbis_compras' and ((a.origen = 'gasto' and a.origen_id = prueba.id('luz')) or a.origen = 'gasto_itbis')),
                 'Anular el gasto reversa su asiento y la corrección del ITBIS');
select prueba.ok((select count(*) = 0 from (select a.id from asientos a join asiento_lineas l on l.asiento_id = a.id
                    group by a.id having sum(l.debe) <> sum(l.haber)) x),
                 'Todos los asientos cuadran');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select dgii_606(to_char(current_date, 'YYYYMM'))$$, 'permiso', 'Ventas no ve el 606');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select jsonb_array_length(r -> 'filas') = 0 and jsonb_array_length(r -> 'pendientes') = 0 from dgii_606(to_char(current_date, 'YYYYMM')) r),
                 'Otra empresa no ve el 606 ajeno');
select prueba.falla(format($$select fiscal_606_editar('gasto', %s, '{"ncf": "B0100000009"}', 'ajeno')$$, prueba.id('alq')), 'no existe', 'Otra empresa no corrige gastos ajenos');

-- ══ CUADRE Y CIERRE DE CAJA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('f1', (conduce_facturar((conduce_crear(prueba.id('cli2'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-G'), 'cantidad', 1))) ->> 'id')::bigint,
                                             'contado', 'efectivo') ->> 'id')::bigint);
select prueba.guarda('f2', (conduce_facturar((conduce_crear(prueba.id('cli2'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'F-1-R'), 'cantidad', 2))) ->> 'id')::bigint,
                                             'contado', 'tarjeta', prueba.id('banco')) ->> 'id')::bigint);
select prueba.guarda('f3', (conduce_facturar((conduce_crear(prueba.id('cli1'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'F-1-R'), 'cantidad', 1))) ->> 'id')::bigint,
                                             'credito') ->> 'id')::bigint);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select pago_registrar(prueba.id('cli1'), 50, 'transferencia', prueba.id('banco'), 'TRF-9');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
create temp table cua as select caja_cuadre(current_date) as r;
grant select on cua to authenticated;
select prueba.ok((select (r -> 'ventas' ->> 'cantidad')::int = 3
                     and (r -> 'ventas' ->> 'contado')::numeric = (select sum(total) from facturas where id in (prueba.id('f1'), prueba.id('f2')))
                     and (r -> 'ventas' ->> 'credito')::numeric = (select total from facturas where id = prueba.id('f3'))
                     and (r -> 'ventas' ->> 'credito_n')::int = 1 from cua),
                 'Cuadre: ventas del día separadas en contado y crédito', (select (r -> 'ventas')::text from cua));
select prueba.ok((select (r -> 'formas' ->> 'efectivo')::numeric = (select total from facturas where id = prueba.id('f1'))
                     and (r -> 'formas' ->> 'tarjeta')::numeric = (select total from facturas where id = prueba.id('f2'))
                     and (r -> 'formas' ->> 'transferencia')::numeric = 50
                     and (r -> 'formas' ->> 'notas_credito')::numeric = 0 from cua),
                 'Cuadre: lo esperado por forma de pago (efectivo, transferencia, tarjeta, notas de crédito)', (select (r -> 'formas')::text from cua));
select prueba.ok((select (r -> 'cobrado' ->> 'abonos')::numeric = 50
                     and (r -> 'cobrado' ->> 'ventas_hoy')::numeric = (select sum(total) from facturas where id in (prueba.id('f1'), prueba.id('f2'))) from cua),
                 'Cuadre: separa lo cobrado de las ventas de hoy y los abonos a cuentas por cobrar');

select prueba.falla($$select caja_cerrar(current_date + 1, '{}')$$, 'no ha llegado', 'No se cierra un día futuro');
select prueba.falla($$select caja_cerrar(current_date, '{"efectivo": -5}')$$, 'negativo', 'Lo contado no es negativo');
select prueba.guarda('cierre', (caja_cerrar(current_date, jsonb_build_object(
  'efectivo', (select total - 10 from facturas where id = prueba.id('f1')), 'transferencia', 50,
  'tarjeta', (select total from facturas where id = prueba.id('f2')), 'notas_credito', 0), 'Faltan 10 pesos') ->> 'id')::bigint);
select prueba.ok((select diferencia = -10 and (contado ->> 'transferencia')::numeric = 50 and sistema ? 'formas'
                    from cierres_caja where id = prueba.id('cierre')),
                 'Cierre: guarda lo esperado, lo contado y la diferencia (falta 10)');
select prueba.ok((select (caja_cuadre(current_date) -> 'cierre' ->> 'id')::bigint = prueba.id('cierre')),
                 'El cuadre del día muestra su cierre');
select prueba.falla($$select caja_cerrar(current_date, '{}')$$, 'ya está cerrada', 'Un solo cierre por día');
select prueba.falla(format('select caja_cierre_anular(%s, %L)', prueba.id('cierre'), 'error'), 'Solo el administrador', 'Solo el administrador anula un cierre');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format('select caja_cierre_anular(%s, %L)', prueba.id('cierre'), ''), 'motivo', 'Anular el cierre pide motivo');
select caja_cierre_anular(prueba.id('cierre'), 'Se contó mal el efectivo');
select prueba.ok((caja_cuadre(current_date) -> 'cierre') = 'null'::jsonb or (caja_cuadre(current_date) -> 'cierre') is null,
                 'Anulado, el día queda sin cierre');
select prueba.ok((caja_cerrar(current_date, '{"efectivo": 0}') ->> 'id') is not null, 'Y se puede cerrar otra vez');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000005');
select prueba.falla($$select caja_cuadre(current_date)$$, 'permiso', 'Almacén no ve el cuadre de caja');
select prueba.falla($$select caja_cerrar(current_date, '{}')$$, 'permiso', 'Almacén no cierra la caja');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select (r -> 'ventas' ->> 'cantidad')::int = 0 and r -> 'cierre' = 'null'::jsonb or (r -> 'cierre') is null from caja_cuadre(current_date) r)
                 and (select count(*) = 0 from cierres_caja),
                 'Otra empresa no ve las ventas ni los cierres ajenos');
select prueba.como(null);
