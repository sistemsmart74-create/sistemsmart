-- ════════════════════════════════════════════════════════════════════════════
-- Fase 1 · Comprobaciones del esquema: inventario, conduces, facturas y permisos.
-- Se corre DENTRO de una transacción y quien lo llama hace ROLLBACK: no deja rastro.
-- Resultado: tabla prueba.r (todas ok = true).
--   Local:     node scripts/probar_local.mjs
--   Supabase:  python scripts/verificar_fase1.py   (cuando exista el proyecto)
-- ════════════════════════════════════════════════════════════════════════════

create schema prueba;
create table prueba.r (n int, ok boolean, prueba text, detalle text);
create table prueba.v (k text primary key, id bigint);
grant usage on schema prueba to authenticated;
grant all on all tables in schema prueba to authenticated;

create function prueba.ok(c boolean, m text, d text default null) returns void language sql as $$
  insert into prueba.r select coalesce(max(n), 0) + 1, coalesce(c, false), m, d from prueba.r
$$;
/** Ejecuta p_sql y espera un error que contenga p_frag. */
create function prueba.falla(p_sql text, p_frag text, m text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
    perform prueba.ok(false, m, 'no dio error');
  exception when others then
    perform prueba.ok(sqlerrm ilike '%' || p_frag || '%', m, sqlerrm);
  end;
end $$;
create function prueba.id(p_k text) returns bigint language sql stable as $$
  select id from prueba.v where k = p_k
$$;
create function prueba.guarda(p_k text, p_id bigint) returns bigint language sql as $$
  insert into prueba.v values (p_k, p_id) on conflict (k) do update set id = excluded.id returning id
$$;
/** Actúa como ese usuario (rol authenticated, como en Supabase). null = postgres. */
create function prueba.como(p_user uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  if p_user is not null then execute 'set local role authenticated'; end if;
end $$;
/** Arma [{pieza_id, cantidad, …}] a partir de pares clave → cantidad. */
create function prueba.lineas(p_k text, p_cant int, p_extra jsonb default '{}') returns jsonb
language sql stable as $$
  select jsonb_build_array(jsonb_build_object('pieza_id', prueba.id(p_k), 'cantidad', p_cant) || p_extra)
$$;
grant execute on all functions in schema prueba to authenticated;

-- Usuarios: A = empresa A (admin; ventas, almacén y consulta con sus permisos) · B = admin de la empresa B · P = plataforma
insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'ana@prueba.local'),
  ('aaaaaaaa-0000-0000-0000-000000000002', 'victor@prueba.local'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'alma@prueba.local'),
  ('aaaaaaaa-0000-0000-0000-000000000004', 'carlos@prueba.local'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'beto@prueba.local'),
  ('cccccccc-0000-0000-0000-000000000001', 'plataforma@prueba.local');
insert into plataforma_admins values ('cccccccc-0000-0000-0000-000000000001');

-- ── Plataforma ──
select prueba.como('cccccccc-0000-0000-0000-000000000001');
select prueba.guarda('empA', plataforma_crear_empresa('repuestos-a', 'Repuestos A'));
select prueba.guarda('empB', plataforma_crear_empresa('repuestos-b', 'Repuestos B'));
select prueba.ok((select count(*) from empresas) = 2, 'La plataforma ve la lista de empresas');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla($$select plataforma_crear_empresa('otra', 'Otra')$$, 'Solo la plataforma',
                    'Un usuario normal no crea empresas');

select prueba.como(null);
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Ana Admin',       'ana',    true,  '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Victor Ventas',   'victor', false, '{clientes,conduces,facturar}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Alma Almacen',    'alma',   false, '{entradas,preparar,editar_ubicacion}'),
  ('aaaaaaaa-0000-0000-0000-000000000004', prueba.id('empA'), 'Carlos Consulta', 'carlos', false, '{}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Beto Admin B',    'beto',   true,  '{}');

-- ── Catálogo (admin A) ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
with x as (insert into marcas (nombre) values ('Toyota') returning id) insert into prueba.v select 'toyota', id from x;
with x as (insert into modelos (marca_id, nombre) values (prueba.id('toyota'), 'Hilux') returning id)
  insert into prueba.v select 'hilux', id from x;
with x as (insert into modelos (marca_id, nombre) values (prueba.id('toyota'), 'Fortuner') returning id)
  insert into prueba.v select 'fortuner', id from x;
with x as (insert into modelos (marca_id, nombre, incluye)
           values (prueba.id('toyota'), 'Hilux/Fortuner', array[prueba.id('hilux'), prueba.id('fortuner')]) returning id)
  insert into prueba.v select 'hf', id from x;
select prueba.falla(format('insert into modelos (marca_id, nombre, incluye) values (%s, %L, array[%s]::bigint[])',
                           prueba.id('toyota'), 'Solo uno', prueba.id('hilux')),
                    'al menos dos', 'Un modelo combinado necesita al menos dos modelos');

with x as (insert into piezas (nombre, referencia, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, calidad, ubicacion)
           values ('Bumper  delantero', '52119-0K010-g', 'ty-bum-16', prueba.id('toyota'), prueba.id('hf'), 2016, 2020, 'genuina', 'tramo a-01')
           returning id) insert into prueba.v select 'p1', id from x;
with x as (insert into piezas (nombre, referencia, marca_id, modelo_id, anio_desde, anio_hasta, calidad, ubicacion)
           values ('Bumper delantero', '52119-0K010-R', prueba.id('toyota'), prueba.id('hilux'), 2016, 2020, null, 'A-02')
           returning id) insert into prueba.v select 'p2', id from x;
with x as (insert into piezas (nombre, referencia, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, calidad, ubicacion)
           values ('Faro izquierdo', '81170-0K010-U', 'FARO-HLX', prueba.id('toyota'), prueba.id('hilux'), 2012, 2015, 'usada', 'B-01')
           returning id) insert into prueba.v select 'p3', id from x;
select prueba.ok((select nombre || '|' || ubicacion || '|' || codigo_alterno from piezas where id = prueba.id('p1'))
                 = 'BUMPER DELANTERO|TRAMO A-01|TY-BUM-16', 'Nombre, ubicación y código se guardan limpios y en mayúsculas');
select prueba.ok((select existencia from piezas where id = prueba.id('p1')) = 0, 'La pieza nace con existencia 0');
select prueba.ok((select calidad from piezas where id = prueba.id('p2')) = 'reemplazo',
                 'La calidad sale del sufijo de la referencia (-R = reemplazo)');
select prueba.falla($$insert into piezas (nombre, referencia, calidad) values ('X', 'X-1-G', 'usada')$$,
                    'termina en -G', 'Sufijo y calidad no pueden contradecirse');
select prueba.falla($$insert into piezas (nombre, referencia) values ('X', 'X-1')$$,
                    'Elija la calidad', 'Sin sufijo, la calidad es obligatoria');
select prueba.falla($$insert into piezas (nombre, referencia, calidad, existencia) values ('X', 'X-1', 'original', 9)$$,
                    'permission denied', 'Nadie crea una pieza con existencia a mano');
select prueba.falla(format('update piezas set existencia = 50 where id = %s', prueba.id('p1')),
                    'permission denied', 'Ni el admin cambia la existencia a mano');
update piezas set ubicacion = 'tramo a-03' where id = prueba.id('p1');
select prueba.ok((select ubicacion from piezas where id = prueba.id('p1')) = 'TRAMO A-03', 'El admin cambia la ubicación');
update piezas set ubicacion = 'TRAMO A-01' where id = prueba.id('p1');
select prueba.ok((select count(*) from historial where tabla = 'piezas' and registro_id = prueba.id('p1')
                   and cambios ? 'ubicacion') = 2, 'El historial guarda cada cambio de ubicación');

-- ── Clientes (ventas) ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$insert into clientes (nombre, descuento) values ('Con descuento', 5)$$,
                    'permiso para poner descuentos', 'Ventas sin el permiso no pone descuentos');
