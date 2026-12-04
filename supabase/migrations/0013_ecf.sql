-- ════════════════════════════════════════════════════════════════════════════
-- 0013 · Facturación electrónica (e-CF, DGII República Dominicana): estructura completa para emitir con
--        certificación PROPIA. Queda lista para «vaciar» los datos de la empresa: certificado digital (.p12
--        y su clave), últimos e-NCF usados con el proveedor anterior (secuencias) y el ambiente.
--
-- FLUJO: la factura (o nota de crédito) con comprobante E3x se numera al facturar (0011) y aquí queda en la cola
--   ecf_envios. La Edge Function «ecf» (supabase/functions/ecf) toma los datos (_ecf_datos), arma el XML con el
--   formato de la DGII, lo firma con el certificado de la empresa, se autentica (semilla → token) y lo envía:
--     · consumo (E32) menor de RD$ 250,000 → resumen RFCE a fc.dgii.gov.do (el XML completo se guarda);
--     · los demás → recepción de e-CF; luego consulta el trackId hasta aceptado / rechazado.
--   El resultado vuelve con _ecf_resultado (estado, trackId, código de seguridad, fecha de firma, XML firmado):
--   la factura impresa muestra el código de seguridad y el QR de consulta.
-- CERTIFICADO: lo sube quien tiene el permiso fiscal por la Edge Function; se guarda CIFRADO (AES-GCM con la
--   clave maestra del servidor) en ecf_certificados, tabla sin ningún permiso para la web. Aquí solo sus datos
--   públicos (titular, serie, vence) en ecf_config.
-- RECIBIDOS: e-CF de proveedores que llegan al receptor público (Edge Function «ecf-receptor»): acuse de recibo
--   automático y aprobación o rechazo comercial (permiso fiscal).
-- ANULACIÓN DE RANGOS (ANECF): e-NCF autorizados que no se usarán; se reservan al pedirla (la secuencia avanza).
-- Ambientes DGII: prueba (TesteCF) → certificación (CerteCF) → producción (eCF). Producción la elige el admin.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Configuración por empresa ─────────────────────────────────────────────
create table public.ecf_config (
  empresa_id         bigint primary key references public.empresas(id),
  ambiente           text not null default 'prueba' check (ambiente in ('prueba', 'certificacion', 'produccion')),
  envio_automatico   boolean not null default false,   -- enviar al facturar (si no, con el botón)
  url_receptor       text,                             -- la que se registra en la DGII para recibir e-CF
  certificado_sujeto text,
  certificado_serie  text,
  certificado_rnc    text,
  certificado_desde  date,
  certificado_vence  date,
  certificado_cargado_en  timestamptz,
  certificado_cargado_por uuid,
  actualizado_en     timestamptz not null default now()
);

-- El .p12 y su clave, cifrados. NINGÚN permiso para anon ni authenticated: solo el servidor (service_role).
create table public.ecf_certificados (
  empresa_id   bigint primary key references public.empresas(id),
  p12_cifrado  text not null,          -- base64 (iv + datos)
  clave_cifrada text not null,         -- base64 (iv + datos)
  creado_en    timestamptz not null default now()
);

-- ── 2. Cola de envíos ────────────────────────────────────────────────────────
alter table public.facturas
  add column ecf_codigo_seguridad text,
  add column ecf_fecha_firma      timestamptz;
alter table public.notas_credito
  add column ecf_estado           text,
  add column ecf_codigo_seguridad text,
  add column ecf_fecha_firma      timestamptz;

create table public.ecf_envios (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  documento        text not null check (documento in ('factura', 'nota_credito')),
  documento_id     bigint not null,
  encf             text not null,
  tipo             text not null,
  modalidad        text not null check (modalidad in ('ecf', 'rfce')),  -- rfce: consumo < 250,000 (resumen)
  monto_total      numeric(14,2) not null,
  estado           text not null default 'pendiente'
                   check (estado in ('pendiente', 'firmado', 'enviado', 'en_proceso', 'aceptado',
                                     'aceptado_condicional', 'rechazado', 'error')),
  ambiente         text,
  track_id         text,
  codigo_seguridad text,
  fecha_firma      timestamptz,
  xml              text,                 -- e-CF firmado (se guarda siempre, también en RFCE)
  mensajes         jsonb not null default '[]',
  intentos         int not null default 0,
  creado_en        timestamptz not null default now(),
  actualizado_en   timestamptz not null default now(),
  unique (documento, documento_id),
  unique (empresa_id, encf)
);
create index on public.ecf_envios (empresa_id, estado);

