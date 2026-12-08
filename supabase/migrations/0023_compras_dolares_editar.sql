-- ════════════════════════════════════════════════════════════════════════════
-- 0023 · Compras en dólares y corregir errores (pedido del 7-dic-2026)
--
--   - La orden de compra de un proveedor en dólares se arma en US$ (entradas.moneda, entradas_costos.costo_moneda);
--     el costo en pesos y el precio de venta se ponen al darle entrada, con la TASA de ese momento
--     (ordenada_recibir sirve ahora para la ordenada y para el borrador).
--   - Corregir errores: precio de una respuesta de cotización (cotizacion_respuesta_cambiar); la ordenada
--     (cantidades, precios, factura, llegada, notas: ordenada_editar); la orden recibida solo factura y notas
--     (lo demás ya movió inventario y contabilidad: se corrige con un ajuste o con el costo de la pieza).
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Borrador en la moneda del proveedor ──────────────────────────────────
create or replace function public.orden_guardar(p_orden bigint, p_proveedor bigint, p_documento text, p_notas text, p_lineas jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos');
  v_id bigint := p_orden; v_num int; v_modo text; v_moneda text := 'DOP'; r record; v_linea bigint;
begin
  if v_emp is null or not tengo_permiso('entradas') then raise exception 'No tiene permiso para órdenes de compra'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  if p_proveedor is not null then
    select moneda into v_moneda from proveedores where id = p_proveedor and empresa_id = v_emp;
    if not found then raise exception 'Proveedor no válido'; end if;
  end if;
  if not v_costos and exists (select 1 from jsonb_array_elements(p_lineas) e
                               where coalesce(e ->> 'costo', e ->> 'precio', e ->> 'margen') is not null) then
    raise exception 'No tiene permiso para poner costos y precios';
  end if;
  select margen_modo into v_modo from empresas where id = v_emp;

  drop table if exists _ant;
  create temp table _ant on commit drop as
  select l.pieza_id, l.precio_nuevo, c.costo_unitario, c.costo_moneda, c.margen
    from entradas_lineas l left join entradas_costos c on c.linea_id = l.id
   where l.entrada_id = v_id;

  if v_id is null then
    v_num := _siguiente(v_emp, 'entrada');
    insert into entradas (empresa_id, numero, proveedor_id, documento, notas, estado, moneda)
    values (v_emp, v_num, p_proveedor, nullif(btrim(p_documento), ''), nullif(btrim(p_notas), ''), 'borrador', v_moneda)
    returning id into v_id;
  else
    select numero into v_num from entradas where id = v_id and empresa_id = v_emp and estado = 'borrador' for update;
    if not found then raise exception 'La orden no existe o ya se envió al inventario'; end if;
    update entradas set proveedor_id = p_proveedor, documento = nullif(btrim(p_documento), ''),
                        notas = nullif(btrim(p_notas), ''), moneda = v_moneda where id = v_id;
    delete from entradas_costos where linea_id in (select id from entradas_lineas where entrada_id = v_id);
    delete from entradas_lineas where entrada_id = v_id;
  end if;

  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad,
           max((e ->> 'costo')::numeric) as costo, max((e ->> 'margen')::numeric) as margen,
           max((e ->> 'precio')::numeric) as precio
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    if r.pieza_id is null or not exists (select 1 from piezas where id = r.pieza_id and empresa_id = v_emp) then
      raise exception 'Una de las piezas no existe en el inventario';
    end if;
    if r.cantidad is null or r.cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
    if r.costo < 0 or r.precio < 0 or r.margen < 0 then raise exception 'Costo, margen y precio no pueden ser negativos'; end if;
    if v_modo = 'precio' and r.margen >= 100 then raise exception 'Con margen sobre el precio, el margen debe ser menor que 100'; end if;
    if not v_costos then        -- conserva lo que ya había puesto quien tiene el permiso
      select case when v_moneda = 'USD' then costo_moneda else costo_unitario end, margen, precio_nuevo
        into r.costo, r.margen, r.precio from _ant where pieza_id = r.pieza_id;
    end if;
    if v_moneda = 'USD' then
      -- En dólares: el costo en pesos y el precio salen al darle entrada, con la tasa del momento.
      insert into entradas_lineas (entrada_id, empresa_id, pieza_id, cantidad, precio_nuevo)
      values (v_id, v_emp, r.pieza_id, r.cantidad, null) returning id into v_linea;
      if r.costo is not null or r.margen is not null then
        insert into entradas_costos (linea_id, empresa_id, costo_moneda, margen)
        values (v_linea, v_emp, round(r.costo, 2), r.margen);
      end if;
    else
      r.precio := coalesce(r.precio, _precio_de(r.costo, r.margen, v_modo));
      r.margen := coalesce(r.margen, _margen_de(r.costo, r.precio, v_modo));
      insert into entradas_lineas (entrada_id, empresa_id, pieza_id, cantidad, precio_nuevo)
      values (v_id, v_emp, r.pieza_id, r.cantidad, r.precio) returning id into v_linea;
      if r.costo is not null then
        insert into entradas_costos (linea_id, empresa_id, costo_unitario, margen)
        values (v_linea, v_emp, r.costo, r.margen);
      end if;
    end if;
  end loop;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'moneda', v_moneda);