with x as (insert into clientes (nombre, telefono, direccion)
           values ('Taller el Primo', '809-555-0001', 'Calle 1, Santo Domingo') returning id)
  insert into prueba.v select 'cli1', id from x;
with x as (insert into clientes (nombre) values ('Juan Pérez') returning id) insert into prueba.v select 'cli2', id from x;
select prueba.ok((select string_agg(codigo::text, ',' order by codigo) from clientes) = '1,2',
                 'Los clientes reciben código consecutivo (1, 2)');
select prueba.falla($$insert into piezas (nombre, referencia, calidad) values ('X', 'X-1', 'original')$$,
                    'row-level security', 'Ventas no crea piezas');
update piezas set ubicacion = 'Z-99' where id = prueba.id('p1');
select prueba.ok((select ubicacion from piezas where id = prueba.id('p1')) = 'TRAMO A-01',
                 'Ventas no cambia la pieza (solo el admin)');
select prueba.ok((select count(*) from historial) = 0, 'Ventas no ve el historial de cambios');
select prueba.falla(format('update clientes set descuento = 50 where id = %s', prueba.id('cli1')),
                    'permiso para poner descuentos', 'Ventas sin el permiso no cambia descuentos');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
update clientes set descuento = 10 where id = prueba.id('cli1');
select prueba.ok((select descuento from clientes where id = prueba.id('cli1')) = 10, 'El admin pone el 10 % de descuento');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla($$insert into clientes (nombre) values ('Otro')$$, 'row-level security', 'Consulta no crea clientes');

