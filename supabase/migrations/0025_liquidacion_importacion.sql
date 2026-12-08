-- ════════════════════════════════════════════════════════════════════════════
-- 0025 · Liquidación aduanal de las compras internacionales e ITBIS de las compras en contabilidad
--
--   Mismo proceso que la recepción de compras con «Liquidación aduanal» (datos del BL de Portal LBC):
--     Aduana:  Valor FOB (RD$ declarado) + Seguro + Flete/Embarque + Otros impuestos = CIF;
--              Gravamen, Selectivo, ITBIS (de aduana), Recargo, Otros.
--     Locales: Acarreo, Almacenaje, Gestión (agente aduanal), Courier, Otros y el ITBIS de esos servicios.
--   Costo de cada pieza = precio del proveedor × tasa × factor de gastos (reparto por valor):
--     factor = 1 + gastos capitalizables ÷ (mercancía en RD$); capitalizable = todo menos los dos ITBIS
--     (son crédito fiscal). Así la suma del costo de las piezas = lo que entra al inventario.
--   Asiento de la compra:
--     Dr. Inventario (mercancía + gastos sin ITBIS)  ·  Dr. ITBIS pagado en compras (aduana + locales + proveedor)
--     Cr. CxP proveedor (lo suyo: precio × tasa + ITBIS de su factura)
--     Cr. Impuestos aduanales por pagar (gravamen, selectivo, recargo, otros, ITBIS de aduana)
--     Cr. Fletes de importación por pagar (flete + seguro)
--     Cr. Gastos de importación por pagar (gastos locales + su ITBIS)
--   Esos pasivos se pagan con «Registrar gasto» en sus categorías (Dr. pasivo / Cr. caja o banco).
--   Lo que se le debe al proveedor (CxP, pagos) ya no es el costo de inventario: es entradas_costos.costo_proveedor
--   (+ entradas.itbis), con _monto_entrada().
--   Además: el asiento del pago a proveedor (0014) usaba un origen que la tabla no aceptaba y tenía Debe y Haber
--   al revés; ahora es Dr. CxP / Cr. caja o banco y la anulación lo reversa.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Lo que se le debe al proveedor ────────────────────────────────────────
alter table public.entradas_costos add column if not exists costo_proveedor numeric(12,2) check (costo_proveedor >= 0);

/** Lo que se le debe al proveedor por una compra: cantidad × su precio en RD$ + el ITBIS de su factura. */
create function public._monto_entrada(p_entrada bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select round(sum(l.cantidad * coalesce(c.costo_proveedor, c.costo_unitario)), 2)
                     from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id), 0)
         + coalesce(e.itbis, 0)
    from entradas e where e.id = p_entrada
     and (auth.uid() is null or e.empresa_id = mi_empresa())   -- la web solo ve lo de su empresa
$$;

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
         extract(day from (now() - e.enviada_en))::int as dias_desde_entrada
    from entradas e
   where e.estado = 'costeada'
) ve on ve.proveedor_id = prov.id
where prov.activo
group by prov.id;

-- Vista vieja del 606 (0014) sin uso: el 606 sale de dgii_606 (0024).
drop view if exists public.vista_cxp_606;

create or replace function public.pago_proveedor_registrar(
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
      v_saldo := _monto_entrada(a.entrada_id) - _pagado_entrada(a.entrada_id);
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
    for e in select id from entradas
              where proveedor_id = p_proveedor and estado = 'costeada'
              order by enviada_en nulls last, numero loop
      v_saldo := _monto_entrada(e.id) - _pagado_entrada(e.id);
      continue when v_saldo <= 0;
      exit when v_apl >= round(p_monto, 2);
      v_saldo := least(v_saldo, round(p_monto, 2) - v_apl);
      insert into pagos_proveedores_lineas (pago_id, entrada_id, empresa_id, monto)
      values (v_id, e.id, v_emp, v_saldo);
      v_apl := v_apl + v_saldo;
    end loop;
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'aplicado', v_apl, 'a_favor', _libre_pago_proveedor(v_id));
end $$;

