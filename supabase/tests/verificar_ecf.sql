-- ════════════════════════════════════════════════════════════════════════════
-- Facturación electrónica (0013): cola de envíos, datos del XML, configuración y certificado, resultados de la
-- DGII, recibidos, anulación de rangos, permisos y aislamiento. Transacción + ROLLBACK.
-- La firma y el XML se prueban en scripts/probar_ecf.mjs.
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

create function prueba.fac(p_k text) returns facturas language sql stable security definer as $$ select * from facturas where id = prueba.id(p_k) $$;
create function prueba.lin(p_fac text) returns bigint language sql stable security definer as $$
  select min(id) from factura_lineas where factura_id = prueba.id(p_fac) $$;
create function prueba.env(p_doc text, p_k text) returns ecf_envios language sql stable security definer as $$
  select * from ecf_envios where documento = p_doc and documento_id = prueba.id(p_k) $$;
create function prueba.datos(p_doc text, p_k text) returns jsonb language sql stable security definer as $$
  select _ecf_datos(p_doc, prueba.id(p_k)) $$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'ventas@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'fiscal@a'), ('aaaaaaaa-0000-0000-0000-000000000004', 'consulta@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b'), ('ffffffff-0000-0000-0000-000000000001', 'super@plataforma');
insert into plataforma_admins values ('ffffffff-0000-0000-0000-000000000001');
with e as (insert into empresas (slug, nombre, rnc, direccion, telefono) values ('emp-a', 'Empresa A', '1-01-00000-1', 'Av. Principal #1', '809-555-0000') returning id)
  insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Ventas', 'ventas', false, '{clientes,conduces,facturar,devoluciones}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Fiscal', 'fiscal', false, '{fiscal}'),
  ('aaaaaaaa-0000-0000-0000-000000000004', prueba.id('empA'), 'Consulta', 'consulta', false, '{}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

select prueba.como('ffffffff-0000-0000-0000-000000000001');
select plataforma_opciones(prueba.id('empA'), '{"itbis": true, "comprobantes": "electronico"}');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
insert into piezas (nombre, referencia, calidad) values ('BUMPER DELANTERO', 'B-1-G', 'genuina'), ('FARO', 'F-1-R', 'reemplazo');
select entrada_registrar(jsonb_agg(jsonb_build_object('pieza_id', id, 'cantidad', 50, 'costo', 100, 'margen', 100))) from piezas;
insert into clientes (nombre, rnc_cedula, credito_limite, credito_dias, descuento) values ('Taller con RNC', '1-30-12345-6', 50000, 30, 10);
insert into clientes (nombre) values ('Consumidor');
select prueba.guarda('rnc', id) from clientes where codigo = 1;
select prueba.guarda('cons', id) from clientes where codigo = 2;

-- ══ ESTADO Y CONFIGURACIÓN ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.ok((select (r ->> 'activado')::boolean and (r ->> 'rnc')::boolean and not (r ->> 'certificado')::boolean
                         and (r -> 'secuencias' ->> 'E31')::int = 0 and r ->> 'ambiente' = 'prueba' from ecf_estado() r),
                 'Lista de lo que falta: activado, con RNC; sin certificado ni secuencias; ambiente de prueba');
-- Continúa la numeración del proveedor anterior (último usado: E310000000040)
select ncf_secuencia_registrar('E31', 41, 500);
select ncf_secuencia_registrar('E32', 1, 1000);
select ncf_secuencia_registrar('E34', 1, 100);
select prueba.ok((select (r -> 'secuencias' ->> 'E31')::int = 460 and (r -> 'secuencias' ->> 'E32')::int = 1000 from ecf_estado() r),
                 'Las secuencias registradas cuentan los e-NCF disponibles');
select ecf_config_guardar('certificacion', false, 'https://x.supabase.co/functions/v1/ecf-receptor/emp-a');
select prueba.ok((select ambiente = 'certificacion' and url_receptor like '%ecf-receptor/emp-a' from ecf_config), 'Fiscal elige el ambiente de certificación');
select prueba.falla($$select ecf_config_guardar('produccion')$$, 'Solo el administrador', 'Solo el administrador pasa a producción');
select prueba.falla($$select ecf_config_guardar('otro')$$, 'Ambiente', 'Ambiente válido');
select prueba.falla($$select * from ecf_certificados$$, 'denied', 'Nadie de la web lee el certificado guardado');
select prueba.falla(format($$select _ecf_resultado(1, '{}')$$), 'denied', 'La web no escribe resultados de la DGII');
select prueba.falla(format($$select _ecf_datos('factura', 1)$$), 'denied', 'La función interna de datos no es pública');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla($$select ecf_config_guardar('prueba')$$, 'No tiene permiso', 'Ventas no configura la facturación electrónica');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.falla($$select ecf_config_guardar('produccion')$$, 'certificado', 'Producción exige el certificado vigente');

-- Certificado cargado (lo hace la Edge Function con service_role)
select prueba.como(null);
select _ecf_certificado_guardar(prueba.id('empA'), 'aaaaaaaa-0000-0000-0000-000000000003',
  jsonb_build_object('sujeto', 'CN=EMPRESA A', 'serie', '0A1B', 'rnc', '101000001', 'desde', current_date, 'vence', current_date + 365),
  'cifrado-p12', 'cifrada-clave');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select ecf_config_guardar('produccion');
select prueba.ok((select (r ->> 'certificado_vigente')::boolean and (r ->> 'certificado_rnc_coincide')::boolean and r ->> 'ambiente' = 'produccion' from ecf_estado() r),
                 'Con el certificado vigente (y del mismo RNC) el administrador pasa a producción');
select ecf_config_guardar('certificacion');

-- ══ FACTURAS → COLA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.guarda('c1', (conduce_crear(prueba.id('rnc'), jsonb_build_array(
  jsonb_build_object('pieza_id', prueba.pz('B-1-G'), 'cantidad', 1), jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 2))) ->> 'id')::bigint);
