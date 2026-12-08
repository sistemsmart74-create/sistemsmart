-- ════════════════════════════════════════════════════════════════════════════
-- 0025: liquidación aduanal (costo con gastos, asiento, pasivos de importación), ITBIS de compras,
--       CxP con lo del proveedor y asiento del pago a proveedor. Transacción + ROLLBACK.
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
-- Debe − haber de una cuenta del sistema en los asientos de un documento.
create function prueba.cta(p_origen text, p_doc bigint, p_clave text) returns numeric language sql stable security definer as $$
  select coalesce(sum(l.debe - l.haber), 0) from asiento_lineas l join asientos a on a.id = l.asiento_id
    join cuentas_contables c on c.id = l.cuenta_id
   where a.origen = p_origen and a.origen_id = p_doc and c.clave_sistema = p_clave $$;
-- Saldo (debe − haber) de una cuenta del sistema en toda la contabilidad de la empresa A.
create function prueba.saldo(p_clave text) returns numeric language sql stable security definer as $$
  select coalesce(sum(l.debe - l.haber), 0) from asiento_lineas l join cuentas_contables c on c.id = l.cuenta_id
   where c.clave_sistema = p_clave and c.empresa_id = (select id from prueba.v where k = 'empA') $$;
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

select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('banco', (cuenta_crear('Banco Popular', 'banco', '123', 500000) ->> 'id')::bigint);
insert into piezas (nombre, referencia, calidad) values ('PARRILLA BUMPER DEL', '86531-K2000', 'reemplazo'), ('COVER INF MOTOR TELA', '29110-S2000-R', 'reemplazo'),
  ('FARO', 'F-LOCAL', 'reemplazo');
insert into proveedores (nombre, origen, moneda) values ('Tong Yang Industry', 'importado', 'USD');
insert into proveedores (nombre, rnc) values ('Repuestos Locales SRL', '131000001');
select prueba.guarda('ty', id) from proveedores where nombre = 'Tong Yang Industry';
select prueba.guarda('loc', id) from proveedores where nombre = 'Repuestos Locales SRL';

-- ══ COMPRA INTERNACIONAL CON LIQUIDACIÓN ══
-- 10 × US$ 10.30 + 5 × US$ 58 = US$ 393; a 63 = RD$ 24,759 (mercancía).
select prueba.guarda('imp', (orden_guardar(null, prueba.id('ty'), '0300011453', null, jsonb_build_array(
  jsonb_build_object('pieza_id', prueba.pz('86531-K2000'), 'cantidad', 10, 'costo', 10.30, 'margen', 50),
  jsonb_build_object('pieza_id', prueba.pz('29110-S2000-R'), 'cantidad', 5, 'costo', 58, 'margen', 50))) ->> 'id')::bigint);
select prueba.falla(format($$select ordenada_recibir(%s, 63, '[]', '{"factura": "INV-1", "dias_credito": 0, "descuento": 0, "flete": -5}')$$, prueba.id('imp')), 'negativos', 'Montos negativos de la liquidación no se aceptan');
select prueba.falla(format($$select ordenada_recibir(%s, 63, '[]', '{"factura": "INV-1", "dias_credito": 0, "descuento": 0, "flete": "abc"}')$$, prueba.id('imp')), 'no es número', 'Montos que no son número no se aceptan');
select ordenada_recibir(prueba.id('imp'), 63, '[]', '{"factura": "INV-1", "dias_credito": 60, "descuento": 0, "bl": "142650532107", "naviera": "EVERGREEN", "contenedores": "EGHU1234567", "dua": "10010-IC01-2611-000123",
  "valor_fob": 24000, "seguro": 100, "flete": 8000, "gravamen": 3500, "itbis_aduana": 6000, "otros_aduana": 150,
  "acarreo": 300, "almacenaje": 200, "gestion": 400, "courier": 100, "itbis_locales": 90}');
set constraints all immediate;

