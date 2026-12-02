-- ════════════════════════════════════════════════════════════════════════════
-- 0004 · Marca con código (TY = TOYOTA, una sola marca) y ÓRDENES DE COMPRA
--
-- Marcas (pedido 1-dic-2026): se puede escribir el código (TY) o el nombre (TOYOTA), pero es
-- UNA marca, no dos. Si ya existen las dos por separado, se unen con marca_unir().
--
-- Órdenes de compra (pedido 1-dic-2026): módulo aparte. Se registra el proveedor, cuánto costó
-- y en cuánto se va a vender cada pieza; queda en BORRADOR (no toca el inventario) y con
-- "Enviar al inventario" suma la existencia, guarda el costo promedio y pone el precio de venta.
-- Se reutiliza la tabla entradas (estado 'borrador' → 'costeada' = enviada al inventario).
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Marcas: código ────────────────────────────────────────────────────────
alter table public.marcas add column codigo text;
alter table public.marcas add column codigo_clave text generated always as (public.clave(codigo)) stored;
create unique index marcas_codigo_unico on public.marcas (empresa_id, codigo_clave) where codigo_clave is not null;

create function public._marcas_validar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.nombre := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  new.codigo := nullif(upper(btrim(new.codigo)), '');
  if new.codigo is not null and exists (
       select 1 from marcas where empresa_id = new.empresa_id and id is distinct from new.id
         and (clave = clave(new.codigo) or codigo_clave = clave(new.codigo))) then
    raise exception '«%» ya es otra marca: únalas en lugar de repetirla', new.codigo;
  end if;
  if exists (select 1 from marcas where empresa_id = new.empresa_id and id is distinct from new.id
               and codigo_clave = clave(new.nombre)) then
    raise exception '«%» ya es el código de otra marca: únalas en lugar de repetirla', new.nombre;
  end if;
  return new;
end $$;
create trigger marcas_validar before insert or update on public.marcas
  for each row execute function public._marcas_validar();
update public.marcas set nombre = nombre;            -- deja en mayúsculas las que ya existen

grant insert (nombre, codigo), update (nombre, codigo) on public.marcas to authenticated;

/** Une dos marcas: todo lo de p_origen pasa a p_destino (modelos y piezas) y p_origen se borra.
    Si la marca destino no tiene código, se queda con el de origen (o su nombre, p. ej. TY). */
create function public.marca_unir(p_origen bigint, p_destino bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); o marcas%rowtype; d marcas%rowtype; m record; v_dest bigint;
begin
  if not tengo_permiso('editar_piezas') then raise exception 'No tiene permiso para unir marcas'; end if;
  select * into o from marcas where id = p_origen and empresa_id = v_emp;
  select * into d from marcas where id = p_destino and empresa_id = v_emp;
  if o.id is null or d.id is null or o.id = d.id then raise exception 'Elija dos marcas distintas'; end if;

  -- Modelos: si el destino ya tiene uno igual, las piezas pasan a ese; si no, el modelo se muda.
  for m in select * from modelos where marca_id = o.id order by cardinality(incluye), id loop
    select id into v_dest from modelos where marca_id = d.id and clave = m.clave;
    if v_dest is null then
      update modelos set marca_id = d.id where id = m.id;
    else
      perform set_config('inv.rpc', '1', true);
      update piezas set marca_id = d.id, modelo_id = v_dest where modelo_id = m.id;
      perform set_config('inv.rpc', '0', true);
      update modelos set incluye = array_replace(incluye, m.id, v_dest) where empresa_id = v_emp and m.id = any(incluye);
      delete from modelos where id = m.id;
    end if;
  end loop;
  perform set_config('inv.rpc', '1', true);
  update piezas set marca_id = d.id where marca_id = o.id;
  perform set_config('inv.rpc', '0', true);
  delete from marcas where id = o.id;
  if d.codigo is null then
    update marcas set codigo = coalesce(o.codigo, o.nombre) where id = d.id;
  end if;
