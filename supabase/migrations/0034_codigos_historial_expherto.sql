-- ════════════════════════════════════════════════════════════════════════════
-- 0034 · Códigos de Expherto e historial del sistema anterior
--   · piezas.codigo_corto: el «Código» de Expherto (HD10073AR). El «Alterno» de Expherto
--     (la referencia sin sufijo) va en codigo_alterno. El buscador encuentra por los dos.
--   · Marcas con la abreviatura de Expherto (HD = HONDA, TY = TOYOTA): migrar_marcas.
--   · migrar_codigos: pone solo los códigos a piezas ya cargadas (no toca existencia ni precio).
--   · historial_anterior: el tarjetero de Expherto (ventas con su factura y precio, compras,
--     transferencias, devoluciones, entradas y salidas). Solo lo carga el superusuario
--     (migrar_historial); se lee con pieza_historial_anterior (costo solo con el permiso «costos»).
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Código corto ──────────────────────────────────────────────────────────
alter table public.piezas add column codigo_corto text;
create index piezas_codigo_corto on public.piezas (empresa_id, public.clave_codigo(codigo_corto));

create function public._piezas_corto() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.codigo_corto := nullif(upper(btrim(new.codigo_corto)), '');
  if tg_op = 'UPDATE' and new.codigo_corto is distinct from old.codigo_corto
     and auth.uid() is not null and coalesce(current_setting('inv.rpc', true), '0') <> '1'
     and coalesce(current_setting('inv.interno', true), '0') <> '1'
     and not tengo_permiso('editar_piezas') then
    raise exception 'No tiene permiso para cambiar los datos de la pieza';
  end if;
  return new;
end $$;
create trigger piezas_corto before insert or update on public.piezas
  for each row execute function public._piezas_corto();

grant insert (codigo_corto), update (codigo_corto) on public.piezas to authenticated;

-- ── 2. Buscador: devuelve y busca el código corto ────────────────────────────
drop function public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text);
create function public.piezas_buscar(
  p_nombre text default null, p_marca text default null, p_modelo text default null,
  p_anio int default null, p_referencia text default null, p_calidad text default null,
  p_con_existencia boolean default true, p_sin_existencia boolean default true,
  p_limite int default 300, p_desde int default 0, p_compras text default null)
returns table (id bigint, referencia text, codigo_alterno text, codigo_corto text, nombre text, marca text, marca_codigo text,
               modelo text, anio_desde smallint, anio_hasta smallint, calidad text, ubicacion text,
               precio numeric, existencia int, retenido int, disponible int,
               a_cotizar int, en_backorder int, en_camino int, almacenes jsonb)
language sql stable set search_path = public as $$
  with q as (select clave(p_nombre) n, clave(p_marca) ma, clave(p_modelo) mo, clave_codigo(p_referencia) r)
  select x.* from (
  select p.id, p.referencia, p.codigo_alterno, p.codigo_corto, p.nombre, ma.nombre as marca, ma.codigo, mo.nombre as modelo,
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
                     or strpos(coalesce(p.alt_clave, ''), q.r) > 0
                     or strpos(coalesce(clave_codigo(p.codigo_corto), ''), q.r) > 0)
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

-- ── 3. Carga desde Expherto: códigos y marcas ────────────────────────────────
/** [{codigo, referencia, nombre, marca, modelo, anio_desde, anio_hasta, calidad, precio, costo, codigo_alterno, codigo_corto,
      activa, almacenes: [{almacen (nombre), existencia, ubicacion}]}]
    La existencia de cada almacén queda en lo que dice el archivo (kardex «inicial», «Carga desde Expherto»).
    El almacén que no existe se crea. Referencia repetida: la segunda lleva « #código». */
