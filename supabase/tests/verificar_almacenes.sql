-- ════════════════════════════════════════════════════════════════════════════
-- Almacenes, pedidos (PD) y transferencias (0029). Transacción + ROLLBACK.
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
-- Existencia y retenido de una pieza en un almacén: 'ex/ret'
create function prueba.en(p_ref text, p_alm text) returns text language sql stable security definer as $$
  select coalesce((select existencia || '/' || retenido from existencias where pieza_id = prueba.pz(p_ref) and almacen_id = prueba.id(p_alm)), '0/0') $$;
create function prueba.lin(p_ref text, p_cant int) returns jsonb language sql stable as $$
  select jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz(p_ref), 'cantidad', p_cant)) $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'vendedor@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'herrera@a'), ('aaaaaaaa-0000-0000-0000-000000000004', 'principal@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Vendedor', 'vende', false, '{conduces,editar_conduces}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Almacén Herrera', 'herrera', false, '{transferencias,editar_ubicacion}'),
  ('aaaaaaaa-0000-0000-0000-000000000004', prueba.id('empA'), 'Almacén Principal', 'princ', false, '{recibir_transferencias}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- ══ ALMACENES ══
select prueba.guarda('pri', (select id from almacenes where empresa_id = prueba.id('empA') and principal));
select prueba.ok(prueba.id('pri') is not null and (select nombre from almacenes where id = prueba.id('pri')) = 'PRINCIPAL',
                 'La empresa nace con su almacén PRINCIPAL');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select almacen_guardar(null, 'Herrera')$$, 'administrador', 'Solo el admin crea almacenes');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('her', almacen_guardar(null, ' herrera '));
select prueba.ok((select nombre from almacenes where id = prueba.id('her')) = 'HERRERA', 'El admin crea HERRERA (en mayúsculas)');
select prueba.falla($$select almacen_guardar(null, 'Herrera')$$, 'Ya hay un almacén', 'No se repite el nombre');
select prueba.falla(format('update almacenes set principal = false where id = %s', prueba.id('pri')), 'permission denied',
                    'Los almacenes no se escriben directo');

-- Piezas y mercancía: principal A 5, B 1; Herrera B 4, C 3.
insert into piezas (nombre, referencia, calidad, precio) values
  ('BUMPER', 'A-1-R', 'reemplazo', 100), ('FARO', 'B-1-R', 'reemplazo', 200), ('GUARDALODO', 'C-1-R', 'reemplazo', 50);
insert into clientes (nombre) values ('TALLER UNO');
select prueba.guarda('cli', (select id from clientes where nombre = 'TALLER UNO'));
select ajuste_registrar('entrada', 'Carga inicial de prueba', prueba.lin('A-1-R', 5) || prueba.lin('B-1-R', 1));
select ajuste_registrar('entrada', 'Carga inicial de Herrera', prueba.lin('B-1-R', 4) || prueba.lin('C-1-R', 3), prueba.id('her'));
select prueba.ok(prueba.en('B-1-R', 'pri') = '1/0' and prueba.en('B-1-R', 'her') = '4/0'
                 and (select existencia from piezas where id = prueba.pz('B-1-R')) = 5,
                 'Cada almacén tiene su existencia y la pieza guarda el total');
select prueba.ok((select almacen_id from ajustes order by id desc limit 1) = prueba.id('her')
                 and exists (select 1 from movimientos where pieza_id = prueba.pz('C-1-R') and almacen_id = prueba.id('her')
                                                       and alm_existencia_despues = 3 and existencia_despues = 3),
                 'El ajuste y su kardex dicen en qué almacén');
select prueba.falla(format($$select ajuste_registrar('salida', 'Salida de prueba larga', %L)$$, prueba.lin('C-1-R', -1)),
                    'Solo hay 0 disponible(s) de C-1-R', 'No se saca del principal lo que está en Herrera');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select ubicacion_cambiar(prueba.pz('B-1-R'), prueba.id('her'), 'h-01');
