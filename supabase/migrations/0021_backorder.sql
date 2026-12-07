-- ════════════════════════════════════════════════════════════════════════════
-- 0021 · Compras, fase 2: BackOrder → Ordenada
--
--   Recorrido: A cotizar → BackOrder → Ordenada → Recibida.
--   - Enviar al backorder (desde la cotización): cada pieza al proveedor elegido, con el precio que cotizó.
--     Cada proveedor tiene UN backorder abierto (BO-00001) que se sigue llenando; la misma pieza se suma.
--   - Pendiente = cantidad − despachada. El precio del backorder es costo: solo con «costos» (backorder_costos).
--   - Llega el packing list / factura (Excel): backorder_cruzar dice qué viene, qué se queda, qué cambió de
--     precio y qué no reconoce (no escribe nada). backorder_ordenar crea con eso la ORDEN DE COMPRA en estado
--     «ordenada» (en camino, con su fecha de llegada) y descuenta del pendiente. Esa misma orden se recibe en la
--     fase 3. Anular una ordenada devuelve las cantidades al backorder.
--   Permisos: «entradas» + «costos».
-- ════════════════════════════════════════════════════════════════════════════

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma', 'asiento', 'pago_proveedor', 'caja_chica', 'cotizacion', 'backorder'));

-- ── 1. Backorder ─────────────────────────────────────────────────────────────
create table public.backorders (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null default public.mi_empresa() references public.empresas(id),
  numero        int not null,
  proveedor_id  bigint not null references public.proveedores(id),
  moneda        text not null check (moneda in ('DOP', 'USD')),
  estado        text not null default 'abierto' check (estado in ('abierto', 'cerrado')),
  notas         text,
  creado_por    uuid default auth.uid(),
  creado_en     timestamptz not null default now(),
  unique (empresa_id, numero)
);
create unique index backorders_uno_abierto on public.backorders (empresa_id, proveedor_id) where estado = 'abierto';

create table public.backorder_lineas (
  id            bigint generated always as identity primary key,
  backorder_id  bigint not null references public.backorders(id),
  empresa_id    bigint not null references public.empresas(id),
  pieza_id      bigint not null references public.piezas(id),
  cantidad      int not null check (cantidad > 0),
  despachada    int not null default 0 check (despachada >= 0 and despachada <= cantidad),
  notas         text,
  agregado_por  uuid default auth.uid(),
  agregado_en   timestamptz not null default now(),
  unique (backorder_id, pieza_id)
);
create table public.backorder_costos (                -- precio acordado (moneda del backorder): solo «costos»
  linea_id      bigint primary key references public.backorder_lineas(id) on delete cascade,
  empresa_id    bigint not null references public.empresas(id),
  precio        numeric(12,2) not null check (precio >= 0)
);

alter table public.cotizacion_lineas
  add column if not exists backorder_linea_id bigint references public.backorder_lineas(id),
  add column if not exists adjudicada_a bigint references public.proveedores(id),
  add column if not exists adjudicada_en timestamptz;

-- ── 2. Orden de compra «ordenada» (en camino) ───────────────────────────────
alter table public.entradas drop constraint entradas_estado_check;
alter table public.entradas add constraint entradas_estado_check
  check (estado in ('borrador', 'ordenada', 'pendiente_costo', 'costeada', 'anulada'));
alter table public.entradas
  add column if not exists moneda       text not null default 'DOP' check (moneda in ('DOP', 'USD')),
  add column if not exists tasa         numeric(12,4) check (tasa > 0),
  add column if not exists llegada      date,
  add column if not exists backorder_id bigint references public.backorders(id),
  add column if not exists ordenada_por uuid,
  add column if not exists ordenada_en  timestamptz;
alter table public.entradas_lineas add column if not exists backorder_linea_id bigint references public.backorder_lineas(id);
alter table public.entradas_costos add column if not exists costo_moneda numeric(12,2) check (costo_moneda >= 0);
alter table public.entradas_costos alter column costo_unitario drop not null;   -- la ordenada en USD aún no tiene costo en pesos

-- ── 3. Funciones ─────────────────────────────────────────────────────────────
create function public._compras_permiso() returns bigint
language plpgsql stable security definer set search_path = public as $$
declare v bigint := mi_empresa();
begin
  if v is null or not tengo_permiso('entradas') or not tengo_permiso('costos') then
    raise exception 'Necesita los permisos de compras (entradas) y de costos';
  end if;
  return v;