-- Asiento del pago a proveedor: Dr. CxP / Cr. caja o banco; al anularlo, se reversa.
create or replace function public._contabilizar_pago_proveedor() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_doc text := 'P-' || lpad(new.numero::text, 5, '0'); v_nom text;
begin
  if not _existe_asiento(new.empresa_id, 'pago_proveedor', new.id) then
    select nombre into v_nom from proveedores where id = new.proveedor_id;
    perform _asentar(new.empresa_id, _dia(new.fecha), 'Pago a proveedor ' || v_doc || coalesce(' · ' || v_nom, ''),
      'pago_proveedor', new.id, 'registro', v_doc,
      jsonb_build_array(_l(_cc(new.empresa_id, 'cxp'), new.monto, 0, coalesce(v_nom, 'Proveedor')),
                        _l(_cc_cuenta(new.cuenta_id), 0, new.monto, new.metodo || coalesce(' · ' || new.referencia, ''))));
  end if;
  if new.anulado then
    perform _revertir(new.empresa_id, 'pago_proveedor', new.id, _dia(coalesce(new.anulado_en, now())), 'Anulación del pago ' || v_doc);
  end if;
  return null;
end $$;

-- ── 2. Liquidación aduanal ───────────────────────────────────────────────────
create table public.entradas_liquidacion (
  entrada_id      bigint primary key references public.entradas(id),
  empresa_id      bigint not null references public.empresas(id),
  bl              text,
  naviera         text,
  contenedores    text,
  dua             text,                                -- declaración única aduanera
  valor_fob       numeric(14,2) not null default 0 check (valor_fob >= 0),        -- RD$ declarado a la DGA
  seguro          numeric(14,2) not null default 0 check (seguro >= 0),
  flete           numeric(14,2) not null default 0 check (flete >= 0),
  otros_impuestos numeric(14,2) not null default 0 check (otros_impuestos >= 0),  -- entra en el CIF
  gravamen        numeric(14,2) not null default 0 check (gravamen >= 0),
  selectivo       numeric(14,2) not null default 0 check (selectivo >= 0),
  itbis_aduana    numeric(14,2) not null default 0 check (itbis_aduana >= 0),
  recargo         numeric(14,2) not null default 0 check (recargo >= 0),
  otros_aduana    numeric(14,2) not null default 0 check (otros_aduana >= 0),
  acarreo         numeric(14,2) not null default 0 check (acarreo >= 0),
  almacenaje      numeric(14,2) not null default 0 check (almacenaje >= 0),
  gestion         numeric(14,2) not null default 0 check (gestion >= 0),
  courier         numeric(14,2) not null default 0 check (courier >= 0),
  otros_locales   numeric(14,2) not null default 0 check (otros_locales >= 0),
  itbis_locales   numeric(14,2) not null default 0 check (itbis_locales >= 0),
  mercancia       numeric(14,2),                       -- RD$ del proveedor al recibir (base del reparto)
  factor          numeric(12,6),                       -- 1 + gastos capitalizables ÷ mercancía
  creado_por      uuid default auth.uid(),
  creado_en       timestamptz not null default now()
);

/** Gastos que se suman al costo de la mercancía (todo menos los dos ITBIS, que son crédito fiscal). */
create function public._liq_capitalizable(l entradas_liquidacion) returns numeric
language sql immutable as $$
  select l.seguro + l.flete + l.otros_impuestos + l.gravamen + l.selectivo + l.recargo + l.otros_aduana
       + l.acarreo + l.almacenaje + l.gestion + l.courier + l.otros_locales
$$;

create view public.vista_liquidaciones with (security_invoker = true) as
select l.*,
       l.valor_fob + l.seguro + l.flete + l.otros_impuestos as cif,
       l.seguro + l.flete + l.gravamen + l.selectivo + l.itbis_aduana + l.recargo + l.otros_aduana + l.otros_impuestos as total_aduana,
       l.acarreo + l.almacenaje + l.gestion + l.courier + l.otros_locales + l.itbis_locales as total_locales,
       _liq_capitalizable(l) as capitalizable,
       l.itbis_aduana + l.itbis_locales as itbis
  from entradas_liquidacion l;

