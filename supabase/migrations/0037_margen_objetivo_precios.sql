-- ════════════════════════════════════════════════════════════════════════════
-- 0037 · Margen objetivo y precios que siguen al costo (pedido del 9-dic-2026)
--   En Expherto el precio quedaba fijo cuando subía el flete (US$ 2,000 → 8,800) y el margen se iba
--   comiendo sin aviso. Aquí:
--   · piezas_costos.margen es el MARGEN OBJETIVO de la pieza; el margen REAL sale de precio contra el
--     último costo (lo que cuesta reponerla hoy).
--   · margenes_revisar(): piezas «por debajo de su margen» (bajo) y «podrían bajar» (alto), con el
--     precio sugerido. margenes_resumen(): conteo y ganancia que falta, para el aviso del inicio.
--   · precios_ajustar(piezas, motivo): SOLO el admin pone el precio sugerido; bitácora precios_ajustes.
--   · ordenada_recibir: si el costo BAJA, el precio NO baja solo (queda el de hoy y la pieza sale en
--     «Podrían bajar»); si sube, sube con el margen objetivo. Margen o precio escrito por el admin se respeta.
--   · gastos_importacion_historial(): % de gastos de cada contenedor recibido, para comparar y simular.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Recibir: el precio no baja solo ───────────────────────────────────────
create or replace function public.ordenada_recibir(p_orden bigint, p_tasa numeric, p_lineas jsonb default '[]', p_liquidacion jsonb default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); v_admin boolean := es_admin(); v entradas%rowtype; v_modo text; v_tasa numeric;
  ln record; x jsonb; v_cant int; v_costo numeric; v_margen numeric; v_precio numeric; v_faltan int := 0;
  v_base numeric; v_factor numeric := 1; v_local boolean; v_desc numeric; v_dias int; v_ffac date; v_fac text; v_bruto numeric; liq entradas_liquidacion%rowtype; k text; v_num numeric; v_ncf text; v_fijo boolean;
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
    if coalesce(p_liquidacion ->> 'itbis_pct', '') not in ('0', '16', '18') then
      raise exception 'Elija el ITBIS de la factura: 18 %%, 16 %% o exento';
    end if;
    if upper(regexp_replace(p_liquidacion ->> 'ncf', '\s', '', 'g')) !~ '^E\d{12}$' then
      raise exception 'El NCF debe tener 13 caracteres: E y 12 dígitos (E310000000001)';
    end if;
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
    -- ITBIS por porcentaje sobre la mercancía con descuento (lo que llega).
    if v_local then
      update entradas set itbis_pct = (p_liquidacion ->> 'itbis_pct')::numeric,
                          itbis = round(v_base * (p_liquidacion ->> 'itbis_pct')::numeric / 100, 2)
       where id = p_orden;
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
                   c.margen as margen_linea, pc.margen as margen_ant, p.referencia, p.precio as precio_hoy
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
      v_fijo := v_margen is not null;                  -- el admin escribió el margen: se respeta aunque baje
      v_margen := coalesce(v_margen, ln.margen_linea, ln.margen_ant);
      v_precio := _precio_de(v_costo, v_margen, v_modo);
      -- 0037: si el costo baja, el precio NO baja solo. Queda el de hoy y la pieza sale en «Podrían bajar»
      -- (margen real por encima del objetivo). El margen guardado sigue siendo el objetivo.
      if not v_fijo and v_precio is not null and coalesce(ln.precio_hoy, 0) > v_precio then v_precio := ln.precio_hoy; end if;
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


-- ── 2. Margen objetivo contra margen real ────────────────────────────────────
/**
 * Piezas cuyo margen real (precio de hoy contra el último costo) se aparta del objetivo más de
 * p_tolerancia puntos. estado: 'bajo' (por debajo de su margen: subir) o 'alto' (podría bajar).
 * Precio en cero o sin precio cuenta como 'bajo'. Solo piezas activas con costo y margen.
 */
