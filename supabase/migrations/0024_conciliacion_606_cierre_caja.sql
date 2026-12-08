-- ════════════════════════════════════════════════════════════════════════════
-- 0024 · Conciliación por lote, Formato 606 (compras y gastos) y cierre de caja diario
--
--   Conciliación:
--     - vista_cuenta_movimientos suma las reposiciones de caja chica pagadas desde la cuenta (antes no
--       salían del banco ni en el saldo ni en la conciliación).
--     - conciliacion_marcar_varios: marca un grupo de líneas de una vez (todo o nada).
--   606:
--     - gastos y compras (entradas) guardan RNC del suplidor, NCF, fecha del comprobante, tipo de bienes
--       y servicios (01–11 de la DGII) e ITBIS facturado. gasto_registrar los recibe.
--     - dgii_606(periodo): las filas completas van al TXT; las que no tienen NCF o RNC salen aparte.
--     - fiscal_606_editar: SOLO el administrador corrige esos datos; cada cambio queda en fiscal_606_cambios.
--       El monto no se edita aquí (mueve dinero y contabilidad): se anula el gasto y se registra de nuevo.
--     - Contabilidad: el asiento del gasto separa el ITBIS (Dr. gasto sin ITBIS + Dr. ITBIS pagado en compras /
--       Cr. caja o banco). Si el administrador corrige el ITBIS de un gasto ya asentado, se hace un asiento de
--       corrección (origen gasto_itbis, uno por cambio de la bitácora); anular el gasto reversa también esas correcciones.
--       Los gastos de «Compras de mercancía» (pago a proveedores, van contra CxP) no se separan.
--   Cierre de caja:
--     - caja_cuadre(fecha): ventas del día (contado / crédito), cobros por forma de pago y notas de crédito.
--     - caja_cerrar(fecha, contado, notas): guarda lo esperado y lo contado en efectivo, transferencia,
--       tarjeta y notas de crédito; uno por día. caja_cierre_anular (admin, motivo) permite rehacerlo.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Conciliación ──────────────────────────────────────────────────────────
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
 where not n.anulada and p.reembolsado > 0 and n.reembolso_cuenta_id is not null
union all
select pp.cuenta_id, pp.empresa_id, pp.fecha, 'pago_proveedor', pp.id, pp.numero, 'Pago a ' || pr.nombre, -pp.monto
  from pagos_proveedores pp join proveedores pr on pr.id = pp.proveedor_id where not pp.anulado
union all
select m.cuenta_id, m.empresa_id, (m.fecha + time '12:00') at time zone 'America/Santo_Domingo', 'caja_chica', m.id, cc.numero,
       'Reposición de caja chica CC-' || lpad(cc.numero::text, 5, '0'), -m.monto
  from cajas_chicas_movimientos m join cajas_chicas cc on cc.id = m.caja_id
 where m.tipo = 'reposicion' and not m.anulado and m.cuenta_id is not null;

alter table public.conciliaciones_items drop constraint if exists conciliaciones_items_documento_tipo_check;
alter table public.conciliaciones_items add constraint conciliaciones_items_documento_tipo_check
  check (documento_tipo in ('cobro', 'gasto', 'transferencia', 'reembolso', 'pago_proveedor', 'caja_chica', 'otro'));

create or replace function public.conciliacion_iniciar(p_cuenta bigint, p_desde date, p_hasta date, p_saldo_banco numeric)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_id bigint; v_saldo numeric; c cuentas%rowtype; cb conciliaciones_bancarias%rowtype;
  v_items int; v_antes numeric;
