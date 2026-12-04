-- ════════════════════════════════════════════════════════════════════════════
-- 0010 · Devoluciones, notas de crédito, clientes y conduces (pedido del 3-dic-2026)
--
-- DEVOLUCIONES (permiso devoluciones; D-00001): siempre de una FACTURA; se elige qué líneas y cuántas
--   (nunca más de lo vendido menos lo ya devuelto). Motivo de un catálogo + detalle obligatorio.
--   Cada línea va al kardex de la pieza (tipo devolucion) con el motivo: si vuelve al inventario
--   suma existencia; si no (dañada), queda la constancia con existencia 0.
-- NOTAS DE CRÉDITO (NC-00001): siempre de una devolución. Su monto rebaja primero el saldo de esa
--   factura; lo que sobra queda A FAVOR del cliente (paga solo lo pendiente) o se le DEVUELVE en
--   dinero desde una cuenta. Por dentro es un crédito en `pagos` (tipo nota_credito): saldos, estado
--   de cuenta y cuentas por cobrar lo cuentan sin más cambios. Se anulan con motivo; no se borran.
-- CLIENTES: comentarios e incidencias (constancia, no se borran); CERRAR el cliente con motivo
--   (no se le hacen conduces ni facturas hasta reabrirlo); COTEJOS de crédito que habilita quien
--   tiene autorizar_credito: «pasar el límite» y «facturar con facturas vencidas» (con fecha límite
--   opcional). Sin cotejo, la factura a crédito se rechaza si pasa el límite o hay vencidas.
-- CONDUCES: editar uno sin facturar (permiso editar_conduces): cliente, piezas, cantidades y notas;
--   las diferencias se retienen o liberan con _mover() y cada cambio queda escrito.
-- ETIQUETAS: empresas.plantilla_etiqueta (qué datos salen en la etiqueta de la pieza; la elige el admin).
-- NCF: columnas facturas.ncf y notas_credito.ncf (se llenan con los comprobantes fiscales, fase siguiente).
-- Permisos nuevos: devoluciones, editar_conduces, autorizar_credito.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Catálogos que crecen ──────────────────────────────────────────────────
alter table public.usuarios drop constraint usuarios_permisos_check;
alter table public.usuarios add constraint usuarios_permisos_check
  check (permisos <@ array['editar_piezas', 'editar_ubicacion', 'editar_precios', 'costos',
                           'entradas', 'ajustar_inventario', 'clientes', 'descuentos',
                           'conduces', 'preparar', 'facturar', 'anular_facturas',
                           'cobros', 'gastos', 'finanzas',
                           'devoluciones', 'editar_conduces', 'autorizar_credito']::text[]);

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito'));

/** Monto para los mensajes: RD$ 1,234.50 */
create function public._rd(n numeric) returns text
language sql immutable as $$ select 'RD$ ' || to_char(coalesce(n, 0), 'FM999,999,999,990.00') $$;
create function public._doc(p text, n int) returns text
language sql immutable as $$ select p || '-' || lpad(n::text, 5, '0') $$;
create function public._hoy() returns date
language sql stable as $$ select (now() at time zone 'America/Santo_Domingo')::date $$;

alter table public.facturas add column ncf text;

-- ── 2. Devoluciones ──────────────────────────────────────────────────────────
create table public.devoluciones (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,
  factura_id       bigint not null references public.facturas(id),
  cliente_id       bigint not null references public.clientes(id),
  fecha            timestamptz not null default now(),
  motivo           text not null check (motivo in ('defectuosa', 'equivocada', 'no_compatible', 'no_la_necesita',
                                                   'garantia', 'error_facturacion', 'otro')),
  detalle          text not null check (btrim(detalle) <> ''),
  subtotal         numeric(12,2) not null,
  descuento        numeric(12,2) not null,           -- la parte del descuento de la factura
  total            numeric(12,2) not null,
  creado_por       uuid default auth.uid(),
  anulada          boolean not null default false,
  anulada_por      uuid,
  anulada_en       timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero)
);
create index on public.devoluciones (factura_id);
create index on public.devoluciones (empresa_id, fecha);
create table public.devolucion_lineas (
  id               bigint generated always as identity primary key,
  devolucion_id    bigint not null references public.devoluciones(id),
  empresa_id       bigint not null references public.empresas(id),
  factura_linea_id bigint not null references public.factura_lineas(id),
  pieza_id         bigint not null references public.piezas(id),
  referencia       text not null,
  descripcion      text not null,
  cantidad         int not null check (cantidad > 0),
  precio           numeric(12,2) not null,
  importe          numeric(12,2) not null,
  reingresa        boolean not null,                 -- vuelve al inventario (false = dañada, no se vende)
  unique (devolucion_id, factura_linea_id)
);
create index on public.devolucion_lineas (pieza_id);
create index on public.devolucion_lineas (factura_linea_id);

-- El kardex guarda de qué devolución viene el movimiento (lo pone devolucion_registrar con inv.devolucion).
alter table public.movimientos add column devolucion_id bigint references public.devoluciones(id)
  default nullif(current_setting('inv.devolucion', true), '')::bigint;

create function public._motivo_devolucion(m text) returns text
language sql immutable as $$
  select case m when 'defectuosa' then 'Defectuosa o dañada' when 'equivocada' then 'Pieza equivocada'
                when 'no_compatible' then 'No le sirve al vehículo' when 'no_la_necesita' then 'Ya no la necesita'
                when 'garantia' then 'Garantía' when 'error_facturacion' then 'Error de facturación' else 'Otro' end
$$;