-- ── Entrada de Almacén, sin costo ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select entrada_registrar(%L)', prueba.lineas('p1', 5, '{"costo": 100}')),
                    'No tiene permiso para poner costo', 'Almacén no pone costo');
select prueba.guarda('e1', (entrada_registrar(prueba.lineas('p1', 5) || prueba.lineas('p2', 1), null, 'FAC-PROV-1') ->> 'id')::bigint);
select prueba.ok((select existencia from piezas where id = prueba.id('p1')) = 5
                 and (select estado from entradas where id = prueba.id('e1')) = 'pendiente_costo',
                 'La entrada de Almacén suma 5 y queda pendiente de costo');
select prueba.ok((select count(*) from movimientos where entrada_id = prueba.id('e1') and tipo = 'entrada') = 2,
                 'Cada línea de la entrada queda en el kardex');
select prueba.falla(format('select entrada_costear(%s, %L)', prueba.id('e1'), prueba.lineas('p1', 5, '{"costo":1,"margen":1}')),
                    'No tiene permiso', 'Almacén no costea');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli1'), prueba.lineas('p1', 1)),
                    'no tiene precio', 'No se vende una pieza sin precio');

-- ── El admin costea: 1000 + 30 % = 1300; la otra con precio fijo 750 ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select entrada_costear(prueba.id('e1'),
  prueba.lineas('p1', 5, '{"costo": 1000, "margen": 30}') || prueba.lineas('p2', 1, '{"costo": 500, "margen": 40, "precio": 750}'));
select prueba.ok((select precio from piezas where id = prueba.id('p1')) = 1300
                 and (select precio from piezas where id = prueba.id('p2')) = 750,
                 'Precio = costo + margen (1300) o el que pone el admin (750)');
select prueba.ok((select costo || '|' || margen from piezas_costos where pieza_id = prueba.id('p1')) = '1000.00|30.00'
                 and (select estado from entradas where id = prueba.id('e1')) = 'costeada',
                 'Costo y margen guardados; entrada costeada');
select prueba.ok((select count(*) from historial where tabla = 'piezas' and registro_id = prueba.id('p1') and cambios ? 'precio') = 1,
                 'El cambio de precio queda en el historial');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select count(*) from piezas_costos) = 0 and (select count(*) from entradas_costos) = 0,
                 'Almacén no ve costos ni márgenes');
update piezas set ubicacion = 'tramo c-07' where id = prueba.id('p3');
select prueba.ok((select ubicacion from piezas where id = prueba.id('p3')) = 'TRAMO C-07',
                 'Con el permiso de ubicación, Almacén cambia la ubicación');
