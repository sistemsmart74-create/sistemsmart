-- ════════════════════════════════════════════════════════════════════════════
-- Fiscal (0011): opciones del superusuario, ITBIS, comprobantes NCF / e-CF, reportes 607 y 608, proformas.
-- Transacción + ROLLBACK.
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
create function prueba.pz(p_ref text) returns bigint language sql stable as $$ select id from piezas where referencia = p_ref $$;
create function prueba.conduce(p_cli text, p_ref text, p_cant int) returns bigint language sql as $$
  select (conduce_crear(prueba.id(p_cli), jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz(p_ref), 'cantidad', p_cant))) ->> 'id')::bigint
$$;
create function prueba.fac(p_k text) returns facturas language sql stable as $$ select * from facturas where id = prueba.id(p_k) $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'fiscal@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b'),
  ('ffffffff-0000-0000-0000-000000000001', 'super@plataforma');
insert into plataforma_admins values ('ffffffff-0000-0000-0000-000000000001');
with e as (insert into empresas (slug, nombre, rnc) values ('emp-a', 'Empresa A', '1-01-00000-1') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{clientes,conduces,facturar,devoluciones,anular_facturas}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Fiscal', 'fiscal', false, '{fiscal}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Datos: piezas a 200 (costo 100 + 100 %), cliente de consumo, cliente con RNC, cliente régimen especial
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad) values ('BUMPER', 'B-1-G', 'genuina'), ('FARO', 'F-1-R', 'reemplazo');
select entrada_registrar(jsonb_agg(jsonb_build_object('pieza_id', id, 'cantidad', 50, 'costo', 100, 'margen', 100))) from piezas;
insert into clientes (nombre) values ('Consumidor Uno');
insert into clientes (nombre, rnc_cedula, credito_limite, credito_dias) values ('Taller con RNC', '1-30-12345-6', 800, 30);
insert into clientes (nombre, rnc_cedula, tipo_comprobante) values ('Zona Franca', '130000001', '14');
select prueba.guarda('cons', id) from clientes where codigo = 1;
select prueba.guarda('rnc', id) from clientes where codigo = 2;
select prueba.guarda('zf', id) from clientes where codigo = 3;

-- ══ OPCIONES (solo el superusuario) ══
select prueba.ok((select opciones ->> 'comprobantes' = 'ninguno' and not (opciones ->> 'itbis')::boolean from empresas where id = prueba.id('empA')),
                 'Una empresa nueva empieza sin ITBIS ni comprobantes');
select prueba.falla(format($$select plataforma_opciones(%s, '{"itbis": true}')$$, prueba.id('empA')), 'Solo el superusuario',
                    'El admin de la empresa no cambia las opciones fiscales');
select prueba.falla(format($$update empresas set opciones = '{"itbis": true}' where id = %s$$, prueba.id('empA')), 'denied',
                    'Las opciones no se escriben directo');
select prueba.guarda('c0', prueba.conduce('cons', 'B-1-G', 1));
select prueba.guarda('f0', (conduce_facturar(prueba.id('c0'), 'contado') ->> 'id')::bigint);
select prueba.ok((select ncf is null and itbis = 0 and total = 200 and base = 200 from prueba.fac('f0')),
                 'Sin opciones: la factura sale como antes (sin NCF ni ITBIS)');

select prueba.como('ffffffff-0000-0000-0000-000000000001');
select prueba.falla(format($$select plataforma_opciones(%s, '{"comprobantes": "otro"}')$$, prueba.id('empA')), 'ninguno, tradicional',
                    'Comprobantes solo: ninguno, tradicional o electrónico');
select prueba.falla(format($$select plataforma_opciones(%s, '{"color": "rojo"}')$$, prueba.id('empA')), 'desconocida',
                    'No acepta opciones desconocidas');
select prueba.falla(format($$select plataforma_opciones(%s, '{"itbis_tasa": 150}')$$, prueba.id('empA')), 'de 0 a 100',
                    'La tasa va de 0 a 100');
select plataforma_opciones(prueba.id('empA'), '{"itbis": true, "comprobantes": "tradicional", "proforma": true}');
select prueba.ok((select opciones = '{"itbis": true, "itbis_tasa": 18, "precio_incluye_itbis": false, "comprobantes": "tradicional", "proforma": true, "ordenes": false}'
                    from empresas where id = prueba.id('empA')), 'El superusuario activa ITBIS, NCF tradicional y proforma');

-- ══ SECUENCIAS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c1', prueba.conduce('cons', 'B-1-G', 1));
select prueba.falla(format($$select conduce_facturar(%s, 'contado')$$, prueba.id('c1')), 'No hay comprobantes B02',
                    'Sin secuencia registrada no factura (avisa qué registrar)');
