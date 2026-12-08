-- 0027 · Toda compra pasa por «Recibir orden de compra» (local e importada)
--
-- Nadie envía una orden directo al inventario: orden_enviar queda como _orden_enviar (interna) y solo la
-- llama ordenada_recibir, que ahora exige los datos de la factura del proveedor (como la recepción de Expherto):
--   número de factura, condiciones de pago (días; 0 = contado), descuento (%), y en la compra local
--   NCF e ITBIS. El descuento baja el costo de cada pieza y lo que se le debe al proveedor.
--   Vence = fecha de la factura + días; las cuentas por pagar envejecen desde el vencimiento.

alter table public.entradas
  add column if not exists dias_credito  int check (dias_credito >= 0),
  add column if not exists vence         date,
  add column if not exists descuento_pct numeric(6,3) not null default 0 check (descuento_pct >= 0 and descuento_pct < 100),
  add column if not exists descuento     numeric(14,2) not null default 0 check (descuento >= 0);

-- ── 1. Enviar al inventario: solo desde «Recibir» ────────────────────────────
alter function public.orden_enviar(bigint) rename to _orden_enviar;
revoke all on function public._orden_enviar(bigint) from public, anon, authenticated;

create function public.orden_enviar(p_orden bigint) returns void
language plpgsql as $$
begin
  raise exception 'Toda compra entra con «Recibir orden de compra» (factura, condiciones, NCF, ITBIS y descuento)';
end $$;

-- ── 2. Recibir con los datos de la factura ───────────────────────────────────
/**
 * Da entrada a la orden (ordenada o borrador): p_lineas = [{linea_id, cantidad?, margen?, precio?}].
 * p_liquidacion = datos de la factura (OBLIGATORIOS en toda compra, 0027):
 *   factura, fecha_factura (hoy si falta), dias_credito (condiciones; 0 = contado), descuento (%),
 *   y en la compra local ncf e itbis_proveedor; más, si es importación, los datos del BL y los montos de la liquidación.
 * Costo RD$ = precio del proveedor × (1 − descuento) × tasa × factor de gastos. Lo que no llegó vuelve al backorder.
 */
create or replace function public.ordenada_recibir(p_orden bigint, p_tasa numeric, p_lineas jsonb default '[]', p_liquidacion jsonb default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); v_admin boolean := es_admin(); v entradas%rowtype; v_modo text; v_tasa numeric;
  ln record; x jsonb; v_cant int; v_costo numeric; v_margen numeric; v_precio numeric; v_faltan int := 0;
  v_base numeric; v_factor numeric := 1; v_local boolean; v_desc numeric; v_dias int; v_ffac date; v_fac text; v_bruto numeric; liq entradas_liquidacion%rowtype; k text; v_num numeric; v_ncf text;
  v_campos text[] := array['valor_fob', 'seguro', 'flete', 'otros_impuestos', 'gravamen', 'selectivo', 'itbis_aduana', 'recargo',
                           'otros_aduana', 'acarreo', 'almacenaje', 'gestion', 'courier', 'otros_locales', 'itbis_locales'];
