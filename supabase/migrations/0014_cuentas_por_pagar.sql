-- ════════════════════════════════════════════════════════════════════════════
-- 0014 · Cuentas por pagar a proveedores (módulo B.3): pagos a proveedores,
--        caja chica con reposición, conciliación bancaria básica.
--
-- CUENTAS POR PAGAR (CxP):
--   Como CxC pero inversa: se registra lo que la empresa DEBE a los proveedores
--   (entradas de compra no pagadas) y los pagos parciales o totales.
--   - Documento: P-00001 (pago a proveedor)
--   - Tabla: pagos_proveedores, pagos_proveedores_lineas (como pago_aplicaciones)
--   - Asiento automático: Dr. CxP / Cr. Caja o banco
--   - Vista: vista_cxp (como vista_cxc)
--
-- CAJA CHICA (CC):
--   Fondo fijo para gastos menores de la empresa.
--   - Documento: CC-00001 (único por período, se abre y se cierra)
--   - Tablas: cajas_chicas, cajas_chicas_movimientos
--   - Movimientos: egresos (gastos de caja chica) y reposiciones
--   - Al cerrar genera asiento de reposición
--
-- CONCILIACIÓN BANCARIA:
--   Cuadre básico: ingresar saldo según banco, marcar items aclarados,
--   calcular diferencia y sugerir asiento si falta.
--   - Tablas: conciliaciones_bancarias, conciliaciones_items
--   - Vista: diferencias no aclaradas
--
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Cuentas por pagar: tablas y funciones ─────────────────────────────────

create table public.pagos_proveedores (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null default public.mi_empresa() references public.empresas(id),
  numero           int not null,
  proveedor_id     bigint not null references public.proveedores(id),
  fecha            timestamptz not null default now(),
  monto            numeric(12,2) not null check (monto > 0),
  metodo           text not null check (metodo in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro')),
  cuenta_id        bigint not null references public.cuentas(id),
  referencia       text,
  notas            text,
  creado_por       uuid default auth.uid(),
  anulado          boolean not null default false,
  anulado_por      uuid,
  anulado_en       timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero)
);
create index on public.pagos_proveedores (empresa_id, proveedor_id);

create table public.pagos_proveedores_lineas (
  id               bigint generated always as identity primary key,
  pago_id          bigint not null references public.pagos_proveedores(id),
  entrada_id       bigint not null references public.entradas(id),
  empresa_id       bigint not null references public.empresas(id),
  monto            numeric(12,2) not null check (monto > 0),
  creado_en        timestamptz not null default now(),
  creado_por       uuid default auth.uid()
);
create index on public.pagos_proveedores_lineas (entrada_id);
create index on public.pagos_proveedores_lineas (pago_id);

/** Cuánto se pagó de una entrada (suma de pagos_proveedores_lineas). */
create function public._pagado_entrada(p_entrada bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(l.monto), 0) from pagos_proveedores_lineas l
   join pagos_proveedores p on p.id = l.pago_id
   where l.entrada_id = p_entrada and not p.anulado
$$;

