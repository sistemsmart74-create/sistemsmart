-- ════════════════════════════════════════════════════════════════════════════
-- 0022 · Compras, fase 3: recibir la ordenada
--
--   La orden «ordenada» (en camino, fase 2) se recibe cuando llega el contenedor:
--   - Costo en pesos = precio del proveedor × TASA del dólar del día (la escribe quien recibe; en pesos, tasa 1).
--   - Margen = el ÚLTIMO margen de cada pieza (piezas_costos): si el flete o el dólar cambian el costo, el margen se
--     mantiene y el precio de venta se ajusta. El ADMIN puede cambiar margen o precio de cada pieza.
--     Pieza sin margen anterior: el admin lo pone. Los avisos (margen > 100 % o < 80 %) los da la pantalla.
--   - Cantidad recibida: si llega menos de lo ordenado, lo que falta vuelve al pendiente del backorder.
--   - Entra al inventario igual que cualquier orden (orden_enviar: kardex «entrada», costo, margen, precio y
--     asiento de la compra). Queda en estado «costeada» (recibida).
--   - pieza_compras: en qué parte de compras está una pieza (a cotizar, backorder, en camino, compras).
--   - piezas_buscar: cuánto hay a cotizar, en backorder y en camino, y filtro p_compras.
-- ════════════════════════════════════════════════════════════════════════════

create index if not exists backorder_lineas_pieza on public.backorder_lineas (pieza_id);
create index if not exists entradas_lineas_pieza on public.entradas_lineas (pieza_id);
create index if not exists cotizacion_lineas_pieza on public.cotizacion_lineas (pieza_id);

-- ── 1. Lo que hace falta para recibir ───────────────────────────────────────
/** Líneas de la ordenada con el último costo, margen y precio de cada pieza (para la pantalla de recibir). */
create function public.ordenada_para_recibir(p_orden bigint) returns table (
  linea_id bigint, pieza_id bigint, referencia text, nombre text, cantidad int, costo_moneda numeric,
  costo_anterior numeric, margen_anterior numeric, precio_actual numeric, existencia int)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso();
begin
  if not exists (select 1 from entradas where id = p_orden and empresa_id = v_emp and estado = 'ordenada') then
    raise exception 'La orden no existe o no está en camino';
  end if;
  return query
  select l.id, p.id, p.referencia, p.nombre, l.cantidad, c.costo_moneda, pc.costo, pc.margen, p.precio, p.existencia
    from entradas_lineas l
    join piezas p on p.id = l.pieza_id
    left join entradas_costos c on c.linea_id = l.id
    left join piezas_costos pc on pc.pieza_id = p.id
   where l.entrada_id = p_orden
   order by l.id;
end $$;

/**
 * Recibe la ordenada: p_lineas = [{linea_id, cantidad?, margen?, precio?}] (lo que no venga = lo ordenado y el
 * último margen; margen y precio solo los cambia el admin). Devuelve {numero, unidades, faltan}.
 */
create function public.ordenada_recibir(p_orden bigint, p_tasa numeric, p_lineas jsonb default '[]') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); v_admin boolean := es_admin(); v entradas%rowtype; v_modo text; v_tasa numeric;
  ln record; x jsonb; v_cant int; v_costo numeric; v_margen numeric; v_precio numeric; v_faltan int := 0;