end $$;

-- ── 2. Dar entrada (ordenada o borrador) con la tasa del momento ────────────
drop function public.ordenada_para_recibir(bigint);
create function public.ordenada_para_recibir(p_orden bigint) returns table (
  linea_id bigint, pieza_id bigint, referencia text, nombre text, cantidad int, costo_moneda numeric,
  costo_anterior numeric, margen_anterior numeric, precio_actual numeric, existencia int, margen_linea numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso();
begin
  if not exists (select 1 from entradas where id = p_orden and empresa_id = v_emp and estado in ('ordenada', 'borrador')) then
    raise exception 'La orden no existe o ya se recibió';
  end if;
  return query
  select l.id, p.id, p.referencia, p.nombre, l.cantidad, coalesce(c.costo_moneda, c.costo_unitario), pc.costo, pc.margen, p.precio,
         p.existencia, c.margen
    from entradas_lineas l
    join piezas p on p.id = l.pieza_id
    left join entradas_costos c on c.linea_id = l.id
    left join piezas_costos pc on pc.pieza_id = p.id
   where l.entrada_id = p_orden
   order by l.id;
end $$;

/**
 * Da entrada a la orden (ordenada o borrador): p_lineas = [{linea_id, cantidad?, margen?, precio?}].
 * Costo RD$ = costo del proveedor × tasa (en pesos, tasa 1). Margen: el que ponga el admin, el de la línea
 * (borrador) o el último de la pieza. Lo que no llegó de una ordenada vuelve al backorder.
 */
create or replace function public.ordenada_recibir(p_orden bigint, p_tasa numeric, p_lineas jsonb default '[]') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); v_admin boolean := es_admin(); v entradas%rowtype; v_modo text; v_tasa numeric;
  ln record; x jsonb; v_cant int; v_costo numeric; v_margen numeric; v_precio numeric; v_faltan int := 0;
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
  select margen_modo into v_modo from empresas where id = v_emp;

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

    v_costo := round(ln.costo_prov * v_tasa, 2);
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
    insert into entradas_costos (linea_id, empresa_id, costo_moneda, costo_unitario, margen)
    values (ln.id, v_emp, case when v.moneda = 'USD' then ln.costo_prov end, v_costo, v_margen)
    on conflict (linea_id) do update set costo_unitario = excluded.costo_unitario, margen = excluded.margen,
                                         costo_moneda = coalesce(entradas_costos.costo_moneda, excluded.costo_moneda);
  end loop;

  if not exists (select 1 from entradas_lineas where entrada_id = p_orden) then
    raise exception 'No llegó nada: si no viene, anule la orden';
  end if;
  -- Entra al inventario por el mismo camino que toda orden de compra (kardex, costo, margen, precio, asiento).
  update entradas set tasa = case when v.moneda = 'USD' then v_tasa end, estado = 'borrador' where id = p_orden;
  perform orden_enviar(p_orden);
  return jsonb_build_object('numero', v.numero, 'faltan', v_faltan,
                            'unidades', (select sum(cantidad) from entradas_lineas where entrada_id = p_orden));