/** Cuánto queda sin aplicar de un pago a proveedor. */
create function public._libre_pago_proveedor(p_pago bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select p.monto - coalesce((select sum(l.monto) from pagos_proveedores_lineas l where l.pago_id = p.id), 0)
    from pagos_proveedores p where p.id = p_pago and not p.anulado
$$;

/** Vista de CxP por proveedor: qué deudas tiene la empresa y su antigüedad. */
create view public.vista_cxp with (security_invoker = true) as
select prov.id as proveedor_id, prov.empresa_id, prov.nombre,
       count(ve.id) filter (where ve.saldo_pendiente > 0)::int as entradas,
       coalesce(sum(ve.saldo_pendiente), 0) as saldo,
       coalesce(sum(ve.saldo_pendiente) filter (where ve.dias_desde_entrada = 0), 0) as corriente,
       coalesce(sum(ve.saldo_pendiente) filter (where ve.dias_desde_entrada between 1 and 30), 0) as d1_30,
       coalesce(sum(ve.saldo_pendiente) filter (where ve.dias_desde_entrada between 31 and 60), 0) as d31_60,
       coalesce(sum(ve.saldo_pendiente) filter (where ve.dias_desde_entrada between 61 and 90), 0) as d61_90,
       coalesce(sum(ve.saldo_pendiente) filter (where ve.dias_desde_entrada > 90), 0) as d90,
       coalesce(max(ve.dias_desde_entrada), 0) as dias_max,
       coalesce((select sum(p.monto - coalesce((select sum(l.monto) from pagos_proveedores_lineas l where l.pago_id = p.id), 0))
                   from pagos_proveedores p where p.proveedor_id = prov.id and not p.anulado), 0) as a_favor
from proveedores prov
left join (
  select e.proveedor_id, e.id,
         (select sum(l.cantidad * c.costo_unitario) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id) - _pagado_entrada(e.id) as saldo_pendiente,
         extract(day from (now() - e.enviada_en))::int as dias_desde_entrada
    from entradas e
   where e.estado = 'costeada'
) ve on ve.proveedor_id = prov.id
where prov.activo
group by prov.id;

/** Registra un pago a proveedor. p_lineas: [{entrada_id, monto}] para aplicar;
    sin p_lineas y p_auto: se aplica a las entradas más viejas. Lo que sobra queda a favor. */
create function public.pago_proveedor_registrar(
  p_proveedor bigint, p_monto numeric, p_metodo text default 'efectivo', p_cuenta bigint default null,
  p_referencia text default null, p_notas text default null, p_lineas jsonb default null,
  p_auto boolean default true) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_prov proveedores%rowtype; v_id bigint; v_num int; a record;
  v_saldo numeric; v_apl numeric := 0; e record;
begin
  if v_emp is null or not tengo_permiso('entradas') then
    raise exception 'No tiene permiso para registrar pagos a proveedores';
  end if;
  select * into v_prov from proveedores where id = p_proveedor and empresa_id = v_emp for update;
  if not found then raise exception 'Elija un proveedor'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  if p_metodo is null or p_metodo not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
    raise exception 'Elija cómo pagó (efectivo, transferencia, tarjeta, cheque u otro)';
  end if;

  v_num := _siguiente(v_emp, 'pago_proveedor');
  insert into pagos_proveedores (empresa_id, numero, proveedor_id, monto, metodo, cuenta_id, referencia, notas)
  values (v_emp, v_num, p_proveedor, round(p_monto, 2), p_metodo, _cuenta(v_emp, p_cuenta),
          nullif(btrim(p_referencia), ''), nullif(btrim(p_notas), ''))
  returning id into v_id;

  if p_lineas is not null and jsonb_typeof(p_lineas) = 'array' and jsonb_array_length(p_lineas) > 0 then
    for a in select (e ->> 'entrada_id')::bigint as entrada_id, sum((e ->> 'monto')::numeric) as monto
               from jsonb_array_elements(p_lineas) e group by 1 order by 1 loop
      continue when coalesce(a.monto, 0) = 0;
      if a.monto < 0 then raise exception 'Los pagos deben ser mayores que cero'; end if;
      perform 1 from entradas where id = a.entrada_id and proveedor_id = p_proveedor and estado <> 'anulada' for update;
      if not found then raise exception 'Una de las entradas no es de este proveedor o está anulada'; end if;
      v_saldo := (select coalesce(sum(l.cantidad * c.costo_unitario), 0) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = a.entrada_id) - _pagado_entrada(a.entrada_id);
      if round(a.monto, 2) > v_saldo then
        raise exception 'El pago a la entrada O-% pasa su saldo pendiente (%)',
          lpad((select numero from entradas where id = a.entrada_id)::text, 5, '0'), v_saldo;
      end if;
      insert into pagos_proveedores_lineas (pago_id, entrada_id, empresa_id, monto)
      values (v_id, a.entrada_id, v_emp, round(a.monto, 2));
      v_apl := v_apl + round(a.monto, 2);
    end loop;
    if v_apl > round(p_monto, 2) then raise exception 'Los pagos suman más que el pago registrado'; end if;
  elsif coalesce(p_auto, true) then
    -- Aplicar automáticamente a las entradas más viejas pendientes
    for e in select id from entradas
              where proveedor_id = p_proveedor and estado = 'costeada'
              order by enviada_en nulls last, numero loop
      v_saldo := (select coalesce(sum(l.cantidad * c.costo_unitario), 0) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id) - _pagado_entrada(e.id);
      exit when v_saldo <= 0 or v_apl >= round(p_monto, 2);
      v_saldo := least(v_saldo, round(p_monto, 2) - v_apl);
      insert into pagos_proveedores_lineas (pago_id, entrada_id, empresa_id, monto)
      values (v_id, e.id, v_emp, v_saldo);
      v_apl := v_apl + v_saldo;
    end loop;
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'aplicado', v_apl, 'a_favor', _libre_pago_proveedor(v_id));
end $$;