begin
  select * into v from entradas where id = p_orden and empresa_id = v_emp for update;
  if not found then raise exception 'La orden no existe'; end if;
  if v.estado <> 'ordenada' then raise exception 'Solo se recibe una orden ordenada (en camino)'; end if;
  if v.moneda = 'USD' then
    if p_tasa is null or p_tasa <= 0 then raise exception 'Escriba la tasa del dólar de hoy'; end if;
    v_tasa := p_tasa;
  else
    v_tasa := 1;
  end if;
  if p_lineas is not null and jsonb_typeof(p_lineas) <> 'array' then raise exception 'Líneas no válidas'; end if;
  select margen_modo into v_modo from empresas where id = v_emp;

  for ln in select l.id, l.pieza_id, l.cantidad, l.backorder_linea_id, c.costo_moneda, pc.margen as margen_ant, p.referencia
              from entradas_lineas l join piezas p on p.id = l.pieza_id
              left join entradas_costos c on c.linea_id = l.id
              left join piezas_costos pc on pc.pieza_id = l.pieza_id
             where l.entrada_id = p_orden order by l.id loop
    x := null;
    select e.value into x from jsonb_array_elements(coalesce(p_lineas, '[]')) e where (e.value ->> 'linea_id')::bigint = ln.id limit 1;
    v_cant := coalesce(nullif(x ->> 'cantidad', '')::int, ln.cantidad);
    if v_cant < 0 then raise exception 'La cantidad de % no puede ser negativa', ln.referencia; end if;
    if v_cant > ln.cantidad then
      raise exception 'De % llegaron % y se ordenaron %: lo de más se agrega aparte en una orden nueva', ln.referencia, v_cant, ln.cantidad;
    end if;
    -- Lo que no llegó vuelve al backorder.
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
    if ln.costo_moneda is null then raise exception 'Falta el precio del proveedor de %', ln.referencia; end if;

    v_costo := round(ln.costo_moneda * v_tasa, 2);
    v_margen := case when v_admin then nullif(x ->> 'margen', '')::numeric end;
    v_precio := case when v_admin then nullif(x ->> 'precio', '')::numeric end;
    if v_margen < 0 or v_precio < 0 then raise exception 'Margen y precio de % no pueden ser negativos', ln.referencia; end if;
    if v_precio is not null and v_precio > 0 then
      v_margen := _margen_de(v_costo, v_precio, v_modo);
    else
      v_margen := coalesce(v_margen, ln.margen_ant);
      v_precio := _precio_de(v_costo, v_margen, v_modo);
    end if;
    if v_precio is null or v_precio <= 0 then
      raise exception '% no tiene margen anterior: %', ln.referencia,
        case when v_admin then 'póngale margen o precio' else 'el administrador debe ponerle margen o precio' end;
    end if;
    update entradas_lineas set cantidad = v_cant, precio_nuevo = v_precio where id = ln.id;
    update entradas_costos set costo_unitario = v_costo, margen = v_margen where linea_id = ln.id;
  end loop;

  if not exists (select 1 from entradas_lineas where entrada_id = p_orden) then
    raise exception 'No llegó nada: si el contenedor no viene, anule la orden';
  end if;
  -- Entra al inventario por el mismo camino que toda orden de compra (kardex, costo, margen, precio, asiento).
  update entradas set tasa = case when v.moneda = 'USD' then v_tasa end, estado = 'borrador' where id = p_orden;
  perform orden_enviar(p_orden);
  return jsonb_build_object('numero', v.numero, 'faltan', v_faltan,
                            'unidades', (select sum(cantidad) from entradas_lineas where entrada_id = p_orden));
end $$;

-- ── 2. La pieza en compras ───────────────────────────────────────────────────
/** Dónde está la pieza en compras: a cotizar, backorder (pendiente), en camino y las últimas compras recibidas. */
create function public.pieza_compras(p_pieza bigint) returns table (
  etapa text, documento_id bigint, numero int, fecha timestamptz, proveedor text, cantidad int,
  llegada date, costo numeric, moneda text)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos');
begin
  if v_emp is null or not tengo_permiso('entradas', 'costos') then raise exception 'No tiene permiso para ver compras'; end if;
  if not exists (select 1 from piezas where id = p_pieza and empresa_id = v_emp) then raise exception 'La pieza no existe'; end if;
  return query
  select 'cotizar'::text, c.id, c.numero, cl.agregado_en, null::text, cl.cantidad, null::date, null::numeric, null::text
    from cotizacion_lineas cl join cotizaciones c on c.id = cl.cotizacion_id
   where cl.pieza_id = p_pieza and c.estado = 'abierta' and cl.backorder_linea_id is null
  union all
  select 'backorder', b.id, b.numero, bl.agregado_en, pr.nombre, bl.cantidad - bl.despachada, null::date,
         case when v_costos then bc.precio end, b.moneda
    from backorder_lineas bl join backorders b on b.id = bl.backorder_id join proveedores pr on pr.id = b.proveedor_id
    left join backorder_costos bc on bc.linea_id = bl.id
   where bl.pieza_id = p_pieza and bl.cantidad > bl.despachada
  union all
  select 'en_camino', e.id, e.numero, e.ordenada_en, pr.nombre, l.cantidad, e.llegada,
         case when v_costos then ec.costo_moneda end, e.moneda
    from entradas_lineas l join entradas e on e.id = l.entrada_id left join proveedores pr on pr.id = e.proveedor_id
    left join entradas_costos ec on ec.linea_id = l.id
   where l.pieza_id = p_pieza and e.estado = 'ordenada'
  union all
  (select 'recibida', e.id, e.numero, coalesce(e.enviada_en, e.costeada_en), pr.nombre, l.cantidad, null::date,
          case when v_costos then ec.costo_unitario end, 'DOP'
     from entradas_lineas l join entradas e on e.id = l.entrada_id left join proveedores pr on pr.id = e.proveedor_id
     left join entradas_costos ec on ec.linea_id = l.id
    where l.pieza_id = p_pieza and e.estado = 'costeada'
    order by coalesce(e.enviada_en, e.costeada_en) desc limit 20);
