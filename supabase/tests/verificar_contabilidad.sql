-- ════════════════════════════════════════════════════════════════════════════
-- Contabilidad (0012): catálogo, asientos automáticos de cada documento, reversos, asientos manuales,
-- cierre de período, balanza, mayor, cuadre y aislamiento entre empresas. Transacción + ROLLBACK.
-- Los asientos automáticos se crean al confirmar: aquí se fuerzan con «set constraints all immediate».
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
create function prueba.conduce(p_cli text, p_ref text, p_cant int) returns bigint language sql as $$
  select (conduce_crear(prueba.id(p_cli), jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz(p_ref), 'cantidad', p_cant))) ->> 'id')::bigint
$$;
-- Saldo (debe − haber) de una cuenta de la empresa A con sus subcuentas (sin RLS).
create function prueba.sd(p_codigo text) returns numeric language sql stable security definer as $$
  select coalesce(sum(l.debe - l.haber), 0) from asiento_lineas l join cuentas_contables c on c.id = l.cuenta_id
   where c.empresa_id = (select id from prueba.v where k = 'empA') and (c.codigo = p_codigo or c.codigo like p_codigo || '.%')
$$;
create function prueba.sdc(p_clave text) returns numeric language sql stable security definer as $$
  select prueba.sd(codigo) from cuentas_contables where empresa_id = (select id from prueba.v where k = 'empA') and clave_sistema = p_clave
$$;
-- Asiento de un documento (null si no hay).
create function prueba.asi(p_origen text, p_id bigint, p_evento text default 'registro') returns asientos language sql stable security definer as $$
  select * from asientos where origen = p_origen and origen_id = p_id and evento = p_evento
$$;
create function prueba.lineas(p_asiento bigint) returns text language sql stable security definer as $$
  select string_agg(c.codigo || ':' || l.debe || '/' || l.haber, ' ' order by l.id)
    from asiento_lineas l join cuentas_contables c on c.id = l.cuenta_id where l.asiento_id = p_asiento
$$;
create function prueba.lin(p_fac text) returns bigint language sql stable security definer as $$
  select min(id) from factura_lineas where factura_id = prueba.id(p_fac) $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'conta@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b'),
  ('ffffffff-0000-0000-0000-000000000001', 'super@plataforma');
insert into plataforma_admins values ('ffffffff-0000-0000-0000-000000000001');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false,
   '{clientes,conduces,facturar,devoluciones,anular_facturas,cobros,gastos,ajustar_inventario}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Contador', 'conta', false, '{contabilidad}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

select prueba.como('ffffffff-0000-0000-0000-000000000001');
select plataforma_opciones(prueba.id('empA'), '{"itbis": true}');

-- ══ CATÁLOGO ══
select prueba.como(null);
select prueba.ok((select count(*) >= 120 from cuentas_contables where empresa_id = prueba.id('empA'))
                 and (select count(*) >= 120 from cuentas_contables where empresa_id = prueba.id('empB')),
                 'Cada empresa nueva recibe su catálogo de cuentas');
select prueba.ok((select count(*) = 0 from cuentas_contables where empresa_id = prueba.id('empA') and nivel > 1 and padre_id is null),
                 'Toda cuenta (menos las raíces) tiene su cuenta madre');
select prueba.ok((select count(*) = 0 from cuentas_contables h join cuentas_contables p on p.id = h.padre_id
                   where h.tipo <> p.tipo or h.empresa_id <> p.empresa_id),
                 'La subcuenta es del mismo tipo y empresa que su madre');
select prueba.ok((select bool_and(exists (select 1 from cuentas_contables c where c.empresa_id = prueba.id('empA') and c.clave_sistema = k))
                    from unnest(array['cxc', 'inventario', 'cxp', 'itbis_ventas', 'ventas', 'devoluciones_ventas', 'costo_ventas',
                                      'mermas', 'sobrantes', 'capital', 'saldos_iniciales', 'grupo_caja', 'grupo_banco']) k),
                 'El catálogo trae las cuentas que usan los asientos automáticos');
select prueba.ok((select naturaleza = 'deudora' from cuentas_contables where empresa_id = prueba.id('empA') and clave_sistema = 'devoluciones_ventas')
                 and (select naturaleza = 'acreedora' from cuentas_contables where empresa_id = prueba.id('empA') and codigo = '1.2.02.04'),
                 'Cuentas de naturaleza contraria: devoluciones en ventas (deudora) y depreciación acumulada (acreedora)');