select prueba.falla(format('update piezas set precio = 1 where id = %s', prueba.id('p1')), 'cambiar el precio',
                    'Pero no cambia el precio');
select prueba.falla(format('update piezas set nombre = %L where id = %s', 'OTRO', prueba.id('p1')), 'datos de la pieza',
                    'Ni los datos de la pieza');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000003', null, null, '{entradas,preparar,editar_ubicacion,costos}', null);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select count(*) from piezas_costos) = 2, 'Si el admin le da el permiso de costos, Almacén los ve');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000003', null, null, '{entradas,preparar,editar_ubicacion}', null);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select count(*) from piezas_costos) = 0, 'Y al quitárselo deja de verlos');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) from piezas_costos) = 0, 'Ventas no ve costos ni márgenes');
select prueba.falla(format('select * from precio_sugerir(%s, 1, 100, 30)', prueba.id('p1')),
                    'No tiene permiso', 'Ventas no puede calcular costos');

-- ── Conduce: 5 en inventario, conduce de 2 → quedan 3 disponibles ──
select prueba.guarda('c1', (conduce_crear(prueba.id('cli1'), prueba.lineas('p1', 2)) ->> 'id')::bigint);
select prueba.ok((select existencia || '|' || retenido from piezas where id = prueba.id('p1')) = '5|2'
                 and (select disponible from piezas_buscar(p_referencia => '52119-0K010') where id = prueba.id('p1')) = 3,
                 'Al crear el conduce se retienen 2 al momento: quedan 3 disponibles');
select prueba.ok(exists (select 1 from vista_retenciones where pieza_id = prueba.id('p1')
                          and conduce_id = prueba.id('c1') and cantidad = 2 and cliente_nombre = 'TALLER EL PRIMO'),
                 'La ficha dice en qué conduce y para qué cliente está retenida');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli1'), prueba.lineas('p1', 4)),
                    'Solo hay 3 disponible', 'No se retiene más de lo disponible');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli1'), prueba.lineas('p3', 1)),
                    'Solo hay 0 disponible', 'Sin existencia no se crea el conduce');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli1'), prueba.lineas('p1', 0)),
                    'mayor que cero', 'La cantidad debe ser mayor que cero');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli1'), prueba.lineas('p1', 1)),
                    'No tiene permiso', 'Consulta no crea conduces');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select conduce_facturar(%s)', prueba.id('c1')), 'No tiene permiso', 'Almacén no factura');
select conduce_preparar(prueba.id('c1'));
select prueba.ok((select estado from conduces where id = prueba.id('c1')) = 'preparado', 'Almacén marca el conduce como buscado');

-- ── Factura ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('f1', (conduce_facturar(prueba.id('c1')) ->> 'id')::bigint);
select prueba.ok((select numero = 1 and conduce_numero = 1 and subtotal = 2600 and descuento_monto = 260 and total = 2340
                    and cliente ->> 'nombre' = 'TALLER EL PRIMO' and empresa ->> 'nombre' = 'Repuestos A'
                    and registrado_nombre = 'Victor Ventas' and facturado_nombre = 'Victor Ventas'
                  from facturas where id = prueba.id('f1')),
                 'Factura 1 del conduce 1: copia de empresa y cliente, quién registró, 10 % de descuento (2,340)');
select prueba.ok((select referencia || '|' || descripcion || '|' || cantidad || '|' || importe
                  from factura_lineas where factura_id = prueba.id('f1')) = '52119-0K010-G|BUMPER DELANTERO|2|2600.00',
                 'La factura lleva referencia, descripción, cantidad e importe');
select prueba.ok((select existencia || '|' || retenido from piezas where id = prueba.id('p1')) = '3|0',
                 'Al facturar la pieza sale del inventario (5 → 3) y deja de estar retenida');
select prueba.ok(exists (select 1 from vista_ventas_pieza where pieza_id = prueba.id('p1')
                          and cliente_nombre = 'TALLER EL PRIMO' and factura_numero = 1),
                 'La ficha muestra a quién y cuándo se vendió');