/** Unidades ya devueltas de una línea de factura (devoluciones no anuladas). */
create function public._devuelto(p_linea bigint) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum(l.cantidad), 0)::int from devolucion_lineas l join devoluciones d on d.id = l.devolucion_id
   where l.factura_linea_id = p_linea and not d.anulada
$$;

/** p_lineas: [{linea_id (de factura_lineas), cantidad, reingresa}] */
create function public.devolucion_registrar(p_factura bigint, p_motivo text, p_detalle text, p_lineas jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); f facturas%rowtype; v_id bigint; v_num int; r record; l factura_lineas%rowtype;
  v_sub numeric := 0; v_desc numeric; v_texto text; v_n int := 0;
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

  v_desc := round(v_sub * f.descuento_pct / 100, 2);
  update devoluciones set subtotal = v_sub, descuento = v_desc, total = v_sub - v_desc where id = v_id;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'total', v_sub - v_desc);
end $$;

/** Anula una devolución sin nota de crédito: lo que volvió al inventario sale otra vez. */
create function public.devolucion_anular(p_devolucion bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare d devoluciones%rowtype; l record;
begin
  if not tengo_permiso('devoluciones') then raise exception 'No tiene permiso para anular devoluciones'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into d from devoluciones where id = p_devolucion and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La devolución no existe'; end if;
  if d.anulada then raise exception 'La devolución ya está anulada'; end if;
  if exists (select 1 from notas_credito where devolucion_id = d.id and not anulada) then
    raise exception 'La devolución tiene nota de crédito: anule primero la nota de crédito';
  end if;
  for l in select * from devolucion_lineas where devolucion_id = d.id order by pieza_id loop
    perform _mover(l.pieza_id, 'devolucion', case when l.reingresa then -l.cantidad else 0 end, 0,
                   'Anulación de la devolución ' || _doc('D', d.numero) || ': ' || btrim(p_motivo),
                   null, null, d.factura_id);
  end loop;
  update devoluciones set anulada = true, anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = d.id;
end $$;

-- ── 3. Notas de crédito ──────────────────────────────────────────────────────
create table public.notas_credito (
  id                  bigint generated always as identity primary key,
  empresa_id          bigint not null references public.empresas(id),
  numero              int not null,
  devolucion_id       bigint not null references public.devoluciones(id),
  factura_id          bigint not null references public.facturas(id),
  cliente_id          bigint not null references public.clientes(id),
  fecha               timestamptz not null default now(),
  monto               numeric(12,2) not null check (monto > 0),
  concepto            text,
  ncf                 text,                                   -- comprobante fiscal (B04 / E34), fase siguiente
  destino             text not null check (destino in ('a_favor', 'reembolso')),   -- qué se hace con lo que sobra
  reembolso_cuenta_id bigint references public.cuentas(id),
  reembolso_metodo    text,
  creado_por          uuid default auth.uid(),
  anulada             boolean not null default false,
  anulada_por         uuid,
  anulada_en          timestamptz,
  motivo_anulacion    text,
  unique (empresa_id, numero)
);
create unique index notas_credito_una_por_devolucion on public.notas_credito (devolucion_id) where not anulada;
create index on public.notas_credito (empresa_id, fecha);

-- El crédito de la nota vive en `pagos` (tipo nota_credito): así lo cuentan saldos y vistas de 0009.
alter table public.pagos drop constraint pagos_empresa_id_numero_key;
alter table public.pagos drop constraint pagos_metodo_check;
alter table public.pagos
  add column tipo text not null default 'cobro' check (tipo in ('cobro', 'nota_credito')),
  add column nota_credito_id bigint references public.notas_credito(id),
  add column reembolsado numeric(12,2) not null default 0 check (reembolsado >= 0),
  alter column cuenta_id drop not null,
  add constraint pagos_metodo_check check (metodo in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro', 'nota_credito')),
  add constraint pagos_cuenta_check check (tipo = 'nota_credito' or cuenta_id is not null),
  add constraint pagos_numero_unico unique (empresa_id, tipo, numero);

create or replace function public._libre(p_pago bigint) returns numeric      -- lo que queda del crédito sin usar
language sql stable security definer set search_path = public as $$
  select p.monto - p.reembolsado - coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0)
    from pagos p where p.id = p_pago and not p.anulado
$$;

/** Nota de crédito de una devolución. Rebaja primero el saldo de esa factura; lo que sobra queda a favor
    (y paga solo otras facturas pendientes) o se devuelve en dinero desde p_cuenta. */
create function public.nota_credito_registrar(
  p_devolucion bigint, p_destino text default 'a_favor', p_cuenta bigint default null,
  p_metodo text default 'efectivo', p_concepto text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); d devoluciones%rowtype; f facturas%rowtype; v_id bigint; v_num int;
  v_pago bigint; v_saldo numeric; v_apl numeric := 0; v_sobra numeric; v_cuenta bigint;
begin
  if v_emp is null or not tengo_permiso('devoluciones') then raise exception 'No tiene permiso para hacer notas de crédito'; end if;
  select * into d from devoluciones where id = p_devolucion and empresa_id = v_emp for update;
  if not found then raise exception 'La devolución no existe'; end if;
  if d.anulada then raise exception 'La devolución % está anulada', _doc('D', d.numero); end if;
  if exists (select 1 from notas_credito where devolucion_id = d.id and not anulada) then
    raise exception 'La devolución % ya tiene nota de crédito', _doc('D', d.numero);
  end if;
  if d.total <= 0 then raise exception 'La devolución no tiene monto'; end if;
  if coalesce(p_destino, '') not in ('a_favor', 'reembolso') then raise exception 'Elija si lo que sobra queda a favor o se devuelve'; end if;
  if p_destino = 'reembolso' and coalesce(p_metodo, '') not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
    raise exception 'Elija cómo se le devuelve el dinero';
  end if;
  select * into f from facturas where id = d.factura_id for update;
  perform 1 from clientes where id = d.cliente_id for update;
  if p_destino = 'reembolso' then v_cuenta := _cuenta(v_emp, p_cuenta); end if;

  v_num := _siguiente(v_emp, 'nota_credito');
  insert into notas_credito (empresa_id, numero, devolucion_id, factura_id, cliente_id, monto, concepto, destino,
                             reembolso_cuenta_id, reembolso_metodo)
  values (v_emp, v_num, d.id, f.id, d.cliente_id, d.total,
          coalesce(nullif(btrim(p_concepto), ''), 'Devolución ' || _doc('D', d.numero) || ': ' || _motivo_devolucion(d.motivo)),
          p_destino, v_cuenta, case when p_destino = 'reembolso' then p_metodo end)
  returning id into v_id;
  insert into pagos (empresa_id, numero, cliente_id, monto, metodo, cuenta_id, tipo, nota_credito_id, notas)
  values (v_emp, v_num, d.cliente_id, d.total, 'nota_credito', null, 'nota_credito', v_id,
          'Nota de crédito ' || _doc('NC', v_num) || ' · devolución ' || _doc('D', d.numero) || ' de ' || _doc('F', f.numero))
  returning id into v_pago;

  -- 1) rebaja el saldo de la factura de la devolución
  v_saldo := f.total - _pagado(f.id);
  if v_saldo > 0 then
    v_apl := least(v_saldo, d.total);
    insert into pago_aplicaciones (pago_id, factura_id, empresa_id, monto) values (v_pago, f.id, v_emp, v_apl);
  end if;
  v_sobra := d.total - v_apl;
  -- 2) lo que sobra: se devuelve en dinero o queda a favor (y paga lo pendiente, de lo más viejo a lo más nuevo)
  if v_sobra > 0 and p_destino = 'reembolso' then
    update pagos set reembolsado = v_sobra where id = v_pago;
  elsif v_sobra > 0 then
    perform _aplicar_a_favor(d.cliente_id);
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'monto', d.total, 'a_factura', v_apl,
                            'reembolso', case when p_destino = 'reembolso' then v_sobra else 0 end,
                            'a_favor', coalesce(_libre(v_pago), 0));
