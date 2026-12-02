-- ════════════════════════════════════════════════════════════════════════════
-- 0001_esquema.sql · Inventario, conduces y facturas para negocios de repuestos
--
-- Varias empresas en una sola base: cada fila lleva empresa_id y RLS separa los datos.
-- Existencia y retenido SOLO cambian por movimientos (kardex) que hacen las funciones
-- rpc; nadie los escribe a mano. Conduces, entradas y facturas se crean y cambian solo
-- con rpc (todo o nada). Cada persona hace lo que el admin le permite (usuarios.permisos);
-- el costo y el margen solo los ve quien tiene el permiso 'costos'.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Texto: claves de búsqueda ─────────────────────────────────────────────
/** Para nombres: mayúsculas, sin acentos, solo letras y números separados por un espacio. */
create function public.clave(t text) returns text
language sql immutable parallel safe as $$
  select nullif(btrim(regexp_replace(
           upper(translate(coalesce(t, ''), 'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunAEIOUUN')),
           '[^A-Z0-9]+', ' ', 'g')), '')
$$;
/** Para referencias y códigos: solo letras y números ("52119-0K 010" = "521190K010"). */
create function public.clave_codigo(t text) returns text
language sql immutable parallel safe as $$
  select nullif(regexp_replace(upper(coalesce(t, '')), '[^A-Z0-9]', '', 'g'), '')
$$;

-- ── 2. Empresas y usuarios ───────────────────────────────────────────────────
create table public.empresas (
  id             bigint generated always as identity primary key,
  slug           text not null unique check (slug ~ '^[a-z0-9-]{3,30}$'),  -- usuario@<slug>
  nombre         text not null check (btrim(nombre) <> ''),
  rnc            text,
  telefono       text,
  whatsapp       text,
  correo         text,
  direccion      text,
  logo_path      text,
  pie_factura    text,                       -- texto al pie de la factura (garantía, etc.)
  margen_modo    text not null default 'costo' check (margen_modo in ('costo', 'precio')),
  dias_retencion smallint not null default 3 check (dias_retencion between 1 and 60),
  activa         boolean not null default true,
  creado_en      timestamptz not null default now()
);

-- Quien vende el sistema: crea empresas, pero NO ve los datos de ninguna.
create table public.plataforma_admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- PERMISOS por persona: el administrador decide quién hace qué. El admin los tiene todos.
-- Catálogo (la pantalla los muestra con nombre y descripción; "Ventas", "Almacén"… son
-- solo plantillas que marcan varios de una vez):
--   editar_piezas      crear piezas y cambiar sus datos (nombre, referencia, marca, modelo, años, foto)
--   editar_ubicacion   cambiar la ubicación
--   editar_precios     cambiar el precio de venta a mano
--   costos             ver y poner costo y margen (entradas y piezas)
--   entradas           registrar entradas de mercancía y proveedores
--   ajustar_inventario ajustes por conteo y anular entradas
--   clientes           crear y editar clientes
--   descuentos         poner o cambiar el descuento de un cliente
--   conduces           crear y anular conduces
--   preparar           marcar un conduce como buscado
--   facturar           facturar conduces
--   anular_facturas    anular facturas
create table public.usuarios (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  empresa_id bigint not null references public.empresas(id),
  nombre     text not null check (btrim(nombre) <> ''),
  usuario    text not null,
  es_admin   boolean not null default false,
  permisos   text[] not null default '{}'
             check (permisos <@ array['editar_piezas', 'editar_ubicacion', 'editar_precios', 'costos',
                                      'entradas', 'ajustar_inventario', 'clientes', 'descuentos',
                                      'conduces', 'preparar', 'facturar', 'anular_facturas']::text[]),
  activo     boolean not null default true,
  creado_en  timestamptz not null default now(),
  unique (empresa_id, usuario)
);
create index on public.usuarios (empresa_id);

/** Empresa del usuario conectado (null si no tiene o está inactivo). */
create function public.mi_empresa() returns bigint
language sql stable security definer set search_path = public as $$
  select u.empresa_id from usuarios u join empresas e on e.id = u.empresa_id
  where u.user_id = auth.uid() and u.activo and e.activa
$$;
create function public.es_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.es_admin from usuarios u join empresas e on e.id = u.empresa_id
                   where u.user_id = auth.uid() and u.activo and e.activa), false)
$$;
/** ¿Tiene alguno de estos permisos? El admin los tiene todos. */
create function public.tengo_permiso(variadic p_permisos text[]) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select u.es_admin or u.permisos && p_permisos
    from usuarios u join empresas e on e.id = u.empresa_id
    where u.user_id = auth.uid() and u.activo and e.activa), false)
$$;
create function public.es_plataforma() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from plataforma_admins where user_id = auth.uid())
$$;

-- ── 3. Numeración consecutiva por empresa (sin huecos) ───────────────────────
-- La fila se bloquea hasta el final de la transacción; si algo falla, el número vuelve.
create table public.contadores (
  empresa_id bigint not null references public.empresas(id),
  tipo       text not null check (tipo in ('cliente', 'conduce', 'factura', 'entrada')),
  ultimo     int not null default 0,
  primary key (empresa_id, tipo)
);
create function public._siguiente(p_empresa bigint, p_tipo text) returns int
language sql security definer set search_path = public as $$
  insert into contadores (empresa_id, tipo, ultimo) values (p_empresa, p_tipo, 1)
  on conflict (empresa_id, tipo) do update set ultimo = contadores.ultimo + 1
  returning ultimo
$$;

-- ── 4. Catálogo: marcas, modelos (sencillos y combinados) y proveedores ──────
create table public.marcas (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null default public.mi_empresa() references public.empresas(id),
  nombre     text not null check (btrim(nombre) <> ''),
  clave      text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, clave)
);

-- Un modelo COMBINADO (p. ej. "HILUX/FORTUNER") lleva en `incluye` los modelos sencillos
-- que abarca. Una pieza registrada con él aparece al buscar cualquiera de ellos.
create table public.modelos (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null default public.mi_empresa() references public.empresas(id),
  marca_id   bigint not null references public.marcas(id),
  nombre     text not null check (btrim(nombre) <> ''),
  incluye    bigint[] not null default '{}',
  clave      text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, marca_id, clave)
);
create index on public.modelos (empresa_id);