select prueba.falla(format('select conduce_facturar(%s)', prueba.id('c1')), 'facturado', 'Un conduce no se factura dos veces');

-- ── Anular conduce: las piezas se liberan ──
select prueba.guarda('c2', (conduce_crear(prueba.id('cli2'), prueba.lineas('p1', 1) || prueba.lineas('p2', 1)) ->> 'id')::bigint);
select prueba.ok((select numero from conduces where id = prueba.id('c2')) = 2,
                 'Los conduces que fallaron no gastan número (va el 2)');
select prueba.falla(format('select conduce_anular(%s, %L)', prueba.id('c2'), ' '), 'motivo', 'Anular pide motivo');
select conduce_anular(prueba.id('c2'), 'El cliente desistió');
select prueba.ok((select sum(retenido) from piezas where id in (prueba.id('p1'), prueba.id('p2'))) = 0
                 and (select estado from conduces where id = prueba.id('c2')) = 'anulado',
                 'Al anular el conduce las piezas vuelven a estar disponibles');

-- ── Segunda factura y anulación de factura ──
select prueba.guarda('c3', (conduce_crear(prueba.id('cli2'), prueba.lineas('p2', 1)) ->> 'id')::bigint);
select prueba.guarda('f2', (conduce_facturar(prueba.id('c3')) ->> 'id')::bigint);
select prueba.ok((select numero from facturas where id = prueba.id('f2')) = 2
                 and (select existencia from piezas where id = prueba.id('p2')) = 0,
                 'La siguiente factura es la 2 (consecutiva)');
select prueba.falla(format('select factura_anular(%s, %L)', prueba.id('f2'), 'x'), 'No tiene permiso',
                    'Ventas no anula facturas');
select prueba.falla(format('update facturas set total = 1 where id = %s', prueba.id('f1')), 'permission denied',
                    'Una factura no se edita');
select prueba.falla('delete from facturas', 'permission denied', 'Una factura no se borra');
select prueba.falla(format('insert into movimientos (empresa_id, pieza_id, tipo, d_existencia, d_retenido, existencia_despues, retenido_despues) values (%s, %s, %L, 99, 0, 99, 0)',
                           prueba.id('empA'), prueba.id('p1'), 'entrada'),
                    'permission denied', 'Nadie escribe el kardex a mano');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select factura_anular(prueba.id('f2'), 'Devolvió la pieza');
select prueba.ok((select existencia from piezas where id = prueba.id('p2')) = 1
                 and (select anulada from facturas where id = prueba.id('f2'))
                 and (select estado from conduces where id = prueba.id('c3')) = 'anulado',
                 'Factura anulada: la pieza vuelve al inventario y el número 2 queda usado');

-- ── Ajuste de inventario ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c4', (conduce_crear(prueba.id('cli1'), prueba.lineas('p1', 2)) ->> 'id')::bigint);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla(format('select inventario_ajustar(%s, 1, %L)', prueba.id('p1'), 'Conteo'), 'retenida',
                    'Un ajuste no baja de lo que está retenido');
select prueba.falla(format('select inventario_ajustar(%s, 4, %L)', prueba.id('p1'), ''), 'motivo', 'El ajuste pide motivo');
select inventario_ajustar(prueba.id('p1'), 4, 'Conteo físico');
select prueba.ok((select existencia || '|' || retenido from piezas where id = prueba.id('p1')) = '4|2'
                 and exists (select 1 from movimientos where pieza_id = prueba.id('p1') and tipo = 'ajuste'
                              and d_existencia = 1 and motivo = 'Conteo físico'),
                 'El ajuste deja la existencia en 4 con su motivo en el kardex');

-- ── Entrada del admin con costo: costo promedio (4 a 1000 + 4 a 1200 = 1100) → precio 1430 ──
select prueba.ok((select costo_promedio || '|' || precio_sugerido from precio_sugerir(prueba.id('p1'), 4, 1200, 30)) = '1100.00|1430.00',
                 'Vista previa del costo promedio y del precio sugerido');