-- ══ CAJAS Y BANCOS → SUBCUENTAS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into cuentas (nombre, tipo, saldo_inicial) values ('Caja principal', 'caja', 1000);
insert into cuentas (nombre, tipo, numero) values ('Banco Popular', 'banco', '123');
select prueba.guarda('caja', id) from cuentas where nombre = 'Caja principal';
select prueba.guarda('banco', id) from cuentas where nombre = 'Banco Popular';
select prueba.ok((select cc.codigo = '1.1.01.01.01' and cc.nombre = 'Caja principal' from cuentas c join cuentas_contables cc on cc.id = c.contable_id
                   where c.id = prueba.id('caja'))
                 and (select cc.codigo = '1.1.01.02.01' from cuentas c join cuentas_contables cc on cc.id = c.contable_id where c.id = prueba.id('banco')),
                 'Cada caja y banco tiene su subcuenta bajo Efectivo (1.1.01.01.01, 1.1.01.02.01)');
update cuentas set nombre = 'Caja de ventas' where id = prueba.id('caja');
select prueba.ok((select cc.nombre = 'Caja de ventas' from cuentas c join cuentas_contables cc on cc.id = c.contable_id where c.id = prueba.id('caja')),
                 'Cambiar el nombre de la caja cambia el de su cuenta contable');

-- ══ COMPRA ══
insert into piezas (nombre, referencia, calidad) values ('BUMPER', 'B-1-G', 'genuina'), ('FARO', 'F-1-R', 'reemplazo');
select entrada_registrar(jsonb_build_array(
  jsonb_build_object('pieza_id', prueba.pz('B-1-G'), 'cantidad', 50, 'costo', 100, 'margen', 100),
  jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 10, 'costo', 50, 'margen', 100)));
select prueba.guarda('e1', max(id)) from entradas;
insert into clientes (nombre) values ('Consumidor');
insert into clientes (nombre, rnc_cedula, credito_limite, credito_dias) values ('Taller', '130123456', 5000, 30);
select prueba.guarda('cons', id) from clientes where codigo = 1;
select prueba.guarda('tal', id) from clientes where codigo = 2;
select prueba.ok(prueba.asi('compra', prueba.id('e1')) is null, 'El asiento se crea al confirmar, no antes');
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.03.01:5500.00/0.00 2.1.01.01:0.00/5500.00' from prueba.asi('compra', prueba.id('e1'))),
                 'Compra: Dr Inventario / Cr Proveedores (50 × 100 + 10 × 50)', (select prueba.lineas(id) from prueba.asi('compra', prueba.id('e1'))));

-- ══ VENTAS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('f1', (conduce_facturar(prueba.conduce('cons', 'B-1-G', 1), 'contado', 'efectivo', prueba.id('caja')) ->> 'id')::bigint);
select prueba.guarda('f2', (conduce_facturar(prueba.conduce('tal', 'B-1-G', 2), 'credito') ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.02.01:236.00/0.00 4.1.01:0.00/200.00 2.1.02.01:0.00/36.00 5.1.01:100.00/0.00 1.1.03.01:0.00/100.00'
                    from prueba.asi('factura', prueba.id('f1'))),
                 'Factura: Dr Clientes (con ITBIS) / Cr Ventas / Cr ITBIS por pagar; Dr Costo de ventas / Cr Inventario',
                 (select prueba.lineas(id) from prueba.asi('factura', prueba.id('f1'))));
select prueba.ok((select a.documento = 'F-' || lpad(f.numero::text, 5, '0') and a.concepto ilike 'Venta F-%Consumidor%'
                    from prueba.asi('factura', prueba.id('f1')) a, facturas f where f.id = prueba.id('f1')),
                 'El asiento dice de qué documento viene');
select prueba.ok((select prueba.lineas(a.id) = '1.1.01.01.01:236.00/0.00 1.1.02.01:0.00/236.00'
                    from pagos p, prueba.asi('cobro', p.id) a where p.factura_id = prueba.id('f1')),
                 'Cobro de contado: Dr la caja elegida / Cr Clientes');
select prueba.ok(prueba.sdc('cxc') = 472, 'Clientes queda con la factura a crédito (472)', prueba.sdc('cxc')::text);