create function public._modelos_validar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.nombre := upper(btrim(new.nombre));
  if not exists (select 1 from marcas where id = new.marca_id and empresa_id = new.empresa_id) then
    raise exception 'La marca no es de esta empresa';
  end if;
  new.incluye := coalesce((select array_agg(distinct i order by i) from unnest(new.incluye) i), '{}');
  if cardinality(new.incluye) > 0 then
    if cardinality(new.incluye) < 2 then
      raise exception 'Un modelo combinado incluye al menos dos modelos';
    end if;
    if new.id = any(new.incluye) or exists (
         select 1 from unnest(new.incluye) i
         where not exists (select 1 from modelos m
                           where m.id = i and m.empresa_id = new.empresa_id and cardinality(m.incluye) = 0)) then
      raise exception 'Un modelo combinado solo puede incluir modelos sencillos de esta empresa';
    end if;
  end if;
  return new;
end $$;
create trigger modelos_validar before insert or update on public.modelos
  for each row execute function public._modelos_validar();

create table public.proveedores (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null default public.mi_empresa() references public.empresas(id),
  nombre     text not null check (btrim(nombre) <> ''),
  rnc        text,
  telefono   text,
  notas      text,
  activo     boolean not null default true,
  clave      text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, clave)
);

-- ── 5. Clientes (código consecutivo y descuento propio) ──────────────────────
create table public.clientes (
  id          bigint generated always as identity primary key,
  empresa_id  bigint not null default public.mi_empresa() references public.empresas(id),
  codigo      int not null,
  nombre      text not null check (btrim(nombre) <> ''),
  rnc_cedula  text,
  telefono    text,
  whatsapp    text,
  direccion   text,
  correo      text,
  descuento   numeric(5,2) not null default 0 check (descuento between 0 and 100),
  notas       text,
  activo      boolean not null default true,
  creado_por  uuid default auth.uid(),
  creado_en   timestamptz not null default now(),
  clave       text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, codigo)
);
create index on public.clientes (empresa_id, clave);

create function public._clientes_antes() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.nombre := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    new.codigo := public._siguiente(new.empresa_id, 'cliente');
  elsif new.codigo <> old.codigo then
    raise exception 'El código del cliente no cambia';
  end if;
  -- El descuento lo pone quien tiene el permiso (auth.uid() null = script de carga).
  if auth.uid() is not null and not tengo_permiso('descuentos')
     and (case when tg_op = 'INSERT' then new.descuento <> 0 else new.descuento <> old.descuento end) then
    raise exception 'No tiene permiso para poner descuentos';
  end if;
  return new;
end $$;
create trigger clientes_antes before insert or update on public.clientes
  for each row execute function public._clientes_antes();

-- ── 6. Piezas ────────────────────────────────────────────────────────────────
create table public.piezas (
  id             bigint generated always as identity primary key,
  empresa_id     bigint not null default public.mi_empresa() references public.empresas(id),
  nombre         text not null check (btrim(nombre) <> ''),        -- BUMPER DELANTERO
  referencia     text not null check (btrim(referencia) <> ''),    -- referencia universal (52119-0K010-G)
  codigo_alterno text,
  marca_id       bigint references public.marcas(id),
  modelo_id      bigint references public.modelos(id),
  anio_desde     smallint check (anio_desde between 1950 and 2100),
  anio_hasta     smallint check (anio_hasta between 1950 and 2100),
  -- El mismo bumper puede estar en varias calidades: cada una es una pieza con su sufijo
  -- -G genuina, -R reemplazo, -U usada (si la referencia lo trae, la calidad sale de ahí).
  calidad        text not null check (calidad in ('genuina', 'reemplazo', 'usada')),
  ubicacion      text,                                              -- TRAMO A-01
  precio         numeric(12,2) not null default 0 check (precio >= 0),
  stock_minimo   int not null default 0 check (stock_minimo >= 0),
  existencia     int not null default 0 check (existencia >= 0),
  retenido       int not null default 0 check (retenido >= 0 and retenido <= existencia),
  foto_path      text,
  notas          text,
  activa         boolean not null default true,
  creado_por     uuid default auth.uid(),
  creado_en      timestamptz not null default now(),
  editado_por    uuid,
  editado_en     timestamptz,
  nombre_clave   text generated always as (public.clave(nombre)) stored,
  ref_clave      text generated always as (public.clave_codigo(referencia)) stored,
  alt_clave      text generated always as (public.clave_codigo(codigo_alterno)) stored,
  check (anio_hasta is null or anio_desde is not null),
  check (anio_hasta is null or anio_hasta >= anio_desde)
);
create index on public.piezas (empresa_id, ref_clave);
create index on public.piezas (empresa_id, alt_clave);
create index on public.piezas (empresa_id, modelo_id);

-- Costo y margen aparte: RLS deja leerlos solo al administrador.
create table public.piezas_costos (
  pieza_id        bigint primary key references public.piezas(id) on delete cascade,
  empresa_id      bigint not null default public.mi_empresa() references public.empresas(id),
  costo           numeric(12,2) check (costo >= 0),
  margen          numeric(6,2) check (margen >= 0),
  actualizado_por uuid default auth.uid(),
  actualizado_en  timestamptz not null default now()
);

create function public._piezas_antes() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_interno boolean := coalesce(current_setting('inv.interno', true), '0') = '1';
  -- Lo cambia una rpc que ya revisó el permiso (p. ej. el precio al costear), o un script (sin usuario).
  v_libre   boolean := coalesce(current_setting('inv.rpc', true), '0') = '1' or auth.uid() is null;
  v_suf     text;
