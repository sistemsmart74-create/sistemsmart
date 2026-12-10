-- ════════════════════════════════════════════════════════════════════════════
-- Datos de ejemplo para la VISTA PREVIA local (web en modo demo, sin Supabase).
-- No se aplica nunca en producción. Empresa ficticia, piezas y clientes inventados.
-- Se carga como postgres después de supabase/tests/_supabase_local.sql y las migraciones.
-- ════════════════════════════════════════════════════════════════════════════

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@demo.local'),
  ('00000000-0000-0000-0000-0000000000a2', 'ventas@demo.local'),
  ('00000000-0000-0000-0000-0000000000a3', 'almacen@demo.local'),
  ('00000000-0000-0000-0000-0000000000a4', 'consulta@demo.local'),
  ('00000000-0000-0000-0000-0000000000f1', 'superusuario@plataforma.local');
-- Superusuario de la plataforma (quien vende el sistema): configura empresas y campos; no ve sus datos.
insert into plataforma_admins values ('00000000-0000-0000-0000-0000000000f1');

insert into empresas (slug, nombre, rnc, telefono, whatsapp, direccion, pie_factura)
values ('demo', 'Empresa Demo', '1-01-00000-1', '809-000-0000', '809-000-0000',
        'Av. Principal #1, Santo Domingo', 'Gracias por su compra.');
-- Opciones que decide el superusuario: esta empresa está registrada (ITBIS aparte, NCF tradicional) y usa proformas.
update empresas set opciones = '{"itbis": true, "itbis_tasa": 18, "precio_incluye_itbis": false, "comprobantes": "tradicional", "proforma": true}'
 where slug = 'demo';

insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('00000000-0000-0000-0000-0000000000a1', 1, 'Administrador', 'admin',    true,  '{}'),
  ('00000000-0000-0000-0000-0000000000a2', 1, 'María Ventas',  'maria',    false, '{clientes,conduces,facturar,cobros}'),
  ('00000000-0000-0000-0000-0000000000a3', 1, 'Pedro Almacén', 'pedro',    false, '{entradas,preparar,editar_ubicacion,transferencias,recibir_transferencias}'),
  ('00000000-0000-0000-0000-0000000000a4', 1, 'Luisa Consulta','luisa',    false, '{}');

-- Todo lo demás lo hace el administrador, con sus permisos (pasa por RLS y triggers).
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;

insert into marcas (nombre, codigo) values ('Toyota', 'TY'), ('Honda', 'HD'), ('Nissan', 'NS'), ('Hyundai', 'HY'), ('Kia', null), ('Mitsubishi', 'MB');
insert into modelos (marca_id, nombre)
select m.id, x.modelo from (values
  ('Toyota', 'Hilux'), ('Toyota', 'Fortuner'), ('Toyota', 'Corolla'), ('Toyota', 'RAV4'), ('Toyota', 'Land Cruiser Prado'),
  ('Honda', 'Civic'), ('Honda', 'CR-V'), ('Honda', 'Accord'),
  ('Nissan', 'Frontier'), ('Nissan', 'Sentra'), ('Nissan', 'X-Trail'),
  ('Hyundai', 'Tucson'), ('Hyundai', 'Elantra'), ('Hyundai', 'Santa Fe'),
  ('Kia', 'Sportage'), ('Kia', 'Sorento'), ('Kia', 'Picanto'),
  ('Mitsubishi', 'L200'), ('Mitsubishi', 'Montero Sport')
) x(marca, modelo) join marcas m on m.nombre = upper(x.marca);
insert into modelos (marca_id, nombre, incluye)
select (select id from marcas where nombre = 'TOYOTA'), 'Hilux/Fortuner',
       array[(select id from modelos where nombre = 'HILUX'), (select id from modelos where nombre = 'FORTUNER')];
insert into modelos (marca_id, nombre, incluye)
select (select id from marcas where nombre = 'HYUNDAI'), 'Tucson/Sportage',
       array[(select id from modelos where nombre = 'TUCSON'), (select id from modelos where nombre = 'SPORTAGE')];