select prueba.guarda('p1', (pago_registrar(prueba.id('tal'), 100, 'transferencia', prueba.id('banco')) ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.01.02.01:100.00/0.00 1.1.02.01:0.00/100.00' from prueba.asi('cobro', prueba.id('p1'))),
                 'Cobro a crédito al banco: Dr Banco / Cr Clientes');
select pago_anular(prueba.id('p1'), 'Transferencia rebotada');
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.01.02.01:0.00/100.00 1.1.02.01:100.00/0.00' from prueba.asi('cobro', prueba.id('p1'), 'anulacion')),
                 'Cobro anulado: asiento de reverso');
select prueba.ok((select reversado_por = (prueba.asi('cobro', prueba.id('p1'), 'anulacion')).id from prueba.asi('cobro', prueba.id('p1'))),
                 'El asiento original queda y sabe quién lo reversó');

-- ══ DEVOLUCIÓN Y NOTA DE CRÉDITO ══
select prueba.guarda('d1', (devolucion_registrar(prueba.id('f2'), 'defectuosa', 'Vino rota de fábrica',
  jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('f2'), 'cantidad', 1, 'reingresa', true))) ->> 'id')::bigint);
select prueba.guarda('nc1', (nota_credito_registrar(prueba.id('d1'), 'a_favor') ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.03.01:100.00/0.00 5.1.01:0.00/100.00' from prueba.asi('devolucion', prueba.id('d1'))),
                 'Devolución que vuelve al inventario: Dr Inventario / Cr Costo de ventas (al costo de la factura)');
select prueba.ok((select prueba.lineas(id) = '4.1.02:200.00/0.00 2.1.02.01:36.00/0.00 1.1.02.01:0.00/236.00' from prueba.asi('nota_credito', prueba.id('nc1'))),
                 'Nota de crédito: Dr Devoluciones en ventas + Dr ITBIS por pagar / Cr Clientes',
                 (select prueba.lineas(id) from prueba.asi('nota_credito', prueba.id('nc1'))));

-- ══ GASTOS ══
select prueba.guarda('g1', (gasto_registrar('Nómina', 'Quincena', 10000, prueba.id('banco'), 'transferencia') ->> 'id')::bigint);
select prueba.guarda('g2', (gasto_registrar('Capacitación', 'Curso de ventas', 500, prueba.id('caja')) ->> 'id')::bigint);
select prueba.guarda('g3', (gasto_registrar('Compras de mercancía', 'Abono a Importadora', 1000, prueba.id('banco'), 'cheque') ->> 'id')::bigint);
select prueba.guarda('g4', (gasto_registrar('Agua', 'Botellones', 300, prueba.id('caja')) ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '6.1.01:10000.00/0.00 1.1.01.02.01:0.00/10000.00' from prueba.asi('gasto', prueba.id('g1'))),
                 'Gasto de nómina: Dr Sueldos y salarios / Cr Banco');
select prueba.ok((select prueba.lineas(id) = '6.2.14:500.00/0.00 1.1.01.01.01:0.00/500.00' from prueba.asi('gasto', prueba.id('g2')))
                 and (select nombre = 'Capacitación' from cuentas_contables where empresa_id = prueba.id('empA') and codigo = '6.2.14'),
                 'Categoría nueva: crea su cuenta bajo Gastos generales (6.2.14)', (select prueba.lineas(id) from prueba.asi('gasto', prueba.id('g2'))));
select prueba.ok((select prueba.lineas(id) = '2.1.01.01:1000.00/0.00 1.1.01.02.01:0.00/1000.00' from prueba.asi('gasto', prueba.id('g3'))),
                 '«Compras de mercancía» es pago a proveedores: Dr Cuentas por pagar / Cr Banco');
select gasto_anular(prueba.id('g4'), 'Se registró dos veces');
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '6.2.03:0.00/300.00 1.1.01.01.01:300.00/0.00' from prueba.asi('gasto', prueba.id('g4'), 'anulacion')),
                 'Gasto anulado: reverso');

