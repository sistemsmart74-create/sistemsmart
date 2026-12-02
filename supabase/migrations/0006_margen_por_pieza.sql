-- ════════════════════════════════════════════════════════════════════════════
-- 0006 · Margen por pieza en la orden de compra (pedido del 1-dic-2026)
--
-- En cada línea se pone el COSTO y el MARGEN de esa pieza; el sistema calcula el precio de venta
-- (no hay un margen global). Al enviar al inventario, la pieza queda con ese costo (el de la
-- última compra), ese margen y el precio calculado. Se sigue aceptando "precio" directo.
-- ════════════════════════════════════════════════════════════════════════════

/** Precio de venta a partir de costo y margen, según cómo calcula la empresa. */
create function public._precio_de(p_costo numeric, p_margen numeric, p_modo text) returns numeric
language sql immutable as $$
  select case when p_costo is null or p_margen is null or p_costo <= 0 or p_margen < 0 then null
              when p_modo = 'precio' then case when p_margen < 100 then round(p_costo / (1 - p_margen / 100), 2) end
              else round(p_costo * (1 + p_margen / 100), 2) end
$$;

create or replace function public.orden_guardar(p_orden bigint, p_proveedor bigint, p_documento text, p_notas text, p_lineas jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos');
  v_id bigint := p_orden; v_num int; v_modo text; r record; v_linea bigint;
begin
  if v_emp is null or not tengo_permiso('entradas') then raise exception 'No tiene permiso para órdenes de compra'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  if p_proveedor is not null and not exists (select 1 from proveedores where id = p_proveedor and empresa_id = v_emp) then
    raise exception 'Proveedor no válido';
  end if;
  if not v_costos and exists (select 1 from jsonb_array_elements(p_lineas) e
                               where coalesce(e ->> 'costo', e ->> 'precio', e ->> 'margen') is not null) then
    raise exception 'No tiene permiso para poner costos y precios';
  end if;
  select margen_modo into v_modo from empresas where id = v_emp;

  drop table if exists _ant;
  create temp table _ant on commit drop as
  select l.pieza_id, l.precio_nuevo, c.costo_unitario, c.margen
    from entradas_lineas l left join entradas_costos c on c.linea_id = l.id
   where l.entrada_id = v_id;

  if v_id is null then
    v_num := _siguiente(v_emp, 'entrada');
    insert into entradas (empresa_id, numero, proveedor_id, documento, notas, estado)
    values (v_emp, v_num, p_proveedor, nullif(btrim(p_documento), ''), nullif(btrim(p_notas), ''), 'borrador')
    returning id into v_id;
  else
    select numero into v_num from entradas where id = v_id and empresa_id = v_emp and estado = 'borrador' for update;
    if not found then raise exception 'La orden no existe o ya se envió al inventario'; end if;
    update entradas set proveedor_id = p_proveedor, documento = nullif(btrim(p_documento), ''),
                        notas = nullif(btrim(p_notas), '') where id = v_id;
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
      select costo_unitario, margen, precio_nuevo into r.costo, r.margen, r.precio from _ant where pieza_id = r.pieza_id;
    end if;
    -- Precio: el que venga, o costo + margen de ESTA pieza. Margen: el que venga, o el que resulta.
    r.precio := coalesce(r.precio, _precio_de(r.costo, r.margen, v_modo));
    r.margen := coalesce(r.margen, _margen_de(r.costo, r.precio, v_modo));
    insert into entradas_lineas (entrada_id, empresa_id, pieza_id, cantidad, precio_nuevo)
    values (v_id, v_emp, r.pieza_id, r.cantidad, r.precio) returning id into v_linea;
    if r.costo is not null then
      insert into entradas_costos (linea_id, empresa_id, costo_unitario, margen)
      values (v_linea, v_emp, r.costo, r.margen);
    end if;
  end loop;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

create or replace function public.orden_enviar(p_orden bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  v entradas%rowtype; v_modo text; ln record; v_ant numeric;
begin
  if not tengo_permiso('entradas') or not tengo_permiso('costos') then
    raise exception 'Para enviar al inventario necesita los permisos de entradas y de costos';
  end if;
  select * into v from entradas where id = p_orden and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La orden no existe'; end if;
  if v.estado <> 'borrador' then raise exception 'La orden ya se envió al inventario'; end if;
  select margen_modo into v_modo from empresas where id = v.empresa_id;
  if exists (select 1 from entradas_lineas l left join entradas_costos c on c.linea_id = l.id
              where l.entrada_id = p_orden and (c.costo_unitario is null or coalesce(l.precio_nuevo, 0) <= 0)) then
    raise exception 'Falta el costo o el margen de alguna pieza';
  end if;

  for ln in select l.id, l.pieza_id, l.cantidad, l.precio_nuevo, c.costo_unitario, c.margen
              from entradas_lineas l join entradas_costos c on c.linea_id = l.id
             where l.entrada_id = p_orden order by l.pieza_id loop
    perform _mover(ln.pieza_id, 'entrada', ln.cantidad, 0, 'Orden de compra ' || v.numero, p_orden);
    select precio into v_ant from piezas where id = ln.pieza_id;
    perform set_config('inv.rpc', '1', true);
    update piezas set precio = ln.precio_nuevo where id = ln.pieza_id and precio is distinct from ln.precio_nuevo;
    perform set_config('inv.rpc', '0', true);
    -- La pieza queda con el costo de esta compra y SU margen.
    insert into piezas_costos (pieza_id, empresa_id, costo, margen)
    values (ln.pieza_id, v.empresa_id, ln.costo_unitario, coalesce(ln.margen, _margen_de(ln.costo_unitario, ln.precio_nuevo, v_modo)))
    on conflict (pieza_id) do update
      set costo = excluded.costo, margen = excluded.margen, actualizado_por = auth.uid(), actualizado_en = now();
    update entradas_lineas set precio_anterior = v_ant where id = ln.id;
    update entradas_costos set costo_promedio = ln.costo_unitario where linea_id = ln.id;
  end loop;
  update entradas set estado = 'costeada', enviada_por = auth.uid(), enviada_en = now(),
                      costeada_por = auth.uid(), costeada_en = now()
   where id = p_orden;
end $$;

revoke all on function public._precio_de(numeric, numeric, text) from public, anon;
grant execute on function public._precio_de(numeric, numeric, text) to authenticated;
