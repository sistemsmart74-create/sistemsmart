-- 0033 · El documento de venta se llama PEDIDO (PD-00001), no orden: «orden de compra» (OC) es solo de Compras.
-- Mismas tablas y reglas de 0029/0030 (pedidos, traslados TR con el MISMO número del pedido). Aquí solo cambian
-- el prefijo y los textos de las funciones (última versión de cada una, copiada de 0029/0030).

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.conduce_crear(p_cliente bigint, p_lineas jsonb, p_notas text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_cli clientes%rowtype; v_id bigint; v_num int; r record; v_pr numeric;
  v_pedido bigint := nullif(current_setting('inv.pedido', true), '')::bigint;
begin
  if v_emp is null or not tengo_permiso('conduces') then
    raise exception 'No tiene permiso para crear conduces';
  end if;
  if v_pedido is null and (_opciones(v_emp) ->> 'ordenes')::boolean then
    raise exception 'El conduce sale de un pedido: cree el pedido y genere el conduce desde él';
  end if;
  select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp;
  if not found then raise exception 'Elija un cliente de la cartera'; end if;
  if not v_cli.activo then raise exception 'El cliente % está inactivo', v_cli.nombre; end if;
  if v_cli.cerrado then raise exception 'El cliente % está CERRADO: %', v_cli.nombre, v_cli.cerrado_motivo; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  v_num := _siguiente(v_emp, 'conduce');
  insert into conduces (empresa_id, numero, cliente_id, descuento, notas, pedido_id)
  values (v_emp, v_num, p_cliente, v_cli.descuento, nullif(btrim(p_notas), ''), v_pedido)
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
    perform _mover(r.pieza_id, 'retencion', 0, r.cantidad, null, null, v_id, null, null, v_pedido);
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

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.conduce_editar(p_conduce bigint, p_cliente bigint, p_lineas jsonb, p_notas text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); c conduces%rowtype; v_cli clientes%rowtype; r record; v_pr numeric; v_ref text;
  v_cambios text[] := '{}'; v_piezas boolean := false; v_txt text; v_oc text;
begin
  if v_emp is null or not tengo_permiso('editar_conduces') then raise exception 'No tiene permiso para editar conduces'; end if;
  select * into c from conduces where id = p_conduce and empresa_id = v_emp for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if c.estado not in ('retenido', 'preparado') then raise exception 'Solo se edita un conduce sin facturar (este está %)', c.estado; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Deje al menos una pieza (o anule el conduce)';
  end if;
  v_txt := 'Conduce ' || _doc('C', c.numero) || ' editado';
  if c.pedido_id is not null then
    v_oc := _doc('PD', (select numero from pedidos where id = c.pedido_id));
  end if;

  if p_cliente is not null and p_cliente <> c.cliente_id then
    if v_oc is not null then raise exception 'El conduce sale del pedido %: el cliente no cambia', v_oc; end if;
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
    if r.despues > r.antes and v_oc is not null then
      raise exception 'El conduce sale del pedido %: para agregar piezas haga otro pedido', v_oc;
    end if;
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

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public._pedido(p_pedido bigint) returns pedidos
language plpgsql security definer set search_path = public as $$
declare p pedidos%rowtype;
begin
  if mi_empresa() is null or not tengo_permiso('conduces') then raise exception 'No tiene permiso para manejar órdenes'; end if;
  select * into p from pedidos where id = p_pedido and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El pedido no existe'; end if;
  return p;
end $$;

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.pedido_guardar(p_pedido bigint, p_cliente bigint, p_lineas jsonb, p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_cli clientes%rowtype; p pedidos%rowtype; r record; v_pz piezas%rowtype;
begin
  if v_emp is null or not tengo_permiso('conduces') then raise exception 'No tiene permiso para manejar órdenes'; end if;
  select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp;
  if not found then raise exception 'Elija un cliente de la cartera'; end if;
  if not v_cli.activo then raise exception 'El cliente % está inactivo', v_cli.nombre; end if;
  if v_cli.cerrado then raise exception 'El cliente % está CERRADO: %', v_cli.nombre, v_cli.cerrado_motivo; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  if p_pedido is null then
    insert into pedidos (empresa_id, numero, cliente_id, notas)
    values (v_emp, _siguiente(v_emp, 'pedido'), p_cliente, nullif(btrim(p_notas), '')) returning * into p;
  else
    p := _pedido(p_pedido);
    if p.estado <> 'borrador' then raise exception 'El pedido % ya está %: no se cambia así', _doc('PD', p.numero), p.estado; end if;
    update pedidos set cliente_id = p_cliente, notas = nullif(btrim(p_notas), '') where id = p.id;
    delete from pedido_lineas where pedido_id = p.id;
  end if;
  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    select * into v_pz from piezas where id = r.pieza_id and empresa_id = v_emp and activa;
    if not found then raise exception 'Una de las piezas no existe en el inventario'; end if;
    if r.cantidad is null or r.cantidad <= 0 then raise exception 'La cantidad de % debe ser mayor que cero', v_pz.referencia; end if;
    if v_pz.precio <= 0 then raise exception 'La pieza % no tiene precio todavía: el administrador debe ponerlo', v_pz.referencia; end if;
    insert into pedido_lineas (pedido_id, empresa_id, pieza_id, cantidad) values (p.id, v_emp, r.pieza_id, r.cantidad);
  end loop;
  return jsonb_build_object('id', p.id, 'numero', p.numero);
end $$;

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.pedido_aplicar(p_pedido bigint, p_origen bigint default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  p pedidos%rowtype; v_pri bigint; v_ori bigint := p_origen; v_tr bigint; l record;
  v_dp int; v_do int; v_toma int; v_resto int; v_txt text; v_nori text; v_npri text;
begin
  p := _pedido(p_pedido);
  if p.estado <> 'borrador' then raise exception 'El pedido % ya está %', _doc('PD', p.numero), p.estado; end if;
  if not exists (select 1 from pedido_lineas where pedido_id = p.id) then raise exception 'El pedido no tiene piezas'; end if;
  if exists (select 1 from clientes where id = p.cliente_id and (cerrado or not activo)) then
    raise exception 'El cliente está cerrado o inactivo';
  end if;
  v_pri := _almacen_principal(p.empresa_id);
  select nombre into v_npri from almacenes where id = v_pri;
  v_txt := 'Pedido ' || _doc('PD', p.numero);

  for l in select pl.*, pz.referencia from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id
            where pl.pedido_id = p.id order by pl.pieza_id
  loop
    select coalesce(max(existencia - retenido), 0) into v_dp from existencias where pieza_id = l.pieza_id and almacen_id = v_pri;
    v_toma := least(l.cantidad, greatest(v_dp, 0));
    v_resto := l.cantidad - v_toma;
    if v_resto > 0 then
      if v_ori is null then
        select case when count(*) = 1 then min(id) end into v_ori
          from almacenes where empresa_id = p.empresa_id and not principal and activo;
        if v_ori is null then
          if not exists (select 1 from almacenes where empresa_id = p.empresa_id and not principal and activo) then
            raise exception 'Solo hay % disponible(s) de % (pidió %)', greatest(v_dp, 0), l.referencia, l.cantidad;
          end if;
          raise exception 'Elija de qué almacén se trae lo que falta';
        end if;
      end if;
      select nombre into v_nori from almacenes where id = v_ori and empresa_id = p.empresa_id and not principal and activo;
      if not found then raise exception 'El almacén de origen no existe o está inactivo'; end if;
      select coalesce(max(existencia - retenido), 0) into v_do from existencias where pieza_id = l.pieza_id and almacen_id = v_ori;
      if v_do < v_resto then
        raise exception 'No hay suficiente %: % tiene % y % tiene % (pidió %)',
          l.referencia, v_npri, greatest(v_dp, 0), v_nori, greatest(v_do, 0), l.cantidad;
      end if;
      if v_tr is null then
        insert into traslados (empresa_id, numero, pedido_id, origen_id, destino_id)
        values (p.empresa_id, p.numero, p.id, v_ori, v_pri) returning id into v_tr;
      end if;
      insert into traslado_lineas (traslado_id, empresa_id, pieza_id, pedida, cantidad)
      values (v_tr, p.empresa_id, l.pieza_id, v_resto, v_resto);
      perform _mover(l.pieza_id, 'retencion', 0, v_resto, v_txt || ' · ' || _doc('TR', p.numero), null, null, null, v_ori, p.id, v_tr);
    end if;
    if v_toma > 0 then
      perform _mover(l.pieza_id, 'retencion', 0, v_toma, v_txt, null, null, null, v_pri, p.id);
    end if;
    update pedido_lineas set en_principal = v_toma, en_transferencia = v_resto where id = l.id;
  end loop;

  update pedidos set estado = 'aplicada', origen_id = case when v_tr is not null then v_ori end,
                     aplicada_por = auth.uid(), aplicada_en = now()
   where id = p.id;
  insert into pedido_cambios (pedido_id, empresa_id, detalle)
  values (p.id, p.empresa_id, 'Aplicada' || case when v_tr is not null then ' · transferencia ' || _doc('TR', p.numero) || ' a ' || v_nori else ' · todo en ' || v_npri end);
  return jsonb_build_object('id', p.id, 'numero', p.numero, 'transferencia', case when v_tr is not null then p.numero end);
end $$;

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.pedido_quitar(p_pedido bigint, p_lineas jsonb, p_motivo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  p pedidos%rowtype; v_pri bigint; r record; v_falta int; v_baja int; v_lib int; v_cambios text[] := '{}';
begin
  p := _pedido(p_pedido);
  if p.estado <> 'aplicada' then raise exception 'Solo se quitan piezas de un pedido aplicado (esta está %)', p.estado; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba por qué se quitan'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' then raise exception 'Piezas no válidas'; end if;
  v_pri := _almacen_principal(p.empresa_id);
  for r in
    select pl.*, pz.referencia, n.cantidad as queda
      from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id
      join (select (e ->> 'pieza_id')::bigint as pieza_id, min((e ->> 'cantidad')::int) as cantidad
              from jsonb_array_elements(p_lineas) e group by 1) n on n.pieza_id = pl.pieza_id
     where pl.pedido_id = p.id order by pl.pieza_id
  loop
    if r.queda is null or r.queda < 0 then raise exception 'Revise la cantidad de %', r.referencia; end if;
    if r.queda > r.cantidad then raise exception 'En el pedido aplicado solo se baja la cantidad (%: %)', r.referencia, r.cantidad; end if;
    continue when r.queda = r.cantidad;
    v_baja := r.cantidad - r.queda;
    v_falta := r.cantidad - r.en_principal - r.en_transferencia;        -- lo que se sacó de la transferencia
    v_lib := greatest(v_baja - v_falta, 0);                             -- lo que hay que soltar del principal
    if v_lib > r.en_principal then
      raise exception '% todavía viene en la transferencia %: sáquelo primero de la transferencia', r.referencia, _doc('TR', p.numero);
    end if;
    if v_lib > 0 then
      perform _mover(r.pieza_id, 'liberacion', 0, -v_lib, 'Pedido ' || _doc('PD', p.numero) || ': ' || btrim(p_motivo),
                     null, null, null, v_pri, p.id);
    end if;
    if r.queda = 0 then
      delete from pedido_lineas where id = r.id;
    else
      update pedido_lineas set cantidad = r.queda, en_principal = en_principal - v_lib where id = r.id;
    end if;
    v_cambios := v_cambios || (r.referencia || ': ' || r.cantidad || ' → ' || r.queda);
  end loop;
  if cardinality(v_cambios) = 0 then raise exception 'No hay cambios que guardar'; end if;
  insert into pedido_cambios (pedido_id, empresa_id, detalle)
  values (p.id, p.empresa_id, 'Quitó ' || array_to_string(v_cambios, ' · ') || ' — ' || btrim(p_motivo));
  return jsonb_build_object('id', p.id, 'cambios', to_jsonb(v_cambios));
end $$;

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.pedido_anular(p_pedido bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare p pedidos%rowtype; t traslados%rowtype; v_pri bigint; l record; v_txt text;
begin
  p := _pedido(p_pedido);
  if p.estado not in ('borrador', 'aplicada') then raise exception 'El pedido % está %', _doc('PD', p.numero), p.estado; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  v_pri := _almacen_principal(p.empresa_id);
  v_txt := 'Pedido ' || _doc('PD', p.numero) || ' anulada: ' || btrim(p_motivo);
  select * into t from traslados where pedido_id = p.id for update;
  for l in select * from pedido_lineas where pedido_id = p.id order by pieza_id loop
    if l.en_principal > 0 then
      perform _mover(l.pieza_id, 'liberacion', 0, -l.en_principal, v_txt, null, null, null, v_pri, p.id);
    end if;
    if l.en_transferencia > 0 then
      perform _mover(l.pieza_id, 'liberacion', 0, -l.en_transferencia, v_txt, null, null, null, t.origen_id, p.id, t.id);
    end if;
  end loop;
  update pedido_lineas set en_principal = 0, en_transferencia = 0 where pedido_id = p.id;
  if t.id is not null and t.estado in ('en_proceso', 'en_camino') then
    update traslados set estado = 'anulada', anulada_en = now(), motivo_anulacion = btrim(p_motivo) where id = t.id;
  end if;
  update pedidos set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p.id;
  insert into pedido_cambios (pedido_id, empresa_id, detalle) values (p.id, p.empresa_id, 'Anulada: ' || btrim(p_motivo));
end $$;

-- de 0029_almacenes_ordenes_transferencias.sql
create or replace function public.pedido_conducir(p_pedido bigint, p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare p pedidos%rowtype; v_pri bigint; v_tr traslados%rowtype; l record; v_lineas jsonb; c jsonb;
begin
  p := _pedido(p_pedido);
  if p.estado <> 'aplicada' then
    raise exception 'El pedido % está %: %', _doc('PD', p.numero), p.estado,
      case p.estado when 'borrador' then 'aplíquela primero' when 'conducida' then 'ya tiene su conduce' else 'no se usa' end;
  end if;
  select * into v_tr from traslados where pedido_id = p.id;
  if v_tr.id is not null and v_tr.estado <> 'recibida' then
    raise exception 'La transferencia % todavía no se ha recibido en el almacén principal', _doc('TR', p.numero);
  end if;
  for l in select pl.*, pz.referencia from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id
            where pl.pedido_id = p.id and pl.en_principal <> pl.cantidad order by pl.pieza_id limit 1 loop
    raise exception 'Faltan % de % en el principal: quítelas del pedido antes del conduce',
      l.cantidad - l.en_principal, l.referencia;
  end loop;
  if not exists (select 1 from pedido_lineas where pedido_id = p.id) then raise exception 'El pedido no tiene piezas'; end if;
  v_pri := _almacen_principal(p.empresa_id);
  -- Lo retenido para la orden pasa a retenerse para el conduce (misma transacción: nadie lo toma en medio).
  for l in select * from pedido_lineas where pedido_id = p.id order by pieza_id loop
    perform _mover(l.pieza_id, 'liberacion', 0, -l.en_principal, 'Pedido ' || _doc('PD', p.numero) || ' pasa al conduce',
                   null, null, null, v_pri, p.id);
  end loop;
  select jsonb_agg(jsonb_build_object('pieza_id', pieza_id, 'cantidad', cantidad) order by pieza_id) into v_lineas
    from pedido_lineas where pedido_id = p.id;
  perform set_config('inv.pedido', p.id::text, true);
  c := conduce_crear(p.cliente_id, v_lineas, coalesce(nullif(btrim(p_notas), ''), p.notas));
  perform set_config('inv.pedido', '', true);
  update pedido_lineas set en_principal = 0 where pedido_id = p.id;
  update pedidos set estado = 'conducida', conduce_id = (c ->> 'id')::bigint where id = p.id;
  insert into pedido_cambios (pedido_id, empresa_id, detalle)
  values (p.id, p.empresa_id, 'Conduce ' || _doc('C', (c ->> 'numero')::int));
  return c;
end $$;

-- de 0030_transferencias_abastecimiento.sql
create or replace function public.traslado_editar(p_tr bigint, p_lineas jsonb, p_motivo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype; r record; v_cambios text[] := '{}'; v_txt text;
begin
  t := _traslado(p_tr, 'transferencias', 'recibir_transferencias');
  if t.estado not in ('en_proceso', 'en_camino') then
    raise exception 'La transferencia % está %: ya no se cambia', _tr_doc(t), t.estado;
  end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba por qué se saca (extravío, dañada…)'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' then raise exception 'Piezas no válidas'; end if;
  v_txt := 'Transferencia ' || _tr_doc(t) || ': ' || btrim(p_motivo);
  for r in
    select tl.*, pz.referencia, n.cantidad as va
      from traslado_lineas tl join piezas pz on pz.id = tl.pieza_id
      join (select (e ->> 'pieza_id')::bigint as pieza_id, min((e ->> 'cantidad')::int) as cantidad
              from jsonb_array_elements(p_lineas) e group by 1) n on n.pieza_id = tl.pieza_id
     where tl.traslado_id = t.id order by tl.pieza_id
  loop
    if r.va is null or r.va < 0 then raise exception 'Revise la cantidad de %', r.referencia; end if;
    if r.va > r.cantidad then raise exception 'No se puede mandar más de lo pedido (%: %)', r.referencia, r.cantidad; end if;
    continue when r.va = r.cantidad;
    perform _mover(r.pieza_id, 'liberacion', 0, r.va - r.cantidad, v_txt, null, null, null, t.origen_id, t.pedido_id, t.id);
    update traslado_lineas set cantidad = r.va where id = r.id;
    if t.pedido_id is not null then
      update pedido_lineas set en_transferencia = en_transferencia - (r.cantidad - r.va)
       where pedido_id = t.pedido_id and pieza_id = r.pieza_id;
    end if;
    v_cambios := v_cambios || (r.referencia || ': ' || r.cantidad || ' → ' || r.va);
  end loop;
  if cardinality(v_cambios) = 0 then raise exception 'No hay cambios que guardar'; end if;
  perform _tr_nota(t, 'editada: ' || array_to_string(v_cambios, ' · ') || ' — ' || btrim(p_motivo));
  return jsonb_build_object('id', t.id, 'cambios', to_jsonb(v_cambios));
end $$;

-- de 0030_transferencias_abastecimiento.sql
create or replace function public.traslado_recibir(p_tr bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype; l record; v_txt text;
begin
  select * into t from traslados where id = p_tr and empresa_id = mi_empresa();
  if found and t.tipo = 'abastecimiento' then
    t := _traslado(p_tr, 'recibir_transferencias', 'transferencias');
  else
    t := _traslado(p_tr, 'recibir_transferencias');
  end if;
  if t.estado <> 'en_camino' then
    raise exception 'La transferencia % está %: se recibe cuando va en camino', _tr_doc(t), replace(t.estado, '_', ' ');
  end if;
  v_txt := 'Transferencia ' || _tr_doc(t) ||
           case when t.tipo = 'venta' then ' (pedido ' || _doc('PD', t.numero) || ')' else ' (abastecimiento)' end;
  for l in select * from traslado_lineas where traslado_id = t.id and cantidad > 0 order by pieza_id loop
    perform _mover(l.pieza_id, 'transferencia', -l.cantidad, -l.cantidad, v_txt || ' sale', null, null, null, t.origen_id, t.pedido_id, t.id);
    if t.tipo = 'venta' then
      perform _mover(l.pieza_id, 'transferencia', l.cantidad, l.cantidad, v_txt || ' entra', null, null, null, t.destino_id, t.pedido_id, t.id);
      update pedido_lineas set en_principal = en_principal + l.cantidad, en_transferencia = en_transferencia - l.cantidad
       where pedido_id = t.pedido_id and pieza_id = l.pieza_id;
    else
      perform _mover(l.pieza_id, 'transferencia', l.cantidad, 0, v_txt || ' entra', null, null, null, t.destino_id, null, t.id);
    end if;
  end loop;
  update traslados set estado = 'recibida', recibida_por = auth.uid(), recibida_en = now() where id = t.id;
  perform _tr_nota(t, 'recibida');
end $$;

-- de 0030_transferencias_abastecimiento.sql
create or replace function public.traslado_anular(p_tr bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype; l record; v_txt text;
begin
  t := _traslado(p_tr, 'transferencias', 'recibir_transferencias');
  if t.tipo = 'venta' then
    raise exception 'La transferencia % es del pedido %: anule el pedido', _tr_doc(t), _doc('PD', t.numero);
  end if;
  if t.estado not in ('en_proceso', 'en_camino') then raise exception 'La transferencia % está %', _tr_doc(t), t.estado; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  v_txt := 'Transferencia ' || _tr_doc(t) || ' anulada: ' || btrim(p_motivo);
  for l in select * from traslado_lineas where traslado_id = t.id and cantidad > 0 order by pieza_id loop
    perform _mover(l.pieza_id, 'liberacion', 0, -l.cantidad, v_txt, null, null, null, t.origen_id, null, t.id);
  end loop;
  update traslados set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = t.id;
  perform _tr_nota(t, 'anulada: ' || btrim(p_motivo));
end $$;

-- de 0030_transferencias_abastecimiento.sql
create or replace function public._traslados_anulada_nota() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.tipo = 'venta' and new.estado = 'anulada' and old.estado <> 'anulada' then
    insert into traslado_cambios (traslado_id, empresa_id, detalle)
    values (new.id, new.empresa_id, 'anulada con el pedido: ' || coalesce(new.motivo_anulacion, ''));
  end if;
  return null;
end $$;

-- de 0030_transferencias_abastecimiento.sql
create or replace function public._traslados_creada_nota() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.tipo = 'venta' then
    insert into traslado_cambios (traslado_id, empresa_id, detalle, usuario)
    values (new.id, new.empresa_id, 'creada con el pedido ' || _doc('PD', new.numero), new.creada_por);
  end if;
  return null;
end $$;

notify pgrst, 'reload schema';
