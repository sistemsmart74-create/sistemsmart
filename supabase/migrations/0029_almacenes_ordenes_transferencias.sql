-- ════════════════════════════════════════════════════════════════════════════
-- 0029 · Varios almacenes, órdenes de venta (OC) y traslados entre almacenes
-- Pedido el 8-dic-2026 (LBC: almacén PRINCIPAL y almacén HERRERA, antes «Haina» en Expherto).
--
-- · Almacenes por empresa; uno es el PRINCIPAL (se crea solo). La existencia y lo retenido
--   se llevan POR ALMACÉN en `existencias`; `piezas.existencia/retenido` siguen siendo el TOTAL
--   (los mantiene `_mover`). Todo lo que no dice almacén (conduces, facturas, compras,
--   devoluciones) trabaja en el PRINCIPAL, así que una empresa con un solo almacén no nota nada.
-- · Ubicación: la del principal sigue en `piezas.ubicacion`; la de cada otro almacén en
--   `existencias.ubicacion` (`ubicacion_cambiar`).
-- · Orden (OC, `pedidos`): el vendedor pone cliente y piezas (borrador) → «aplicar» retiene en
--   el principal lo que hay ahí y pide el resto por transferencia (TR con el MISMO número de la
--   OC) a otro almacén, donde también queda retenido. No se pide más de lo que hay.
-- · Transferencia: en proceso → en camino (el almacén de origen) → recibida (cotejo del principal):
--   la cantidad pasa sola al principal y sigue retenida para la orden. Si algo se extravió, se
--   edita la TR (se saca), se recibe, y se quita de la orden antes del conduce.
-- · Con la opción `ordenes` (superusuario) todo conduce sale de una orden (`pedido_conducir`).
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Catálogos de valores ──────────────────────────────────────────────────
alter table public.usuarios drop constraint usuarios_permisos_check;
alter table public.usuarios add constraint usuarios_permisos_check
  check (permisos <@ array['editar_piezas', 'editar_ubicacion', 'editar_precios', 'costos',
                           'entradas', 'ajustar_inventario', 'clientes', 'descuentos',
                           'conduces', 'preparar', 'facturar', 'anular_facturas',
                           'cobros', 'gastos', 'finanzas',
                           'devoluciones', 'editar_conduces', 'autorizar_credito', 'fiscal',
                           'contabilidad', 'transferencias', 'recibir_transferencias']::text[]);

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma', 'asiento', 'pago_proveedor', 'caja_chica', 'cotizacion',
                  'backorder', 'pedido'));

alter table public.movimientos drop constraint movimientos_tipo_check;
alter table public.movimientos add constraint movimientos_tipo_check
  check (tipo in ('inicial', 'entrada', 'ajuste', 'retencion', 'liberacion', 'salida', 'devolucion',
                  'cruce', 'salida_directa', 'transferencia'));