select prueba.falla($$select ncf_secuencia_registrar('B02', 1, 100)$$, 'No tiene permiso', 'Ventas no registra secuencias (permiso fiscal)');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla($$select ncf_secuencia_registrar('B99', 1, 100)$$, 'tipo de comprobante', 'Tipo de comprobante válido');
select prueba.falla($$select ncf_secuencia_registrar('B02', 50, 10)$$, 'rango', 'Revisa el rango');
select prueba.falla($$select ncf_secuencia_registrar('B02', 1, 100000000)$$, 'muy largo', 'El NCF tradicional tiene 8 dígitos');
select prueba.falla($$select ncf_secuencia_registrar('B02', 1, 10, '2020-01-01')$$, 'ya pasó', 'No registra una secuencia vencida');
select ncf_secuencia_registrar('B02', 1, 3, null, 'Autorización de prueba');
select ncf_secuencia_registrar('B01', 1, 100);
select ncf_secuencia_registrar('B04', 1, 100);
select ncf_secuencia_registrar('B14', 1, 100);
select prueba.falla($$select ncf_secuencia_registrar('B02', 2, 20)$$, 'se cruza', 'Dos rangos del mismo tipo no se cruzan');

-- ══ FACTURAS CON ITBIS Y NCF ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('f1', (conduce_facturar(prueba.id('c1'), 'contado') ->> 'id')::bigint);
select prueba.ok((select ncf = 'B0200000001' and tipo_comprobante = 'B02' and base = 200 and itbis = 36 and total = 236
                    and itbis_tasa = 18 and not itbis_incluido from prueba.fac('f1')),
                 'Consumo: NCF B02 y el ITBIS (18 %) se suma al precio', (select ncf || ' ' || base || '+' || itbis || '=' || total from prueba.fac('f1')));
select prueba.ok((select sum(monto) = 236 from pagos where factura_id = prueba.id('f1')), 'El recibo de contado cobra el total con ITBIS');
select prueba.guarda('c2', prueba.conduce('rnc', 'B-1-G', 2));
select prueba.guarda('f2', (conduce_facturar(prueba.id('c2'), 'credito') ->> 'id')::bigint);
select prueba.ok((select ncf = 'B0100000001' and total = 472 from prueba.fac('f2')), 'Cliente con RNC: crédito fiscal B01 por defecto');
select prueba.guarda('c3', prueba.conduce('rnc', 'B-1-G', 2));
select prueba.falla(format($$select conduce_facturar(%s, 'credito')$$, prueba.id('c3')), 'límite',
                    'El límite de crédito cuenta el ITBIS (472 + 472 > 800)');
select prueba.guarda('f3', (conduce_facturar(prueba.id('c3'), 'contado', 'efectivo', null, null, null, '02') ->> 'id')::bigint);
select prueba.ok((select ncf = 'B0200000002' from prueba.fac('f3')), 'Se puede elegir consumo aunque tenga RNC');
select prueba.guarda('c4', prueba.conduce('cons', 'F-1-R', 1));
select prueba.falla(format($$select conduce_facturar(%s, 'contado', 'efectivo', null, null, null, '01')$$, prueba.id('c4')), 'necesita RNC',
                    'Crédito fiscal exige RNC o cédula del cliente');
select prueba.guarda('c5', prueba.conduce('zf', 'F-1-R', 1));
select prueba.guarda('f5', (conduce_facturar(prueba.id('c5'), 'contado') ->> 'id')::bigint);
select prueba.ok((select ncf = 'B1400000001' and itbis = 0 and total = 200 from prueba.fac('f5')), 'Régimen especial: B14 sin ITBIS');
select prueba.guarda('f4', (conduce_facturar(prueba.id('c4'), 'contado') ->> 'id')::bigint);
select prueba.guarda('c6', prueba.conduce('cons', 'F-1-R', 1));
select prueba.falla(format($$select conduce_facturar(%s, 'contado')$$, prueba.id('c6')), 'No hay comprobantes B02',
                    'Secuencia agotada (1 a 3): no factura');
select prueba.ok((select estado = 'agotada' and quedan = 0 and usados = 3 from vista_ncf_secuencias where tipo = 'B02'),
                 'La secuencia muestra que se agotó');

-- Consumo de RD$ 250,000 o más necesita identificación
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select ncf_secuencia_registrar('B02', 4, 100);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
update piezas set precio = 300000 where referencia = 'F-1-R';
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c7', prueba.conduce('cons', 'F-1-R', 1));
select prueba.falla(format($$select conduce_facturar(%s, 'contado')$$, prueba.id('c7')), '250,000', 'Consumo de 250 mil o más lleva RNC o cédula');
select conduce_anular(prueba.id('c7'), 'Prueba');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
update piezas set precio = 200 where referencia = 'F-1-R';

