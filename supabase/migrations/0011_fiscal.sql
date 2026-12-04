-- ════════════════════════════════════════════════════════════════════════════
-- 0011 · Fiscal (República Dominicana): ITBIS, comprobantes fiscales (NCF y e-CF), reportes DGII
--        607 y 608, y proforma (cotización que se convierte en conduce). Pedido del 3-dic-2026.
--
-- OPCIONES DE LA EMPRESA (empresas.opciones): las decide el SUPERUSUARIO con plataforma_opciones()
--   (la empresa no las cambia): hay negocios pequeños sin registrar y otros ya registrados.
--     itbis                 la empresa cobra ITBIS
--     itbis_tasa            18 (por ciento)
--     precio_incluye_itbis  el precio de la pieza YA trae el ITBIS (si no, se suma al facturar)
--     comprobantes          'ninguno' | 'tradicional' (B01, B02, B04…) | 'electronico' (E31, E32, E34…)
--     proforma              se pueden hacer proformas (cotizaciones)
-- TOTALES (_itbis): subtotal − descuento del cliente; con ITBIS aparte: base × tasa; con ITBIS incluido:
--   se separa del total. Régimen especial (B14/E44): sin ITBIS. La factura guarda base, ITBIS, tasa y
--   si venía incluido; total = lo que el cliente paga (cuentas por cobrar no cambia).
-- COMPROBANTES: secuencias autorizadas por la DGII (ncf_secuencias: tipo, desde, hasta, vence) que registra
--   quien tiene el permiso fiscal. Al facturar se toma el siguiente número (sin huecos: si algo falla, vuelve).
--   Tipo del cliente (clientes.tipo_comprobante) o, si no tiene: RNC de 9 dígitos → crédito fiscal; si no → consumo.
--   La nota de crédito de una factura con NCF lleva su B04/E34 con el NCF que modifica.
--   e-CF: se numera y queda «pendiente» de envío; la firma y el envío a la DGII los hace un proveedor
--   autorizado (fase siguiente).
-- REPORTES DGII: 607 (ventas y notas de crédito con NCF) y 608 (comprobantes anulados) por período AAAAMM.
-- Permiso nuevo: fiscal (secuencias de comprobantes y reportes DGII).
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Catálogos que crecen ──────────────────────────────────────────────────
alter table public.usuarios drop constraint usuarios_permisos_check;
alter table public.usuarios add constraint usuarios_permisos_check
  check (permisos <@ array['editar_piezas', 'editar_ubicacion', 'editar_precios', 'costos',
                           'entradas', 'ajustar_inventario', 'clientes', 'descuentos',
                           'conduces', 'preparar', 'facturar', 'anular_facturas',
                           'cobros', 'gastos', 'finanzas',
                           'devoluciones', 'editar_conduces', 'autorizar_credito', 'fiscal']::text[]);

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma'));

-- ── 2. Opciones de la empresa (las pone el superusuario) ─────────────────────
alter table public.empresas add column opciones jsonb not null default '{
  "itbis": false,
  "itbis_tasa": 18,
  "precio_incluye_itbis": false,
  "comprobantes": "ninguno",
  "proforma": false
}'::jsonb;

