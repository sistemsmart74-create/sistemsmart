-- ════════════════════════════════════════════════════════════════════════════
-- Ajustes de inventario y Finanzas (0009). Transacción + ROLLBACK.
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
create function prueba.ex(p_ref text) returns int language sql stable as $$ select existencia from piezas where referencia = p_ref $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'almacen@a'), ('aaaaaaaa-0000-0000-0000-000000000004', 'caja@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{clientes,conduces,facturar}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Almacén', 'alma', false, '{entradas,ajustar_inventario}'),
  ('aaaaaaaa-0000-0000-0000-000000000004', prueba.id('empA'), 'Caja', 'caja', false, '{cobros,gastos}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Datos: 3 piezas con existencia 10 y costo; 2 clientes (uno con crédito)
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad) values ('BUMPER', 'B-1-G', 'genuina'), ('BUMPER', 'B-1-R', 'reemplazo'), ('FARO', 'F-1-R', 'reemplazo');
select entrada_registrar(jsonb_agg(jsonb_build_object('pieza_id', id, 'cantidad', 10, 'costo', 100, 'margen', 100)))
  from piezas;
insert into clientes (nombre, credito_limite, credito_dias) values ('Taller Uno', 1000, 30);
insert into clientes (nombre) values ('Contado Dos');
select prueba.guarda('cli1', id) from clientes where codigo = 1;
select prueba.guarda('cli2', id) from clientes where codigo = 2;

-- ══ AJUSTES ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select ajuste_registrar('salida', 'Se rompió en el almacén', '[{"pieza_id": 1, "cantidad": -1}]')$$,
                    'No tiene permiso', 'Ventas no ajusta el inventario');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format($$select ajuste_registrar('salida', 'roto', '[{"pieza_id": %s, "cantidad": -1}]')$$, (select id from piezas where referencia = 'B-1-G')),
                    'justificación', 'El ajuste exige justificación');
select prueba.falla(format($$select ajuste_registrar('cruce', 'Estaban cruzadas en el tramo', '[{"pieza_id": %s, "cantidad": -2}, {"pieza_id": %s, "cantidad": 1}]')$$,
                    (select id from piezas where referencia = 'B-1-G'), (select id from piezas where referencia = 'B-1-R')),
                    'mismas unidades', 'Cruce: deben salir y entrar las mismas unidades');
select prueba.falla(format($$select ajuste_registrar('cruce', 'Estaban cruzadas en el tramo', '[{"pieza_id": %s, "cantidad": -2}]')$$,
                    (select id from piezas where referencia = 'B-1-G')), 'las dos', 'Cruce: hace falta la que sale y la que entra');
select prueba.guarda('aj1', (ajuste_registrar('cruce', 'Estaban cruzadas: la genuina era reemplazo',
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-G'), 'cantidad', -2),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-R'), 'cantidad', 2))) ->> 'id')::bigint);
select prueba.ok(prueba.ex('B-1-G') = 8 and prueba.ex('B-1-R') = 12, 'Cruce: sale 2 de una y entran 2 de la otra');
select prueba.ok((select string_agg(tipo || ':' || d_existencia, ',' order by d_existencia) from movimientos where ajuste_id = prueba.id('aj1')) = 'cruce:-2,cruce:2',
                 'El kardex guarda el cruce con el número del ajuste');
select prueba.ok((select numero = 1 and tipo = 'cruce' and lineas = 2 and salen = 2 and entran = 2 and creado_nombre = 'Almacén' from vista_ajustes where id = prueba.id('aj1')),
                 'El ajuste queda registrado: número, tipo, quién y unidades');
select prueba.ok((select string_agg(antes || '>' || despues, ',' order by cantidad) from ajuste_lineas where ajuste_id = prueba.id('aj1')) = '10>8,10>12',
                 'Cada línea guarda cuánto había y cuánto quedó');