create function public.margenes_revisar(p_tolerancia numeric default 1)
returns table (pieza_id bigint, referencia text, nombre text, marca text, existencia int, costo numeric,
               margen numeric, precio numeric, margen_real numeric, precio_sugerido numeric, diferencia numeric,
               estado text, costo_en timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_modo text; v_tol numeric := greatest(coalesce(p_tolerancia, 1), 0);
begin
  if v_emp is null or not tengo_permiso('costos') then raise exception 'Necesita el permiso de costos'; end if;
  select margen_modo into v_modo from empresas where id = v_emp;
  return query
  with b as (
    select p.id, p.referencia, p.nombre, coalesce(ma.codigo, ma.nombre) as marca, p.existencia, pc.costo, pc.margen,
           p.precio, _margen_de(pc.costo, p.precio, v_modo) as real, _precio_de(pc.costo, pc.margen, v_modo) as sug,
           pc.actualizado_en
      from piezas p
      join piezas_costos pc on pc.pieza_id = p.id
      left join marcas ma on ma.id = p.marca_id
     where p.empresa_id = v_emp and p.activa and pc.costo > 0 and pc.margen is not null
  ), e as (
    select b.*, case when coalesce(b.precio, 0) <= 0 or b.real < b.margen - v_tol then 'bajo'
                     when b.real > b.margen + v_tol then 'alto' end as est
      from b where b.sug is not null
  )
  select e.id, e.referencia, e.nombre, e.marca, e.existencia, e.costo, e.margen, coalesce(e.precio, 0), e.real, e.sug,
         round(e.sug - coalesce(e.precio, 0), 2), e.est, e.actualizado_en
    from e where e.est is not null
   order by e.est, greatest(e.existencia, 0) * abs(e.sug - coalesce(e.precio, 0)) desc, e.referencia;
end $$;

/** Para el aviso del inicio: cuántas piezas están por debajo de su margen y cuánto se deja de ganar
    con la existencia que hay (existencia × (precio sugerido − precio de hoy)). */
create function public.margenes_resumen(p_tolerancia numeric default 1) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'bajo', count(*) filter (where estado = 'bajo'),
    'bajo_con_existencia', count(*) filter (where estado = 'bajo' and existencia > 0),
    'falta', coalesce(round(sum(greatest(existencia, 0) * diferencia) filter (where estado = 'bajo'), 2), 0),
    'alto', count(*) filter (where estado = 'alto'))
  from margenes_revisar(p_tolerancia)
$$;

-- ── 3. Ajuste de precios (solo el admin) con bitácora ───────────────────────
create table public.precios_ajustes (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null default public.mi_empresa() references public.empresas(id),
  motivo     text not null check (btrim(motivo) <> ''),
  piezas     int not null default 0,
  subieron   int not null default 0,
  bajaron    int not null default 0,
  creado_por uuid default auth.uid(),
  creado_en  timestamptz not null default now()
);
create table public.precios_ajustes_lineas (
  id              bigint generated always as identity primary key,
  ajuste_id       bigint not null references public.precios_ajustes(id) on delete cascade,
  empresa_id      bigint not null references public.empresas(id),
  pieza_id        bigint not null references public.piezas(id),
  precio_anterior numeric(12,2),
  precio_nuevo    numeric(12,2) not null,
  costo           numeric(12,2),
  margen          numeric(6,2)
);
create index on public.precios_ajustes (empresa_id, creado_en desc);
create index on public.precios_ajustes_lineas (ajuste_id);
create index on public.precios_ajustes_lineas (pieza_id);

/**
 * Pone a cada pieza el precio sugerido (último costo + su margen objetivo). SOLO el admin.
 * Sirve para subir (por debajo de su margen) y para bajar (podrían bajar). Motivo obligatorio.
 * Las que ya están en su precio o no tienen costo/margen se saltan. Devuelve {id, piezas, subieron, bajaron}.
 */
