-- ════════════════════════════════════════════════════════════════════════════
-- Devoluciones, notas de crédito, clientes (incidencias, cierre, cotejos) y editar conduces (0010).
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
create function prueba.ex(p_ref text) returns int language sql stable as $$ select existencia from piezas where referencia = p_ref $$;
create function prueba.ret(p_ref text) returns int language sql stable as $$ select retenido from piezas where referencia = p_ref $$;
create function prueba.lin(p_fac text) returns bigint language sql stable as $$
  select min(id) from factura_lineas where factura_id = prueba.id(p_fac) $$;
create function prueba.conduce(p_cli text, p_ref text, p_cant int) returns bigint language sql as $$
  select (conduce_crear(prueba.id(p_cli), jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz(p_ref), 'cantidad', p_cant))) ->> 'id')::bigint
$$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'devol@a'), ('aaaaaaaa-0000-0000-0000-000000000004', 'fin@a'),
  ('aaaaaaaa-0000-0000-0000-000000000005', 'autoriza@a'), ('aaaaaaaa-0000-0000-0000-000000000006', 'editor@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{clientes,conduces,facturar}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Devol', 'devol', false, '{devoluciones}'),
  ('aaaaaaaa-0000-0000-0000-000000000004', prueba.id('empA'), 'Finanzas', 'fin', false, '{finanzas,cobros}'),
  ('aaaaaaaa-0000-0000-0000-000000000005', prueba.id('empA'), 'Autoriza', 'auto', false, '{autorizar_credito}'),
  ('aaaaaaaa-0000-0000-0000-000000000006', prueba.id('empA'), 'Editor', 'editor', false, '{editar_conduces,preparar}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Datos: 2 piezas con 20 unidades a 200 (costo 100 + 100 %); cliente con crédito y cliente con 10 % de descuento
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad) values ('BUMPER', 'B-1-G', 'genuina'), ('FARO', 'F-1-R', 'reemplazo');
select entrada_registrar(jsonb_agg(jsonb_build_object('pieza_id', id, 'cantidad', 20, 'costo', 100, 'margen', 100))) from piezas;
insert into clientes (nombre, credito_limite, credito_dias) values ('Taller Uno', 1000, 30);
insert into clientes (nombre, descuento) values ('Contado Dos', 10);
select prueba.guarda('cli1', id) from clientes where codigo = 1;
select prueba.guarda('cli2', id) from clientes where codigo = 2;

-- Factura de contado: 3 bumpers a 200 con 10 % = 540
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c1', prueba.conduce('cli2', 'B-1-G', 3));
select prueba.guarda('f1', (conduce_facturar(prueba.id('c1'), 'contado') ->> 'id')::bigint);

-- ══ DEVOLUCIONES ══
select prueba.falla(format($$select devolucion_registrar(%s, 'defectuosa', 'Vino rota de fábrica', '[{"linea_id": %s, "cantidad": 1}]')$$,
                    prueba.id('f1'), prueba.lin('f1')), 'No tiene permiso', 'Ventas no registra devoluciones (permiso devoluciones)');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format($$select devolucion_registrar(%s, 'defectuosa', 'mal', '[{"linea_id": %s, "cantidad": 1}]')$$,
                    prueba.id('f1'), prueba.lin('f1')), 'Explique', 'La devolución exige explicar qué pasó');
select prueba.falla(format($$select devolucion_registrar(%s, 'defectuosa', 'Vino rota de fábrica', '[{"linea_id": %s, "cantidad": 4}]')$$,
                    prueba.id('f1'), prueba.lin('f1')), 'solo puede devolver 3', 'No se devuelve más de lo facturado');
select prueba.guarda('d1', (devolucion_registrar(prueba.id('f1'), 'defectuosa', 'Vino rota de fábrica',
  jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('f1'), 'cantidad', 2, 'reingresa', true))) ->> 'id')::bigint);
select prueba.ok(prueba.ex('B-1-G') = 19, 'Lo que vuelve al inventario suma existencia (20 − 3 + 2)', prueba.ex('B-1-G')::text);
select prueba.ok((select numero = 1 and subtotal = 400 and descuento = 40 and total = 360 from devoluciones where id = prueba.id('d1')),
                 'Devolución D-00001: monto con la parte del descuento de la factura (400 − 10 % = 360)');
select prueba.ok((select tipo = 'devolucion' and d_existencia = 2 and devolucion_id = prueba.id('d1') and motivo ilike '%Defectuosa%rota%'
                    from movimientos where pieza_id = prueba.pz('B-1-G') order by id desc limit 1),
                 'El kardex de la pieza guarda la devolución con el motivo');