-- ══ TRANSFERENCIA Y AJUSTES ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('t1', (cuenta_transferir(prueba.id('caja'), prueba.id('banco'), 100, 'Depósito') ->> 'id')::bigint);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('a1', (ajuste_registrar('entrada', 'Apareció una en el tramo B', jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 1))) ->> 'id')::bigint);
select prueba.guarda('a2', (ajuste_registrar('salida', 'Se rompió en el almacén', jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('B-1-G'), 'cantidad', -1))) ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.01.02.01:100.00/0.00 1.1.01.01.01:0.00/100.00' from prueba.asi('transferencia', prueba.id('t1'))),
                 'Transferencia: Dr cuenta destino / Cr cuenta origen');
select prueba.ok((select prueba.lineas(id) = '1.1.03.01:50.00/0.00 4.2.01:0.00/50.00' from prueba.asi('ajuste', prueba.id('a1')))
                 and (select prueba.lineas(id) = '5.1.02:100.00/0.00 1.1.03.01:0.00/100.00' from prueba.asi('ajuste', prueba.id('a2'))),
                 'Ajustes al costo: sobrante a Otros ingresos, faltante a Mermas');

-- ══ FACTURA ANULADA ══
select prueba.guarda('f3', (conduce_facturar(prueba.conduce('cons', 'F-1-R', 1), 'contado', 'efectivo', prueba.id('caja')) ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select factura_anular(prueba.id('f3'), 'Error de digitación');
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) = '1.1.02.01:0.00/118.00 4.1.01:100.00/0.00 2.1.02.01:18.00/0.00 5.1.01:0.00/50.00 1.1.03.01:50.00/0.00'
                    from prueba.asi('factura', prueba.id('f3'), 'anulacion')),
                 'Factura anulada: reverso de venta, ITBIS y costo', (select prueba.lineas(id) from prueba.asi('factura', prueba.id('f3'), 'anulacion')));

-- ══ LO QUE VE CADA QUIEN ══
select prueba.ok((select count(*) = 0 from asientos), 'Sin el permiso contabilidad no ve el diario');
select prueba.falla($$select contabilidad_balanza(null, current_date)$$, 'No tiene permiso', 'Sin el permiso contabilidad no ve la balanza');
select prueba.falla($$insert into asientos (empresa_id, numero, fecha, concepto, origen) values (1, 999, current_date, 'x', 'manual')$$,
                    'denied', 'El diario no se escribe directo');

-- ══ REPORTES ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok(contabilidad_revisar() = 0, 'Todos los documentos ya tienen su asiento (revisar no crea nada más)');
select prueba.ok((select count(*) = max(numero) and min(numero) = 1 from asientos), 'Asientos numerados sin huecos');
select prueba.ok((select sum(debe) = sum(haber) from asiento_lineas), 'El diario cuadra: débitos = créditos');
select prueba.ok((select sum((x ->> 'debe')::numeric) = sum((x ->> 'haber')::numeric)
                    from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x where (x ->> 'nivel')::int = 1),
                 'Balanza: total débitos = total créditos');
select prueba.ok((select sum((x ->> 'saldo')::numeric) filter (where x ->> 'codigo' in ('1', '5', '6'))
                       = sum((x ->> 'saldo')::numeric) filter (where x ->> 'codigo' in ('2', '3', '4'))
                    from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x),
                 'Ecuación contable: activos + costos + gastos = pasivos + patrimonio + ingresos');
select prueba.ok((select (x ->> 'saldo')::numeric = 4750 + 500 from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x where x ->> 'codigo' = '1.1.03.01'),
                 'Balanza: inventario 5,250', (select x ->> 'saldo' from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x where x ->> 'codigo' = '1.1.03.01'));
select prueba.ok((select (x ->> 'saldo')::numeric = 400 and (x ->> 'debe')::numeric = 200 + 100 and (x ->> 'haber')::numeric = 200 + 400 + 100
                    from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x where x ->> 'codigo' = '4.1'),
                 'Las cuentas madre suman a sus subcuentas (ingresos operacionales netos de devoluciones)',
                 (select x::text from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x where x ->> 'codigo' = '4.1'));
select prueba.ok((select (x ->> 'debe')::numeric = 0 and (x ->> 'anterior')::numeric = (x ->> 'saldo')::numeric and (x ->> 'saldo')::numeric <> 0
                    from jsonb_array_elements(contabilidad_balanza(_hoy() + 1, _hoy() + 1)) x where x ->> 'codigo' = '1'),
                 'Balanza de un período sin movimientos: solo el saldo anterior');
