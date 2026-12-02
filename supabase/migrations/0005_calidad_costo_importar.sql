-- ════════════════════════════════════════════════════════════════════════════
-- 0005 · Calidad sin guion y costo/margen en la carga inicial (pedidos del 1-dic-2026)
--
-- Calidad: -G genuina, -R reemplazo, -U usada (como antes). Sin guion: si la referencia
-- termina en G es genuina; cualquier otra (termine en U, en R o sin sufijo) es reemplazo.
-- Si alguien elige la calidad a mano y la referencia no trae guion, se respeta lo elegido.
--
-- Carga inicial: el archivo puede traer además Costo y Margen. Con precio + costo, el margen
-- se calcula; con costo + margen y sin precio, el precio se calcula.
-- ════════════════════════════════════════════════════════════════════════════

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
  elsif new.calidad is null then
    -- Sin guion: si termina en G es genuina; todo lo demás se toma como reemplazo.
    new.calidad := case when right(new.referencia, 1) = 'G' then 'genuina' else 'reemplazo' end;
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


-- Las piezas que quedaron sin calidad toman la regla nueva (sin usuario: el trigger no pide permisos).
update public.piezas set calidad = null where calidad is null;

create or replace function public.piezas_importar(p_filas jsonb, p_cargar_existencia boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa();
  v_res jsonb;
  v_exist int := 0; v_precios int := 0; v_costos int := 0; v_fila int;
  v_modo text := (select margen_modo from empresas where id = mi_empresa());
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
  select p.id, p.existencia, p.retenido, p.precio as precio_actual, c.existencia as nueva, c.fila,
         c.costo, c.margen,
         -- Precio: el del archivo; si no trae, sale del costo + margen.
         coalesce(c.precio, case when c.costo > 0 and c.margen is not null and (v_modo <> 'precio' or c.margen < 100)
                                 then case when v_modo = 'precio' then round(c.costo / (1 - c.margen / 100), 2)
                                           else round(c.costo * (1 + c.margen / 100), 2) end end) as precio
    from (select distinct on (upper(btrim(f.referencia))) upper(btrim(f.referencia)) as referencia,
                 f.existencia, f.precio, f.costo, f.margen, f.fila
            from jsonb_to_recordset(p_filas) as f(referencia text, existencia int, precio numeric, costo numeric,
                                                  margen numeric, fila int)
           order by upper(btrim(f.referencia)), f.fila) c
    join piezas p on p.empresa_id = v_emp and p.referencia = c.referencia;

  select fila into v_fila from _cant where nueva < 0 or precio < 0 or costo < 0 or margen < 0 order by fila limit 1;
  if found then raise exception 'Fila %: existencia, precio, costo y margen no pueden ser negativos', v_fila; end if;
  if v_modo = 'precio' then
    select fila into v_fila from _cant where margen >= 100 order by fila limit 1;
    if found then raise exception 'Fila %: con margen sobre el precio, el margen debe ser menor que 100', v_fila; end if;
  end if;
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

  -- Costo y margen (si el archivo trae costo). Sin margen en el archivo, sale del precio.
  insert into piezas_costos (pieza_id, empresa_id, costo, margen)
  select c.id, v_emp, c.costo, coalesce(c.margen, _margen_de(c.costo, coalesce(c.precio, c.precio_actual), v_modo))
    from _cant c where c.costo is not null
  on conflict (pieza_id) do update
    set costo = excluded.costo, margen = excluded.margen, actualizado_por = auth.uid(), actualizado_en = now()
    where (piezas_costos.costo, piezas_costos.margen) is distinct from (excluded.costo, excluded.margen);
  get diagnostics v_costos = row_count;

  return v_res || jsonb_build_object('existencias', v_exist, 'precios', v_precios, 'costos', v_costos);
end $$;


grant execute on function public.piezas_importar(jsonb, boolean) to authenticated;