-- Opción de la empresa: ventas con orden (OC). La pone el superusuario.
create or replace function public._opciones(p_emp bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select '{"itbis": false, "itbis_tasa": 18, "precio_incluye_itbis": false, "comprobantes": "ninguno", "proforma": false, "ordenes": false}'::jsonb
         || coalesce((select opciones from empresas where id = p_emp), '{}'::jsonb)
$$;

create or replace function public.plataforma_opciones(p_empresa bigint, p_opciones jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v jsonb; k text;
begin
  if not es_plataforma() then raise exception 'Solo el superusuario cambia las opciones de la empresa'; end if;
  if jsonb_typeof(p_opciones) is distinct from 'object' then raise exception 'Opciones no válidas'; end if;
  if not exists (select 1 from empresas where id = p_empresa) then raise exception 'La empresa no existe'; end if;
  for k in select jsonb_object_keys(p_opciones) loop
    if k not in ('itbis', 'itbis_tasa', 'precio_incluye_itbis', 'comprobantes', 'proforma', 'ordenes') then
      raise exception 'Opción desconocida: %', k;
    end if;
  end loop;
  v := _opciones(p_empresa) || p_opciones;
  if jsonb_typeof(v -> 'itbis') <> 'boolean' or jsonb_typeof(v -> 'precio_incluye_itbis') <> 'boolean'
     or jsonb_typeof(v -> 'proforma') <> 'boolean' or jsonb_typeof(v -> 'ordenes') <> 'boolean' then
    raise exception 'Opciones no válidas';
  end if;
  if jsonb_typeof(v -> 'itbis_tasa') <> 'number' or (v ->> 'itbis_tasa')::numeric not between 0 and 100 then
    raise exception 'La tasa del ITBIS va de 0 a 100';
  end if;
  if coalesce(v ->> 'comprobantes', '') not in ('ninguno', 'tradicional', 'electronico') then
    raise exception 'Comprobantes: ninguno, tradicional o electrónico';
  end if;
  update empresas set opciones = v where id = p_empresa;
end $$;

-- ── 2. Almacenes ─────────────────────────────────────────────────────────────
create table public.almacenes (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null default public.mi_empresa() references public.empresas(id),
  nombre     text not null check (btrim(nombre) <> ''),
  principal  boolean not null default false,
  activo     boolean not null default true,
  creado_en  timestamptz not null default now(),
  clave      text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, clave)
);
create unique index almacenes_un_principal on public.almacenes (empresa_id) where principal;

create function public._almacenes_antes() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.nombre := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  if tg_op = 'UPDATE' then
    if new.principal <> old.principal then raise exception 'El almacén principal no cambia'; end if;
    if new.empresa_id <> old.empresa_id then raise exception 'El almacén no cambia de empresa'; end if;
  end if;
  if new.principal and not new.activo then raise exception 'El almacén principal no se desactiva'; end if;
  return new;
end $$;
create trigger almacenes_antes before insert or update on public.almacenes
  for each row execute function public._almacenes_antes();

insert into public.almacenes (empresa_id, nombre, principal) select id, 'PRINCIPAL', true from public.empresas;

-- Cada empresa nueva nace con su almacén principal.
create function public._empresa_principal() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into almacenes (empresa_id, nombre, principal) values (new.id, 'PRINCIPAL', true);
  return null;
end $$;
create trigger empresas_almacen_principal after insert on public.empresas
  for each row execute function public._empresa_principal();

create function public._almacen_principal(p_emp bigint) returns bigint
language sql stable security definer set search_path = public as $$
  select id from almacenes where empresa_id = p_emp and principal
$$;

/** Crear o cambiar un almacén (solo el admin). Desactivar exige que no le quede mercancía. */
create function public.almacen_guardar(p_id bigint, p_nombre text, p_activo boolean default true) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_id bigint;
begin
  if v_emp is null or not es_admin() then raise exception 'Solo el administrador maneja los almacenes'; end if;
  if nullif(btrim(p_nombre), '') is null then raise exception 'Escriba el nombre del almacén'; end if;
  if exists (select 1 from almacenes where empresa_id = v_emp and clave = clave(p_nombre) and id is distinct from p_id) then
    raise exception 'Ya hay un almacén con ese nombre';
  end if;
  if p_id is null then
    insert into almacenes (empresa_id, nombre, activo) values (v_emp, p_nombre, coalesce(p_activo, true)) returning id into v_id;
    return v_id;
  end if;
  if not exists (select 1 from almacenes where id = p_id and empresa_id = v_emp) then raise exception 'El almacén no existe'; end if;
  if not coalesce(p_activo, true) and exists (select 1 from existencias where almacen_id = p_id and existencia > 0) then
    raise exception 'El almacén todavía tiene mercancía: páselo a otro almacén antes de desactivarlo';
  end if;
  update almacenes set nombre = p_nombre, activo = coalesce(p_activo, true) where id = p_id;
  return p_id;
end $$;

-- ── 3. Existencia por almacén ────────────────────────────────────────────────
create table public.existencias (
  pieza_id   bigint not null references public.piezas(id),
  almacen_id bigint not null references public.almacenes(id),
  empresa_id bigint not null references public.empresas(id),
  existencia int not null default 0 check (existencia >= 0),
  retenido   int not null default 0 check (retenido >= 0 and retenido <= existencia),
  ubicacion  text,                    -- solo de los almacenes que no son el principal
  primary key (pieza_id, almacen_id)
);
create index on public.existencias (almacen_id);
create index on public.existencias (empresa_id);

insert into public.existencias (pieza_id, almacen_id, empresa_id, existencia, retenido)
select p.id, public._almacen_principal(p.empresa_id), p.empresa_id, p.existencia, p.retenido
  from public.piezas p where p.existencia <> 0 or p.retenido <> 0;

-- Red de seguridad: si algo cambia el total de la pieza sin pasar por _mover (la importación
-- en bloque de 0005), la diferencia va al principal para que los almacenes sumen el total.
create function public._piezas_sync_almacen() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_pri bigint;
begin
  if coalesce(current_setting('inv.mover', true), '0') = '1' then return null; end if;
  if (new.existencia, new.retenido) is not distinct from (old.existencia, old.retenido) then return null; end if;
  v_pri := _almacen_principal(new.empresa_id);
  insert into existencias (pieza_id, almacen_id, empresa_id) values (new.id, v_pri, new.empresa_id) on conflict do nothing;
  update existencias set existencia = existencia + (new.existencia - old.existencia),
                         retenido = retenido + (new.retenido - old.retenido)
   where pieza_id = new.id and almacen_id = v_pri;
  return null;
end $$;
create trigger piezas_sync_almacen after update of existencia, retenido on public.piezas
  for each row execute function public._piezas_sync_almacen();

/** Ubicación de la pieza en un almacén (la del principal es piezas.ubicacion). */
create function public.ubicacion_cambiar(p_pieza bigint, p_almacen bigint, p_ubicacion text) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); a almacenes%rowtype; v_u text := nullif(upper(btrim(p_ubicacion)), '');
begin
  if v_emp is null or not tengo_permiso('editar_ubicacion') then raise exception 'No tiene permiso para cambiar la ubicación'; end if;
  if not exists (select 1 from piezas where id = p_pieza and empresa_id = v_emp) then raise exception 'La pieza no existe'; end if;
  select * into a from almacenes where id = p_almacen and empresa_id = v_emp;
  if not found then raise exception 'El almacén no existe'; end if;
  if a.principal then
    update piezas set ubicacion = v_u where id = p_pieza;
  else
    insert into existencias (pieza_id, almacen_id, empresa_id, ubicacion) values (p_pieza, a.id, v_emp, v_u)
    on conflict (pieza_id, almacen_id) do update set ubicacion = excluded.ubicacion;
  end if;
end $$;

-- ── 4. Órdenes (OC) y traslados: tablas ─────────────────────────────────
create table public.pedidos (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,
  cliente_id       bigint not null references public.clientes(id),
  estado           text not null default 'borrador' check (estado in ('borrador', 'aplicada', 'conducida', 'anulada')),
  notas            text,
  origen_id        bigint references public.almacenes(id),     -- de dónde se trae lo que falta
  conduce_id       bigint references public.conduces(id),
  creado_por       uuid default auth.uid(),
  creado_en        timestamptz not null default now(),
  aplicada_por     uuid,
  aplicada_en      timestamptz,
  anulada_por      uuid,
  anulada_en       timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero)
);
create index on public.pedidos (empresa_id, estado);