select prueba.ok((select (m ->> 'anterior')::numeric = 0
                         and (m -> 'movimientos' -> -1 ->> 'saldo')::numeric = prueba.sdc('cxc')
                         and jsonb_array_length(m -> 'movimientos') = (select count(*) from asiento_lineas l join cuentas_contables c on c.id = l.cuenta_id where c.clave_sistema = 'cxc')
                    from contabilidad_mayor((select id from cuentas_contables where clave_sistema = 'cxc'), _hoy() - 30, _hoy()) m),
                 'Libro mayor de Clientes: cada movimiento y el saldo corrido termina en el saldo de la cuenta');
select prueba.ok((select bool_and(case when x ->> 'nombre' = 'Caja de ventas' then (x ->> 'diferencia')::numeric = 1000
                                       when x ->> 'nombre' = 'Proveedores locales' then (x ->> 'diferencia')::numeric = 4500   -- la compra de prueba no tiene proveedor
                                       else (x ->> 'diferencia')::numeric = 0 end)
                         and count(*) = 5
                    from jsonb_array_elements(contabilidad_cuadre()) x),
                 'Cuadre: inventario, clientes y banco igual que los módulos; la caja difiere en su saldo inicial (1,000)',
                 (select string_agg(x ->> 'nombre' || '=' || (x ->> 'diferencia'), ', ') from jsonb_array_elements(contabilidad_cuadre()) x));

-- ══ ASIENTOS MANUALES ══
select prueba.guarda('cap', id) from cuentas_contables where clave_sistema = 'capital';
select prueba.guarda('ban', contable_id) from cuentas where id = prueba.id('banco');
select prueba.falla(format($$select asiento_registrar(_hoy(), 'Aporte', '[{"cuenta_id": %s, "debe": 100}, {"cuenta_id": %s, "haber": 90}]')$$,
                    prueba.id('ban'), prueba.id('cap')), 'no cuadra', 'Un asiento que no cuadra no entra');
select prueba.falla(format($$select asiento_registrar(_hoy(), 'Aporte', '[{"cuenta_id": %s, "debe": 100}, {"cuenta_id": %s, "haber": 100}]')$$,
                    (select id from cuentas_contables where codigo = '1.1' and empresa_id = prueba.id('empA')), prueba.id('cap')),
                    'tiene subcuentas', 'Solo cuentas sin subcuentas reciben movimientos');
select prueba.falla(format($$select asiento_registrar(_hoy() + 1, 'Aporte', '[{"cuenta_id": %s, "debe": 100}, {"cuenta_id": %s, "haber": 100}]')$$,
                    prueba.id('ban'), prueba.id('cap')), 'futura', 'Sin fechas futuras');
select prueba.falla(format($$select asiento_registrar(_hoy(), 'Aporte', '[{"cuenta_id": %s, "debe": 100}]')$$, prueba.id('ban')),
                    'dos líneas', 'Al menos dos líneas');
select prueba.falla(format($$select asiento_registrar(_hoy(), 'Aporte', '[{"cuenta_id": %s, "debe": 100, "haber": 100}, {"cuenta_id": %s, "haber": 0}]')$$,
                    prueba.id('ban'), prueba.id('cap')), 'no a los dos', 'Cada línea al debe o al haber');
select prueba.guarda('m1', (asiento_registrar(_hoy(), 'Aporte de capital del socio',
  jsonb_build_array(jsonb_build_object('cuenta_id', prueba.id('ban'), 'debe', 50000, 'detalle', 'Depósito'),
                    jsonb_build_object('cuenta_id', prueba.id('cap'), 'haber', 50000))) ->> 'id')::bigint);
select prueba.ok((select origen = 'manual' and prueba.lineas(id) = '1.1.01.02.01:50000.00/0.00 3.1.01:0.00/50000.00' from asientos where id = prueba.id('m1')),
                 'Asiento manual: aporte de capital');
select prueba.falla(format($$select asiento_anular(%s, 'error')$$, (prueba.asi('factura', prueba.id('f1'))).id), 'anulando el documento',
                    'Un asiento automático no se anula a mano');
select asiento_anular(prueba.id('m1'), 'Era un préstamo, no capital');
select prueba.ok((select r.revierte_id = a.id and prueba.lineas(r.id) = '1.1.01.02.01:0.00/50000.00 3.1.01:50000.00/0.00'
                    from asientos a join asientos r on r.id = a.reversado_por where a.id = prueba.id('m1')),
                 'Anular un asiento manual hace su reverso');