select prueba.guarda('e3', (entrada_registrar(prueba.lineas('p1', 4, '{"costo": 1200, "margen": 30}')) ->> 'id')::bigint);
select prueba.ok((select estado from entradas where id = prueba.id('e3')) = 'costeada'
                 and (select costo from piezas_costos where pieza_id = prueba.id('p1')) = 1100
                 and (select precio || '|' || existencia from piezas where id = prueba.id('p1')) = '1430.00|8',
                 'Entrada del admin: queda costeada, costo promedio 1100 y precio 1430');
select prueba.ok((select numero from entradas where id = prueba.id('e3')) = 2, 'Las entradas también son consecutivas');

-- ── Buscador (como ventas): una barra por dato ──
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'bumper')) = 2, 'Nombre: "bumper" trae las 2');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'búmper DELANTERO')) = 2, 'Ignora mayúsculas y acentos');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'bumper trasero')) = 0, 'Todas las palabras deben estar');
select prueba.ok((select string_agg(referencia, ',') from piezas_buscar(p_modelo => 'fortuner')) = '52119-0K010-G',
                 'Modelo Fortuner: solo la registrada HILUX/FORTUNER');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'bumper', p_modelo => 'hilux')) = 2,
                 'Modelo Hilux: salen la HILUX/FORTUNER y la HILUX sola');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'bumper', p_anio => 2017)) = 2,
                 'Año 2017 responde al rango 2016–2020');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'bumper', p_anio => 2021)) = 0, 'Año 2021 queda fuera');
select prueba.ok((select count(*) from piezas_buscar(p_anio => 2012)) = 1, 'Año 2012 (borde del rango 2012–2015)');
select prueba.ok((select string_agg(referencia, ',') from piezas_buscar(p_referencia => 'tybum16')) = '52119-0K010-G',
                 'Por código alterno, sin guiones ni mayúsculas');
select prueba.ok((select string_agg(referencia, ',') from piezas_buscar(p_referencia => '52119 0k010 r')) = '52119-0K010-R',
                 'Por referencia universal escrita con espacios');
select prueba.ok((select count(*) from piezas_buscar(p_referencia => '52119-0K010')) = 2,
                 'La referencia sin sufijo trae el mismo bumper en todas sus calidades');
select prueba.ok((select string_agg(calidad, ',') from piezas_buscar(p_referencia => '52119-0K010', p_calidad => 'reemplazo')) = 'reemplazo',
                 'Y el filtro de calidad deja solo una');
select prueba.ok((select ubicacion from piezas_buscar(p_referencia => 'FARO')) = 'TRAMO C-07',
                 'El resultado del buscador muestra la ubicación');
select prueba.ok((select string_agg(referencia, ',') from piezas_buscar(p_marca => 'toyota', p_calidad => 'usada')) = '81170-0K010-U',
                 'Marca + calidad');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'faro', p_con_existencia => true, p_sin_existencia => false)) = 0
                 and (select count(*) from piezas_buscar(p_nombre => 'faro', p_con_existencia => false, p_sin_existencia => true)) = 1,
                 'Casillas "Con existencia" / "Sin existencia"');
select prueba.ok((select count(*) from piezas_buscar(p_con_existencia => false, p_sin_existencia => false)) = 0,
                 'Las dos casillas apagadas: no trae nada');
select prueba.ok((select count(*) from vista_conduces) = 4 and
                 (select total from vista_conduces where id = prueba.id('c4')) = 2340,
                 'Lista de conduces con su total: guarda el precio de cuando se creó (2 × 1300 − 10 % = 2,340, aunque hoy valga 1430)');

-- ── Empresa B: no ve nada de A y numera desde 1 ──
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from piezas) + (select count(*) from clientes) + (select count(*) from conduces)
                 + (select count(*) from facturas) + (select count(*) from movimientos) + (select count(*) from usuarios
                   where empresa_id <> prueba.id('empB')) = 0,
                 'La empresa B no ve piezas, clientes, conduces, facturas ni movimientos de A');