-- cantidad = lo que se le vende; en_principal = retenido en el principal para la orden;
-- en_transferencia = pedido a otro almacén y aún no recibido. Si suman menos que la cantidad,
-- algo se sacó de la transferencia y hay que quitarlo de la orden antes del conduce.
create table public.pedido_lineas (
  id               bigint generated always as identity primary key,
  pedido_id        bigint not null references public.pedidos(id),
  empresa_id       bigint not null references public.empresas(id),
  pieza_id         bigint not null references public.piezas(id),
  cantidad         int not null check (cantidad > 0),
  en_principal     int not null default 0 check (en_principal >= 0),
  en_transferencia int not null default 0 check (en_transferencia >= 0),
  check (en_principal + en_transferencia <= cantidad),
  unique (pedido_id, pieza_id)
);
create index on public.pedido_lineas (pieza_id);

create table public.traslados (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,                                 -- el mismo de la orden
  pedido_id        bigint not null unique references public.pedidos(id),
  origen_id        bigint not null references public.almacenes(id),
  destino_id       bigint not null references public.almacenes(id),
  estado           text not null default 'en_proceso' check (estado in ('en_proceso', 'en_camino', 'recibida', 'anulada')),
  impresiones      int not null default 0,
  impresa_en       timestamptz,
  creada_por       uuid default auth.uid(),
  creada_en        timestamptz not null default now(),
  en_camino_por    uuid,
  en_camino_en     timestamptz,
  recibida_por     uuid,
  recibida_en      timestamptz,
  anulada_en       timestamptz,
  motivo_anulacion text,
  check (origen_id <> destino_id),
  unique (empresa_id, numero)
);
create index on public.traslados (empresa_id, estado);

create table public.traslado_lineas (
  id               bigint generated always as identity primary key,
  traslado_id bigint not null references public.traslados(id),
  empresa_id       bigint not null references public.empresas(id),
  pieza_id         bigint not null references public.piezas(id),
  pedida           int not null check (pedida > 0),             -- lo que se pidió al aplicar la orden
  cantidad         int not null check (cantidad >= 0),          -- lo que va (se baja si algo se extravió)
  check (cantidad <= pedida),
  unique (traslado_id, pieza_id)
);

-- Bitácora de la orden y su transferencia: quién hizo qué y por qué.
create table public.pedido_cambios (
  id         bigint generated always as identity primary key,
  pedido_id  bigint not null references public.pedidos(id),
  empresa_id bigint not null references public.empresas(id),
  detalle    text not null,
  usuario    uuid default auth.uid(),
  en         timestamptz not null default now()
);
create index on public.pedido_cambios (pedido_id);

alter table public.conduces add column pedido_id bigint references public.pedidos(id);
alter table public.ajustes add column almacen_id bigint references public.almacenes(id);
update public.ajustes a set almacen_id = public._almacen_principal(a.empresa_id);

-- Kardex: en qué almacén y cuánto quedó ahí; de qué orden o transferencia viene.
alter table public.movimientos
  add column almacen_id bigint references public.almacenes(id),
  add column alm_existencia_despues int,
  add column alm_retenido_despues int,
  add column pedido_id bigint references public.pedidos(id),
  add column traslado_id bigint references public.traslados(id);
update public.movimientos m set almacen_id = public._almacen_principal(m.empresa_id);

create function public._movimientos_almacen() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.almacen_id is null then new.almacen_id := _almacen_principal(new.empresa_id); end if;
  return new;
end $$;
create trigger movimientos_almacen before insert on public.movimientos
  for each row execute function public._movimientos_almacen();

-- ── 5. _mover por almacén ────────────────────────────────────────────────────
/** Único lugar donde cambian existencia y retenido, ahora POR ALMACÉN (por defecto el principal,
    o el de `inv.almacen`). El total de la pieza se mueve igual. Bloquea la pieza. */
drop function public._mover(bigint, text, int, int, text, bigint, bigint, bigint);
create function public._mover(
  p_pieza bigint, p_tipo text, p_d_existencia int, p_d_retenido int,
  p_motivo text default null, p_entrada bigint default null,
  p_conduce bigint default null, p_factura bigint default null,
  p_almacen bigint default null, p_pedido bigint default null, p_traslado bigint default null) returns void
language plpgsql security definer set search_path = public as $$
declare v piezas%rowtype; v_alm bigint; a existencias%rowtype; v_nom text; v_en text := '';
begin
  select * into v from piezas where id = p_pieza for update;
  if not found then raise exception 'La pieza % no existe', p_pieza; end if;
  v_alm := coalesce(p_almacen, nullif(current_setting('inv.almacen', true), '')::bigint, _almacen_principal(v.empresa_id));
  select nombre into v_nom from almacenes where id = v_alm and empresa_id = v.empresa_id;
  if not found then raise exception 'El almacén no es de esta empresa'; end if;
  if exists (select 1 from almacenes where empresa_id = v.empresa_id and id <> v_alm and activo) then
    v_en := ' en ' || v_nom;
  end if;
  insert into existencias (pieza_id, almacen_id, empresa_id) values (p_pieza, v_alm, v.empresa_id) on conflict do nothing;
  select * into a from existencias where pieza_id = p_pieza and almacen_id = v_alm for update;
  if a.existencia + p_d_existencia < 0 then
    raise exception 'No hay existencia suficiente de % (hay %)', v.referencia || v_en, a.existencia;
  end if;
  if a.retenido + p_d_retenido < 0 then
    raise exception 'Error interno: retenido negativo en %', v.referencia;
  end if;
  if a.retenido + p_d_retenido > a.existencia + p_d_existencia then
    raise exception 'Solo hay % disponible(s) de % (%)%', a.existencia - a.retenido, v.referencia, v.nombre, v_en;
  end if;
  update existencias set existencia = existencia + p_d_existencia, retenido = retenido + p_d_retenido
   where pieza_id = p_pieza and almacen_id = v_alm;
  perform set_config('inv.interno', '1', true);
  perform set_config('inv.mover', '1', true);
  update piezas set existencia = existencia + p_d_existencia, retenido = retenido + p_d_retenido
   where id = p_pieza;
  perform set_config('inv.mover', '0', true);
  perform set_config('inv.interno', '0', true);
  insert into movimientos (empresa_id, pieza_id, tipo, d_existencia, d_retenido,
                           existencia_despues, retenido_despues, entrada_id, conduce_id, factura_id, motivo,
                           almacen_id, alm_existencia_despues, alm_retenido_despues, pedido_id, traslado_id)
  values (v.empresa_id, p_pieza, p_tipo, p_d_existencia, p_d_retenido,
          v.existencia + p_d_existencia, v.retenido + p_d_retenido,
          p_entrada, p_conduce, p_factura, p_motivo,
          v_alm, a.existencia + p_d_existencia, a.retenido + p_d_retenido, p_pedido, p_traslado);
