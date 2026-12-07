-- ════════════════════════════════════════════════════════════════════════════
-- 0020 · Compras, fase 1: proveedores completos, código del suplidor y cotizaciones
--
--   - Proveedor: contacto, correo, dirección, país, origen (nacional / importado), moneda y días de crédito.
--   - Código del suplidor por pieza (piezas_proveedor): el proveedor manda sus documentos con SU código
--     (HY4008718R, SY-CA19-03…); con esto su Excel cuadra solo.
--   - Lista «A cotizar»: UNA cotización abierta por empresa. Desde el buscador (modo Administración) se
--     agrega la pieza con su cantidad. Se cierra para empezar otra.
--   - Respuesta del proveedor: se carga su Excel (mismo formato que se le envió). Cruza por referencia o
--     por su código. Volver a cargar el del mismo proveedor reemplaza su respuesta.
--   - Los precios de las respuestas son costo: solo los ve quien tiene el permiso «costos».
--   Permiso: «entradas» (compras); cargar respuestas pide además «costos».
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Proveedores ───────────────────────────────────────────────────────────
alter table public.proveedores
  add column if not exists contacto     text,
  add column if not exists correo       text,
  add column if not exists direccion    text,
  add column if not exists pais         text,
  add column if not exists origen       text not null default 'nacional' check (origen in ('nacional', 'importado')),
  add column if not exists moneda       text not null default 'DOP' check (moneda in ('DOP', 'USD')),
  add column if not exists dias_credito int  not null default 0 check (dias_credito >= 0);

grant insert (nombre, rnc, telefono, notas, contacto, correo, direccion, pais, origen, moneda, dias_credito),
      update (nombre, rnc, telefono, notas, activo, contacto, correo, direccion, pais, origen, moneda, dias_credito)
  on public.proveedores to authenticated;

-- ── 2. Código del suplidor por pieza ─────────────────────────────────────────
create table public.piezas_proveedor (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null default public.mi_empresa() references public.empresas(id),
  pieza_id      bigint not null references public.piezas(id),
  proveedor_id  bigint not null references public.proveedores(id),
  codigo        text not null check (btrim(codigo) <> ''),
  codigo_clave  text generated always as (public.clave_codigo(codigo)) stored,
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid default auth.uid(),
  unique (pieza_id, proveedor_id)
);
create index piezas_proveedor_codigo on public.piezas_proveedor (empresa_id, proveedor_id, codigo_clave);