select prueba.falla(format($$select devolucion_registrar(%s, 'equivocada', 'No era la que pidió', '[{"linea_id": %s, "cantidad": 2}]')$$,
                    prueba.id('f1'), prueba.lin('f1')), 'solo puede devolver 1', 'Cuenta lo ya devuelto de la línea');
select prueba.guarda('d2', (devolucion_registrar(prueba.id('f1'), 'garantia', 'El faro se quemó en la primera semana',
  jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('f1'), 'cantidad', 1, 'reingresa', false))) ->> 'id')::bigint);
select prueba.ok(prueba.ex('B-1-G') = 19 and (select d_existencia = 0 and motivo ilike '%NO vuelve%' from movimientos
                   where pieza_id = prueba.pz('B-1-G') order by id desc limit 1),
                 'Dañada: no vuelve a la existencia, pero queda la constancia en el kardex');
select prueba.ok((select count(*) from vista_devoluciones_pieza where pieza_id = prueba.pz('B-1-G')) = 2
                 and (select string_agg(motivo, ',' order by numero) from vista_devoluciones_pieza where pieza_id = prueba.pz('B-1-G')) = 'defectuosa,garantia',
                 'La ficha de la pieza ve por qué la devuelven');
select prueba.ok((select unidades = 2 and reingresan = 2 and factura_numero = 1 and nota_id is null from vista_devoluciones where id = prueba.id('d1')),
                 'Vista de devoluciones: unidades, factura y sin nota de crédito todavía');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format($$select factura_anular(%s, 'Error')$$, prueba.id('f1')), 'devoluciones', 'Una factura con devoluciones no se anula');

-- ══ NOTAS DE CRÉDITO ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.guarda('nc1', (nota_credito_registrar(prueba.id('d1'), 'a_favor') ->> 'id')::bigint);
select prueba.ok((select numero = 1 and monto = 360 and destino = 'a_favor' from notas_credito where id = prueba.id('nc1')),
                 'Nota de crédito NC-00001 por el monto de la devolución');
select prueba.ok((select a_favor from vista_cxc where cliente_id = prueba.id('cli2')) = 360,
                 'Factura de contado ya pagada: la nota queda a favor del cliente');
select prueba.falla(format($$select nota_credito_registrar(%s)$$, prueba.id('d1')), 'ya tiene nota', 'Una devolución tiene una sola nota de crédito');
select prueba.guarda('nc2', (nota_credito_registrar(prueba.id('d2'), 'reembolso', null, 'efectivo') ->> 'id')::bigint);
select prueba.ok((select reembolsado = 180 and a_favor = 0 and cuenta_nombre = 'Caja general' from vista_notas_credito where id = prueba.id('nc2')),
                 'Reembolso: lo que sobra se le devuelve en dinero desde la caja');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.ok((select monto from vista_cuenta_movimientos where tipo = 'reembolso') = -180
                 and (select saldo from vista_cuentas where nombre = 'Caja general') = 540 - 180,
                 'El dinero devuelto sale de la caja');
select prueba.ok((select a_favor from vista_cxc where cliente_id = prueba.id('cli2')) = 360, 'Lo reembolsado no queda a favor');
select prueba.ok((select count(*) from vista_pagos where tipo = 'cobro') = 1 and (select count(*) from vista_pagos where tipo = 'nota_credito') = 2,
                 'Cobros y notas de crédito se distinguen');
select prueba.falla(format($$select pago_anular(%s, 'x')$$, (select id from pagos where nota_credito_id = prueba.id('nc1'))),
                    'nota de crédito', 'Un recibo de cobro no anula notas de crédito');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format($$select devolucion_anular(%s, 'Error de registro')$$, prueba.id('d1')), 'anule primero', 'No se anula una devolución con nota de crédito');
select nota_credito_anular(prueba.id('nc1'), 'Se hizo por error');
select prueba.ok((select a_favor from vista_cxc where cliente_id = prueba.id('cli2')) = 0, 'Anular la nota quita el saldo a favor');
select devolucion_anular(prueba.id('d1'), 'Se registró por error');
select prueba.ok(prueba.ex('B-1-G') = 17 and (select anulada from devoluciones where id = prueba.id('d1')),
                 'Anular la devolución saca otra vez lo que había entrado');