/** Factura o nota de crédito con e-NCF → entra en la cola. */
create function public._ecf_encolar() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_doc text := case tg_table_name when 'facturas' then 'factura' else 'nota_credito' end; v_total numeric;
begin
  if new.ncf is null or left(new.ncf, 1) <> 'E' then return null; end if;
  v_total := (to_jsonb(new) ->> case when v_doc = 'factura' then 'total' else 'monto' end)::numeric;
  insert into ecf_envios (empresa_id, documento, documento_id, encf, tipo, modalidad, monto_total, ambiente)
  values (new.empresa_id, v_doc, new.id, new.ncf, left(new.ncf, 3),
          case when left(new.ncf, 3) = 'E32' and v_total < 250000 then 'rfce' else 'ecf' end, v_total,
          (select ambiente from ecf_config where empresa_id = new.empresa_id))
  on conflict do nothing;
  if v_doc = 'nota_credito' then update notas_credito set ecf_estado = 'pendiente' where id = new.id; end if;
  return null;
end $$;
create trigger facturas_ecf after insert on public.facturas for each row execute function public._ecf_encolar();
create trigger notas_credito_ecf after insert on public.notas_credito for each row execute function public._ecf_encolar();

-- ── 3. Datos para el XML (formato DGII) ──────────────────────────────────────
/** Forma de pago DGII: 1 efectivo · 2 cheque/transferencia/depósito · 3 tarjeta · 4 crédito · 8 nota de crédito · 7 otras. */
create function public._ecf_forma_pago(p_metodo text) returns int
language sql immutable as $$
  select case p_metodo when 'efectivo' then 1 when 'cheque' then 2 when 'transferencia' then 2 when 'tarjeta' then 3
                       when 'nota_credito' then 8 else 7 end
$$;