begin
  new.nombre         := upper(regexp_replace(btrim(new.nombre), '\s+', ' ', 'g'));
  new.referencia     := upper(btrim(new.referencia));
  new.codigo_alterno := nullif(upper(btrim(new.codigo_alterno)), '');
  new.ubicacion      := nullif(upper(btrim(new.ubicacion)), '');
  -- Calidad por el sufijo de la referencia
  v_suf := case right(new.referencia, 2) when '-G' then 'genuina' when '-R' then 'reemplazo'
                                         when '-U' then 'usada' end;
  if v_suf is not null then
    if new.calidad is not null and new.calidad <> v_suf then
      raise exception 'La referencia termina en % (%), pero la calidad dice %',
        right(new.referencia, 2), v_suf, new.calidad;
    end if;
    new.calidad := v_suf;
  end if;
  if new.calidad is null then raise exception 'Elija la calidad: genuina, reemplazo o usada'; end if;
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
    -- Permisos por dato: ubicación, precio y el resto de los datos son permisos distintos.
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
create trigger piezas_antes before insert or update on public.piezas
  for each row execute function public._piezas_antes();

-- ── 7. Entradas de mercancía ─────────────────────────────────────────────────
-- Almacén registra cantidades; el administrador pone costo y margen (o lo hace todo él).
create table public.entradas (
  id           bigint generated always as identity primary key,
  empresa_id   bigint not null references public.empresas(id),
  numero       int not null,
  fecha        date not null default (now() at time zone 'America/Santo_Domingo')::date,
  proveedor_id bigint references public.proveedores(id),
  documento    text,                     -- factura del proveedor
  notas        text,
  estado       text not null default 'pendiente_costo'
               check (estado in ('pendiente_costo', 'costeada', 'anulada')),
  creado_por   uuid default auth.uid(),
  creado_en    timestamptz not null default now(),
  costeada_por uuid,
  costeada_en  timestamptz,
  anulada_por  uuid,
  anulada_en   timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero)
);
create table public.entradas_lineas (
  id              bigint generated always as identity primary key,
  entrada_id      bigint not null references public.entradas(id),
  empresa_id      bigint not null references public.empresas(id),
  pieza_id        bigint not null references public.piezas(id),
  cantidad        int not null check (cantidad > 0),
  precio_anterior numeric(12,2),
  precio_nuevo    numeric(12,2),
  unique (entrada_id, pieza_id)
);
create table public.entradas_costos (              -- solo admin (RLS)
  linea_id       bigint primary key references public.entradas_lineas(id),
  empresa_id     bigint not null references public.empresas(id),
  costo_unitario numeric(12,2) not null,
  margen         numeric(6,2) not null,
  costo_promedio numeric(12,2) not null
);

-- ── 8. Conduces y facturas ───────────────────────────────────────────────────
create table public.conduces (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,
  cliente_id       bigint not null references public.clientes(id),
  estado           text not null default 'retenido'
                   check (estado in ('retenido', 'preparado', 'facturado', 'anulado')),
  descuento        numeric(5,2) not null default 0,   -- el del cliente al crear el conduce
  notas            text,
  creado_por       uuid default auth.uid(),
  creado_en        timestamptz not null default now(),
  preparado_por    uuid,
  preparado_en     timestamptz,
  anulado_por      uuid,
  anulado_en       timestamptz,
  motivo_anulacion text,
  factura_id       bigint,
  unique (empresa_id, numero)
);
create index on public.conduces (empresa_id, estado);
create table public.conduce_lineas (
  id         bigint generated always as identity primary key,
  conduce_id bigint not null references public.conduces(id),
  empresa_id bigint not null references public.empresas(id),
  pieza_id   bigint not null references public.piezas(id),
  cantidad   int not null check (cantidad > 0),
  precio     numeric(12,2) not null,                 -- precio general al crear el conduce
  unique (conduce_id, pieza_id)
);
create index on public.conduce_lineas (pieza_id);

-- La factura guarda una COPIA de los datos (empresa, cliente, piezas): si mañana cambian,
-- la factura emitida sigue diciendo lo mismo. Sin valor fiscal (sin NCF).
create table public.facturas (
  id                bigint generated always as identity primary key,
  empresa_id        bigint not null references public.empresas(id),
  numero            int not null,
  conduce_id        bigint not null unique references public.conduces(id),
  conduce_numero    int not null,
  cliente_id        bigint not null references public.clientes(id),
  fecha             timestamptz not null default now(),
  empresa           jsonb not null,
  cliente           jsonb not null,
  registrado_por    uuid,
  registrado_nombre text,
  facturado_por     uuid default auth.uid(),
  facturado_nombre  text,
  subtotal          numeric(12,2) not null,
  descuento_pct     numeric(5,2) not null,
  descuento_monto   numeric(12,2) not null,
  total             numeric(12,2) not null,
  anulada           boolean not null default false,
  anulada_por       uuid,
  anulada_en        timestamptz,
  motivo_anulacion  text,
  unique (empresa_id, numero)
);
alter table public.conduces add foreign key (factura_id) references public.facturas(id);
create table public.factura_lineas (
  id          bigint generated always as identity primary key,
  factura_id  bigint not null references public.facturas(id),
  empresa_id  bigint not null references public.empresas(id),
  pieza_id    bigint not null references public.piezas(id),
  referencia  text not null,
  descripcion text not null,
  calidad     text not null,
  cantidad    int not null,
  precio      numeric(12,2) not null,
  importe     numeric(12,2) not null
);
create index on public.factura_lineas (pieza_id);

-- ── 9. Kardex: cada cambio de cantidad, con su motivo ────────────────────────
create table public.movimientos (
  id                bigint generated always as identity primary key,
  empresa_id        bigint not null references public.empresas(id),
  pieza_id          bigint not null references public.piezas(id),
  fecha             timestamptz not null default now(),
  tipo              text not null check (tipo in
                    ('inicial', 'entrada', 'ajuste', 'retencion', 'liberacion', 'salida', 'devolucion')),
  d_existencia      int not null,
  d_retenido        int not null,
  existencia_despues int not null,
  retenido_despues  int not null,
  entrada_id        bigint references public.entradas(id),
  conduce_id        bigint references public.conduces(id),
  factura_id        bigint references public.facturas(id),
  motivo            text,
  usuario           uuid default auth.uid()
);
create index on public.movimientos (pieza_id, fecha desc);

/** Único lugar donde cambian existencia y retenido. Bloquea la pieza: dos personas no
    pueden retener la última unidad a la vez. */
create function public._mover(
  p_pieza bigint, p_tipo text, p_d_existencia int, p_d_retenido int,
  p_motivo text default null, p_entrada bigint default null,
  p_conduce bigint default null, p_factura bigint default null) returns void