create or replace function public.migrar_piezas(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  r jsonb; a jsonb; v_id bigint; v_ref text; v_marca bigint; v_modelo bigint; v_alm bigint; v_pri bigint;
  v_actual int; v_n int; v_nuevos int := 0; v_cambiados int := 0; v_mov int := 0; v_avisos jsonb := '[]';
  v_modo text := (select margen_modo from empresas where id = p_empresa);
  v_precio numeric; v_costo numeric; v_cal text; v_d int; v_h int;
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
      insert into piezas_costos (pieza_id, empresa_id, costo, margen)
      -- Margen solo si el precio pasa del costo y cabe (menos de 10,000 %; un costo casi en cero no da margen).
      values (v_id, p_empresa, v_costo, (select m from (select _margen_de(v_costo, v_precio, v_modo) m) x
                                          where v_precio > v_costo and m < 9999))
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

/** [{codigo, codigo_alterno, codigo_corto}]: solo los códigos de piezas ya cargadas (por su código de Expherto). */
create function public.migrar_codigos(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  perform _migrar_inicio(p_empresa);
  perform set_config('inv.interno', '1', true);   -- sin historial de cambios por cada pieza
  update piezas p
     set codigo_alterno = nullif(upper(btrim(r.codigo_alterno)), ''),
         codigo_corto   = nullif(upper(btrim(r.codigo_corto)), '')
    from jsonb_to_recordset(p_filas) as r(codigo text, codigo_alterno text, codigo_corto text)
   where p.empresa_id = p_empresa and p.codigo_origen = r.codigo
     and (p.codigo_alterno, p.codigo_corto) is distinct from
         (nullif(upper(btrim(r.codigo_alterno)), ''), nullif(upper(btrim(r.codigo_corto)), ''));
  get diagnostics v_n = row_count;
  perform set_config('inv.interno', '0', true);
  return jsonb_build_object('nuevos', 0, 'actualizados', v_n, 'avisos', '[]'::jsonb);
end $$;

/** [{nombre, codigo}]: la abreviatura de cada marca (HD = HONDA). La marca que no está se crea. */
create function public.migrar_marcas(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; v_id bigint; v_cod text; v_nuevos int := 0; v_cambiados int := 0; v_avisos jsonb := '[]';
begin
  perform _migrar_inicio(p_empresa);
  for r in select * from jsonb_array_elements(p_filas) loop
    continue when nullif(btrim(r ->> 'nombre'), '') is null;
    v_cod := nullif(upper(btrim(r ->> 'codigo')), '');
    select id into v_id from marcas where empresa_id = p_empresa
       and (clave = clave(r ->> 'nombre') or codigo_clave = clave(r ->> 'nombre'))
     order by (clave = clave(r ->> 'nombre')) desc limit 1;
    if v_id is null then
      insert into marcas (empresa_id, nombre) values (p_empresa, upper(btrim(r ->> 'nombre'))) returning id into v_id;
      v_nuevos := v_nuevos + 1;
    end if;
    if v_cod is not null and v_cod is distinct from (select codigo from marcas where id = v_id) then
      begin
        update marcas set codigo = v_cod where id = v_id;
        v_cambiados := v_cambiados + 1;
      exception when others then
        v_avisos := v_avisos || jsonb_build_array('Marca ' || (r ->> 'nombre') || ': el código ' || v_cod || ' no se puso (' || sqlerrm || ')');
      end;
    end if;
    v_id := null;
  end loop;
  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_cambiados, 'avisos', v_avisos);
end $$;

-- ── 4. Historial del sistema anterior (tarjetero de Expherto) ────────────────
create table public.historial_anterior (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null references public.empresas(id),
  pieza_id   bigint not null references public.piezas(id),
  fecha      date not null,
  tipo       text not null,           -- SIC conduce (venta) · FCN compra · TME/TMS transferencia · DFV/DFC devolución · EIM/SIM/EIR entrada/salida
  documento  text,
  almacen    text,                    -- nombre del almacén en Expherto (PRINCIPAL, HERRERA)
  entrada    numeric(12,2) not null default 0,
  salida     numeric(12,2) not null default 0,
  precio     numeric(14,2),           -- venta: el de la factura (sin ITBIS); compra: el del proveedor
  costo      numeric(14,2),
  descuento  numeric(6,2),            -- % de la factura
  detalle    text,                    -- cliente, proveedor o nota
  factura    text,                    -- venta: factura de Expherto; compra: factura del proveedor
  ncf        text,
  vendedor   text,
  pedido     text,                    -- orden de Expherto de la que salió el conduce
  origen     text,                    -- transferencia: de qué almacén
  destino    text                     -- transferencia: a qué almacén
);
create index historial_anterior_pieza on public.historial_anterior (pieza_id, fecha);
create index historial_anterior_empresa on public.historial_anterior (empresa_id);
alter table public.historial_anterior enable row level security;
revoke all on public.historial_anterior from anon, authenticated;

/** Filas del tarjetero de Expherto: [{p (código de la pieza), f, t, d, a, e, s, pr, co, ds, x, fa, ncf, v, o, de, al}].
    p_borrar (la primera tanda): borra antes el historial anterior de la empresa (recargar no duplica). */
create function public.migrar_historial(p_empresa bigint, p_filas jsonb, p_borrar boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_n int; v_total int := jsonb_array_length(p_filas);
begin
  perform _migrar_inicio(p_empresa);
  if p_borrar then delete from historial_anterior where empresa_id = p_empresa; end if;
  insert into historial_anterior (empresa_id, pieza_id, fecha, tipo, documento, almacen, entrada, salida,
                                  precio, costo, descuento, detalle, factura, ncf, vendedor, pedido, origen, destino)
  select p_empresa, pz.id, r.f, r.t, r.d, r.a, coalesce(r.e, 0), coalesce(r.s, 0),
         r.pr, r.co, r.ds, r.x, r.fa, r.ncf, r.v, r.o, r."de", r.al
    from jsonb_to_recordset(p_filas) as r(p text, f date, t text, d text, a text, e numeric, s numeric, pr numeric,
                                         co numeric, ds numeric, x text, fa text, ncf text, v text, o text, "de" text, al text)
    join piezas pz on pz.empresa_id = p_empresa and pz.codigo_origen = r.p;
  get diagnostics v_n = row_count;
  return jsonb_build_object('nuevos', v_n, 'actualizados', 0,
    'avisos', case when v_n < v_total then jsonb_build_array((v_total - v_n) || ' movimiento(s) de piezas que no están cargadas: no se pasaron')
                   else '[]'::jsonb end);
end $$;

/** Historial de Expherto de una pieza, del más nuevo al más viejo, con el saldo después de cada
    movimiento (por almacén y total). Costo y precio de compra solo con el permiso «costos». */
create function public.pieza_historial_anterior(p_pieza bigint)
returns table (id bigint, fecha date, tipo text, documento text, almacen text, entrada numeric, salida numeric,
               saldo_almacen numeric, saldo numeric, precio numeric, costo numeric, descuento numeric,
               detalle text, factura text, ncf text, vendedor text, pedido text, origen text, destino text)
language sql stable security definer set search_path = public as $$
  with h as (
    select h.*, row_number() over (order by h.fecha, case h.tipo when 'TMS' then 1 when 'TME' then 2 else case when h.entrada > 0 then 0 else 3 end end,
                                       h.documento, h.id) as orden
      from historial_anterior h
     where h.pieza_id = p_pieza and h.empresa_id = mi_empresa()
  )
  select h.id, h.fecha, h.tipo, h.documento, h.almacen, h.entrada, h.salida,
         sum(h.entrada - h.salida) over (partition by h.almacen order by h.orden),
         sum(h.entrada - h.salida) over (order by h.orden),
         case when h.tipo in ('FCN', 'DFC') and not tengo_permiso('costos') then null else h.precio end,
         case when tengo_permiso('costos') then h.costo end,
         h.descuento, h.detalle, h.factura, h.ncf, h.vendedor, h.pedido, h.origen, h.destino
    from h
   order by h.orden desc
$$;

-- ── Privilegios ──────────────────────────────────────────────────────────────
revoke all on function public._piezas_corto() from public, anon, authenticated;
revoke all on function public.migrar_codigos(bigint, jsonb), public.migrar_marcas(bigint, jsonb),
                       public.migrar_historial(bigint, jsonb, boolean), public.pieza_historial_anterior(bigint),
                       public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text)
  from public, anon;
grant execute on function public.migrar_codigos(bigint, jsonb), public.migrar_marcas(bigint, jsonb),
                          public.migrar_historial(bigint, jsonb, boolean), public.pieza_historial_anterior(bigint),
                          public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int, int, text)
  to authenticated;
