-- ════════════════════════════════════════════════════════════════════════════
-- Vendedores y comisiones, carga desde Expherto y reinicio de empresa (0031). Transacción + ROLLBACK.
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
create function prueba.lin(p_ref text, p_cant int) returns jsonb language sql stable as $$
  select jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz(p_ref), 'cantidad', p_cant)) $$;
create function prueba.en(p_ref text, p_alm text) returns text language sql stable security definer as $$
  select coalesce((select ex.existencia || '/' || coalesce(case when a.principal then p.ubicacion else ex.ubicacion end, '-')
                     from existencias ex join almacenes a on a.id = ex.almacen_id join piezas p on p.id = ex.pieza_id
                    where p.referencia = p_ref and p.empresa_id = (select id from prueba.v where k = 'empA') and a.nombre = p_alm), '0/-') $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'vende@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b'), ('ffffffff-0000-0000-0000-000000000001', 'super@x');
insert into plataforma_admins values ('ffffffff-0000-0000-0000-000000000001');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Melfis', 'melfis', false, '{conduces}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- ══ VENDEDORES ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select vendedor_guardar(null, '{"nombre": "X"}')$$, 'administrador', 'Solo el admin maneja vendedores');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('v1', vendedor_guardar(null, '{"nombre": " melfis  argenis ", "usuario_id": "aaaaaaaa-0000-0000-0000-000000000002",
                                                   "com_contado": 3, "com_0_30": 2, "com_31_45": 1.5, "com_tarjeta": 1}'));
select prueba.guarda('v2', vendedor_guardar(null, '{"nombre": "Kelvin Cuello", "com_contado": 5, "com_31_45": 4}'));
select prueba.ok((select nombre from vendedores where id = prueba.id('v1')) = 'MELFIS ARGENIS', 'El admin crea vendedores (en mayúsculas)');
select prueba.falla(format($$select vendedor_guardar(null, '{"nombre": "Otro", "usuario_id": "aaaaaaaa-0000-0000-0000-000000000002"}')$$),
                    'ya es otro vendedor', 'Un usuario es un solo vendedor');
select prueba.falla($$select vendedor_guardar(null, '{"nombre": "Ajeno", "usuario_id": "bbbbbbbb-0000-0000-0000-000000000001"}')$$,
                    'no es de esta empresa', 'El usuario del vendedor es de la empresa');

insert into piezas (nombre, referencia, calidad, precio) values ('BUMPER', 'P-1-R', 'reemplazo', 100), ('FARO', 'P-2-R', 'reemplazo', 200);
select ajuste_registrar('entrada', 'Carga inicial de prueba', prueba.lin('P-1-R', 10) || prueba.lin('P-2-R', 10));
insert into clientes (nombre, descuento, credito_limite, vendedor_id) values ('TALLER UNO', 10, 50000, prueba.id('v2'));
select prueba.guarda('cli', (select id from clientes where nombre = 'TALLER UNO'));

-- ══ EL VENDEDOR DE CADA DOCUMENTO ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c1', (conduce_crear(prueba.id('cli'), prueba.lin('P-1-R', 2)) ->> 'id')::bigint);
select prueba.ok((select vendedor_id from conduces where id = prueba.id('c1')) = prueba.id('v1'),
                 'El conduce que hace un vendedor queda a su nombre');
select prueba.ok((select descuento from conduces where id = prueba.id('c1')) = 10, 'El conduce aplica solo el descuento fijo del cliente');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('c2', (conduce_crear(prueba.id('cli'), prueba.lin('P-2-R', 1)) ->> 'id')::bigint);
select prueba.ok((select vendedor_id from conduces where id = prueba.id('c2')) = prueba.id('v2'),
                 'Si quien lo hace no es vendedor, queda el vendedor del cliente');
select prueba.guarda('f1', (conduce_facturar(prueba.id('c1'), 'contado') ->> 'id')::bigint);
select prueba.guarda('f2', (conduce_facturar(prueba.id('c2'), 'credito') ->> 'id')::bigint);
select prueba.ok((select vendedor_id from facturas where id = prueba.id('f1')) = prueba.id('v1')
                 and (select vendedor_id from facturas where id = prueba.id('f2')) = prueba.id('v2'),
                 'La factura toma el vendedor del conduce');

-- La factura a crédito tiene 40 días cuando se cobra.
select prueba.como(null);
set local session_replication_role = replica;
update facturas set fecha = fecha - interval '40 days' where id = prueba.id('f2');
set local session_replication_role = origin;
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select pago_registrar(prueba.id('cli'), 180, 'efectivo');

-- ══ COMISIONES ══
select prueba.ok((select comision || ' ' || porcentaje || ' ' || base from comisiones(current_date - 60, current_date) where tipo = 'contado')
                   = '5.40 3.00 180.00', 'Contado: % de contado sobre la base con descuento (180 × 3 %)');
select prueba.ok((select comision || ' ' || porcentaje || ' ' || dias from comisiones(current_date - 60, current_date) where tipo = 'cobro')
                   = '7.20 4.00 40', 'Cobro de crédito: % del tramo de días (40 días → 31-45, 4 %)');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla('select * from comisiones(current_date, current_date)', 'permiso', 'El vendedor no ve el reporte de comisiones');

-- ══ CARGA DESDE EXPHERTO ══ (carga el superusuario; se revisa sin RLS)
select prueba.como(null);
create table prueba.res (k text primary key, j jsonb);
grant all on prueba.res to authenticated;
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format($$select migrar_piezas(%s, '[]')$$, prueba.id('empA')), 'superusuario', 'Solo el superusuario carga datos de otro sistema');
select prueba.como('ffffffff-0000-0000-0000-000000000001');
insert into prueba.res values ('ven', migrar_vendedores(prueba.id('empA'), '[{"codigo": "0017", "nombre": "Melfis Argenis", "com_contado": 3, "com_0_30": 2},
                                                          {"codigo": "0033", "nombre": "Joel Geronimo", "com_contado": 3}]'));
insert into prueba.res values ('pro', migrar_proveedores(prueba.id('empA'), '[{"codigo": "1", "nombre": "Repuestos HD", "rnc": "130-1"},
                                                                         {"codigo": "2", "nombre": "REPUESTOS  HD"}]'));
insert into prueba.res values ('cli', migrar_clientes(prueba.id('empA'), '[{"codigo": "000014", "nombre": "Autocamiones S A", "rnc": "101-01074-6", "descuento": 15,
                                                         "limite": 100000, "vendedor": "0017"},
                                                        {"codigo": "000001", "nombre": "Johan Almeida", "descuento": 15}]'));
insert into prueba.res values ('pz', migrar_piezas(prueba.id('empA'), $$[
  {"codigo": "4", "referencia": "04711-s5p-a90g", "nombre": "Bumper delantero H/B", "marca": "Honda", "modelo": "Civic",
   "anio_desde": 2001, "anio_hasta": 2003, "calidad": "genuina", "precio": 1411.76, "costo": 1200,
   "almacenes": [{"almacen": "PRINCIPAL", "existencia": 0, "ubicacion": "a-i-19"}, {"almacen": "HERRERA", "existencia": 1, "ubicacion": "H-16"}]},
  {"codigo": "6", "referencia": "81105-0K010-R", "nombre": "Pantalla RH", "marca": "Toyota", "modelo": "Hilux", "precio": 2929.41, "costo": 1416.88, "margen": 95,
   "almacenes": [{"almacen": "PRINCIPAL", "existencia": 1, "ubicacion": "Y-30"}, {"almacen": "HERRERA", "existencia": 0, "ubicacion": "E-15"}]},
  {"codigo": "8", "referencia": "81105-0K010-R", "nombre": "Pantalla repetida", "precio": 100},
  {"codigo": "13", "referencia": "12335703-R", "nombre": "Bumper trasero", "precio": 2470.58, "costo": 3942.84,
   "almacenes": [{"almacen": "PRINCIPAL", "existencia": -2}]}
]$$));
select prueba.como(null);
select prueba.ok((select j ->> 'nuevos' from prueba.res where k = 'ven') = '1'
                 and (select codigo_origen from vendedores where id = prueba.id('v1')) = '0017',
                 'Vendedores: enlaza el que ya existe por nombre y crea el nuevo');
select prueba.ok(jsonb_array_length((select j -> 'avisos' from prueba.res where k = 'pro')) = 1
                 and exists (select 1 from proveedores where nombre = 'REPUESTOS HD (2)'),
                 'Proveedores: el nombre repetido lleva su código y queda el aviso');
select prueba.ok((select codigo || ' ' || descuento || ' ' || credito_limite || ' ' || rnc_cedula || ' ' || (vendedor_id = prueba.id('v1')) from clientes where codigo_origen = '000014')
                   = '14 15.00 100000.00 101010746 true',
                 'Cliente: conserva su código, descuento, límite, RNC y vendedor');
select prueba.ok((select codigo from clientes where codigo_origen = '000001') > 14,
                 'Código ya usado por otro cliente: se le da el siguiente');
select prueba.ok(jsonb_array_length((select j -> 'avisos' from prueba.res where k = 'pz')) = 3,
                 'Piezas: avisos de referencia repetida, costo mayor que el precio y existencia negativa');
select prueba.ok(prueba.en('04711-S5P-A90G', 'HERRERA') = '1/H-16' and prueba.en('04711-S5P-A90G', 'PRINCIPAL') = '0/A-I-19'
                 and prueba.en('81105-0K010-R', 'PRINCIPAL') = '1/Y-30' and prueba.en('81105-0K010-R', 'HERRERA') = '0/E-15',
                 'Existencia y ubicación de cada almacén (HERRERA se crea solo)');
select prueba.ok((select ma.nombre || ' ' || mo.nombre || ' ' || p.anio_desde || ' ' || p.calidad || ' ' || pc.costo || ' ' || p.existencia
                    from piezas p join marcas ma on ma.id = p.marca_id join modelos mo on mo.id = p.modelo_id
                    join piezas_costos pc on pc.pieza_id = p.id where p.codigo_origen = '4') = 'HONDA CIVIC 2001 genuina 1200.00 1',
                 'Marca, modelo, años, calidad, costo y total de la pieza');
select prueba.ok(exists (select 1 from piezas where referencia = '81105-0K010-R #8'), 'La referencia repetida lleva « #código»');
select prueba.ok((select margen from piezas_costos pc join piezas p on p.id = pc.pieza_id where p.codigo_origen = '6') = 95
                 and (select margen from piezas_costos pc join piezas p on p.id = pc.pieza_id where p.codigo_origen = '4') = 17.65,
                 'Margen objetivo: el % de beneficio de Expherto; sin él, el que da el precio (0038)');
select prueba.ok((select count(*) from movimientos where motivo = 'Carga desde Expherto' and tipo = 'inicial') = 2,
                 'Cada existencia cargada queda en el kardex');
select prueba.como('ffffffff-0000-0000-0000-000000000001');
insert into prueba.res values ('pz2', migrar_piezas(prueba.id('empA'), $$[{"codigo": "4", "referencia": "04711-S5P-A90G", "nombre": "Bumper delantero H/B",
   "precio": 1500, "almacenes": [{"almacen": "HERRERA", "existencia": 3}]}]$$));
select prueba.como(null);
select prueba.ok((select j ->> 'actualizados' from prueba.res where k = 'pz2') = '1'
                 and (select count(*) from piezas where codigo_origen = '4') = 1 and prueba.en('04711-S5P-A90G', 'HERRERA') = '3/H-16',
                 'Volver a cargar no duplica: actualiza y ajusta la existencia');

-- ══ CÓDIGOS, MARCAS E HISTORIAL DE EXPHERTO (0034) ══
select prueba.como('ffffffff-0000-0000-0000-000000000001');
insert into prueba.res values ('mar', migrar_marcas(prueba.id('empA'), '[{"nombre": "HONDA", "codigo": "HD"}, {"nombre": "TOYOTA", "codigo": "TY"},
                                                                     {"nombre": "SAAB", "codigo": "SB"}, {"nombre": "SUBARU", "codigo": "SB"}]'));
insert into prueba.res values ('cod', migrar_codigos(prueba.id('empA'), '[{"codigo": "4", "codigo_alterno": "04711-S5P-A90G", "codigo_corto": "hd04121bas"},
                                                                       {"codigo": "6", "codigo_corto": "TYHL091 RB"}]'));
insert into prueba.res values ('his', migrar_historial(prueba.id('empA'), $$[
  {"p": "4", "f": "2024-01-10", "t": "FCN", "d": "0300000001", "a": "HERRERA", "e": 3, "pr": 900, "co": 1200, "x": "TONG YANG", "fa": "F-77"},
  {"p": "4", "f": "2024-02-01", "t": "TMS", "d": "0000000010", "a": "HERRERA", "s": 1, "de": "HERRERA", "al": "PRINCIPAL"},
  {"p": "4", "f": "2024-02-01", "t": "TME", "d": "0000000010", "a": "PRINCIPAL", "e": 1, "de": "HERRERA", "al": "PRINCIPAL"},
  {"p": "4", "f": "2024-03-05", "t": "SIC", "d": "0000090001", "a": "PRINCIPAL", "s": 1, "pr": 1411.76, "ds": 15, "x": "AUTOCAMIONES",
   "fa": "0100050001", "ncf": "B0100000001", "v": "MELFIS", "o": "0000100001"},
  {"p": "999", "f": "2024-03-05", "t": "SIC", "d": "0000090002", "a": "PRINCIPAL", "s": 1}
]$$, true));
select prueba.como(null);
select prueba.ok((select string_agg(nombre || '=' || coalesce(codigo, '-'), ' ' order by nombre) from marcas
                   where empresa_id = prueba.id('empA') and nombre in ('HONDA', 'TOYOTA', 'SAAB', 'SUBARU')) = 'HONDA=HD SAAB=SB SUBARU=- TOYOTA=TY'
                 and jsonb_array_length((select j -> 'avisos' from prueba.res where k = 'mar')) = 1,
                 'Marcas: toman la abreviatura de Expherto; el código repetido queda en los avisos');
select prueba.ok((select codigo_alterno || ' ' || codigo_corto from piezas where codigo_origen = '4') = '04711-S5P-A90G HD04121BAS'
                 and (select count(*) from historial where registro_id = (select id from piezas where codigo_origen = '4')
                         and cambios ? 'codigo_corto') = 0,
                 'Códigos alterno y corto sin tocar el historial de cambios');
select prueba.ok((select j ->> 'nuevos' from prueba.res where k = 'his') = '4'
                 and jsonb_array_length((select j -> 'avisos' from prueba.res where k = 'his')) = 1,
                 'Historial: pasa lo de piezas cargadas y avisa lo demás');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from piezas_buscar(p_referencia => 'TYHL091RB')) = 1
                 and (select codigo_corto from piezas_buscar(p_referencia => 'hd04121')) = 'HD04121BAS'
                 and (select marca_codigo from piezas_buscar(p_referencia => 'TYHL091RB')) = 'TY',
                 'El buscador encuentra por el código corto y trae la abreviatura de la marca');
select prueba.ok((select string_agg(tipo || ':' || saldo_almacen || '/' || saldo, ' ') from pieza_historial_anterior((select id from piezas where codigo_origen = '4')))
                   = 'SIC:0.00/2.00 TME:1.00/3.00 TMS:2.00/2.00 FCN:3.00/3.00',
                 'Tarjetero: del más nuevo al más viejo con el saldo por almacén y total');
select prueba.ok((select costo from pieza_historial_anterior((select id from piezas where codigo_origen = '4')) where tipo = 'FCN') = 1200,
                 'El admin ve el costo');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select coalesce(precio, 0) + coalesce(costo, 0) from pieza_historial_anterior((select prueba.pz('04711-S5P-A90G'))) where tipo = 'FCN') = 0
                 and (select precio from pieza_historial_anterior((select prueba.pz('04711-S5P-A90G'))) where tipo = 'SIC') = 1411.76,
                 'Sin el permiso de costos: ve el precio de venta, no el costo ni el precio de compra');