select prueba.falla(format($$select asiento_anular(%s, 'otra vez')$$, prueba.id('m1')), 'ya está anulado', 'No se anula dos veces');
select prueba.guarda('ap', (asiento_registrar(_hoy(), 'Saldos iniciales', jsonb_build_array(
  jsonb_build_object('cuenta_id', (select contable_id from cuentas where id = prueba.id('caja')), 'debe', 1000),
  jsonb_build_object('cuenta_id', (select id from cuentas_contables where clave_sistema = 'saldos_iniciales'), 'haber', 1000)), true) ->> 'id')::bigint);
select prueba.ok((select origen = 'apertura' from asientos where id = prueba.id('ap'))
                 and (select bool_and((x ->> 'diferencia')::numeric = 0) from jsonb_array_elements(contabilidad_cuadre()) x where x ->> 'nombre' <> 'Proveedores locales'),
                 'Con el asiento de apertura la contabilidad cuadra con los módulos');

-- ══ CATÁLOGO: subcuentas y edición ══
select prueba.ok((select r ->> 'codigo' = '1.1.02.05' from cuenta_contable_crear((select id from cuentas_contables where codigo = '1.1.02'), 'Cheques devueltos') r),
                 'Subcuenta nueva con el siguiente código (1.1.02.05)');
select prueba.falla(format($$select cuenta_contable_crear(%s, 'Clientes VIP')$$, (select id from cuentas_contables where clave_sistema = 'cxc')),
                    'la usa el sistema', 'Una cuenta del sistema no se divide');
select prueba.falla(format($$select cuenta_contable_crear(%s, 'Caja 2')$$, prueba.id('ban')), 'caja o banco', 'La cuenta de un banco no se divide');
select asiento_registrar(_hoy(), 'Cheque devuelto de un cliente', jsonb_build_array(
  jsonb_build_object('cuenta_id', (select id from cuentas_contables where codigo = '1.1.02.05'), 'debe', 50),
  jsonb_build_object('cuenta_id', prueba.id('ban'), 'haber', 50)));
select prueba.falla(format($$select cuenta_contable_crear(%s, 'Banco Popular')$$, (select id from cuentas_contables where codigo = '1.1.02.05')),
                    'ya tiene movimientos', 'Una cuenta con movimientos no se divide');
select prueba.falla(format($$select cuenta_contable_crear(%s, 'cheques  devueltos')$$, (select id from cuentas_contables where codigo = '1.1.02')),
                    'Ya existe', 'No repite el nombre en la misma cuenta madre');
select prueba.falla(format($$select cuenta_contable_editar(%s, null, false)$$, (select id from cuentas_contables where clave_sistema = 'cxc')),
                    'la usa el sistema', 'Una cuenta del sistema no se desactiva');
select prueba.falla(format($$select cuenta_contable_editar(%s, null, false)$$, (select id from cuentas_contables where codigo = '1.1.02.05')),
                    'tiene saldo', 'Una cuenta con saldo no se desactiva');
select cuenta_contable_editar((select id from cuentas_contables where codigo = '1.2.03.02'), 'Software y licencias', false);
select prueba.ok((select nombre = 'Software y licencias' and not activa from cuentas_contables where codigo = '1.2.03.02'),
                 'Renombrar y desactivar una cuenta sin saldo');
select prueba.falla(format($$select asiento_registrar(_hoy(), 'Licencia', '[{"cuenta_id": %s, "debe": 10}, {"cuenta_id": %s, "haber": 10}]')$$,
                    (select id from cuentas_contables where codigo = '1.2.03.02'), prueba.id('ban')), 'inactiva', 'Una cuenta inactiva no recibe asientos manuales');

-- ══ CIERRE DE PERÍODO ══
select contabilidad_cerrar(_hoy() - 1);
select prueba.falla(format($$select asiento_registrar(_hoy() - 1, 'Atrasado', '[{"cuenta_id": %s, "debe": 10}, {"cuenta_id": %s, "haber": 10}]')$$,
                    prueba.id('ban'), prueba.id('cap')), 'cerrada hasta', 'Con el período cerrado no entran asientos con fecha anterior');
