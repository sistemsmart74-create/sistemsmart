-- ════════════════════════════════════════════════════════════════════════════
-- 0030 · Dos tipos de transferencia entre almacenes (pedido el 8-dic-2026)
--
-- · VENTA (TR): la crea el vendedor al aplicar una orden (OC); lleva el MISMO número de la OC
--   (TR-00001 ↔ OC-00001) y lo que llega sigue apartado para esa orden. Igual que en 0029.
-- · ABASTECIMIENTO (TA): la hace el almacén para surtir otro almacén; numeración PROPIA
--   (contador `abastecimiento`: TA-00001, TA-00002…). Al crearla se aparta en el origen (no se
--   vende ni se pide otra vez); al recibirla la mercancía queda LIBRE en el destino.
--   Mismos estados: en proceso → en camino → recibida (o anulada).
-- · Bitácora de cada transferencia en `traslado_cambios` (la de venta también va a la orden).
-- ════════════════════════════════════════════════════════════════════════════

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma', 'asiento', 'pago_proveedor', 'caja_chica', 'cotizacion',
                  'backorder', 'pedido', 'abastecimiento'));

alter table public.traslados
  add column tipo  text not null default 'venta' check (tipo in ('venta', 'abastecimiento')),
  add column notas text,
  add column anulada_por uuid;
alter table public.traslados alter column pedido_id drop not null;
alter table public.traslados add constraint traslados_tipo_pedido
  check ((tipo = 'venta') = (pedido_id is not null));
alter table public.traslados drop constraint traslados_empresa_id_numero_key;
alter table public.traslados add constraint traslados_empresa_tipo_numero unique (empresa_id, tipo, numero);

create table public.traslado_cambios (
  id          bigint generated always as identity primary key,
  traslado_id bigint not null references public.traslados(id),
  empresa_id  bigint not null references public.empresas(id),
  detalle     text not null,
  usuario     uuid default auth.uid(),
  en          timestamptz not null default now()
);
create index on public.traslado_cambios (traslado_id);

/** Número para mostrar: TR-00001 (venta, el de su OC) o TA-00001 (abastecimiento). */
create function public._tr_doc(t public.traslados) returns text
language sql immutable as $$
  select case t.tipo when 'venta' then 'TR' else 'TA' end || '-' || lpad(t.numero::text, 5, '0')   -- igual que _doc
$$;

/** Anota en la bitácora de la transferencia y, si es de venta, también en la de su orden. */
create function public._tr_nota(t public.traslados, p_detalle text) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into traslado_cambios (traslado_id, empresa_id, detalle) values (t.id, t.empresa_id, p_detalle);
  if t.pedido_id is not null then
    insert into pedido_cambios (pedido_id, empresa_id, detalle) values (t.pedido_id, t.empresa_id, _tr_doc(t) || ' ' || p_detalle);
  end if;
end $$;

-- ── Abastecimiento ───────────────────────────────────────────────────────────
/** El almacén pide o manda mercancía a otro almacén. p_lineas [{pieza_id, cantidad}].
    Se aparta en el origen; no se pide más de lo disponible ahí. */
create function public.abastecimiento_crear(p_origen bigint, p_destino bigint, p_lineas jsonb, p_notas text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); t traslados%rowtype; r record; v_txt text; v_n int := 0;
begin
  if v_emp is null or not tengo_permiso('transferencias', 'recibir_transferencias') then
    raise exception 'No tiene permiso para manejar transferencias';
  end if;
  if p_origen is null or p_destino is null then raise exception 'Elija de qué almacén sale y a cuál va'; end if;
  if p_origen = p_destino then raise exception 'El almacén de origen y el de destino deben ser distintos'; end if;
  if (select count(*) from almacenes where id in (p_origen, p_destino) and empresa_id = v_emp and activo) <> 2 then
    raise exception 'El almacén no existe o está desactivado';
  end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  insert into traslados (empresa_id, tipo, numero, origen_id, destino_id, notas)
  values (v_emp, 'abastecimiento', _siguiente(v_emp, 'abastecimiento'), p_origen, p_destino, nullif(btrim(p_notas), ''))
  returning * into t;
  v_txt := 'Transferencia ' || _tr_doc(t) || ' (abastecimiento)';
  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    if r.cantidad is null or r.cantidad <= 0 then raise exception 'Revise las cantidades'; end if;
    if not exists (select 1 from piezas where id = r.pieza_id and empresa_id = v_emp) then raise exception 'La pieza no existe'; end if;
    perform _mover(r.pieza_id, 'retencion', 0, r.cantidad, v_txt, null, null, null, p_origen, null, t.id);
    insert into traslado_lineas (traslado_id, empresa_id, pieza_id, pedida, cantidad)
    values (t.id, v_emp, r.pieza_id, r.cantidad, r.cantidad);
    v_n := v_n + 1;
  end loop;
  perform _tr_nota(t, 'creada (' || v_n || ' pieza(s))');
  return jsonb_build_object('id', t.id, 'numero', t.numero, 'documento', _tr_doc(t));