end $$;

-- ── 3. Corregir errores ─────────────────────────────────────────────────────
/**
 * Corrige una orden: ordenada (factura, llegada, notas y [{linea_id, cantidad, precio}]: precio del proveedor;
 * cantidad 0 = no viene; lo que cambia vuelve o sale del backorder) o recibida (solo factura y notas).
 */
create function public.ordenada_editar(p_orden bigint, p_documento text, p_llegada date, p_notas text, p_lineas jsonb default null)
returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); v entradas%rowtype; e jsonb; l entradas_lineas%rowtype; v_cant int; v_precio numeric;
        v_bo backorder_lineas%rowtype;
begin
  select * into v from entradas where id = p_orden and empresa_id = v_emp for update;
  if not found then raise exception 'La orden no existe'; end if;
  if v.estado not in ('ordenada', 'costeada') then raise exception 'Esta orden no se corrige aquí'; end if;
  if v.estado = 'ordenada' and nullif(btrim(p_documento), '') is null then
    raise exception 'Escriba el número de la factura o packing list del proveedor';
  end if;
  update entradas set documento = nullif(btrim(p_documento), ''), notas = nullif(btrim(p_notas), ''),
                      llegada = case when v.estado = 'ordenada' then p_llegada else llegada end
   where id = p_orden;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then return; end if;
  if v.estado = 'costeada' then
    raise exception 'La orden ya entró al inventario: cantidades con un ajuste de inventario, costo y precio en la ficha de la pieza';
  end if;

  for e in select * from jsonb_array_elements(p_lineas) loop
    select * into l from entradas_lineas where id = (e ->> 'linea_id')::bigint and entrada_id = p_orden for update;
    if not found then raise exception 'Una de las piezas no está en esta orden'; end if;
    v_cant := coalesce(nullif(e ->> 'cantidad', '')::int, l.cantidad);
    v_precio := nullif(e ->> 'precio', '')::numeric;
    if v_cant < 0 or v_precio < 0 then raise exception 'Cantidad y precio no pueden ser negativos'; end if;
    if v_cant <> l.cantidad and l.backorder_linea_id is not null then
      select * into v_bo from backorder_lineas where id = l.backorder_linea_id for update;
      if v_bo.despachada + (v_cant - l.cantidad) > v_bo.cantidad then
        raise exception 'En el backorder solo quedan % pendientes de %: aumente allí la cantidad primero',
          v_bo.cantidad - v_bo.despachada, (select referencia from piezas where id = l.pieza_id);
      end if;
      update backorder_lineas set despachada = despachada + (v_cant - l.cantidad) where id = l.backorder_linea_id;
    end if;
    if v_cant = 0 then
      delete from entradas_costos where linea_id = l.id;
      delete from entradas_lineas where id = l.id;
      continue;
    end if;
    update entradas_lineas set cantidad = v_cant where id = l.id;
    if v_precio is not null then
      insert into entradas_costos (linea_id, empresa_id, costo_moneda, costo_unitario)
      values (l.id, v_emp, round(v_precio, 2), case when v.moneda = 'DOP' then round(v_precio, 2) end)
      on conflict (linea_id) do update set costo_moneda = excluded.costo_moneda, costo_unitario = excluded.costo_unitario;
    end if;
  end loop;
  if not exists (select 1 from entradas_lineas where entrada_id = p_orden) then
    raise exception 'La orden quedaría sin piezas: anúlela';
  end if;