-- Como Expherto: % de gastos = (gastos 18,840 − ITBIS de aduana 6,000) ÷ valor FOB 24,000 → factor 1.535.
select prueba.ok((select mercancia = 24759 and factor = 1.535 and bl = '142650532107' from entradas_liquidacion where entrada_id = prueba.id('imp')),
                 'Guarda la liquidación; factor como Expherto: (gastos − ITBIS de aduana) ÷ valor FOB = 1.535',
                 (select mercancia || ' · ' || factor from entradas_liquidacion where entrada_id = prueba.id('imp')));
select prueba.ok((select cif = 32100 and total_aduana = 17750 and total_locales = 1090 and capitalizable = 12750 and itbis = 6090
                    from vista_liquidaciones where entrada_id = prueba.id('imp')),
                 'Totales como la pantalla: CIF 32,100 · aduana 17,750 · locales 1,090');
select prueba.ok((select c.costo = round(10.30 * 63 * 1.535, 2) and ec.costo_proveedor = 648.90
                    from piezas_costos c join entradas_lineas l on l.pieza_id = c.pieza_id join entradas_costos ec on ec.linea_id = l.id
                   where c.pieza_id = prueba.pz('86531-K2000') and l.entrada_id = prueba.id('imp')),
                 'Costo de la pieza = US$ × tasa × factor; lo del proveedor queda aparte (648.90)',
                 (select costo::text from piezas_costos where pieza_id = prueba.pz('86531-K2000')));
select prueba.ok((select p.precio = round(c.costo * 1.5, 2) from piezas p join piezas_costos c on c.pieza_id = p.id where p.id = prueba.pz('86531-K2000')),
                 'El precio de venta sale del costo con gastos y el margen');
select prueba.ok(prueba.cta('compra', prueba.id('imp'), 'inventario') = 37509
                 and prueba.cta('compra', prueba.id('imp'), 'itbis_compras') = 6090
                 and prueba.cta('compra', prueba.id('imp'), 'cxp') = -24759
                 and prueba.cta('compra', prueba.id('imp'), 'aduana_por_pagar') = -9650
                 and prueba.cta('compra', prueba.id('imp'), 'fletes_por_pagar') = -8100
                 and prueba.cta('compra', prueba.id('imp'), 'gastos_importacion_por_pagar') = -1090,
                 'Asiento: Dr. inventario 37,509 + ITBIS 6,090 / Cr. proveedor 24,759, aduana 9,650, fletes 8,100, gastos 1,090',
                 concat_ws(' · ', prueba.cta('compra', prueba.id('imp'), 'inventario'), prueba.cta('compra', prueba.id('imp'), 'itbis_compras'),
                           prueba.cta('compra', prueba.id('imp'), 'cxp'), prueba.cta('compra', prueba.id('imp'), 'aduana_por_pagar')));
select prueba.ok((select sum(l.cantidad * c.costo_unitario) = round(10.30 * 63 * 1.535, 2) * 10 + round(58 * 63 * 1.535, 2) * 5
                    from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = prueba.id('imp')),
                 'Las piezas llevan el % de Expherto (su suma no tiene que ser igual a lo asentado)');
select prueba.ok((select saldo = 24759 from vista_cxp where proveedor_id = prueba.id('ty')),
                 'Al proveedor se le debe solo la mercancía (24,759), no los gastos de importación',
                 (select saldo::text from vista_cxp where proveedor_id = prueba.id('ty')));

-- Pagar la aduana con «Registrar gasto»: baja el pasivo, no es gasto del período ni separa ITBIS otra vez.
select prueba.guarda('dga', (gasto_registrar('Pago de impuestos aduanales', 'DGA DUA 000123', 9650, prueba.id('banco'), 'transferencia',
                                             null, 'DGA', null, null, null, null, 6000) ->> 'id')::bigint);