-- Precio con ITBIS incluido
select prueba.como('ffffffff-0000-0000-0000-000000000001');
select plataforma_opciones(prueba.id('empA'), '{"precio_incluye_itbis": true}');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c8', prueba.conduce('cons', 'B-1-G', 1));
select prueba.guarda('f8', (conduce_facturar(prueba.id('c8'), 'contado') ->> 'id')::bigint);
select prueba.ok((select total = 200 and itbis = 30.51 and base = 169.49 and itbis_incluido from prueba.fac('f8')),
                 'Precio con ITBIS incluido: el total es el precio y el ITBIS se separa',
                 (select base || '+' || itbis || '=' || total from prueba.fac('f8')));
select prueba.como('ffffffff-0000-0000-0000-000000000001');
select plataforma_opciones(prueba.id('empA'), '{"precio_incluye_itbis": false}');

-- ══ DEVOLUCIÓN Y NOTA DE CRÉDITO (B04) ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('d2', (devolucion_registrar(prueba.id('f2'), 'defectuosa', 'Vino rota de fábrica',
          jsonb_build_array(jsonb_build_object('linea_id', (select min(id) from factura_lineas where factura_id = prueba.id('f2')), 'cantidad', 1)))
        ->> 'id')::bigint);
select prueba.ok((select base = 200 and itbis = 36 and total = 236 from devoluciones where id = prueba.id('d2')),
                 'La devolución devuelve también el ITBIS');
select prueba.guarda('n2', (nota_credito_registrar(prueba.id('d2')) ->> 'id')::bigint);
select prueba.ok((select ncf = 'B0400000001' and ncf_modificado = 'B0100000001' and base = 200 and itbis = 36 and monto = 236
                    from notas_credito where id = prueba.id('n2')), 'La nota de crédito lleva B04 y el NCF que modifica');
select prueba.ok((select saldo = 236 from vista_facturas where id = prueba.id('f2')), 'La nota rebaja la factura (472 − 236)');

-- ══ REPORTES DGII ══
select prueba.falla($$select dgii_607('2026-13')$$, 'No tiene permiso', 'Ventas no saca los reportes DGII');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select count(*) = 0 from jsonb_array_elements(dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) -> 'filas') x
                    where x ->> 'ncf' is null), 'El 607 solo trae comprobantes con NCF');
select prueba.falla($$select dgii_607('202613')$$, 'Período', 'Período AAAAMM válido');
select prueba.ok((select (r ->> 'facturas')::int = 6 and (r ->> 'notas_credito')::int = 1
                         and (r ->> 'itbis')::numeric = 36 + 72 + 72 + 0 + 36 + 30.51 - 36
                    from dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) r),
                 '607: facturas y notas de crédito del mes; el ITBIS neto resta las notas',
                 (select r::text from dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) r));
select prueba.ok((select x ->> 'rnc' = '130123456' and x ->> 'tipo_id' = '1' and (x ->> 'credito')::numeric = 472 and x ->> 'fecha' ~ '^\d{8}$'
                    from jsonb_array_elements(dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) -> 'filas') x
                   where x ->> 'ncf' = 'B0100000001'), '607: RNC sin guiones, tipo de identificación, venta a crédito y fecha AAAAMMDD');
select prueba.ok((select (x ->> 'efectivo')::numeric = 236 from jsonb_array_elements(dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) -> 'filas') x
                   where x ->> 'ncf' = 'B0200000001'), '607: contado en efectivo');
select prueba.ok((select x ->> 'ncf_modificado' = 'B0100000001' from jsonb_array_elements(dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) -> 'filas') x
                   where x ->> 'ncf' = 'B0400000001'), '607: la nota de crédito con su NCF modificado');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format($$select factura_anular(%s, 'Error', '99')$$, prueba.id('f4')), 'tipo de anulación', 'Tipo de anulación DGII válido');
select factura_anular(prueba.id('f4'), 'Se imprimió con error', '02');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select jsonb_array_length(r -> 'filas') = 1 and r -> 'filas' -> 0 ->> 'ncf' = (select ncf from prueba.fac('f4'))
                         and r -> 'filas' -> 0 ->> 'tipo_anulacion' = '02'
                    from dgii_608(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) r), '608: la factura anulada con su tipo de anulación');
select prueba.ok((select count(*) = 0 from jsonb_array_elements(dgii_607(to_char(now() at time zone 'America/Santo_Domingo', 'YYYYMM')) -> 'filas') x
                   where x ->> 'ncf' = (select ncf from prueba.fac('f4'))), 'La factura anulada sale del 607');