create function public.precios_ajustar(p_piezas bigint[], p_motivo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_modo text; v_id bigint; r record; v_n int := 0; v_sub int := 0; v_baj int := 0;
begin
  if v_emp is null or not es_admin() then raise exception 'Solo el administrador ajusta los precios'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo del ajuste de precios'; end if;
  if p_piezas is null or cardinality(p_piezas) = 0 then raise exception 'Elija las piezas a ajustar'; end if;
  select margen_modo into v_modo from empresas where id = v_emp;
  insert into precios_ajustes (empresa_id, motivo) values (v_emp, btrim(p_motivo)) returning id into v_id;
  for r in
    select p.id, p.precio, pc.costo, pc.margen, _precio_de(pc.costo, pc.margen, v_modo) as nuevo
      from piezas p join piezas_costos pc on pc.pieza_id = p.id
     where p.empresa_id = v_emp and p.id = any(p_piezas)
     order by p.id for update of p
  loop
    continue when r.nuevo is null or r.nuevo <= 0 or r.nuevo = coalesce(r.precio, 0);
    perform set_config('inv.rpc', '1', true);
    update piezas set precio = r.nuevo where id = r.id;
    perform set_config('inv.rpc', '0', true);
    insert into precios_ajustes_lineas (ajuste_id, empresa_id, pieza_id, precio_anterior, precio_nuevo, costo, margen)
    values (v_id, v_emp, r.id, r.precio, r.nuevo, r.costo, r.margen);
    v_n := v_n + 1;
    if r.nuevo > coalesce(r.precio, 0) then v_sub := v_sub + 1; else v_baj := v_baj + 1; end if;
  end loop;
  if v_n = 0 then raise exception 'Ninguna de las piezas elegidas necesita cambio de precio'; end if;
  update precios_ajustes set piezas = v_n, subieron = v_sub, bajaron = v_baj where id = v_id;
  return jsonb_build_object('id', v_id, 'piezas', v_n, 'subieron', v_sub, 'bajaron', v_baj);
end $$;

create view public.vista_precios_ajustes with (security_invoker = true) as
select a.*, u.nombre as creado_nombre
  from precios_ajustes a left join usuarios u on u.user_id = a.creado_por;

create view public.vista_precios_ajustes_lineas with (security_invoker = true) as
select l.*, p.referencia, p.nombre
  from precios_ajustes_lineas l join piezas p on p.id = l.pieza_id;

-- ── 4. % de gastos de cada contenedor recibido ───────────────────────────────
/** Últimas compras recibidas con liquidación (más reciente primero): % de gastos = (factor − 1) × 100. */
create function public.gastos_importacion_historial(p_limite int default 10, p_excluir bigint default null)
returns table (entrada_id bigint, numero int, recibida timestamptz, proveedor text, bl text, contenedores text,
               moneda text, tasa numeric, valor_fob numeric, flete numeric, mercancia numeric, gastos numeric, pct numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso();
begin
  return query
  select e.id, e.numero, e.enviada_en, pr.nombre, l.bl, l.contenedores, e.moneda, e.tasa, l.valor_fob, l.flete,
         l.mercancia, _liq_gastos_reparto(l), round((l.factor - 1) * 100, 2)
    from entradas e
    join entradas_liquidacion l on l.entrada_id = e.id
    left join proveedores pr on pr.id = e.proveedor_id
   where e.empresa_id = v_emp and e.estado = 'costeada' and l.factor > 1
     and (p_excluir is null or e.id <> p_excluir)
   order by e.enviada_en desc nulls last, e.id desc
   limit greatest(coalesce(p_limite, 10), 1);
end $$;

-- ── 5. Seguridad ─────────────────────────────────────────────────────────────
alter table public.precios_ajustes        enable row level security;
alter table public.precios_ajustes_lineas enable row level security;
create policy pra_sel on public.precios_ajustes for select to authenticated using (empresa_id = mi_empresa());
create policy pral_sel on public.precios_ajustes_lineas for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('costos'));

revoke all on public.precios_ajustes, public.precios_ajustes_lineas, public.vista_precios_ajustes,
              public.vista_precios_ajustes_lineas from anon, authenticated;
grant select on public.precios_ajustes, public.precios_ajustes_lineas, public.vista_precios_ajustes,
                public.vista_precios_ajustes_lineas to authenticated;

revoke all on function public.margenes_revisar(numeric), public.margenes_resumen(numeric),
                       public.precios_ajustar(bigint[], text), public.gastos_importacion_historial(int, bigint)
  from public, anon;
grant execute on function public.margenes_revisar(numeric), public.margenes_resumen(numeric),
                          public.precios_ajustar(bigint[], text), public.gastos_importacion_historial(int, bigint)
  to authenticated;
