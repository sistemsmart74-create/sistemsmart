-- ════════════════════════════════════════════════════════════════════════════
-- 0031 · Vendedores y comisiones · herramientas para migrar desde Expherto (8-dic-2026)
--
-- · Vendedores: catálogo por empresa (enlazado opcionalmente a un usuario) con las comisiones
--   como en Expherto: venta de contado, cobro de crédito según los días desde la factura
--   (0-30, 31-45, 46-60, 61-90, 91-120, 121+) y cobro con tarjeta. El cliente tiene su vendedor;
--   la orden, el conduce y la factura guardan el vendedor (el del usuario que la hace; si no
--   es vendedor, el del cliente). Reporte `comisiones(desde, hasta)` sobre la base sin ITBIS.
-- · Código de Expherto (`codigo_origen`) en piezas, clientes, proveedores y vendedores: enlaza
--   el historial y permite volver a cargar sin duplicar.
-- · Carga (solo el superusuario, a una empresa): migrar_vendedores / _proveedores / _clientes /
--   _piezas (catálogo, precio, costo, existencia y ubicación POR ALMACÉN). Devuelven avisos.
-- · Reinicio de empresa (solo el superusuario): borra todos los datos y deja usuarios,
--   almacenes, catálogo de cuentas y la configuración fiscal.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Vendedores ────────────────────────────────────────────────────────────
create table public.vendedores (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null default public.mi_empresa() references public.empresas(id),
  nombre        text not null check (btrim(nombre) <> ''),
  usuario_id    uuid references public.usuarios(user_id),
  activo        boolean not null default true,
  codigo_origen text,
  com_contado   numeric(5,2) not null default 0 check (com_contado between 0 and 100),
  com_tarjeta   numeric(5,2) not null default 0 check (com_tarjeta between 0 and 100),
  com_0_30      numeric(5,2) not null default 0 check (com_0_30 between 0 and 100),
  com_31_45     numeric(5,2) not null default 0 check (com_31_45 between 0 and 100),
  com_46_60     numeric(5,2) not null default 0 check (com_46_60 between 0 and 100),
  com_61_90     numeric(5,2) not null default 0 check (com_61_90 between 0 and 100),
  com_91_120    numeric(5,2) not null default 0 check (com_91_120 between 0 and 100),
  com_121       numeric(5,2) not null default 0 check (com_121 between 0 and 100),
  creado_en     timestamptz not null default now(),
  clave         text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, clave)
);
create unique index vendedores_usuario on public.vendedores (usuario_id) where usuario_id is not null;
create unique index vendedores_origen on public.vendedores (empresa_id, codigo_origen) where codigo_origen is not null;

create function public._vendedores_antes() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.nombre := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  if new.usuario_id is not null and not exists (
       select 1 from usuarios where user_id = new.usuario_id and empresa_id = new.empresa_id) then
    raise exception 'El usuario no es de esta empresa';
  end if;
  return new;
end $$;
create trigger vendedores_antes before insert or update on public.vendedores
  for each row execute function public._vendedores_antes();