end $$;

/** Backorder abierto del proveedor (lo crea si no hay). */
create function public._backorder_abierto(p_emp bigint, p_proveedor bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint; v_moneda text;
begin
  select id into v from backorders where empresa_id = p_emp and proveedor_id = p_proveedor and estado = 'abierto' for update;
  if v is null then
    select moneda into v_moneda from proveedores where id = p_proveedor and empresa_id = p_emp;
    if not found then raise exception 'El proveedor no existe'; end if;
    insert into backorders (empresa_id, numero, proveedor_id, moneda)
    values (p_emp, _siguiente(p_emp, 'backorder'), p_proveedor, v_moneda) returning id into v;
  end if;
  return v;
end $$;

/** Suma la pieza al backorder abierto del proveedor; si ya estaba, suma la cantidad y deja el precio nuevo. */
create function public._backorder_sumar(p_emp bigint, p_proveedor bigint, p_pieza bigint, p_cantidad int, p_precio numeric,
                                        p_notas text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_bo bigint := _backorder_abierto(p_emp, p_proveedor); v_lin bigint;
begin
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
  if p_precio is not null and p_precio < 0 then raise exception 'El precio no puede ser negativo'; end if;
  insert into backorder_lineas (backorder_id, empresa_id, pieza_id, cantidad, notas)
  values (v_bo, p_emp, p_pieza, p_cantidad, nullif(btrim(p_notas), ''))
  on conflict (backorder_id, pieza_id) do update
    set cantidad = backorder_lineas.cantidad + excluded.cantidad,
        notas = coalesce(excluded.notas, backorder_lineas.notas)
  returning id into v_lin;
  if p_precio is not null then
    insert into backorder_costos (linea_id, empresa_id, precio) values (v_lin, p_emp, round(p_precio, 2))
    on conflict (linea_id) do update set precio = excluded.precio;
  end if;
  return v_lin;
end $$;

/**
 * Envía piezas de una cotización al backorder: [{linea_id, proveedor_id, cantidad?}]. La cantidad es la de la
 * cotización si no se da; el precio, el que cotizó ese proveedor. Cuando todas las piezas tienen proveedor,
 * la cotización se cierra sola.
 */
create function public.cotizacion_adjudicar(p_cotizacion bigint, p_lineas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); e jsonb; l cotizacion_lineas%rowtype; v_prov bigint; v_cant int;
  v_precio numeric; v_bol bigint; v_n int := 0; v_cerrada boolean := false;
begin
  if not exists (select 1 from cotizaciones where id = p_cotizacion and empresa_id = v_emp) then
    raise exception 'La cotización no existe';
  end if;
  if jsonb_typeof(p_lineas) is distinct from 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Elija al menos una pieza y su proveedor';
  end if;
  for e in select * from jsonb_array_elements(p_lineas) loop
    select * into l from cotizacion_lineas where id = (e ->> 'linea_id')::bigint and cotizacion_id = p_cotizacion for update;
    if not found then raise exception 'Una de las piezas no está en esta cotización'; end if;
    if l.backorder_linea_id is not null then
      raise exception 'La pieza % ya se envió al backorder', (select referencia from piezas where id = l.pieza_id);
    end if;
    v_prov := (e ->> 'proveedor_id')::bigint;
    if v_prov is null or not exists (select 1 from proveedores where id = v_prov and empresa_id = v_emp) then
      raise exception 'Elija el proveedor de %', (select referencia from piezas where id = l.pieza_id);
    end if;
    v_cant := coalesce((e ->> 'cantidad')::int, l.cantidad);
    select precio into v_precio from cotizacion_respuestas where linea_id = l.id and proveedor_id = v_prov;
    v_bol := _backorder_sumar(v_emp, v_prov, l.pieza_id, v_cant, v_precio, l.notas);
    update cotizacion_lineas set backorder_linea_id = v_bol, adjudicada_a = v_prov, adjudicada_en = now() where id = l.id;
    v_n := v_n + 1;
  end loop;
  if not exists (select 1 from cotizacion_lineas where cotizacion_id = p_cotizacion and backorder_linea_id is null) then
    update cotizaciones set estado = 'cerrada', cerrada_en = now(), cerrada_por = auth.uid()
     where id = p_cotizacion and estado = 'abierta';
    v_cerrada := found;
  end if;
  return jsonb_build_object('enviadas', v_n, 'cotizacion_cerrada', v_cerrada);
end $$;

-- Lo que ya se mandó al backorder no se cambia ni se quita de la cotización.
create or replace function public._cotizacion_linea(p_linea bigint) returns cotizacion_lineas
language plpgsql security definer set search_path = public as $$
declare l cotizacion_lineas%rowtype; v_estado text;
begin
  if not tengo_permiso('entradas') then raise exception 'No tiene permiso para cotizar'; end if;
  select * into l from cotizacion_lineas where id = p_linea and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La línea de la cotización no existe'; end if;
  select estado into v_estado from cotizaciones where id = l.cotizacion_id;
  if v_estado <> 'abierta' then raise exception 'La cotización ya está cerrada'; end if;
  if l.backorder_linea_id is not null then raise exception 'Esa pieza ya se envió al backorder: cámbiela allí'; end if;
  return l;
end $$;

/** Agrega una pieza directo al backorder de un proveedor (sin cotización). */
create function public.backorder_agregar(p_proveedor bigint, p_pieza bigint, p_cantidad int, p_precio numeric default null,
                                         p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); v_lin bigint;
begin
  if not exists (select 1 from piezas where id = p_pieza and empresa_id = v_emp) then raise exception 'La pieza no existe'; end if;
  v_lin := _backorder_sumar(v_emp, p_proveedor, p_pieza, p_cantidad, p_precio, p_notas);
  return jsonb_build_object('linea_id', v_lin, 'backorder_id', (select backorder_id from backorder_lineas where id = v_lin));
end $$;

/** Cambia cantidad y precio de una línea (la cantidad no baja de lo ya despachado). */
create function public.backorder_cambiar(p_linea bigint, p_cantidad int, p_precio numeric) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); l backorder_lineas%rowtype;
begin
  select * into l from backorder_lineas where id = p_linea and empresa_id = v_emp for update;
  if not found then raise exception 'La línea del backorder no existe'; end if;
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
  if p_cantidad < l.despachada then
    raise exception 'Ya se despacharon %: la cantidad no puede ser menor', l.despachada;
  end if;
  if p_precio is not null and p_precio < 0 then raise exception 'El precio no puede ser negativo'; end if;
  update backorder_lineas set cantidad = p_cantidad where id = l.id;
  if p_precio is null then
    delete from backorder_costos where linea_id = l.id;
  else
    insert into backorder_costos (linea_id, empresa_id, precio) values (l.id, v_emp, round(p_precio, 2))
    on conflict (linea_id) do update set precio = excluded.precio;
  end if;
end $$;

/** Quita lo pendiente de una línea (lo despachado se queda). */
create function public.backorder_quitar(p_linea bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); l backorder_lineas%rowtype;
begin
  select * into l from backorder_lineas where id = p_linea and empresa_id = v_emp for update;
  if not found then raise exception 'La línea del backorder no existe'; end if;
  if l.cantidad = l.despachada then raise exception 'Esa pieza no tiene nada pendiente'; end if;
  if l.despachada = 0 then
    update cotizacion_lineas set backorder_linea_id = null, adjudicada_a = null, adjudicada_en = null where backorder_linea_id = l.id;
    delete from backorder_lineas where id = l.id;
  else
    update backorder_lineas set cantidad = despachada where id = l.id;
  end if;
end $$;

/**
 * Cruce del packing list / factura del proveedor contra su backorder (no escribe nada).
 * p_filas: [{referencia, codigo, cantidad, precio}]. Cruza por referencia o por el código del suplidor.
 * Devuelve: viene (con lo pendiente, el precio acordado y el del documento), queda (lo que sigue pendiente),
 * no_encontradas (no están pendientes en este backorder) y problemas (cantidades que no cuadran).
 */
create function public.backorder_cruzar(p_backorder bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := _compras_permiso(); b backorders%rowtype; f jsonb; v_lin bigint; v_ref text; v_cod text;
  v_cant numeric; v_precio numeric; v_no jsonb := '[]'::jsonb; v_prob jsonb := '[]'::jsonb;
begin
  select * into b from backorders where id = p_backorder and empresa_id = v_emp;
  if not found then raise exception 'El backorder no existe'; end if;
  if jsonb_typeof(p_filas) is distinct from 'array' or jsonb_array_length(p_filas) = 0 then raise exception 'El archivo no trae filas'; end if;

  create temp table if not exists _cruce (linea_id bigint primary key, cantidad int, precio numeric) on commit drop;
  truncate _cruce;
  for f in select * from jsonb_array_elements(p_filas) loop
    v_ref := nullif(btrim(f ->> 'referencia'), '');
    v_cod := nullif(upper(btrim(f ->> 'codigo')), '');
    begin
      v_cant := nullif(f ->> 'cantidad', '')::numeric;
      v_precio := nullif(f ->> 'precio', '')::numeric;
    exception when others then
      raise exception 'Fila de %: la cantidad o el precio no es un número', coalesce(v_ref, v_cod);
    end;
    if v_cant is null or v_cant = 0 then continue; end if;             -- sin cantidad: no viene
    if v_cant < 0 or v_cant <> trunc(v_cant) then
      raise exception 'Fila de %: la cantidad debe ser un número entero', coalesce(v_ref, v_cod);
    end if;
    v_lin := null;
    if v_ref is not null then
      select l.id into v_lin from backorder_lineas l join piezas p on p.id = l.pieza_id
       where l.backorder_id = b.id and p.ref_clave = clave_codigo(v_ref);
    end if;
    if v_lin is null and v_cod is not null then
      select l.id into v_lin from backorder_lineas l join piezas_proveedor pp on pp.pieza_id = l.pieza_id and pp.proveedor_id = b.proveedor_id
       where l.backorder_id = b.id and pp.codigo_clave = clave_codigo(v_cod) limit 1;
    end if;
    if v_lin is null or not exists (select 1 from backorder_lineas where id = v_lin and cantidad > despachada) then
      v_no := v_no || jsonb_build_array(jsonb_build_object('referencia', coalesce(v_ref, v_cod), 'cantidad', v_cant, 'precio', v_precio));
      continue;
    end if;
    insert into _cruce values (v_lin, v_cant::int, v_precio)
    on conflict (linea_id) do update set cantidad = _cruce.cantidad + excluded.cantidad, precio = coalesce(excluded.precio, _cruce.precio);
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('referencia', p.referencia, 'pendiente', l.cantidad - l.despachada, 'viene', c.cantidad)
                            order by p.referencia), '[]')
    into v_prob
    from _cruce c join backorder_lineas l on l.id = c.linea_id join piezas p on p.id = l.pieza_id
   where c.cantidad > l.cantidad - l.despachada;

  return jsonb_build_object(
    'viene', (select coalesce(jsonb_agg(jsonb_build_object(
                'linea_id', l.id, 'pieza_id', p.id, 'referencia', p.referencia, 'nombre', p.nombre,
                'pendiente', l.cantidad - l.despachada, 'cantidad', c.cantidad,
                'precio_acordado', bc.precio, 'precio', coalesce(c.precio, bc.precio),
                'cambio_precio', c.precio is not null and bc.precio is not null and c.precio <> bc.precio) order by p.referencia), '[]')
                from _cruce c join backorder_lineas l on l.id = c.linea_id join piezas p on p.id = l.pieza_id
                left join backorder_costos bc on bc.linea_id = l.id),
    'queda', (select coalesce(jsonb_agg(jsonb_build_object(
                'linea_id', l.id, 'referencia', p.referencia, 'nombre', p.nombre,
                'queda', l.cantidad - l.despachada - coalesce(c.cantidad, 0)) order by p.referencia), '[]')
                from backorder_lineas l join piezas p on p.id = l.pieza_id left join _cruce c on c.linea_id = l.id
               where l.backorder_id = b.id and l.cantidad - l.despachada - coalesce(c.cantidad, 0) > 0),
    'no_encontradas', v_no,
    'problemas', v_prob);