-- Nota de crédito a una factura a crédito pendiente: rebaja su saldo
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c2', prueba.conduce('cli1', 'F-1-R', 2));
select prueba.guarda('f2', (conduce_facturar(prueba.id('c2'), 'credito') ->> 'id')::bigint);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.guarda('d3', (devolucion_registrar(prueba.id('f2'), 'no_compatible', 'No le sirve al Corolla 2015',
  jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('f2'), 'cantidad', 1))) ->> 'id')::bigint);
select prueba.ok(((nota_credito_registrar(prueba.id('d3')) ->> 'a_factura')::numeric) = 200, 'La nota rebaja primero la factura de la devolución');
select prueba.ok((select saldo = 200 and devuelto = 200 and estado_pago = 'pendiente' from vista_facturas where id = prueba.id('f2')),
                 'Factura a crédito: saldo 400 − 200 de la nota');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.ok((select (r ->> 'notas_credito')::numeric = 380 and (r ->> 'cobrado')::numeric = 540
                         and (r ->> 'ventas_netas')::numeric = 540 + 400 - 380
                    from finanzas_resumen(_hoy(), _hoy()) r),
                 'Resumen: notas de crédito (sin anuladas), cobrado sin notas y ventas netas');

-- ══ CLIENTES: NOTAS, CIERRE ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select cliente_nota_agregar(prueba.id('cli2'), 'incidencia', 'Reclamó por la entrega tarde');
select prueba.ok((select count(*) from vista_cliente_notas where cliente_id = prueba.id('cli2') and creado_nombre = 'Ventas') = 1,
                 'Incidencia del cliente queda con quién la escribió');
select prueba.falla(format($$select cliente_nota_agregar(%s, 'cierre', 'Lo cierro yo')$$, prueba.id('cli2')), 'tipo', 'El cierre no se escribe como nota suelta');
select prueba.falla(format($$select cliente_cerrar(%s, 'Falta de pago reiterada')$$, prueba.id('cli2')), 'No tiene permiso', 'Ventas no cierra clientes');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla(format($$select cliente_cerrar(%s, 'No paga')$$, prueba.id('cli2')), 'Justifique', 'Cerrar exige justificación');
select cliente_cerrar(prueba.id('cli2'), 'Falta de pago reiterada');
select prueba.ok((select cerrado and cerrado_motivo = 'Falta de pago reiterada' from clientes where id = prueba.id('cli2'))
                 and exists (select 1 from cliente_notas where cliente_id = prueba.id('cli2') and tipo = 'cierre'),
                 'Cliente cerrado con motivo y constancia');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select prueba.conduce('cli2', 'F-1-R', 1)$$, 'CERRADO', 'A un cliente cerrado no se le hacen conduces');
select prueba.falla(format('update clientes set cerrado = false where id = %s', prueba.id('cli2')), 'permission', 'El cierre no se cambia a mano');

-- ══ COTEJOS DE CRÉDITO ══
select prueba.guarda('c3', prueba.conduce('cli1', 'F-1-R', 5));
select prueba.falla(format($$select conduce_facturar(%s, 'credito')$$, prueba.id('c3')), 'Pasar el límite', 'Pasa el límite (debe 200 + 1,000): pide autorización');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla(format($$select cliente_cotejo(%s, 'exceder_limite', true, 'Cliente de años')$$, prueba.id('cli1')), 'No tiene permiso', 'Finanzas sin el permiso no autoriza');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000005');
select cliente_cotejo(prueba.id('cli1'), 'exceder_limite', true, 'Cliente de años, pagó siempre');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('f3', (conduce_facturar(prueba.id('c3'), 'credito') ->> 'id')::bigint);
select prueba.ok(prueba.id('f3') is not null and (select count(*) from cliente_notas where cliente_id = prueba.id('cli1') and tipo = 'cotejo' and texto like 'Factura F-%límite%') = 1,
                 'Con el cotejo habilitado se factura y queda constancia de que se usó');
select prueba.como(null);
update facturas set vence = _hoy() - 5 where id = prueba.id('f2');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c4', prueba.conduce('cli1', 'F-1-R', 1));
select prueba.falla(format($$select conduce_facturar(%s, 'credito')$$, prueba.id('c4')), 'vencida', 'Con facturas vencidas no se factura a crédito');
select prueba.ok((select (r ->> 'vencidas')::int = 1 and (r ->> 'permite_exceder')::boolean and not (r ->> 'permite_vencidas')::boolean
                    from cliente_credito(prueba.id('cli1')) r), 'cliente_credito avisa vencidas y cotejos');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000005');