select ubicacion_cambiar(prueba.pz('B-1-R'), prueba.id('pri'), 'p-07');
select prueba.ok((select ubicacion from existencias where pieza_id = prueba.pz('B-1-R') and almacen_id = prueba.id('her')) = 'H-01'
                 and (select ubicacion from piezas where id = prueba.pz('B-1-R')) = 'P-07',
                 'Ubicación por almacén (la del principal es la de la pieza)');
select prueba.ok((select jsonb_agg(x - 'id') from jsonb_array_elements((select almacenes from piezas_buscar(p_referencia => 'B-1-R'))) x)
                   = '[{"almacen": "PRINCIPAL", "principal": true, "existencia": 1, "disponible": 1, "ubicacion": "P-07"},
                       {"almacen": "HERRERA", "principal": false, "existencia": 4, "disponible": 4, "ubicacion": "H-01"}]'::jsonb,
                 'El buscador muestra cuánto hay en cada almacén y dónde');

-- ══ PEDIDOS (PD) ══
select prueba.como(null);
update empresas set opciones = opciones || '{"ordenes": true}' where id = prueba.id('empA');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli'), prueba.lin('A-1-R', 1)),
                    'sale de un pedido', 'Con pedidos activados, el conduce no se crea directo');
select prueba.guarda('oc1', (pedido_guardar(null, prueba.id('cli'), prueba.lin('A-1-R', 2) || prueba.lin('B-1-R', 3)) ->> 'id')::bigint);
select prueba.ok((select numero from pedidos where id = prueba.id('oc1')) = 1 and prueba.en('A-1-R', 'pri') = '5/0',
                 'El pedido PD-00001 se guarda en borrador y no retiene');
select prueba.ok((pedido_aplicar(prueba.id('oc1')) ->> 'transferencia')::int = 1, 'Al aplicar pide transferencia TR con el mismo número');
select prueba.ok(prueba.en('A-1-R', 'pri') = '5/2' and prueba.en('B-1-R', 'pri') = '1/1' and prueba.en('B-1-R', 'her') = '4/2',
                 'Retiene en el principal lo que hay y en Herrera lo que se trae');
select prueba.guarda('tr1', (select id from traslados where pedido_id = prueba.id('oc1')));
select prueba.ok((select numero || estado || origen_id from traslados where id = prueba.id('tr1')) = '1en_proceso' || prueba.id('her'),
                 'TR-00001 en proceso desde HERRERA');
select prueba.falla(format('select pedido_conducir(%s)', prueba.id('oc1')), 'todavía no se ha recibido',
                    'Sin recibir la transferencia no hay conduce');
select prueba.guarda('oc2', (pedido_guardar(null, prueba.id('cli'), prueba.lin('C-1-R', 10)) ->> 'id')::bigint);
select prueba.falla(format('select pedido_aplicar(%s)', prueba.id('oc2')), 'No hay suficiente C-1-R',
                    'No se pide más de lo que hay entre los almacenes');
select pedido_anular(prueba.id('oc2'), 'Pedido de más');

-- ══ TRANSFERENCIA: Herrera la imprime y la despacha; el principal da el recibido ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select count(*) from vista_traslados where estado = 'en_proceso') = 1, 'Herrera ve la transferencia pendiente');
select traslado_impresa(prueba.id('tr1'));
select prueba.ok((select ubicacion || ' ' || cantidad from vista_traslado_lineas where traslado_id = prueba.id('tr1')) = 'H-01 2',
                 'La impresión trae la pieza, la cantidad y la ubicación en Herrera');
select prueba.falla(format('select traslado_recibir(%s)', prueba.id('tr1')), 'permiso', 'Herrera no da el recibido');
select traslado_en_camino(prueba.id('tr1'));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla(format('select traslado_en_camino(%s)', prueba.id('tr1')), 'permiso', 'El principal no la despacha');
select traslado_recibir(prueba.id('tr1'));
select prueba.ok(prueba.en('B-1-R', 'pri') = '3/3' and prueba.en('B-1-R', 'her') = '2/0'
                 and (select existencia || '/' || retenido from piezas where id = prueba.pz('B-1-R')) = '5/3',
                 'Al recibir, la pieza pasa sola al principal y sigue retenida para el pedido');
select prueba.ok((select count(*) from movimientos where traslado_id = prueba.id('tr1') and tipo = 'transferencia') = 2,
                 'El kardex anota la salida de Herrera y la entrada al principal');