create function public._opciones(p_emp bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select '{"itbis": false, "itbis_tasa": 18, "precio_incluye_itbis": false, "comprobantes": "ninguno", "proforma": false}'::jsonb
         || coalesce((select opciones from empresas where id = p_emp), '{}'::jsonb)
$$;

create function public.plataforma_opciones(p_empresa bigint, p_opciones jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v jsonb; k text;
begin
  if not es_plataforma() then raise exception 'Solo el superusuario cambia las opciones de la empresa'; end if;
  if jsonb_typeof(p_opciones) is distinct from 'object' then raise exception 'Opciones no válidas'; end if;
  if not exists (select 1 from empresas where id = p_empresa) then raise exception 'La empresa no existe'; end if;
  for k in select jsonb_object_keys(p_opciones) loop
    if k not in ('itbis', 'itbis_tasa', 'precio_incluye_itbis', 'comprobantes', 'proforma') then
      raise exception 'Opción desconocida: %', k;
    end if;
  end loop;
  v := _opciones(p_empresa) || p_opciones;
  if jsonb_typeof(v -> 'itbis') <> 'boolean' or jsonb_typeof(v -> 'precio_incluye_itbis') <> 'boolean'
     or jsonb_typeof(v -> 'proforma') <> 'boolean' then
    raise exception 'Opciones no válidas';
  end if;
  if jsonb_typeof(v -> 'itbis_tasa') <> 'number' or (v ->> 'itbis_tasa')::numeric not between 0 and 100 then
    raise exception 'La tasa del ITBIS va de 0 a 100';
  end if;
  if coalesce(v ->> 'comprobantes', '') not in ('ninguno', 'tradicional', 'electronico') then
    raise exception 'Comprobantes: ninguno, tradicional o electrónico';
  end if;
  update empresas set opciones = v where id = p_empresa;
end $$;

-- ── 3. Totales con ITBIS ─────────────────────────────────────────────────────
/** Descuento, base, ITBIS y total de un subtotal (la misma cuenta que hace la pantalla). */
create function public._itbis(p_sub numeric, p_pct numeric, p_tasa numeric, p_incluye boolean,
  out o_descuento numeric, out o_base numeric, out o_itbis numeric, out o_total numeric)
language plpgsql immutable as $$
begin
  o_descuento := round(coalesce(p_sub, 0) * coalesce(p_pct, 0) / 100, 2);
  if coalesce(p_tasa, 0) <= 0 then
    o_base := coalesce(p_sub, 0) - o_descuento; o_itbis := 0; o_total := o_base;
  elsif p_incluye then
    o_total := coalesce(p_sub, 0) - o_descuento;
    o_itbis := round(o_total - o_total / (1 + p_tasa / 100), 2);
    o_base := o_total - o_itbis;
  else
    o_base := coalesce(p_sub, 0) - o_descuento;
    o_itbis := round(o_base * p_tasa / 100, 2);
    o_total := o_base + o_itbis;
  end if;
end $$;

/** Tasa del ITBIS que cobra la empresa (0 si no cobra). */
create function public._tasa(p_emp bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select case when (o ->> 'itbis')::boolean then (o ->> 'itbis_tasa')::numeric else 0 end from _opciones(p_emp) o
$$;

-- ── 4. Comprobantes fiscales ─────────────────────────────────────────────────
-- Tipo «lógico» (01 crédito fiscal, 02 consumo, 04 nota de crédito, 11 compras, 13 gastos menores,
-- 14 regímenes especiales, 15 gubernamental) → código según la empresa use NCF tradicional (B) o e-CF (E).
create function public._ncf_codigo(p_emp bigint, p_logico text) returns text
language sql stable security definer set search_path = public as $$
  select case _opciones(p_emp) ->> 'comprobantes'
           when 'tradicional' then 'B' || p_logico
           when 'electronico' then 'E' || case p_logico when '01' then '31' when '02' then '32' when '04' then '34'
                                                         when '11' then '41' when '13' then '43' when '14' then '44'
                                                         when '15' then '45' end
         end
$$;
create function public._ncf_logico(p_codigo text) returns text
language sql immutable as $$
  select case when left(p_codigo, 1) = 'B' then right(p_codigo, 2)
              else case right(p_codigo, 2) when '31' then '01' when '32' then '02' when '34' then '04' when '41' then '11'
                                           when '43' then '13' when '44' then '14' when '45' then '15' end end
$$;
create function public._comprobante_nombre(p_codigo text) returns text
language sql immutable as $$
  select case _ncf_logico(p_codigo)
           when '01' then 'Factura de crédito fiscal' when '02' then 'Factura de consumo'
           when '04' then 'Nota de crédito' when '11' then 'Comprobante de compras'
           when '13' then 'Comprobante de gastos menores' when '14' then 'Comprobante de regímenes especiales'
           when '15' then 'Comprobante gubernamental' end
         || case when left(p_codigo, 1) = 'E' then ' electrónica' else '' end
$$;
create function public._solo_digitos(t text) returns text
language sql immutable as $$ select regexp_replace(coalesce(t, ''), '\D', '', 'g') $$;

create table public.ncf_secuencias (
  id          bigint generated always as identity primary key,
  empresa_id  bigint not null default public.mi_empresa() references public.empresas(id),
  tipo        text not null check (tipo in ('B01', 'B02', 'B04', 'B11', 'B13', 'B14', 'B15',
                                            'E31', 'E32', 'E34', 'E41', 'E43', 'E44', 'E45')),
  desde       bigint not null check (desde > 0),
  hasta       bigint not null,
  siguiente   bigint not null,
  vence       date,
  activa      boolean not null default true,
  notas       text,
  creado_por  uuid default auth.uid(),
  creado_en   timestamptz not null default now(),
  check (hasta >= desde),
  check (siguiente between desde and hasta + 1),
  check (hasta <= case when left(tipo, 1) = 'B' then 99999999 else 9999999999 end)
);
create index on public.ncf_secuencias (empresa_id, tipo);

/** Registra una secuencia autorizada por la DGII (permiso fiscal). */
create function public.ncf_secuencia_registrar(p_tipo text, p_desde bigint, p_hasta bigint, p_vence date default null,
                                               p_notas text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_id bigint;
begin
  if v_emp is null or not tengo_permiso('fiscal') then raise exception 'No tiene permiso para los comprobantes fiscales'; end if;
  if _ncf_logico(coalesce(p_tipo, '')) is null or p_tipo not in ('B01', 'B02', 'B04', 'B11', 'B13', 'B14', 'B15',
                                                                  'E31', 'E32', 'E34', 'E41', 'E43', 'E44', 'E45') then
    raise exception 'Elija el tipo de comprobante';
  end if;
  if coalesce(p_desde, 0) <= 0 or coalesce(p_hasta, 0) < p_desde then raise exception 'Revise el rango: «desde» y «hasta»'; end if;
  if p_hasta > (case when left(p_tipo, 1) = 'B' then 99999999 else 9999999999 end) then
    raise exception 'El número es muy largo para %', p_tipo;
  end if;
  if p_vence is not null and p_vence < _hoy() then raise exception 'La fecha de vencimiento ya pasó'; end if;
  if exists (select 1 from ncf_secuencias where empresa_id = v_emp and tipo = p_tipo
               and int8range(desde, hasta, '[]') && int8range(p_desde, p_hasta, '[]')) then
    raise exception 'Ese rango se cruza con otra secuencia % ya registrada', p_tipo;
  end if;
  if exists (select 1 from facturas where empresa_id = v_emp and left(ncf, 3) = p_tipo
               and substr(ncf, 4)::bigint between p_desde and p_hasta) then
    raise exception 'Ya hay facturas con números de ese rango';
  end if;
  insert into ncf_secuencias (empresa_id, tipo, desde, hasta, siguiente, vence, notas)
  values (v_emp, p_tipo, p_desde, p_hasta, p_desde, p_vence, nullif(btrim(p_notas), ''))
  returning id into v_id;
  return v_id;
end $$;

create function public.ncf_secuencia_desactivar(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not tengo_permiso('fiscal') then raise exception 'No tiene permiso para los comprobantes fiscales'; end if;
  update ncf_secuencias set activa = false where id = p_id and empresa_id = mi_empresa();
  if not found then raise exception 'La secuencia no existe'; end if;
end $$;

/** Toma el siguiente comprobante de ese tipo (la fila queda bloqueada hasta el final: sin huecos). */
create function public._ncf_tomar(p_emp bigint, p_tipo text, out o_ncf text, out o_vence date)
language plpgsql security definer set search_path = public as $$
declare s ncf_secuencias%rowtype;
begin
  select * into s from ncf_secuencias
   where empresa_id = p_emp and tipo = p_tipo and activa and siguiente <= hasta and (vence is null or vence >= _hoy())
   order by desde limit 1 for update;
  if not found then
    raise exception 'No hay comprobantes % (%) disponibles: registre la secuencia autorizada por la DGII en Finanzas → Comprobantes fiscales',
      p_tipo, _comprobante_nombre(p_tipo);
  end if;
  update ncf_secuencias set siguiente = siguiente + 1 where id = s.id;
  o_ncf := p_tipo || lpad(s.siguiente::text, case when left(p_tipo, 1) = 'B' then 8 else 10 end, '0');
  o_vence := s.vence;
end $$;

-- ── 5. Clientes, facturas, devoluciones y notas de crédito: datos fiscales ──
alter table public.clientes add column tipo_comprobante text check (tipo_comprobante in ('01', '02', '14', '15'));

alter table public.facturas
  add column tipo_comprobante text,                               -- B01, B02, E31…
  add column ncf_vence        date,
  add column base             numeric(12,2),                      -- monto sin ITBIS (gravado o exento)
  add column itbis            numeric(12,2) not null default 0,
  add column itbis_tasa       numeric(5,2) not null default 0,
  add column itbis_incluido   boolean not null default false,
  add column anulacion_tipo   text check (anulacion_tipo in ('01', '02', '03', '04', '05', '06', '07', '08', '09', '10')),
  add column ecf_estado       text check (ecf_estado in ('pendiente', 'aceptado', 'rechazado'));
update public.facturas set base = total;
alter table public.facturas alter column base set not null;
create unique index facturas_ncf_unico on public.facturas (empresa_id, ncf) where ncf is not null;

alter table public.devoluciones
  add column base  numeric(12,2) not null default 0,
  add column itbis numeric(12,2) not null default 0;
update public.devoluciones set base = total;

alter table public.notas_credito
  add column tipo_comprobante text,
  add column ncf_modificado   text,
  add column ncf_vence        date,
  add column base             numeric(12,2) not null default 0,
  add column itbis            numeric(12,2) not null default 0,
  add column anulacion_tipo   text not null default '06'
             check (anulacion_tipo in ('01', '02', '03', '04', '05', '06', '07', '08', '09', '10'));
update public.notas_credito set base = monto;
create unique index notas_credito_ncf_unico on public.notas_credito (empresa_id, ncf) where ncf is not null;

-- La nota de crédito copia base e ITBIS de su devolución y, si la factura tiene NCF, lleva el suyo (B04/E34).
create function public._notas_credito_fiscal() returns trigger
language plpgsql security definer set search_path = public as $$
declare d devoluciones%rowtype; f facturas%rowtype; n record; v_tipo text;
begin
  select * into d from devoluciones where id = new.devolucion_id;
  select * into f from facturas where id = new.factura_id;
  new.base := d.base; new.itbis := d.itbis;
  if f.ncf is not null then
    v_tipo := coalesce(_ncf_codigo(new.empresa_id, '04'), case when left(f.ncf, 1) = 'E' then 'E34' else 'B04' end);
    select * into n from _ncf_tomar(new.empresa_id, v_tipo);
    new.tipo_comprobante := v_tipo; new.ncf := n.o_ncf; new.ncf_vence := n.o_vence; new.ncf_modificado := f.ncf;
  end if;
  return new;
end $$;
create trigger notas_credito_fiscal before insert on public.notas_credito
  for each row execute function public._notas_credito_fiscal();

-- ── 6. Devolución: su valor con el ITBIS de la factura ───────────────────────
create or replace function public.devolucion_registrar(p_factura bigint, p_motivo text, p_detalle text, p_lineas jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); f facturas%rowtype; v_id bigint; v_num int; r record; l factura_lineas%rowtype;
  v_sub numeric := 0; v_texto text; v_n int := 0; t record;
begin
  if v_emp is null or not tengo_permiso('devoluciones') then raise exception 'No tiene permiso para registrar devoluciones'; end if;
  select * into f from facturas where id = p_factura and empresa_id = v_emp for update;
  if not found then raise exception 'La factura no existe'; end if;
  if f.anulada then raise exception 'La factura % está anulada: no se puede devolver nada de ella', _doc('F', f.numero); end if;
  if p_motivo is null or _motivo_devolucion(p_motivo) = 'Otro' and p_motivo <> 'otro' then
    raise exception 'Elija el motivo de la devolución';
  end if;
  if length(btrim(coalesce(p_detalle, ''))) < 5 then raise exception 'Explique qué pasó con la pieza (al menos 5 letras)'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Elija al menos una pieza de la factura';
  end if;

  v_num := _siguiente(v_emp, 'devolucion');
  insert into devoluciones (empresa_id, numero, factura_id, cliente_id, motivo, detalle, subtotal, descuento, total)
  values (v_emp, v_num, f.id, f.cliente_id, p_motivo, btrim(p_detalle), 0, 0, 0) returning id into v_id;
  perform set_config('inv.devolucion', v_id::text, true);

  for r in
    select (e ->> 'linea_id')::bigint as linea_id, sum((e ->> 'cantidad')::int)::int as cantidad,
           bool_and(coalesce((e ->> 'reingresa')::boolean, true)) as reingresa
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    continue when coalesce(r.cantidad, 0) = 0;
    select * into l from factura_lineas where id = r.linea_id and factura_id = f.id;
    if not found then raise exception 'Una de las piezas no es de la factura %', _doc('F', f.numero); end if;
    if r.cantidad < 0 then raise exception 'Revise la cantidad de %', l.referencia; end if;
    if r.cantidad > l.cantidad - _devuelto(l.id) then
      raise exception 'De % se facturaron % y ya se devolvieron %: solo puede devolver %',
        l.referencia, l.cantidad, _devuelto(l.id), l.cantidad - _devuelto(l.id);
    end if;
    v_texto := 'Devolución ' || _doc('D', v_num) || ' de ' || _doc('F', f.numero) || ' (' || (f.cliente ->> 'nombre') || '): '
               || _motivo_devolucion(p_motivo) || ' · ' || btrim(p_detalle)
               || case when r.reingresa then '' else ' · NO vuelve al inventario' end;
    perform _mover(l.pieza_id, 'devolucion', case when r.reingresa then r.cantidad else 0 end, 0, v_texto,
                   null, f.conduce_id, f.id);
    insert into devolucion_lineas (devolucion_id, empresa_id, factura_linea_id, pieza_id, referencia, descripcion,
                                   cantidad, precio, importe, reingresa)
    values (v_id, v_emp, l.id, l.pieza_id, l.referencia, l.descripcion, r.cantidad, l.precio, r.cantidad * l.precio, r.reingresa);
    v_sub := v_sub + r.cantidad * l.precio;
    v_n := v_n + 1;
  end loop;
  perform set_config('inv.devolucion', '', true);
  if v_n = 0 then raise exception 'Ponga cuántas unidades devuelve de al menos una pieza'; end if;

  -- Mismo cálculo que la factura; si la factura salió sin ITBIS (régimen especial), la devolución tampoco lo lleva.
  select * into t from _itbis(v_sub, f.descuento_pct, f.itbis_tasa, f.itbis_incluido);
  if f.itbis = 0 then t.o_itbis := 0; t.o_total := t.o_base; end if;
  update devoluciones set subtotal = v_sub, descuento = t.o_descuento, base = t.o_base, itbis = t.o_itbis, total = t.o_total
   where id = v_id;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'total', t.o_total);
end $$;

-- ── 7. Facturar: ITBIS y comprobante fiscal ──────────────────────────────────
drop function public.conduce_facturar(bigint, text, text, bigint, text, int);
create function public.conduce_facturar(
  p_conduce bigint, p_condicion text default 'contado', p_metodo text default 'efectivo',
  p_cuenta bigint default null, p_referencia text default null, p_dias int default null,
  p_comprobante text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v conduces%rowtype; v_emp empresas%rowtype; v_cli clientes%rowtype; v_op jsonb; t record; n record;
  v_id bigint; v_num int; v_sub numeric; l record; v_linea bigint; v_log text; v_tipo text; v_ident text;
  v_ncf text; v_ncf_vence date;
  v_debe numeric; v_resto numeric; v_rec int; v_pago bigint; v_venc int; v_vencido numeric; v_uso text[] := '{}';
begin
  if not tengo_permiso('facturar') then raise exception 'No tiene permiso para facturar'; end if;
  select * into v from conduces where id = p_conduce and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if v.estado not in ('retenido', 'preparado') then raise exception 'El conduce está %', v.estado; end if;
  if coalesce(p_condicion, '') not in ('contado', 'credito') then raise exception 'Elija contado o crédito'; end if;
  select * into v_emp from empresas where id = v.empresa_id;
  select * into v_cli from clientes where id = v.cliente_id for update;
  if v_cli.cerrado then raise exception 'El cliente % está CERRADO: %. Para facturarle hay que reabrirlo', v_cli.nombre, v_cli.cerrado_motivo; end if;
  v_op := _opciones(v.empresa_id);
  select sum(cantidad * precio) into v_sub from conduce_lineas where conduce_id = p_conduce;
  select * into t from _itbis(v_sub, v.descuento, _tasa(v.empresa_id), (v_op ->> 'precio_incluye_itbis')::boolean);

  -- Comprobante fiscal
  if v_op ->> 'comprobantes' <> 'ninguno' then
    v_ident := _solo_digitos(v_cli.rnc_cedula);
    v_log := coalesce(nullif(btrim(p_comprobante), ''), v_cli.tipo_comprobante,
                      case when length(v_ident) = 9 then '01' else '02' end);
    if v_log not in ('01', '02', '14', '15') then raise exception 'Tipo de comprobante no válido'; end if;
    if v_log <> '02' and length(v_ident) not in (9, 11) then
      raise exception 'Para % el cliente necesita RNC (9 dígitos) o cédula (11 dígitos): complete sus datos', lower(_comprobante_nombre('B' || v_log));
    end if;
    if v_log = '14' then t.o_itbis := 0; t.o_total := t.o_base; end if;          -- régimen especial: exento de ITBIS
    if v_log = '02' and t.o_total >= 250000 and length(v_ident) not in (9, 11) then
      raise exception 'Una factura de consumo de RD$ 250,000 o más lleva el RNC o la cédula del cliente: complete sus datos';
    end if;
    v_tipo := _ncf_codigo(v.empresa_id, v_log);
    select * into n from _ncf_tomar(v.empresa_id, v_tipo);
    v_ncf := n.o_ncf; v_ncf_vence := n.o_vence;
  end if;

  if p_condicion = 'credito' then
    if v_cli.credito_limite <= 0 then
      raise exception 'El cliente % no tiene crédito aprobado: facture de contado o pida que le den crédito', v_cli.nombre;
    end if;
    select count(*), coalesce(sum(s), 0) into v_venc, v_vencido
      from (select f.total - _pagado(f.id) s from facturas f
             where f.cliente_id = v.cliente_id and not f.anulada and f.vence < _hoy()) x where s > 0;
    if v_venc > 0 then
      if not _cotejo(v_cli.permite_vencidas, v_cli.permite_vencidas_hasta) then
        raise exception 'El cliente tiene % factura(s) vencida(s) por %: para facturarle a crédito hace falta la autorización «Facturar con facturas vencidas»',
          v_venc, _rd(v_vencido);
      end if;
      v_uso := v_uso || ('con ' || v_venc || ' factura(s) vencida(s) por ' || _rd(v_vencido));
    end if;
    select coalesce(sum(f.total), 0) - coalesce(sum(_pagado(f.id)), 0) into v_debe
      from facturas f where f.cliente_id = v.cliente_id and not f.anulada;
    v_debe := v_debe - coalesce((select sum(_libre(id)) from pagos where cliente_id = v.cliente_id and not anulado), 0);
    if v_debe + t.o_total > v_cli.credito_limite then
      if not _cotejo(v_cli.permite_exceder, v_cli.permite_exceder_hasta) then
        raise exception 'Pasa el límite de crédito de % (debe %, esta factura es de %): hace falta la autorización «Pasar el límite de crédito»',
          _rd(v_cli.credito_limite), _rd(greatest(v_debe, 0)), _rd(t.o_total);
      end if;
      v_uso := v_uso || ('pasando el límite (' || _rd(v_cli.credito_limite) || '; queda debiendo ' || _rd(v_debe + t.o_total) || ')');
    end if;
  end if;

  v_num := _siguiente(v.empresa_id, 'factura');
  insert into facturas (empresa_id, numero, conduce_id, conduce_numero, cliente_id, empresa, cliente,
                        registrado_por, registrado_nombre, facturado_nombre,
                        subtotal, descuento_pct, descuento_monto, total, condicion, vence,
                        tipo_comprobante, ncf, ncf_vence, base, itbis, itbis_tasa, itbis_incluido, ecf_estado)
  values (v.empresa_id, v_num, p_conduce, v.numero, v.cliente_id,
          jsonb_build_object('nombre', v_emp.nombre, 'rnc', v_emp.rnc, 'telefono', v_emp.telefono,
                             'whatsapp', v_emp.whatsapp, 'correo', v_emp.correo,
                             'direccion', v_emp.direccion, 'logo_path', v_emp.logo_path,
                             'pie_factura', v_emp.pie_factura),
          jsonb_build_object('codigo', v_cli.codigo, 'nombre', v_cli.nombre,
                             'rnc_cedula', v_cli.rnc_cedula, 'telefono', v_cli.telefono,
                             'whatsapp', v_cli.whatsapp, 'direccion', v_cli.direccion),
          v.creado_por, (select nombre from usuarios where user_id = v.creado_por),
          (select nombre from usuarios where user_id = auth.uid()),
          v_sub, v.descuento, t.o_descuento, t.o_total, p_condicion,
          _hoy() + case when p_condicion = 'credito' then greatest(coalesce(p_dias, v_cli.credito_dias), 0) else 0 end,
          v_tipo, v_ncf, v_ncf_vence, t.o_base, t.o_itbis, _tasa(v.empresa_id),
          coalesce((v_op ->> 'precio_incluye_itbis')::boolean, false) and _tasa(v.empresa_id) > 0,
          case when left(v_tipo, 1) = 'E' then 'pendiente' end)
  returning id into v_id;
  for l in select cl.*, p.referencia, p.nombre, p.calidad, pc.costo
             from conduce_lineas cl join piezas p on p.id = cl.pieza_id
             left join piezas_costos pc on pc.pieza_id = cl.pieza_id
            where cl.conduce_id = p_conduce order by cl.pieza_id loop
    insert into factura_lineas (factura_id, empresa_id, pieza_id, referencia, descripcion, calidad, cantidad, precio, importe)
    values (v_id, v.empresa_id, l.pieza_id, l.referencia, l.nombre, l.calidad, l.cantidad, l.precio, l.cantidad * l.precio)
    returning id into v_linea;
    insert into factura_costos (linea_id, empresa_id, costo) values (v_linea, v.empresa_id, l.costo);
    perform _mover(l.pieza_id, 'salida', -l.cantidad, -l.cantidad, null, null, p_conduce, v_id);
  end loop;
  update conduces set estado = 'facturado', factura_id = v_id where id = p_conduce;
  if cardinality(v_uso) > 0 then
    insert into cliente_notas (empresa_id, cliente_id, tipo, texto)
    values (v.empresa_id, v.cliente_id, 'cotejo', 'Factura ' || _doc('F', v_num) || ' a crédito con autorización, '
            || array_to_string(v_uso, ' y ') || '. Facturó ' || coalesce((select nombre from usuarios where user_id = auth.uid()), '—'));
  end if;

  perform _aplicar_a_favor(v.cliente_id, v_id);
  v_resto := t.o_total - _pagado(v_id);
  if p_condicion = 'contado' and v_resto > 0 then
    if coalesce(p_metodo, '') not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
      raise exception 'Elija cómo pagó (efectivo, transferencia, tarjeta, cheque u otro)';
    end if;
    v_rec := _siguiente(v.empresa_id, 'recibo');
    insert into pagos (empresa_id, numero, cliente_id, monto, metodo, cuenta_id, referencia, factura_id, notas)
    values (v.empresa_id, v_rec, v.cliente_id, v_resto, p_metodo, _cuenta(v.empresa_id, p_cuenta),
            nullif(btrim(p_referencia), ''), v_id, 'Factura de contado ' || _doc('F', v_num))
    returning id into v_pago;
    insert into pago_aplicaciones (pago_id, factura_id, empresa_id, monto) values (v_pago, v_id, v.empresa_id, v_resto);
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'recibo', v_rec, 'ncf', v_ncf, 'total', t.o_total);
end $$;

-- ── 8. Anular factura: tipo de anulación para el 608 ─────────────────────────
drop function public.factura_anular(bigint, text);
create function public.factura_anular(p_factura bigint, p_motivo text, p_tipo_anulacion text default '04') returns void
language plpgsql security definer set search_path = public as $$
declare v facturas%rowtype; l record;
begin
  if not tengo_permiso('anular_facturas') then raise exception 'No tiene permiso para anular facturas'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  if coalesce(p_tipo_anulacion, '') not in ('01', '02', '03', '04', '05', '06', '07', '08', '09', '10') then
    raise exception 'Elija el tipo de anulación (DGII)';
  end if;
  select * into v from facturas where id = p_factura and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La factura no existe'; end if;
  if v.anulada then raise exception 'La factura ya está anulada'; end if;
  if exists (select 1 from devoluciones where factura_id = p_factura and not anulada) then
    raise exception 'La factura tiene devoluciones: anule primero las devoluciones (y sus notas de crédito)';
  end if;
  for l in select * from factura_lineas where factura_id = p_factura order by pieza_id loop
    perform _mover(l.pieza_id, 'devolucion', l.cantidad, 0, btrim(p_motivo), null, v.conduce_id, p_factura);
  end loop;
  delete from pago_aplicaciones where factura_id = p_factura;
  update facturas set anulada = true, anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo),
                      anulacion_tipo = p_tipo_anulacion
   where id = p_factura;
  update conduces set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(),
                      motivo_anulacion = 'Factura ' || v.numero || ' anulada: ' || btrim(p_motivo)
   where id = v.conduce_id;
  perform _aplicar_a_favor(v.cliente_id);
end $$;

-- ── 9. Proformas (cotizaciones): no retienen; se convierten en conduce ───────
create table public.proformas (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,
  cliente_id       bigint references public.clientes(id),
  cliente_nombre   text,                               -- cliente de paso (sin ficha)
  fecha            timestamptz not null default now(),
  validez_dias     int not null default 15 check (validez_dias between 1 and 365),
  descuento        numeric(5,2) not null default 0,
  notas            text,
  estado           text not null default 'abierta' check (estado in ('abierta', 'convertida', 'anulada')),
  conduce_id       bigint references public.conduces(id),
  creado_por       uuid default auth.uid(),
  editado_en       timestamptz,
  anulada_por      uuid,
  anulada_en       timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero),
  check (cliente_id is not null or btrim(coalesce(cliente_nombre, '')) <> '')
);
create index on public.proformas (empresa_id, estado);
create table public.proforma_lineas (
  id          bigint generated always as identity primary key,
  proforma_id bigint not null references public.proformas(id) on delete cascade,
  empresa_id  bigint not null references public.empresas(id),
  pieza_id    bigint not null references public.piezas(id),
  cantidad    int not null check (cantidad > 0),
  precio      numeric(12,2) not null,
  unique (proforma_id, pieza_id)
);

/** Crea (p_proforma null) o cambia una proforma abierta. p_lineas: [{pieza_id, cantidad}] al precio de hoy. */
create function public.proforma_guardar(p_proforma bigint, p_cliente bigint, p_cliente_nombre text, p_lineas jsonb,
                                        p_notas text default null, p_validez int default 15) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_cli clientes%rowtype; pf proformas%rowtype; v_id bigint; v_num int; r record; v_n int := 0;
begin
  if v_emp is null or not tengo_permiso('conduces') then raise exception 'No tiene permiso para hacer proformas'; end if;
  if not coalesce((_opciones(v_emp) ->> 'proforma')::boolean, false) then raise exception 'La proforma no está activada para esta empresa'; end if;
  if p_cliente is not null then
    select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp;
    if not found then raise exception 'El cliente no existe'; end if;
    if v_cli.cerrado then raise exception 'El cliente % está CERRADO: %', v_cli.nombre, v_cli.cerrado_motivo; end if;
  elsif nullif(btrim(p_cliente_nombre), '') is null then
    raise exception 'Elija el cliente o escriba a nombre de quién va la proforma';
  end if;
  if coalesce(p_validez, 0) not between 1 and 365 then raise exception 'La validez va de 1 a 365 días'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;

  if p_proforma is null then
    v_num := _siguiente(v_emp, 'proforma');
    insert into proformas (empresa_id, numero, cliente_id, cliente_nombre, validez_dias, descuento, notas)
    values (v_emp, v_num, p_cliente, case when p_cliente is null then upper(btrim(p_cliente_nombre)) end, p_validez,
            coalesce(v_cli.descuento, 0), nullif(btrim(p_notas), ''))
    returning id into v_id;
  else
    select * into pf from proformas where id = p_proforma and empresa_id = v_emp for update;
    if not found then raise exception 'La proforma no existe'; end if;
    if pf.estado <> 'abierta' then raise exception 'La proforma % está %', _doc('P', pf.numero), pf.estado; end if;
    update proformas set cliente_id = p_cliente, cliente_nombre = case when p_cliente is null then upper(btrim(p_cliente_nombre)) end,
                         validez_dias = p_validez, descuento = coalesce(v_cli.descuento, 0), notas = nullif(btrim(p_notas), ''),
                         editado_en = now()
     where id = pf.id;
    delete from proforma_lineas where proforma_id = pf.id;
    v_id := pf.id; v_num := pf.numero;
  end if;

  for r in select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
             from jsonb_array_elements(p_lineas) e group by 1 order by 1 loop
    continue when coalesce(r.cantidad, 0) = 0;
    if r.cantidad < 0 then raise exception 'Revise las cantidades'; end if;
    insert into proforma_lineas (proforma_id, empresa_id, pieza_id, cantidad, precio)
    select v_id, v_emp, p.id, r.cantidad, p.precio from piezas p where p.id = r.pieza_id and p.empresa_id = v_emp and p.activa;
    if not found then raise exception 'Una de las piezas no existe'; end if;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Agregue al menos una pieza'; end if;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

/** Convierte la proforma en conduce (retiene lo que haya disponible, como un conduce nuevo).
    Si la proforma sigue vigente, el conduce respeta los precios cotizados. */
create function public.proforma_convertir(p_proforma bigint, p_cliente bigint default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); pf proformas%rowtype; v_cli bigint; c jsonb;
begin
  if v_emp is null or not tengo_permiso('conduces') then raise exception 'No tiene permiso para hacer conduces'; end if;
  select * into pf from proformas where id = p_proforma and empresa_id = v_emp for update;
  if not found then raise exception 'La proforma no existe'; end if;
  if pf.estado <> 'abierta' then raise exception 'La proforma % está %', _doc('P', pf.numero), pf.estado; end if;
  v_cli := coalesce(p_cliente, pf.cliente_id);
  if v_cli is null then raise exception 'Elija el cliente de la cartera (o créelo) para hacer el conduce'; end if;
  c := conduce_crear(v_cli,
         (select jsonb_agg(jsonb_build_object('pieza_id', pieza_id, 'cantidad', cantidad) order by id)
            from proforma_lineas where proforma_id = pf.id),
         trim(both ' ·' from coalesce(pf.notas, '') || ' · Desde la proforma ' || _doc('P', pf.numero)));
  if (pf.fecha at time zone 'America/Santo_Domingo')::date + pf.validez_dias >= _hoy() then
    update conduce_lineas cl set precio = pl.precio
      from proforma_lineas pl where pl.proforma_id = pf.id and pl.pieza_id = cl.pieza_id and cl.conduce_id = (c ->> 'id')::bigint;
  end if;
  update proformas set estado = 'convertida', conduce_id = (c ->> 'id')::bigint, cliente_id = v_cli where id = pf.id;
  return c;
end $$;

create function public.proforma_anular(p_proforma bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare pf proformas%rowtype;
begin
  if not tengo_permiso('conduces') then raise exception 'No tiene permiso para anular proformas'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into pf from proformas where id = p_proforma and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La proforma no existe'; end if;
  if pf.estado <> 'abierta' then raise exception 'La proforma % está %', _doc('P', pf.numero), pf.estado; end if;
  update proformas set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = pf.id;
end $$;

-- ── 10. Reportes DGII ────────────────────────────────────────────────────────
/** Formato 607 (ventas de bienes y servicios) de un período AAAAMM: facturas y notas de crédito con NCF. */
create function public.dgii_607(p_periodo text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_desde date; v_hasta date; v_filas jsonb;
begin
  if v_emp is null or not tengo_permiso('fiscal', 'finanzas') then raise exception 'No tiene permiso para los reportes de la DGII'; end if;
  if coalesce(p_periodo, '') !~ '^\d{4}(0[1-9]|1[0-2])$' then raise exception 'Período no válido (AAAAMM)'; end if;
  v_desde := to_date(p_periodo || '01', 'YYYYMMDD');
  v_hasta := (v_desde + interval '1 month')::date - 1;
  with fac as (
    select f.*, _solo_digitos(f.cliente ->> 'rnc_cedula') as ident,
           coalesce((select sum(p.monto) filter (where p.metodo = 'efectivo') from pagos p
                      where p.factura_id = f.id and p.tipo = 'cobro' and not p.anulado), 0) as ef,
           coalesce((select sum(p.monto) filter (where p.metodo in ('transferencia', 'cheque')) from pagos p
                      where p.factura_id = f.id and p.tipo = 'cobro' and not p.anulado), 0) as ch,
           coalesce((select sum(p.monto) filter (where p.metodo = 'tarjeta') from pagos p
                      where p.factura_id = f.id and p.tipo = 'cobro' and not p.anulado), 0) as tj
      from facturas f
     where f.empresa_id = v_emp and f.ncf is not null and not f.anulada
       and (f.fecha at time zone 'America/Santo_Domingo')::date between v_desde and v_hasta),
  filas as (
    select f.fecha, jsonb_build_object(
             'tipo', 'factura', 'id', f.id, 'numero', f.numero, 'cliente', f.cliente ->> 'nombre',
             'rnc', nullif(f.ident, ''), 'tipo_id', case length(f.ident) when 9 then '1' when 11 then '2' end,
             'ncf', f.ncf, 'ncf_modificado', null, 'tipo_ingreso', '01',
             'fecha', to_char(f.fecha at time zone 'America/Santo_Domingo', 'YYYYMMDD'), 'fecha_retencion', null,
             'monto', f.base, 'itbis', f.itbis, 'itbis_retenido', 0, 'itbis_percibido', 0, 'isr_retenido', 0,
             'isr_percibido', 0, 'selectivo', 0, 'otros_impuestos', 0, 'propina', 0,
             'efectivo', case when f.condicion = 'credito' then 0 else f.ef end,
             'cheque', case when f.condicion = 'credito' then 0 else f.ch end,
             'tarjeta', case when f.condicion = 'credito' then 0 else f.tj end,
             'credito', case when f.condicion = 'credito' then f.total else 0 end,
             'bonos', 0, 'permuta', 0,
             'otras', case when f.condicion = 'credito' then 0 else greatest(f.total - f.ef - f.ch - f.tj, 0) end) as fila
      from fac f
    union all
    select n.fecha, jsonb_build_object(
             'tipo', 'nota_credito', 'id', n.id, 'numero', n.numero, 'cliente', f.cliente ->> 'nombre',
             'rnc', nullif(_solo_digitos(f.cliente ->> 'rnc_cedula'), ''),
             'tipo_id', case length(_solo_digitos(f.cliente ->> 'rnc_cedula')) when 9 then '1' when 11 then '2' end,
             'ncf', n.ncf, 'ncf_modificado', n.ncf_modificado, 'tipo_ingreso', '01',
             'fecha', to_char(n.fecha at time zone 'America/Santo_Domingo', 'YYYYMMDD'), 'fecha_retencion', null,
             'monto', n.base, 'itbis', n.itbis, 'itbis_retenido', 0, 'itbis_percibido', 0, 'isr_retenido', 0,
             'isr_percibido', 0, 'selectivo', 0, 'otros_impuestos', 0, 'propina', 0,
             'efectivo', 0, 'cheque', 0, 'tarjeta', 0, 'credito', 0, 'bonos', 0, 'permuta', 0, 'otras', 0)
      from notas_credito n join facturas f on f.id = n.factura_id
     where n.empresa_id = v_emp and n.ncf is not null and not n.anulada
       and (n.fecha at time zone 'America/Santo_Domingo')::date between v_desde and v_hasta)
  select coalesce(jsonb_agg(fila order by fecha, fila ->> 'ncf'), '[]') into v_filas from filas;
  return jsonb_build_object(
    'rnc', (select _solo_digitos(rnc) from empresas where id = v_emp), 'periodo', p_periodo, 'filas', v_filas,
    'facturas', (select count(*) from jsonb_array_elements(v_filas) x where x ->> 'tipo' = 'factura'),
    'notas_credito', (select count(*) from jsonb_array_elements(v_filas) x where x ->> 'tipo' = 'nota_credito'),
    'monto', (select coalesce(sum(case when x ->> 'tipo' = 'factura' then 1 else -1 end * (x ->> 'monto')::numeric), 0) from jsonb_array_elements(v_filas) x),
    'itbis', (select coalesce(sum(case when x ->> 'tipo' = 'factura' then 1 else -1 end * (x ->> 'itbis')::numeric), 0) from jsonb_array_elements(v_filas) x));
end $$;

/** Formato 608 (comprobantes anulados) de un período AAAAMM. */
create function public.dgii_608(p_periodo text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_desde date; v_hasta date; v_filas jsonb;
begin
  if v_emp is null or not tengo_permiso('fiscal', 'finanzas') then raise exception 'No tiene permiso para los reportes de la DGII'; end if;
  if coalesce(p_periodo, '') !~ '^\d{4}(0[1-9]|1[0-2])$' then raise exception 'Período no válido (AAAAMM)'; end if;
  v_desde := to_date(p_periodo || '01', 'YYYYMMDD');
  v_hasta := (v_desde + interval '1 month')::date - 1;
  with filas as (
    select f.anulada_en as en, jsonb_build_object('tipo', 'factura', 'id', f.id, 'numero', f.numero, 'ncf', f.ncf,
             'fecha', to_char(f.fecha at time zone 'America/Santo_Domingo', 'YYYYMMDD'),
             'tipo_anulacion', coalesce(f.anulacion_tipo, '04'), 'motivo', f.motivo_anulacion) as fila
      from facturas f
     where f.empresa_id = v_emp and f.ncf is not null and f.anulada
       and (f.anulada_en at time zone 'America/Santo_Domingo')::date between v_desde and v_hasta
    union all
    select n.anulada_en, jsonb_build_object('tipo', 'nota_credito', 'id', n.id, 'numero', n.numero, 'ncf', n.ncf,
             'fecha', to_char(n.fecha at time zone 'America/Santo_Domingo', 'YYYYMMDD'),
             'tipo_anulacion', n.anulacion_tipo, 'motivo', n.motivo_anulacion)
      from notas_credito n
     where n.empresa_id = v_emp and n.ncf is not null and n.anulada
       and (n.anulada_en at time zone 'America/Santo_Domingo')::date between v_desde and v_hasta)
  select coalesce(jsonb_agg(fila order by en), '[]') into v_filas from filas;
  return jsonb_build_object('rnc', (select _solo_digitos(rnc) from empresas where id = v_emp), 'periodo', p_periodo, 'filas', v_filas);
end $$;

-- ── 11. Resumen de finanzas: ventas netas SIN ITBIS (el ITBIS es del Estado, no ingreso) ───
-- ventas_netas = ventas − ITBIS − (notas de crédito − su ITBIS). El costo de lo vendido resta lo devuelto
-- que volvió al inventario. utilidad_bruta = ventas_netas − costo.
alter function public.finanzas_resumen(date, date) rename to _finanzas_resumen_0010;
create function public.finanzas_resumen(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  r jsonb := _finanzas_resumen_0010(p_desde, p_hasta); v_emp bigint := mi_empresa();
  v_itbis numeric; v_itbis_nc numeric; v_netas numeric; v_dev numeric;
begin
  select coalesce(sum(itbis), 0) into v_itbis from facturas
   where empresa_id = v_emp and not anulada and (fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta;
  select coalesce(sum(itbis), 0) into v_itbis_nc from notas_credito
   where empresa_id = v_emp and not anulada and (fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta;
  v_netas := (r ->> 'ventas')::numeric - v_itbis - ((r ->> 'notas_credito')::numeric - v_itbis_nc);
  r := r || jsonb_build_object('itbis', v_itbis, 'itbis_notas_credito', v_itbis_nc,
                               'ventas_sin_itbis', (r ->> 'ventas')::numeric - v_itbis, 'ventas_netas', v_netas);
  if r ? 'costo_ventas' and r ->> 'costo_ventas' is not null then
    select coalesce(round(sum(dl.cantidad * fc.costo), 2), 0) into v_dev
      from devolucion_lineas dl join devoluciones d on d.id = dl.devolucion_id
      join factura_costos fc on fc.linea_id = dl.factura_linea_id
     where d.empresa_id = v_emp and not d.anulada and dl.reingresa
       and (d.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta;
    r := r || jsonb_build_object('costo_devuelto', v_dev,
                                 'costo_ventas', (r ->> 'costo_ventas')::numeric - v_dev,
                                 'utilidad_bruta', v_netas - ((r ->> 'costo_ventas')::numeric - v_dev));
  end if;
  return r;
end $$;

-- ── 12. Vistas ───────────────────────────────────────────────────────────────
create or replace view public.vista_facturas with (security_invoker = true) as
select f.id, f.empresa_id, f.numero, f.conduce_id, f.conduce_numero, f.cliente_id, f.fecha, f.vence, f.condicion,
       f.cliente ->> 'nombre' as cliente_nombre, cl.codigo as cliente_codigo, cl.telefono as cliente_telefono,
       f.subtotal, f.descuento_monto, f.total, f.anulada, f.motivo_anulacion,
       f.registrado_nombre, f.facturado_nombre,
       x.pagado, case when f.anulada then 0 else f.total - x.pagado end as saldo,
       case when f.anulada then 'anulada'
            when f.total - x.pagado <= 0 then 'pagada'
            when f.vence < (now() at time zone 'America/Santo_Domingo')::date then 'vencida'
            else 'pendiente' end as estado_pago,
       case when not f.anulada and f.total - x.pagado > 0
            then greatest((now() at time zone 'America/Santo_Domingo')::date - f.vence, 0) else 0 end as dias_vencida,
       f.ncf,
       coalesce((select sum(n.monto) from notas_credito n where n.factura_id = f.id and not n.anulada), 0) as devuelto,
       f.tipo_comprobante, f.base, f.itbis, f.ecf_estado, f.ncf_vence, f.descuento_pct, f.itbis_tasa, f.itbis_incluido
from facturas f
join clientes cl on cl.id = f.cliente_id
cross join lateral (
  select coalesce(sum(a.monto), 0) as pagado from pago_aplicaciones a join pagos p on p.id = a.pago_id
   where a.factura_id = f.id and not p.anulado) x;

drop view public.vista_devoluciones;
create view public.vista_devoluciones with (security_invoker = true) as
select d.*, f.numero as factura_numero, f.ncf as factura_ncf, f.fecha as factura_fecha,
       cl.codigo as cliente_codigo, cl.nombre as cliente_nombre, u.nombre as creado_nombre,
       t.lineas, t.unidades, t.reingresan, n.id as nota_id, n.numero as nota_numero
from devoluciones d
join facturas f on f.id = d.factura_id
join clientes cl on cl.id = d.cliente_id
left join usuarios u on u.user_id = d.creado_por
left join notas_credito n on n.devolucion_id = d.id and not n.anulada
cross join lateral (
  select count(*)::int as lineas, coalesce(sum(l.cantidad), 0)::int as unidades,
         coalesce(sum(l.cantidad) filter (where l.reingresa), 0)::int as reingresan
  from devolucion_lineas l where l.devolucion_id = d.id) t;

drop view public.vista_notas_credito;
create view public.vista_notas_credito with (security_invoker = true) as
select n.*, d.numero as devolucion_numero, d.motivo as devolucion_motivo, f.numero as factura_numero, f.ncf as factura_ncf,
       cl.codigo as cliente_codigo, cl.nombre as cliente_nombre, cl.rnc_cedula as cliente_rnc,
       u.nombre as creado_nombre, c.nombre as cuenta_nombre, p.id as pago_id,
       coalesce(p.reembolsado, 0) as reembolsado,
       coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0) as aplicado,
       case when n.anulada then 0 else coalesce(p.monto - p.reembolsado
            - coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0), 0) end as a_favor
from notas_credito n
join devoluciones d on d.id = n.devolucion_id
join facturas f on f.id = n.factura_id
join clientes cl on cl.id = n.cliente_id
left join usuarios u on u.user_id = n.creado_por
left join cuentas c on c.id = n.reembolso_cuenta_id
left join pagos p on p.nota_credito_id = n.id;

create view public.vista_ncf_secuencias with (security_invoker = true) as
select s.*, _comprobante_nombre(s.tipo) as nombre, greatest(s.hasta - s.siguiente + 1, 0) as quedan,
       s.siguiente - s.desde as usados,
       case when not s.activa then 'inactiva' when s.siguiente > s.hasta then 'agotada'
            when s.vence is not null and s.vence < (now() at time zone 'America/Santo_Domingo')::date then 'vencida'
            else 'activa' end as estado
from ncf_secuencias s;

-- Comprobantes emitidos (facturas y notas de crédito con NCF), para consultarlos.
create view public.vista_comprobantes with (security_invoker = true) as
select f.empresa_id, 'factura'::text as documento, f.id, f.numero, f.fecha, f.tipo_comprobante, f.ncf, null::text as ncf_modificado,
       f.cliente ->> 'nombre' as cliente_nombre, f.cliente ->> 'rnc_cedula' as cliente_rnc, f.base, f.itbis, f.total,
       f.anulada, f.ecf_estado
  from facturas f where f.ncf is not null
union all
select n.empresa_id, 'nota_credito', n.id, n.numero, n.fecha, n.tipo_comprobante, n.ncf, n.ncf_modificado,
       f.cliente ->> 'nombre', f.cliente ->> 'rnc_cedula', n.base, n.itbis, n.monto, n.anulada, null
  from notas_credito n join facturas f on f.id = n.factura_id where n.ncf is not null;

create view public.vista_proformas with (security_invoker = true) as
select pf.*, coalesce(cl.nombre, pf.cliente_nombre) as cliente, cl.codigo as cliente_codigo, cl.telefono as cliente_telefono,
       u.nombre as creado_nombre, c.numero as conduce_numero, t.lineas, t.unidades, t.subtotal,
       (pf.fecha at time zone 'America/Santo_Domingo')::date + pf.validez_dias as vence,
       pf.estado = 'abierta' and (pf.fecha at time zone 'America/Santo_Domingo')::date + pf.validez_dias
                                 < (now() at time zone 'America/Santo_Domingo')::date as vencida
from proformas pf
left join clientes cl on cl.id = pf.cliente_id
left join usuarios u on u.user_id = pf.creado_por
left join conduces c on c.id = pf.conduce_id
cross join lateral (
  select count(*)::int as lineas, coalesce(sum(l.cantidad), 0)::int as unidades, coalesce(sum(l.cantidad * l.precio), 0) as subtotal
    from proforma_lineas l where l.proforma_id = pf.id) t;

-- ── 13. RLS ──────────────────────────────────────────────────────────────────
alter table public.ncf_secuencias  enable row level security;
alter table public.proformas       enable row level security;
alter table public.proforma_lineas enable row level security;
create policy ncf_sel on public.ncf_secuencias  for select to authenticated using (empresa_id = mi_empresa());
create policy prf_sel on public.proformas       for select to authenticated using (empresa_id = mi_empresa());
create policy prl_sel on public.proforma_lineas for select to authenticated using (empresa_id = mi_empresa());

-- ── 14. Privilegios ──────────────────────────────────────────────────────────
revoke all on public.ncf_secuencias, public.proformas, public.proforma_lineas, public.vista_ncf_secuencias,
              public.vista_comprobantes, public.vista_proformas, public.vista_devoluciones, public.vista_notas_credito
  from anon, authenticated;
revoke all on function public._opciones(bigint), public.plataforma_opciones(bigint, jsonb),
  public._itbis(numeric, numeric, numeric, boolean), public._tasa(bigint), public._ncf_codigo(bigint, text),
  public._ncf_logico(text), public._comprobante_nombre(text), public._solo_digitos(text),
  public.ncf_secuencia_registrar(text, bigint, bigint, date, text), public.ncf_secuencia_desactivar(bigint),
  public._ncf_tomar(bigint, text), public._notas_credito_fiscal(),
  public.conduce_facturar(bigint, text, text, bigint, text, int, text), public.factura_anular(bigint, text, text),
  public.proforma_guardar(bigint, bigint, text, jsonb, text, int), public.proforma_convertir(bigint, bigint),
  public.proforma_anular(bigint, text), public.dgii_607(text), public.dgii_608(text),
  public._finanzas_resumen_0010(date, date), public.finanzas_resumen(date, date)
  from public, anon, authenticated;

grant select on public.ncf_secuencias, public.proformas, public.proforma_lineas, public.vista_ncf_secuencias,
                public.vista_comprobantes, public.vista_proformas, public.vista_devoluciones, public.vista_notas_credito
  to authenticated;
grant insert (tipo_comprobante), update (tipo_comprobante) on public.clientes to authenticated;
grant usage on all sequences in schema public to authenticated;

grant execute on function public._comprobante_nombre(text), public._ncf_logico(text), public._solo_digitos(text),
  public.plataforma_opciones(bigint, jsonb),
  public.ncf_secuencia_registrar(text, bigint, bigint, date, text), public.ncf_secuencia_desactivar(bigint),
  public.conduce_facturar(bigint, text, text, bigint, text, int, text), public.factura_anular(bigint, text, text),
  public.proforma_guardar(bigint, bigint, text, jsonb, text, int), public.proforma_convertir(bigint, bigint),
  public.proforma_anular(bigint, text), public.dgii_607(text), public.dgii_608(text), public.finanzas_resumen(date, date)
  to authenticated;