end $$;

/** Corrige (o borra, con precio vacío) el precio que dio un proveedor en una cotización abierta. */
create function public.cotizacion_respuesta_cambiar(p_linea bigint, p_proveedor bigint, p_precio numeric) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); l cotizacion_lineas%rowtype; v_estado text; v_moneda text;
begin
  select * into l from cotizacion_lineas where id = p_linea and empresa_id = v_emp for update;
  if not found then raise exception 'La pieza no está en la cotización'; end if;
  select estado into v_estado from cotizaciones where id = l.cotizacion_id;
  if v_estado <> 'abierta' then raise exception 'La cotización está cerrada'; end if;
  if l.backorder_linea_id is not null then raise exception 'Esta pieza ya se envió al backorder: corríjala allí'; end if;
  select moneda into v_moneda from proveedores where id = p_proveedor and empresa_id = v_emp;
  if not found then raise exception 'El proveedor no existe'; end if;
  if p_precio is null then
    delete from cotizacion_respuestas where linea_id = p_linea and proveedor_id = p_proveedor;
    return;
  end if;
  if p_precio < 0 then raise exception 'El precio no puede ser negativo'; end if;
  insert into cotizacion_respuestas (cotizacion_id, empresa_id, proveedor_id, linea_id, precio, moneda)
  values (l.cotizacion_id, v_emp, p_proveedor, p_linea, round(p_precio, 2), v_moneda)
  on conflict (linea_id, proveedor_id) do update set precio = excluded.precio, cargado_por = auth.uid(), cargado_en = now();
end $$;

-- ── 4. Cambiar la moneda del proveedor pasa a lo que tiene abierto ──────────
/** Si un proveedor pasa de pesos a dólares (o al revés), lo que aún no ha entrado al inventario cambia con él:
    respuestas de cotizaciones abiertas, su backorder abierto y sus órdenes en borrador u ordenadas. */
create function public._proveedor_moneda_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update cotizacion_respuestas r set moneda = new.moneda
    from cotizaciones c where c.id = r.cotizacion_id and c.estado = 'abierta' and r.proveedor_id = new.id;
  update backorders set moneda = new.moneda where proveedor_id = new.id and estado = 'abierto';
  update entradas_costos c set costo_unitario = case when new.moneda = 'USD' then null else coalesce(c.costo_moneda, c.costo_unitario) end,
                               costo_moneda = coalesce(c.costo_moneda, c.costo_unitario)
    from entradas_lineas l join entradas e on e.id = l.entrada_id
   where c.linea_id = l.id and e.proveedor_id = new.id and e.estado in ('borrador', 'ordenada');
  update entradas_lineas l set precio_nuevo = null
    from entradas e where e.id = l.entrada_id and e.proveedor_id = new.id and e.estado = 'borrador' and new.moneda = 'USD';
  update entradas set moneda = new.moneda where proveedor_id = new.id and estado in ('borrador', 'ordenada');
  return new;
end $$;
create trigger proveedores_moneda after update of moneda on public.proveedores
  for each row when (old.moneda is distinct from new.moneda) execute function public._proveedor_moneda_trg();
revoke all on function public._proveedor_moneda_trg() from public, anon, authenticated;

-- ── 5. Seguridad ─────────────────────────────────────────────────────────────
revoke all on function public.ordenada_para_recibir(bigint), public.ordenada_editar(bigint, text, date, text, jsonb),
                       public.cotizacion_respuesta_cambiar(bigint, bigint, numeric) from public, anon;
grant execute on function public.ordenada_para_recibir(bigint), public.ordenada_editar(bigint, text, date, text, jsonb),
                          public.cotizacion_respuesta_cambiar(bigint, bigint, numeric) to authenticated;