select prueba.falla($$select * from historial_anterior$$, 'permission denied', 'La tabla no se lee directo');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from pieza_historial_anterior((select prueba.pz('04711-S5P-A90G')))) = 0, 'Otra empresa no ve el historial');
select prueba.como('ffffffff-0000-0000-0000-000000000001');
insert into prueba.res values ('his2', migrar_historial(prueba.id('empA'), '[{"p": "4", "f": "2024-01-10", "t": "FCN", "d": "1", "a": "HERRERA", "e": 3}]', true));
select prueba.como(null);
select prueba.ok((select count(*) from historial_anterior where empresa_id = prueba.id('empA')) = 1, 'Recargar el historial no duplica');
-- ══ REINICIO DE EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad, precio) values ('FARO B', 'B-1-R', 'reemplazo', 10);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
-- Banco con conciliación y partidas (conciliaciones_items no lleva empresa_id)
select prueba.guarda('bancoR', (cuenta_crear('Banco Reinicio', 'banco', '9', 5000) ->> 'id')::bigint);
select prueba.guarda('ccR', (select contable_id from cuentas where id = prueba.id('bancoR')));
select prueba.guarda('concR', (conciliacion_iniciar(prueba.id('bancoR'), current_date - 1, current_date, 5000) ->> 'id')::bigint);
select prueba.como(null);
insert into conciliaciones_items (conciliacion_id, documento_tipo, documento_numero, monto, fecha)
  values (prueba.id('concR'), 'otro', 'X-1', 10, current_date);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format($$select plataforma_reiniciar(%s, 'emp-a')$$, prueba.id('empA')), 'superusuario', 'Solo el superusuario reinicia');