end $$;

-- ── 2. Buscador: la marca responde a su nombre o a su código ─────────────────
drop function public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int);
create function public.piezas_buscar(
  p_nombre text default null, p_marca text default null, p_modelo text default null,
  p_anio int default null, p_referencia text default null, p_calidad text default null,
  p_con_existencia boolean default true, p_sin_existencia boolean default true,
  p_limite int default 300, p_desde int default 0)
returns table (id bigint, referencia text, codigo_alterno text, nombre text, marca text, marca_codigo text,
               modelo text, anio_desde smallint, anio_hasta smallint, calidad text, ubicacion text,
               precio numeric, existencia int, retenido int, disponible int)
language sql stable set search_path = public as $$
  with q as (select clave(p_nombre) n, clave(p_marca) ma, clave(p_modelo) mo, clave_codigo(p_referencia) r)
  select p.id, p.referencia, p.codigo_alterno, p.nombre, ma.nombre, ma.codigo, mo.nombre,
         p.anio_desde, p.anio_hasta, p.calidad, p.ubicacion, p.precio,
         p.existencia, p.retenido, p.existencia - p.retenido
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
  order by p.nombre, ma.nombre nulls last, mo.nombre nulls last, p.anio_desde nulls last, p.referencia, p.id
  limit greatest(1, least(coalesce(p_limite, 300), 1000)) offset greatest(coalesce(p_desde, 0), 0)
$$;

