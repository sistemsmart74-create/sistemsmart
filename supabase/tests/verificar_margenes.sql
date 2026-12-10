-- ════════════════════════════════════════════════════════════════════════════
-- 0037: margen objetivo, piezas por debajo de su margen, ajuste de precios, el precio no baja solo
-- al recibir, % de gastos de cada contenedor. Transacción + ROLLBACK.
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
create function prueba.precio(p_ref text) returns numeric language sql stable security definer as $$
  select precio from piezas where id = prueba.pz(p_ref) $$;
create function prueba.costo(p_ref text) returns piezas_costos language sql stable security definer as $$
  select * from piezas_costos where pieza_id = prueba.pz(p_ref) $$;
create function prueba.fac(x jsonb default '{}') returns jsonb language sql immutable as $fac$
  select '{"factura": "F-1", "dias_credito": 30, "descuento": 0, "ncf": "E310000000001", "itbis_pct": 0}'::jsonb || x $fac$;
/** Orden en borrador de una sola pieza (costo en RD$ y margen). */
create function prueba.orden(p_ref text, p_costo numeric, p_margen numeric) returns bigint language sql as $$
  select (orden_guardar(null, prueba.id('prov'), null, null,
          jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz(p_ref), 'cantidad', 2, 'costo', p_costo, 'margen', p_margen))) ->> 'id')::bigint $$;
create function prueba.linea(p_orden bigint) returns bigint language sql stable security definer as $$
  select id from entradas_lineas where entrada_id = p_orden limit 1 $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'compras@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'ventas@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Compras', 'compras', false, '{entradas,costos}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Ventas', 'ventas', false, '{conduces}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- Piezas con costo 100 y margen objetivo 50 % (precio justo = 150), cada una con un precio distinto.
select prueba.como(null);
insert into piezas (empresa_id, nombre, referencia, calidad, precio) values
  (prueba.id('empA'), 'EN SU MARGEN', 'OK-1', 'reemplazo', 150),
  (prueba.id('empA'), 'PRECIO VIEJO', 'BAJO-1', 'reemplazo', 120),
  (prueba.id('empA'), 'PRECIO ALTO', 'ALTO-1', 'reemplazo', 200),
  (prueba.id('empA'), 'SIN PRECIO', 'CERO-1', 'reemplazo', 0),
  (prueba.id('empA'), 'BAJA EL COSTO', 'BAJA-1', 'reemplazo', 150),
  (prueba.id('empA'), 'SUBE EL COSTO', 'SUBE-1', 'reemplazo', 150),
  (prueba.id('empA'), 'ADMIN DECIDE', 'FIJO-1', 'reemplazo', 150),
  (prueba.id('empA'), 'CONTENEDOR', 'CONT-1', 'reemplazo', 150);
insert into piezas_costos (pieza_id, empresa_id, costo, margen)
select id, empresa_id, 100, 50 from piezas where empresa_id = prueba.id('empA');
insert into proveedores (empresa_id, nombre, origen, moneda) values (prueba.id('empA'), 'Suplidor Local', 'nacional', 'DOP');
select prueba.guarda('prov', id) from proveedores where nombre = 'Suplidor Local';

select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select ajuste_registrar('entrada', 'Existencia de prueba',
  jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('BAJO-1'), 'cantidad', 10),
                    jsonb_build_object('pieza_id', prueba.pz('CERO-1'), 'cantidad', 1)));

-- ══ POR DEBAJO DE SU MARGEN Y PODRÍAN BAJAR ══
select prueba.ok((select estado = 'bajo' and margen_real = 20 and precio_sugerido = 150 and diferencia = 30
                    from margenes_revisar() where referencia = 'BAJO-1'),
                 'Precio viejo: margen real 20 % contra objetivo 50 % → por debajo, sugerido 150');
select prueba.ok((select estado = 'bajo' and margen_real is null from margenes_revisar() where referencia = 'CERO-1'),
                 'Sin precio cuenta como por debajo de su margen');
select prueba.ok((select estado = 'alto' and precio_sugerido = 150 from margenes_revisar() where referencia = 'ALTO-1'),
                 'Precio por encima del margen objetivo → podría bajar');
select prueba.ok((select count(*) = 0 from margenes_revisar() where referencia = 'OK-1'), 'La pieza en su margen no sale');
select prueba.ok((select count(*) = 1 from margenes_revisar(p_tolerancia => 40) where referencia in ('BAJO-1', 'ALTO-1'))
                 and (select count(*) = 0 from margenes_revisar(p_tolerancia => 60) where referencia in ('BAJO-1', 'ALTO-1')),
                 'La tolerancia (puntos de margen) deja fuera las diferencias pequeñas');
select prueba.ok((select (r ->> 'bajo')::int = 2 and (r ->> 'bajo_con_existencia')::int = 2 and (r ->> 'alto')::int = 1
                         and (r ->> 'falta')::numeric = 10 * 30 + 1 * 150 from margenes_resumen() r),
                 'Resumen: 2 por debajo, 1 podría bajar; falta = existencia × (sugerido − precio)');

select prueba.ok((select jsonb_array_length(margenes_lista()) = 3
                    and exists (select 1 from jsonb_array_elements(margenes_lista()) e
                                 where e ->> 'referencia' = 'BAJO-1' and e ->> 'estado' = 'bajo' and (e ->> 'precio_sugerido')::numeric = 150)),
                 'margenes_lista: todas las filas en un solo valor (sin el tope de 1,000 filas de Supabase)');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla('select * from margenes_revisar()', 'permiso de costos', 'Sin el permiso de costos no ve los márgenes');