/** Guarda (o quita, con código vacío) el código que usa un proveedor para una pieza. */
create function public.pieza_proveedor_codigo(p_pieza bigint, p_proveedor bigint, p_codigo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa();
begin
  if v_emp is null or not tengo_permiso('entradas') then raise exception 'No tiene permiso para cambiar códigos de proveedores'; end if;
  if not exists (select 1 from piezas where id = p_pieza and empresa_id = v_emp) then raise exception 'La pieza no existe'; end if;
  if not exists (select 1 from proveedores where id = p_proveedor and empresa_id = v_emp) then raise exception 'El proveedor no existe'; end if;
  if nullif(btrim(p_codigo), '') is null then
    delete from piezas_proveedor where pieza_id = p_pieza and proveedor_id = p_proveedor;
  else
    insert into piezas_proveedor (empresa_id, pieza_id, proveedor_id, codigo)
    values (v_emp, p_pieza, p_proveedor, upper(btrim(p_codigo)))
    on conflict (pieza_id, proveedor_id) do update
      set codigo = excluded.codigo, actualizado_en = now(), actualizado_por = auth.uid();
  end if;
end $$;

-- ── 3. Cotizaciones ──────────────────────────────────────────────────────────
alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma', 'asiento', 'pago_proveedor', 'caja_chica', 'cotizacion'));

create table public.cotizaciones (
  id           bigint generated always as identity primary key,
  empresa_id   bigint not null default public.mi_empresa() references public.empresas(id),
  numero       int not null,
  fecha        date not null default (now() at time zone 'America/Santo_Domingo')::date,
  estado       text not null default 'abierta' check (estado in ('abierta', 'cerrada')),
  notas        text,
  creado_por   uuid default auth.uid(),
  creado_en    timestamptz not null default now(),
  cerrada_por  uuid,
  cerrada_en   timestamptz,
  unique (empresa_id, numero)
);
create unique index cotizaciones_una_abierta on public.cotizaciones (empresa_id) where estado = 'abierta';

create table public.cotizacion_lineas (
  id             bigint generated always as identity primary key,
  cotizacion_id  bigint not null references public.cotizaciones(id),
  empresa_id     bigint not null references public.empresas(id),
  pieza_id       bigint not null references public.piezas(id),
  cantidad       int not null check (cantidad > 0),
  notas          text,
  agregado_por   uuid default auth.uid(),
  agregado_en    timestamptz not null default now(),
  unique (cotizacion_id, pieza_id)
);

create table public.cotizacion_respuestas (
  id             bigint generated always as identity primary key,
  cotizacion_id  bigint not null references public.cotizaciones(id),
  empresa_id     bigint not null references public.empresas(id),
  proveedor_id   bigint not null references public.proveedores(id),
  linea_id       bigint not null references public.cotizacion_lineas(id) on delete cascade,
  precio         numeric(12,2) not null check (precio >= 0),
  moneda         text not null check (moneda in ('DOP', 'USD')),
  disponible     int check (disponible >= 0),
  notas          text,
  cargado_por    uuid default auth.uid(),
  cargado_en     timestamptz not null default now(),
  unique (linea_id, proveedor_id)
);
create index on public.cotizacion_respuestas (cotizacion_id, proveedor_id);

/** La cotización abierta de mi empresa (la crea si no hay). */
create function public._cotizacion_abierta(p_emp bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  select id into v from cotizaciones where empresa_id = p_emp and estado = 'abierta' for update;
  if v is null then
    insert into cotizaciones (empresa_id, numero) values (p_emp, _siguiente(p_emp, 'cotizacion')) returning id into v;
  end if;
  return v;
end $$;

/** Agrega la pieza a la lista «A cotizar» con esa cantidad (si ya estaba, la cambia). */
create function public.cotizar_agregar(p_pieza bigint, p_cantidad int, p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_cot bigint; v_lin bigint; v_antes int;
begin
  if v_emp is null or not tengo_permiso('entradas') then raise exception 'No tiene permiso para cotizar'; end if;
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
  if not exists (select 1 from piezas where id = p_pieza and empresa_id = v_emp) then raise exception 'La pieza no existe'; end if;
  v_cot := _cotizacion_abierta(v_emp);
  select id, cantidad into v_lin, v_antes from cotizacion_lineas where cotizacion_id = v_cot and pieza_id = p_pieza;
  if v_lin is null then
    insert into cotizacion_lineas (cotizacion_id, empresa_id, pieza_id, cantidad, notas)
    values (v_cot, v_emp, p_pieza, p_cantidad, nullif(btrim(p_notas), '')) returning id into v_lin;
  else
    update cotizacion_lineas set cantidad = p_cantidad, notas = coalesce(nullif(btrim(p_notas), ''), notas) where id = v_lin;
  end if;
  return jsonb_build_object('cotizacion_id', v_cot, 'numero', (select numero from cotizaciones where id = v_cot),
                            'linea_id', v_lin, 'cantidad', p_cantidad, 'antes', v_antes);
end $$;

/** Línea de la cotización abierta de mi empresa (para cambiarla o quitarla). */
create function public._cotizacion_linea(p_linea bigint) returns cotizacion_lineas
language plpgsql security definer set search_path = public as $$
declare l cotizacion_lineas%rowtype; v_estado text;
begin
  if not tengo_permiso('entradas') then raise exception 'No tiene permiso para cotizar'; end if;
  select * into l from cotizacion_lineas where id = p_linea and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La línea de la cotización no existe'; end if;
  select estado into v_estado from cotizaciones where id = l.cotizacion_id;
  if v_estado <> 'abierta' then raise exception 'La cotización ya está cerrada'; end if;
  return l;
end $$;

create function public.cotizar_cambiar(p_linea bigint, p_cantidad int, p_notas text default null) returns void
language plpgsql security definer set search_path = public as $$
declare l cotizacion_lineas%rowtype := _cotizacion_linea(p_linea);
begin
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
  update cotizacion_lineas set cantidad = p_cantidad, notas = nullif(btrim(p_notas), '') where id = l.id;
end $$;

/** Quita la pieza de la lista (con lo que hayan respondido por ella). */
create function public.cotizar_quitar(p_linea bigint) returns void
language plpgsql security definer set search_path = public as $$
declare l cotizacion_lineas%rowtype := _cotizacion_linea(p_linea);
begin
  delete from cotizacion_lineas where id = l.id;
end $$;

/** Cierra la cotización abierta: la próxima pieza que se agregue empieza otra. */
create function public.cotizacion_cerrar(p_cotizacion bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_estado text;
begin
  if not tengo_permiso('entradas') then raise exception 'No tiene permiso para cotizar'; end if;
  select estado into v_estado from cotizaciones where id = p_cotizacion and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La cotización no existe'; end if;
  if v_estado <> 'abierta' then raise exception 'La cotización ya está cerrada'; end if;
  if not exists (select 1 from cotizacion_lineas where cotizacion_id = p_cotizacion) then
    raise exception 'La cotización no tiene piezas';
  end if;
  update cotizaciones set estado = 'cerrada', cerrada_en = now(), cerrada_por = auth.uid() where id = p_cotizacion;
end $$;

/**
 * Carga la respuesta de un proveedor (filas de su Excel: [{referencia, codigo, precio, disponible, notas}]).
 * Cruza cada fila con la cotización por referencia o por el código del suplidor; guarda el código que traiga.
 * Reemplaza la respuesta anterior de ese proveedor. Devuelve cuántas cargó y cuáles no encontró.
 */
create function public.cotizacion_respuesta_cargar(p_cotizacion bigint, p_proveedor bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); pr proveedores%rowtype; f jsonb; v_lin bigint; v_pieza bigint;
  v_ref text; v_cod text; v_precio numeric; v_disp numeric;
  v_cargadas int := 0; v_sin_precio int := 0; v_no jsonb := '[]'::jsonb; v_codigos int := 0;
begin
  if v_emp is null or not tengo_permiso('entradas') or not tengo_permiso('costos') then
    raise exception 'No tiene permiso para cargar cotizaciones de proveedores';
  end if;
  if not exists (select 1 from cotizaciones where id = p_cotizacion and empresa_id = v_emp) then
    raise exception 'La cotización no existe';
  end if;
  select * into pr from proveedores where id = p_proveedor and empresa_id = v_emp;
  if not found then raise exception 'El proveedor no existe'; end if;
  if jsonb_typeof(p_filas) is distinct from 'array' or jsonb_array_length(p_filas) = 0 then
    raise exception 'El archivo no trae filas';
  end if;

  delete from cotizacion_respuestas where cotizacion_id = p_cotizacion and proveedor_id = p_proveedor;

  for f in select * from jsonb_array_elements(p_filas) loop
    v_ref := nullif(btrim(f ->> 'referencia'), '');
    v_cod := nullif(upper(btrim(f ->> 'codigo')), '');
    v_lin := null; v_pieza := null;
    if v_ref is not null then
      select l.id, l.pieza_id into v_lin, v_pieza from cotizacion_lineas l join piezas p on p.id = l.pieza_id
       where l.cotizacion_id = p_cotizacion and p.ref_clave = clave_codigo(v_ref);
    end if;
    if v_lin is null and v_cod is not null then
      select l.id, l.pieza_id into v_lin, v_pieza from cotizacion_lineas l join piezas_proveedor pp on pp.pieza_id = l.pieza_id
       where l.cotizacion_id = p_cotizacion and pp.proveedor_id = p_proveedor and pp.codigo_clave = clave_codigo(v_cod)
       limit 1;
    end if;
    if v_lin is null then
      v_no := v_no || jsonb_build_array(coalesce(v_ref, v_cod, '(sin referencia)'));
      continue;
    end if;

    if v_cod is not null then
      insert into piezas_proveedor (empresa_id, pieza_id, proveedor_id, codigo) values (v_emp, v_pieza, p_proveedor, v_cod)
      on conflict (pieza_id, proveedor_id) do update set codigo = excluded.codigo, actualizado_en = now(), actualizado_por = auth.uid()
      where piezas_proveedor.codigo is distinct from excluded.codigo;
      if found then v_codigos := v_codigos + 1; end if;
    end if;

    begin
      v_precio := nullif(f ->> 'precio', '')::numeric;
      v_disp := nullif(f ->> 'disponible', '')::numeric;
    exception when others then
      raise exception 'Fila de %: el precio o la cantidad disponible no es un número', coalesce(v_ref, v_cod);
    end;
    if v_precio is null then v_sin_precio := v_sin_precio + 1; continue; end if;
    if v_precio < 0 then raise exception 'Fila de %: el precio no puede ser negativo', coalesce(v_ref, v_cod); end if;

    insert into cotizacion_respuestas (cotizacion_id, empresa_id, proveedor_id, linea_id, precio, moneda, disponible, notas)
    values (p_cotizacion, v_emp, p_proveedor, v_lin, round(v_precio, 2), pr.moneda,
            case when v_disp is null then null else greatest(round(v_disp), 0)::int end, nullif(btrim(f ->> 'notas'), ''))
    on conflict (linea_id, proveedor_id) do update
      set precio = excluded.precio, disponible = excluded.disponible, notas = excluded.notas;
    v_cargadas := v_cargadas + 1;
  end loop;

  return jsonb_build_object('cargadas', v_cargadas, 'sin_precio', v_sin_precio, 'no_encontradas', v_no, 'codigos', v_codigos);
end $$;

/**
 * Detalle de una cotización para la pantalla y el Excel: pieza, existencia, ventas de los últimos 12 meses
 * (total y por mes, del más viejo al actual), último costo (solo con «costos») y códigos de cada proveedor.
 */
create function public.cotizacion_detalle(p_cotizacion bigint) returns table (
  linea_id bigint, pieza_id bigint, referencia text, codigo_alterno text, nombre text, marca text, modelo text,
  anio_desde smallint, anio_hasta smallint, calidad text, existencia int, disponible int, cantidad int, notas text,
  ventas_12m int, ventas_meses int[], costo numeric, codigos jsonb)
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos');
        v_mes date := date_trunc('month', (now() at time zone 'America/Santo_Domingo'))::date;
begin
  if v_emp is null or not tengo_permiso('entradas', 'costos') then raise exception 'No tiene permiso para ver cotizaciones'; end if;
  if not exists (select 1 from cotizaciones c where c.id = p_cotizacion and c.empresa_id = v_emp) then
    raise exception 'La cotización no existe';
  end if;
  return query
  select l.id, p.id, p.referencia, p.codigo_alterno, p.nombre, coalesce(ma.codigo, ma.nombre), mo.nombre, p.anio_desde, p.anio_hasta, p.calidad,
         p.existencia, p.existencia - p.retenido, l.cantidad, l.notas,
         coalesce(v.total, 0)::int,
         coalesce(v.meses, array_fill(0, array[12])),
         case when v_costos then pc.costo end,
         coalesce((select jsonb_object_agg(pp.proveedor_id::text, pp.codigo) from piezas_proveedor pp where pp.pieza_id = p.id), '{}'::jsonb)
    from cotizacion_lineas l
    join piezas p on p.id = l.pieza_id
    left join marcas ma on ma.id = p.marca_id
    left join modelos mo on mo.id = p.modelo_id
    left join piezas_costos pc on pc.pieza_id = p.id
    left join lateral (
      select sum(x.n) as total, array_agg(x.n order by x.k) as meses
        from (select k, coalesce((select -sum(m.d_existencia) from movimientos m
                                   where m.pieza_id = p.id and m.tipo in ('salida', 'devolucion')
                                     and m.fecha >= (v_mes - make_interval(months => 11 - k)) at time zone 'America/Santo_Domingo'
                                     and m.fecha <  (v_mes - make_interval(months => 10 - k)) at time zone 'America/Santo_Domingo'), 0)::int as n
                from generate_series(0, 11) k) x
    ) v on true
   where l.cotizacion_id = p_cotizacion
   order by l.agregado_en, l.id;
end $$;

-- ── 4. Seguridad ─────────────────────────────────────────────────────────────
alter table public.piezas_proveedor      enable row level security;
alter table public.cotizaciones          enable row level security;
alter table public.cotizacion_lineas     enable row level security;
alter table public.cotizacion_respuestas enable row level security;

create policy pp_sel  on public.piezas_proveedor      for select to authenticated using (empresa_id = mi_empresa());
create policy cot_sel on public.cotizaciones          for select to authenticated using (empresa_id = mi_empresa());
create policy col_sel on public.cotizacion_lineas     for select to authenticated using (empresa_id = mi_empresa());
create policy cor_sel on public.cotizacion_respuestas for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('costos'));

revoke all on public.piezas_proveedor, public.cotizaciones, public.cotizacion_lineas, public.cotizacion_respuestas
  from anon, authenticated;
grant select on public.piezas_proveedor, public.cotizaciones, public.cotizacion_lineas, public.cotizacion_respuestas
  to authenticated;

revoke all on function public._cotizacion_abierta(bigint), public._cotizacion_linea(bigint) from public, anon, authenticated;
revoke all on function public.pieza_proveedor_codigo(bigint, bigint, text), public.cotizar_agregar(bigint, int, text),
                       public.cotizar_cambiar(bigint, int, text), public.cotizar_quitar(bigint), public.cotizacion_cerrar(bigint),
                       public.cotizacion_respuesta_cargar(bigint, bigint, jsonb), public.cotizacion_detalle(bigint)
  from public, anon;
grant execute on function public.pieza_proveedor_codigo(bigint, bigint, text), public.cotizar_agregar(bigint, int, text),
                          public.cotizar_cambiar(bigint, int, text), public.cotizar_quitar(bigint), public.cotizacion_cerrar(bigint),
                          public.cotizacion_respuesta_cargar(bigint, bigint, jsonb), public.cotizacion_detalle(bigint)
  to authenticated;