begin
  if v_emp is null or not tengo_permiso('finanzas') then
    raise exception 'No tiene permiso para hacer conciliaciones';
  end if;
  select * into c from cuentas where id = p_cuenta and empresa_id = v_emp;
  if not found then raise exception 'La cuenta no existe'; end if;
  if p_desde is null or p_hasta is null then raise exception 'Indique el período a conciliar'; end if;
  if p_hasta < p_desde then raise exception 'Las fechas están invertidas'; end if;
  if p_saldo_banco is null then raise exception 'Escriba el saldo según el banco'; end if;

  v_saldo := c.saldo_inicial + coalesce((
    select sum(m.monto) from vista_cuenta_movimientos m
     where m.cuenta_id = c.id and m.empresa_id = v_emp
       and (m.fecha at time zone 'America/Santo_Domingo')::date <= p_hasta), 0);
  -- Saldo al empezar el período: explica de dónde sale el saldo del sistema.
  v_antes := c.saldo_inicial + coalesce((
    select sum(m.monto) from vista_cuenta_movimientos m
     where m.cuenta_id = c.id and m.empresa_id = v_emp
       and (m.fecha at time zone 'America/Santo_Domingo')::date < p_desde), 0);

  select * into cb from conciliaciones_bancarias
   where empresa_id = v_emp and cuenta_id = c.id and periodo_hasta = p_hasta for update;
  if found then
    if cb.estado = 'cerrada' then
      raise exception 'Ya hay una conciliación cerrada de esta cuenta hasta el %', to_char(p_hasta, 'DD/MM/YYYY');
    end if;
    v_id := cb.id;
    update conciliaciones_bancarias set periodo_desde = p_desde, saldo_sistema = v_saldo, saldo_banco = round(p_saldo_banco, 2)
     where id = v_id;
    delete from conciliaciones_items i
     where i.conciliacion_id = v_id and i.doc_id is not null
       and not exists (select 1 from vista_cuenta_movimientos m
                        where m.cuenta_id = c.id and m.empresa_id = v_emp and m.tipo = i.documento_tipo and m.doc_id = i.doc_id
                          and (m.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta);
  else
    insert into conciliaciones_bancarias (empresa_id, cuenta_id, periodo_desde, periodo_hasta, saldo_sistema, saldo_banco)
    values (v_emp, c.id, p_desde, p_hasta, v_saldo, round(p_saldo_banco, 2))
    returning id into v_id;
  end if;

  insert into conciliaciones_items (conciliacion_id, documento_tipo, doc_id, documento_numero, descripcion, monto, fecha)
  select v_id, m.tipo, m.doc_id,
         case m.tipo when 'cobro' then 'R-' when 'gasto' then 'G-' when 'transferencia' then 'T-'
                     when 'reembolso' then 'NC-' when 'pago_proveedor' then 'P-' when 'caja_chica' then 'CC-' else '' end
           || lpad(m.numero::text, 5, '0'),
         m.descripcion, m.monto, (m.fecha at time zone 'America/Santo_Domingo')::date
    from vista_cuenta_movimientos m
   where m.cuenta_id = c.id and m.empresa_id = v_emp
     and (m.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta
     and not exists (select 1 from conciliaciones_items i where i.conciliacion_id = v_id and i.documento_tipo = m.tipo and i.doc_id = m.doc_id)
   order by m.fecha;

  select count(*) into v_items from conciliaciones_items where conciliacion_id = v_id;
  return jsonb_build_object('id', v_id, 'saldo_sistema', v_saldo, 'saldo_banco', round(p_saldo_banco, 2),
                            'saldo_anterior', v_antes, 'saldo_inicial', c.saldo_inicial,
                            'diferencia', round(p_saldo_banco - v_saldo, 2), 'movimientos', v_items);
end $$;

/** Marca varias líneas de una misma conciliación abierta (todo o nada). Devuelve cuántas cambió. */
create function public.conciliacion_marcar_varios(p_items bigint[], p_estado text default 'aclarado') returns int
language plpgsql security definer set search_path = public as $$
declare v_conc bigint[]; v_estado text; v_n int;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para actualizar conciliaciones'; end if;
  if p_estado not in ('aclarado', 'pendiente', 'en_transito') then
    raise exception 'Estado inválido (aclarado, pendiente, en_transito)';
  end if;
  if coalesce(cardinality(p_items), 0) = 0 then raise exception 'Seleccione al menos un movimiento'; end if;
  select array_agg(distinct i.conciliacion_id) into v_conc
    from conciliaciones_items i join conciliaciones_bancarias cb on cb.id = i.conciliacion_id
   where i.id = any(p_items) and cb.empresa_id = mi_empresa();
  if (select count(distinct x) from unnest(p_items) x) <> (select count(*) from conciliaciones_items i
       join conciliaciones_bancarias cb on cb.id = i.conciliacion_id where i.id = any(p_items) and cb.empresa_id = mi_empresa()) then
    raise exception 'Algún movimiento seleccionado no existe';
  end if;
  if cardinality(v_conc) <> 1 then raise exception 'Los movimientos deben ser de la misma conciliación'; end if;
  select estado into v_estado from conciliaciones_bancarias where id = v_conc[1] for update;
  if v_estado <> 'abierta' then raise exception 'La conciliación ya está cerrada'; end if;
  update conciliaciones_items set estado = p_estado,
         aclarado_en = case when p_estado = 'pendiente' then null else now() end,
         aclarado_por = case when p_estado = 'pendiente' then null else auth.uid() end
   where id = any(p_items);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ── 2. Datos del 606 en gastos y compras ─────────────────────────────────────
alter table public.gastos
  add column if not exists rnc        text,
  add column if not exists ncf        text,
  add column if not exists ncf_fecha  date,
  add column if not exists tipo_gasto text check (tipo_gasto ~ '^(0[1-9]|1[01])$'),
  add column if not exists itbis      numeric(12,2) not null default 0 check (itbis >= 0);
alter table public.gastos add constraint gastos_itbis_menor check (itbis <= monto);

alter table public.entradas
  add column if not exists rnc        text,                       -- si difiere del RNC del proveedor
  add column if not exists ncf        text,
  add column if not exists ncf_fecha  date,
  add column if not exists tipo_gasto text not null default '09' check (tipo_gasto ~ '^(0[1-9]|1[01])$'),
  add column if not exists itbis      numeric(12,2) not null default 0 check (itbis >= 0);

/** NCF con formato válido: B + 10 dígitos (tradicional) o E + 12 dígitos (electrónico). */
create function public._ncf_valido(t text) returns boolean
language sql immutable as $$ select coalesce(t ~ '^(B\d{10}|E\d{12})$', false) $$;

/** Tipo de bienes y servicios del 606 que se propone según la categoría del gasto. */
create function public._tipo_gasto_de(p_categoria text) returns text
language sql immutable as $$
  select case p_categoria
    when 'Nómina' then '01' when 'Alquiler' then '03' when 'Comisiones bancarias' then '07'
    when 'Compras de mercancía' then '09' when 'Impuestos' then '06' else '02' end
$$;

-- vista_gastos expone las columnas nuevas (g.* se fija al crear la vista).
drop view public.vista_gastos;
create view public.vista_gastos with (security_invoker = true) as
select g.*, c.nombre as cuenta_nombre, u.nombre as creado_nombre
from gastos g join cuentas c on c.id = g.cuenta_id left join usuarios u on u.user_id = g.creado_por;

drop function public.gasto_registrar(text, text, numeric, bigint, text, date, text, text);
create function public.gasto_registrar(
  p_categoria text, p_descripcion text, p_monto numeric, p_cuenta bigint default null,
  p_metodo text default 'efectivo', p_fecha date default null, p_beneficiario text default null,
  p_documento text default null, p_rnc text default null, p_ncf text default null,
  p_tipo_gasto text default null, p_itbis numeric default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_id bigint; v_num int; v_rnc text := nullif(_solo_digitos(p_rnc), '');
        v_ncf text := nullif(upper(regexp_replace(coalesce(p_ncf, ''), '\s', '', 'g')), '');
begin
  if v_emp is null or not tengo_permiso('gastos') then raise exception 'No tiene permiso para registrar gastos'; end if;
  if nullif(btrim(p_categoria), '') is null then raise exception 'Elija la categoría del gasto'; end if;
  if nullif(btrim(p_descripcion), '') is null then raise exception 'Escriba en qué se gastó'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  if coalesce(p_metodo, '') not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
    raise exception 'Elija cómo se pagó';
  end if;
  if p_fecha > (now() at time zone 'America/Santo_Domingo')::date then raise exception 'La fecha del gasto no puede ser futura'; end if;
  if v_rnc is not null and length(v_rnc) not in (9, 11) then raise exception 'El RNC tiene 9 dígitos y la cédula 11'; end if;
  if v_ncf is not null and not _ncf_valido(v_ncf) then
    raise exception 'El NCF no es válido: B y 10 dígitos (B0100000001) o E y 12 dígitos (E310000000001)';
  end if;
  if p_tipo_gasto is not null and p_tipo_gasto !~ '^(0[1-9]|1[01])$' then raise exception 'Tipo de gasto del 606 no válido (01 a 11)'; end if;
  if coalesce(p_itbis, 0) < 0 or coalesce(p_itbis, 0) > p_monto then raise exception 'El ITBIS no puede ser negativo ni mayor que el monto'; end if;
  v_num := _siguiente(v_emp, 'gasto');
  insert into gastos (empresa_id, numero, fecha, categoria, descripcion, monto, metodo, cuenta_id, beneficiario, documento,
                      rnc, ncf, tipo_gasto, itbis)
  values (v_emp, v_num, coalesce(p_fecha, (now() at time zone 'America/Santo_Domingo')::date),
          btrim(p_categoria), btrim(p_descripcion), round(p_monto, 2), p_metodo, _cuenta(v_emp, p_cuenta),
          nullif(btrim(p_beneficiario), ''), nullif(btrim(p_documento), ''),
          v_rnc, v_ncf, coalesce(p_tipo_gasto, _tipo_gasto_de(btrim(p_categoria))), round(coalesce(p_itbis, 0), 2))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

-- Bitácora de correcciones del 606 (qué había, qué quedó, por qué y quién).
create table public.fiscal_606_cambios (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null default public.mi_empresa() references public.empresas(id),
  origen     text not null check (origen in ('gasto', 'compra')),
  doc_id     bigint not null,
  antes      jsonb not null,
  despues    jsonb not null,
  motivo     text not null check (btrim(motivo) <> ''),
  creado_por uuid default auth.uid(),
  creado_en  timestamptz not null default now()
);
create index on public.fiscal_606_cambios (empresa_id, origen, doc_id);

/** Filas del 606 de un período (por fecha del comprobante): gastos no anulados y compras recibidas. */
create function public._filas_606(p_emp bigint, p_desde date, p_hasta date) returns table (fila jsonb)
language sql stable security definer set search_path = public as $$
  with g as (
    select g.id, g.numero, g.categoria, g.descripcion, coalesce(g.ncf_fecha, g.fecha) as fcomp, g.fecha as fpago,
           g.beneficiario as nombre, nullif(_solo_digitos(g.rnc), '') as rnc,
           coalesce(g.ncf, case when _ncf_valido(upper(btrim(g.documento))) then upper(btrim(g.documento)) end) as ncf,
           coalesce(g.tipo_gasto, _tipo_gasto_de(g.categoria)) as tipo, g.monto, g.itbis,
           case g.metodo when 'efectivo' then '01' when 'tarjeta' then '03' when 'otro' then '07' else '02' end as forma
      from gastos g
     where g.empresa_id = p_emp and not g.anulado and coalesce(g.ncf_fecha, g.fecha) between p_desde and p_hasta),
  c as (
    select e.id, e.numero, coalesce(e.ncf_fecha, (e.enviada_en at time zone 'America/Santo_Domingo')::date, e.fecha) as fcomp,
           pr.nombre, nullif(_solo_digitos(coalesce(e.rnc, pr.rnc)), '') as rnc,
           coalesce(e.ncf, case when _ncf_valido(upper(btrim(e.documento))) then upper(btrim(e.documento)) end) as ncf,
           e.tipo_gasto as tipo, e.itbis,
           coalesce((select round(sum(l.cantidad * c.costo_unitario), 2) from entradas_lineas l join entradas_costos c on c.linea_id = l.id
                      where l.entrada_id = e.id), 0) as costo,
           _pagado_entrada(e.id) as pagado,
           (select max(pp.fecha) from pagos_proveedores pp join pagos_proveedores_lineas pl on pl.pago_id = pp.id
             where pl.entrada_id = e.id and not pp.anulado) as ultimo_pago,
           (select pp.metodo from pagos_proveedores pp join pagos_proveedores_lineas pl on pl.pago_id = pp.id
             where pl.entrada_id = e.id and not pp.anulado order by pp.fecha desc limit 1) as metodo
      from entradas e left join proveedores pr on pr.id = e.proveedor_id
     where e.empresa_id = p_emp and e.estado = 'costeada'
       and coalesce(e.ncf_fecha, (e.enviada_en at time zone 'America/Santo_Domingo')::date, e.fecha) between p_desde and p_hasta),
  todas as (
    select 'gasto' as origen, g.id, g.numero, g.nombre, g.rnc, g.ncf, g.tipo, g.fcomp, g.fpago as fpago,
           g.monto - g.itbis as base, g.itbis, g.forma, g.categoria || ': ' || g.descripcion as detalle,
           g.tipo not in ('04', '09', '10') as es_servicio
      from g
    union all
    select 'compra', c.id, c.numero, c.nombre, c.rnc, c.ncf, c.tipo, c.fcomp,
           case when c.pagado >= c.costo + c.itbis and c.ultimo_pago is not null
                then (c.ultimo_pago at time zone 'America/Santo_Domingo')::date end,
           c.costo, c.itbis,
           case when c.pagado < c.costo + c.itbis or c.metodo is null then '04'
                when c.metodo = 'efectivo' then '01' when c.metodo = 'tarjeta' then '03' when c.metodo = 'otro' then '07' else '02' end,
           'Orden de compra', c.tipo not in ('04', '09', '10')
      from c)
  select jsonb_build_object(
           'origen', t.origen, 'id', t.id, 'numero', t.numero, 'nombre', t.nombre, 'detalle', t.detalle,
           'rnc', t.rnc, 'tipo_id', case length(t.rnc) when 9 then '1' when 11 then '2' end,
           'tipo', t.tipo, 'ncf', t.ncf, 'ncf_modificado', null,
           'fecha', to_char(t.fcomp, 'YYYYMMDD'), 'fecha_pago', to_char(t.fpago, 'YYYYMMDD'),
           'servicios', case when t.es_servicio then t.base else 0 end,
           'bienes', case when t.es_servicio then 0 else t.base end,
           'total', t.base, 'itbis', t.itbis, 'itbis_retenido', 0, 'itbis_proporcionalidad', 0, 'itbis_costo', 0,
           'itbis_adelantar', t.itbis, 'itbis_percibido', 0, 'tipo_retencion', null, 'retencion_renta', 0,
           'isr_percibido', 0, 'selectivo', 0, 'otros_impuestos', 0, 'propina', 0, 'forma_pago', t.forma,
           'falta', case
             when t.ncf is null then 'Sin NCF'
             when t.rnc is null and left(t.ncf, 3) not in ('B13', 'E43') then 'Falta el RNC del suplidor'
             when t.rnc is not null and length(t.rnc) not in (9, 11) then 'RNC no válido'
           end)
    from todas t
   order by t.fcomp, t.origen, t.numero
$$;

/** Formato 606 (compras de bienes y servicios) de un período AAAAMM. */
create function public.dgii_606(p_periodo text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_desde date; v_hasta date; v_todas jsonb;
begin
  if v_emp is null or not tengo_permiso('fiscal', 'finanzas') then raise exception 'No tiene permiso para los reportes de la DGII'; end if;
  if coalesce(p_periodo, '') !~ '^\d{4}(0[1-9]|1[0-2])$' then raise exception 'Período no válido (AAAAMM)'; end if;
  v_desde := to_date(p_periodo || '01', 'YYYYMMDD');
  v_hasta := (v_desde + interval '1 month')::date - 1;
  select coalesce(jsonb_agg(fila), '[]') into v_todas from _filas_606(v_emp, v_desde, v_hasta);
  return jsonb_build_object(
    'rnc', (select _solo_digitos(rnc) from empresas where id = v_emp), 'periodo', p_periodo,
    'filas', (select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(v_todas) x where x ->> 'falta' is null),
    'pendientes', (select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(v_todas) x where x ->> 'falta' is not null),
    'monto', (select coalesce(sum((x ->> 'total')::numeric), 0) from jsonb_array_elements(v_todas) x where x ->> 'falta' is null),
    'itbis', (select coalesce(sum((x ->> 'itbis')::numeric), 0) from jsonb_array_elements(v_todas) x where x ->> 'falta' is null));
end $$;

/**
 * Corrige los datos fiscales de un gasto o de una compra (SOLO el administrador).
 * p_datos: cualquiera de rnc, ncf, fecha (del comprobante), tipo (01–11), itbis, nombre (solo gasto).
 */
create function public.fiscal_606_editar(p_origen text, p_id bigint, p_datos jsonb, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); g gastos%rowtype; e entradas%rowtype; v_antes jsonb; v_despues jsonb; v_cambio bigint;
  v_rnc text; v_ncf text; v_tipo text; v_itbis numeric; v_fecha date; v_nombre text; v_tope numeric;
begin
  if v_emp is null or not es_admin() then raise exception 'Solo el administrador corrige los datos del 606'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la corrección'; end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'No hay datos que corregir'; end if;

  if p_origen = 'gasto' then
    select * into g from gastos where id = p_id and empresa_id = v_emp for update;
    if not found then raise exception 'El gasto no existe'; end if;
    if g.anulado then raise exception 'El gasto está anulado'; end if;
    v_antes := jsonb_build_object('rnc', g.rnc, 'ncf', g.ncf, 'fecha', g.ncf_fecha, 'tipo', g.tipo_gasto, 'itbis', g.itbis, 'nombre', g.beneficiario);
    v_rnc := g.rnc; v_ncf := g.ncf; v_tipo := g.tipo_gasto; v_itbis := g.itbis; v_fecha := g.ncf_fecha; v_nombre := g.beneficiario;
    v_tope := g.monto;
  elsif p_origen = 'compra' then
    select * into e from entradas where id = p_id and empresa_id = v_emp for update;
    if not found then raise exception 'La compra no existe'; end if;
    if e.estado <> 'costeada' then raise exception 'La compra todavía no se ha recibido en el inventario'; end if;
    v_antes := jsonb_build_object('rnc', e.rnc, 'ncf', e.ncf, 'fecha', e.ncf_fecha, 'tipo', e.tipo_gasto, 'itbis', e.itbis);
    v_rnc := e.rnc; v_ncf := e.ncf; v_tipo := e.tipo_gasto; v_itbis := e.itbis; v_fecha := e.ncf_fecha;
  else
    raise exception 'Origen no válido (gasto o compra)';
  end if;

  if p_datos ? 'rnc' then
    v_rnc := nullif(_solo_digitos(p_datos ->> 'rnc'), '');
    if v_rnc is not null and length(v_rnc) not in (9, 11) then raise exception 'El RNC tiene 9 dígitos y la cédula 11'; end if;
  end if;
  if p_datos ? 'ncf' then
    v_ncf := nullif(upper(regexp_replace(coalesce(p_datos ->> 'ncf', ''), '\s', '', 'g')), '');
    if v_ncf is not null and not _ncf_valido(v_ncf) then
      raise exception 'El NCF no es válido: B y 10 dígitos (B0100000001) o E y 12 dígitos (E310000000001)';
    end if;
  end if;
  if p_datos ? 'tipo' then
    v_tipo := nullif(p_datos ->> 'tipo', '');
    if v_tipo is null or v_tipo !~ '^(0[1-9]|1[01])$' then raise exception 'Tipo de gasto del 606 no válido (01 a 11)'; end if;
  end if;
  if p_datos ? 'itbis' then
    v_itbis := round(coalesce(nullif(p_datos ->> 'itbis', '')::numeric, 0), 2);
    if v_itbis < 0 or (v_tope is not null and v_itbis > v_tope) then raise exception 'El ITBIS no puede ser negativo ni mayor que el monto'; end if;
  end if;
  if p_datos ? 'fecha' then
    v_fecha := nullif(p_datos ->> 'fecha', '')::date;
    if v_fecha > (now() at time zone 'America/Santo_Domingo')::date then raise exception 'La fecha del comprobante no puede ser futura'; end if;
  end if;
  if p_datos ? 'nombre' and p_origen = 'gasto' then v_nombre := nullif(btrim(p_datos ->> 'nombre'), ''); end if;

  if p_origen = 'gasto' then
    update gastos set rnc = v_rnc, ncf = v_ncf, tipo_gasto = v_tipo, itbis = v_itbis, ncf_fecha = v_fecha, beneficiario = v_nombre
     where id = p_id;
    v_despues := jsonb_build_object('rnc', v_rnc, 'ncf', v_ncf, 'fecha', v_fecha, 'tipo', v_tipo, 'itbis', v_itbis, 'nombre', v_nombre);
  else
    update entradas set rnc = v_rnc, ncf = v_ncf, tipo_gasto = v_tipo, itbis = v_itbis, ncf_fecha = v_fecha where id = p_id;
    v_despues := jsonb_build_object('rnc', v_rnc, 'ncf', v_ncf, 'fecha', v_fecha, 'tipo', v_tipo, 'itbis', v_itbis);
  end if;
  if v_antes = v_despues then raise exception 'No cambió nada'; end if;
  insert into fiscal_606_cambios (empresa_id, origen, doc_id, antes, despues, motivo)
  values (v_emp, p_origen, p_id, v_antes, v_despues, btrim(p_motivo))
  returning id into v_cambio;
  -- El ITBIS del gasto ya asentado se corrige con un asiento por la diferencia (gasto ↔ ITBIS pagado en compras).
  if p_origen = 'gasto' and v_itbis <> g.itbis and g.categoria <> 'Compras de mercancía'
     and exists (select 1 from asientos where empresa_id = v_emp and origen = 'gasto' and origen_id = g.id
                                         and evento = 'registro' and reversado_por is null) then
    perform _asentar(v_emp, (now() at time zone 'America/Santo_Domingo')::date,
      'Corrección del ITBIS del gasto ' || _doc('G', g.numero) || ' · ' || btrim(p_motivo),
      'gasto_itbis', v_cambio, 'registro', _doc('G', g.numero),
      jsonb_build_array(_l(_cc(v_emp, 'itbis_compras'), v_itbis - g.itbis, 0, 'ITBIS ' || coalesce(v_ncf, '')),
                        _l(_cc_gasto(v_emp, g.categoria), 0, v_itbis - g.itbis, coalesce(v_nombre, g.descripcion))));
  end if;
  -- El ITBIS de la compra va a lo que se le debe al proveedor: Dr. ITBIS pagado / Cr. CxP por la diferencia.
  if p_origen = 'compra' and v_itbis <> e.itbis
     and exists (select 1 from asientos where empresa_id = v_emp and origen = 'compra' and origen_id = e.id
                                         and evento = 'registro' and reversado_por is null) then
    perform _asentar(v_emp, (now() at time zone 'America/Santo_Domingo')::date,
      'Corrección del ITBIS de la compra ' || _doc('OC', e.numero) || ' · ' || btrim(p_motivo),
      'compra_itbis', v_cambio, 'registro', _doc('OC', e.numero),
      jsonb_build_array(_l(_cc(v_emp, 'itbis_compras'), v_itbis - e.itbis, 0, 'ITBIS ' || coalesce(v_ncf, '')),
                        _l(_cc(v_emp, 'cxp'), 0, v_itbis - e.itbis, 'ITBIS de la factura del proveedor')));
  end if;
end $$;

create view public.vista_fiscal_606_cambios with (security_invoker = true) as
select x.*, u.nombre as creado_nombre from fiscal_606_cambios x left join usuarios u on u.user_id = x.creado_por;

-- ── 2b. Contabilidad: el asiento del gasto separa el ITBIS ──────────────────
alter table public.asientos drop constraint asientos_origen_check;
alter table public.asientos add constraint asientos_origen_check
  check (origen in ('manual', 'apertura', 'factura', 'cobro', 'nota_credito', 'devolucion',
                    'gasto', 'gasto_itbis', 'transferencia', 'compra', 'compra_itbis', 'ajuste', 'pago_proveedor'));

-- Los demás documentos siguen igual (0012); el gasto se asienta aquí.
alter function public._contabilizar(text, bigint) rename to _contabilizar_0012;
create function public._contabilizar(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare g gastos%rowtype; v_doc text; v_itbis numeric; c record;
begin
  if p_origen <> 'gasto' then perform _contabilizar_0012(p_origen, p_id); return; end if;
  select * into g from gastos where id = p_id;
  if not found then return; end if;
  v_doc := _doc('G', g.numero);
  v_itbis := case when g.categoria = 'Compras de mercancía' then 0 else coalesce(g.itbis, 0) end;
  if not g.anulado and not _existe_asiento(g.empresa_id, 'gasto', g.id) then
    perform _asentar(g.empresa_id, g.fecha, 'Gasto ' || v_doc || ' · ' || g.categoria || ': ' || g.descripcion,
      'gasto', g.id, 'registro', v_doc,
      jsonb_build_array(_l(_cc_gasto(g.empresa_id, g.categoria), g.monto - v_itbis, 0, coalesce(g.beneficiario, g.descripcion)),
                        _l(_cc(g.empresa_id, 'itbis_compras'), v_itbis, 0, 'ITBIS' || coalesce(' · ' || g.ncf, '')),
                        _l(_cc_cuenta(g.cuenta_id), 0, g.monto, g.metodo || coalesce(' · doc. ' || g.documento, ''))));
  elsif g.anulado then
    perform _revertir(g.empresa_id, 'gasto', g.id, _dia(coalesce(g.anulado_en, now())), 'Anulación del gasto ' || v_doc);
    for c in select id from fiscal_606_cambios where origen = 'gasto' and doc_id = g.id order by id loop
      perform _revertir(g.empresa_id, 'gasto_itbis', c.id, _dia(coalesce(g.anulado_en, now())), 'Anulación del gasto ' || v_doc || ' (corrección del ITBIS)');
    end loop;
  end if;
end $$;
revoke all on function public._contabilizar(text, bigint) from public, anon, authenticated;

-- ── 3. Cuadre y cierre de caja diario ────────────────────────────────────────
create table public.cierres_caja (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null default public.mi_empresa() references public.empresas(id),
  fecha            date not null,
  sistema          jsonb not null,          -- lo esperado al cerrar: formas, ventas, cobros
  contado          jsonb not null,          -- lo contado: efectivo, transferencia, tarjeta, notas_credito
  diferencia       numeric(12,2) not null,  -- contado − esperado (positivo = sobra)
  notas            text,
  cerrado_por      uuid default auth.uid(),
  cerrado_en       timestamptz not null default now(),
  anulado          boolean not null default false,
  anulado_por      uuid,
  anulado_en       timestamptz,
  motivo_anulacion text
);
create unique index cierres_caja_uno_por_dia on public.cierres_caja (empresa_id, fecha) where not anulado;

/** Cuadre de caja de un día: ventas contado/crédito, cobros por forma de pago, notas de crédito y lo esperado. */
create function public.caja_cuadre(p_fecha date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_fac jsonb; v_cob jsonb; v_nc jsonb; v_formas jsonb; v_cierre jsonb;
begin
  if v_emp is null or not tengo_permiso('facturar', 'cobros', 'finanzas') then raise exception 'No tiene permiso para el cuadre de caja'; end if;
  if p_fecha is null then raise exception 'Elija el día'; end if;

  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'numero', f.numero, 'cliente', f.cliente ->> 'nombre', 'ncf', f.ncf,
           'condicion', f.condicion, 'total', f.total, 'hora', f.fecha) order by f.numero), '[]')
    into v_fac
    from facturas f
   where f.empresa_id = v_emp and not f.anulada and (f.fecha at time zone 'America/Santo_Domingo')::date = p_fecha;

  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'numero', p.numero, 'cliente', cl.nombre, 'metodo', p.metodo,
           'monto', p.monto, 'referencia', p.referencia, 'cuenta', c.nombre,
           'factura', f.numero, 'de_hoy', f.id is not null and f.condicion = 'contado'
                                         and (f.fecha at time zone 'America/Santo_Domingo')::date = p_fecha,
           'hora', p.fecha) order by p.numero), '[]')
    into v_cob
    from pagos p join clientes cl on cl.id = p.cliente_id left join cuentas c on c.id = p.cuenta_id
    left join facturas f on f.id = p.factura_id
   where p.empresa_id = v_emp and p.tipo = 'cobro' and not p.anulado
     and (p.fecha at time zone 'America/Santo_Domingo')::date = p_fecha;

  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'numero', n.numero, 'cliente', cl.nombre, 'monto', n.monto,
           'destino', n.destino, 'reembolso_metodo', n.reembolso_metodo, 'reembolsado', coalesce(p.reembolsado, 0),
           'factura', f.numero, 'ncf', n.ncf) order by n.numero), '[]')
    into v_nc
    from notas_credito n join clientes cl on cl.id = n.cliente_id join facturas f on f.id = n.factura_id
    left join pagos p on p.nota_credito_id = n.id
   where n.empresa_id = v_emp and not n.anulada and (n.fecha at time zone 'America/Santo_Domingo')::date = p_fecha;

  -- Lo esperado en cada forma: cobros del día menos lo devuelto en dinero por notas de crédito.
  select jsonb_build_object(
    'efectivo', coalesce((select sum((x ->> 'monto')::numeric) from jsonb_array_elements(v_cob) x where x ->> 'metodo' = 'efectivo'), 0)
              - coalesce((select sum((x ->> 'reembolsado')::numeric) from jsonb_array_elements(v_nc) x
                           where x ->> 'destino' = 'reembolso' and x ->> 'reembolso_metodo' = 'efectivo'), 0),
    'transferencia', coalesce((select sum((x ->> 'monto')::numeric) from jsonb_array_elements(v_cob) x
                                where x ->> 'metodo' in ('transferencia', 'cheque', 'otro')), 0)
              - coalesce((select sum((x ->> 'reembolsado')::numeric) from jsonb_array_elements(v_nc) x
                           where x ->> 'destino' = 'reembolso' and coalesce(x ->> 'reembolso_metodo', '') in ('transferencia', 'cheque', 'otro')), 0),
    'tarjeta', coalesce((select sum((x ->> 'monto')::numeric) from jsonb_array_elements(v_cob) x where x ->> 'metodo' = 'tarjeta'), 0)
              - coalesce((select sum((x ->> 'reembolsado')::numeric) from jsonb_array_elements(v_nc) x
                           where x ->> 'destino' = 'reembolso' and x ->> 'reembolso_metodo' = 'tarjeta'), 0),
    'notas_credito', coalesce((select sum((x ->> 'monto')::numeric) from jsonb_array_elements(v_nc) x), 0))
    into v_formas;

  select to_jsonb(c) || jsonb_build_object('cerrado_nombre', u.nombre) into v_cierre
    from cierres_caja c left join usuarios u on u.user_id = c.cerrado_por
   where c.empresa_id = v_emp and c.fecha = p_fecha and not c.anulado;

  return jsonb_build_object(
    'fecha', p_fecha, 'facturas', v_fac, 'cobros', v_cob, 'notas_credito', v_nc, 'formas', v_formas,
    'ventas', jsonb_build_object(
      'cantidad', jsonb_array_length(v_fac),
      'total', (select coalesce(sum((x ->> 'total')::numeric), 0) from jsonb_array_elements(v_fac) x),
      'contado', (select coalesce(sum((x ->> 'total')::numeric), 0) from jsonb_array_elements(v_fac) x where x ->> 'condicion' = 'contado'),
      'credito', (select coalesce(sum((x ->> 'total')::numeric), 0) from jsonb_array_elements(v_fac) x where x ->> 'condicion' = 'credito'),
      'contado_n', (select count(*) from jsonb_array_elements(v_fac) x where x ->> 'condicion' = 'contado'),
      'credito_n', (select count(*) from jsonb_array_elements(v_fac) x where x ->> 'condicion' = 'credito')),
    'cobrado', jsonb_build_object(
      'total', (select coalesce(sum((x ->> 'monto')::numeric), 0) from jsonb_array_elements(v_cob) x),
      'ventas_hoy', (select coalesce(sum((x ->> 'monto')::numeric), 0) from jsonb_array_elements(v_cob) x where (x ->> 'de_hoy')::boolean),
      'abonos', (select coalesce(sum((x ->> 'monto')::numeric), 0) from jsonb_array_elements(v_cob) x where not (x ->> 'de_hoy')::boolean)),
    'cierre', v_cierre);