-- ── 3. Importar: "TY" en el archivo = la marca cuyo código es TY ─────────────
create or replace function public.piezas_importar(p_filas jsonb, p_cargar_existencia boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa();
  v_res jsonb;
  v_exist int := 0; v_precios int := 0; v_fila int;
begin
  if p_cargar_existencia and not es_admin() then
    raise exception 'Solo el administrador carga existencia y precio desde el archivo';
  end if;
  if jsonb_typeof(p_filas) = 'array' then        -- código de marca → nombre de la marca
    p_filas := (select jsonb_agg(case when m.nombre is not null then f || jsonb_build_object('marca', m.nombre) else f end)
                  from jsonb_array_elements(p_filas) f
                  left join marcas m on m.empresa_id = v_emp and m.codigo_clave = clave(f ->> 'marca'));
  end if;
  v_res := _piezas_importar_catalogo(p_filas);
  if not p_cargar_existencia then return v_res; end if;

  drop table if exists _cant;
  create temp table _cant on commit drop as
  select p.id, p.existencia, p.retenido, p.precio as precio_actual, c.existencia as nueva, c.precio, c.fila
    from (select distinct on (upper(btrim(f.referencia))) upper(btrim(f.referencia)) as referencia,
                 f.existencia, f.precio, f.fila
            from jsonb_to_recordset(p_filas) as f(referencia text, existencia int, precio numeric, fila int)
           order by upper(btrim(f.referencia)), f.fila) c
    join piezas p on p.empresa_id = v_emp and p.referencia = c.referencia;

  select fila into v_fila from _cant where nueva < 0 or precio < 0 order by fila limit 1;
  if found then raise exception 'Fila %: la existencia y el precio no pueden ser negativos', v_fila; end if;
  select fila into v_fila from _cant where nueva < retenido order by fila limit 1;
  if found then
    raise exception 'Fila %: la existencia no puede ser menor que lo retenido en conduces (%)', v_fila,
      (select retenido from _cant where fila = v_fila);
  end if;

  perform 1 from piezas where id in (select id from _cant where nueva is not null and nueva <> existencia) for update;
  insert into movimientos (empresa_id, pieza_id, tipo, d_existencia, d_retenido, existencia_despues, retenido_despues, motivo)
  select v_emp, id, 'inicial', nueva - existencia, 0, nueva, retenido, 'Carga desde Excel'
    from _cant where nueva is not null and nueva <> existencia;
  get diagnostics v_exist = row_count;
  perform set_config('inv.interno', '1', true);
  update piezas p set existencia = c.nueva from _cant c
   where p.id = c.id and c.nueva is not null and c.nueva <> c.existencia;
  perform set_config('inv.interno', '0', true);

  perform set_config('inv.rpc', '1', true);
  update piezas p set precio = c.precio from _cant c
   where p.id = c.id and c.precio is not null and c.precio is distinct from c.precio_actual;
  get diagnostics v_precios = row_count;
  perform set_config('inv.rpc', '0', true);

  return v_res || jsonb_build_object('existencias', v_exist, 'precios', v_precios);
end $$;

-- ── 4. Órdenes de compra ─────────────────────────────────────────────────────
alter table public.entradas drop constraint entradas_estado_check;
alter table public.entradas add constraint entradas_estado_check
  check (estado in ('borrador', 'pendiente_costo', 'costeada', 'anulada'));
alter table public.entradas add column enviada_por uuid, add column enviada_en timestamptz;
alter table public.entradas_costos alter column costo_promedio drop not null;
alter table public.entradas_costos alter column margen drop not null;

/** Margen que resulta de un costo y un precio, según cómo calcula la empresa. */
create function public._margen_de(p_costo numeric, p_precio numeric, p_modo text) returns numeric
language sql immutable as $$
  select case when p_costo is null or p_precio is null or p_costo <= 0 or p_precio <= 0 then null
              when p_modo = 'precio' then round((1 - p_costo / p_precio) * 100, 2)
              else round((p_precio / p_costo - 1) * 100, 2) end
$$;

/** Crea o reemplaza una orden en BORRADOR (no toca el inventario).
    p_lineas: [{pieza_id, cantidad, costo?, precio?}] (costo y precio solo con el permiso 'costos';
    sin ese permiso, se conservan los que ya tenía la orden). */
create function public.orden_guardar(p_orden bigint, p_proveedor bigint, p_documento text, p_notas text, p_lineas jsonb)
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
                               where coalesce(e ->> 'costo', e ->> 'precio') is not null) then
    raise exception 'No tiene permiso para poner costos y precios';
  end if;
  select margen_modo into v_modo from empresas where id = v_emp;

  drop table if exists _ant;
  create temp table _ant on commit drop as
  select l.pieza_id, l.precio_nuevo, c.costo_unitario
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
           max((e ->> 'costo')::numeric) as costo, max((e ->> 'precio')::numeric) as precio
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    if r.pieza_id is null or not exists (select 1 from piezas where id = r.pieza_id and empresa_id = v_emp) then
      raise exception 'Una de las piezas no existe en el inventario';
    end if;
    if r.cantidad is null or r.cantidad <= 0 then raise exception 'La cantidad debe ser mayor que cero'; end if;
    if r.costo < 0 or r.precio < 0 then raise exception 'El costo y el precio no pueden ser negativos'; end if;
    if not v_costos then        -- conserva lo que ya había puesto quien tiene el permiso
      select costo_unitario, precio_nuevo into r.costo, r.precio from _ant where pieza_id = r.pieza_id;
    end if;
    insert into entradas_lineas (entrada_id, empresa_id, pieza_id, cantidad, precio_nuevo)
    values (v_id, v_emp, r.pieza_id, r.cantidad, r.precio) returning id into v_linea;
    if r.costo is not null then
      insert into entradas_costos (linea_id, empresa_id, costo_unitario, margen)
      values (v_linea, v_emp, r.costo, _margen_de(r.costo, r.precio, v_modo));
    end if;
  end loop;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