insert into proveedores (nombre, telefono) values ('Importadora del Caribe', '809-111-2222'), ('Distribuidora Oriental', '809-333-4444');

-- Piezas: nombre, referencia (con sufijo de calidad), código alterno, marca, modelo, años, ubicación
insert into piezas (nombre, referencia, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, ubicacion)
select x.nombre, x.ref, x.alt, ma.id, mo.id, x.desde, x.hasta, x.ubic
from (values
  ('Bumper delantero',          '52119-0K010-G', 'TY-BUM-16',  'Toyota',  'HILUX/FORTUNER', 2016, 2020, 'TRAMO A-01'),
  ('Bumper delantero',          '52119-0K010-R', 'TY-BUM-16R', 'Toyota',  'HILUX',          2016, 2020, 'TRAMO A-02'),
  ('Bumper delantero',          '52119-0K010-U', null,         'Toyota',  'HILUX',          2016, 2020, 'TRAMO A-03'),
  ('Bumper trasero',            '52159-0K130-R', null,         'Toyota',  'HILUX',          2016, 2020, 'TRAMO A-04'),
  ('Faro delantero izquierdo',  '81170-0K010-G', 'FARO-HLX-I', 'Toyota',  'HILUX',          2012, 2015, 'TRAMO B-01'),
  ('Faro delantero derecho',    '81130-0K010-G', 'FARO-HLX-D', 'Toyota',  'HILUX',          2012, 2015, 'TRAMO B-02'),
  ('Parrilla',                  '53100-0K700-R', null,         'Toyota',  'FORTUNER',       2016, 2020, 'TRAMO A-05'),
  ('Retrovisor derecho',        '87910-0K360-R', 'RET-HF-D',   'Toyota',  'HILUX/FORTUNER', 2016, 2022, 'TRAMO C-01'),
  ('Filtro de aceite',          '90915-YZZD1-G', 'FO-TOY-01',  'Toyota',  null,             null, null, 'TRAMO D-01'),
  ('Filtro de aire',            '17801-0C010-R', null,         'Toyota',  'HILUX',          2005, 2015, 'TRAMO D-02'),
  ('Pastillas de freno delanteras', '04465-0K290-G', 'PF-HLX',  'Toyota',  'HILUX',          2016, 2023, 'TRAMO D-03'),
  ('Bumper delantero',          '52119-02N00-R', null,         'Toyota',  'COROLLA',        2014, 2016, 'TRAMO A-06'),
  ('Guardafango delantero izquierdo', '53812-02390-R', null,   'Toyota',  'COROLLA',        2014, 2018, 'TRAMO A-07'),
  ('Bumper delantero',          '71101-TBA-A00-R', 'HON-BUM-C','Honda',   'CIVIC',          2016, 2018, 'TRAMO E-01'),
  ('Faro delantero izquierdo',  '33150-TBA-A01-G', null,       'Honda',   'CIVIC',          2016, 2021, 'TRAMO E-02'),
  ('Amortiguador delantero',    '51611-T0A-R01-R', 'AM-CRV',   'Honda',   'CR-V',           2012, 2016, 'TRAMO F-01'),
  ('Radiador',                  '19010-5A2-A01-R', null,       'Honda',   'ACCORD',         2013, 2017, 'TRAMO F-02'),
  ('Bumper delantero',          '62022-4KA0A-R', null,         'Nissan',  'FRONTIER',       2015, 2021, 'TRAMO G-01'),
  ('Espejo retrovisor izquierdo','96302-3SG0A-U', null,        'Nissan',  'SENTRA',         2013, 2019, 'TRAMO G-02'),
  ('Bumper delantero',          '86511-D3000-R', 'HY-TUC-B',   'Hyundai', 'TUCSON/SPORTAGE',2016, 2018, 'TRAMO H-01'),
  ('Faro trasero derecho',      '92402-D3100-G', null,         'Hyundai', 'TUCSON',         2016, 2018, 'TRAMO H-02'),
  ('Capó',                      '66400-F2000-R', null,         'Hyundai', 'ELANTRA',        2016, 2020, 'TRAMO H-03'),
  ('Bumper trasero',            '86612-3W000-U', null,         'Kia',     'SPORTAGE',       2011, 2015, 'TRAMO H-04'),
  ('Parabrisas',                'MR-L200-PB-R',  null,         'Mitsubishi','L200',         2015, 2022, 'TRAMO J-01')
) x(nombre, ref, alt, marca, modelo, desde, hasta, ubic)
join marcas ma on upper(ma.nombre) = upper(x.marca)
left join modelos mo on mo.nombre = x.modelo and mo.marca_id = ma.id;