select prueba.como('ffffffff-0000-0000-0000-000000000001');
select prueba.falla(format($$select plataforma_reiniciar(%s, 'otra')$$, prueba.id('empA')), 'para confirmar', 'Pide el código de la empresa');
select plataforma_reiniciar(prueba.id('empA'), 'emp-a');
select prueba.como(null);
select prueba.ok((select count(*) from piezas where empresa_id = prueba.id('empA')) + (select count(*) from clientes where empresa_id = prueba.id('empA'))
                 + (select count(*) from conduces where empresa_id = prueba.id('empA')) + (select count(*) from facturas where empresa_id = prueba.id('empA'))
                 + (select count(*) from pagos where empresa_id = prueba.id('empA')) + (select count(*) from movimientos where empresa_id = prueba.id('empA'))
                 + (select count(*) from asientos where empresa_id = prueba.id('empA')) + (select count(*) from existencias where empresa_id = prueba.id('empA'))
                 + (select count(*) from contadores where empresa_id = prueba.id('empA'))
                 + (select count(*) from cuentas where empresa_id = prueba.id('empA'))
                 + (select count(*) from conciliaciones_bancarias where empresa_id = prueba.id('empA'))
                 + (select count(*) from historial_anterior where empresa_id = prueba.id('empA'))
                 + (select count(*) from conciliaciones_items where conciliacion_id = prueba.id('concR')) = 0,
                 'Reinicio: no queda nada de los datos de prueba');