language plpgsql security definer set search_path = public as $$
declare v piezas%rowtype;
begin
  select * into v from piezas where id = p_pieza for update;
  if not found then raise exception 'La pieza % no existe', p_pieza; end if;
  if v.existencia + p_d_existencia < 0 then
    raise exception 'No hay existencia suficiente de % (hay %)', v.referencia, v.existencia;
  end if;
  if v.retenido + p_d_retenido < 0 then
    raise exception 'Error interno: retenido negativo en %', v.referencia;
  end if;
  if v.retenido + p_d_retenido > v.existencia + p_d_existencia then
    raise exception 'Solo hay % disponible(s) de % (%)',
      v.existencia - v.retenido, v.referencia, v.nombre;
  end if;
  perform set_config('inv.interno', '1', true);
  update piezas set existencia = existencia + p_d_existencia, retenido = retenido + p_d_retenido
   where id = p_pieza;
  perform set_config('inv.interno', '0', true);
  insert into movimientos (empresa_id, pieza_id, tipo, d_existencia, d_retenido,
                           existencia_despues, retenido_despues, entrada_id, conduce_id, factura_id, motivo)
  values (v.empresa_id, p_pieza, p_tipo, p_d_existencia, p_d_retenido,
          v.existencia + p_d_existencia, v.retenido + p_d_retenido,
          p_entrada, p_conduce, p_factura, p_motivo);
end $$;

-- ── 10. Historial de cambios (quién cambió qué en piezas, costos y clientes) ─
create table public.historial (
  id          bigint generated always as identity primary key,
  empresa_id  bigint not null references public.empresas(id),
  tabla       text not null,
  registro_id bigint not null,
  accion      text not null check (accion in ('crear', 'editar')),
  cambios     jsonb,                       -- {campo: [antes, después]}
  usuario     uuid default auth.uid(),
  en          timestamptz not null default now()
);
create index on public.historial (tabla, registro_id);

create function public._historial() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_old jsonb; v_new jsonb; v_cambios jsonb := '{}'; k text;
  v_ignorar text[] := array['editado_por', 'editado_en', 'actualizado_por', 'actualizado_en',
                            'existencia', 'retenido', 'clave', 'nombre_clave', 'ref_clave', 'alt_clave'];
begin
  if coalesce(current_setting('inv.interno', true), '0') = '1' then return null; end if;
  v_new := to_jsonb(new);
  if tg_op = 'UPDATE' then
    v_old := to_jsonb(old);
    for k in select jsonb_object_keys(v_new) loop
      if not k = any(v_ignorar) and v_new -> k is distinct from v_old -> k then
        v_cambios := v_cambios || jsonb_build_object(k, jsonb_build_array(v_old -> k, v_new -> k));
      end if;
    end loop;
    if v_cambios = '{}' then return null; end if;
  end if;
  insert into historial (empresa_id, tabla, registro_id, accion, cambios)
  values ((v_new ->> 'empresa_id')::bigint, tg_table_name,
          coalesce(v_new ->> 'id', v_new ->> 'pieza_id')::bigint,
          case tg_op when 'INSERT' then 'crear' else 'editar' end,
          nullif(v_cambios, '{}'));
  return null;
end $$;
create trigger piezas_historial after insert or update on public.piezas
  for each row execute function public._historial();
create trigger piezas_costos_historial after insert or update on public.piezas_costos
  for each row execute function public._historial();
create trigger clientes_historial after insert or update on public.clientes
  for each row execute function public._historial();

-- ── 11. Buscador del inventario ──────────────────────────────────────────────
-- Una barra por dato; las que se llenan se combinan. Año: entra en el rango de la pieza
-- (2016–2020 responde a 2017); una pieza sin año sirve para cualquiera.
-- Modelo/marca: la pieza con modelo combinado (HILUX/FORTUNER) responde a cada uno.
-- "Con existencia" = tiene disponible (existencia − retenido > 0).
create function public.piezas_buscar(
  p_nombre text default null, p_marca text default null, p_modelo text default null,
  p_anio int default null, p_referencia text default null, p_calidad text default null,
  p_con_existencia boolean default true, p_sin_existencia boolean default true,
  p_limite int default 300)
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
  order by p.nombre, ma.nombre nulls last, mo.nombre nulls last, p.anio_desde nulls last, p.referencia
  limit greatest(1, least(coalesce(p_limite, 300), 1000))
$$;

-- ── 12. Costo promedio y precio sugerido ─────────────────────────────────────
-- Costo nuevo = promedio ponderado entre lo que ya había y lo que entra.
-- Precio sugerido: margen sobre el costo (costo × 1.30) o sobre el precio (costo ÷ 0.70),
-- según empresas.margen_modo.
create function public._calculo_costo(
  p_pieza bigint, p_cantidad int, p_costo numeric, p_margen numeric, p_ya_sumada boolean)