end $$;

/** Cierra la caja del día: guarda lo esperado y lo contado por forma de pago. Uno por día. */
create function public.caja_cerrar(p_fecha date, p_contado jsonb, p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); r jsonb; v_contado jsonb := '{}'; v_esperado numeric := 0; v_suma numeric := 0;
  k text; v numeric; v_id bigint;
begin
  if v_emp is null or not tengo_permiso('facturar', 'cobros', 'finanzas') then raise exception 'No tiene permiso para cerrar la caja'; end if;
  if p_fecha is null then raise exception 'Elija el día'; end if;
  if p_fecha > (now() at time zone 'America/Santo_Domingo')::date then raise exception 'No se puede cerrar un día que no ha llegado'; end if;
  perform pg_advisory_xact_lock(hashtext('caja_cerrar'), v_emp::int);
  if exists (select 1 from cierres_caja where empresa_id = v_emp and fecha = p_fecha and not anulado) then
    raise exception 'La caja del % ya está cerrada', to_char(p_fecha, 'DD/MM/YYYY');
  end if;
  if p_contado is null or jsonb_typeof(p_contado) <> 'object' then raise exception 'Escriba lo contado'; end if;
  foreach k in array array['efectivo', 'transferencia', 'tarjeta', 'notas_credito'] loop
    begin
      v := round(coalesce(nullif(p_contado ->> k, '')::numeric, 0), 2);
    exception when others then
      raise exception 'Lo contado en % no es un número', replace(k, '_', ' ');
    end;
    if v < 0 then raise exception 'Lo contado no puede ser negativo'; end if;
    v_contado := v_contado || jsonb_build_object(k, v);
    v_suma := v_suma + v;
  end loop;
  r := caja_cuadre(p_fecha);
  select coalesce(sum(value::numeric), 0) into v_esperado from jsonb_each_text(r -> 'formas');
  insert into cierres_caja (empresa_id, fecha, sistema, contado, diferencia, notas)
  values (v_emp, p_fecha, jsonb_build_object('formas', r -> 'formas', 'ventas', r -> 'ventas', 'cobrado', r -> 'cobrado'),
          v_contado, round(v_suma - v_esperado, 2), nullif(btrim(p_notas), ''))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'diferencia', round(v_suma - v_esperado, 2));