select prueba.falla(format($$select cliente_cotejo(%s, 'vencidas', true, 'Promete pagar', _hoy() - 1)$$, prueba.id('cli1')), 'ya pasó', 'La fecha límite del cotejo no puede ser pasada');
select cliente_cotejo(prueba.id('cli1'), 'vencidas', true, 'Promete pagar el viernes', _hoy() + 3);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((conduce_facturar(prueba.id('c4'), 'credito') ->> 'id') is not null, 'Con el cotejo «vencidas» se factura');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000005');
select cliente_cotejo(prueba.id('cli1'), 'vencidas', false, 'Ya no, no pagó');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c5', prueba.conduce('cli1', 'F-1-R', 1));
select prueba.falla(format($$select conduce_facturar(%s, 'credito')$$, prueba.id('c5')), 'vencida', 'Deshabilitado el cotejo, vuelve a bloquear');
select prueba.ok((conduce_facturar(prueba.id('c5'), 'contado') ->> 'id') is not null, 'De contado sí se le factura');

-- ══ EDITAR CONDUCES ══
select prueba.guarda('c6', prueba.conduce('cli1', 'B-1-G', 2));
select prueba.falla(format($$select conduce_editar(%s, null, '[{"pieza_id": %s, "cantidad": 1}]')$$, prueba.id('c6'), prueba.pz('B-1-G')),
                    'No tiene permiso', 'Ventas sin el permiso no edita conduces');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000006');
select conduce_preparar(prueba.id('c6'));
select conduce_editar(prueba.id('c6'), null, jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('B-1-G'), 'cantidad', 1),
                                                                jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 2)), 'Pasa mañana');
select prueba.ok(prueba.ret('B-1-G') = 1 and prueba.ret('F-1-R') = 2, 'Editar: lo que baja se libera y lo que sube se retiene',
                 prueba.ret('B-1-G') || ' / ' || prueba.ret('F-1-R'));
select prueba.ok((select estado = 'retenido' and notas = 'Pasa mañana' from conduces where id = prueba.id('c6')),
                 'Si cambian las piezas de uno ya buscado, vuelve a «por buscar»');
select prueba.ok((select detalle like '%Agregó F-1-R (2)%' and detalle like '%B-1-G: 2 → 1%' and usuario_nombre = 'Editor'
                    from vista_conduce_cambios where conduce_id = prueba.id('c6')), 'Cada edición queda escrita con quién la hizo');
select prueba.falla(format($$select conduce_editar(%s, null, '[{"pieza_id": %s, "cantidad": 1}, {"pieza_id": %s, "cantidad": 2}]', 'Pasa mañana')$$,
                    prueba.id('c6'), prueba.pz('B-1-G'), prueba.pz('F-1-R')), 'No hay cambios', 'Sin cambios no guarda');
select prueba.falla(format($$select conduce_editar(%s, null, '[{"pieza_id": %s, "cantidad": 999}]')$$, prueba.id('c6'), prueba.pz('B-1-G')),
                    'disponible', 'No retiene más de lo disponible');
select prueba.falla(format($$select conduce_editar(%s, %s, '[{"pieza_id": %s, "cantidad": 1}]')$$, prueba.id('c6'), prueba.id('cli2'), prueba.pz('B-1-G')),
                    'CERRADO', 'No se pasa el conduce a un cliente cerrado');
select prueba.falla(format($$select conduce_editar(%s, null, '[{"pieza_id": %s, "cantidad": 1}]')$$, prueba.id('c1'), prueba.pz('B-1-G')),
                    'sin facturar', 'Un conduce facturado no se edita');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select cliente_reabrir(prueba.id('cli2'), 'Pagó todo lo pendiente');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000006');
select conduce_editar(prueba.id('c6'), prueba.id('cli2'), jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 2)), 'Pasa mañana');
select prueba.ok((select cliente_id = prueba.id('cli2') and descuento = 10 from conduces where id = prueba.id('c6')) and prueba.ret('B-1-G') = 0,
                 'Cambiar el cliente toma su descuento; quitar una pieza la libera');

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from devoluciones) + (select count(*) from notas_credito) + (select count(*) from cliente_notas)
                 + (select count(*) from conduce_cambios) + (select count(*) from vista_notas_credito) = 0,
                 'Otra empresa no ve devoluciones, notas de crédito, notas de clientes ni cambios');
select prueba.falla(format($$select nota_credito_registrar(%s)$$, prueba.id('d3')), 'no existe', 'Otra empresa no hace notas de crédito ajenas');
select prueba.falla(format($$select cliente_cerrar(%s, 'Intento desde otra empresa')$$, prueba.id('cli1')), 'no existe', 'Otra empresa no cierra clientes ajenos');
select prueba.como(null);