/** Anula un pago a proveedor: sus aplicaciones se quitan y las entradas vuelven a quedar pendientes. */
create function public.pago_proveedor_anular(p_pago bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v pagos_proveedores%rowtype;
begin
  if not tengo_permiso('entradas') then raise exception 'No tiene permiso para anular pagos a proveedores'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into v from pagos_proveedores where id = p_pago and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El pago no existe'; end if;
  if v.anulado then raise exception 'El pago ya está anulado'; end if;
  update pagos_proveedores set anulado = true, anulado_por = auth.uid(), anulado_en = now(),
         motivo_anulacion = btrim(p_motivo)
   where id = p_pago;
end $$;

-- Vista para Reporte 606: compras a proveedores con NCF (si aplica).
create view public.vista_cxp_606 with (security_invoker = true) as
select e.empresa_id, e.numero as numero_orden, e.fecha as fecha_compra,
       prov.nombre, prov.rnc, e.documento as ncf,
       (select coalesce(sum(l.cantidad * c.costo_unitario), 0) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id) as monto_compra,
       (select coalesce(sum(l.cantidad * c.costo_unitario), 0) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id) * 0.18 as itbis,
       _pagado_entrada(e.id) as monto_pagado,
       (select coalesce(sum(l.cantidad * c.costo_unitario), 0) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id) - _pagado_entrada(e.id) as saldo_pendiente
  from entradas e
  join proveedores prov on prov.id = e.proveedor_id
 where e.estado = 'costeada';

-- ── 2. Caja chica ───────────────────────────────────────────────────────────

create table public.cajas_chicas (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null default public.mi_empresa() references public.empresas(id),
  numero           int not null,
  fecha_apertura   date not null default (now() at time zone 'America/Santo_Domingo')::date,
  fecha_cierre     date,
  monto_inicial    numeric(12,2) not null check (monto_inicial > 0),
  responsable_id   uuid not null references auth.users(id),
  estado           text not null default 'abierta' check (estado in ('abierta', 'cerrada')),
  notas            text,
  creado_en        timestamptz not null default now(),
  creado_por       uuid default auth.uid(),
  unique (empresa_id, numero)
);
create index on public.cajas_chicas (empresa_id, estado);

create table public.cajas_chicas_movimientos (
  id               bigint generated always as identity primary key,
  caja_id          bigint not null references public.cajas_chicas(id),
  empresa_id       bigint not null references public.empresas(id),
  fecha            date not null default (now() at time zone 'America/Santo_Domingo')::date,
  tipo             text not null check (tipo in ('egreso', 'reposicion')),
  categoria        text,
  descripcion      text not null,
  monto            numeric(12,2) not null check (monto > 0),
  creado_en        timestamptz not null default now(),
  creado_por       uuid default auth.uid()
);
create index on public.cajas_chicas_movimientos (caja_id);

/** Abre una caja chica con monto inicial. */
create function public.caja_chica_abrir(p_monto_inicial numeric, p_responsable uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_num int; v_id bigint;
begin
  if v_emp is null or not tengo_permiso('finanzas') then
    raise exception 'No tiene permiso para abrir caja chica';
  end if;
  if p_monto_inicial is null or p_monto_inicial <= 0 then
    raise exception 'El monto inicial debe ser mayor que cero';
  end if;
  if p_responsable is null then p_responsable := auth.uid(); end if;
  if not exists (select 1 from auth.users where id = p_responsable) then
    raise exception 'El responsable no existe';
  end if;

  v_num := _siguiente(v_emp, 'caja_chica');
  insert into cajas_chicas (empresa_id, numero, monto_inicial, responsable_id)
  values (v_emp, v_num, round(p_monto_inicial, 2), p_responsable)
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

/** Registra un egreso de caja chica. */
create function public.caja_chica_egreso(p_caja bigint, p_categoria text, p_descripcion text, p_monto numeric)
returns void
language plpgsql security definer set search_path = public as $$
declare v cajas_chicas%rowtype;
begin
  if not tengo_permiso('gastos') then raise exception 'No tiene permiso para registrar gastos de caja chica'; end if;
  select * into v from cajas_chicas where id = p_caja and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La caja chica no existe'; end if;
  if v.estado <> 'abierta' then raise exception 'La caja chica ya está cerrada'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;

  insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, categoria, descripcion, monto)
  values (p_caja, v.empresa_id, 'egreso', nullif(btrim(p_categoria), ''), btrim(p_descripcion), round(p_monto, 2));
end $$;

/** Repone (cierra) la caja chica: resta los egresos del monto inicial y genera asiento de reposición. */
create function public.caja_chica_reponer(p_caja bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v cajas_chicas%rowtype; v_gastado numeric; v_lineas jsonb := '[]'::jsonb;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para reponer caja chica'; end if;
  select * into v from cajas_chicas where id = p_caja and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La caja chica no existe'; end if;
  if v.estado <> 'abierta' then raise exception 'La caja chica ya está cerrada'; end if;

  select coalesce(sum(monto), 0) into v_gastado from cajas_chicas_movimientos
   where caja_id = p_caja and tipo = 'egreso';

  update cajas_chicas set estado = 'cerrada', fecha_cierre = (now() at time zone 'America/Santo_Domingo')::date
   where id = p_caja;

  -- Registrar reposición como movimiento
  insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, descripcion, monto)
  values (p_caja, v.empresa_id, 'reposicion', 'Reposición de caja chica', v_gastado);

  -- TODO: Generar asiento contable de reposición (Dr. Gastos varios / Cr. Caja)

  return jsonb_build_object('id', p_caja, 'monto_inicial', v.monto_inicial, 'gastado', v_gastado,
                             'saldo', v.monto_inicial - v_gastado);
end $$;

-- ── 3. Conciliación bancaria ────────────────────────────────────────────────

create table public.conciliaciones_bancarias (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null default public.mi_empresa() references public.empresas(id),
  cuenta_id        bigint not null references public.cuentas(id),
  periodo_desde    date not null,
  periodo_hasta    date not null,
  saldo_sistema    numeric(12,2) not null,
  saldo_banco      numeric(12,2),
  estado           text not null default 'abierta' check (estado in ('abierta', 'cerrada')),
  notas            text,
  creado_en        timestamptz not null default now(),
  creado_por       uuid default auth.uid(),
  cerrado_en       timestamptz,
  cerrado_por      uuid,
  unique (empresa_id, cuenta_id, periodo_hasta)
);

create table public.conciliaciones_items (
  id               bigint generated always as identity primary key,
  conciliacion_id  bigint not null references public.conciliaciones_bancarias(id),
  documento_tipo   text not null check (documento_tipo in ('cobro', 'gasto', 'transferencia', 'otro')),
  documento_numero text,
  monto            numeric(12,2) not null,
  fecha            date not null,
  estado           text not null default 'pendiente' check (estado in ('aclarado', 'pendiente', 'en_transito')),
  notas            text,
  aclarado_en      timestamptz,
  aclarado_por     uuid
);
create index on public.conciliaciones_items (conciliacion_id);

/** Inicia una conciliación bancaria para un período. */
create function public.conciliacion_iniciar(p_cuenta bigint, p_desde date, p_hasta date, p_saldo_banco numeric)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_id bigint; v_saldo_sistema numeric; c cuentas%rowtype;
begin
  if v_emp is null or not tengo_permiso('finanzas') then
    raise exception 'No tiene permiso para hacer conciliaciones';
  end if;
  select * into c from cuentas where id = p_cuenta and empresa_id = v_emp;
  if not found then raise exception 'La cuenta no existe'; end if;
  if p_hasta < p_desde then raise exception 'Las fechas están invertidas'; end if;

  -- Calcular saldo según sistema en la cuenta al p_hasta
  v_saldo_sistema := (select saldo from vista_cuentas where id = p_cuenta);

  insert into conciliaciones_bancarias (empresa_id, cuenta_id, periodo_desde, periodo_hasta, saldo_sistema, saldo_banco)
  values (v_emp, p_cuenta, p_desde, p_hasta, v_saldo_sistema, round(p_saldo_banco, 2))
  returning id into v_id;

  return jsonb_build_object('id', v_id, 'saldo_sistema', v_saldo_sistema, 'saldo_banco', round(p_saldo_banco, 2),
                             'diferencia', round(p_saldo_banco - v_saldo_sistema, 2));
end $$;

/** Marca un item como aclarado en la conciliación. */
create function public.conciliacion_marcar_aclarado(p_item bigint, p_estado text default 'aclarado') returns void
language plpgsql security definer set search_path = public as $$
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para actualizar conciliaciones'; end if;
  if p_estado not in ('aclarado', 'pendiente', 'en_transito') then
    raise exception 'Estado inválido (aclarado, pendiente, en_transito)';
  end if;
  update conciliaciones_items set estado = p_estado, aclarado_en = now(), aclarado_por = auth.uid()
   where id = p_item;
end $$;

-- Vista de diferencias no aclaradas en una conciliación.
create view public.vista_conciliacion_diferencias with (security_invoker = true) as
select ci.conciliacion_id, ci.documento_tipo, ci.documento_numero, ci.monto, ci.fecha, ci.estado,
       cb.saldo_sistema, cb.saldo_banco,
       cb.saldo_banco - cb.saldo_sistema as diferencia_total,
       coalesce(sum(ci.monto) filter (where ci.estado <> 'aclarado'), 0) as monto_sin_aclarar
  from conciliaciones_items ci
  join conciliaciones_bancarias cb on cb.id = ci.conciliacion_id
 where ci.estado <> 'aclarado'
 group by ci.conciliacion_id, ci.documento_tipo, ci.documento_numero, ci.monto, ci.fecha, ci.estado,
          cb.saldo_sistema, cb.saldo_banco;

-- ── 4. Permisos y triggers ──────────────────────────────────────────────────

-- Registrar nuevos tipos de documento en contadores
alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma', 'asiento', 'pago_proveedor', 'caja_chica'));

-- RLS: pagos_proveedores solo se ven dentro de mi_empresa()
create policy pagos_proveedores_aislamiento on public.pagos_proveedores
  for all using (empresa_id = mi_empresa());
create policy pagos_proveedores_lineas_aislamiento on public.pagos_proveedores_lineas
  for all using (empresa_id = mi_empresa());

-- RLS: cajas_chicas solo se ven dentro de mi_empresa()
create policy cajas_chicas_aislamiento on public.cajas_chicas
  for all using (empresa_id = mi_empresa());
create policy cajas_chicas_movimientos_aislamiento on public.cajas_chicas_movimientos
  for all using (empresa_id = mi_empresa());

-- RLS: conciliaciones solo se ven dentro de mi_empresa()
create policy conciliaciones_aislamiento on public.conciliaciones_bancarias
  for all using (empresa_id = mi_empresa());
create policy conciliaciones_items_aislamiento on public.conciliaciones_items
  for all using (exists (select 1 from conciliaciones_bancarias cb where cb.id = conciliacion_id and cb.empresa_id = mi_empresa()));

-- ── 5. Triggers para asientos automáticos ──────────────────────────────────

-- Registrar asiento automático al crear pago a proveedor: Dr. CxP / Cr. Caja
create function public._contabilizar_pago_proveedor() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_num_doc text; v_existe int;
begin
  v_num_doc := 'P-' || lpad(new.numero::text, 5, '0');

  -- Verificar si ya existe asiento
  select 1 into v_existe from asientos where empresa_id = new.empresa_id and origen = 'pago_proveedor'
                                         and origen_id = new.id limit 1;
  if v_existe is not null then return null; end if;

  if new.anulado then
    -- Anular: buscar asiento original y registrar reverso
    perform _asentar(
      new.empresa_id,
      _dia(coalesce(new.anulado_en, now())),
      'Anulación: Pago ' || v_num_doc,
      'pago_proveedor', new.id, 'anulacion', v_num_doc,
      jsonb_build_array(
        _l(_cc(new.empresa_id, 'cxp'), 0, new.monto, 'Reversión de pago a proveedor'),
        _l(_cc_cuenta(new.cuenta_id), new.monto, 0, 'Devolución de pago')
      ), false);
  else
    -- Crear: registrar asiento de pago Dr. CxP / Cr. Caja
    perform _asentar(
      new.empresa_id,
      _dia(new.fecha),
      'Pago a proveedor ' || v_num_doc,
      'pago_proveedor', new.id, 'registro', v_num_doc,
      jsonb_build_array(
        _l(_cc(new.empresa_id, 'cxp'), 0, new.monto, 'Reducción de CxP'),
        _l(_cc_cuenta(new.cuenta_id), new.monto, 0, 'Pago salida de caja')
      ), false);
  end if;
  return null;
end $$;

create trigger contab_pago_proveedor after insert or update of anulado on public.pagos_proveedores
  for each row execute function public._contabilizar_pago_proveedor();

-- TODO: Trigger para caja chica_reposicion (asiento de gasto)
-- TODO: Trigger para conciliación si se cierra (sugerir asiento de reconciliación si hay diferencia)