select prueba.falla('select margenes_lista()', 'permiso de costos', 'La lista tampoco sin el permiso de costos');

-- ══ AJUSTAR PRECIOS (SOLO EL ADMIN) ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) = 3 from margenes_revisar()), 'Quien tiene costos ve la revisión');
select prueba.falla(format('select precios_ajustar(array[%s], %L)', prueba.pz('BAJO-1'), 'Flete'), 'Solo el administrador',
                    'Quien no es admin no ajusta precios');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format('select precios_ajustar(array[%s], %L)', prueba.pz('BAJO-1'), ' '), 'motivo', 'El motivo es obligatorio');
select prueba.guarda('aj', (precios_ajustar(array[prueba.pz('BAJO-1'), prueba.pz('ALTO-1'), prueba.pz('OK-1')], 'Subió el flete') ->> 'id')::bigint);
select prueba.ok(prueba.precio('BAJO-1') = 150 and prueba.precio('ALTO-1') = 150 and prueba.precio('OK-1') = 150,
                 'Cada pieza queda en último costo + su margen objetivo');
select prueba.ok((select piezas = 2 and subieron = 1 and bajaron = 1 and motivo = 'Subió el flete' and creado_nombre = 'Admin'
                    from vista_precios_ajustes where id = prueba.id('aj'))
                 and (select count(*) = 2 from vista_precios_ajustes_lineas where ajuste_id = prueba.id('aj'))
                 and (select precio_anterior = 120 and precio_nuevo = 150 and costo = 100 and margen = 50
                        from vista_precios_ajustes_lineas where ajuste_id = prueba.id('aj') and referencia = 'BAJO-1'),
                 'Bitácora: quién, cuándo, motivo, precio anterior y nuevo; la que ya estaba en su precio no cuenta');
select prueba.falla(format('select precios_ajustar(array[%s], %L)', prueba.pz('OK-1'), 'Otra vez'), 'Ninguna',
                    'Si nada cambia, no deja un ajuste vacío');
select prueba.falla(format('insert into precios_ajustes (motivo) values (%L)', 'a mano'), 'permission denied',
                    'La bitácora no se escribe directo');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select count(*) = 0 from precios_ajustes_lineas), 'Sin costos no ve las líneas (traen el costo)');

-- ══ RECIBIR: EL PRECIO SIGUE AL COSTO SOLO HACIA ARRIBA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('oc_baja', prueba.orden('BAJA-1', 80, 50));
select ordenada_recibir(prueba.id('oc_baja'), null, '[]', prueba.fac());
select prueba.ok(prueba.precio('BAJA-1') = 150 and (prueba.costo('BAJA-1')).costo = 80 and (prueba.costo('BAJA-1')).margen = 50,
                 'Baja el costo (100 → 80): el precio NO baja solo; queda el costo nuevo y el margen objetivo');
select prueba.ok((select estado = 'alto' and precio_sugerido = 120 from margenes_revisar() where referencia = 'BAJA-1'),
                 'Y la pieza sale en «Podrían bajar» con el precio sugerido');
select prueba.guarda('oc_sube', prueba.orden('SUBE-1', 200, 50));
select ordenada_recibir(prueba.id('oc_sube'), null, '[]', prueba.fac());
select prueba.ok(prueba.precio('SUBE-1') = 300 and (prueba.costo('SUBE-1')).margen = 50,
                 'Sube el costo (100 → 200): el precio sube con su margen objetivo (300)');
select prueba.guarda('oc_fijo', prueba.orden('FIJO-1', 80, 50));
select ordenada_recibir(prueba.id('oc_fijo'), null,
  jsonb_build_array(jsonb_build_object('linea_id', prueba.linea(prueba.id('oc_fijo')), 'margen', 50)), prueba.fac());
select prueba.ok(prueba.precio('FIJO-1') = 120, 'Si el admin escribe el margen, se respeta aunque el precio baje');

-- ══ % DE GASTOS DE CADA CONTENEDOR ══
select prueba.guarda('oc_cont', prueba.orden('CONT-1', 100, 50));
select ordenada_recibir(prueba.id('oc_cont'), null, '[]', prueba.fac('{"flete": 50, "bl": "BL-1"}'));
select prueba.ok((select pct = 25 and bl = 'BL-1' and proveedor = 'Suplidor Local' and mercancia = 200
                    from gastos_importacion_historial() where entrada_id = prueba.id('oc_cont'))
                 and (select count(*) = 1 from gastos_importacion_historial()),
                 'Historial: % de gastos del contenedor (flete 50 ÷ mercancía 200 = 25 %); sin gastos no sale');
select prueba.ok(prueba.precio('CONT-1') = 187.5, 'El flete sube el costo (125) y el precio (187.50)');
select prueba.ok((select count(*) = 0 from gastos_importacion_historial(p_excluir => prueba.id('oc_cont'))),
                 'Se puede excluir la orden que se está recibiendo');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla('select * from gastos_importacion_historial()', 'permisos de compras', 'Sin compras ni costos no ve el historial');

-- ══ OTRA EMPRESA ══
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) = 0 from margenes_revisar()) and (select count(*) = 0 from vista_precios_ajustes)
                 and (select count(*) = 0 from gastos_importacion_historial()),
                 'Otra empresa no ve márgenes, ajustes ni contenedores ajenos');
select prueba.falla(format('select precios_ajustar(array[%s], %L)', prueba.pz('ALTO-1'), 'ajeno'), 'Ninguna',
                    'Otra empresa no cambia precios ajenos');
select prueba.como(null);