set constraints all immediate;
select prueba.ok(prueba.cta('gasto', prueba.id('dga'), 'aduana_por_pagar') = 9650 and prueba.cta('gasto', prueba.id('dga'), 'itbis_compras') = 0
                 and prueba.saldo('aduana_por_pagar') = 0,
                 'Pagar la aduana salda «Impuestos aduanales por pagar» (sin separar ITBIS otra vez)');

-- Pago al proveedor: Dr. CxP / Cr. banco; al anularlo se reversa.
select prueba.guarda('pp', (pago_proveedor_registrar(prueba.id('ty'), 5000, 'transferencia', prueba.id('banco')) ->> 'id')::bigint);
select prueba.ok(prueba.cta('pago_proveedor', prueba.id('pp'), 'cxp') = 5000
                 and (select saldo = 19759 from vista_cxp where proveedor_id = prueba.id('ty')),
                 'Pago a proveedor: Dr. CxP 5,000 / Cr. banco; queda debiendo 19,759',
                 prueba.cta('pago_proveedor', prueba.id('pp'), 'cxp')::text);
select pago_proveedor_anular(prueba.id('pp'), 'Se pagó dos veces');
select prueba.ok(prueba.cta('pago_proveedor', prueba.id('pp'), 'cxp') = 0
                 and (select saldo = 24759 from vista_cxp where proveedor_id = prueba.id('ty')),
                 'Anular el pago reversa su asiento y el saldo vuelve');

-- ══ COMPRA LOCAL CON NCF E ITBIS ══
select prueba.guarda('local', (orden_guardar(null, prueba.id('loc'), null, null, jsonb_build_array(
  jsonb_build_object('pieza_id', prueba.pz('F-LOCAL'), 'cantidad', 10, 'costo', 100, 'margen', 50))) ->> 'id')::bigint);
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', null)$$, prueba.id('local')), 'Faltan los datos de la factura', 'Sin los datos de la factura no se recibe');
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', '{"dias_credito": 30, "descuento": 0, "ncf": "B0100000077", "itbis_proveedor": 180}')$$, prueba.id('local')),
                    'número de factura', 'Pide el número de factura');
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', '{"factura": "121662", "descuento": 0, "ncf": "B0100000077", "itbis_proveedor": 180}')$$, prueba.id('local')),
                    'condiciones de pago', 'Pide las condiciones de pago');
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', '{"factura": "121662", "dias_credito": 30, "ncf": "B0100000077", "itbis_proveedor": 180}')$$, prueba.id('local')),
                    'descuento', 'Pide el descuento (0 si no tiene)');
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', '{"factura": "121662", "dias_credito": 30, "descuento": 0, "itbis_proveedor": 180}')$$, prueba.id('local')),
                    'NCF', 'Compra local: pide el NCF');
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', '{"factura": "121662", "dias_credito": 30, "descuento": 0, "ncf": "B0100000077"}')$$, prueba.id('local')),
                    'ITBIS', 'Compra local: pide el ITBIS');
select prueba.falla(format($$select ordenada_recibir(%s, null, '[]', '{"factura": "121662", "dias_credito": 30, "descuento": 0, "ncf": "B01-77", "itbis_proveedor": 180}')$$, prueba.id('local')), 'NCF no es válido', 'El NCF de la compra se valida');
select ordenada_recibir(prueba.id('local'), null, '[]', '{"factura": "121662", "dias_credito": 30, "descuento": 0, "ncf": "B0100000077", "itbis_proveedor": 180}');
set constraints all immediate;
select prueba.ok((select ncf = 'B0100000077' and itbis = 180 from entradas where id = prueba.id('local'))
                 and (select costo = 100 from piezas_costos where pieza_id = prueba.pz('F-LOCAL')),
                 'Compra local: guarda NCF e ITBIS; el ITBIS no entra al costo de la pieza');
select prueba.ok(prueba.cta('compra', prueba.id('local'), 'inventario') = 1000 and prueba.cta('compra', prueba.id('local'), 'itbis_compras') = 180
                 and prueba.cta('compra', prueba.id('local'), 'cxp') = -1180
                 and (select saldo = 1180 from vista_cxp where proveedor_id = prueba.id('loc')),
                 'Asiento local: Dr. inventario 1,000 + ITBIS 180 / Cr. proveedor 1,180 (y eso se le debe)');