end $$;

/**
 * Con el packing list / factura: crea la ORDEN DE COMPRA «ordenada» (en camino) con lo que viene y lo descuenta
 * del pendiente del backorder. Lo que no se reconoce no entra. Si viene más de lo pendiente, no se crea nada.
 */
create function public.backorder_ordenar(p_backorder bigint, p_filas jsonb, p_documento text, p_llegada date,
                                         p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); b backorders%rowtype; r jsonb; v_id bigint; v_num int; x record; v_lin bigint;
begin
  select * into b from backorders where id = p_backorder and empresa_id = v_emp for update;
  if not found then raise exception 'El backorder no existe'; end if;
  if nullif(btrim(p_documento), '') is null then raise exception 'Escriba el número de la factura o packing list del proveedor'; end if;
  r := backorder_cruzar(p_backorder, p_filas);
  if jsonb_array_length(r -> 'problemas') > 0 then
    raise exception 'Viene más de lo pendiente en: %. Aumente la cantidad en el backorder o corrija el archivo',
      (select string_agg((e ->> 'referencia') || ' (pendiente ' || (e ->> 'pendiente') || ', viene ' || (e ->> 'viene') || ')', ', ')
         from jsonb_array_elements(r -> 'problemas') e);
  end if;
  if jsonb_array_length(r -> 'viene') = 0 then raise exception 'Nada del archivo está pendiente en este backorder'; end if;

  v_num := _siguiente(v_emp, 'entrada');
  insert into entradas (empresa_id, numero, proveedor_id, documento, notas, estado, moneda, llegada, backorder_id, ordenada_por, ordenada_en)
  values (v_emp, v_num, b.proveedor_id, btrim(p_documento), nullif(btrim(p_notas), ''), 'ordenada', b.moneda, p_llegada, b.id, auth.uid(), now())
  returning id into v_id;

  for x in select (e ->> 'linea_id')::bigint as linea_id, (e ->> 'pieza_id')::bigint as pieza_id,
                  (e ->> 'cantidad')::int as cantidad, (e ->> 'precio')::numeric as precio
             from jsonb_array_elements(r -> 'viene') e loop
    insert into entradas_lineas (entrada_id, empresa_id, pieza_id, cantidad, backorder_linea_id)
    values (v_id, v_emp, x.pieza_id, x.cantidad, x.linea_id) returning id into v_lin;
    if x.precio is not null then
      insert into entradas_costos (linea_id, empresa_id, costo_moneda, costo_unitario)
      values (v_lin, v_emp, round(x.precio, 2), case when b.moneda = 'DOP' then round(x.precio, 2) end);
    end if;
    update backorder_lineas set despachada = despachada + x.cantidad where id = x.linea_id;
  end loop;

  return jsonb_build_object('id', v_id, 'numero', v_num, 'lineas', jsonb_array_length(r -> 'viene'),
                            'unidades', (select sum(cantidad) from entradas_lineas where entrada_id = v_id));