end $$;

-- ── 6. Ajustes por almacén ───────────────────────────────────────────────────
/** Igual que en 0009, pero en el almacén que se elija (por defecto el principal). */
drop function public.ajuste_registrar(text, text, jsonb);
create function public.ajuste_registrar(p_tipo text, p_motivo text, p_lineas jsonb, p_almacen bigint default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_id bigint; v_num int; r record; v piezas%rowtype; v_alm bigint;
  v_ex int; v_ret int; v_d int; v_sale int := 0; v_entra int := 0; v_n int := 0;
begin
  if v_emp is null or not tengo_permiso('ajustar_inventario') then
    raise exception 'No tiene permiso para ajustar el inventario';
  end if;
  if p_tipo is null or p_tipo not in ('cruce', 'salida', 'entrada', 'conteo') then
    raise exception 'Tipo de ajuste no válido';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then
    raise exception 'Escriba la justificación del ajuste (al menos 10 letras)';
  end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  v_alm := coalesce(p_almacen, _almacen_principal(v_emp));
  if not exists (select 1 from almacenes where id = v_alm and empresa_id = v_emp and activo) then
    raise exception 'El almacén no existe o está inactivo';
  end if;

  v_num := _siguiente(v_emp, 'ajuste');
  insert into ajustes (empresa_id, numero, tipo, motivo, almacen_id)
  values (v_emp, v_num, p_tipo, btrim(p_motivo), v_alm) returning id into v_id;
  perform set_config('inv.ajuste', v_id::text, true);

  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id,
           sum((e ->> 'cantidad')::int)::int as cantidad,
           max((e ->> 'contado')::int) as contado
      from jsonb_array_elements(p_lineas) e group by 1 order by 1      -- orden fijo: sin bloqueos cruzados
  loop
    select * into v from piezas where id = r.pieza_id and empresa_id = v_emp for update;
    if not found then raise exception 'Una de las piezas no existe en el inventario'; end if;
    select coalesce(max(existencia), 0), coalesce(max(retenido), 0) into v_ex, v_ret
      from existencias where pieza_id = v.id and almacen_id = v_alm;
    if p_tipo = 'conteo' then
      if r.contado is null or r.contado < 0 then raise exception 'Escriba lo contado de %', v.referencia; end if;
      if r.contado < v_ret then
        raise exception 'No se puede dejar % en %: hay % retenida(s) en conduces u órdenes', v.referencia, r.contado, v_ret;
      end if;
      v_d := r.contado - v_ex;
      continue when v_d = 0;
    else
      v_d := r.cantidad;
      if v_d is null or v_d = 0 then raise exception 'Revise la cantidad de %', v.referencia; end if;
      if p_tipo = 'salida' and v_d > 0 then raise exception 'En una salida directa las cantidades salen (−)'; end if;
      if p_tipo = 'entrada' and v_d < 0 then raise exception 'En una entrada por ajuste las cantidades entran (+)'; end if;
      if v_d < 0 and v_ex + v_d < v_ret then
        raise exception 'Solo hay % disponible(s) de % para sacar (% retenida(s) en conduces u órdenes)',
          v_ex - v_ret, v.referencia, v_ret;
      end if;
    end if;
    if v_d < 0 then v_sale := v_sale - v_d; else v_entra := v_entra + v_d; end if;
    perform _mover(v.id, case p_tipo when 'cruce' then 'cruce' when 'salida' then 'salida_directa' else 'ajuste' end,
                   v_d, 0, 'Ajuste A-' || lpad(v_num::text, 5, '0') || ': ' || btrim(p_motivo), null, null, null, v_alm);
    insert into ajuste_lineas (ajuste_id, empresa_id, pieza_id, antes, cantidad, despues)
    values (v_id, v_emp, v.id, v_ex, v_d, v_ex + v_d);
    v_n := v_n + 1;
  end loop;
  perform set_config('inv.ajuste', '', true);

  if v_n = 0 then raise exception 'Lo contado coincide con la existencia: no hay nada que ajustar'; end if;
  if p_tipo = 'cruce' and (v_sale = 0 or v_entra = 0) then
    raise exception 'En un cruce sale una pieza y entra otra: ponga las dos';
  end if;
  if p_tipo = 'cruce' and v_sale <> v_entra then
    raise exception 'En un cruce deben salir y entrar las mismas unidades (salen %, entran %)', v_sale, v_entra;
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'lineas', v_n);
end $$;