end $$;

create function public.nota_credito_anular(p_nota bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare n notas_credito%rowtype;
begin
  if not tengo_permiso('devoluciones') then raise exception 'No tiene permiso para anular notas de crédito'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into n from notas_credito where id = p_nota and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La nota de crédito no existe'; end if;
  if n.anulada then raise exception 'La nota de crédito ya está anulada'; end if;
  update notas_credito set anulada = true, anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = n.id;
  update pagos set anulado = true, anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where nota_credito_id = n.id;
  perform 1 from clientes where id = n.cliente_id for update;
  perform _aplicar_a_favor(n.cliente_id);
end $$;

-- Los recibos de cobro y las notas de crédito son documentos distintos: pago_anular solo anula cobros.
create or replace function public.pago_anular(p_pago bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v pagos%rowtype;
begin
  if not tengo_permiso('cobros') then raise exception 'No tiene permiso para anular cobros'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into v from pagos where id = p_pago and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cobro no existe'; end if;
  if v.tipo <> 'cobro' then raise exception 'Es una nota de crédito: anúlela desde Notas de crédito'; end if;
  if v.anulado then raise exception 'El cobro ya está anulado'; end if;
  update pagos set anulado = true, anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_pago;
  perform 1 from clientes where id = v.cliente_id for update;
  perform _aplicar_a_favor(v.cliente_id);
end $$;

-- Una factura con devoluciones no se anula (ya entró mercancía y quizá dinero por la devolución).
create or replace function public.factura_anular(p_factura bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v facturas%rowtype; l record;
begin
  if not tengo_permiso('anular_facturas') then raise exception 'No tiene permiso para anular facturas'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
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
  update facturas set anulada = true, anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_factura;
  update conduces set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(),
                      motivo_anulacion = 'Factura ' || v.numero || ' anulada: ' || btrim(p_motivo)
   where id = v.conduce_id;
  perform _aplicar_a_favor(v.cliente_id);
end $$;

-- ── 4. Clientes: incidencias, cierre y cotejos de crédito ────────────────────
alter table public.clientes
  add column cerrado                boolean not null default false,
  add column cerrado_motivo         text,
  add column cerrado_en             timestamptz,
  add column cerrado_por            uuid,
  add column permite_exceder        boolean not null default false,   -- cotejo: facturar aunque pase el límite
  add column permite_exceder_hasta  date,
  add column permite_vencidas       boolean not null default false,   -- cotejo: facturar con facturas vencidas
  add column permite_vencidas_hasta date;

create table public.cliente_notas (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null references public.empresas(id),
  cliente_id bigint not null references public.clientes(id),
  tipo       text not null check (tipo in ('comentario', 'incidencia', 'llamada', 'promesa_pago',
                                           'cierre', 'reapertura', 'cotejo')),
  texto      text not null check (btrim(texto) <> ''),
  creado_por uuid default auth.uid(),
  creado_en  timestamptz not null default now()
);
create index on public.cliente_notas (cliente_id, creado_en desc);

create function public._cotejo(p_activo boolean, p_hasta date) returns boolean
language sql stable as $$ select coalesce(p_activo, false) and (p_hasta is null or p_hasta >= _hoy()) $$;

/** Comentario o incidencia del cliente (constancia: no se edita ni se borra). */
create function public.cliente_nota_agregar(p_cliente bigint, p_tipo text, p_texto text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if not tengo_permiso('clientes', 'cobros', 'finanzas') then raise exception 'No tiene permiso para anotar en el cliente'; end if;
  if coalesce(p_tipo, '') not in ('comentario', 'incidencia', 'llamada', 'promesa_pago') then raise exception 'Elija el tipo de nota'; end if;
  if length(btrim(coalesce(p_texto, ''))) < 3 then raise exception 'Escriba la nota'; end if;
  perform 1 from clientes where id = p_cliente and empresa_id = mi_empresa();
  if not found then raise exception 'El cliente no existe'; end if;
  insert into cliente_notas (empresa_id, cliente_id, tipo, texto) values (mi_empresa(), p_cliente, p_tipo, btrim(p_texto))
  returning id into v;
  return v;
end $$;

/** Cierra el cliente (falta de pago u otro motivo): no se le hacen conduces ni facturas hasta reabrirlo. */
create function public.cliente_cerrar(p_cliente bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare c clientes%rowtype;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para cerrar clientes'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Justifique el cierre (al menos 10 letras)'; end if;
  select * into c from clientes where id = p_cliente and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cliente no existe'; end if;
  if c.cerrado then raise exception 'El cliente ya está cerrado'; end if;
  update clientes set cerrado = true, cerrado_motivo = btrim(p_motivo), cerrado_en = now(), cerrado_por = auth.uid()
   where id = c.id;
  insert into cliente_notas (empresa_id, cliente_id, tipo, texto) values (c.empresa_id, c.id, 'cierre', btrim(p_motivo));
end $$;

create function public.cliente_reabrir(p_cliente bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare c clientes%rowtype;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para reabrir clientes'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Justifique la reapertura (al menos 10 letras)'; end if;
  select * into c from clientes where id = p_cliente and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cliente no existe'; end if;
  if not c.cerrado then raise exception 'El cliente no está cerrado'; end if;
  update clientes set cerrado = false, cerrado_motivo = null, cerrado_en = null, cerrado_por = null where id = c.id;
  insert into cliente_notas (empresa_id, cliente_id, tipo, texto) values (c.empresa_id, c.id, 'reapertura', btrim(p_motivo));
end $$;

/** Cotejos de crédito: p_cotejo 'exceder_limite' o 'vencidas'; p_activo true = habilitar (con motivo y fecha límite opcional). */
create function public.cliente_cotejo(p_cliente bigint, p_cotejo text, p_activo boolean, p_motivo text, p_hasta date default null)
returns void
language plpgsql security definer set search_path = public as $$
declare c clientes%rowtype; v_nombre text;
begin
  if not tengo_permiso('autorizar_credito') then raise exception 'No tiene permiso para autorizar crédito'; end if;
  if coalesce(p_cotejo, '') not in ('exceder_limite', 'vencidas') then raise exception 'Autorización no válida'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo (al menos 5 letras)'; end if;
  if p_activo and p_hasta is not null and p_hasta < _hoy() then raise exception 'La fecha límite ya pasó'; end if;
  select * into c from clientes where id = p_cliente and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cliente no existe'; end if;
  v_nombre := case p_cotejo when 'exceder_limite' then 'facturar a crédito aunque pase el límite'
                            else 'facturar a crédito con facturas vencidas' end;
  if p_cotejo = 'exceder_limite' then
    update clientes set permite_exceder = coalesce(p_activo, false), permite_exceder_hasta = case when p_activo then p_hasta end where id = c.id;
  else
    update clientes set permite_vencidas = coalesce(p_activo, false), permite_vencidas_hasta = case when p_activo then p_hasta end where id = c.id;
  end if;
  insert into cliente_notas (empresa_id, cliente_id, tipo, texto)
  values (c.empresa_id, c.id, 'cotejo',
          case when p_activo then 'Habilitó: ' else 'Deshabilitó: ' end || v_nombre
          || case when p_activo and p_hasta is not null then ' (hasta el ' || to_char(p_hasta, 'DD/MM/YYYY') || ')' else '' end
          || ' · ' || btrim(p_motivo));
end $$;

/** Cómo está el crédito del cliente (para avisar al crear el conduce y al facturar). */
create function public.cliente_credito(p_cliente bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c clientes%rowtype; v_saldo numeric; v_favor numeric; v_venc int; v_vencido numeric; v_dias int;
begin
  select * into c from clientes where id = p_cliente and empresa_id = mi_empresa();
  if not found then raise exception 'El cliente no existe'; end if;
  select coalesce(sum(s), 0), count(*) filter (where vence < _hoy()), coalesce(sum(s) filter (where vence < _hoy()), 0),
         coalesce(max(_hoy() - vence) filter (where vence < _hoy()), 0)
    into v_saldo, v_venc, v_vencido, v_dias
    from (select f.vence, f.total - _pagado(f.id) as s from facturas f where f.cliente_id = c.id and not f.anulada) x
   where s > 0;
  select coalesce(sum(_libre(id)), 0) into v_favor from pagos where cliente_id = c.id and not anulado;
  return jsonb_build_object(
    'limite', c.credito_limite, 'dias', c.credito_dias, 'debe', greatest(v_saldo - v_favor, 0), 'a_favor', v_favor,
    'disponible', c.credito_limite - greatest(v_saldo - v_favor, 0),
    'vencidas', v_venc, 'vencido', v_vencido, 'dias_max', v_dias,
    'cerrado', c.cerrado, 'cerrado_motivo', c.cerrado_motivo,
    'permite_exceder', _cotejo(c.permite_exceder, c.permite_exceder_hasta), 'permite_exceder_hasta', c.permite_exceder_hasta,
    'permite_vencidas', _cotejo(c.permite_vencidas, c.permite_vencidas_hasta), 'permite_vencidas_hasta', c.permite_vencidas_hasta);
end $$;

-- ── 5. Conduces: cliente cerrado y edición ───────────────────────────────────
create or replace function public.conduce_crear(p_cliente bigint, p_lineas jsonb, p_notas text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_cli clientes%rowtype; v_id bigint; v_num int; r record; v_pr numeric;
begin
  if v_emp is null or not tengo_permiso('conduces') then
    raise exception 'No tiene permiso para crear conduces';
  end if;
  select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp;
  if not found then raise exception 'Elija un cliente de la cartera'; end if;
  if not v_cli.activo then raise exception 'El cliente % está inactivo', v_cli.nombre; end if;
  if v_cli.cerrado then raise exception 'El cliente % está CERRADO: %', v_cli.nombre, v_cli.cerrado_motivo; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  v_num := _siguiente(v_emp, 'conduce');
  insert into conduces (empresa_id, numero, cliente_id, descuento, notas)
  values (v_emp, v_num, p_cliente, v_cli.descuento, nullif(btrim(p_notas), ''))
  returning id into v_id;
  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    if r.pieza_id is null or not exists (
         select 1 from piezas where id = r.pieza_id and empresa_id = v_emp and activa) then
      raise exception 'Una de las piezas no existe en el inventario';
    end if;
    if r.cantidad is null or r.cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
    perform _mover(r.pieza_id, 'retencion', 0, r.cantidad, null, null, v_id);
    select precio into v_pr from piezas where id = r.pieza_id;
    if v_pr <= 0 then
      raise exception 'La pieza % no tiene precio todavía: el administrador debe ponerlo',
        (select referencia from piezas where id = r.pieza_id);
    end if;
    insert into conduce_lineas (conduce_id, empresa_id, pieza_id, cantidad, precio)
    values (v_id, v_emp, r.pieza_id, r.cantidad, v_pr);
  end loop;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

create table public.conduce_cambios (
  id         bigint generated always as identity primary key,
  conduce_id bigint not null references public.conduces(id),
  empresa_id bigint not null references public.empresas(id),
  detalle    text not null,
  usuario    uuid default auth.uid(),
  en         timestamptz not null default now()
);
create index on public.conduce_cambios (conduce_id);

/** Edita un conduce sin facturar: cliente, piezas (agregar, quitar, cambiar cantidad) y notas.
    Lo que sube se retiene y lo que baja se libera. Si cambian las piezas de uno ya buscado, vuelve a «por buscar».
    p_lineas: [{pieza_id, cantidad}] = cómo debe quedar. */
create function public.conduce_editar(p_conduce bigint, p_cliente bigint, p_lineas jsonb, p_notas text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); c conduces%rowtype; v_cli clientes%rowtype; r record; v_pr numeric; v_ref text;
  v_cambios text[] := '{}'; v_piezas boolean := false; v_txt text;
begin
  if v_emp is null or not tengo_permiso('editar_conduces') then raise exception 'No tiene permiso para editar conduces'; end if;
  select * into c from conduces where id = p_conduce and empresa_id = v_emp for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if c.estado not in ('retenido', 'preparado') then raise exception 'Solo se edita un conduce sin facturar (este está %)', c.estado; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Deje al menos una pieza (o anule el conduce)';
  end if;
  v_txt := 'Conduce ' || _doc('C', c.numero) || ' editado';

  if p_cliente is not null and p_cliente <> c.cliente_id then
    select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp;
    if not found then raise exception 'Elija un cliente de la cartera'; end if;
    if not v_cli.activo then raise exception 'El cliente % está inactivo', v_cli.nombre; end if;
    if v_cli.cerrado then raise exception 'El cliente % está CERRADO: %', v_cli.nombre, v_cli.cerrado_motivo; end if;
    v_cambios := v_cambios || ('Cliente: ' || (select nombre from clientes where id = c.cliente_id) || ' → ' || v_cli.nombre
                 || case when v_cli.descuento <> c.descuento then ' (descuento ' || c.descuento || ' % → ' || v_cli.descuento || ' %)' else '' end);
    update conduces set cliente_id = v_cli.id, descuento = v_cli.descuento where id = c.id;
  end if;

  for r in
    with nuevo as (select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
                     from jsonb_array_elements(p_lineas) e group by 1),
         viejo as (select pieza_id, cantidad from conduce_lineas where conduce_id = c.id)
    select coalesce(n.pieza_id, v.pieza_id) as pieza_id, coalesce(v.cantidad, 0) as antes, coalesce(n.cantidad, 0) as despues
      from nuevo n full join viejo v on v.pieza_id = n.pieza_id
     order by 1
  loop
    if r.pieza_id is null or not exists (select 1 from piezas where id = r.pieza_id and empresa_id = v_emp) then
      raise exception 'Una de las piezas no existe en el inventario';
    end if;
    if r.despues < 0 then raise exception 'La cantidad no puede ser negativa'; end if;
    continue when r.despues = r.antes;
    select referencia, precio into v_ref, v_pr from piezas where id = r.pieza_id;
    if r.despues > r.antes then
      perform _mover(r.pieza_id, 'retencion', 0, r.despues - r.antes, v_txt, null, c.id);
    else
      perform _mover(r.pieza_id, 'liberacion', 0, r.despues - r.antes, v_txt, null, c.id);
    end if;
    if r.antes = 0 then
      if v_pr <= 0 then raise exception 'La pieza % no tiene precio todavía', v_ref; end if;
      insert into conduce_lineas (conduce_id, empresa_id, pieza_id, cantidad, precio) values (c.id, v_emp, r.pieza_id, r.despues, v_pr);
      v_cambios := v_cambios || ('Agregó ' || v_ref || ' (' || r.despues || ')');
    elsif r.despues = 0 then
      delete from conduce_lineas where conduce_id = c.id and pieza_id = r.pieza_id;
      v_cambios := v_cambios || ('Quitó ' || v_ref || ' (' || r.antes || ')');
    else
      update conduce_lineas set cantidad = r.despues where conduce_id = c.id and pieza_id = r.pieza_id;
      v_cambios := v_cambios || (v_ref || ': ' || r.antes || ' → ' || r.despues);
    end if;
    v_piezas := true;
  end loop;

  if nullif(btrim(p_notas), '') is distinct from c.notas then
    update conduces set notas = nullif(btrim(p_notas), '') where id = c.id;
    v_cambios := v_cambios || ('Notas: ' || coalesce(nullif(btrim(p_notas), ''), '(sin notas)'));
  end if;
  if cardinality(v_cambios) = 0 then raise exception 'No hay cambios que guardar'; end if;
  if v_piezas and c.estado = 'preparado' then
    update conduces set estado = 'retenido', preparado_por = null, preparado_en = null where id = c.id;
    v_cambios := v_cambios || 'Vuelve a «por buscar» porque cambiaron las piezas'::text;
  end if;
  insert into conduce_cambios (conduce_id, empresa_id, detalle) values (c.id, v_emp, array_to_string(v_cambios, ' · '));
  return jsonb_build_object('id', c.id, 'cambios', to_jsonb(v_cambios));
end $$;

-- ── 6. Facturar: cliente cerrado y cotejos de crédito ────────────────────────
create or replace function public.conduce_facturar(
  p_conduce bigint, p_condicion text default 'contado', p_metodo text default 'efectivo',
  p_cuenta bigint default null, p_referencia text default null, p_dias int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v conduces%rowtype; v_emp empresas%rowtype; v_cli clientes%rowtype;
  v_id bigint; v_num int; v_sub numeric; v_desc numeric; v_total numeric; l record; v_linea bigint;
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
  select sum(cantidad * precio) into v_sub from conduce_lineas where conduce_id = p_conduce;
  v_desc := round(v_sub * v.descuento / 100, 2);
  v_total := v_sub - v_desc;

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
    if v_debe + v_total > v_cli.credito_limite then
      if not _cotejo(v_cli.permite_exceder, v_cli.permite_exceder_hasta) then
        raise exception 'Pasa el límite de crédito de % (debe %, esta factura es de %): hace falta la autorización «Pasar el límite de crédito»',
          _rd(v_cli.credito_limite), _rd(greatest(v_debe, 0)), _rd(v_total);
      end if;
      v_uso := v_uso || ('pasando el límite (' || _rd(v_cli.credito_limite) || '; queda debiendo ' || _rd(v_debe + v_total) || ')');
    end if;
  end if;

  v_num := _siguiente(v.empresa_id, 'factura');
  insert into facturas (empresa_id, numero, conduce_id, conduce_numero, cliente_id, empresa, cliente,
                        registrado_por, registrado_nombre, facturado_nombre,
                        subtotal, descuento_pct, descuento_monto, total, condicion, vence)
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
          v_sub, v.descuento, v_desc, v_total, p_condicion,
          _hoy() + case when p_condicion = 'credito' then greatest(coalesce(p_dias, v_cli.credito_dias), 0) else 0 end)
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
  v_resto := v_total - _pagado(v_id);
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
  return jsonb_build_object('id', v_id, 'numero', v_num, 'recibo', v_rec);
end $$;

-- ── 7. Plantilla de la etiqueta (la elige el admin en Configuración) ─────────
alter table public.empresas add column plantilla_etiqueta jsonb not null default '{
  "tamano": "62x29",
  "empresa": true,
  "referencia": true,
  "nombre": true,
  "marca": true,
  "modelo": true,
  "anio": true,
  "calidad": true,
  "ubicacion": true,
  "codigo_alterno": false,
  "precio": false,
  "codigo_barras": true
}'::jsonb;

-- ── 8. Vistas ────────────────────────────────────────────────────────────────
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

-- Devoluciones de cada pieza (para la ficha: por qué la devuelven).
create view public.vista_devoluciones_pieza with (security_invoker = true) as
select l.pieza_id, l.cantidad, l.reingresa, l.precio, d.id as devolucion_id, d.numero, d.fecha, d.motivo, d.detalle,
       d.anulada, f.numero as factura_numero, cl.nombre as cliente_nombre, d.empresa_id
from devolucion_lineas l
join devoluciones d on d.id = l.devolucion_id
join facturas f on f.id = d.factura_id
join clientes cl on cl.id = d.cliente_id;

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

create view public.vista_cliente_notas with (security_invoker = true) as
select n.*, u.nombre as creado_nombre from cliente_notas n left join usuarios u on u.user_id = n.creado_por;

create view public.vista_conduce_cambios with (security_invoker = true) as
select c.*, u.nombre as usuario_nombre from conduce_cambios c left join usuarios u on u.user_id = c.usuario;

-- vista_pagos ahora trae tipo, nota de crédito y reembolso (se recrea: p.* cambió).
drop view public.vista_pagos;
create view public.vista_pagos with (security_invoker = true) as
select p.*, cl.codigo as cliente_codigo, cl.nombre as cliente_nombre, c.nombre as cuenta_nombre,
       u.nombre as creado_nombre, f.numero as factura_numero,
       coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0) as aplicado
from pagos p
join clientes cl on cl.id = p.cliente_id
left join cuentas c on c.id = p.cuenta_id
left join usuarios u on u.user_id = p.creado_por
left join facturas f on f.id = p.factura_id;

-- Facturas: + ncf y devuelto (notas de crédito no anuladas).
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
       coalesce((select sum(n.monto) from notas_credito n where n.factura_id = f.id and not n.anulada), 0) as devuelto
from facturas f
join clientes cl on cl.id = f.cliente_id
cross join lateral (
  select coalesce(sum(a.monto), 0) as pagado from pago_aplicaciones a join pagos p on p.id = a.pago_id
   where a.factura_id = f.id and not p.anulado) x;

-- CxC: a favor descuenta lo reembolsado; + cerrado.
create or replace view public.vista_cxc with (security_invoker = true) as
select cl.id as cliente_id, cl.empresa_id, cl.codigo, cl.nombre, cl.telefono, cl.whatsapp,
       cl.credito_limite, cl.credito_dias,
       count(vf.id) filter (where vf.saldo > 0)::int as facturas,
       coalesce(sum(vf.saldo), 0) as saldo,
       coalesce(sum(vf.saldo) filter (where vf.estado_pago = 'vencida'), 0) as vencido,
       count(vf.id) filter (where vf.estado_pago = 'vencida')::int as facturas_vencidas,
       coalesce(sum(vf.saldo) filter (where vf.saldo > 0 and vf.dias_vencida = 0), 0) as corriente,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida between 1 and 30), 0) as d1_30,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida between 31 and 60), 0) as d31_60,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida between 61 and 90), 0) as d61_90,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida > 90), 0) as d90,
       coalesce(max(vf.dias_vencida), 0) as dias_max,
       min(vf.vence) filter (where vf.saldo > 0) as vence_primera,
       coalesce((select sum(p.monto - p.reembolsado - coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0))
                   from pagos p where p.cliente_id = cl.id and not p.anulado), 0) as a_favor,
       cl.cerrado