end $$;

/** Anula una transferencia de ABASTECIMIENTO que no se ha recibido: suelta lo apartado en el origen.
    (La de venta se anula anulando su orden.) */
create function public.traslado_anular(p_tr bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype; l record; v_txt text;
begin
  t := _traslado(p_tr, 'transferencias', 'recibir_transferencias');
  if t.tipo = 'venta' then
    raise exception 'La transferencia % es de la orden %: anule la orden', _tr_doc(t), _doc('OC', t.numero);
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

-- ── Las de 0029, ahora para los dos tipos ────────────────────────────────────
create or replace function public.traslado_en_camino(p_tr bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype;
begin
  -- Venta: la despacha el almacén de origen (`transferencias`). Abastecimiento: puede ir en
  -- cualquier dirección, así que la despacha quien tenga cualquiera de los dos permisos.
  select * into t from traslados where id = p_tr and empresa_id = mi_empresa();
  if found and t.tipo = 'abastecimiento' then
    t := _traslado(p_tr, 'transferencias', 'recibir_transferencias');
  else
    t := _traslado(p_tr, 'transferencias');
  end if;
  if t.estado <> 'en_proceso' then raise exception 'La transferencia % está %', _tr_doc(t), replace(t.estado, '_', ' '); end if;
  if not exists (select 1 from traslado_lineas where traslado_id = t.id and cantidad > 0) then
    raise exception '%', case t.tipo when 'venta' then 'La transferencia no lleva piezas: anule la orden o quítelas de ella'
                                     else 'La transferencia no lleva piezas: anúlela' end;
  end if;
  update traslados set estado = 'en_camino', en_camino_por = auth.uid(), en_camino_en = now() where id = t.id;
  perform _tr_nota(t, 'en camino');
end $$;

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

/** Cotejo de recibido. Venta: la recibe el principal (`recibir_transferencias`) y sigue apartada
    para la orden. Abastecimiento: la recibe el almacén de destino (cualquiera de los dos permisos)
    y queda libre allí. */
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
           case when t.tipo = 'venta' then ' (orden ' || _doc('OC', t.numero) || ')' else ' (abastecimiento)' end;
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

-- La orden anulada anota también en la bitácora de su transferencia.
create or replace function public._traslados_anulada_nota() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.tipo = 'venta' and new.estado = 'anulada' and old.estado <> 'anulada' then
    insert into traslado_cambios (traslado_id, empresa_id, detalle)
    values (new.id, new.empresa_id, 'anulada con la orden: ' || coalesce(new.motivo_anulacion, ''));
  end if;
  return null;
end $$;
create trigger traslados_anulada_nota after update of estado on public.traslados
  for each row execute function public._traslados_anulada_nota();

-- La de venta nace al aplicar la orden: anotarla en su bitácora.
create function public._traslados_creada_nota() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.tipo = 'venta' then
    insert into traslado_cambios (traslado_id, empresa_id, detalle, usuario)
    values (new.id, new.empresa_id, 'creada con la orden ' || _doc('OC', new.numero), new.creada_por);
  end if;
  return null;
end $$;
create trigger traslados_creada_nota after insert on public.traslados
  for each row execute function public._traslados_creada_nota();

-- ── Vistas ───────────────────────────────────────────────────────────────────
drop view public.vista_traslado_lineas;
drop view public.vista_traslados;
create view public.vista_traslados with (security_invoker = true) as
select t.id, t.empresa_id, t.tipo, t.numero, _tr_doc(t) as documento, t.estado, t.pedido_id, t.origen_id, t.destino_id,
       ao.nombre as origen, ad.nombre as destino, t.impresiones, t.impresa_en, t.notas,
       t.creada_en, t.en_camino_en, t.recibida_en, t.anulada_en, t.motivo_anulacion,
       uc.nombre as creada_nombre, ue.nombre as en_camino_nombre, ur.nombre as recibida_nombre, ua.nombre as anulada_nombre,
       p.cliente_id, cl.nombre as cliente_nombre,
       s.lineas, s.unidades, s.pedidas
  from traslados t
  join almacenes ao on ao.id = t.origen_id
  join almacenes ad on ad.id = t.destino_id
  left join pedidos p on p.id = t.pedido_id
  left join clientes cl on cl.id = p.cliente_id
  left join usuarios uc on uc.user_id = t.creada_por
  left join usuarios ue on ue.user_id = t.en_camino_por
  left join usuarios ur on ur.user_id = t.recibida_por
  left join usuarios ua on ua.user_id = t.anulada_por
  left join lateral (select count(*) filter (where tl.cantidad > 0)::int as lineas, coalesce(sum(tl.cantidad), 0)::int as unidades,
                            coalesce(sum(tl.pedida), 0)::int as pedidas
                       from traslado_lineas tl where tl.traslado_id = t.id) s on true;

-- Para imprimir: la ubicación es la del almacén de ORIGEN (donde el almacenista la busca).
create view public.vista_traslado_lineas with (security_invoker = true) as
select tl.id, tl.traslado_id, tl.empresa_id, tl.pieza_id, tl.pedida, tl.cantidad,
       pz.referencia, pz.nombre, pz.calidad, ma.nombre as marca, mo.nombre as modelo,
       pz.anio_desde, pz.anio_hasta,
       case when ao.principal then pz.ubicacion else ex.ubicacion end as ubicacion,
       case when ad.principal then pz.ubicacion else exd.ubicacion end as ubicacion_destino
  from traslado_lineas tl
  join traslados t on t.id = tl.traslado_id
  join almacenes ao on ao.id = t.origen_id
  join almacenes ad on ad.id = t.destino_id
  join piezas pz on pz.id = tl.pieza_id
  left join existencias ex on ex.pieza_id = tl.pieza_id and ex.almacen_id = t.origen_id
  left join existencias exd on exd.pieza_id = tl.pieza_id and exd.almacen_id = t.destino_id
  left join marcas ma on ma.id = pz.marca_id left join modelos mo on mo.id = pz.modelo_id;

create view public.vista_traslado_cambios with (security_invoker = true) as
select c.id, c.traslado_id, c.empresa_id, c.detalle, c.en, u.nombre as usuario_nombre
  from traslado_cambios c left join usuarios u on u.user_id = c.usuario;

-- ── Seguridad ────────────────────────────────────────────────────────────────
alter table public.traslado_cambios enable row level security;
create policy trc_sel on public.traslado_cambios for select to authenticated using (empresa_id = mi_empresa());

revoke all on public.traslado_cambios, public.vista_traslados, public.vista_traslado_lineas, public.vista_traslado_cambios
  from anon, authenticated;
grant select on public.traslado_cambios, public.vista_traslados, public.vista_traslado_lineas, public.vista_traslado_cambios
  to authenticated;

-- _tr_doc queda para todos (las vistas la usan con los permisos de quien consulta).
revoke all on function public._tr_nota(public.traslados, text),
                       public._traslados_anulada_nota(), public._traslados_creada_nota()
  from public, anon, authenticated;
revoke all on function public.abastecimiento_crear(bigint, bigint, jsonb, text), public.traslado_anular(bigint, text),
                       public.traslado_en_camino(bigint), public.traslado_editar(bigint, jsonb, text),
                       public.traslado_recibir(bigint)
  from public, anon;
grant execute on function public.abastecimiento_crear(bigint, bigint, jsonb, text), public.traslado_anular(bigint, text),
                          public.traslado_en_camino(bigint), public.traslado_editar(bigint, jsonb, text),
                          public.traslado_recibir(bigint)
  to authenticated;