end $$;

-- ── 3. Buscador: cuánto hay a cotizar, en backorder y en camino ─────────────
drop function public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int);
create function public.piezas_buscar(
  p_nombre text default null, p_marca text default null, p_modelo text default null,
  p_anio int default null, p_referencia text default null, p_calidad text default null,
  p_con_existencia boolean default true, p_sin_existencia boolean default true,
  p_limite int default 300, p_desde int default 0, p_compras text default null)
returns table (id bigint, referencia text, codigo_alterno text, nombre text, marca text, marca_codigo text,
               modelo text, anio_desde smallint, anio_hasta smallint, calidad text, ubicacion text,
               precio numeric, existencia int, retenido int, disponible int,
               a_cotizar int, en_backorder int, en_camino int)
language sql stable set search_path = public as $$
  with q as (select clave(p_nombre) n, clave(p_marca) ma, clave(p_modelo) mo, clave_codigo(p_referencia) r)
  select x.* from (
  select p.id, p.referencia, p.codigo_alterno, p.nombre, ma.nombre as marca, ma.codigo, mo.nombre as modelo,
         p.anio_desde, p.anio_hasta, p.calidad, p.ubicacion, p.precio,
         p.existencia, p.retenido, p.existencia - p.retenido,
         (select sum(cl.cantidad) from cotizacion_lineas cl join cotizaciones c on c.id = cl.cotizacion_id
           where cl.pieza_id = p.id and c.estado = 'abierta' and cl.backorder_linea_id is null)::int as a_cotizar,
         (select sum(bl.cantidad - bl.despachada) from backorder_lineas bl where bl.pieza_id = p.id)::int as en_backorder,
         (select sum(l.cantidad) from entradas_lineas l join entradas e on e.id = l.entrada_id
           where l.pieza_id = p.id and e.estado = 'ordenada')::int as en_camino
  from piezas p
  cross join q
  left join marcas ma on ma.id = p.marca_id
  left join modelos mo on mo.id = p.modelo_id
  where p.activa and p.empresa_id = mi_empresa()
    and (q.n is null or not exists (
          select 1 from unnest(string_to_array(q.n, ' ')) w where strpos(p.nombre_clave, w) = 0))
    and (q.r is null or strpos(coalesce(p.ref_clave, ''), q.r) > 0
                     or strpos(coalesce(p.alt_clave, ''), q.r) > 0)
    and (q.ma is null or strpos(coalesce(ma.clave, ''), q.ma) > 0 or ma.codigo_clave = q.ma or exists (
          select 1 from modelos i join marcas im on im.id = i.marca_id
          where i.id = any(mo.incluye) and (strpos(im.clave, q.ma) > 0 or im.codigo_clave = q.ma)))
    and (q.mo is null or strpos(coalesce(mo.clave, ''), q.mo) > 0 or exists (
          select 1 from modelos i where i.id = any(mo.incluye) and strpos(i.clave, q.mo) > 0))
    and (p_anio is null or p.anio_desde is null
         or p_anio between p.anio_desde and coalesce(p.anio_hasta, p.anio_desde))
    and (p_calidad is null or p.calidad = p_calidad)
    and ((coalesce(p_con_existencia, true) and p.existencia - p.retenido > 0)
      or (coalesce(p_sin_existencia, true) and p.existencia - p.retenido <= 0))
  ) x
  where p_compras is null
     or (p_compras = 'cotizar' and x.a_cotizar > 0)
     or (p_compras = 'backorder' and x.en_backorder > 0)
     or (p_compras = 'en_camino' and x.en_camino > 0)
  order by x.nombre, x.marca nulls last, x.modelo nulls last, x.anio_desde nulls last, x.referencia, x.id
  limit greatest(1, least(coalesce(p_limite, 300), 1000)) offset greatest(coalesce(p_desde, 0), 0)
$$;

-- ── 4. Seguridad ─────────────────────────────────────────────────────────────
revoke all on function public.ordenada_para_recibir(bigint), public.ordenada_recibir(bigint, numeric, jsonb),
                       public.pieza_compras(bigint),
                       public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text) from public, anon;
grant execute on function public.ordenada_para_recibir(bigint), public.ordenada_recibir(bigint, numeric, jsonb),
                          public.pieza_compras(bigint),
                          public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text) to authenticated;