/** Crear o cambiar un vendedor (solo el admin). p_datos: nombre, usuario_id, activo y com_*. */
create function public.vendedor_guardar(p_id bigint, p_datos jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_id bigint; d jsonb := coalesce(p_datos, '{}');
begin
  if v_emp is null or not es_admin() then raise exception 'Solo el administrador maneja los vendedores'; end if;
  if nullif(btrim(d ->> 'nombre'), '') is null then raise exception 'Escriba el nombre del vendedor'; end if;
  if exists (select 1 from vendedores where empresa_id = v_emp and clave = clave(d ->> 'nombre') and id is distinct from p_id) then
    raise exception 'Ya hay un vendedor con ese nombre';
  end if;
  if nullif(d ->> 'usuario_id', '') is not null and exists (
       select 1 from vendedores where usuario_id = (d ->> 'usuario_id')::uuid and id is distinct from p_id) then
    raise exception 'Ese usuario ya es otro vendedor';
  end if;
  if p_id is null then
    insert into vendedores (empresa_id, nombre) values (v_emp, d ->> 'nombre') returning id into v_id;
  else
    select id into v_id from vendedores where id = p_id and empresa_id = v_emp;
    if v_id is null then raise exception 'El vendedor no existe'; end if;
  end if;
  update vendedores set
    nombre      = d ->> 'nombre',
    usuario_id  = nullif(d ->> 'usuario_id', '')::uuid,
    activo      = coalesce((d ->> 'activo')::boolean, true),
    com_contado = coalesce((d ->> 'com_contado')::numeric, 0),
    com_tarjeta = coalesce((d ->> 'com_tarjeta')::numeric, 0),
    com_0_30    = coalesce((d ->> 'com_0_30')::numeric, 0),
    com_31_45   = coalesce((d ->> 'com_31_45')::numeric, 0),
    com_46_60   = coalesce((d ->> 'com_46_60')::numeric, 0),
    com_61_90   = coalesce((d ->> 'com_61_90')::numeric, 0),
    com_91_120  = coalesce((d ->> 'com_91_120')::numeric, 0),
    com_121     = coalesce((d ->> 'com_121')::numeric, 0)
  where id = v_id;
  return v_id;
end $$;

-- Cliente, orden, conduce y factura llevan su vendedor.
alter table public.clientes   add column vendedor_id bigint references public.vendedores(id);
alter table public.pedidos    add column vendedor_id bigint references public.vendedores(id);
alter table public.conduces   add column vendedor_id bigint references public.vendedores(id);
alter table public.facturas   add column vendedor_id bigint references public.vendedores(id);
grant insert (vendedor_id), update (vendedor_id) on public.clientes to authenticated;

/** El vendedor de un documento nuevo: el del usuario que lo hace; si no es vendedor, el del cliente. */
create function public._vendedor_de(p_cliente bigint) returns bigint
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select id from vendedores where usuario_id = auth.uid() and activo),
    (select c.vendedor_id from clientes c join vendedores v on v.id = c.vendedor_id where c.id = p_cliente and v.activo))
$$;

create function public._pedidos_vendedor() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.vendedor_id is null then new.vendedor_id := _vendedor_de(new.cliente_id); end if;
  return new;
end $$;
create trigger pedidos_vendedor before insert on public.pedidos
  for each row execute function public._pedidos_vendedor();

create function public._conduces_vendedor() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_ped bigint := nullif(current_setting('inv.pedido', true), '')::bigint;
begin
  if new.vendedor_id is null and v_ped is not null then
    select vendedor_id into new.vendedor_id from pedidos where id = v_ped;
  end if;
  if new.vendedor_id is null then new.vendedor_id := _vendedor_de(new.cliente_id); end if;
  return new;
end $$;
create trigger conduces_vendedor before insert on public.conduces
  for each row execute function public._conduces_vendedor();

create function public._facturas_vendedor() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.vendedor_id is null then
    select vendedor_id into new.vendedor_id from conduces where id = new.conduce_id;
  end if;
  return new;
end $$;
create trigger facturas_vendedor before insert on public.facturas
  for each row execute function public._facturas_vendedor();

/** Porcentaje del vendedor para un cobro de crédito según los días desde la factura. */
create function public._com_tramo(v public.vendedores, p_dias int) returns numeric
language sql immutable as $$
  select case when p_dias <= 30 then v.com_0_30 when p_dias <= 45 then v.com_31_45
              when p_dias <= 60 then v.com_46_60 when p_dias <= 90 then v.com_61_90
              when p_dias <= 120 then v.com_91_120 else v.com_121 end
$$;

/** Comisiones del período (admin o finanzas). Base = parte sin ITBIS de lo cobrado.
    Contado: la factura de contado (con tarjeta, el % de tarjeta). Crédito: cada cobro aplicado,
    con el % del tramo de días entre la factura y el cobro (con tarjeta, el % de tarjeta). */