/** Conteo de una pieza (0001), ahora sobre el principal. */
create or replace function public.inventario_ajustar(p_pieza bigint, p_cantidad int, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v piezas%rowtype; v_pri bigint; v_ex int; v_ret int;
begin
  if not tengo_permiso('ajustar_inventario') then raise exception 'No tiene permiso para ajustar el inventario'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo del ajuste'; end if;
  select * into v from piezas where id = p_pieza and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La pieza no existe'; end if;
  if p_cantidad is null or p_cantidad < 0 then raise exception 'Cantidad no válida'; end if;
  v_pri := _almacen_principal(v.empresa_id);
  select coalesce(max(existencia), 0), coalesce(max(retenido), 0) into v_ex, v_ret
    from existencias where pieza_id = v.id and almacen_id = v_pri;
  if p_cantidad = v_ex then raise exception 'La existencia ya es %', p_cantidad; end if;
  if p_cantidad < v_ret then
    raise exception 'No se puede bajar a %: hay % retenida(s) en conduces', p_cantidad, v_ret;
  end if;
  perform _mover(p_pieza, 'ajuste', p_cantidad - v_ex, 0, btrim(p_motivo));
end $$;

-- ── 7. Conduces: con la opción `ordenes`, solo desde una orden ───────────────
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
    raise exception 'El conduce sale de una orden (OC): cree la orden y genere el conduce desde ella';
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

/** Igual que en 0010; el conduce que sale de una orden no cambia de cliente ni sube piezas. */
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
    v_oc := _doc('OC', (select numero from pedidos where id = c.pedido_id));
  end if;

  if p_cliente is not null and p_cliente <> c.cliente_id then
    if v_oc is not null then raise exception 'El conduce sale de la orden %: el cliente no cambia', v_oc; end if;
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
      raise exception 'El conduce sale de la orden %: para agregar piezas haga otra orden', v_oc;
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

/** Anula un conduce sin facturar (0001). Si salió de una orden, la orden queda anulada con él. */
create or replace function public.conduce_anular(p_conduce bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v conduces%rowtype; l record;
begin
  if not tengo_permiso('conduces') then raise exception 'No tiene permiso para anular conduces'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into v from conduces where id = p_conduce and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if v.estado not in ('retenido', 'preparado') then raise exception 'El conduce está %', v.estado; end if;
  for l in select * from conduce_lineas where conduce_id = p_conduce order by pieza_id loop
    perform _mover(l.pieza_id, 'liberacion', 0, -l.cantidad, btrim(p_motivo), null, p_conduce);
  end loop;
  update conduces set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(),
                      motivo_anulacion = btrim(p_motivo)
   where id = p_conduce;
  if v.pedido_id is not null then
    update pedidos set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(),
                       motivo_anulacion = 'Se anuló el conduce ' || _doc('C', v.numero) || ': ' || btrim(p_motivo)
     where id = v.pedido_id;
    insert into pedido_cambios (pedido_id, empresa_id, detalle)
    values (v.pedido_id, v.empresa_id, 'Anulada con el conduce ' || _doc('C', v.numero) || ': ' || btrim(p_motivo));
  end if;
end $$;

-- ── 8. Órdenes (OC) ──────────────────────────────────────────────────────────
create function public._pedido(p_pedido bigint) returns pedidos
language plpgsql security definer set search_path = public as $$
declare p pedidos%rowtype;
begin
  if mi_empresa() is null or not tengo_permiso('conduces') then raise exception 'No tiene permiso para manejar órdenes'; end if;
  select * into p from pedidos where id = p_pedido and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La orden no existe'; end if;
  return p;
end $$;

/** Crea (p_pedido null) o cambia la orden en borrador: cliente, piezas [{pieza_id, cantidad}] y notas. No retiene. */
create function public.pedido_guardar(p_pedido bigint, p_cliente bigint, p_lineas jsonb, p_notas text default null) returns jsonb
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
    if p.estado <> 'borrador' then raise exception 'La orden % ya está %: no se cambia así', _doc('OC', p.numero), p.estado; end if;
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

/** Aplica la orden: retiene en el principal lo que hay ahí y pide el resto por transferencia
    (TR con el mismo número) a p_origen (si hay un solo almacén más, ese). No pide más de lo que hay. */
create function public.pedido_aplicar(p_pedido bigint, p_origen bigint default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  p pedidos%rowtype; v_pri bigint; v_ori bigint := p_origen; v_tr bigint; l record;
  v_dp int; v_do int; v_toma int; v_resto int; v_txt text; v_nori text; v_npri text;
begin
  p := _pedido(p_pedido);
  if p.estado <> 'borrador' then raise exception 'La orden % ya está %', _doc('OC', p.numero), p.estado; end if;
  if not exists (select 1 from pedido_lineas where pedido_id = p.id) then raise exception 'La orden no tiene piezas'; end if;
  if exists (select 1 from clientes where id = p.cliente_id and (cerrado or not activo)) then
    raise exception 'El cliente está cerrado o inactivo';
  end if;
  v_pri := _almacen_principal(p.empresa_id);
  select nombre into v_npri from almacenes where id = v_pri;
  v_txt := 'Orden ' || _doc('OC', p.numero);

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

/** Quita piezas de una orden aplicada (lo que se extravió, o lo que el cliente ya no quiere).
    p_lineas: [{pieza_id, cantidad}] = cómo queda (solo baja). Lo pedido por transferencia se saca
    primero de la transferencia. */
create function public.pedido_quitar(p_pedido bigint, p_lineas jsonb, p_motivo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  p pedidos%rowtype; v_pri bigint; r record; v_falta int; v_baja int; v_lib int; v_cambios text[] := '{}';
begin
  p := _pedido(p_pedido);
  if p.estado <> 'aplicada' then raise exception 'Solo se quitan piezas de una orden aplicada (esta está %)', p.estado; end if;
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
    if r.queda > r.cantidad then raise exception 'En la orden aplicada solo se baja la cantidad (%: %)', r.referencia, r.cantidad; end if;
    continue when r.queda = r.cantidad;
    v_baja := r.cantidad - r.queda;
    v_falta := r.cantidad - r.en_principal - r.en_transferencia;        -- lo que se sacó de la transferencia
    v_lib := greatest(v_baja - v_falta, 0);                             -- lo que hay que soltar del principal
    if v_lib > r.en_principal then
      raise exception '% todavía viene en la transferencia %: sáquelo primero de la transferencia', r.referencia, _doc('TR', p.numero);
    end if;
    if v_lib > 0 then
      perform _mover(r.pieza_id, 'liberacion', 0, -v_lib, 'Orden ' || _doc('OC', p.numero) || ': ' || btrim(p_motivo),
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

/** Anula la orden (borrador o aplicada): suelta lo retenido y anula la transferencia que no llegó. */
create function public.pedido_anular(p_pedido bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare p pedidos%rowtype; t traslados%rowtype; v_pri bigint; l record; v_txt text;
begin
  p := _pedido(p_pedido);
  if p.estado not in ('borrador', 'aplicada') then raise exception 'La orden % está %', _doc('OC', p.numero), p.estado; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  v_pri := _almacen_principal(p.empresa_id);
  v_txt := 'Orden ' || _doc('OC', p.numero) || ' anulada: ' || btrim(p_motivo);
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

/** Genera el conduce de la orden: todo debe estar en el principal (transferencia recibida y lo
    extraviado ya quitado de la orden). El conduce queda anclado a la orden. */
create function public.pedido_conducir(p_pedido bigint, p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare p pedidos%rowtype; v_pri bigint; v_tr traslados%rowtype; l record; v_lineas jsonb; c jsonb;
begin
  p := _pedido(p_pedido);
  if p.estado <> 'aplicada' then
    raise exception 'La orden % está %: %', _doc('OC', p.numero), p.estado,
      case p.estado when 'borrador' then 'aplíquela primero' when 'conducida' then 'ya tiene su conduce' else 'no se usa' end;
  end if;
  select * into v_tr from traslados where pedido_id = p.id;
  if v_tr.id is not null and v_tr.estado <> 'recibida' then
    raise exception 'La transferencia % todavía no se ha recibido en el almacén principal', _doc('TR', p.numero);
  end if;
  for l in select pl.*, pz.referencia from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id
            where pl.pedido_id = p.id and pl.en_principal <> pl.cantidad order by pl.pieza_id limit 1 loop
    raise exception 'Faltan % de % en el principal: quítelas de la orden antes del conduce',
      l.cantidad - l.en_principal, l.referencia;
  end loop;
  if not exists (select 1 from pedido_lineas where pedido_id = p.id) then raise exception 'La orden no tiene piezas'; end if;
  v_pri := _almacen_principal(p.empresa_id);
  -- Lo retenido para la orden pasa a retenerse para el conduce (misma transacción: nadie lo toma en medio).
  for l in select * from pedido_lineas where pedido_id = p.id order by pieza_id loop
    perform _mover(l.pieza_id, 'liberacion', 0, -l.en_principal, 'Orden ' || _doc('OC', p.numero) || ' pasa al conduce',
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

-- ── 9. Transferencias ────────────────────────────────────────────────────────
create function public._traslado(p_tr bigint, variadic p_permisos text[]) returns traslados
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype;
begin
  if mi_empresa() is null or not tengo_permiso(variadic p_permisos) then
    raise exception 'No tiene permiso para manejar transferencias';
  end if;
  select * into t from traslados where id = p_tr and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La transferencia no existe'; end if;
  return t;
end $$;

/** El almacén de origen la imprimió (para saber cuáles ya se están buscando). */
create function public.traslado_impresa(p_tr bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype;
begin
  t := _traslado(p_tr, 'transferencias', 'recibir_transferencias');
  update traslados set impresiones = impresiones + 1, impresa_en = coalesce(impresa_en, now()) where id = t.id;
end $$;

/** El almacén de origen la despachó: en proceso → en camino. */
create function public.traslado_en_camino(p_tr bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype;
begin
  t := _traslado(p_tr, 'transferencias');
  if t.estado <> 'en_proceso' then raise exception 'La transferencia % está %', _doc('TR', t.numero), replace(t.estado, '_', ' '); end if;
  if not exists (select 1 from traslado_lineas where traslado_id = t.id and cantidad > 0) then
    raise exception 'La transferencia no lleva piezas: anule la orden o quítelas de ella';
  end if;
  update traslados set estado = 'en_camino', en_camino_por = auth.uid(), en_camino_en = now() where id = t.id;
  insert into pedido_cambios (pedido_id, empresa_id, detalle) values (t.pedido_id, t.empresa_id, _doc('TR', t.numero) || ' en camino');
end $$;

/** Saca lo que no va (extraviado): p_lineas [{pieza_id, cantidad}] = cuánto va (solo baja).
    Lo sacado deja de estar retenido en el origen y queda faltando en la orden. */
create function public.traslado_editar(p_tr bigint, p_lineas jsonb, p_motivo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype; r record; v_cambios text[] := '{}'; v_txt text;
begin
  t := _traslado(p_tr, 'transferencias', 'recibir_transferencias');
  if t.estado not in ('en_proceso', 'en_camino') then
    raise exception 'La transferencia % está %: ya no se cambia', _doc('TR', t.numero), t.estado;
  end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba por qué se saca (extravío, dañada…)'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' then raise exception 'Piezas no válidas'; end if;
  v_txt := 'Transferencia ' || _doc('TR', t.numero) || ': ' || btrim(p_motivo);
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
    update pedido_lineas set en_transferencia = en_transferencia - (r.cantidad - r.va)
     where pedido_id = t.pedido_id and pieza_id = r.pieza_id;
    v_cambios := v_cambios || (r.referencia || ': ' || r.cantidad || ' → ' || r.va);
  end loop;
  if cardinality(v_cambios) = 0 then raise exception 'No hay cambios que guardar'; end if;
  insert into pedido_cambios (pedido_id, empresa_id, detalle)
  values (t.pedido_id, t.empresa_id, _doc('TR', t.numero) || ' editada: ' || array_to_string(v_cambios, ' · ') || ' — ' || btrim(p_motivo));
  return jsonb_build_object('id', t.id, 'cambios', to_jsonb(v_cambios));
end $$;

/** Cotejo de recibido (almacén principal): la mercancía pasa sola del origen al principal y
    sigue retenida para la orden. */
create function public.traslado_recibir(p_tr bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t traslados%rowtype; l record; v_txt text;
begin
  t := _traslado(p_tr, 'recibir_transferencias');
  if t.estado <> 'en_camino' then
    raise exception 'La transferencia % está %: se recibe cuando va en camino', _doc('TR', t.numero), replace(t.estado, '_', ' ');
  end if;
  v_txt := 'Transferencia ' || _doc('TR', t.numero) || ' (orden ' || _doc('OC', t.numero) || ')';
  for l in select * from traslado_lineas where traslado_id = t.id and cantidad > 0 order by pieza_id loop
    perform _mover(l.pieza_id, 'transferencia', -l.cantidad, -l.cantidad, v_txt || ' sale', null, null, null, t.origen_id, t.pedido_id, t.id);
    perform _mover(l.pieza_id, 'transferencia', l.cantidad, l.cantidad, v_txt || ' entra', null, null, null, t.destino_id, t.pedido_id, t.id);
    update pedido_lineas set en_principal = en_principal + l.cantidad, en_transferencia = en_transferencia - l.cantidad
     where pedido_id = t.pedido_id and pieza_id = l.pieza_id;
  end loop;
  update traslados set estado = 'recibida', recibida_por = auth.uid(), recibida_en = now() where id = t.id;
  insert into pedido_cambios (pedido_id, empresa_id, detalle) values (t.pedido_id, t.empresa_id, _doc('TR', t.numero) || ' recibida');
end $$;

-- ── 10. Buscador con la existencia de cada almacén ───────────────────────────
drop function public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text);
create function public.piezas_buscar(
  p_nombre text default null, p_marca text default null, p_modelo text default null,
  p_anio int default null, p_referencia text default null, p_calidad text default null,
  p_con_existencia boolean default true, p_sin_existencia boolean default true,
  p_limite int default 300, p_desde int default 0, p_compras text default null)
returns table (id bigint, referencia text, codigo_alterno text, nombre text, marca text, marca_codigo text,
               modelo text, anio_desde smallint, anio_hasta smallint, calidad text, ubicacion text,
               precio numeric, existencia int, retenido int, disponible int,
               a_cotizar int, en_backorder int, en_camino int, almacenes jsonb)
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
           where l.pieza_id = p.id and e.estado = 'ordenada')::int as en_camino,
         (select jsonb_agg(jsonb_build_object('id', a.id, 'almacen', a.nombre, 'principal', a.principal,
                                              'existencia', ex.existencia, 'disponible', ex.existencia - ex.retenido,
                                              'ubicacion', case when a.principal then p.ubicacion else ex.ubicacion end)
                           order by a.principal desc, a.nombre)
            from existencias ex join almacenes a on a.id = ex.almacen_id
           where ex.pieza_id = p.id and (ex.existencia > 0 or a.principal)) as almacenes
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

-- ── 11. Vistas para la pantalla ──────────────────────────────────────────────
create view public.vista_existencias with (security_invoker = true) as
select ex.pieza_id, ex.almacen_id, ex.empresa_id, a.nombre as almacen, a.principal, a.activo,
       ex.existencia, ex.retenido, ex.existencia - ex.retenido as disponible,
       case when a.principal then p.ubicacion else ex.ubicacion end as ubicacion
  from existencias ex join almacenes a on a.id = ex.almacen_id join piezas p on p.id = ex.pieza_id;

create view public.vista_almacenes with (security_invoker = true) as
select a.id, a.empresa_id, a.nombre, a.principal, a.activo, a.creado_en,
       (select count(*) from existencias ex where ex.almacen_id = a.id and ex.existencia > 0)::int as piezas,
       (select coalesce(sum(ex.existencia), 0) from existencias ex where ex.almacen_id = a.id)::int as unidades
  from almacenes a;

create view public.vista_pedidos with (security_invoker = true) as
select p.id, p.empresa_id, p.numero, p.estado, p.notas, p.creado_en, p.aplicada_en, p.anulada_en, p.motivo_anulacion,
       p.cliente_id, cl.codigo as cliente_codigo, cl.nombre as cliente_nombre,
       u.nombre as creado_nombre, p.creado_por,
       t.id as traslado_id, t.estado as traslado_estado, ao.nombre as origen,
       p.conduce_id, c.numero as conduce_numero, c.estado as conduce_estado,
       s.lineas, s.unidades, s.en_principal, s.en_transferencia, s.total,
       (s.unidades > s.en_principal + s.en_transferencia) as falta
  from pedidos p
  join clientes cl on cl.id = p.cliente_id
  left join usuarios u on u.user_id = p.creado_por
  left join traslados t on t.pedido_id = p.id
  left join almacenes ao on ao.id = t.origen_id
  left join conduces c on c.id = p.conduce_id
  left join lateral (select count(*)::int as lineas, coalesce(sum(pl.cantidad), 0)::int as unidades,
                            coalesce(sum(pl.en_principal), 0)::int as en_principal,
                            coalesce(sum(pl.en_transferencia), 0)::int as en_transferencia,
                            coalesce(sum(pl.cantidad * pz.precio), 0) as total
                       from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id where pl.pedido_id = p.id) s on true;

create view public.vista_pedido_lineas with (security_invoker = true) as
select pl.id, pl.pedido_id, pl.empresa_id, pl.pieza_id, pl.cantidad, pl.en_principal, pl.en_transferencia,
       pl.cantidad - pl.en_principal - pl.en_transferencia as falta,
       pz.referencia, pz.nombre, pz.calidad, pz.precio, ma.nombre as marca, mo.nombre as modelo
  from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id
  left join marcas ma on ma.id = pz.marca_id left join modelos mo on mo.id = pz.modelo_id;

create view public.vista_traslados with (security_invoker = true) as
select t.id, t.empresa_id, t.numero, t.estado, t.pedido_id, t.origen_id, t.destino_id,
       ao.nombre as origen, ad.nombre as destino, t.impresiones, t.impresa_en,
       t.creada_en, t.en_camino_en, t.recibida_en, t.anulada_en, t.motivo_anulacion,
       uc.nombre as creada_nombre, ue.nombre as en_camino_nombre, ur.nombre as recibida_nombre,
       p.cliente_id, cl.nombre as cliente_nombre,
       s.lineas, s.unidades, s.pedidas
  from traslados t
  join almacenes ao on ao.id = t.origen_id
  join almacenes ad on ad.id = t.destino_id
  join pedidos p on p.id = t.pedido_id
  join clientes cl on cl.id = p.cliente_id
  left join usuarios uc on uc.user_id = t.creada_por
  left join usuarios ue on ue.user_id = t.en_camino_por
  left join usuarios ur on ur.user_id = t.recibida_por
  left join lateral (select count(*) filter (where tl.cantidad > 0)::int as lineas, coalesce(sum(tl.cantidad), 0)::int as unidades,
                            coalesce(sum(tl.pedida), 0)::int as pedidas
                       from traslado_lineas tl where tl.traslado_id = t.id) s on true;

-- Para imprimir: la ubicación es la del almacén de ORIGEN (donde el almacenista la busca).
create view public.vista_traslado_lineas with (security_invoker = true) as
select tl.id, tl.traslado_id, tl.empresa_id, tl.pieza_id, tl.pedida, tl.cantidad,
       pz.referencia, pz.nombre, pz.calidad, ma.nombre as marca, mo.nombre as modelo,
       pz.anio_desde, pz.anio_hasta,
       case when ao.principal then pz.ubicacion else ex.ubicacion end as ubicacion
  from traslado_lineas tl
  join traslados t on t.id = tl.traslado_id
  join almacenes ao on ao.id = t.origen_id
  join piezas pz on pz.id = tl.pieza_id
  left join existencias ex on ex.pieza_id = tl.pieza_id and ex.almacen_id = t.origen_id
  left join marcas ma on ma.id = pz.marca_id left join modelos mo on mo.id = pz.modelo_id;

-- ── 12. Seguridad ────────────────────────────────────────────────────────────
alter table public.almacenes            enable row level security;
alter table public.existencias          enable row level security;
alter table public.pedidos              enable row level security;
alter table public.pedido_lineas        enable row level security;
alter table public.traslados       enable row level security;
alter table public.traslado_lineas enable row level security;
alter table public.pedido_cambios       enable row level security;
create policy alm_sel on public.almacenes            for select to authenticated using (empresa_id = mi_empresa());
create policy exi_sel on public.existencias          for select to authenticated using (empresa_id = mi_empresa());
create policy ped_sel on public.pedidos              for select to authenticated using (empresa_id = mi_empresa());
create policy pel_sel on public.pedido_lineas        for select to authenticated using (empresa_id = mi_empresa());
create policy tra_sel on public.traslados       for select to authenticated using (empresa_id = mi_empresa());
create policy trl_sel on public.traslado_lineas for select to authenticated using (empresa_id = mi_empresa());
create policy pec_sel on public.pedido_cambios       for select to authenticated using (empresa_id = mi_empresa());

revoke all on public.almacenes, public.existencias, public.pedidos, public.pedido_lineas, public.traslados,
              public.traslado_lineas, public.pedido_cambios, public.vista_existencias, public.vista_almacenes, public.vista_pedidos,
              public.vista_pedido_lineas, public.vista_traslados, public.vista_traslado_lineas
  from anon, authenticated;
grant select on public.almacenes, public.existencias, public.pedidos, public.pedido_lineas, public.traslados,
                public.traslado_lineas, public.pedido_cambios, public.vista_existencias, public.vista_almacenes, public.vista_pedidos,
                public.vista_pedido_lineas, public.vista_traslados, public.vista_traslado_lineas
  to authenticated;

revoke all on function public._almacenes_antes(), public._empresa_principal(), public._almacen_principal(bigint),
                       public._piezas_sync_almacen(), public._movimientos_almacen(),
                       public._mover(bigint, text, int, int, text, bigint, bigint, bigint, bigint, bigint, bigint),
                       public._pedido(bigint), public._traslado(bigint, text[])
  from public, anon, authenticated;
revoke all on function public.almacen_guardar(bigint, text, boolean), public.ubicacion_cambiar(bigint, bigint, text),
                       public.ajuste_registrar(text, text, jsonb, bigint), public.inventario_ajustar(bigint, int, text),
                       public.conduce_crear(bigint, jsonb, text), public.conduce_editar(bigint, bigint, jsonb, text),
                       public.conduce_anular(bigint, text), public.plataforma_opciones(bigint, jsonb),
                       public.pedido_guardar(bigint, bigint, jsonb, text), public.pedido_aplicar(bigint, bigint),
                       public.pedido_quitar(bigint, jsonb, text), public.pedido_anular(bigint, text),
                       public.pedido_conducir(bigint, text),
                       public.traslado_impresa(bigint), public.traslado_en_camino(bigint),
                       public.traslado_editar(bigint, jsonb, text), public.traslado_recibir(bigint),
                       public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text)
  from public, anon;
grant execute on function public.almacen_guardar(bigint, text, boolean), public.ubicacion_cambiar(bigint, bigint, text),
                          public.ajuste_registrar(text, text, jsonb, bigint), public.inventario_ajustar(bigint, int, text),
                          public.conduce_crear(bigint, jsonb, text), public.conduce_editar(bigint, bigint, jsonb, text),
                          public.conduce_anular(bigint, text), public.plataforma_opciones(bigint, jsonb),
                          public.pedido_guardar(bigint, bigint, jsonb, text), public.pedido_aplicar(bigint, bigint),
                          public.pedido_quitar(bigint, jsonb, text), public.pedido_anular(bigint, text),
                          public.pedido_conducir(bigint, text),
                          public.traslado_impresa(bigint), public.traslado_en_camino(bigint),
                          public.traslado_editar(bigint, jsonb, text), public.traslado_recibir(bigint),
                          public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text)
  to authenticated;