-- Una entrada con costo y margen (el sistema calcula el precio). Algunas quedan en 0 a propósito.
select entrada_registrar(
  (select jsonb_agg(jsonb_build_object('pieza_id', p.id, 'cantidad', x.cant, 'costo', x.costo, 'margen', 35))
     from (values
       ('52119-0K010-G', 5, 9500), ('52119-0K010-R', 8, 4200), ('52119-0K010-U', 2, 3000),
       ('52159-0K130-R', 3, 3900), ('81170-0K010-G', 4, 7800), ('81130-0K010-G', 2, 7800),
       ('53100-0K700-R', 6, 2600), ('87910-0K360-R', 10, 1850), ('90915-YZZD1-G', 40, 260),
       ('17801-0C010-R', 25, 340), ('04465-0K290-G', 12, 2100), ('52119-02N00-R', 4, 3600),
       ('71101-TBA-A00-R', 3, 4100), ('33150-TBA-A01-G', 1, 11200), ('51611-T0A-R01-R', 6, 2900),
       ('19010-5A2-A01-R', 2, 5600), ('62022-4KA0A-R', 3, 4400), ('86511-D3000-R', 4, 4300),
       ('92402-D3100-G', 2, 5100), ('86612-3W000-U', 1, 2500), ('MR-L200-PB-R', 2, 8900)
     ) x(ref, cant, costo)
     join piezas p on p.referencia = x.ref),
  (select id from proveedores where nombre = 'IMPORTADORA DEL CARIBE' or nombre = 'Importadora del Caribe' limit 1),
  'FAC-00981', 'Carga inicial de ejemplo');

-- Márgenes (0037): cuatro piezas con el precio de antes de que subiera el flete (por debajo de su margen)
-- y una con el precio puesto a mano por encima (podría bajar). Se cambia el precio, no el costo: la contabilidad sigue cuadrada.
select set_config('inv.rpc', '1', false);
update piezas set precio = round(precio * 0.8, 2) where referencia in ('52119-0K010-G', '53100-0K700-R', '87910-0K360-R', '04465-0K290-G');
update piezas set precio = round(precio * 1.25, 2) where referencia = '81170-0K010-G';
select set_config('inv.rpc', '0', false);

insert into clientes (nombre, rnc_cedula, telefono, whatsapp, direccion, descuento) values
  ('Taller El Primo',         '001-1234567-8', '809-555-0101', '809-555-0101', 'Calle Duarte #45, Santiago', 10),
  ('Auto Servicio Méndez',    '131-00000-1',   '829-555-0202', '829-555-0202', 'Av. 27 de Febrero #200, Santo Domingo', 5),
  ('Juan Pérez',              '402-0000000-1', '849-555-0303', null,           'Los Alcarrizos', 0);

-- Comprobantes fiscales autorizados (números ficticios de ejemplo).
select ncf_secuencia_registrar('B01', 1, 500, ((now() at time zone 'America/Santo_Domingo')::date + interval '1 year')::date, 'Autorización de ejemplo');
select ncf_secuencia_registrar('B02', 1, 2000, ((now() at time zone 'America/Santo_Domingo')::date + interval '1 year')::date, 'Autorización de ejemplo');
select ncf_secuencia_registrar('B04', 1, 50, ((now() at time zone 'America/Santo_Domingo')::date + interval '1 year')::date, 'Autorización de ejemplo');