-- Cuentas de los pasivos de importación: se crean solas bajo «Cuentas por pagar» la primera vez.
create function public._cc_importacion(p_emp bigint, p_clave text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  select id into v from cuentas_contables where empresa_id = p_emp and clave_sistema = p_clave;
  if v is null then
    v := _cuenta_hija((select padre_id from cuentas_contables where id = _cc(p_emp, 'cxp')),
           case p_clave when 'aduana_por_pagar' then 'Impuestos aduanales por pagar'
                        when 'fletes_por_pagar' then 'Fletes de importación por pagar'
                        else 'Gastos de importación por pagar' end, p_clave);
  end if;
  return v;
end $$;

-- Pagar esos pasivos con «Registrar gasto»: la categoría lleva a su cuenta (no es gasto del período).
create or replace function public._cc_gasto(p_emp bigint, p_categoria text) returns bigint
language plpgsql security definer set search_path = public as $$
declare k text := 'gasto:' || coalesce(clave(p_categoria), 'OTROS'); v bigint;
begin
  if k = 'gasto:' || clave('Compras de mercancía') then return _cc(p_emp, 'cxp'); end if;   -- pago a proveedores
  if k = 'gasto:' || clave('Pago de impuestos aduanales') then return _cc_importacion(p_emp, 'aduana_por_pagar'); end if;
  if k = 'gasto:' || clave('Pago de flete de importación') then return _cc_importacion(p_emp, 'fletes_por_pagar'); end if;
  if k = 'gasto:' || clave('Pago de gastos de importación') then return _cc_importacion(p_emp, 'gastos_importacion_por_pagar'); end if;
  select id into v from cuentas_contables where empresa_id = p_emp and clave_sistema = k;
  if v is null then v := _cuenta_hija(_cc(p_emp, 'grupo_gastos'), p_categoria, k); end if;
  return v;
end $$;

/** Categorías de gasto que pagan una deuda ya asentada: su ITBIS no se separa otra vez. */
create function public._gasto_paga_deuda(p_categoria text) returns boolean
language sql immutable as $$
  select p_categoria in ('Compras de mercancía', 'Pago de impuestos aduanales', 'Pago de flete de importación', 'Pago de gastos de importación')
$$;

-- ── 3. Recibir con liquidación ───────────────────────────────────────────────
/**
 * Da entrada a la orden (ordenada o borrador): p_lineas = [{linea_id, cantidad?, margen?, precio?}].
 * p_liquidacion (opcional) = datos del BL y montos de la liquidación aduanal (RD$), y para compras locales
 * { ncf, itbis_proveedor } de la factura del proveedor.
 * Costo RD$ = precio del proveedor × tasa × factor de gastos. Lo que no llegó vuelve al backorder.
 */
drop function public.ordenada_recibir(bigint, numeric, jsonb);
create function public.ordenada_recibir(p_orden bigint, p_tasa numeric, p_lineas jsonb default '[]', p_liquidacion jsonb default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); v_admin boolean := es_admin(); v entradas%rowtype; v_modo text; v_tasa numeric;
  ln record; x jsonb; v_cant int; v_costo numeric; v_margen numeric; v_precio numeric; v_faltan int := 0;
  v_base numeric; v_factor numeric := 1; liq entradas_liquidacion%rowtype; k text; v_num numeric; v_ncf text;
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
  if p_liquidacion is not null and jsonb_typeof(p_liquidacion) <> 'object' then raise exception 'Liquidación no válida'; end if;
  select margen_modo into v_modo from empresas where id = v_emp;

  -- Mercancía en RD$ de lo que llega (base del reparto de los gastos).
  select coalesce(sum(coalesce(nullif(x.value ->> 'cantidad', '')::int, l.cantidad)
                      * round(coalesce(c.costo_moneda, c.costo_unitario) * v_tasa, 2)), 0)
    into v_base
    from entradas_lineas l left join entradas_costos c on c.linea_id = l.id
    left join lateral (select e.value from jsonb_array_elements(coalesce(p_lineas, '[]')) e
                        where (e.value ->> 'linea_id')::bigint = l.id limit 1) x on true
   where l.entrada_id = p_orden;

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
    if _liq_capitalizable(liq) > 0 then
      if v_base <= 0 then raise exception 'Sin mercancía no se pueden repartir los gastos de importación'; end if;
      v_factor := 1 + _liq_capitalizable(liq) / v_base;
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

    v_costo := round(ln.costo_prov * v_tasa * v_factor, 2);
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
    values (ln.id, v_emp, case when v.moneda = 'USD' then ln.costo_prov end, v_costo, round(ln.costo_prov * v_tasa, 2), v_margen)
    on conflict (linea_id) do update set costo_unitario = excluded.costo_unitario, margen = excluded.margen,
                                         costo_proveedor = excluded.costo_proveedor,
                                         costo_moneda = coalesce(entradas_costos.costo_moneda, excluded.costo_moneda);
  end loop;

  if not exists (select 1 from entradas_lineas where entrada_id = p_orden) then
    raise exception 'No llegó nada: si no viene, anule la orden';
  end if;
  update entradas set tasa = case when v.moneda = 'USD' then v_tasa end, estado = 'borrador' where id = p_orden;
  perform orden_enviar(p_orden);
  return jsonb_build_object('numero', v.numero, 'faltan', v_faltan, 'factor', round(v_factor, 6),
                            'unidades', (select sum(cantidad) from entradas_lineas where entrada_id = p_orden));
end $$;

-- ── 4. Contabilidad: gasto (0024) y compra con ITBIS y liquidación ───────────
create or replace function public._contabilizar(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  g gastos%rowtype; e entradas%rowtype; l entradas_liquidacion%rowtype; v_doc text; v_itbis numeric; c record; v_nom text;
  v_prov numeric; v_aduana numeric; v_fletes numeric; v_locales numeric; v_inv numeric;
begin
  if p_origen = 'gasto' then
    select * into g from gastos where id = p_id;
    if not found then return; end if;
    v_doc := _doc('G', g.numero);
    v_itbis := case when _gasto_paga_deuda(g.categoria) then 0 else coalesce(g.itbis, 0) end;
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

  elsif p_origen = 'compra' then
    select * into e from entradas where id = p_id;
    if not found then return; end if;
    v_doc := _doc('OC', e.numero);
    if e.estado = 'costeada' and not _existe_asiento(e.empresa_id, 'compra', e.id) then
      select * into l from entradas_liquidacion where entrada_id = e.id;
      select nombre into v_nom from proveedores where id = e.proveedor_id;
      v_prov    := _monto_entrada(e.id);                         -- incluye el ITBIS del proveedor
      v_aduana  := coalesce(l.gravamen + l.selectivo + l.recargo + l.otros_aduana + l.otros_impuestos + l.itbis_aduana, 0);
      v_fletes  := coalesce(l.flete + l.seguro, 0);
      v_locales := coalesce(l.acarreo + l.almacenaje + l.gestion + l.courier + l.otros_locales + l.itbis_locales, 0);
      v_itbis   := coalesce(e.itbis, 0) + coalesce(l.itbis_aduana + l.itbis_locales, 0);
      v_inv     := v_prov + v_aduana + v_fletes + v_locales - v_itbis;
      perform _asentar(e.empresa_id, _dia(coalesce(e.enviada_en, e.costeada_en, e.creado_en)),
        'Compra ' || v_doc || coalesce(' · ' || v_nom, '') || coalesce(' · doc. ' || e.documento, '') || coalesce(' · BL ' || l.bl, ''),
        'compra', e.id, 'registro', v_doc,
        jsonb_build_array(
          _l(_cc(e.empresa_id, 'inventario'), v_inv, 0, 'Entrada al inventario'),
          _l(_cc(e.empresa_id, 'itbis_compras'), v_itbis, 0, 'ITBIS' || coalesce(' · DUA ' || l.dua, '') || coalesce(' · ' || e.ncf, '')),
          _l(_cc(e.empresa_id, 'cxp'), 0, v_prov, coalesce(v_nom, 'Proveedor')),
          case when v_aduana > 0 then _l(_cc_importacion(e.empresa_id, 'aduana_por_pagar'), 0, v_aduana, 'Gravamen, ITBIS y otros de aduana') end,
          case when v_fletes > 0 then _l(_cc_importacion(e.empresa_id, 'fletes_por_pagar'), 0, v_fletes, 'Flete y seguro') end,
          case when v_locales > 0 then _l(_cc_importacion(e.empresa_id, 'gastos_importacion_por_pagar'), 0, v_locales, 'Acarreo, almacenaje, gestión, courier') end));
    elsif e.estado = 'anulada' then
      perform _revertir(e.empresa_id, 'compra', e.id, _dia(coalesce(e.anulada_en, now())), 'Anulación de la compra ' || v_doc);
      for c in select id from fiscal_606_cambios where origen = 'compra' and doc_id = e.id order by id loop
        perform _revertir(e.empresa_id, 'compra_itbis', c.id, _dia(coalesce(e.anulada_en, now())), 'Anulación de la compra ' || v_doc || ' (corrección del ITBIS)');
      end loop;
    end if;

  else
    perform _contabilizar_0012(p_origen, p_id);
  end if;
end $$;

-- ── 5. 606: la compra declara lo del proveedor; la importación no lleva NCF (va con la DUA) ──
create or replace function public._filas_606(p_emp bigint, p_desde date, p_hasta date) returns table (fila jsonb)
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
           e.tipo_gasto as tipo, e.itbis, (e.moneda = 'USD' or pr.origen = 'importado') as importada,
           _monto_entrada(e.id) - coalesce(e.itbis, 0) as costo,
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
           g.tipo not in ('04', '09', '10') as es_servicio, false as importada
      from g
    union all
    select 'compra', c.id, c.numero, c.nombre, c.rnc, c.ncf, c.tipo, c.fcomp,
           case when c.pagado >= c.costo + c.itbis and c.ultimo_pago is not null
                then (c.ultimo_pago at time zone 'America/Santo_Domingo')::date end,
           c.costo, c.itbis,
           case when c.pagado < c.costo + c.itbis or c.metodo is null then '04'
                when c.metodo = 'efectivo' then '01' when c.metodo = 'tarjeta' then '03' when c.metodo = 'otro' then '07' else '02' end,
           case when c.importada then 'Importación' else 'Orden de compra' end, c.tipo not in ('04', '09', '10'), c.importada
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
             when t.importada and t.ncf is null then 'Importación: sin NCF (el ITBIS de aduana va con la DUA)'
             when t.ncf is null then 'Sin NCF'
             when t.rnc is null and left(t.ncf, 3) not in ('B13', 'E43') then 'Falta el RNC del suplidor'
             when t.rnc is not null and length(t.rnc) not in (9, 11) then 'RNC no válido'
           end)
    from todas t
   order by t.fcomp, t.origen, t.numero
$$;

-- ── 6. RLS y privilegios ─────────────────────────────────────────────────────
alter table public.entradas_liquidacion enable row level security;
create policy liq_sel on public.entradas_liquidacion for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('costos'));

revoke all on public.entradas_liquidacion, public.vista_liquidaciones from anon, authenticated;
grant select on public.entradas_liquidacion, public.vista_liquidaciones, public.vista_cxp to authenticated;

revoke all on function public._monto_entrada(bigint), public._liq_capitalizable(entradas_liquidacion),
  public._cc_importacion(bigint, text), public._gasto_paga_deuda(text), public._contabilizar(text, bigint),
  public.ordenada_recibir(bigint, numeric, jsonb, jsonb), public._filas_606(bigint, date, date)
  from public, anon, authenticated;
grant execute on function public.ordenada_recibir(bigint, numeric, jsonb, jsonb), public._liq_capitalizable(entradas_liquidacion),
  public._monto_entrada(bigint) to authenticated;