begin
  select * into v from entradas where id = p_orden and empresa_id = v_emp for update;
  if not found then raise exception 'La orden no existe'; end if;
  if v.estado not in ('ordenada', 'borrador') then raise exception 'Esta orden ya se recibió (o está anulada)'; end if;
  if v.moneda = 'USD' then
    if p_tasa is null or p_tasa <= 0 then raise exception 'Escriba la tasa del dólar de hoy'; end if;
    v_tasa := p_tasa;
  else
    v_tasa := 1;
  end if;
  if p_lineas is not null and jsonb_typeof(p_lineas) <> 'array' then raise exception 'Líneas no válidas'; end if;
  if p_liquidacion is null or jsonb_typeof(p_liquidacion) <> 'object' then
    raise exception 'Faltan los datos de la factura: número, condiciones, NCF, ITBIS y descuento';
  end if;
  select margen_modo into v_modo from empresas where id = v_emp;

  -- Datos obligatorios de la factura del proveedor.
  if v.proveedor_id is null then raise exception 'Elija el proveedor de la orden antes de recibirla'; end if;
  v_local := v.moneda = 'DOP' and coalesce((select origen from proveedores where id = v.proveedor_id), 'nacional') <> 'importado';
  v_fac := nullif(btrim(coalesce(p_liquidacion ->> 'factura', v.documento)), '');
  if v_fac is null then raise exception 'Escriba el número de factura del proveedor'; end if;
  begin
    v_dias := nullif(p_liquidacion ->> 'dias_credito', '')::int;
    v_desc := nullif(p_liquidacion ->> 'descuento', '')::numeric;
    v_ffac := coalesce(nullif(p_liquidacion ->> 'fecha_factura', '')::date, (now() at time zone 'America/Santo_Domingo')::date);
  exception when others then
    raise exception 'Revise las condiciones, el descuento y la fecha de la factura';
  end;
  if v_dias is null or v_dias < 0 then raise exception 'Escriba las condiciones de pago (días de crédito; 0 = contado)'; end if;
  if v_desc is null or v_desc < 0 or v_desc >= 100 then raise exception 'Escriba el descuento de la factura en %% (0 si no tiene)'; end if;
  if v_local then
    if nullif(btrim(p_liquidacion ->> 'ncf'), '') is null then raise exception 'Escriba el NCF de la factura del proveedor'; end if;
    if nullif(p_liquidacion ->> 'itbis_proveedor', '') is null then raise exception 'Escriba el ITBIS de la factura (0 si no tiene)'; end if;
  end if;

  -- Mercancía en RD$ de lo que llega (base del reparto de los gastos).
  select coalesce(sum(coalesce(nullif(x.value ->> 'cantidad', '')::int, l.cantidad)
                      * round(coalesce(c.costo_moneda, c.costo_unitario) * (1 - v_desc / 100) * v_tasa, 2)), 0),
       coalesce(sum(coalesce(nullif(x.value ->> 'cantidad', '')::int, l.cantidad)
                      * round(coalesce(c.costo_moneda, c.costo_unitario) * v_tasa, 2)), 0)
    into v_base, v_bruto
    from entradas_lineas l left join entradas_costos c on c.linea_id = l.id
    left join lateral (select e.value from jsonb_array_elements(coalesce(p_lineas, '[]')) e
                        where (e.value ->> 'linea_id')::bigint = l.id limit 1) x on true
   where l.entrada_id = p_orden;

  update entradas set documento = v_fac, ncf_fecha = v_ffac, dias_credito = v_dias, vence = v_ffac + v_dias,
                      descuento_pct = v_desc, descuento = round(v_bruto - v_base, 2)
   where id = p_orden;
  if p_liquidacion is not null then
    liq.entrada_id := p_orden; liq.empresa_id := v_emp;
    liq.bl := nullif(btrim(p_liquidacion ->> 'bl'), ''); liq.naviera := nullif(btrim(p_liquidacion ->> 'naviera'), '');
    liq.contenedores := nullif(btrim(p_liquidacion ->> 'contenedores'), ''); liq.dua := nullif(btrim(p_liquidacion ->> 'dua'), '');
    foreach k in array v_campos loop
      begin
        v_num := round(coalesce(nullif(p_liquidacion ->> k, '')::numeric, 0), 2);
      exception when others then
        raise exception 'La liquidación tiene un monto que no es número (%)', replace(k, '_', ' ');
      end;
      if v_num < 0 then raise exception 'Los montos de la liquidación no pueden ser negativos (%)', replace(k, '_', ' '); end if;
      liq := jsonb_populate_record(liq, jsonb_build_object(k, v_num));
    end loop;
    if _liq_gastos_reparto(liq) > 0 then
      -- Como Expherto: se divide entre el valor FOB de aduana; sin él, entre la mercancía.
      if coalesce(liq.valor_fob, 0) <= 0 and v_base <= 0 then
        raise exception 'Sin mercancía no se pueden repartir los gastos de importación';
      end if;
      v_factor := 1 + _liq_gastos_reparto(liq) / case when liq.valor_fob > 0 then liq.valor_fob else v_base end;
    end if;
    liq.mercancia := v_base; liq.factor := round(v_factor, 6);
    if _liq_capitalizable(liq) > 0 or liq.itbis_aduana + liq.itbis_locales > 0 or liq.bl is not null or liq.dua is not null then
      delete from entradas_liquidacion where entrada_id = p_orden;
      liq.creado_por := auth.uid(); liq.creado_en := now();
      insert into entradas_liquidacion values (liq.*);
    end if;
    -- Factura de un proveedor local: NCF e ITBIS (van al 606 y a lo que se le debe).
    if p_liquidacion ? 'itbis_proveedor' then
      v_num := round(coalesce(nullif(p_liquidacion ->> 'itbis_proveedor', '')::numeric, 0), 2);
      if v_num < 0 then raise exception 'El ITBIS no puede ser negativo'; end if;
      update entradas set itbis = v_num where id = p_orden;
    end if;
    if nullif(btrim(p_liquidacion ->> 'ncf'), '') is not null then
      v_ncf := upper(regexp_replace(p_liquidacion ->> 'ncf', '\s', '', 'g'));
      if not _ncf_valido(v_ncf) then
        raise exception 'El NCF no es válido: B y 10 dígitos (B0100000001) o E y 12 dígitos (E310000000001)';
      end if;
      update entradas set ncf = v_ncf where id = p_orden;
    end if;
  end if;

  for ln in select l.id, l.pieza_id, l.cantidad, l.backorder_linea_id, coalesce(c.costo_moneda, c.costo_unitario) as costo_prov,
                   c.margen as margen_linea, pc.margen as margen_ant, p.referencia
              from entradas_lineas l join piezas p on p.id = l.pieza_id
              left join entradas_costos c on c.linea_id = l.id
              left join piezas_costos pc on pc.pieza_id = l.pieza_id
             where l.entrada_id = p_orden order by l.id loop
    x := null;
    select e.value into x from jsonb_array_elements(coalesce(p_lineas, '[]')) e where (e.value ->> 'linea_id')::bigint = ln.id limit 1;
    v_cant := coalesce(nullif(x ->> 'cantidad', '')::int, ln.cantidad);
    if v_cant < 0 then raise exception 'La cantidad de % no puede ser negativa', ln.referencia; end if;
    if v_cant > ln.cantidad then
      raise exception 'De % llegaron % y se ordenaron %: corrija la orden primero', ln.referencia, v_cant, ln.cantidad;
    end if;
    if v_cant < ln.cantidad then
      v_faltan := v_faltan + (ln.cantidad - v_cant);
      if ln.backorder_linea_id is not null then
        update backorder_lineas set despachada = despachada - (ln.cantidad - v_cant) where id = ln.backorder_linea_id;
      end if;
    end if;
    if v_cant = 0 then
      delete from entradas_costos where linea_id = ln.id;
      delete from entradas_lineas where id = ln.id;
      continue;
    end if;
    if ln.costo_prov is null then raise exception 'Falta el costo de %', ln.referencia; end if;

    v_costo := round(ln.costo_prov * (1 - v_desc / 100) * v_tasa * v_factor, 2);
    v_margen := case when v_admin then nullif(x ->> 'margen', '')::numeric end;
    v_precio := case when v_admin then nullif(x ->> 'precio', '')::numeric end;
    if v_margen < 0 or v_precio < 0 then raise exception 'Margen y precio de % no pueden ser negativos', ln.referencia; end if;
    if v_precio is not null and v_precio > 0 then
      v_margen := _margen_de(v_costo, v_precio, v_modo);
    else
      v_margen := coalesce(v_margen, ln.margen_linea, ln.margen_ant);
      v_precio := _precio_de(v_costo, v_margen, v_modo);
    end if;
    if v_precio is null or v_precio <= 0 then
      raise exception '% no tiene margen anterior: %', ln.referencia,
        case when v_admin then 'póngale margen o precio' else 'el administrador debe ponerle margen o precio' end;
    end if;
    update entradas_lineas set cantidad = v_cant, precio_nuevo = v_precio where id = ln.id;
    insert into entradas_costos (linea_id, empresa_id, costo_moneda, costo_unitario, costo_proveedor, margen)
    values (ln.id, v_emp, case when v.moneda = 'USD' then ln.costo_prov end, v_costo, round(ln.costo_prov * (1 - v_desc / 100) * v_tasa, 2), v_margen)
    on conflict (linea_id) do update set costo_unitario = excluded.costo_unitario, margen = excluded.margen,
                                         costo_proveedor = excluded.costo_proveedor,
                                         costo_moneda = coalesce(entradas_costos.costo_moneda, excluded.costo_moneda);
  end loop;

  if not exists (select 1 from entradas_lineas where entrada_id = p_orden) then
    raise exception 'No llegó nada: si no viene, anule la orden';
  end if;
  update entradas set tasa = case when v.moneda = 'USD' then v_tasa end, estado = 'borrador' where id = p_orden;
  perform _orden_enviar(p_orden);
  return jsonb_build_object('numero', v.numero, 'faltan', v_faltan, 'factor', round(v_factor, 6), 'vence', v_ffac + v_dias,
                            'unidades', (select sum(cantidad) from entradas_lineas where entrada_id = p_orden));