select prueba.falla(format($$select ajuste_registrar('salida', 'Se rompió al bajarlo', '[{"pieza_id": %s, "cantidad": 1}]')$$, (select id from piezas where referencia = 'F-1-R')),
                    'salen', 'En una salida directa las cantidades salen');
select ajuste_registrar('salida', 'Se rompió al bajarlo del tramo', jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'F-1-R'), 'cantidad', -3)));
select prueba.ok(prueba.ex('F-1-R') = 7 and (select tipo from movimientos where pieza_id = (select id from piezas where referencia = 'F-1-R') order by id desc limit 1) = 'salida_directa',
                 'Salida directa: baja la existencia y queda como «salida directa» en el kardex');
select prueba.falla(format($$select ajuste_registrar('salida', 'Pérdida en el almacén grande', '[{"pieza_id": %s, "cantidad": -50}]')$$, (select id from piezas where referencia = 'F-1-R')),
                    'disponible', 'No se saca más de lo que hay');
select ajuste_registrar('conteo', 'Conteo físico de fin de mes', jsonb_build_array(
  jsonb_build_object('pieza_id', (select id from piezas where referencia = 'F-1-R'), 'contado', 9),
  jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-R'), 'contado', 12)));
select prueba.ok(prueba.ex('F-1-R') = 9 and (select lineas from vista_ajustes order by numero desc limit 1) = 1,
                 'Conteo: deja lo contado y solo registra las que cambian');
select prueba.ok((select count(*) from vista_movimientos where ajuste_numero is not null and referencia is not null) = 4,
                 'La vista de movimientos trae referencia y número de ajuste');

-- ══ CRÉDITO DEL CLIENTE ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('update clientes set credito_limite = 99999 where id = %s', prueba.id('cli2')), 'crédito', 'Ventas no da crédito');
insert into clientes (nombre) values ('Nuevo de ventas');
select prueba.ok((select credito_limite = 0 and credito_dias = 30 from clientes where nombre = 'NUEVO DE VENTAS'), 'Ventas crea clientes sin crédito');

-- ══ FACTURAR: CONTADO Y CRÉDITO ══
select prueba.guarda('c1', (conduce_crear(prueba.id('cli2'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-G'), 'cantidad', 1))) ->> 'id')::bigint);
select prueba.falla(format($$select conduce_facturar(%s, 'credito')$$, prueba.id('c1')), 'no tiene crédito', 'Sin crédito aprobado no se factura a crédito');
select prueba.guarda('f1', (conduce_facturar(prueba.id('c1'), 'contado', 'transferencia', null, 'TRF-123') ->> 'id')::bigint);
select prueba.ok((select estado_pago = 'pagada' and saldo = 0 and condicion = 'contado' from vista_facturas where id = prueba.id('f1')),
                 'Contado: la factura queda pagada');
select prueba.ok((select metodo = 'transferencia' and referencia = 'TRF-123' and monto = 200 and factura_id = prueba.id('f1') from pagos),
                 'Contado: se crea el recibo con el método y la referencia');
select prueba.ok((select count(*) from cuentas) = 1 and (select nombre from cuentas) = 'Caja general', 'Si no hay cuentas, se crea «Caja general»');
select prueba.como(null);
select prueba.ok((select costo from factura_costos fc join factura_lineas fl on fl.id = fc.linea_id where fl.factura_id = prueba.id('f1')) = 100,
                 'La factura guarda el costo de lo vendido');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) from factura_costos) = 0, 'Ventas sin «costos» no ve el costo de lo vendido');

select prueba.guarda('c2', (conduce_crear(prueba.id('cli1'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-R'), 'cantidad', 3))) ->> 'id')::bigint);
select prueba.guarda('f2', (conduce_facturar(prueba.id('c2'), 'credito') ->> 'id')::bigint);
select prueba.ok((select estado_pago = 'pendiente' and saldo = 600 and vence = (now() at time zone 'America/Santo_Domingo')::date + 30 from vista_facturas where id = prueba.id('f2')),
                 'Crédito: queda pendiente y vence a los días del cliente');
select prueba.guarda('c3', (conduce_crear(prueba.id('cli1'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'B-1-R'), 'cantidad', 3))) ->> 'id')::bigint);
select prueba.falla(format($$select conduce_facturar(%s, 'credito')$$, prueba.id('c3')), 'límite de crédito', 'No se pasa el límite de crédito');

-- ══ COBROS ══
select prueba.falla(format('select pago_registrar(%s, 100)', prueba.id('cli1')), 'No tiene permiso', 'Ventas no registra cobros');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.guarda('p1', (pago_registrar(prueba.id('cli1'), 250, 'efectivo') ->> 'id')::bigint);
select prueba.ok((select saldo = 350 and estado_pago = 'pendiente' from vista_facturas where id = prueba.id('f2')), 'Abono: baja el saldo de la factura');
select prueba.ok((select numero from pagos where id = prueba.id('p1')) = 2, 'Los recibos llevan número consecutivo');
select prueba.ok((select saldo = 350 and a_favor = 0 and facturas = 1 from vista_cxc where cliente_id = prueba.id('cli1')), 'Cuentas por cobrar: saldo del cliente');
select prueba.falla(format($$select pago_registrar(%s, 500, 'efectivo', null, null, null, '[{"factura_id": %s, "monto": 400}]')$$, prueba.id('cli1'), prueba.id('f2')),
                    'pasa su saldo', 'Un abono no pasa el saldo de la factura');
select pago_registrar(prueba.id('cli1'), 500, 'cheque');
select prueba.ok((select estado_pago from vista_facturas where id = prueba.id('f2')) = 'pagada' and (select a_favor from vista_cxc where cliente_id = prueba.id('cli1')) = 150,
                 'Pago de más: salda la factura y lo demás queda a favor (adelanto)');
select pago_anular(prueba.id('p1'), 'Billete falso');
select prueba.ok((select saldo from vista_facturas where id = prueba.id('f2')) = 100 and (select a_favor from vista_cxc where cliente_id = prueba.id('cli1')) = 0,
                 'Anular un recibo: la factura vuelve a deber y se reaplica lo que había');
select prueba.ok((select count(*) from vista_cxc where saldo > 0) = 1, 'Solo debe un cliente');

-- Adelanto que paga la próxima factura
select pago_registrar(prueba.id('cli2'), 300, 'efectivo');
select prueba.ok((select a_favor from vista_cxc where cliente_id = prueba.id('cli2')) = 300, 'Adelanto: queda a favor del cliente');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c4', (conduce_crear(prueba.id('cli2'), jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = 'F-1-R'), 'cantidad', 2))) ->> 'id')::bigint);
select prueba.guarda('f4', (conduce_facturar(prueba.id('c4')) ->> 'id')::bigint);
select prueba.ok((select estado_pago from vista_facturas where id = prueba.id('f4')) = 'pagada'
             and (select a_favor from vista_cxc where cliente_id = prueba.id('cli2')) = 0
             and (select count(*) from pagos where factura_id = prueba.id('f4')) = 1,
                 'Lo que tenía a favor paga primero; el resto se cobra de contado');

-- Factura vencida
select prueba.como(null);
update facturas set vence = vence - 45 where id = prueba.id('f2');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.ok((select estado_pago = 'vencida' and dias_vencida = 15 from vista_facturas where id = prueba.id('f2')), 'Factura vencida: estado y días de atraso');
select prueba.ok((select vencido = 100 and facturas_vencidas = 1 and d1_30 = 100 from vista_cxc where cliente_id = prueba.id('cli1')), 'Antigüedad del saldo vencido');

-- Anular una factura pagada: lo cobrado queda a favor
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select factura_anular(prueba.id('f1'), 'Devolvió la pieza');
select prueba.ok((select a_favor from vista_cxc where cliente_id = prueba.id('cli2')) = 200 and (select estado_pago from vista_facturas where id = prueba.id('f1')) = 'anulada',
                 'Factura anulada: lo cobrado queda a favor del cliente');

-- ══ GASTOS Y CUENTAS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select gasto_registrar('Luz', 'Factura de luz', 1000)$$, 'No tiene permiso', 'Ventas no registra gastos');
select prueba.ok((select count(*) from gastos) = 0, 'Ventas no ve los gastos');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla($$select gasto_registrar('Luz', 'Factura de luz', 0)$$, 'mayor que cero', 'El gasto debe tener monto');
select prueba.guarda('g1', (gasto_registrar('Electricidad', 'Factura de luz de noviembre', 1000) ->> 'id')::bigint);
select prueba.falla($$insert into cuentas (nombre) values ('Banco X')$$, 'security', 'Caja no crea cuentas (permiso finanzas)');
select prueba.falla($$select finanzas_resumen(current_date, current_date)$$, 'No tiene permiso', 'Caja no ve los reportes');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into cuentas (nombre, tipo, saldo_inicial) values ('Banco Popular', 'banco', 5000);
select cuenta_transferir((select id from cuentas where nombre = 'Caja general'), (select id from cuentas where nombre = 'Banco Popular'), 300, 'Depósito');
-- Caja: cobros 200 (f1) + 500 + 300 (adelanto) + 80 (resto f4; 250 anulado) − gasto 1000 − 300 transferido
select prueba.ok((select saldo from vista_cuentas where nombre = 'Caja general') = (200 + 500 + 300 + (select monto from pagos where factura_id = prueba.id('f4')) - 1000 - 300),
                 'Saldo de la caja: cobros − gastos − transferencias (sin lo anulado)', (select saldo::text from vista_cuentas where nombre = 'Caja general'));
select prueba.ok((select saldo from vista_cuentas where nombre = 'Banco Popular') = 5300, 'Saldo del banco: inicial + transferencia');
select gasto_anular(prueba.id('g1'), 'Se registró dos veces');
select prueba.ok((select count(*) from vista_cuenta_movimientos where tipo = 'gasto') = 0, 'Un gasto anulado no cuenta');
select gasto_registrar('Alquiler', 'Local de diciembre', 2000, (select id from cuentas where nombre = 'Banco Popular'), 'transferencia');

-- ══ RESUMEN ══
select prueba.ok((select (r ->> 'ventas')::numeric = 600 + (select total from facturas where id = prueba.id('f4'))
                     and (r ->> 'gastos')::numeric = 2000 and (r ->> 'por_cobrar')::numeric = 100 and (r ->> 'facturas_vencidas')::int = 1
                     and (r ->> 'costo_ventas')::numeric = 500 and r ? 'utilidad_bruta'
                  from finanzas_resumen((now() at time zone 'America/Santo_Domingo')::date, (now() at time zone 'America/Santo_Domingo')::date) r),
                 'Resumen: ventas (sin anuladas), gastos, por cobrar, vencidas, costo y utilidad');

-- ══ OTRA EMPRESA ══
select prueba.guarda('pz', (select id from piezas order by id limit 1));
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from pagos) + (select count(*) from gastos) + (select count(*) from cuentas) + (select count(*) from ajustes)
                 + (select count(*) from vista_cxc) + (select count(*) from vista_facturas) = 0, 'Otra empresa no ve cobros, gastos, cuentas, ajustes ni cuentas por cobrar');
select prueba.falla(format('select pago_registrar(%s, 100)', prueba.id('cli1')), 'cartera', 'Otra empresa no cobra a un cliente ajeno');
select prueba.falla(format($$select ajuste_registrar('salida', 'Intento desde otra empresa', '[{"pieza_id": %s, "cantidad": -1}]')$$, prueba.id('pz')),
                    'no existe', 'Otra empresa no ajusta piezas ajenas');
select prueba.como(null);
