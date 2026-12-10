-- ════════════════════════════════════════════════════════════════════════════
-- 0038 · Margen objetivo desde Expherto (pedido del 9-dic-2026)
--   La carga de piezas tomaba el margen del precio de hoy, así que el margen real siempre coincidía con el
--   objetivo y «Márgenes y precios» (0037) salía vacía. Ahora migrar_piezas usa el «% de beneficio 1» de
--   Expherto (merc_porc_beneficio_1, campo margen del archivo) cuando es mayor que 0.
-- ════════════════════════════════════════════════════════════════════════════

/** [{codigo, referencia, nombre, marca, modelo, anio_desde, anio_hasta, calidad, precio, costo, margen?, codigo_alterno, codigo_corto,
      activa, almacenes: [{almacen (nombre), existencia, ubicacion}]}]
    La existencia de cada almacén queda en lo que dice el archivo (kardex «inicial», «Carga desde Expherto»).
    El almacén que no existe se crea. Referencia repetida: la segunda lleva « #código».
    0038: margen = el «% de beneficio 1» de Expherto (margen objetivo) si es mayor que 0; si no, el que da su precio. */
create or replace function public.migrar_piezas(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  r jsonb; a jsonb; v_id bigint; v_ref text; v_marca bigint; v_modelo bigint; v_alm bigint; v_pri bigint;
  v_actual int; v_n int; v_nuevos int := 0; v_cambiados int := 0; v_mov int := 0; v_avisos jsonb := '[]';
  v_modo text := (select margen_modo from empresas where id = p_empresa);
  v_precio numeric; v_costo numeric; v_margen numeric; v_cal text; v_d int; v_h int;
begin
  perform _migrar_inicio(p_empresa);
  v_pri := _almacen_principal(p_empresa);
  for r in select * from jsonb_array_elements(p_filas) loop
   begin   -- una pieza con un dato imposible no detiene la tanda: queda en los avisos
    v_id := null;
    v_ref := upper(btrim(r ->> 'referencia'));
    -- Años: fuera de 1950–2100 no se toman; al revés se ordenan; solo «hasta» = un año.
    v_d := case when (r ->> 'anio_desde')::int between 1950 and 2100 then (r ->> 'anio_desde')::int end;
    v_h := case when (r ->> 'anio_hasta')::int between 1950 and 2100 then (r ->> 'anio_hasta')::int end;
    if v_d is null then v_d := v_h; end if;
    if v_h < v_d then select v_h, v_d into v_d, v_h; end if;
    if nullif(v_ref, '') is null or nullif(btrim(r ->> 'nombre'), '') is null then
      v_avisos := v_avisos || jsonb_build_array('Pieza ' || coalesce(r ->> 'codigo', '?') || ' sin referencia o sin nombre: no se cargó');
      continue;
    end if;
    -- Marca y modelo (se crean si no están).
    v_marca := null; v_modelo := null;
    if nullif(btrim(r ->> 'marca'), '') is not null then
      select id into v_marca from marcas where empresa_id = p_empresa
         and (clave = clave(r ->> 'marca') or codigo_clave = clave(r ->> 'marca')) order by (clave = clave(r ->> 'marca')) desc limit 1;
      if v_marca is null then
        insert into marcas (empresa_id, nombre) values (p_empresa, r ->> 'marca') returning id into v_marca;
      end if;
      if nullif(btrim(r ->> 'modelo'), '') is not null then
        select id into v_modelo from modelos where empresa_id = p_empresa and marca_id = v_marca and clave = clave(r ->> 'modelo');
        if v_modelo is null then
          insert into modelos (empresa_id, marca_id, nombre) values (p_empresa, v_marca, r ->> 'modelo') returning id into v_modelo;
        end if;
      end if;
    end if;
    select id into v_id from piezas where empresa_id = p_empresa and codigo_origen = r ->> 'codigo';
    if v_id is null then
      select id into v_id from piezas where empresa_id = p_empresa and codigo_origen is null and referencia = v_ref;
    end if;
    if exists (select 1 from piezas where empresa_id = p_empresa and referencia = v_ref and id is distinct from v_id) then
      v_avisos := v_avisos || jsonb_build_array('Referencia repetida ' || v_ref || ': la pieza ' || (r ->> 'codigo') || ' queda como ' || v_ref || ' #' || (r ->> 'codigo'));
      v_ref := v_ref || ' #' || (r ->> 'codigo');
    end if;
    -- Calidad: si la referencia trae -G/-R/-U la pone el trigger; si no, la del archivo.
    v_cal := case when right(v_ref, 2) in ('-G', '-R', '-U') then null else nullif(r ->> 'calidad', '') end;
    v_precio := greatest(coalesce((r ->> 'precio')::numeric, 0), 0);
    v_costo := nullif((r ->> 'costo')::numeric, 0);
    if v_costo is not null and v_costo > v_precio and v_precio > 0 then
      v_avisos := v_avisos || jsonb_build_array(v_ref || ': el costo (' || v_costo || ') es mayor que el precio (' || v_precio || ')');
    end if;
    if v_id is null then
      insert into piezas (empresa_id, referencia, nombre, calidad, codigo_origen)
      values (p_empresa, v_ref, r ->> 'nombre', v_cal, r ->> 'codigo') returning id into v_id;
      v_nuevos := v_nuevos + 1;
    else
      v_cambiados := v_cambiados + 1;
    end if;
    update piezas set referencia = v_ref, nombre = r ->> 'nombre', codigo_origen = r ->> 'codigo',
           calidad = coalesce(v_cal, case when right(v_ref, 2) in ('-G', '-R', '-U') then null else calidad end),
           codigo_alterno = nullif(btrim(r ->> 'codigo_alterno'), ''),
           codigo_corto = nullif(btrim(r ->> 'codigo_corto'), ''),
           marca_id = v_marca, modelo_id = v_modelo,
           anio_desde = v_d, anio_hasta = v_h,
           precio = v_precio, activa = coalesce((r ->> 'activa')::boolean, true)
     where id = v_id;
    if v_costo is not null then
      -- Margen objetivo: el de Expherto (0038); sin él, el que da el precio (solo si pasa del costo y cabe: menos de 10,000 %).
      v_margen := nullif(r ->> 'margen', '')::numeric;
      if not coalesce(v_margen > 0 and v_margen < 9999 and (v_modo <> 'precio' or v_margen < 100), false) then
        v_margen := (select m from (select _margen_de(v_costo, v_precio, v_modo) m) x where v_precio > v_costo and m < 9999);
      end if;
      insert into piezas_costos (pieza_id, empresa_id, costo, margen)
      values (v_id, p_empresa, v_costo, v_margen)
      on conflict (pieza_id) do update set costo = excluded.costo, margen = excluded.margen, actualizado_en = now();
    end if;
    -- Existencia y ubicación de cada almacén.
    for a in select * from jsonb_array_elements(coalesce(r -> 'almacenes', '[]')) loop
      select id into v_alm from almacenes where empresa_id = p_empresa and clave = clave(a ->> 'almacen');
      if v_alm is null then
        insert into almacenes (empresa_id, nombre) values (p_empresa, a ->> 'almacen') returning id into v_alm;
      end if;
      v_n := greatest(coalesce((a ->> 'existencia')::numeric, 0), 0)::int;
      if coalesce((a ->> 'existencia')::numeric, 0) < 0 then
        v_avisos := v_avisos || jsonb_build_array(v_ref || ' en ' || (a ->> 'almacen') || ': existencia negativa (' || (a ->> 'existencia') || '), queda en 0');
      end if;
      insert into existencias (pieza_id, almacen_id, empresa_id) values (v_id, v_alm, p_empresa) on conflict do nothing;
      v_actual := coalesce((select existencia from existencias where pieza_id = v_id and almacen_id = v_alm), 0);
      if v_n <> v_actual then
        begin
          perform _mover(v_id, 'inicial', v_n - v_actual, 0, 'Carga desde Expherto', null, null, null, v_alm);
          v_mov := v_mov + 1;
        exception when others then
          v_avisos := v_avisos || jsonb_build_array(v_ref || ' en ' || (a ->> 'almacen') || ': ' || sqlerrm);
        end;
      end if;
      if a ? 'ubicacion' then
        if v_alm = v_pri then
          update piezas set ubicacion = nullif(upper(btrim(a ->> 'ubicacion')), '') where id = v_id;
        else
          insert into existencias (pieza_id, almacen_id, empresa_id, ubicacion)
          values (v_id, v_alm, p_empresa, nullif(upper(btrim(a ->> 'ubicacion')), ''))
          on conflict (pieza_id, almacen_id) do update set ubicacion = excluded.ubicacion;
        end if;
      end if;
      v_alm := null;
    end loop;
   exception when others then
    v_avisos := v_avisos || jsonb_build_array('Pieza ' || coalesce(r ->> 'codigo', '?') || ' (' || coalesce(r ->> 'referencia', '') || ') no se cargó: ' || sqlerrm);
   end;
  end loop;
  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_cambiados, 'existencias', v_mov, 'avisos', v_avisos);
end $$;