end $$;

-- ── 3. Órdenes y cuentas por pagar ───────────────────────────────────────────
create or replace view public.vista_ordenes with (security_invoker = true) as
select e.id, e.empresa_id, e.numero, e.fecha, e.estado, e.documento, e.notas, e.creado_en, e.enviada_en,
       e.proveedor_id, pr.nombre as proveedor, u.nombre as creado_nombre, ue.nombre as enviada_nombre,
       t.lineas, t.unidades, t.total_venta,
       (select sum(l.cantidad * c.costo_unitario) from entradas_lineas l join entradas_costos c on c.linea_id = l.id
         where l.entrada_id = e.id) as total_costo,
       e.moneda, e.tasa, e.llegada, e.backorder_id, e.ordenada_en,
       (select sum(l.cantidad * c.costo_moneda) from entradas_lineas l join entradas_costos c on c.linea_id = l.id
         where l.entrada_id = e.id) as total_moneda,
       e.ncf, e.ncf_fecha, e.itbis, e.dias_credito, e.vence, e.descuento_pct, e.descuento
from entradas e
left join proveedores pr on pr.id = e.proveedor_id
left join usuarios u on u.user_id = e.creado_por
left join usuarios ue on ue.user_id = e.enviada_por
cross join lateral (
  select count(*)::int as lineas, coalesce(sum(l.cantidad), 0)::int as unidades,
         sum(l.cantidad * l.precio_nuevo) as total_venta
  from entradas_lineas l where l.entrada_id = e.id) t;

-- Antigüedad de lo que se debe: desde el vencimiento (sin vencimiento, desde la entrada).
create or replace view public.vista_cxp with (security_invoker = true) as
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
  select e.proveedor_id, e.id, _monto_entrada(e.id) - _pagado_entrada(e.id) as saldo_pendiente,
         greatest(0, (now() at time zone 'America/Santo_Domingo')::date
                     - coalesce(e.vence, (e.enviada_en at time zone 'America/Santo_Domingo')::date)) as dias_desde_entrada
    from entradas e
   where e.estado = 'costeada'
) ve on ve.proveedor_id = prov.id
where prov.activo
group by prov.id;

revoke all on function public.orden_enviar(bigint), public.ordenada_recibir(bigint, numeric, jsonb, jsonb) from public, anon;
grant execute on function public.orden_enviar(bigint), public.ordenada_recibir(bigint, numeric, jsonb, jsonb) to authenticated;
grant select on public.vista_ordenes, public.vista_cxp to authenticated;