from clientes cl
left join vista_facturas vf on vf.cliente_id = cl.id and not vf.anulada
group by cl.id;

-- Dinero de cada cuenta: los cobros (no las notas de crédito) y, ahora, lo devuelto por notas de crédito.
create or replace view public.vista_cuenta_movimientos with (security_invoker = true) as
select p.cuenta_id, p.empresa_id, p.fecha, 'cobro'::text as tipo, p.id as doc_id, p.numero,
       'Cobro de ' || cl.nombre as descripcion, p.monto
  from pagos p join clientes cl on cl.id = p.cliente_id where not p.anulado and p.tipo = 'cobro'
union all
select g.cuenta_id, g.empresa_id, (g.fecha + time '12:00') at time zone 'America/Santo_Domingo', 'gasto', g.id, g.numero, g.categoria || ': ' || g.descripcion, -g.monto
  from gastos g where not g.anulado
union all
select t.de_cuenta, t.empresa_id, t.fecha, 'transferencia', t.id, t.numero, 'Transferencia a ' || c.nombre, -t.monto
  from transferencias t join cuentas c on c.id = t.a_cuenta
union all
select t.a_cuenta, t.empresa_id, t.fecha, 'transferencia', t.id, t.numero, 'Transferencia desde ' || c.nombre, t.monto
  from transferencias t join cuentas c on c.id = t.de_cuenta