create function public.comisiones(p_desde date, p_hasta date)
returns table (vendedor_id bigint, vendedor text, tipo text, fecha date, factura_id bigint, factura_numero int,
               cliente text, recibo_numero int, dias int, cobrado numeric, base numeric, porcentaje numeric, comision numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare v_emp bigint := mi_empresa();
begin
  if v_emp is null or not (es_admin() or tengo_permiso('finanzas')) then
    raise exception 'No tiene permiso para ver las comisiones';
  end if;
  return query
  with contado as (
    select f.vendedor_id, 'contado'::text as tipo, (f.fecha at time zone 'America/Santo_Domingo')::date as fecha,
           f.id as factura_id, f.numero as factura_numero, f.cliente ->> 'nombre' as cliente, p.numero as recibo_numero,
           0 as dias, f.total as cobrado, coalesce(f.base, f.total - f.itbis) as base, p.metodo
      from facturas f
      left join lateral (select numero, metodo from pagos where factura_id = f.id and not anulado order by id limit 1) p on true
     where f.empresa_id = v_emp and not f.anulada and f.condicion = 'contado' and f.vendedor_id is not null
       and (f.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta
  ), credito as (
    select f.vendedor_id, 'cobro'::text, (p.fecha at time zone 'America/Santo_Domingo')::date,
           f.id, f.numero, f.cliente ->> 'nombre', p.numero,
           ((p.fecha at time zone 'America/Santo_Domingo')::date - (f.fecha at time zone 'America/Santo_Domingo')::date)::int,
           a.monto, round(a.monto * coalesce(f.base, f.total - f.itbis) / nullif(f.total, 0), 2), p.metodo
      from pago_aplicaciones a
      join pagos p on p.id = a.pago_id
      join facturas f on f.id = a.factura_id
     where a.empresa_id = v_emp and not p.anulado and p.tipo = 'cobro' and p.factura_id is null
       and not f.anulada and f.condicion = 'credito' and f.vendedor_id is not null
       and (p.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta
  ), todo as (select * from contado union all select * from credito)
  select t.vendedor_id, v.nombre, t.tipo, t.fecha, t.factura_id, t.factura_numero, t.cliente, t.recibo_numero, t.dias,
         t.cobrado, t.base,
         x.pct, round(coalesce(t.base, 0) * x.pct / 100, 2)
    from todo t join vendedores v on v.id = t.vendedor_id
    cross join lateral (select case when t.metodo = 'tarjeta' then v.com_tarjeta
                                    when t.tipo = 'contado' then v.com_contado
                                    else _com_tramo(v, t.dias) end as pct) x
   order by v.nombre, t.fecha, t.factura_numero;
end $$;

-- ── 2. Código de Expherto ────────────────────────────────────────────────────
alter table public.piezas      add column codigo_origen text;
alter table public.clientes    add column codigo_origen text;
alter table public.proveedores add column codigo_origen text;
create unique index piezas_origen      on public.piezas (empresa_id, codigo_origen)      where codigo_origen is not null;
create unique index clientes_origen    on public.clientes (empresa_id, codigo_origen)    where codigo_origen is not null;
create unique index proveedores_origen on public.proveedores (empresa_id, codigo_origen) where codigo_origen is not null;

-- El cliente cargado desde Expherto conserva su código (el contador sigue después del mayor).
create or replace function public._clientes_antes() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_migrar boolean := coalesce(current_setting('inv.migrar', true), '0') = '1';
begin
  new.nombre := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    if not (v_migrar and new.codigo is not null) then
      new.codigo := public._siguiente(new.empresa_id, 'cliente');
    end if;
  elsif new.codigo <> old.codigo then
    raise exception 'El código del cliente no cambia';
  end if;
  if v_migrar then return new; end if;
  -- El descuento lo pone quien tiene el permiso (auth.uid() null = script de carga).
  if auth.uid() is not null and not tengo_permiso('descuentos')
     and (case when tg_op = 'INSERT' then new.descuento <> 0 else new.descuento <> old.descuento end) then
    raise exception 'No tiene permiso para poner descuentos';
  end if;
  -- El crédito (límite y días) lo aprueba quien tiene el permiso de finanzas.
  if auth.uid() is not null and not tengo_permiso('finanzas')
     and (case when tg_op = 'INSERT' then new.credito_limite <> 0 or new.credito_dias <> 30
               else new.credito_limite <> old.credito_limite or new.credito_dias <> old.credito_dias end) then
    raise exception 'No tiene permiso para dar crédito a clientes';
  end if;
  return new;
end $$;

-- ── 3. Carga desde Expherto (superusuario) ───────────────────────────────────
create function public._migrar_inicio(p_empresa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_plataforma() then raise exception 'Solo el superusuario carga datos de otro sistema'; end if;
  if not exists (select 1 from empresas where id = p_empresa) then raise exception 'La empresa no existe'; end if;
  perform set_config('inv.migrar', '1', true);
  perform set_config('inv.rpc', '1', true);
end $$;

/** [{codigo, nombre, activo, com_contado, com_tarjeta, com_0_30 … com_121}] */
create function public.migrar_vendedores(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; v_id bigint; v_nuevos int := 0; v_cambiados int := 0;
begin
  perform _migrar_inicio(p_empresa);
  for r in select * from jsonb_array_elements(p_filas) loop
    select id into v_id from vendedores where empresa_id = p_empresa
       and (codigo_origen = r ->> 'codigo' or (codigo_origen is null and clave = clave(r ->> 'nombre')));
    if v_id is null then
      insert into vendedores (empresa_id, nombre, codigo_origen) values (p_empresa, r ->> 'nombre', r ->> 'codigo') returning id into v_id;
      v_nuevos := v_nuevos + 1;
    else
      v_cambiados := v_cambiados + 1;
    end if;
    update vendedores set nombre = r ->> 'nombre', codigo_origen = r ->> 'codigo',
           activo = coalesce((r ->> 'activo')::boolean, true),
           com_contado = coalesce((r ->> 'com_contado')::numeric, 0), com_tarjeta = coalesce((r ->> 'com_tarjeta')::numeric, 0),
           com_0_30 = coalesce((r ->> 'com_0_30')::numeric, 0), com_31_45 = coalesce((r ->> 'com_31_45')::numeric, 0),
           com_46_60 = coalesce((r ->> 'com_46_60')::numeric, 0), com_61_90 = coalesce((r ->> 'com_61_90')::numeric, 0),
           com_91_120 = coalesce((r ->> 'com_91_120')::numeric, 0), com_121 = coalesce((r ->> 'com_121')::numeric, 0)
     where id = v_id;
    v_id := null;
  end loop;
  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_cambiados, 'avisos', '[]'::jsonb);
end $$;

/** [{codigo, nombre, rnc, telefono, correo, direccion, contacto, pais, notas, activo}] */
create function public.migrar_proveedores(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; v_id bigint; v_nom text; v_nuevos int := 0; v_cambiados int := 0; v_avisos jsonb := '[]';
begin
  perform _migrar_inicio(p_empresa);
  for r in select * from jsonb_array_elements(p_filas) loop
    v_nom := upper(regexp_replace(btrim(r ->> 'nombre'), '\s+', ' ', 'g'));
    if nullif(v_nom, '') is null then
      v_avisos := v_avisos || jsonb_build_array('Proveedor ' || (r ->> 'codigo') || ' sin nombre: no se cargó');
      continue;
    end if;
    select id into v_id from proveedores where empresa_id = p_empresa and codigo_origen = r ->> 'codigo';
    if v_id is null then
      select id into v_id from proveedores where empresa_id = p_empresa and codigo_origen is null and clave = clave(v_nom);
    end if;
    -- Dos proveedores con el mismo nombre: el segundo lleva su código.
    if exists (select 1 from proveedores where empresa_id = p_empresa and clave = clave(v_nom) and id is distinct from v_id) then
      v_avisos := v_avisos || jsonb_build_array('Proveedor repetido «' || v_nom || '»: el código ' || (r ->> 'codigo') || ' queda como «' || v_nom || ' (' || (r ->> 'codigo') || ')»');
      v_nom := v_nom || ' (' || (r ->> 'codigo') || ')';
    end if;
    if v_id is null then
      insert into proveedores (empresa_id, nombre, codigo_origen) values (p_empresa, v_nom, r ->> 'codigo') returning id into v_id;
      v_nuevos := v_nuevos + 1;
    else
      v_cambiados := v_cambiados + 1;
    end if;
    update proveedores set nombre = v_nom, codigo_origen = r ->> 'codigo',
           rnc = nullif(btrim(r ->> 'rnc'), ''), telefono = nullif(btrim(r ->> 'telefono'), ''),
           correo = nullif(btrim(r ->> 'correo'), ''), direccion = nullif(btrim(r ->> 'direccion'), ''),
           contacto = nullif(btrim(r ->> 'contacto'), ''), pais = nullif(btrim(r ->> 'pais'), ''),
           notas = nullif(btrim(r ->> 'notas'), ''), activo = coalesce((r ->> 'activo')::boolean, true)
     where id = v_id;
    v_id := null;
  end loop;
  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_cambiados, 'avisos', v_avisos);
end $$;

/** [{codigo (número), nombre, rnc, telefono, whatsapp, direccion, correo, descuento, limite, dias, vendedor (código), notas, activo}] */
create function public.migrar_clientes(p_empresa bigint, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; v_id bigint; v_cod int; v_nuevos int := 0; v_cambiados int := 0; v_avisos jsonb := '[]'; v_desc numeric;
begin
  perform _migrar_inicio(p_empresa);
  for r in select * from jsonb_array_elements(p_filas) loop
    if nullif(btrim(r ->> 'nombre'), '') is null then
      v_avisos := v_avisos || jsonb_build_array('Cliente ' || (r ->> 'codigo') || ' sin nombre: no se cargó');
      continue;
    end if;
   begin
    v_desc := least(greatest(coalesce((r ->> 'descuento')::numeric, 0), 0), 100);
    v_cod := nullif(regexp_replace(r ->> 'codigo', '\D', '', 'g'), '')::int;
    select id into v_id from clientes where empresa_id = p_empresa and codigo_origen = r ->> 'codigo';
    if v_id is null then
      -- El código ya lo tiene otro cliente (p. ej. uno de prueba): el nuevo toma el siguiente.
      if v_cod is not null and exists (select 1 from clientes where empresa_id = p_empresa and codigo = v_cod) then
        v_cod := (select max(codigo) + 1 from clientes where empresa_id = p_empresa);
        v_avisos := v_avisos || jsonb_build_array('Cliente ' || (r ->> 'codigo') || ': el código ya está usado, queda con el ' || v_cod);
      end if;
      insert into clientes (empresa_id, codigo, nombre, codigo_origen) values (p_empresa, v_cod, r ->> 'nombre', r ->> 'codigo')
      returning id into v_id;
      v_nuevos := v_nuevos + 1;
    else
      v_cambiados := v_cambiados + 1;
    end if;
    update clientes set nombre = r ->> 'nombre',
           rnc_cedula = nullif(regexp_replace(coalesce(r ->> 'rnc', ''), '[^0-9]', '', 'g'), ''),
           telefono = nullif(btrim(r ->> 'telefono'), ''), whatsapp = nullif(btrim(r ->> 'whatsapp'), ''),
           direccion = nullif(btrim(r ->> 'direccion'), ''), correo = nullif(btrim(r ->> 'correo'), ''),
           descuento = v_desc,
           credito_limite = greatest(coalesce((r ->> 'limite')::numeric, 0), 0),
           credito_dias = least(greatest(coalesce((r ->> 'dias')::int, 30), 0), 365),
           vendedor_id = (select id from vendedores where empresa_id = p_empresa and codigo_origen = r ->> 'vendedor'),
           notas = nullif(btrim(r ->> 'notas'), ''), activo = coalesce((r ->> 'activo')::boolean, true)
     where id = v_id;
   exception when others then
    v_avisos := v_avisos || jsonb_build_array('Cliente ' || coalesce(r ->> 'codigo', '?') || ' no se cargó: ' || sqlerrm);
   end;
    v_id := null;
  end loop;
  -- El contador de clientes sigue después del mayor código.
  insert into contadores (empresa_id, tipo, ultimo)
  values (p_empresa, 'cliente', coalesce((select max(codigo) from clientes where empresa_id = p_empresa), 0))
  on conflict (empresa_id, tipo) do update set ultimo = greatest(contadores.ultimo, excluded.ultimo);
  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_cambiados, 'avisos', v_avisos);
end $$;

/** [{codigo, referencia, nombre, marca, modelo, anio_desde, anio_hasta, calidad, precio, costo, codigo_alterno,
      activa, almacenes: [{almacen (nombre), existencia, ubicacion}]}]
    La existencia de cada almacén queda en lo que dice el archivo (kardex «inicial», «Carga desde Expherto»).
    El almacén que no existe se crea. Referencia repetida: la segunda lleva « #código». */
create function public.migrar_piezas(p_empresa bigint, p_filas jsonb) returns jsonb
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

-- ── 4. Reinicio de empresa (superusuario) ────────────────────────────────────
/** Borra TODOS los datos de la empresa (piezas, clientes, documentos, kardex, contabilidad…).
    Quedan: la empresa, sus usuarios, sus almacenes, el catálogo de cuentas y la configuración
    fiscal (secuencias NCF y e-CF). p_confirmar = código de la empresa (slug). No se deshace. */
create function public.plataforma_reiniciar(p_empresa bigint, p_confirmar text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_slug text; v_quedan text[]; v_t text; v_n int; v_res jsonb := '{}'; v_avance boolean; v_vuelta int := 0;
  v_fk record;
  v_guardar text[] := array['empresas', 'usuarios', 'almacenes', 'cuentas_contables', 'ncf_secuencias',
                            'ecf_config', 'ecf_certificados', 'plataforma_admins'];
begin
  if not es_plataforma() then raise exception 'Solo el superusuario reinicia una empresa'; end if;
  select slug into v_slug from empresas where id = p_empresa;
  if v_slug is null then raise exception 'La empresa no existe'; end if;
  if p_confirmar is distinct from v_slug then raise exception 'Escriba el código de la empresa (%) para confirmar', v_slug; end if;

  select array_agg(c.table_name::text order by c.table_name) into v_quedan
    from information_schema.columns c join information_schema.tables t
      on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
   where c.table_schema = 'public' and c.column_name = 'empresa_id' and c.table_name <> all (v_guardar);

  -- Los triggers de la aplicación (bloqueos, kardex, asientos) no corren mientras se borra.
  set constraints all immediate;   -- lo diferido de esta transacción se resuelve antes
  foreach v_t in array v_quedan loop
    execute format('alter table public.%I disable trigger user', v_t);
  end loop;

  while cardinality(v_quedan) > 0 loop
    v_vuelta := v_vuelta + 1;
    if v_vuelta > 60 then raise exception 'No se pudo vaciar: %', array_to_string(v_quedan, ', '); end if;
    v_avance := false;
    foreach v_t in array v_quedan loop
      begin
        execute format('delete from public.%I where empresa_id = $1', v_t) using p_empresa;
        get diagnostics v_n = row_count;
        v_res := v_res || jsonb_build_object(v_t, coalesce((v_res ->> v_t)::int, 0) + v_n);
        v_quedan := array_remove(v_quedan, v_t);
        v_avance := true;
      exception when foreign_key_violation then
        null;   -- otra tabla todavía la usa: en la próxima vuelta
      end;
    end loop;
    if not v_avance then
      -- Referencias cruzadas (p. ej. conduce ↔ factura): se sueltan las que admiten vacío.
      for v_fk in
        select cl.relname as tabla, a.attname as columna
          from pg_constraint k
          join pg_class cl on cl.oid = k.conrelid join pg_namespace n on n.oid = cl.relnamespace
          join pg_class rf on rf.oid = k.confrelid
          join pg_attribute a on a.attrelid = k.conrelid and a.attnum = any(k.conkey)
         where k.contype = 'f' and n.nspname = 'public' and cl.relname = any(v_quedan) and rf.relname = any(v_quedan)
           and not a.attnotnull
      loop
        begin
          execute format('update public.%I set %I = null where empresa_id = $1 and %I is not null', v_fk.tabla, v_fk.columna, v_fk.columna)
            using p_empresa;
        exception when others then null;
        end;
      end loop;
    end if;
  end loop;

  foreach v_t in array (select array_agg(c.table_name::text)
                          from information_schema.columns c join information_schema.tables t
                            on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
                         where c.table_schema = 'public' and c.column_name = 'empresa_id' and c.table_name <> all (v_guardar)) loop
    execute format('alter table public.%I enable trigger user', v_t);
  end loop;

  -- Lo que queda de los almacenes también arranca limpio (ubicaciones están en existencias, ya borradas).
  return jsonb_strip_nulls(v_res);
end $$;

-- ── 5. Vistas ────────────────────────────────────────────────────────────────
create view public.vista_vendedores with (security_invoker = true) as
select v.*, u.nombre as usuario_nombre, u.usuario as usuario_usuario,
       (select count(*) from clientes c where c.vendedor_id = v.id)::int as clientes
  from vendedores v left join usuarios u on u.user_id = v.usuario_id;

-- La orden muestra el descuento fijo del cliente (lo aplica el conduce) y su vendedor.
create or replace view public.vista_pedidos with (security_invoker = true) as
select p.id, p.empresa_id, p.numero, p.estado, p.notas, p.creado_en, p.aplicada_en, p.anulada_en, p.motivo_anulacion,
       p.cliente_id, cl.codigo as cliente_codigo, cl.nombre as cliente_nombre,
       u.nombre as creado_nombre, p.creado_por,
       t.id as traslado_id, t.estado as traslado_estado, ao.nombre as origen,
       p.conduce_id, c.numero as conduce_numero, c.estado as conduce_estado,
       s.lineas, s.unidades, s.en_principal, s.en_transferencia, s.total,
       (s.unidades > s.en_principal + s.en_transferencia) as falta,
       cl.descuento, round(s.total * (1 - cl.descuento / 100), 2) as total_neto,
       p.vendedor_id, ve.nombre as vendedor_nombre
  from pedidos p
  join clientes cl on cl.id = p.cliente_id
  left join usuarios u on u.user_id = p.creado_por
  left join traslados t on t.pedido_id = p.id
  left join almacenes ao on ao.id = t.origen_id
  left join conduces c on c.id = p.conduce_id
  left join vendedores ve on ve.id = p.vendedor_id
  left join lateral (select count(*)::int as lineas, coalesce(sum(pl.cantidad), 0)::int as unidades,
                            coalesce(sum(pl.en_principal), 0)::int as en_principal,
                            coalesce(sum(pl.en_transferencia), 0)::int as en_transferencia,
                            coalesce(sum(pl.cantidad * pz.precio), 0) as total
                       from pedido_lineas pl join piezas pz on pz.id = pl.pieza_id where pl.pedido_id = p.id) s on true;

-- ── 6. Seguridad ─────────────────────────────────────────────────────────────
alter table public.vendedores enable row level security;
create policy ven_sel on public.vendedores for select to authenticated using (empresa_id = mi_empresa());
revoke all on public.vendedores, public.vista_vendedores from anon, authenticated;
grant select on public.vendedores, public.vista_vendedores to authenticated;

revoke all on function public._vendedores_antes(), public._vendedor_de(bigint), public._pedidos_vendedor(),
                       public._conduces_vendedor(), public._facturas_vendedor(), public._migrar_inicio(bigint)
  from public, anon, authenticated;
revoke all on function public.vendedor_guardar(bigint, jsonb), public.comisiones(date, date),
                       public.migrar_vendedores(bigint, jsonb), public.migrar_proveedores(bigint, jsonb),
                       public.migrar_clientes(bigint, jsonb), public.migrar_piezas(bigint, jsonb),
                       public.plataforma_reiniciar(bigint, text)
  from public, anon;
grant execute on function public.vendedor_guardar(bigint, jsonb), public.comisiones(date, date),
                          public.migrar_vendedores(bigint, jsonb), public.migrar_proveedores(bigint, jsonb),
                          public.migrar_clientes(bigint, jsonb), public.migrar_piezas(bigint, jsonb),
                          public.plataforma_reiniciar(bigint, text)
  to authenticated;