returns table (costo_promedio numeric, precio_sugerido numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_ex int; v_ant numeric; v_modo text; v_prev int; c numeric;
begin
  select p.existencia, pc.costo, e.margen_modo into v_ex, v_ant, v_modo
    from piezas p join empresas e on e.id = p.empresa_id
    left join piezas_costos pc on pc.pieza_id = p.id
   where p.id = p_pieza;
  v_prev := greatest(v_ex - case when p_ya_sumada then p_cantidad else 0 end, 0);
  c := case when v_ant is null or v_prev = 0 then p_costo
            else round((v_prev * v_ant + p_cantidad * p_costo) / (v_prev + p_cantidad), 2) end;
  return query select c, case when v_modo = 'precio' then round(c / (1 - p_margen / 100), 2)
                              else round(c * (1 + p_margen / 100), 2) end;
end $$;

/** Para la pantalla del admin: qué costo promedio y precio saldrían (no guarda nada). */
create function public.precio_sugerir(p_pieza bigint, p_cantidad int, p_costo numeric, p_margen numeric,
                                      p_entrada bigint default null)
returns table (costo_promedio numeric, precio_sugerido numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not tengo_permiso('costos') or not exists (select 1 from piezas where id = p_pieza and empresa_id = mi_empresa()) then
    raise exception 'No tiene permiso para ver costos';
  end if;
  return query select * from _calculo_costo(p_pieza, p_cantidad, p_costo, p_margen,
    p_entrada is not null and exists (
      select 1 from entradas_lineas where entrada_id = p_entrada and pieza_id = p_pieza));
end $$;

create function public._costear(p_entrada bigint, p_lineas jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_e entradas%rowtype; v_modo text; l record; x record; v_precio numeric; v_ant numeric;
begin
  select * into v_e from entradas where id = p_entrada for update;
  select margen_modo into v_modo from empresas where id = v_e.empresa_id;
  for l in
    select el.id, el.pieza_id, el.cantidad, d.costo, d.margen, d.precio
      from entradas_lineas el
      left join (
        select distinct on ((e ->> 'pieza_id')::bigint)
               (e ->> 'pieza_id')::bigint as pieza_id, (e ->> 'costo')::numeric as costo,
               (e ->> 'margen')::numeric as margen, (e ->> 'precio')::numeric as precio
          from jsonb_array_elements(p_lineas) e order by 1) d on d.pieza_id = el.pieza_id
     where el.entrada_id = p_entrada
     order by el.pieza_id
  loop
    if l.costo is null or l.margen is null then
      raise exception 'Falta el costo o el margen de una de las piezas';
    end if;
    if l.costo < 0 or l.margen < 0 or (v_modo = 'precio' and l.margen >= 100) then
      raise exception 'Costo o margen no válido';
    end if;
    select * into x from _calculo_costo(l.pieza_id, l.cantidad, l.costo, l.margen, true);
    v_precio := coalesce(l.precio, x.precio_sugerido);
    if v_precio <= 0 then raise exception 'El precio de venta debe ser mayor que cero'; end if;
    select precio into v_ant from piezas where id = l.pieza_id for update;
    perform set_config('inv.rpc', '1', true);      -- el permiso 'costos' ya se revisó
    update piezas set precio = v_precio where id = l.pieza_id and precio is distinct from v_precio;
    perform set_config('inv.rpc', '0', true);
    insert into piezas_costos (pieza_id, empresa_id, costo, margen)
    values (l.pieza_id, v_e.empresa_id, x.costo_promedio, l.margen)
    on conflict (pieza_id) do update
      set costo = excluded.costo, margen = excluded.margen,
          actualizado_por = auth.uid(), actualizado_en = now();
    update entradas_lineas set precio_anterior = v_ant, precio_nuevo = v_precio where id = l.id;
    insert into entradas_costos (linea_id, empresa_id, costo_unitario, margen, costo_promedio)
    values (l.id, v_e.empresa_id, l.costo, l.margen, x.costo_promedio);
  end loop;
  update entradas set estado = 'costeada', costeada_por = auth.uid(), costeada_en = now()
   where id = p_entrada;
end $$;

-- ── 13. Rpc de entradas y ajustes ────────────────────────────────────────────
/** p_lineas: [{pieza_id, cantidad, costo?, margen?, precio?}]. Costo/margen/precio solo
    el admin; si los trae completos, la entrada queda costeada de una vez. */
create function public.entrada_registrar(
  p_lineas jsonb, p_proveedor bigint default null, p_documento text default null,
  p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos');
  v_id bigint; v_num int; r record;
begin
  if v_emp is null or not tengo_permiso('entradas') then
    raise exception 'No tiene permiso para registrar entradas';
  end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  if p_proveedor is not null
     and not exists (select 1 from proveedores where id = p_proveedor and empresa_id = v_emp) then
    raise exception 'Proveedor no válido';
  end if;
  if not v_costos and exists (
       select 1 from jsonb_array_elements(p_lineas) e
        where coalesce(e ->> 'costo', e ->> 'margen', e ->> 'precio') is not null) then
    raise exception 'No tiene permiso para poner costo, margen y precio';
  end if;
  v_num := _siguiente(v_emp, 'entrada');
  insert into entradas (empresa_id, numero, proveedor_id, documento, notas)
  values (v_emp, v_num, p_proveedor, nullif(btrim(p_documento), ''), nullif(btrim(p_notas), ''))
  returning id into v_id;
  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
      from jsonb_array_elements(p_lineas) e group by 1 order by 1
  loop
    if r.pieza_id is null or not exists (
         select 1 from piezas where id = r.pieza_id and empresa_id = v_emp) then
      raise exception 'Una de las piezas no existe en el inventario';
    end if;
    if r.cantidad is null or r.cantidad <= 0 then
      raise exception 'La cantidad debe ser mayor que cero';
    end if;
    insert into entradas_lineas (entrada_id, empresa_id, pieza_id, cantidad)
    values (v_id, v_emp, r.pieza_id, r.cantidad);
    perform _mover(r.pieza_id, 'entrada', r.cantidad, 0, null, v_id);
  end loop;
  if v_costos and not exists (
       select 1 from jsonb_array_elements(p_lineas) e
        where e ->> 'costo' is null or e ->> 'margen' is null) then
    perform _costear(v_id, p_lineas);
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num,
                            'estado', (select estado from entradas where id = v_id));
end $$;

/** El admin pone costo y margen a una entrada que registró Almacén. */
create function public.entrada_costear(p_entrada bigint, p_lineas jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not tengo_permiso('costos') then raise exception 'No tiene permiso para poner costo y margen'; end if;
  if not exists (select 1 from entradas where id = p_entrada and empresa_id = mi_empresa()
                   and estado = 'pendiente_costo') then
    raise exception 'La entrada no existe o ya tiene costo';
  end if;
  perform _costear(p_entrada, p_lineas);
end $$;

/** Anula una entrada: saca del inventario lo que entró (si todavía está disponible). */
create function public.entrada_anular(p_entrada bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v entradas%rowtype; l record;
begin
  if not tengo_permiso('ajustar_inventario') then raise exception 'No tiene permiso para anular entradas'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo'; end if;
  select * into v from entradas where id = p_entrada and empresa_id = mi_empresa() for update;
  if not found or v.estado = 'anulada' then raise exception 'La entrada no existe o ya está anulada'; end if;
  for l in select * from entradas_lineas where entrada_id = p_entrada order by pieza_id loop
    perform _mover(l.pieza_id, 'ajuste', -l.cantidad, 0, 'Anulación de la entrada ' || v.numero, p_entrada);
  end loop;
  update entradas set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(),
                      motivo_anulacion = btrim(p_motivo)
   where id = p_entrada;
end $$;

/** Conteo físico o corrección: deja la existencia en p_cantidad, con motivo. */
create function public.inventario_ajustar(p_pieza bigint, p_cantidad int, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v piezas%rowtype;
begin
  if not tengo_permiso('ajustar_inventario') then raise exception 'No tiene permiso para ajustar el inventario'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo del ajuste'; end if;
  select * into v from piezas where id = p_pieza and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La pieza no existe'; end if;
  if p_cantidad is null or p_cantidad < 0 then raise exception 'Cantidad no válida'; end if;
  if p_cantidad = v.existencia then raise exception 'La existencia ya es %', p_cantidad; end if;
  if p_cantidad < v.retenido then
    raise exception 'No se puede bajar a %: hay % retenida(s) en conduces', p_cantidad, v.retenido;
  end if;
  perform _mover(p_pieza, 'ajuste', p_cantidad - v.existencia, 0, btrim(p_motivo));
end $$;

-- ── 14. Rpc de conduces y facturas ───────────────────────────────────────────
/** Crea el conduce y RETIENE las piezas en el acto. p_lineas: [{pieza_id, cantidad}]. */
create function public.conduce_crear(p_cliente bigint, p_lineas jsonb, p_notas text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_cli clientes%rowtype; v_id bigint; v_num int; r record; v_pr numeric;
begin
  if v_emp is null or not tengo_permiso('conduces') then
    raise exception 'No tiene permiso para crear conduces';
  end if;
  select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp;
  if not found then raise exception 'Elija un cliente de la cartera'; end if;
  if not v_cli.activo then raise exception 'El cliente % está inactivo', v_cli.nombre; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'Agregue al menos una pieza';
  end if;
  v_num := _siguiente(v_emp, 'conduce');
  insert into conduces (empresa_id, numero, cliente_id, descuento, notas)
  values (v_emp, v_num, p_cliente, v_cli.descuento, nullif(btrim(p_notas), ''))
  returning id into v_id;
  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id, sum((e ->> 'cantidad')::int)::int as cantidad
      from jsonb_array_elements(p_lineas) e group by 1 order by 1     -- orden fijo: sin bloqueos cruzados
  loop
    if r.pieza_id is null or not exists (
         select 1 from piezas where id = r.pieza_id and empresa_id = v_emp and activa) then
      raise exception 'Una de las piezas no existe en el inventario';
    end if;
    if r.cantidad is null or r.cantidad <= 0 then
      raise exception 'La cantidad debe ser mayor que cero';
    end if;
    perform _mover(r.pieza_id, 'retencion', 0, r.cantidad, null, null, v_id);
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

/** Almacén encontró las piezas. */
create function public.conduce_preparar(p_conduce bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v conduces%rowtype;
begin
  if not tengo_permiso('preparar') then raise exception 'No tiene permiso para preparar conduces'; end if;
  select * into v from conduces where id = p_conduce and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if v.estado <> 'retenido' then raise exception 'El conduce está %', v.estado; end if;
  update conduces set estado = 'preparado', preparado_por = auth.uid(), preparado_en = now()
   where id = p_conduce;
end $$;

/** Anula un conduce sin facturar: las piezas vuelven a estar disponibles. */
create function public.conduce_anular(p_conduce bigint, p_motivo text) returns void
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
end $$;

/** Factura el conduce: número consecutivo, copia de los datos y salida del inventario. */
create function public.conduce_facturar(p_conduce bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v conduces%rowtype; v_emp empresas%rowtype; v_cli clientes%rowtype;
  v_id bigint; v_num int; v_sub numeric; v_desc numeric; l record;
begin
  if not tengo_permiso('facturar') then raise exception 'No tiene permiso para facturar'; end if;
  select * into v from conduces where id = p_conduce and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if v.estado not in ('retenido', 'preparado') then raise exception 'El conduce está %', v.estado; end if;
  select * into v_emp from empresas where id = v.empresa_id;
  select * into v_cli from clientes where id = v.cliente_id;
  select sum(cantidad * precio) into v_sub from conduce_lineas where conduce_id = p_conduce;
  v_desc := round(v_sub * v.descuento / 100, 2);
  v_num := _siguiente(v.empresa_id, 'factura');
  insert into facturas (empresa_id, numero, conduce_id, conduce_numero, cliente_id, empresa, cliente,
                        registrado_por, registrado_nombre, facturado_nombre,
                        subtotal, descuento_pct, descuento_monto, total)
  values (v.empresa_id, v_num, p_conduce, v.numero, v.cliente_id,
          jsonb_build_object('nombre', v_emp.nombre, 'rnc', v_emp.rnc, 'telefono', v_emp.telefono,
                             'whatsapp', v_emp.whatsapp, 'correo', v_emp.correo,
                             'direccion', v_emp.direccion, 'logo_path', v_emp.logo_path,
                             'pie_factura', v_emp.pie_factura),
          jsonb_build_object('codigo', v_cli.codigo, 'nombre', v_cli.nombre,
                             'rnc_cedula', v_cli.rnc_cedula, 'telefono', v_cli.telefono,
                             'whatsapp', v_cli.whatsapp, 'direccion', v_cli.direccion),
          v.creado_por, (select nombre from usuarios where user_id = v.creado_por),
          (select nombre from usuarios where user_id = auth.uid()),
          v_sub, v.descuento, v_desc, v_sub - v_desc)
  returning id into v_id;
  for l in select cl.*, p.referencia, p.nombre, p.calidad
             from conduce_lineas cl join piezas p on p.id = cl.pieza_id
            where cl.conduce_id = p_conduce order by cl.pieza_id loop
    insert into factura_lineas (factura_id, empresa_id, pieza_id, referencia, descripcion, calidad,
                                cantidad, precio, importe)
    values (v_id, v.empresa_id, l.pieza_id, l.referencia, l.nombre, l.calidad,
            l.cantidad, l.precio, l.cantidad * l.precio);
    perform _mover(l.pieza_id, 'salida', -l.cantidad, -l.cantidad, null, null, p_conduce, v_id);
  end loop;
  update conduces set estado = 'facturado', factura_id = v_id where id = p_conduce;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

/** Anula una factura: las piezas vuelven al inventario; el número queda usado. */
create function public.factura_anular(p_factura bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v facturas%rowtype; l record;
begin
  if not tengo_permiso('anular_facturas') then raise exception 'No tiene permiso para anular facturas'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into v from facturas where id = p_factura and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La factura no existe'; end if;
  if v.anulada then raise exception 'La factura ya está anulada'; end if;
  for l in select * from factura_lineas where factura_id = p_factura order by pieza_id loop
    perform _mover(l.pieza_id, 'devolucion', l.cantidad, 0, btrim(p_motivo), null, v.conduce_id, p_factura);
  end loop;
  update facturas set anulada = true, anulada_por = auth.uid(), anulada_en = now(),
                      motivo_anulacion = btrim(p_motivo)
   where id = p_factura;
  update conduces set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(),
                      motivo_anulacion = 'Factura ' || v.numero || ' anulada: ' || btrim(p_motivo)
   where id = v.conduce_id;
end $$;

-- ── 15. Usuarios y empresas ──────────────────────────────────────────────────
/** El admin cambia nombre, administrador, permisos o activo de alguien de SU empresa.
    Siempre queda un admin activo y nadie se quita a sí mismo el admin ni se desactiva.
    (Crear el acceso: Edge Function.) null = no cambia ese dato. */
create function public.usuario_actualizar(p_user uuid, p_nombre text, p_es_admin boolean,
                                          p_permisos text[], p_activo boolean)
returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa();
begin
  if not es_admin() then raise exception 'Solo el administrador cambia usuarios y permisos'; end if;
  if not exists (select 1 from usuarios where user_id = p_user and empresa_id = v_emp) then
    raise exception 'El usuario no es de esta empresa';
  end if;
  if p_user = auth.uid() and (p_activo is false or p_es_admin is false) then
    raise exception 'No puede quitarse el administrador ni desactivarse a sí mismo';
  end if;
  update usuarios
     set nombre   = coalesce(nullif(btrim(p_nombre), ''), nombre),
         es_admin = coalesce(p_es_admin, es_admin),
         permisos = case when p_permisos is null then permisos
                         else coalesce((select array_agg(distinct x order by x) from unnest(p_permisos) x), '{}') end,
         activo   = coalesce(p_activo, activo)
   where user_id = p_user;
  if not exists (select 1 from usuarios where empresa_id = v_emp and activo and es_admin) then
    raise exception 'Debe quedar al menos un administrador activo';
  end if;
end $$;

/** Quien vende el sistema da de alta una empresa nueva. */
create function public.plataforma_crear_empresa(p_slug text, p_nombre text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not es_plataforma() then raise exception 'Solo la plataforma crea empresas'; end if;
  insert into empresas (slug, nombre) values (lower(btrim(p_slug)), btrim(p_nombre)) returning id into v_id;
  return v_id;
end $$;

-- ── 16. Vistas para la pantalla (respetan RLS: security_invoker) ─────────────
create view public.vista_conduces with (security_invoker = true) as
select c.*, cl.codigo as cliente_codigo, cl.nombre as cliente_nombre, cl.telefono as cliente_telefono,
       u.nombre as creado_nombre, f.numero as factura_numero,
       t.lineas, t.piezas, t.subtotal,
       round(t.subtotal * (1 - c.descuento / 100), 2) as total
from conduces c
join clientes cl on cl.id = c.cliente_id
left join usuarios u on u.user_id = c.creado_por
left join facturas f on f.id = c.factura_id
cross join lateral (
  select count(*)::int as lineas, coalesce(sum(l.cantidad), 0)::int as piezas,
         coalesce(sum(l.cantidad * l.precio), 0) as subtotal
  from conduce_lineas l where l.conduce_id = c.id) t;

-- Dónde está retenida cada pieza (para la ficha).
create view public.vista_retenciones with (security_invoker = true) as
select l.pieza_id, l.cantidad, c.id as conduce_id, c.numero as conduce_numero, c.estado,
       c.creado_en, cl.nombre as cliente_nombre, u.nombre as creado_nombre, c.empresa_id
from conduce_lineas l
join conduces c on c.id = l.conduce_id and c.estado in ('retenido', 'preparado')
join clientes cl on cl.id = c.cliente_id
left join usuarios u on u.user_id = c.creado_por;

-- A quién y cuándo se vendió cada pieza (para la ficha).
create view public.vista_ventas_pieza with (security_invoker = true) as
select fl.pieza_id, fl.cantidad, fl.precio, fl.importe, f.id as factura_id, f.numero as factura_numero,
       f.conduce_numero, f.fecha, f.cliente_id, f.cliente ->> 'nombre' as cliente_nombre,
       f.anulada, f.empresa_id
from factura_lineas fl join facturas f on f.id = fl.factura_id;

-- ── 17. RLS ──────────────────────────────────────────────────────────────────
alter table public.empresas          enable row level security;
alter table public.plataforma_admins enable row level security;
alter table public.usuarios          enable row level security;
alter table public.contadores        enable row level security;
alter table public.marcas            enable row level security;
alter table public.modelos           enable row level security;
alter table public.proveedores       enable row level security;
alter table public.clientes          enable row level security;
alter table public.piezas            enable row level security;
alter table public.piezas_costos     enable row level security;
alter table public.entradas          enable row level security;
alter table public.entradas_lineas   enable row level security;
alter table public.entradas_costos   enable row level security;
alter table public.conduces          enable row level security;
alter table public.conduce_lineas    enable row level security;
alter table public.facturas          enable row level security;
alter table public.factura_lineas    enable row level security;
alter table public.movimientos       enable row level security;
alter table public.historial         enable row level security;

create policy emp_sel on public.empresas for select to authenticated
  using (id = mi_empresa() or es_plataforma());
create policy emp_upd on public.empresas for update to authenticated
  using (id = mi_empresa() and es_admin()) with check (id = mi_empresa() and es_admin());

create policy usu_sel on public.usuarios for select to authenticated using (empresa_id = mi_empresa());

-- Lectura: todo el equipo de la empresa. Escritura del catálogo: admin.
create policy mar_sel on public.marcas for select to authenticated using (empresa_id = mi_empresa());
create policy mar_ins on public.marcas for insert to authenticated with check (empresa_id = mi_empresa() and tengo_permiso('editar_piezas'));
create policy mar_upd on public.marcas for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('editar_piezas')) with check (empresa_id = mi_empresa());
create policy mar_del on public.marcas for delete to authenticated using (empresa_id = mi_empresa() and tengo_permiso('editar_piezas'));

create policy mod_sel on public.modelos for select to authenticated using (empresa_id = mi_empresa());
create policy mod_ins on public.modelos for insert to authenticated with check (empresa_id = mi_empresa() and tengo_permiso('editar_piezas'));
create policy mod_upd on public.modelos for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('editar_piezas')) with check (empresa_id = mi_empresa());
create policy mod_del on public.modelos for delete to authenticated using (empresa_id = mi_empresa() and tengo_permiso('editar_piezas'));

create policy pro_sel on public.proveedores for select to authenticated using (empresa_id = mi_empresa());
create policy pro_ins on public.proveedores for insert to authenticated
  with check (empresa_id = mi_empresa() and tengo_permiso('entradas'));
create policy pro_upd on public.proveedores for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('entradas')) with check (empresa_id = mi_empresa());

create policy cli_sel on public.clientes for select to authenticated using (empresa_id = mi_empresa());
create policy cli_ins on public.clientes for insert to authenticated
  with check (empresa_id = mi_empresa() and tengo_permiso('clientes'));
create policy cli_upd on public.clientes for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('clientes')) with check (empresa_id = mi_empresa());

create policy pie_sel on public.piezas for select to authenticated using (empresa_id = mi_empresa());
create policy pie_ins on public.piezas for insert to authenticated
  with check (empresa_id = mi_empresa() and tengo_permiso('editar_piezas'));
-- Qué dato puede cambiar cada quien (ubicación, precio, datos) lo revisa el trigger piezas_antes.
create policy pie_upd on public.piezas for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('editar_piezas', 'editar_ubicacion', 'editar_precios')) with check (empresa_id = mi_empresa());

create policy pco_sel on public.piezas_costos for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('costos'));
create policy pco_ins on public.piezas_costos for insert to authenticated
  with check (empresa_id = mi_empresa() and tengo_permiso('costos')
              and exists (select 1 from piezas p where p.id = pieza_id and p.empresa_id = mi_empresa()));
create policy pco_upd on public.piezas_costos for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('costos')) with check (empresa_id = mi_empresa());

create policy ent_sel on public.entradas        for select to authenticated using (empresa_id = mi_empresa());
create policy enl_sel on public.entradas_lineas for select to authenticated using (empresa_id = mi_empresa());
create policy enc_sel on public.entradas_costos for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('costos'));
create policy con_sel on public.conduces        for select to authenticated using (empresa_id = mi_empresa());
create policy col_sel on public.conduce_lineas  for select to authenticated using (empresa_id = mi_empresa());
create policy fac_sel on public.facturas        for select to authenticated using (empresa_id = mi_empresa());
create policy fal_sel on public.factura_lineas  for select to authenticated using (empresa_id = mi_empresa());
create policy mov_sel on public.movimientos     for select to authenticated using (empresa_id = mi_empresa());
create policy his_sel on public.historial       for select to authenticated using (empresa_id = mi_empresa() and es_admin());

-- ── 18. Privilegios: nada por defecto; solo lo que se nombra aquí ────────────
-- (Supabase da todo a anon/authenticated por defecto: se quita y se concede a mano.
--  Cada migración nueva debe repetir este patrón para sus tablas y funciones.)
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;

grant usage on schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant select on public.empresas, public.usuarios, public.marcas, public.modelos, public.proveedores,
                public.clientes, public.piezas, public.piezas_costos, public.entradas,
                public.entradas_lineas, public.entradas_costos, public.conduces, public.conduce_lineas,
                public.facturas, public.factura_lineas, public.movimientos, public.historial,
                public.vista_conduces, public.vista_retenciones, public.vista_ventas_pieza
  to authenticated;

grant update (nombre, rnc, telefono, whatsapp, correo, direccion, logo_path, pie_factura,
              margen_modo, dias_retencion) on public.empresas to authenticated;
grant insert (nombre), update (nombre), delete on public.marcas to authenticated;
grant insert (marca_id, nombre, incluye), update (nombre, incluye), delete on public.modelos to authenticated;
grant insert (nombre, rnc, telefono, notas), update (nombre, rnc, telefono, notas, activo)
  on public.proveedores to authenticated;
grant insert (nombre, rnc_cedula, telefono, whatsapp, direccion, correo, descuento, notas),
      update (nombre, rnc_cedula, telefono, whatsapp, direccion, correo, descuento, notas, activo)
  on public.clientes to authenticated;
grant insert (nombre, referencia, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, calidad,
              ubicacion, precio, stock_minimo, foto_path, notas),
      update (nombre, referencia, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, calidad,
              ubicacion, precio, stock_minimo, foto_path, notas, activa)
  on public.piezas to authenticated;
grant insert (pieza_id, costo, margen), update (costo, margen) on public.piezas_costos to authenticated;

-- Funciones que usan las políticas, columnas generadas y la pantalla
grant execute on function public.clave(text), public.clave_codigo(text), public.mi_empresa(),
  public.tengo_permiso(text[]), public.es_admin(), public.es_plataforma(),
  public.piezas_buscar(text, text, text, int, text, text, boolean, boolean, int),
  public.precio_sugerir(bigint, int, numeric, numeric, bigint),
  public.entrada_registrar(jsonb, bigint, text, text), public.entrada_costear(bigint, jsonb),
  public.entrada_anular(bigint, text), public.inventario_ajustar(bigint, int, text),
  public.conduce_crear(bigint, jsonb, text), public.conduce_preparar(bigint),
  public.conduce_anular(bigint, text), public.conduce_facturar(bigint),
  public.factura_anular(bigint, text),
  public.usuario_actualizar(uuid, text, boolean, text[], boolean), public.plataforma_crear_empresa(text, text)
  to authenticated;