select prueba.guarda('f1', (conduce_facturar(prueba.id('c1'), 'credito') ->> 'id')::bigint);
select prueba.ok((select ncf = 'E310000000041' and ecf_estado = 'pendiente' from prueba.fac('f1')),
                 'Crédito fiscal electrónico: sigue la numeración (E310000000041)', (select ncf from prueba.fac('f1')));
select prueba.ok((select estado = 'pendiente' and modalidad = 'ecf' and tipo = 'E31' and monto_total = (prueba.fac('f1')).total and ambiente = 'certificacion'
                    from prueba.env('factura', 'f1')),
                 'La factura entra en la cola de envío (e-CF completo)');
select prueba.guarda('c2', (conduce_crear(prueba.id('cons'), jsonb_build_array(jsonb_build_object('pieza_id', prueba.pz('F-1-R'), 'cantidad', 1))) ->> 'id')::bigint);
select prueba.guarda('f2', (conduce_facturar(prueba.id('c2'), 'contado', 'tarjeta') ->> 'id')::bigint);
select prueba.ok((select modalidad = 'rfce' and tipo = 'E32' from prueba.env('factura', 'f2')), 'Consumo menor de 250,000: va por resumen (RFCE)');
select prueba.ok((select count(*) = 2 from vista_ecf_envios), 'Ventas ve la cola de envíos de su empresa');

-- ══ DATOS DEL XML ══
select prueba.ok((select d ->> 'tipo' = 'E31' and d ->> 'encf' = 'E310000000041' and d -> 'emisor' ->> 'rnc' = '101000001'
                         and d -> 'comprador' ->> 'rnc' = '130123456' and d -> 'emisor' ->> 'direccion' = 'Av. Principal #1'
                    from prueba.datos('factura', 'f1') d),
                 'Emisor y comprador con RNC sin guiones');
select prueba.ok((select jsonb_array_length(d -> 'items') = 2 and (d -> 'items' -> 0 ->> 'indicador_facturacion')::int = 1
                         and d -> 'items' -> 0 ->> 'nombre' = 'BUMPER DELANTERO'
                    from prueba.datos('factura', 'f1') d), 'Líneas gravadas con ITBIS');
select prueba.ok((select (select sum((i ->> 'descuento')::numeric) from jsonb_array_elements(d -> 'items') i) = f.descuento_monto
                         and (select sum((i ->> 'monto')::numeric) from jsonb_array_elements(d -> 'items') i) = f.base
                         and (d -> 'totales' ->> 'monto_gravado')::numeric = f.base and (d -> 'totales' ->> 'itbis')::numeric = f.itbis
                         and (d -> 'totales' ->> 'monto_total')::numeric = f.total
                    from prueba.datos('factura', 'f1') d, prueba.fac('f1') f),
                 'El descuento del cliente se reparte por línea y los montos cuadran con la factura',
                 (select (prueba.datos('factura', 'f1') -> 'totales')::text));
select prueba.ok((select (d ->> 'tipo_pago')::int = 2 and d ->> 'fecha_limite_pago' = f.vence::text and d -> 'formas_pago' -> 0 ->> 'forma' = '4'
                    from prueba.datos('factura', 'f1') d, prueba.fac('f1') f), 'Crédito: tipo de pago 2, fecha límite y forma 4');
select prueba.ok((select (d ->> 'tipo_pago')::int = 1 and d -> 'formas_pago' -> 0 ->> 'forma' = '3' and d -> 'comprador' ->> 'rnc' is null
                    from prueba.datos('factura', 'f2') d), 'Contado con tarjeta (forma 3); consumo sin RNC del comprador');
select prueba.ok((select ecf_datos('factura', prueba.id('f1')) = prueba.datos('factura', 'f1')), 'La pantalla ve los mismos datos (vista del XML)');

-- ══ NOTA DE CRÉDITO (E34) ══
select prueba.guarda('d1', (devolucion_registrar(prueba.id('f1'), 'defectuosa', 'Vino rota de fábrica',
  jsonb_build_array(jsonb_build_object('linea_id', prueba.lin('f1'), 'cantidad', 1, 'reingresa', true))) ->> 'id')::bigint);
