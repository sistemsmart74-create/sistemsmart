-- ════════════════════════════════════════════════════════════════════════════
-- 0002 · Importar el catálogo desde Excel, campos configurables por el superusuario,
--        calidad opcional y referencia única por empresa.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Calidad opcional ──────────────────────────────────────────────────────
-- En inventarios reales hay artículos sin calidad (gomas, aceites…) y en otros negocios el
-- campo puede estar apagado. Si la referencia termina en -G / -R / -U, la calidad sale de ahí.
alter table public.piezas alter column calidad drop not null;

create or replace function public._piezas_antes() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_interno boolean := coalesce(current_setting('inv.interno', true), '0') = '1';
  v_libre   boolean := coalesce(current_setting('inv.rpc', true), '0') = '1' or auth.uid() is null;
  v_suf     text;
begin
  new.nombre         := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  new.referencia     := upper(btrim(new.referencia));
  new.codigo_alterno := nullif(upper(btrim(new.codigo_alterno)), '');
  new.ubicacion      := nullif(upper(btrim(new.ubicacion)), '');
  v_suf := case right(new.referencia, 2) when '-G' then 'genuina' when '-R' then 'reemplazo'
                                         when '-U' then 'usada' end;
  if v_suf is not null then
    if new.calidad is not null and new.calidad <> v_suf then
      raise exception 'La referencia termina en % (%), pero la calidad dice %',
        right(new.referencia, 2), v_suf, new.calidad;
    end if;
    new.calidad := v_suf;
  end if;
  if not v_interno then
    if tg_op = 'INSERT' and (new.existencia <> 0 or new.retenido <> 0) then
      raise exception 'La pieza se crea en cero: la cantidad entra con una entrada de mercancía';
    end if;
    if tg_op = 'UPDATE' then
      if (new.existencia, new.retenido) is distinct from (old.existencia, old.retenido) then
        raise exception 'La cantidad no se cambia a mano: use una entrada o un ajuste de inventario';
      end if;
      new.editado_por := auth.uid();
      new.editado_en  := now();
    end if;
    if not v_libre then
      if tg_op = 'INSERT' then
        if new.precio <> 0 and not tengo_permiso('editar_precios') then
          raise exception 'No tiene permiso para poner precios';
        end if;
      else
        if new.precio <> old.precio and not tengo_permiso('editar_precios') then
          raise exception 'No tiene permiso para cambiar el precio';
        end if;
        if new.ubicacion is distinct from old.ubicacion and not tengo_permiso('editar_ubicacion') then
          raise exception 'No tiene permiso para cambiar la ubicación';
        end if;
        if (new.nombre, new.referencia, new.codigo_alterno, new.marca_id, new.modelo_id, new.anio_desde,
            new.anio_hasta, new.calidad, new.stock_minimo, new.foto_path, new.notas, new.activa)
           is distinct from
           (old.nombre, old.referencia, old.codigo_alterno, old.marca_id, old.modelo_id, old.anio_desde,
            old.anio_hasta, old.calidad, old.stock_minimo, old.foto_path, old.notas, old.activa)
           and not tengo_permiso('editar_piezas') then
          raise exception 'No tiene permiso para cambiar los datos de la pieza';
        end if;
      end if;
    end if;
  end if;
  if new.marca_id is not null
     and not exists (select 1 from marcas where id = new.marca_id and empresa_id = new.empresa_id) then
    raise exception 'La marca no es de esta empresa';
  end if;
  if new.modelo_id is not null and not exists (
       select 1 from modelos where id = new.modelo_id and empresa_id = new.empresa_id
         and (new.marca_id is null or marca_id = new.marca_id)) then
    raise exception 'El modelo no corresponde a la marca elegida';
  end if;
  return new;
end $$;

-- ── 2. Referencia única por empresa (tal como se escribe) ───────────────────
-- Se compara exacta (mayúsculas, sin espacios al borde): el inventario real tiene
-- "60261-SWA-A00G" y "60261SWA-A00G" como piezas distintas. El buscador las encuentra a las dos.
create unique index piezas_referencia_unica on public.piezas (empresa_id, referencia);

-- ── 3. Campos configurables (los decide el SUPERUSUARIO de la plataforma) ────
-- Nombre que se muestra y si el campo se usa. El admin de la empresa no los cambia.
alter table public.empresas add column campos jsonb not null default '{
  "articulo":       {"singular": "Pieza", "plural": "Piezas"},
  "codigo_alterno": {"nombre": "Código alterno", "activo": true},
  "marca":          {"nombre": "Marca",          "activo": true},
  "modelo":         {"nombre": "Modelo",         "activo": true},
  "anio":           {"nombre": "Año",            "activo": true},
  "calidad":        {"nombre": "Calidad",        "activo": true},
  "ubicacion":      {"nombre": "Ubicación",      "activo": true}
}'::jsonb;