/** Enviar al inventario: suma la existencia, guarda el costo promedio y pone el precio de venta. */
create function public.orden_enviar(p_orden bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  v entradas%rowtype; v_modo text; ln record; x record; v_ant numeric;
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
    raise exception 'Falta el costo o el precio de venta de alguna pieza';
  end if;

  for ln in select l.id, l.pieza_id, l.cantidad, l.precio_nuevo, c.costo_unitario
             from entradas_lineas l join entradas_costos c on c.linea_id = l.id
            where l.entrada_id = p_orden order by l.pieza_id loop
    perform _mover(ln.pieza_id, 'entrada', ln.cantidad, 0, 'Orden de compra ' || v.numero, p_orden);
    select * into x from _calculo_costo(ln.pieza_id, ln.cantidad, ln.costo_unitario, 0, true);
    select precio into v_ant from piezas where id = ln.pieza_id;
    perform set_config('inv.rpc', '1', true);
    update piezas set precio = ln.precio_nuevo where id = ln.pieza_id and precio is distinct from ln.precio_nuevo;
    perform set_config('inv.rpc', '0', true);
    insert into piezas_costos (pieza_id, empresa_id, costo, margen)
    values (ln.pieza_id, v.empresa_id, x.costo_promedio, _margen_de(x.costo_promedio, ln.precio_nuevo, v_modo))
    on conflict (pieza_id) do update
      set costo = excluded.costo, margen = excluded.margen, actualizado_por = auth.uid(), actualizado_en = now();
    update entradas_lineas set precio_anterior = v_ant where id = ln.id;
    update entradas_costos set costo_promedio = x.costo_promedio where linea_id = ln.id;
  end loop;
  update entradas set estado = 'costeada', enviada_por = auth.uid(), enviada_en = now(),
                      costeada_por = auth.uid(), costeada_en = now()
   where id = p_orden;
end $$;

/** Descartar un borrador (no toca el inventario). */
create function public.orden_descartar(p_orden bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not tengo_permiso('entradas') then raise exception 'No tiene permiso para órdenes de compra'; end if;
  update entradas set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(),
                      motivo_anulacion = 'Borrador descartado'
   where id = p_orden and empresa_id = mi_empresa() and estado = 'borrador';
  if not found then raise exception 'Solo se descarta una orden en borrador'; end if;
end $$;

-- Lista de órdenes para la pantalla (respeta RLS; el total de costo solo sale con el permiso).
create view public.vista_ordenes with (security_invoker = true) as
select e.id, e.empresa_id, e.numero, e.fecha, e.estado, e.documento, e.notas, e.creado_en, e.enviada_en,
       e.proveedor_id, pr.nombre as proveedor, u.nombre as creado_nombre, ue.nombre as enviada_nombre,
       t.lineas, t.unidades, t.total_venta,
       (select sum(l.cantidad * c.costo_unitario) from entradas_lineas l join entradas_costos c on c.linea_id = l.id
         where l.entrada_id = e.id) as total_costo
from entradas e
left join proveedores pr on pr.id = e.proveedor_id
left join usuarios u on u.user_id = e.creado_por
left join usuarios ue on ue.user_id = e.enviada_por
cross join lateral (
  select count(*)::int as lineas, coalesce(sum(l.cantidad), 0)::int as unidades,
         sum(l.cantidad * l.precio_nuevo) as total_venta
  from entradas_lineas l where l.entrada_id = e.id) t;

revoke all on function public.marca_unir(bigint, bigint), public._marcas_validar(),
  public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int),
  public.piezas_importar(jsonb, boolean), public._margen_de(numeric, numeric, text),
  public.orden_guardar(bigint, bigint, text, text, jsonb), public.orden_enviar(bigint),
  public.orden_descartar(bigint) from public, anon;
grant execute on function public.marca_unir(bigint, bigint),
  public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int),
  public.piezas_importar(jsonb, boolean), public._margen_de(numeric, numeric, text),
  public.orden_guardar(bigint, bigint, text, text, jsonb), public.orden_enviar(bigint),
  public.orden_descartar(bigint) to authenticated;
grant select on public.vista_ordenes to authenticated;