select prueba.falla('select contabilidad_cerrar(null)', 'Solo el administrador', 'Solo el administrador reabre');
select prueba.falla('select contabilidad_cerrar(_hoy())', 'fechas pasadas', 'Solo se cierran fechas pasadas');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('g5', (gasto_registrar('Limpieza', 'Escobas', 200, prueba.id('caja'), 'efectivo', _hoy() - 3) ->> 'id')::bigint);
set constraints all immediate; set constraints all deferred;
select prueba.ok((select fecha = _hoy() from prueba.asi('gasto', prueba.id('g5'))),
                 'Un documento con fecha cerrada se asienta en el primer día abierto');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select contabilidad_cerrar(null);
select prueba.ok((select contabilidad_cerrada_hasta is null from empresas where id = prueba.id('empA')), 'El administrador reabre');

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from asientos) + (select count(*) from asiento_lineas) = 0, 'Otra empresa no ve los asientos de A');
select prueba.ok((select count(*) >= 120 and bool_and(empresa_id = prueba.id('empB')) from cuentas_contables), 'Cada empresa ve solo su catálogo');
select prueba.ok((select bool_and((x ->> 'debe')::numeric = 0) from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x),
                 'La balanza de otra empresa no trae lo de A');
select prueba.falla(format($$select contabilidad_mayor(%s, _hoy() - 1, _hoy())$$, prueba.id('ban')), 'no existe', 'No lee el mayor de cuentas ajenas');
select prueba.falla(format($$select asiento_anular(%s, 'x')$$, prueba.id('m1')), 'no existe', 'No anula asientos ajenos');

-- ══ BANCO NUEVO CON SALDO INICIAL (cuenta_crear) ══
select prueba.guarda('bhd', (cuenta_crear('BHD corriente', 'banco', '123', 10000) ->> 'id')::bigint);
select prueba.ok((select (x ->> 'saldo')::numeric = 10000 from jsonb_array_elements(contabilidad_balanza(null, _hoy())) x
                   join cuentas_contables cc on cc.codigo = x ->> 'codigo' and cc.empresa_id = prueba.id('empB')
                   join cuentas c on c.contable_id = cc.id where c.id = prueba.id('bhd')),
                 'Banco creado con saldo inicial 10,000 sale con 10,000 en la balanza');
select prueba.ok((select saldo = 10000 from vista_cuentas where id = prueba.id('bhd')), 'Caja y bancos muestra el mismo saldo');
select prueba.guarda('otro0', (cuenta_crear('Tarjeta', 'otro') ->> 'id')::bigint);
select prueba.ok((select count(*) = 0 from asiento_lineas l join cuentas c on c.contable_id = l.cuenta_id where c.id = prueba.id('otro0')),
                 'Cuenta sin saldo inicial no genera asiento');
select prueba.falla($$select cuenta_crear('X', 'banco', null, -5)$$, 'negativo', 'Saldo inicial negativo se rechaza');
select prueba.como(null);

-- ══ 0036 · INVENTARIO INICIAL, CAJA CHICA, CUADRE Y AVISOS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select piezas_importar($$[{"fila": 2, "referencia": "INI-1-R", "nombre": "PIEZA INICIAL", "existencia": 4, "costo": 250, "precio": 500},
                          {"fila": 3, "referencia": "INI-2-R", "nombre": "SIN COSTO", "existencia": 2, "precio": 100}]$$::jsonb, true);
select prueba.ok((select count(*) from asientos where origen = 'inventario_inicial') = 0, 'El inventario inicial se asienta al confirmar');
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(id) from asientos where origen = 'inventario_inicial') = '1.1.03.01:1000.00/0.00 3.3.02:0.00/1000.00'
                 and (select concepto like '%1 sin costo%' from asientos where origen = 'inventario_inicial'),
                 'Carga con existencia: Dr Inventario / Cr Saldos iniciales por existencia × costo (la que no tiene costo va en cero y se avisa)',
                 (select prueba.lineas(id) || ' · ' || concepto from asientos where origen = 'inventario_inicial'));
select prueba.ok((select (x ->> 'diferencia')::numeric from jsonb_array_elements(contabilidad_cuadre()) x where x ->> 'nombre' = 'Inventario de mercancía') = 0,
                 'Después de la carga el inventario contable sigue cuadrando con el de los módulos');
select prueba.ok(contabilidad_revisar() >= 0 and (select count(*) from asientos where origen = 'inventario_inicial') = 1,
                 'Revisar no repite el asiento del inventario inicial');