end $$;

/** Anula un cierre para rehacerlo (SOLO el administrador, con motivo). */
create function public.caja_cierre_anular(p_id bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare c cierres_caja%rowtype;
begin
  if not es_admin() then raise exception 'Solo el administrador anula un cierre de caja'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into c from cierres_caja where id = p_id and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cierre no existe'; end if;
  if c.anulado then raise exception 'El cierre ya está anulado'; end if;
  update cierres_caja set anulado = true, anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

create view public.vista_cierres_caja with (security_invoker = true) as
select c.*, u.nombre as cerrado_nombre from cierres_caja c left join usuarios u on u.user_id = c.cerrado_por;

-- ── 4. RLS y privilegios ─────────────────────────────────────────────────────
alter table public.fiscal_606_cambios enable row level security;
alter table public.cierres_caja       enable row level security;
create policy f6c_sel on public.fiscal_606_cambios for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('fiscal', 'finanzas'));
create policy cca_sel on public.cierres_caja for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('facturar', 'cobros', 'finanzas'));

revoke all on public.fiscal_606_cambios, public.cierres_caja, public.vista_gastos,
              public.vista_fiscal_606_cambios, public.vista_cierres_caja from anon, authenticated;
grant select on public.fiscal_606_cambios, public.cierres_caja, public.vista_gastos,
                public.vista_fiscal_606_cambios, public.vista_cierres_caja, public.vista_cuenta_movimientos to authenticated;

revoke all on function public.conciliacion_marcar_varios(bigint[], text), public._ncf_valido(text), public._tipo_gasto_de(text),
  public.gasto_registrar(text, text, numeric, bigint, text, date, text, text, text, text, text, numeric),
  public._filas_606(bigint, date, date), public.dgii_606(text), public.fiscal_606_editar(text, bigint, jsonb, text),
  public.caja_cuadre(date), public.caja_cerrar(date, jsonb, text), public.caja_cierre_anular(bigint, text),
  public.conciliacion_iniciar(bigint, date, date, numeric)
  from public, anon, authenticated;
grant execute on function public.conciliacion_marcar_varios(bigint[], text),
  public.gasto_registrar(text, text, numeric, bigint, text, date, text, text, text, text, text, numeric),
  public.dgii_606(text), public.fiscal_606_editar(text, bigint, jsonb, text),
  public.caja_cuadre(date), public.caja_cerrar(date, jsonb, text), public.caja_cierre_anular(bigint, text),
  public.conciliacion_iniciar(bigint, date, date, numeric)
  to authenticated;