create temp table r606 as select dgii_606(to_char(current_date, 'YYYYMM')) as r;
select prueba.ok((select (x ->> 'total')::numeric = 1000 and (x ->> 'itbis')::numeric = 180 and x ->> 'ncf' = 'B0100000077'
                    from r606, jsonb_array_elements(r -> 'filas') x where x ->> 'origen' = 'compra' and (x ->> 'id')::bigint = prueba.id('local')),
                 '606: la compra local va con lo del proveedor (1,000 + ITBIS 180), no con el costo de inventario');
select prueba.ok((select x ->> 'falta' like 'Importación%' and (x ->> 'total')::numeric = 24759
                    from r606, jsonb_array_elements(r -> 'pendientes') x where x ->> 'origen' = 'compra' and (x ->> 'id')::bigint = prueba.id('imp')),
                 '606: la importación sale aparte (no lleva NCF; va con la DUA)');
select prueba.ok((select documento = '121662' and dias_credito = 30 and vence = ncf_fecha + 30 from entradas where id = prueba.id('local')),
                 'Guarda la factura, las condiciones y el vencimiento (fecha + 30 días)');
select fiscal_606_editar('compra', prueba.id('local'), '{"itbis": 200}', 'El ITBIS de la factura era 200');
set constraints all immediate;
select prueba.ok((select coalesce(sum(l.debe - l.haber) filter (where c.clave_sistema = 'itbis_compras'), 0) = 20
                     and coalesce(sum(l.debe - l.haber) filter (where c.clave_sistema = 'cxp'), 0) = -20
                    from asiento_lineas l join asientos a on a.id = l.asiento_id join cuentas_contables c on c.id = l.cuenta_id
                   where a.origen = 'compra_itbis')
                 and (select saldo = 1200 from vista_cxp where proveedor_id = prueba.id('loc')),
                 'Corregir el ITBIS de la compra: asiento por la diferencia y se le debe 1,200');
-- Descuento de la factura (como Expherto: 2,740.40 − 8 % = 2,521.17; ITBIS 18 % = 453.81).
select prueba.guarda('desc', (orden_guardar(null, prueba.id('loc'), null, null, jsonb_build_array(
  jsonb_build_object('pieza_id', prueba.pz('F-LOCAL'), 'cantidad', 1, 'costo', 2740.40, 'margen', 50))) ->> 'id')::bigint);
select ordenada_recibir(prueba.id('desc'), null, '[]', '{"factura": "121663", "dias_credito": 30, "descuento": 8, "ncf": "E310000025856", "itbis_proveedor": 453.81}');
set constraints all immediate;
select prueba.ok((select c.costo_unitario = 2521.17 and c.costo_proveedor = 2521.17 from entradas_costos c join entradas_lineas l on l.id = c.linea_id where l.entrada_id = prueba.id('desc'))
                 and (select descuento = 219.23 and descuento_pct = 8 from entradas where id = prueba.id('desc'))
                 and _monto_entrada(prueba.id('desc')) = 2974.98,
                 'Descuento 8 %: el costo baja a 2,521.17 y se le debe 2,521.17 + ITBIS 453.81',
                 (select descuento::text from entradas where id = prueba.id('desc')) || ' · ' || _monto_entrada(prueba.id('desc')));
select prueba.ok((select count(*) = 0 from (select a.id from asientos a join asiento_lineas l on l.asiento_id = a.id
                    group by a.id having sum(l.debe) <> sum(l.haber)) x),
                 'Todos los asientos cuadran');

-- ══ PERMISOS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) = 0 from entradas_liquidacion), 'Sin el permiso de costos no se ve la liquidación');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) = 0 from entradas_liquidacion), 'Otra empresa no ve la liquidación ajena');
select prueba.como(null);