end $$;

/** Anula una orden ordenada (aún no recibida): lo que traía vuelve a quedar pendiente en el backorder. */
create function public.ordenada_anular(p_orden bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _compras_permiso(); v entradas%rowtype;
begin
  select * into v from entradas where id = p_orden and empresa_id = v_emp for update;
  if not found then raise exception 'La orden no existe'; end if;
  if v.estado <> 'ordenada' then raise exception 'Solo se anula así una orden ordenada (en camino)'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  update backorder_lineas bl set despachada = bl.despachada - l.cantidad
    from entradas_lineas l where l.entrada_id = p_orden and l.backorder_linea_id = bl.id;
  update entradas set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_orden;
end $$;

/** Detalle del backorder para la pantalla: precio solo con «costos»; código del suplidor y última vez agregada. */
create function public.backorder_detalle(p_backorder bigint) returns table (
  linea_id bigint, pieza_id bigint, referencia text, codigo text, nombre text, marca text, modelo text,
  anio_desde smallint, anio_hasta smallint, cantidad int, despachada int, pendiente int, precio numeric,
  existencia int, notas text, agregado_en timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos'); b backorders%rowtype;
begin
  if v_emp is null or not tengo_permiso('entradas', 'costos') then raise exception 'No tiene permiso para ver backorders'; end if;
  select * into b from backorders where id = p_backorder and empresa_id = v_emp;
  if not found then raise exception 'El backorder no existe'; end if;
  return query
  select l.id, p.id, p.referencia, pp.codigo, p.nombre, coalesce(ma.codigo, ma.nombre), mo.nombre, p.anio_desde, p.anio_hasta,
         l.cantidad, l.despachada, l.cantidad - l.despachada, case when v_costos then bc.precio end, p.existencia, l.notas, l.agregado_en
    from backorder_lineas l
    join piezas p on p.id = l.pieza_id
    left join marcas ma on ma.id = p.marca_id
    left join modelos mo on mo.id = p.modelo_id
    left join backorder_costos bc on bc.linea_id = l.id
    left join piezas_proveedor pp on pp.pieza_id = p.id and pp.proveedor_id = b.proveedor_id
   where l.backorder_id = p_backorder
   order by l.agregado_en, l.id;
end $$;

-- Lista de backorders con sus pendientes (el monto solo sale con «costos»).
create view public.vista_backorders with (security_invoker = true) as
select b.id, b.empresa_id, b.numero, b.proveedor_id, pr.nombre as proveedor, b.moneda, b.estado, b.creado_en,
       count(l.id) filter (where l.cantidad > l.despachada)::int as piezas_pendientes,
       coalesce(sum(l.cantidad - l.despachada), 0)::int as unidades_pendientes,
       coalesce(sum(l.despachada), 0)::int as unidades_despachadas,
       max(l.agregado_en) as ultimo_agregado,
       (select sum((l2.cantidad - l2.despachada) * bc.precio) from backorder_lineas l2 join backorder_costos bc on bc.linea_id = l2.id
         where l2.backorder_id = b.id) as monto_pendiente
  from backorders b
  join proveedores pr on pr.id = b.proveedor_id
  left join backorder_lineas l on l.backorder_id = b.id
 group by b.id, pr.nombre;

-- La lista de órdenes ahora trae moneda, llegada y backorder.
create or replace view public.vista_ordenes with (security_invoker = true) as
select e.id, e.empresa_id, e.numero, e.fecha, e.estado, e.documento, e.notas, e.creado_en, e.enviada_en,
       e.proveedor_id, pr.nombre as proveedor, u.nombre as creado_nombre, ue.nombre as enviada_nombre,
       t.lineas, t.unidades, t.total_venta,
       (select sum(l.cantidad * c.costo_unitario) from entradas_lineas l join entradas_costos c on c.linea_id = l.id
         where l.entrada_id = e.id) as total_costo,
       e.moneda, e.tasa, e.llegada, e.backorder_id, e.ordenada_en,
       (select sum(l.cantidad * c.costo_moneda) from entradas_lineas l join entradas_costos c on c.linea_id = l.id
         where l.entrada_id = e.id) as total_moneda
from entradas e
left join proveedores pr on pr.id = e.proveedor_id
left join usuarios u on u.user_id = e.creado_por
left join usuarios ue on ue.user_id = e.enviada_por
cross join lateral (
  select count(*)::int as lineas, coalesce(sum(l.cantidad), 0)::int as unidades,
         sum(l.cantidad * l.precio_nuevo) as total_venta
  from entradas_lineas l where l.entrada_id = e.id) t;

-- ── 4. Seguridad ─────────────────────────────────────────────────────────────
alter table public.backorders        enable row level security;
alter table public.backorder_lineas  enable row level security;
alter table public.backorder_costos  enable row level security;
create policy bo_sel  on public.backorders       for select to authenticated using (empresa_id = mi_empresa());
create policy bol_sel on public.backorder_lineas for select to authenticated using (empresa_id = mi_empresa());
create policy boc_sel on public.backorder_costos for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('costos'));

revoke all on public.backorders, public.backorder_lineas, public.backorder_costos from anon, authenticated;
grant select on public.backorders, public.backorder_lineas, public.backorder_costos, public.vista_backorders to authenticated;
grant select on public.vista_ordenes to authenticated;

revoke all on function public._compras_permiso(), public._backorder_abierto(bigint, bigint),
                       public._backorder_sumar(bigint, bigint, bigint, int, numeric, text) from public, anon, authenticated;
revoke all on function public.cotizacion_adjudicar(bigint, jsonb), public.backorder_agregar(bigint, bigint, int, numeric, text),
                       public.backorder_cambiar(bigint, int, numeric), public.backorder_quitar(bigint),
                       public.backorder_cruzar(bigint, jsonb), public.backorder_ordenar(bigint, jsonb, text, date, text),
                       public.ordenada_anular(bigint, text), public.backorder_detalle(bigint) from public, anon;
grant execute on function public.cotizacion_adjudicar(bigint, jsonb), public.backorder_agregar(bigint, bigint, int, numeric, text),
                          public.backorder_cambiar(bigint, int, numeric), public.backorder_quitar(bigint),
                          public.backorder_cruzar(bigint, jsonb), public.backorder_ordenar(bigint, jsonb, text, date, text),
                          public.ordenada_anular(bigint, text), public.backorder_detalle(bigint) to authenticated;