union all
select n.reembolso_cuenta_id, n.empresa_id, n.fecha, 'reembolso', n.id, n.numero,
       'Devolución de dinero a ' || cl.nombre || ' (nota de crédito)', -p.reembolsado
  from notas_credito n join pagos p on p.nota_credito_id = n.id join clientes cl on cl.id = n.cliente_id
 where not n.anulada and p.reembolsado > 0 and n.reembolso_cuenta_id is not null;

-- ── 9. Resumen: cobrado = solo cobros; + notas de crédito y ventas netas ─────
create or replace function public.finanzas_resumen(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos'); r jsonb;
  v_hoy date := (now() at time zone 'America/Santo_Domingo')::date;
begin
  if v_emp is null or not tengo_permiso('finanzas') then raise exception 'No tiene permiso para ver los reportes de finanzas'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Revise las fechas del reporte'; end if;
  if p_hasta - p_desde > 366 then raise exception 'El reporte es de hasta un año'; end if;
  with fac as (
    select f.* from facturas f
     where f.empresa_id = v_emp and not f.anulada
       and (f.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta),
  lin as (
    select fl.*, fc.costo from factura_lineas fl join fac on fac.id = fl.factura_id
      left join factura_costos fc on fc.linea_id = fl.id),
  pag as (
    select p.* from pagos p where p.empresa_id = v_emp and not p.anulado and p.tipo = 'cobro'
       and (p.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta),
  gas as (
    select g.* from gastos g where g.empresa_id = v_emp and not g.anulado and g.fecha between p_desde and p_hasta),
  nc as (
    select n.* from notas_credito n where n.empresa_id = v_emp and not n.anulada
       and (n.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta),
  pend as (
    select f.id, f.vence, f.total - _pagado(f.id) as saldo from facturas f
     where f.empresa_id = v_emp and not f.anulada)
  select jsonb_build_object(
    'ventas', (select coalesce(sum(total), 0) from fac),
    'facturas', (select count(*) from fac),
    'ventas_contado', (select coalesce(sum(total), 0) from fac where condicion = 'contado'),
    'ventas_credito', (select coalesce(sum(total), 0) from fac where condicion = 'credito'),
    'descuentos', (select coalesce(sum(descuento_monto), 0) from fac),
    'ticket_promedio', (select coalesce(round(avg(total), 2), 0) from fac),
    'unidades', (select coalesce(sum(cantidad), 0) from lin),
    'notas_credito', (select coalesce(sum(monto), 0) from nc),
    'notas_credito_cantidad', (select count(*) from nc),
    'cobrado', (select coalesce(sum(monto), 0) from pag),
    'cobrado_metodo', (select coalesce(jsonb_object_agg(metodo, t), '{}') from (select metodo, sum(monto) t from pag group by 1) x),
    'gastos', (select coalesce(sum(monto), 0) from gas),
    'gastos_categoria', (select coalesce(jsonb_agg(jsonb_build_object('categoria', categoria, 'total', t) order by t desc), '[]')
                           from (select categoria, sum(monto) t from gas group by 1) x),
    'costo_ventas', case when v_costos then (select coalesce(round(sum(cantidad * costo), 2), 0) from lin) end,
    'lineas_sin_costo', case when v_costos then (select count(*) from lin where costo is null) end,
    'por_cobrar', (select coalesce(sum(saldo), 0) from pend where saldo > 0),
    'vencido', (select coalesce(sum(saldo), 0) from pend where saldo > 0 and vence < v_hoy),
    'facturas_vencidas', (select count(*) from pend where saldo > 0 and vence < v_hoy),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dia', d, 'ventas', v, 'cobrado', c, 'gastos', g) order by d), '[]') from (
                  select d::date as d,
                         (select coalesce(sum(total), 0) from fac where (fecha at time zone 'America/Santo_Domingo')::date = d::date) v,
                         (select coalesce(sum(monto), 0) from pag where (fecha at time zone 'America/Santo_Domingo')::date = d::date) c,
                         (select coalesce(sum(monto), 0) from gas where fecha = d::date) g
                    from generate_series(p_desde::timestamp, p_hasta::timestamp, interval '1 day') d) x),
    'top_clientes', (select coalesce(jsonb_agg(jsonb_build_object('cliente_id', cliente_id, 'nombre', n, 'facturas', k, 'total', t) order by t desc), '[]') from (
                       select cliente_id, max(cliente ->> 'nombre') n, count(*) k, sum(total) t from fac
                        group by 1 order by 4 desc limit 10) x),
    'top_piezas', (select coalesce(jsonb_agg(jsonb_build_object('pieza_id', pieza_id, 'referencia', ref, 'nombre', n, 'cantidad', k, 'total', t) order by t desc), '[]') from (
                     select pieza_id, max(referencia) ref, max(descripcion) n, sum(cantidad) k, sum(importe) t from lin
                      group by 1 order by 5 desc limit 10) x)
  ) into r;
  r := r || jsonb_build_object('ventas_netas', (r ->> 'ventas')::numeric - (r ->> 'notas_credito')::numeric);
  if v_costos then
    r := r || jsonb_build_object('utilidad_bruta', (r ->> 'ventas')::numeric - coalesce((r ->> 'costo_ventas')::numeric, 0));
  end if;
  return r;
end $$;

-- ── 10. RLS ──────────────────────────────────────────────────────────────────
alter table public.devoluciones      enable row level security;
alter table public.devolucion_lineas enable row level security;
alter table public.notas_credito     enable row level security;
alter table public.cliente_notas     enable row level security;
alter table public.conduce_cambios   enable row level security;

create policy dev_sel on public.devoluciones      for select to authenticated using (empresa_id = mi_empresa());
create policy dvl_sel on public.devolucion_lineas for select to authenticated using (empresa_id = mi_empresa());
create policy ncr_sel on public.notas_credito     for select to authenticated using (empresa_id = mi_empresa());
create policy cno_sel on public.cliente_notas     for select to authenticated using (empresa_id = mi_empresa());
create policy cca_sel on public.conduce_cambios   for select to authenticated using (empresa_id = mi_empresa());

-- ── 11. Privilegios ──────────────────────────────────────────────────────────
revoke all on public.devoluciones, public.devolucion_lineas, public.notas_credito, public.cliente_notas,
              public.conduce_cambios, public.vista_devoluciones, public.vista_devoluciones_pieza,
              public.vista_notas_credito, public.vista_cliente_notas, public.vista_conduce_cambios, public.vista_pagos
  from anon, authenticated;
revoke all on function public._rd(numeric), public._doc(text, int), public._hoy(), public._motivo_devolucion(text),
  public._devuelto(bigint), public._cotejo(boolean, date),
  public.devolucion_registrar(bigint, text, text, jsonb), public.devolucion_anular(bigint, text),
  public.nota_credito_registrar(bigint, text, bigint, text, text), public.nota_credito_anular(bigint, text),
  public.cliente_nota_agregar(bigint, text, text), public.cliente_cerrar(bigint, text), public.cliente_reabrir(bigint, text),
  public.cliente_cotejo(bigint, text, boolean, text, date), public.cliente_credito(bigint),
  public.conduce_editar(bigint, bigint, jsonb, text)
  from public, anon, authenticated;

grant select on public.devoluciones, public.devolucion_lineas, public.notas_credito, public.cliente_notas,
                public.conduce_cambios, public.vista_devoluciones, public.vista_devoluciones_pieza,
                public.vista_notas_credito, public.vista_cliente_notas, public.vista_conduce_cambios, public.vista_pagos
  to authenticated;
grant update (plantilla_etiqueta) on public.empresas to authenticated;
grant usage on all sequences in schema public to authenticated;

grant execute on function public._hoy(), public._cotejo(boolean, date), public._motivo_devolucion(text),
  public.devolucion_registrar(bigint, text, text, jsonb), public.devolucion_anular(bigint, text),
  public.nota_credito_registrar(bigint, text, bigint, text, text), public.nota_credito_anular(bigint, text),
  public.cliente_nota_agregar(bigint, text, text), public.cliente_cerrar(bigint, text), public.cliente_reabrir(bigint, text),
  public.cliente_cotejo(bigint, text, boolean, text, date), public.cliente_credito(bigint),
  public.conduce_editar(bigint, bigint, jsonb, text)
  to authenticated;