select prueba.guarda('nc1', (nota_credito_registrar(prueba.id('d1'), 'a_favor') ->> 'id')::bigint);
select prueba.ok((select tipo = 'E34' and modalidad = 'ecf' and estado = 'pendiente' from prueba.env('nota_credito', 'nc1')), 'La nota de crédito electrónica entra en la cola');
select prueba.ok((select d -> 'referencia' ->> 'ncf_modificado' = 'E310000000041' and (d -> 'referencia' ->> 'codigo_modificacion')::int = 3
                         and jsonb_array_length(d -> 'items') = 1 and (d -> 'totales' ->> 'monto_total')::numeric = n.monto
                         and (select sum((i ->> 'monto')::numeric) from jsonb_array_elements(d -> 'items') i) = n.base
                    from prueba.datos('nota_credito', 'nc1') d, notas_credito n where n.id = prueba.id('nc1')),
                 'E34: referencia al e-NCF que modifica y montos de la devolución', (select (prueba.datos('nota_credito', 'nc1'))::text));

-- ══ RESULTADO DE LA DGII (Edge Function) ══
select prueba.como(null);
select _ecf_resultado((prueba.env('factura', 'f1')).id, '{"estado": "aceptado", "track_id": "TRK-1", "codigo_seguridad": "Ab3dE9",
                       "fecha_firma": "2026-12-03T18:05:09Z", "xml": "<ECF/>", "intento": true}');
select prueba.ok((select ecf_estado = 'aceptado' and ecf_codigo_seguridad = 'Ab3dE9' and ecf_fecha_firma is not null from prueba.fac('f1'))
                 and (select intentos = 1 and track_id = 'TRK-1' from prueba.env('factura', 'f1')),
                 'El resultado actualiza el envío y la factura (código de seguridad para el QR)');
select _ecf_resultado((prueba.env('nota_credito', 'nc1')).id, '{"estado": "rechazado", "mensajes": [{"codigo": 1, "valor": "Monto"}]}');
select prueba.ok((select ecf_estado = 'rechazado' from notas_credito where id = prueba.id('nc1')), 'Y la nota de crédito');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select ecf_codigo_seguridad = 'Ab3dE9' and ambiente = 'certificacion' from vista_ecf_timbre where factura_id = prueba.id('f1')),
                 'La factura impresa lee el timbre (código, fecha de firma y ambiente)');

-- ══ PERMISOS Y OTRA EMPRESA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000004');
select prueba.falla(format($$select ecf_datos('factura', %s)$$, prueba.id('f1')), 'No tiene permiso', 'Sin permiso no ve los datos del XML');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from ecf_envios) + (select count(*) from ecf_config) = 0, 'Otra empresa no ve la cola ni la configuración');
select prueba.falla(format($$select ecf_datos('factura', %s)$$, prueba.id('f1')), 'no existe', 'Ni los datos de facturas ajenas');

-- ══ RECIBIDOS DE PROVEEDORES ══
select prueba.como(null);
select prueba.guarda('r1', _ecf_recibido_registrar(prueba.id('empA'), '{"rnc_emisor": "130999999", "razon_social_emisor": "Importadora", "encf": "E310000000777",
  "fecha_emision": "2026-12-01", "monto_total": "1180.00", "itbis": "180.00", "xml": "<ECF/>"}'));
select prueba.ok((select acuse = 'recibido' and aprobacion = 'pendiente' and monto_total = 1180 from ecf_recibidos where id = prueba.id('r1')),
                 'e-CF recibido de un proveedor (con acuse de recibo)');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.ok((select count(*) = 0 from ecf_recibidos), 'Ventas no ve las compras recibidas');
select prueba.falla(format($$select ecf_recibido_responder(%s, true)$$, prueba.id('r1')), 'No tiene permiso', 'Ventas no aprueba');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format($$select ecf_recibido_responder(%s, false)$$, prueba.id('r1')), 'motivo', 'Rechazar pide el motivo');
select ecf_recibido_responder(prueba.id('r1'), false, 'Precio distinto al acordado');
select prueba.ok((select aprobacion = 'rechazado' and aprobacion_motivo like 'Precio%' from ecf_recibidos where id = prueba.id('r1')), 'Rechazo comercial con motivo');

-- ══ ANULACIÓN DE RANGO ══
select prueba.falla($$select ecf_anulacion_solicitar('E32', 5000)$$, 'El rango va del', 'El rango debe estar dentro de la secuencia');
select prueba.ok((select r ->> 'desde' = '2' and r ->> 'hasta' = '10' from ecf_anulacion_solicitar('E32', 10) r), 'Anula desde el siguiente número (sin huecos)');
select prueba.ok((select siguiente = 11 from ncf_secuencias where tipo = 'E32'), 'Los anulados ya no se usan');
select prueba.ok((select count(*) = 1 and bool_and(estado = 'pendiente') from ecf_anulaciones), 'La anulación queda para enviar a la DGII');
select prueba.como(null);