-- Finanzas: caja y banco; los dos primeros clientes tienen crédito (30 días).
insert into cuentas (nombre, tipo, saldo_inicial) values ('Caja general', 'caja', 5000), ('Banco Popular', 'banco', 120000);
update clientes set credito_limite = 150000, credito_dias = 30 where codigo in (1, 2);

-- Un conduce retenido y uno facturado (contado), para ver la ficha completa.
select conduce_crear((select id from clientes where codigo = 1),
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '52119-0K010-G'), 'cantidad', 2)),
  'Pasa a buscarlo en la tarde');
select conduce_crear((select id from clientes where codigo = 2),
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '52119-0K010-R'), 'cantidad', 1),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = '90915-YZZD1-G'), 'cantidad', 6)));
select conduce_facturar((select id from conduces where numero = 2));
-- Facturas a crédito: una con abono (se pondrá vencida abajo) y otra al día.
select conduce_crear((select id from clientes where codigo = 1),
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '81170-0K010-G'), 'cantidad', 1),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = '87910-0K360-R'), 'cantidad', 2)));
select conduce_facturar((select id from conduces where numero = 3), 'credito');
select pago_registrar((select id from clientes where codigo = 1), 5000, 'transferencia',
  (select id from cuentas where nombre = 'BANCO POPULAR' or nombre = 'Banco Popular' limit 1), 'TRF-88120', 'Abono');
select conduce_crear((select id from clientes where codigo = 2),
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '04465-0K290-G'), 'cantidad', 2)));
select conduce_facturar((select id from conduces where numero = 4), 'credito');
-- Gastos del mes
select gasto_registrar('Alquiler', 'Alquiler del local', 25000, (select id from cuentas where tipo = 'banco' limit 1), 'transferencia', (now() at time zone 'America/Santo_Domingo')::date - 1, 'Inmobiliaria Central');
select gasto_registrar('Electricidad', 'Factura de luz', 4800, null, 'efectivo', (now() at time zone 'America/Santo_Domingo')::date, 'Edesur');
select gasto_registrar('Combustible', 'Gasoil del camión de reparto', 1500);
-- Ajustes de inventario: un cruce y una salida directa
select ajuste_registrar('cruce', 'En el TRAMO A-02 había un bumper usado registrado como reemplazo',
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '52119-0K010-R'), 'cantidad', -1),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = '52119-0K010-U'), 'cantidad', 1)));
select ajuste_registrar('salida', 'Llegó roto del suplidor y no se puede vender',
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '17801-0C010-R'), 'cantidad', -1)));
-- Devolución con nota de crédito: 2 filtros de la factura 1 (contado) vinieron dañados; el monto queda a favor
-- y paga solo la factura a crédito pendiente del mismo cliente.
select devolucion_registrar((select id from facturas where numero = 1), 'defectuosa', 'Dos filtros vinieron con la rosca dañada',
  (select jsonb_agg(jsonb_build_object('linea_id', fl.id, 'cantidad', 2, 'reingresa', false))
     from factura_lineas fl join facturas f on f.id = fl.factura_id where f.numero = 1 and fl.referencia = '90915-YZZD1-G'));
select nota_credito_registrar((select id from devoluciones where numero = 1), 'a_favor');
-- Proformas: una abierta para un cliente de paso y otra de un cliente de la cartera.
select proforma_guardar(null, null, 'Carlos Rodríguez (de paso)',
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '52119-0K010-G'), 'cantidad', 1),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = '81170-0K010-G'), 'cantidad', 2)),
  'Precio sujeto a existencia', 15);
select proforma_guardar(null, (select id from clientes where codigo = 2), null,
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '04465-0K290-G'), 'cantidad', 4)), null, 7);
-- Bitácora de clientes
select cliente_nota_agregar((select id from clientes where codigo = 1), 'llamada', 'Se le llamó por la factura vencida; promete pagar el viernes.');
select cliente_nota_agregar((select id from clientes where codigo = 2), 'incidencia', 'Reclamó por filtros defectuosos: se le hizo devolución y nota de crédito.');
update piezas set ubicacion = 'TRAMO A-01' where referencia = '52119-0K010-G';   -- (sin cambio: no deja historial)
update piezas set precio = 12900 where referencia = '52119-0K010-G';             -- deja rastro en el historial