select prueba.ok(exists (select 1 from jsonb_array_elements(contabilidad_avisos()) a where a ->> 'tipo' = 'sin_costo' and a ->> 'texto' like '1 pieza(s)%'),
                 'Aviso: piezas con existencia y sin costo');

-- Caja chica: apertura, gasto, corrección, reposición desde el banco y anulación.
select prueba.guarda('cch', (caja_chica_abrir(500) ->> 'id')::bigint);
select caja_chica_egreso(prueba.id('cch'), 'Combustible', 'Gasoil', 120);
set constraints all immediate; set constraints all deferred;
select prueba.guarda('cche', max(id)) from cajas_chicas_movimientos where tipo = 'egreso';
select prueba.ok((select prueba.lineas(id) from prueba.asi('caja_chica', prueba.id('cche'))) like '6.2.%:120.00/0.00 1.1.01.01.%:0.00/120.00',
                 'Gasto de caja chica: Dr gasto de la categoría / Cr caja chica', (select prueba.lineas(id) from prueba.asi('caja_chica', prueba.id('cche'))));
select caja_chica_movimiento_editar(prueba.id('cche'), 'Combustible', 'Gasoil', 150, 'era 150');
select prueba.ok((select sum(l.debe - l.haber) from asientos a join asiento_lineas l on l.asiento_id = a.id
                   where a.origen in ('caja_chica', 'caja_chica_cambio')
                     and l.cuenta_id = (select cuenta_id from asiento_lineas where asiento_id = (prueba.asi('caja_chica', prueba.id('cche'))).id order by id limit 1)) = 150,
                 'Corregir el monto: asiento por la diferencia (el gasto queda en 150)');
select caja_chica_reponer(prueba.id('cch'), null, 'transferencia', prueba.id('banco'), 'TR-1');
set constraints all immediate; set constraints all deferred;
select prueba.ok((select prueba.lineas(a.id) from asientos a where a.origen = 'caja_chica' and a.concepto like 'Reposición%') like '1.1.01.01.%:150.00/0.00 1.1.01.02.01:0.00/150.00',
                 'Reposición: Dr caja chica / Cr el banco de donde salió',
                 (select prueba.lineas(a.id) from asientos a where a.origen = 'caja_chica' and a.concepto like 'Reposición%'));
select prueba.ok((select (x ->> 'diferencia')::numeric from jsonb_array_elements(contabilidad_cuadre()) x where x ->> 'fuente' = 'Saldo de la caja chica') = 0,
                 'El cuadre compara la caja chica y cuadra');
select caja_chica_egreso(prueba.id('cch'), 'Combustible', 'Equivocado', 40);
set constraints all immediate; set constraints all deferred;
select prueba.guarda('cche2', max(id)) from cajas_chicas_movimientos where tipo = 'egreso';
select caja_chica_movimiento_editar(prueba.id('cche2'), 'Combustible', 'Equivocado', 50, 'era 50');
select caja_chica_movimiento_anular(prueba.id('cche2'), 'no era de la caja');
select prueba.ok((prueba.asi('caja_chica', prueba.id('cche2'), 'anulacion')).id is not null
                 and (select count(*) from asientos where origen = 'caja_chica_cambio' and evento = 'anulacion') = 1,
                 'Anular el gasto reversa su asiento y el de la corrección',
                 (select string_agg(origen || '/' || evento || '/' || coalesce(origen_id::text, '-'), ' ') from asientos where origen like 'caja_chica%'));

-- Subcuenta que quedó sin banco (como después de reiniciar la empresa).
select prueba.como(null);
insert into cuentas_contables (empresa_id, codigo, nombre, tipo, naturaleza, padre_id, nivel)
select empresa_id, codigo || '.99', 'Banco Viejo', tipo, naturaleza, id, nivel + 1 from cuentas_contables
 where empresa_id = prueba.id('empA') and clave_sistema = 'grupo_banco';
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok(exists (select 1 from jsonb_array_elements(contabilidad_avisos()) a where a ->> 'tipo' = 'subcuenta' and a ->> 'texto' like '%Banco Viejo%')
                 and not exists (select 1 from jsonb_array_elements(contabilidad_avisos()) a where a ->> 'texto' like '%Banco Popular%'),
                 'Aviso: subcuenta de banco sin banco (las que tienen banco no salen)');
select prueba.como(null);