select prueba.falla(format('select traslado_recibir(%s)', prueba.id('tr1')), 'está recibida', 'No se recibe dos veces');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c1', (pedido_conducir(prueba.id('oc1')) ->> 'id')::bigint);
select prueba.ok((select pedido_id from conduces where id = prueba.id('c1')) = prueba.id('oc1')
                 and (select estado from pedidos where id = prueba.id('oc1')) = 'conducida',
                 'El conduce queda anclado al pedido');
select prueba.ok(prueba.en('A-1-R', 'pri') = '5/2' and prueba.en('B-1-R', 'pri') = '3/3'
                 and (select sum(cantidad) from conduce_lineas where conduce_id = prueba.id('c1')) = 5,
                 'Lo retenido pasa del pedido al conduce');
select prueba.falla(format('select conduce_editar(%s, null, %L)', prueba.id('c1'), prueba.lin('A-1-R', 3) || prueba.lin('B-1-R', 3)),
                    'haga otro pedido', 'El conduce de un pedido no sube piezas');

-- ══ EXTRAVÍO: se saca de la TR, se recibe y se quita del pedido ══
select prueba.guarda('oc3', (pedido_guardar(null, prueba.id('cli'), prueba.lin('C-1-R', 2)) ->> 'id')::bigint);
select pedido_aplicar(prueba.id('oc3'));
select prueba.guarda('tr3', (select id from traslados where pedido_id = prueba.id('oc3')));
select prueba.ok((select numero from traslados where id = prueba.id('tr3')) = 3,
                 'La TR toma el número de su pedido (el PD-00002 se anuló sin transferencia)');
select prueba.falla(format($$select pedido_quitar(%s, %L, 'Ya no la quiere')$$, prueba.id('oc3'), prueba.lin('C-1-R', 1)),
                    'todavía viene en la transferencia', 'Lo que viene en la transferencia se saca primero de ella');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format($$select traslado_editar(%s, %L, 'Más')$$, prueba.id('tr3'), prueba.lin('C-1-R', 5)),
                    'más de lo pedido', 'No se manda más de lo pedido');
select traslado_editar(prueba.id('tr3'), prueba.lin('C-1-R', 1), 'Extraviada en Herrera');
select prueba.ok(prueba.en('C-1-R', 'her') = '3/1', 'Lo sacado deja de estar retenido en Herrera');
select traslado_en_camino(prueba.id('tr3'));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select traslado_recibir(prueba.id('tr3'));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select pedido_conducir(%s)', prueba.id('oc3')), 'Faltan 1 de C-1-R',
                    'Con un faltante no hay conduce hasta quitarlo del pedido');
select pedido_quitar(prueba.id('oc3'), prueba.lin('C-1-R', 1), 'Extraviada en Herrera');
select prueba.ok((pedido_conducir(prueba.id('oc3')) ->> 'id') is not null and prueba.en('C-1-R', 'pri') = '1/1',
                 'Quitado el faltante, el conduce sale con lo que llegó');

-- ══ PEDIDO SIN TRANSFERENCIA Y ANULACIONES ══
select prueba.guarda('oc4', (pedido_guardar(null, prueba.id('cli'), prueba.lin('A-1-R', 1)) ->> 'id')::bigint);
select prueba.ok((pedido_aplicar(prueba.id('oc4')) ->> 'transferencia') is null
                 and not exists (select 1 from traslados where pedido_id = prueba.id('oc4')),
                 'Si todo está en el principal no hay transferencia');
select prueba.guarda('c4', (pedido_conducir(prueba.id('oc4')) ->> 'id')::bigint);
select conduce_anular(prueba.id('c4'), 'Cliente canceló');
select prueba.ok((select estado from pedidos where id = prueba.id('oc4')) = 'anulada' and prueba.en('A-1-R', 'pri') = '5/2',
                 'Anular el conduce anula su pedido y suelta las piezas');