/** Todo lo que lleva el XML de un e-CF (factura o nota de crédito). Montos ya cuadrados; las fechas en ISO. */
create function public._ecf_datos(p_documento text, p_id bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  f facturas%rowtype; n notas_credito%rowtype; d devoluciones%rowtype; e empresas%rowtype;
  v_items jsonb; v_exento boolean; v_pct numeric; v_desc numeric; v_tipo text; v_cli jsonb; v_pagos jsonb;
  v_base numeric; v_itbis numeric; v_total numeric; v_ref jsonb; v_fecha timestamptz; v_ncf text; v_vence date;
  v_tasa numeric; v_incluido boolean; v_condicion text := 'contado'; v_limite date;
begin
  if p_documento = 'factura' then
    select * into f from facturas where id = p_id;
    if not found then raise exception 'La factura no existe'; end if;
    v_ncf := f.ncf; v_vence := f.ncf_vence; v_fecha := f.fecha; v_cli := f.cliente;
    v_base := f.base; v_itbis := f.itbis; v_total := f.total; v_tasa := f.itbis_tasa; v_incluido := f.itbis_incluido;
    v_pct := f.descuento_pct; v_desc := f.descuento_monto; v_condicion := f.condicion;
    v_limite := case when f.condicion = 'credito' then f.vence end;
    select * into e from empresas where id = f.empresa_id;
    select coalesce(jsonb_agg(jsonb_build_object('linea', rn, 'nombre', descripcion, 'referencia', referencia,
             'cantidad', cantidad, 'precio', precio, 'importe', importe) order by rn), '[]')
      into v_items
      from (select l.*, row_number() over (order by l.id) as rn from factura_lineas l where l.factura_id = f.id) x;
    select coalesce(jsonb_agg(jsonb_build_object('forma', _ecf_forma_pago(p.metodo), 'monto', p.monto)), '[]') into v_pagos
      from pagos p where p.factura_id = f.id and not p.anulado and p.tipo = 'cobro';
    if f.condicion = 'credito' then v_pagos := jsonb_build_array(jsonb_build_object('forma', 4, 'monto', f.total)); end if;
  elsif p_documento = 'nota_credito' then
    select * into n from notas_credito where id = p_id;
    if not found then raise exception 'La nota de crédito no existe'; end if;
    select * into d from devoluciones where id = n.devolucion_id;
    select * into f from facturas where id = n.factura_id;
    select * into e from empresas where id = n.empresa_id;
    v_ncf := n.ncf; v_vence := n.ncf_vence; v_fecha := n.fecha; v_cli := f.cliente;
    v_base := n.base; v_itbis := n.itbis; v_total := n.monto; v_tasa := f.itbis_tasa; v_incluido := f.itbis_incluido;
    v_pct := f.descuento_pct; v_desc := d.descuento;
    select coalesce(jsonb_agg(jsonb_build_object('linea', rn, 'nombre', descripcion, 'referencia', referencia,
             'cantidad', cantidad, 'precio', precio, 'importe', importe) order by rn), '[]')
      into v_items
      from (select l.*, row_number() over (order by l.id) as rn from devolucion_lineas l where l.devolucion_id = d.id) x;
    v_pagos := '[]';
    v_ref := jsonb_build_object('ncf_modificado', f.ncf, 'fecha_ncf_modificado', _dia(f.fecha),
                                'codigo_modificacion', 3, 'razon', n.concepto);
  else
    raise exception 'Documento no válido';
  end if;
  if v_ncf is null or left(v_ncf, 1) <> 'E' then raise exception 'El documento no es un comprobante electrónico'; end if;
  v_tipo := left(v_ncf, 3);
  v_exento := coalesce(v_itbis, 0) = 0;

  -- Descuento repartido por línea (la última absorbe el redondeo) y monto de cada línea.
  select jsonb_agg(i || jsonb_build_object(
           'descuento', dsc,
           'monto', (i ->> 'importe')::numeric - dsc,
           'indicador_facturacion', case when v_exento then 4 else 1 end) order by (i ->> 'linea')::int)
    into v_items
    from (select i, case when (i ->> 'linea')::int = jsonb_array_length(v_items)
                         then v_desc - coalesce(sum(round((i ->> 'importe')::numeric * v_pct / 100, 2)) over (order by (i ->> 'linea')::int
                                                     rows between unbounded preceding and 1 preceding), 0)
                         else round((i ->> 'importe')::numeric * v_pct / 100, 2) end as dsc
            from jsonb_array_elements(v_items) i) x;

  return jsonb_build_object(
    'documento', p_documento, 'id', p_id, 'tipo', v_tipo, 'encf', v_ncf,
    'fecha_vence_secuencia', v_vence, 'fecha_emision', _dia(v_fecha),
    'indicador_monto_gravado', case when v_incluido then 1 else 0 end,
    'tipo_ingresos', '01',
    'tipo_pago', case when v_condicion = 'credito' then 2 else 1 end,
    'fecha_limite_pago', v_limite,
    'formas_pago', v_pagos,
    'emisor', jsonb_build_object('rnc', _solo_digitos(e.rnc), 'razon_social', e.nombre, 'direccion', e.direccion,
                                 'telefono', e.telefono, 'correo', e.correo),
    'comprador', case when nullif(_solo_digitos(v_cli ->> 'rnc_cedula'), '') is null and v_tipo = 'E32'
                      then jsonb_build_object('razon_social', v_cli ->> 'nombre')
                      else jsonb_build_object('rnc', _solo_digitos(v_cli ->> 'rnc_cedula'), 'razon_social', v_cli ->> 'nombre') end,
    'items', coalesce(v_items, '[]'),
    'totales', jsonb_build_object(
      'monto_gravado', case when v_exento then 0 else v_base end,
      'monto_exento', case when v_exento then v_total else 0 end,
      'itbis_tasa', case when v_exento then null else v_tasa end,
      'itbis', coalesce(v_itbis, 0),
      'monto_total', v_total),
    'referencia', v_ref);
end $$;

/** Para la pantalla (ver el XML que se enviará): mismo contenido, solo de la empresa propia. */
create function public.ecf_datos(p_documento text, p_id bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa();
begin
  if v_emp is null or not tengo_permiso('fiscal', 'finanzas', 'facturar') then raise exception 'No tiene permiso'; end if;
  if not exists (select 1 from ecf_envios where documento = p_documento and documento_id = p_id and empresa_id = v_emp) then
    raise exception 'El comprobante electrónico no existe';
  end if;
  return _ecf_datos(p_documento, p_id);
end $$;

-- ── 4. Resultado del envío (lo escribe la Edge Function con service_role) ─────
create function public._ecf_resultado(p_envio bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v ecf_envios%rowtype;
begin
  update ecf_envios set
    estado           = coalesce(p ->> 'estado', estado),
    track_id         = coalesce(p ->> 'track_id', track_id),
    codigo_seguridad = coalesce(p ->> 'codigo_seguridad', codigo_seguridad),
    fecha_firma      = coalesce((p ->> 'fecha_firma')::timestamptz, fecha_firma),
    xml              = coalesce(p ->> 'xml', xml),
    ambiente         = coalesce(p ->> 'ambiente', ambiente),
    mensajes         = case when p ? 'mensajes' then p -> 'mensajes' else mensajes end,
    intentos         = intentos + case when (p ->> 'intento')::boolean then 1 else 0 end,
    actualizado_en   = now()
  where id = p_envio returning * into v;
  if not found then raise exception 'El envío no existe'; end if;
  if v.documento = 'factura' then
    update facturas set ecf_estado = v.estado, ecf_codigo_seguridad = v.codigo_seguridad, ecf_fecha_firma = v.fecha_firma
     where id = v.documento_id;
  else
    update notas_credito set ecf_estado = v.estado, ecf_codigo_seguridad = v.codigo_seguridad, ecf_fecha_firma = v.fecha_firma
     where id = v.documento_id;
  end if;
end $$;

/** Datos públicos del certificado (la Edge Function guarda el archivo cifrado aparte). */
create function public._ecf_certificado_guardar(p_emp bigint, p_usuario uuid, p jsonb, p_p12 text, p_clave text) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into ecf_certificados (empresa_id, p12_cifrado, clave_cifrada) values (p_emp, p_p12, p_clave)
  on conflict (empresa_id) do update set p12_cifrado = excluded.p12_cifrado, clave_cifrada = excluded.clave_cifrada, creado_en = now();
  insert into ecf_config (empresa_id) values (p_emp) on conflict do nothing;
  update ecf_config set certificado_sujeto = p ->> 'sujeto', certificado_serie = p ->> 'serie', certificado_rnc = p ->> 'rnc',
                        certificado_desde = (p ->> 'desde')::date, certificado_vence = (p ->> 'vence')::date,
                        certificado_cargado_en = now(), certificado_cargado_por = p_usuario, actualizado_en = now()
   where empresa_id = p_emp;
end $$;

-- ── 5. Configuración y estado (pantalla) ─────────────────────────────────────
create function public.ecf_config_guardar(p_ambiente text, p_envio_automatico boolean default null, p_url_receptor text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa();
begin
  if v_emp is null or not tengo_permiso('fiscal') then raise exception 'No tiene permiso para configurar la facturación electrónica'; end if;
  if coalesce(p_ambiente, '') not in ('prueba', 'certificacion', 'produccion') then raise exception 'Ambiente: prueba, certificación o producción'; end if;
  if p_ambiente = 'produccion' and not es_admin() then raise exception 'Solo el administrador pasa a producción'; end if;
  if p_ambiente = 'produccion' and not exists (select 1 from ecf_config where empresa_id = v_emp and certificado_vence >= _hoy()) then
    raise exception 'Para producción cargue primero el certificado digital vigente';
  end if;
  insert into ecf_config (empresa_id) values (v_emp) on conflict do nothing;
  update ecf_config set ambiente = p_ambiente, envio_automatico = coalesce(p_envio_automatico, envio_automatico),
                        url_receptor = coalesce(nullif(btrim(p_url_receptor), ''), url_receptor), actualizado_en = now()
   where empresa_id = v_emp;
end $$;

/** Lista de lo que falta para emitir e-CF (lo que hay que pedir a la empresa). */
create function public.ecf_estado() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); e empresas%rowtype; c ecf_config%rowtype; v_op jsonb;
begin
  if v_emp is null or not tengo_permiso('fiscal', 'finanzas') then raise exception 'No tiene permiso'; end if;
  select * into e from empresas where id = v_emp;
  select * into c from ecf_config where empresa_id = v_emp;
  v_op := _opciones(v_emp);
  return jsonb_build_object(
    'activado', v_op ->> 'comprobantes' = 'electronico',
    'rnc', length(_solo_digitos(e.rnc)) in (9, 11), 'razon_social', nullif(btrim(e.nombre), '') is not null,
    'direccion', nullif(btrim(e.direccion), '') is not null,
    'certificado', c.certificado_vence is not null, 'certificado_vigente', c.certificado_vence >= _hoy(),
    'certificado_vence', c.certificado_vence, 'certificado_sujeto', c.certificado_sujeto,
    'certificado_rnc_coincide', c.certificado_rnc is null or _solo_digitos(c.certificado_rnc) = _solo_digitos(e.rnc),
    'secuencias', (select coalesce(jsonb_object_agg(t, coalesce(q, 0)), '{}') from (
                     select t, (select sum(hasta - siguiente + 1) from ncf_secuencias s
                                 where s.empresa_id = v_emp and s.tipo = t and s.activa and (s.vence is null or s.vence >= _hoy())) as q
                       from unnest(array['E31', 'E32', 'E34']) t) x),
    'ambiente', coalesce(c.ambiente, 'prueba'), 'envio_automatico', coalesce(c.envio_automatico, false),
    'url_receptor', c.url_receptor,
    'pendientes', (select count(*) from ecf_envios where empresa_id = v_emp and estado in ('pendiente', 'firmado', 'error')),
    'rechazados', (select count(*) from ecf_envios where empresa_id = v_emp and estado = 'rechazado'),
    'aceptados', (select count(*) from ecf_envios where empresa_id = v_emp and estado in ('aceptado', 'aceptado_condicional')));
end $$;

-- ── 6. e-CF recibidos de proveedores ─────────────────────────────────────────
create table public.ecf_recibidos (
  id                bigint generated always as identity primary key,
  empresa_id        bigint not null references public.empresas(id),
  rnc_emisor        text not null,
  razon_social_emisor text,
  encf              text not null,
  fecha_emision     date,
  monto_total       numeric(14,2),
  itbis             numeric(14,2),
  xml               text not null,
  recibido_en       timestamptz not null default now(),
  acuse             text not null default 'recibido' check (acuse in ('recibido', 'no_recibido')),
  acuse_motivo      text,
  aprobacion        text not null default 'pendiente' check (aprobacion in ('pendiente', 'aprobado', 'rechazado')),
  aprobacion_motivo text,
  aprobacion_por    uuid,
  aprobacion_en     timestamptz,
  aprobacion_enviada boolean not null default false,
  aprobacion_respuesta jsonb,
  unique (empresa_id, rnc_emisor, encf)
);

create function public._ecf_recibido_registrar(p_emp bigint, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  insert into ecf_recibidos (empresa_id, rnc_emisor, razon_social_emisor, encf, fecha_emision, monto_total, itbis, xml, acuse, acuse_motivo)
  values (p_emp, p ->> 'rnc_emisor', p ->> 'razon_social_emisor', p ->> 'encf', (p ->> 'fecha_emision')::date,
          (p ->> 'monto_total')::numeric, (p ->> 'itbis')::numeric, p ->> 'xml', coalesce(p ->> 'acuse', 'recibido'), p ->> 'acuse_motivo')
  on conflict (empresa_id, rnc_emisor, encf) do update set xml = excluded.xml, recibido_en = now()
  returning id into v;
  return v;
end $$;

/** Aprobación o rechazo comercial de un e-CF recibido (la Edge Function lo envía a la DGII y al emisor). */
create function public.ecf_recibido_responder(p_id bigint, p_aprobado boolean, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare r ecf_recibidos%rowtype;
begin
  if not tengo_permiso('fiscal') then raise exception 'No tiene permiso para aprobar comprobantes recibidos'; end if;
  select * into r from ecf_recibidos where id = p_id and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El comprobante recibido no existe'; end if;
  if r.aprobacion_enviada then raise exception 'La respuesta ya se envió a la DGII'; end if;
  if not p_aprobado and nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo del rechazo'; end if;
  update ecf_recibidos set aprobacion = case when p_aprobado then 'aprobado' else 'rechazado' end,
                           aprobacion_motivo = nullif(btrim(p_motivo), ''), aprobacion_por = auth.uid(), aprobacion_en = now()
   where id = p_id;
end $$;

-- ── 7. Anulación de rangos de e-NCF no usados (ANECF) ────────────────────────
create table public.ecf_anulaciones (
  id          bigint generated always as identity primary key,
  empresa_id  bigint not null references public.empresas(id),
  tipo        text not null,
  desde       bigint not null,
  hasta       bigint not null,
  estado      text not null default 'pendiente' check (estado in ('pendiente', 'aceptada', 'rechazada', 'error')),
  respuesta   jsonb,
  creado_por  uuid default auth.uid(),
  creado_en   timestamptz not null default now(),
  check (hasta >= desde)
);

/** Reserva el rango (empieza en el siguiente número de la secuencia, así no quedan huecos) y lo deja para enviar. */
create function public.ecf_anulacion_solicitar(p_tipo text, p_hasta bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); s ncf_secuencias%rowtype; v bigint;
begin
  if v_emp is null or not tengo_permiso('fiscal') then raise exception 'No tiene permiso para anular secuencias'; end if;
  select * into s from ncf_secuencias where empresa_id = v_emp and tipo = p_tipo and activa and siguiente <= hasta
   order by desde limit 1 for update;
  if not found then raise exception 'No hay números % disponibles para anular', p_tipo; end if;
  if left(p_tipo, 1) <> 'E' then raise exception 'La anulación de rangos es de comprobantes electrónicos'; end if;
  if p_hasta is null or p_hasta < s.siguiente or p_hasta > s.hasta then
    raise exception 'El rango va del % al % (el último que quiere anular)', s.siguiente, s.hasta;
  end if;
  insert into ecf_anulaciones (empresa_id, tipo, desde, hasta) values (v_emp, p_tipo, s.siguiente, p_hasta) returning id into v;
  update ncf_secuencias set siguiente = p_hasta + 1 where id = s.id;
  return jsonb_build_object('id', v, 'desde', s.siguiente, 'hasta', p_hasta);
end $$;

-- ── 8. Vistas ────────────────────────────────────────────────────────────────
create view public.vista_ecf_envios with (security_invoker = true) as
select v.id, v.empresa_id, v.documento, v.documento_id, v.encf, v.tipo, v.modalidad, v.monto_total, v.estado, v.ambiente,
       v.track_id, v.codigo_seguridad, v.fecha_firma, v.mensajes, v.intentos, v.creado_en, v.actualizado_en,
       coalesce(f.numero, n.numero) as numero, coalesce(f.cliente, fn.cliente) ->> 'nombre' as cliente,
       coalesce(f.fecha, n.fecha) as fecha
from ecf_envios v
left join facturas f on v.documento = 'factura' and f.id = v.documento_id
left join notas_credito n on v.documento = 'nota_credito' and n.id = v.documento_id
left join facturas fn on fn.id = n.factura_id;

-- vista_facturas: el código de seguridad y la fecha de firma (para el QR de la factura impresa)
create or replace view public.vista_ecf_timbre with (security_invoker = true) as
select f.id as factura_id, f.empresa_id, f.ncf, f.ecf_estado, f.ecf_codigo_seguridad, f.ecf_fecha_firma, c.ambiente
from facturas f left join ecf_config c on c.empresa_id = f.empresa_id
where f.ncf like 'E%';

-- ── 9. RLS ───────────────────────────────────────────────────────────────────
alter table public.ecf_config       enable row level security;
alter table public.ecf_certificados enable row level security;
alter table public.ecf_envios       enable row level security;
alter table public.ecf_recibidos    enable row level security;
alter table public.ecf_anulaciones  enable row level security;
create policy ecc_sel on public.ecf_config      for select to authenticated using (empresa_id = mi_empresa());
create policy ece_sel on public.ecf_envios      for select to authenticated using (empresa_id = mi_empresa());
create policy ecr_sel on public.ecf_recibidos   for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('fiscal', 'finanzas'));
create policy eca_sel on public.ecf_anulaciones for select to authenticated using (empresa_id = mi_empresa());
-- ecf_certificados: sin política = nadie de la web la lee.

-- ── 10. Privilegios ──────────────────────────────────────────────────────────
revoke all on public.ecf_config, public.ecf_certificados, public.ecf_envios, public.ecf_recibidos, public.ecf_anulaciones,
              public.vista_ecf_envios, public.vista_ecf_timbre
  from anon, authenticated;
revoke all on function public._ecf_encolar(), public._ecf_forma_pago(text), public._ecf_datos(text, bigint),
  public.ecf_datos(text, bigint), public._ecf_resultado(bigint, jsonb),
  public._ecf_certificado_guardar(bigint, uuid, jsonb, text, text), public.ecf_config_guardar(text, boolean, text),
  public.ecf_estado(), public._ecf_recibido_registrar(bigint, jsonb), public.ecf_recibido_responder(bigint, boolean, text),
  public.ecf_anulacion_solicitar(text, bigint)
  from public, anon, authenticated;

grant select on public.ecf_config, public.ecf_envios, public.ecf_recibidos, public.ecf_anulaciones,
                public.vista_ecf_envios, public.vista_ecf_timbre
  to authenticated;
grant select (id, empresa_id, ecf_estado, ecf_codigo_seguridad, ecf_fecha_firma) on public.notas_credito to authenticated;
grant usage on all sequences in schema public to authenticated;
grant execute on function public.ecf_datos(text, bigint), public.ecf_config_guardar(text, boolean, text), public.ecf_estado(),
  public.ecf_recibido_responder(bigint, boolean, text), public.ecf_anulacion_solicitar(text, bigint)
  to authenticated;