select prueba.ok((select count(*) from usuarios where empresa_id = prueba.id('empA')) = 2
                 and (select count(*) from almacenes where empresa_id = prueba.id('empA')) = 2
                 and (select count(*) from cuentas_contables where empresa_id = prueba.id('empA')) > 0,
                 'Quedan los usuarios, los almacenes y el catálogo de cuentas');
select prueba.ok((select count(*) from piezas where empresa_id = prueba.id('empB')) = 1, 'La otra empresa no se toca');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into clientes (nombre) values ('PRIMERO');
select prueba.ok((select codigo from clientes where nombre = 'PRIMERO') = 1, 'Después del reinicio la numeración empieza en 1');
select prueba.guarda('bancoR2', (cuenta_crear('Banco reinicio', 'banco', '9', 0) ->> 'id')::bigint);
select prueba.como(null);
select prueba.ok((select contable_id from cuentas where id = prueba.id('bancoR2')) = prueba.id('ccR')
                 and (select count(*) from cuentas_contables where empresa_id = prueba.id('empA') and clave(nombre) = clave('Banco Reinicio')) = 1,
                 'El banco creado otra vez reutiliza su subcuenta del catálogo (no la repite)');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('bancoR3', (cuenta_crear('Banco Nuevo', 'banco', '10', 0) ->> 'id')::bigint);
select prueba.como(null);
select prueba.ok((select contable_id from cuentas where id = prueba.id('bancoR3')) <> prueba.id('ccR'), 'Un banco con otro nombre abre su propia subcuenta');
select prueba.como(null);