select prueba.guarda('oc5', (pedido_guardar(null, prueba.id('cli'), prueba.lin('B-1-R', 2)) ->> 'id')::bigint);
select pedido_aplicar(prueba.id('oc5'));
select prueba.ok(prueba.en('B-1-R', 'her') = '2/2', 'PD-00005 retiene en Herrera');
select pedido_anular(prueba.id('oc5'), 'Se equivocó de pieza');
select prueba.ok(prueba.en('B-1-R', 'her') = '2/0'
                 and (select estado from traslados where pedido_id = prueba.id('oc5')) = 'anulada',
                 'Anular la orden suelta lo retenido y anula su transferencia');

-- ══ ABASTECIMIENTO (TA): numeración propia, la mercancía llega libre ══
select prueba.falla(format('select abastecimiento_crear(%s, %s, %L)', prueba.id('her'), prueba.id('pri'), prueba.lin('C-1-R', 1)),
                    'permiso', 'El vendedor no hace transferencias de abastecimiento');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select abastecimiento_crear(%s, %s, %L)', prueba.id('her'), prueba.id('her'), prueba.lin('C-1-R', 1)),
                    'distintos', 'Origen y destino distintos');
select prueba.falla(format('select abastecimiento_crear(%s, %s, %L)', prueba.id('her'), prueba.id('pri'), prueba.lin('C-1-R', 5)),
                    'Solo hay 2 disponible(s) de C-1-R', 'No se manda más de lo disponible en el origen');
select prueba.guarda('ta1', (abastecimiento_crear(prueba.id('her'), prueba.id('pri'), prueba.lin('C-1-R', 2), 'Surtir el principal') ->> 'id')::bigint);
select prueba.ok((select documento from vista_traslados where id = prueba.id('ta1')) = 'TA-00001'
                 and (select count(*) from traslados where numero = 1) = 2,
                 'TA-00001: su propia numeración, aparte de las TR de las órdenes');
select prueba.ok(prueba.en('C-1-R', 'her') = '2/2', 'Al crearla se aparta en el almacén de origen');
select prueba.falla(format($$select traslado_anular(%s, 'x')$$, prueba.id('tr1')), 'anule el pedido',
                    'La TR de una orden no se anula sola');
select traslado_en_camino(prueba.id('ta1'));
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select traslado_recibir(prueba.id('ta1'));
select prueba.ok(prueba.en('C-1-R', 'her') = '0/0' and prueba.en('C-1-R', 'pri') = '3/1',
                 'Al recibirla la mercancía queda LIBRE en el destino');
select prueba.ok((select count(*) from vista_traslado_cambios where traslado_id = prueba.id('ta1')) = 3,
                 'Bitácora de la transferencia: creada, en camino, recibida');
-- El principal también abastece a Herrera (cualquier dirección)
select prueba.guarda('ta2', (abastecimiento_crear(prueba.id('pri'), prueba.id('her'), prueba.lin('A-1-R', 1)) ->> 'id')::bigint);
select prueba.ok((select numero from traslados where id = prueba.id('ta2')) = 2 and prueba.en('A-1-R', 'pri') = '5/3',
                 'TA-00002 desde el principal, apartada ahí');
select traslado_anular(prueba.id('ta2'), 'Ya no hace falta');
select prueba.ok(prueba.en('A-1-R', 'pri') = '5/2' and (select estado from traslados where id = prueba.id('ta2')) = 'anulada',
                 'Anular la de abastecimiento suelta lo apartado');

-- ══ DESACTIVAR Y OTRA EMPRESA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format($$select almacen_guardar(%s, 'HERRERA', false)$$, prueba.id('her')), 'todavía tiene mercancía',
                    'No se desactiva un almacén con mercancía');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from almacenes) = 1 and (select count(*) from existencias) = 0
                 and (select count(*) from pedidos) + (select count(*) from traslados) + (select count(*) from vista_pedidos) = 0,
                 'Otra empresa solo ve su principal y nada de órdenes ni transferencias');
select prueba.falla(format('select traslado_recibir(%s)', prueba.id('tr1')), 'no existe', 'Otra empresa no toca una transferencia ajena');
select prueba.falla(format('select pedido_anular(%s, %L)', prueba.id('oc3'), 'x'), 'no existe', 'Otra empresa no toca un pedido ajeno');
select prueba.como(null);