select prueba.falla(format('select conduce_facturar(%s)', prueba.id('c4')), 'no existe', 'B no factura un conduce de A');
select prueba.falla(format('select conduce_anular(%s, %L)', prueba.id('c4'), 'x'), 'no existe', 'B no anula un conduce de A');
select prueba.falla(format('select conduce_crear(%s, %L)', prueba.id('cli1'), prueba.lineas('p1', 1)), 'Elija un cliente',
                    'B no usa clientes de A');
select prueba.falla(format('select entrada_registrar(%L)', prueba.lineas('p1', 1)), 'no existe en el inventario',
                    'B no da entrada a piezas de A');
select prueba.falla(format('select inventario_ajustar(%s, 99, %L)', prueba.id('p1'), 'x'), 'no existe', 'B no ajusta piezas de A');
with x as (insert into marcas (nombre) values ('Toyota') returning id) insert into prueba.v select 'bToyota', id from x;
select prueba.falla(format('insert into modelos (marca_id, nombre, incluye) values (%s, %L, array[%s, %s]::bigint[])',
                           prueba.id('bToyota'), 'Mezcla', prueba.id('hilux'), prueba.id('fortuner')),
                    'sencillos de esta empresa', 'B no combina modelos de A');
with x as (insert into piezas (nombre, referencia, calidad) values ('Filtro de aceite', '90915-YZZD1', 'reemplazo') returning id)
  insert into prueba.v select 'pb1', id from x;
select entrada_registrar(prueba.lineas('pb1', 10, '{"costo": 200, "margen": 50}'));
with x as (insert into clientes (nombre) values ('Cliente de B') returning id) insert into prueba.v select 'bcli', id from x;
select prueba.guarda('bc1', (conduce_crear(prueba.id('bcli'), prueba.lineas('pb1', 3)) ->> 'id')::bigint);
select prueba.guarda('bf1', (conduce_facturar(prueba.id('bc1')) ->> 'id')::bigint);
select prueba.ok((select codigo from clientes where id = prueba.id('bcli')) = 1
                 and (select numero from conduces where id = prueba.id('bc1')) = 1
                 and (select numero || '|' || total from facturas where id = prueba.id('bf1')) = '1|900.00',
                 'Cada empresa numera clientes, conduces y facturas desde 1 (B: 3 × 300 = 900)');
select prueba.ok((select count(*) from piezas_buscar(p_nombre => 'bumper')) = 0, 'El buscador de B no trae piezas de A');

-- ── Usuarios y empresa ──
select prueba.falla($$select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000002', null, true, null, null)$$,
                    'no es de esta empresa', 'B no cambia usuarios de A');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000002', null, true, null, null)$$,
                    'Solo el administrador', 'Ventas no se da admin');
update empresas set nombre = 'Hackeada';
select prueba.ok((select nombre from empresas) = 'Repuestos A', 'Ventas no cambia los datos de la empresa');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla($$select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000001', null, false, null, null)$$,
                    'No puede quitarse', 'El admin no se quita el admin a sí mismo');
select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000002', null, null, '{facturar,conduces,clientes,preparar,preparar}', null);
select prueba.ok((select permisos from usuarios where usuario = 'victor') = '{clientes,conduces,facturar,preparar}',
                 'El admin suma permisos a una persona (sin repetir)');
select prueba.falla($$select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000002', null, null, '{inventado}', null)$$,
                    'check', 'Solo se dan permisos que existen');
update empresas set telefono = '809-555-1234', pie_factura = 'Garantía de 30 días';
select prueba.ok((select telefono from empresas) = '809-555-1234', 'El admin cambia los datos de su empresa');
select usuario_actualizar('aaaaaaaa-0000-0000-0000-000000000004', null, null, null, false);
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.ok((select count(*) from piezas) = 0, 'Un usuario desactivado no ve nada');

select prueba.como('cccccccc-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from piezas) + (select count(*) from facturas) + (select count(*) from clientes) = 0,
                 'La plataforma no ve los datos de ninguna empresa');

select prueba.como(null);