create function public.plataforma_campos(p_empresa bigint, p_campos jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_plataforma() then raise exception 'Solo el superusuario configura los campos'; end if;
  if jsonb_typeof(p_campos) <> 'object' then raise exception 'Configuración no válida'; end if;
  update empresas set campos = campos || p_campos where id = p_empresa;
  if not found then raise exception 'La empresa no existe'; end if;
end $$;

-- ── 4. Buscador con paginación (para exportar todo, de 1000 en 1000) ─────────
drop function public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int);
create function public.piezas_buscar(
  p_nombre text default null, p_marca text default null, p_modelo text default null,
  p_anio int default null, p_referencia text default null, p_calidad text default null,
  p_con_existencia boolean default true, p_sin_existencia boolean default true,
  p_limite int default 300, p_desde int default 0)
returns table (id bigint, referencia text, codigo_alterno text, nombre text, marca text, modelo text,
               anio_desde smallint, anio_hasta smallint, calidad text, ubicacion text, precio numeric,
               existencia int, retenido int, disponible int)
language sql stable set search_path = public as $$
  with q as (select clave(p_nombre) n, clave(p_marca) ma, clave(p_modelo) mo, clave_codigo(p_referencia) r)
  select p.id, p.referencia, p.codigo_alterno, p.nombre, ma.nombre, mo.nombre,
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
    and (q.ma is null or strpos(coalesce(ma.clave, ''), q.ma) > 0 or exists (
          select 1 from modelos i join marcas im on im.id = i.marca_id
          where i.id = any(mo.incluye) and strpos(im.clave, q.ma) > 0))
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