-- Caja chica: abrir una caja con monto inicial de 5,000 y registrar 3 gastos de ejemplo
select caja_chica_abrir(5000);
select caja_chica_egreso((select id from cajas_chicas where estado = 'abierta'), 'Suministros', 'Papel A4 y tintas de impresora', 450);
select caja_chica_egreso((select id from cajas_chicas where estado = 'abierta'), 'Comida', 'Almuerzo para el equipo', 325);
select caja_chica_egreso((select id from cajas_chicas where estado = 'abierta'), 'Transporte', 'Pasajes para repartos varios', 200);

-- Vendedores (0031): María entra con su usuario; Kelvin lleva la cartera de dos clientes.
select vendedor_guardar(null, '{"nombre": "María Ventas", "usuario_id": "00000000-0000-0000-0000-0000000000a2", "com_contado": 3,
  "com_tarjeta": 2, "com_0_30": 2, "com_31_45": 2, "com_46_60": 2, "com_61_90": 2, "com_91_120": 2, "com_121": 2}');
select vendedor_guardar(null, '{"nombre": "Kelvin Cuello", "com_contado": 3, "com_tarjeta": 2, "com_0_30": 2, "com_31_45": 2,
  "com_46_60": 2, "com_61_90": 2, "com_91_120": 2, "com_121": 2}');
update clientes set vendedor_id = (select id from vendedores where nombre = 'KELVIN CUELLO') where codigo in (1, 3);

-- Almacenes (0029): HERRERA con su mercancía y sus ubicaciones, y una orden (OC) esperando transferencia.
select almacen_guardar(null, 'Herrera');
select ajuste_registrar('entrada', 'Mercancía que está en el almacén de Herrera',
  (select jsonb_agg(jsonb_build_object('pieza_id', p.id, 'cantidad', x.cant))
     from (values ('52119-0K010-G', 4), ('81130-0K010-G', 3), ('33150-TBA-A01-G', 2), ('62022-4KA0A-R', 5), ('86511-D3000-R', 2)) x(ref, cant)
     join piezas p on p.referencia = x.ref),
  (select id from almacenes where nombre = 'HERRERA'));
select ubicacion_cambiar(p.id, (select id from almacenes where nombre = 'HERRERA'), x.ubic)
  from (values ('52119-0K010-G', 'H-P1-03'), ('81130-0K010-G', 'H-P2-11'), ('33150-TBA-A01-G', 'H-P2-14'),
               ('62022-4KA0A-R', 'H-P4-01'), ('86511-D3000-R', 'H-P4-06')) x(ref, ubic)
  join piezas p on p.referencia = x.ref;
select pedido_aplicar((pedido_guardar(null, (select id from clientes where codigo = 3),
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '81130-0K010-G'), 'cantidad', 4),
                    jsonb_build_object('pieza_id', (select id from piezas where referencia = '87910-0K360-R'), 'cantidad', 1)),
  'Lo busca mañana') ->> 'id')::bigint);
-- Abastecimiento (0030): HERRERA surte el principal con su propia numeración (TA-00001).
select abastecimiento_crear((select id from almacenes where nombre = 'HERRERA'), (select id from almacenes where principal),
  jsonb_build_array(jsonb_build_object('pieza_id', (select id from piezas where referencia = '62022-4KA0A-R'), 'cantidad', 3)),
  'Surtir el tramo de guardalodos');

reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Ventas con orden (OC): el superusuario la activa. Desde aquí todo conduce sale de una orden.
update empresas set opciones = opciones || '{"ordenes": true}' where slug = 'demo';
-- La primera factura a crédito es de hace 45 días: queda vencida (aviso en Finanzas).
update facturas set fecha = now() - interval '45 days', vence = (now() at time zone 'America/Santo_Domingo')::date - 15 where numero = 2;
update conduces set creado_en = now() - interval '45 days' where numero = 3;
update pagos set fecha = now() - interval '20 days' where numero = (select max(numero) from pagos where factura_id is null);