-- ══ e-CF ══
select prueba.como('ffffffff-0000-0000-0000-000000000001');
select plataforma_opciones(prueba.id('empA'), '{"comprobantes": "electronico"}');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla($$select ncf_secuencia_registrar('E32', 1, 99999999999)$$, 'muy largo', 'El e-CF tiene 10 dígitos');
select ncf_secuencia_registrar('E32', 1, 1000);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c9', prueba.conduce('cons', 'B-1-G', 1));
select prueba.guarda('f9', (conduce_facturar(prueba.id('c9'), 'contado') ->> 'id')::bigint);
select prueba.ok((select ncf = 'E320000000001' and ecf_estado = 'pendiente' from prueba.fac('f9')),
                 'e-CF: E32 de 13 caracteres, pendiente de envío a la DGII');

-- ══ PROFORMAS ══
select prueba.falla($$select proforma_guardar(null, null, '  ', '[]')$$, 'cliente', 'La proforma pide cliente o nombre');
select prueba.guarda('ret0', (select retenido from piezas where referencia = 'B-1-G'));
select prueba.guarda('p1', (proforma_guardar(null, null, 'Juan de paso', jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('B-1-G'), 'cantidad', 3))) ->> 'id')::bigint);
select prueba.ok((select numero = 1 and cliente = 'JUAN DE PASO' and subtotal = 600 and not vencida and estado = 'abierta'
                    from vista_proformas where id = prueba.id('p1')), 'Proforma P-00001 a nombre de un cliente de paso, no retiene');
select prueba.ok((select retenido = prueba.id('ret0') from piezas where referencia = 'B-1-G'), 'La proforma no retiene piezas');
select prueba.falla(format($$select proforma_convertir(%s)$$, prueba.id('p1')), 'Elija el cliente', 'Para convertirla hace falta un cliente de la cartera');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
update piezas set precio = 250 where referencia = 'B-1-G';
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('cp', (proforma_convertir(prueba.id('p1'), prueba.id('cons')) ->> 'id')::bigint);
select prueba.ok((select precio = 200 and cantidad = 3 from conduce_lineas where conduce_id = prueba.id('cp'))
                 and (select retenido = prueba.id('ret0') + 3 from piezas where referencia = 'B-1-G'),
                 'Convertida: el conduce retiene y respeta el precio cotizado (vigente)');
select prueba.ok((select estado = 'convertida' and conduce_numero is not null from vista_proformas where id = prueba.id('p1')),
                 'La proforma queda convertida con su conduce');
select prueba.falla(format($$select proforma_convertir(%s, %s)$$, prueba.id('p1'), prueba.id('cons')), 'convertida', 'No se convierte dos veces');
select prueba.guarda('p2', (proforma_guardar(null, prueba.id('rnc'), null, jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 1))) ->> 'id')::bigint);
select proforma_guardar(prueba.id('p2'), prueba.id('rnc'), null, jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 4)), 'Precio especial', 30);
select prueba.ok((select unidades = 4 and validez_dias = 30 and notas = 'Precio especial' from vista_proformas where id = prueba.id('p2')),
                 'Una proforma abierta se puede cambiar');
select prueba.falla(format($$select proforma_anular(%s, '')$$, prueba.id('p2')), 'motivo', 'Anular pide motivo');
select proforma_anular(prueba.id('p2'), 'El cliente compró en otro lado');
select prueba.ok((select estado = 'anulada' from proformas where id = prueba.id('p2')), 'Proforma anulada');

-- ══ RESUMEN ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select (r ->> 'itbis')::numeric > 0
                         and (r ->> 'ventas_netas')::numeric = (r ->> 'ventas')::numeric - (r ->> 'itbis')::numeric
                                                               - ((r ->> 'notas_credito')::numeric - (r ->> 'itbis_notas_credito')::numeric)
                         and (r ->> 'utilidad_bruta')::numeric = (r ->> 'ventas_netas')::numeric - (r ->> 'costo_ventas')::numeric
                    from finanzas_resumen((now() at time zone 'America/Santo_Domingo')::date - 1, (now() at time zone 'America/Santo_Domingo')::date) r),
                 'Resumen: ventas netas y utilidad sin ITBIS',
                 (select r::text from finanzas_resumen((now() at time zone 'America/Santo_Domingo')::date - 1, (now() at time zone 'America/Santo_Domingo')::date) r));

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from ncf_secuencias) + (select count(*) from proformas) + (select count(*) from vista_comprobantes) = 0,
                 'Otra empresa no ve secuencias, proformas ni comprobantes');
select prueba.falla($$select proforma_guardar(null, null, 'Alguien', '[]')$$, 'no está activada', 'Empresa sin proforma activada no puede hacerlas');
select prueba.falla(format($$select proforma_convertir(%s, null)$$, prueba.id('p1')), 'no existe', 'No convierte proformas ajenas');
select prueba.ok((select coalesce((r ->> 'facturas')::int, 0) = 0 from dgii_607(to_char(now(), 'YYYYMM')) r), 'El 607 de otra empresa no trae lo de A');
select prueba.como(null);