-- ── 5. Importar el catálogo (todo o nada) ───────────────────────────────────
-- p_filas: [{referencia, alterno, nombre, marca, modelo, anio_desde, anio_hasta, ubicacion}]
-- (la pantalla ya leyó el Excel y limpió años y códigos). Cantidades y precios NO se importan:
-- la existencia entra con entradas y el precio con costo + margen.
-- Referencia que ya existe → se actualizan sus datos; una celda vacía no borra lo que había.
-- Modelo con "/" (HILUX/FORTUNER) → modelo combinado; sus partes se crean como modelos sencillos.
create function public.piezas_importar(p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa();
  v_marcas int; v_modelos int; v_nuevas int; v_cambiadas int; v_total int;
begin
  if v_emp is null or not tengo_permiso('editar_piezas') then
    raise exception 'No tiene permiso para importar piezas';
  end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then
    raise exception 'El archivo no trae filas';
  end if;
  drop table if exists _imp, _mod, _res;

  create temp table _imp on commit drop as
  select distinct on (upper(btrim(f.referencia)))
         upper(btrim(f.referencia)) as referencia,
         nullif(upper(btrim(f.alterno)), '') as alterno,
         upper(regexp_replace(btrim(f.nombre), '\s+', ' ', 'g')) as nombre,
         nullif(upper(regexp_replace(btrim(f.marca), '\s+', ' ', 'g')), '') as marca,
         nullif(upper(regexp_replace(regexp_replace(btrim(f.modelo), '\s*/\s*', '/', 'g'), '\s+', ' ', 'g')), '') as modelo,
         f.anio_desde, f.anio_hasta,
         nullif(upper(btrim(f.ubicacion)), '') as ubicacion,
         f.fila
    from jsonb_to_recordset(p_filas) as f(referencia text, alterno text, nombre text, marca text, modelo text,
                                          anio_desde smallint, anio_hasta smallint, ubicacion text, fila int)
   order by upper(btrim(f.referencia)), f.fila;   -- referencia repetida en el archivo: vale la primera

  if exists (select 1 from _imp where referencia is null or referencia = '' or nombre is null or nombre = '') then
    raise exception 'Fila %: la referencia y el nombre son obligatorios',
      (select fila from _imp where coalesce(referencia, '') = '' or coalesce(nombre, '') = '' order by fila limit 1);
  end if;
  if exists (select 1 from _imp where anio_hasta < anio_desde or (anio_hasta is not null and anio_desde is null)) then
    raise exception 'Fila %: el rango de años no es válido',
      (select fila from _imp where anio_hasta < anio_desde or (anio_hasta is not null and anio_desde is null) order by fila limit 1);
  end if;

  -- Marcas que faltan
  insert into marcas (empresa_id, nombre)
  select distinct v_emp, i.marca from _imp i
   where i.marca is not null and clave(i.marca) is not null
     and not exists (select 1 from marcas m where m.empresa_id = v_emp and m.clave = clave(i.marca))
  on conflict do nothing;
  get diagnostics v_marcas = row_count;

  -- Modelos sencillos (cada parte de "A/B/C") y luego los combinados
  create temp table _mod on commit drop as
  select distinct i.marca, i.modelo,
         array(select distinct on (clave(x)) btrim(x) from unnest(string_to_array(i.modelo, '/')) x
               where clave(x) is not null order by clave(x)) as partes
    from _imp i where i.modelo is not null and i.marca is not null and clave(i.marca) is not null;

  insert into modelos (empresa_id, marca_id, nombre)
  select distinct v_emp, m.id, p.parte
    from _mod d join marcas m on m.empresa_id = v_emp and m.clave = clave(d.marca)
    cross join lateral unnest(d.partes) as p(parte)
   where not exists (select 1 from modelos x where x.empresa_id = v_emp and x.marca_id = m.id and x.clave = clave(p.parte))
  on conflict do nothing;
  get diagnostics v_modelos = row_count;

  insert into modelos (empresa_id, marca_id, nombre, incluye)
  select distinct on (m.id, clave(d.modelo)) v_emp, m.id, d.modelo,
         array(select x.id from modelos x where x.empresa_id = v_emp and x.marca_id = m.id
                 and x.clave = any(array(select clave(p) from unnest(d.partes) p)) and cardinality(x.incluye) = 0)
    from _mod d join marcas m on m.empresa_id = v_emp and m.clave = clave(d.marca)
   where cardinality(d.partes) >= 2
     and not exists (select 1 from modelos x where x.empresa_id = v_emp and x.marca_id = m.id and x.clave = clave(d.modelo))
  on conflict do nothing;
  get diagnostics v_total = row_count;
  v_modelos := v_modelos + v_total;

  -- Piezas: nuevas y cambiadas
  create temp table _res on commit drop as
  select i.*, m.id as marca_id,
         (select x.id from modelos x where x.empresa_id = v_emp and x.marca_id = m.id and x.clave = clave(i.modelo)) as modelo_id,
         p.id as pieza_id
    from _imp i
    left join marcas m on m.empresa_id = v_emp and m.clave = clave(i.marca)
    left join piezas p on p.empresa_id = v_emp and p.referencia = i.referencia;

  insert into piezas (empresa_id, nombre, referencia, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, ubicacion)
  select v_emp, nombre, referencia, alterno, marca_id, modelo_id, anio_desde, anio_hasta, ubicacion
    from _res where pieza_id is null;
  get diagnostics v_nuevas = row_count;

  update piezas p
     set nombre         = r.nombre,
         codigo_alterno = coalesce(r.alterno, p.codigo_alterno),
         marca_id       = coalesce(r.marca_id, p.marca_id),
         modelo_id      = case when r.marca_id is not null then coalesce(r.modelo_id, case when r.marca_id = p.marca_id then p.modelo_id end) else p.modelo_id end,
         anio_desde     = coalesce(r.anio_desde, p.anio_desde),
         anio_hasta     = case when r.anio_desde is not null then r.anio_hasta else p.anio_hasta end,
         ubicacion      = coalesce(r.ubicacion, p.ubicacion)
    from _res r
   where r.pieza_id = p.id
     and (p.nombre, p.codigo_alterno, p.marca_id, p.modelo_id, p.anio_desde, p.anio_hasta, p.ubicacion)
         is distinct from
         (r.nombre, coalesce(r.alterno, p.codigo_alterno), coalesce(r.marca_id, p.marca_id),
          case when r.marca_id is not null then coalesce(r.modelo_id, case when r.marca_id = p.marca_id then p.modelo_id end) else p.modelo_id end,
          coalesce(r.anio_desde, p.anio_desde), case when r.anio_desde is not null then r.anio_hasta else p.anio_hasta end,
          coalesce(r.ubicacion, p.ubicacion));
  get diagnostics v_cambiadas = row_count;

  return jsonb_build_object(
    'filas', (select count(*) from _imp),
    'nuevas', v_nuevas, 'actualizadas', v_cambiadas,
    'sin_cambios', (select count(*) from _imp) - v_nuevas - v_cambiadas,
    'marcas_nuevas', v_marcas, 'modelos_nuevos', v_modelos);
end $$;

-- ── 6. Privilegios de lo nuevo ───────────────────────────────────────────────
revoke all on function public.plataforma_campos(bigint, jsonb), public.piezas_importar(jsonb),
  public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int) from public, anon;
grant execute on function public.plataforma_campos(bigint, jsonb), public.piezas_importar(jsonb),
  public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int) to authenticated;
