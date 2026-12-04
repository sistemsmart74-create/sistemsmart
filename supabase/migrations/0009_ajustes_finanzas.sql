-- ════════════════════════════════════════════════════════════════════════════
-- 0009 · Ajustes de inventario y Finanzas (pedido del 2-dic-2026)
--
-- AJUSTES (permiso ajustar_inventario): documento numerado (A-00001) con justificación
--   obligatoria; cada línea pasa por _mover() y queda en el kardex con el número del ajuste.
--   cruce   = sale una pieza y entra otra (estaban cruzadas): mismas unidades que salen y entran
--   salida  = salida directa (daño, pérdida, uso interno, garantía…)
--   entrada = entrada por ajuste (sobrante)
--   conteo  = conteo físico: deja la existencia en lo contado
--
-- FINANZAS:
--   · Facturar a CONTADO o a CRÉDITO (el cliente necesita límite de crédito; vence a sus días).
--     Contado = se cobra en el acto (recibo automático a la cuenta elegida).
--   · COBROS (recibos R-00001): abonos a una o varias facturas, o ADELANTOS (saldo a favor) que
--     se aplican solos a la próxima factura. Anular un cobro deja las facturas pendientes otra vez.
--   · GASTOS (G-00001) por categoría, desde una cuenta. Se anulan con motivo; no se borran.
--   · CUENTAS (caja y bancos) con saldo = inicial + cobros − gastos ± transferencias.
--   · Reportes: finanzas_resumen(desde, hasta) (permiso finanzas).
-- Permisos nuevos: cobros, gastos, finanzas.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Catálogos que crecen ──────────────────────────────────────────────────
alter table public.usuarios drop constraint usuarios_permisos_check;
alter table public.usuarios add constraint usuarios_permisos_check
  check (permisos <@ array['editar_piezas', 'editar_ubicacion', 'editar_precios', 'costos',
                           'entradas', 'ajustar_inventario', 'clientes', 'descuentos',
                           'conduces', 'preparar', 'facturar', 'anular_facturas',
                           'cobros', 'gastos', 'finanzas']::text[]);

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia'));

alter table public.movimientos drop constraint movimientos_tipo_check;
alter table public.movimientos add constraint movimientos_tipo_check
  check (tipo in ('inicial', 'entrada', 'ajuste', 'retencion', 'liberacion', 'salida', 'devolucion',
                  'cruce', 'salida_directa'));

-- ── 2. Ajustes de inventario ─────────────────────────────────────────────────
create table public.ajustes (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null references public.empresas(id),
  numero     int not null,
  tipo       text not null check (tipo in ('cruce', 'salida', 'entrada', 'conteo')),
  motivo     text not null check (btrim(motivo) <> ''),
  creado_por uuid default auth.uid(),
  creado_en  timestamptz not null default now(),
  unique (empresa_id, numero)
);
create table public.ajuste_lineas (
  id         bigint generated always as identity primary key,
  ajuste_id  bigint not null references public.ajustes(id),
  empresa_id bigint not null references public.empresas(id),
  pieza_id   bigint not null references public.piezas(id),
  antes      int not null,
  cantidad   int not null check (cantidad <> 0),        -- + entra · − sale
  despues    int not null,
  unique (ajuste_id, pieza_id)
);
create index on public.ajuste_lineas (pieza_id);

-- El kardex guarda de qué ajuste viene el movimiento (lo pone ajuste_registrar con inv.ajuste).
alter table public.movimientos add column ajuste_id bigint references public.ajustes(id)
  default nullif(current_setting('inv.ajuste', true), '')::bigint;

/** p_lineas: [{pieza_id, cantidad}] con signo (+ entra, − sale); en 'conteo': [{pieza_id, contado}]. */
create function public.ajuste_registrar(p_tipo text, p_motivo text, p_lineas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_id bigint; v_num int; r record; v piezas%rowtype;
  v_d int; v_sale int := 0; v_entra int := 0; v_n int := 0;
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

  v_num := _siguiente(v_emp, 'ajuste');
  insert into ajustes (empresa_id, numero, tipo, motivo)
  values (v_emp, v_num, p_tipo, btrim(p_motivo)) returning id into v_id;
  perform set_config('inv.ajuste', v_id::text, true);

  for r in
    select (e ->> 'pieza_id')::bigint as pieza_id,
           sum((e ->> 'cantidad')::int)::int as cantidad,
           max((e ->> 'contado')::int) as contado
      from jsonb_array_elements(p_lineas) e group by 1 order by 1      -- orden fijo: sin bloqueos cruzados
  loop
    select * into v from piezas where id = r.pieza_id and empresa_id = v_emp for update;
    if not found then raise exception 'Una de las piezas no existe en el inventario'; end if;
    if p_tipo = 'conteo' then
      if r.contado is null or r.contado < 0 then raise exception 'Escriba lo contado de %', v.referencia; end if;
      if r.contado < v.retenido then
        raise exception 'No se puede dejar % en %: hay % retenida(s) en conduces', v.referencia, r.contado, v.retenido;
      end if;
      v_d := r.contado - v.existencia;
      continue when v_d = 0;                       -- lo contado coincide: no hay nada que ajustar
    else
      v_d := r.cantidad;
      if v_d is null or v_d = 0 then raise exception 'Revise la cantidad de %', v.referencia; end if;
      if p_tipo = 'salida' and v_d > 0 then raise exception 'En una salida directa las cantidades salen (−)'; end if;
      if p_tipo = 'entrada' and v_d < 0 then raise exception 'En una entrada por ajuste las cantidades entran (+)'; end if;
      if v_d < 0 and v.existencia + v_d < v.retenido then
        raise exception 'Solo hay % disponible(s) de % para sacar (% retenida(s) en conduces)',
          v.existencia - v.retenido, v.referencia, v.retenido;
      end if;
    end if;
    if v_d < 0 then v_sale := v_sale - v_d; else v_entra := v_entra + v_d; end if;
    perform _mover(v.id, case p_tipo when 'cruce' then 'cruce' when 'salida' then 'salida_directa' else 'ajuste' end,
                   v_d, 0, 'Ajuste A-' || lpad(v_num::text, 5, '0') || ': ' || btrim(p_motivo));
    insert into ajuste_lineas (ajuste_id, empresa_id, pieza_id, antes, cantidad, despues)
    values (v_id, v_emp, v.id, v.existencia, v_d, v.existencia + v_d);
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

-- ── 3. Clientes: crédito ─────────────────────────────────────────────────────
alter table public.clientes
  add column credito_limite numeric(12,2) not null default 0 check (credito_limite >= 0),  -- 0 = sin crédito
  add column credito_dias   smallint not null default 30 check (credito_dias between 0 and 365);

create or replace function public._clientes_antes() returns trigger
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
  -- El crédito (límite y días) lo aprueba quien tiene el permiso de finanzas.
  if auth.uid() is not null and not tengo_permiso('finanzas')
     and (case when tg_op = 'INSERT' then new.credito_limite <> 0 or new.credito_dias <> 30
               else new.credito_limite <> old.credito_limite or new.credito_dias <> old.credito_dias end) then
    raise exception 'No tiene permiso para dar crédito a clientes';
  end if;
  return new;
end $$;

-- ── 4. Cuentas (caja y bancos) ───────────────────────────────────────────────
create table public.cuentas (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null default public.mi_empresa() references public.empresas(id),
  nombre        text not null check (btrim(nombre) <> ''),
  tipo          text not null default 'caja' check (tipo in ('caja', 'banco', 'otro')),
  numero        text,                                  -- número de cuenta del banco
  saldo_inicial numeric(12,2) not null default 0,
  activa        boolean not null default true,
  creado_en     timestamptz not null default now(),
  clave         text generated always as (public.clave(nombre)) stored,
  unique (empresa_id, clave)
);

/** La cuenta para cobrar: la elegida (de la empresa y activa) o la primera caja; si no hay, crea «Caja general». */
create function public._cuenta(p_emp bigint, p_cuenta bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if p_cuenta is not null then
    select id into v from cuentas where id = p_cuenta and empresa_id = p_emp and activa;
    if not found then raise exception 'La cuenta no existe o está inactiva'; end if;
    return v;
  end if;
  select id into v from cuentas where empresa_id = p_emp and activa order by (tipo = 'caja') desc, id limit 1;
  if v is null then
    insert into cuentas (empresa_id, nombre, tipo) values (p_emp, 'Caja general', 'caja') returning id into v;
  end if;
  return v;
end $$;

-- ── 5. Facturas: condición, vencimiento y costo de lo vendido ────────────────
alter table public.facturas
  add column condicion text not null default 'contado' check (condicion in ('contado', 'credito')),
  add column vence date;
update public.facturas set vence = (fecha at time zone 'America/Santo_Domingo')::date where vence is null;

-- Costo de cada línea al facturar (para la utilidad). Solo con el permiso 'costos'.
create table public.factura_costos (
  linea_id   bigint primary key references public.factura_lineas(id),
  empresa_id bigint not null references public.empresas(id),
  costo      numeric(12,2)                              -- costo unitario en ese momento (null = no tenía)
);

-- ── 6. Cobros (recibos) y su aplicación a facturas ───────────────────────────
create table public.pagos (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,
  cliente_id       bigint not null references public.clientes(id),
  fecha            timestamptz not null default now(),
  monto            numeric(12,2) not null check (monto > 0),
  metodo           text not null check (metodo in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro')),
  cuenta_id        bigint not null references public.cuentas(id),
  referencia       text,
  notas            text,
  factura_id       bigint references public.facturas(id),   -- cobro al facturar de contado
  creado_por       uuid default auth.uid(),
  anulado          boolean not null default false,
  anulado_por      uuid,
  anulado_en       timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero)
);
create index on public.pagos (empresa_id, cliente_id);
create table public.pago_aplicaciones (
  id         bigint generated always as identity primary key,
  pago_id    bigint not null references public.pagos(id),
  factura_id bigint not null references public.facturas(id),
  empresa_id bigint not null references public.empresas(id),
  monto      numeric(12,2) not null check (monto > 0),
  creado_en  timestamptz not null default now(),
  creado_por uuid default auth.uid()
);
create index on public.pago_aplicaciones (factura_id);
create index on public.pago_aplicaciones (pago_id);

create function public._pagado(p_factura bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(a.monto), 0) from pago_aplicaciones a join pagos p on p.id = a.pago_id
   where a.factura_id = p_factura and not p.anulado
$$;
create function public._libre(p_pago bigint) returns numeric      -- lo que queda del cobro sin aplicar
language sql stable security definer set search_path = public as $$
  select p.monto - coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0)
    from pagos p where p.id = p_pago and not p.anulado
$$;

/** Aplica lo que el cliente tiene a favor (cobros sin aplicar) a sus facturas pendientes, de la más vieja
    a la más nueva. p_solo = solo a esa factura. Devuelve cuánto aplicó. */
create function public._aplicar_a_favor(p_cliente bigint, p_solo bigint default null) returns numeric
language plpgsql security definer set search_path = public as $$
declare p record; f record; v_libre numeric; v_saldo numeric; v_m numeric; v_total numeric := 0;
begin
  for f in select id, total from facturas
            where cliente_id = p_cliente and not anulada and (p_solo is null or id = p_solo)
            order by vence nulls last, fecha, numero loop
    v_saldo := f.total - _pagado(f.id);
    continue when v_saldo <= 0;
    for p in select id from pagos where cliente_id = p_cliente and not anulado order by fecha, numero loop
      exit when v_saldo <= 0;
      v_libre := _libre(p.id);
      continue when v_libre <= 0;
      v_m := least(v_libre, v_saldo);
      insert into pago_aplicaciones (pago_id, factura_id, empresa_id, monto)
      select p.id, f.id, empresa_id, v_m from facturas where id = f.id;
      v_saldo := v_saldo - v_m; v_total := v_total + v_m;
    end loop;
  end loop;
  return v_total;
end $$;

/** Registra un cobro del cliente. p_aplicar: [{factura_id, monto}] (abonos a esas facturas);
    sin p_aplicar y p_auto: se aplica a las facturas más viejas. Lo que sobra queda a favor (adelanto). */
create function public.pago_registrar(
  p_cliente bigint, p_monto numeric, p_metodo text default 'efectivo', p_cuenta bigint default null,
  p_referencia text default null, p_notas text default null, p_aplicar jsonb default null,
  p_auto boolean default true) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_cli clientes%rowtype; v_id bigint; v_num int; a record;
  v_saldo numeric; v_apl numeric := 0;
begin
  if v_emp is null or not tengo_permiso('cobros') then raise exception 'No tiene permiso para registrar cobros'; end if;
  select * into v_cli from clientes where id = p_cliente and empresa_id = v_emp for update;
  if not found then raise exception 'Elija un cliente de la cartera'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  if p_metodo is null or p_metodo not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
    raise exception 'Elija cómo pagó (efectivo, transferencia, tarjeta, cheque u otro)';
  end if;
  v_num := _siguiente(v_emp, 'recibo');
  insert into pagos (empresa_id, numero, cliente_id, monto, metodo, cuenta_id, referencia, notas)
  values (v_emp, v_num, p_cliente, round(p_monto, 2), p_metodo, _cuenta(v_emp, p_cuenta),
          nullif(btrim(p_referencia), ''), nullif(btrim(p_notas), ''))
  returning id into v_id;

  if p_aplicar is not null and jsonb_typeof(p_aplicar) = 'array' and jsonb_array_length(p_aplicar) > 0 then
    for a in select (e ->> 'factura_id')::bigint as factura_id, sum((e ->> 'monto')::numeric) as monto
               from jsonb_array_elements(p_aplicar) e group by 1 order by 1 loop
      continue when coalesce(a.monto, 0) = 0;
      if a.monto < 0 then raise exception 'Los abonos deben ser mayores que cero'; end if;
      perform 1 from facturas where id = a.factura_id and cliente_id = p_cliente and not anulada for update;
      if not found then raise exception 'Una de las facturas no es de este cliente o está anulada'; end if;
      v_saldo := (select total from facturas where id = a.factura_id) - _pagado(a.factura_id);
      if round(a.monto, 2) > v_saldo then
        raise exception 'El abono a la factura F-% pasa su saldo (%)',
          lpad((select numero from facturas where id = a.factura_id)::text, 5, '0'), v_saldo;
      end if;
      insert into pago_aplicaciones (pago_id, factura_id, empresa_id, monto)
      values (v_id, a.factura_id, v_emp, round(a.monto, 2));
      v_apl := v_apl + round(a.monto, 2);
    end loop;
    if v_apl > round(p_monto, 2) then raise exception 'Los abonos suman más que el cobro'; end if;
  elsif coalesce(p_auto, true) then
    v_apl := _aplicar_a_favor(p_cliente);
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'aplicado', v_apl, 'a_favor', _libre(v_id));
end $$;

/** Usa lo que el cliente tiene a favor (adelantos) para pagar sus facturas pendientes. */
create function public.cliente_aplicar_a_favor(p_cliente bigint) returns numeric
language plpgsql security definer set search_path = public as $$
begin
  if not tengo_permiso('cobros') then raise exception 'No tiene permiso para registrar cobros'; end if;
  perform 1 from clientes where id = p_cliente and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cliente no existe'; end if;
  return _aplicar_a_favor(p_cliente);
end $$;

/** Anula un recibo: sus abonos se quitan y las facturas vuelven a quedar pendientes. */
create function public.pago_anular(p_pago bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v pagos%rowtype;
begin
  if not tengo_permiso('cobros') then raise exception 'No tiene permiso para anular cobros'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into v from pagos where id = p_pago and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El cobro no existe'; end if;
  if v.anulado then raise exception 'El cobro ya está anulado'; end if;
  update pagos set anulado = true, anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_pago;
  perform 1 from clientes where id = v.cliente_id for update;
  perform _aplicar_a_favor(v.cliente_id);          -- si tenía otros adelantos, pagan lo que quedó pendiente
end $$;

-- ── 7. Facturar (reemplaza la de 0001: ahora contado o crédito) ──────────────
drop function public.conduce_facturar(bigint);
/** Factura el conduce: número consecutivo, copia de los datos, salida del inventario y costo de lo vendido.
    Primero usa lo que el cliente tenga a favor. Contado: el resto se cobra en el acto (recibo a p_cuenta).
    Crédito: el cliente debe tener límite y no pasarlo; vence a p_dias (o los días del cliente). */
create function public.conduce_facturar(
  p_conduce bigint, p_condicion text default 'contado', p_metodo text default 'efectivo',
  p_cuenta bigint default null, p_referencia text default null, p_dias int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v conduces%rowtype; v_emp empresas%rowtype; v_cli clientes%rowtype;
  v_id bigint; v_num int; v_sub numeric; v_desc numeric; v_total numeric; l record; v_linea bigint;
  v_debe numeric; v_resto numeric; v_rec int; v_pago bigint;
begin
  if not tengo_permiso('facturar') then raise exception 'No tiene permiso para facturar'; end if;
  select * into v from conduces where id = p_conduce and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El conduce no existe'; end if;
  if v.estado not in ('retenido', 'preparado') then raise exception 'El conduce está %', v.estado; end if;
  if coalesce(p_condicion, '') not in ('contado', 'credito') then raise exception 'Elija contado o crédito'; end if;
  select * into v_emp from empresas where id = v.empresa_id;
  select * into v_cli from clientes where id = v.cliente_id for update;
  select sum(cantidad * precio) into v_sub from conduce_lineas where conduce_id = p_conduce;
  v_desc := round(v_sub * v.descuento / 100, 2);
  v_total := v_sub - v_desc;

  if p_condicion = 'credito' then
    if v_cli.credito_limite <= 0 then
      raise exception 'El cliente % no tiene crédito aprobado: facture de contado o pida que le den crédito', v_cli.nombre;
    end if;
    select coalesce(sum(f.total), 0) - coalesce(sum(_pagado(f.id)), 0) into v_debe
      from facturas f where f.cliente_id = v.cliente_id and not f.anulada;
    v_debe := v_debe - coalesce((select sum(_libre(id)) from pagos where cliente_id = v.cliente_id and not anulado), 0);
    if v_debe + v_total > v_cli.credito_limite then
      raise exception 'Pasa el límite de crédito de % (debe %, esta factura es de %)',
        v_cli.credito_limite, greatest(v_debe, 0), v_total;
    end if;
  end if;

  v_num := _siguiente(v.empresa_id, 'factura');
  insert into facturas (empresa_id, numero, conduce_id, conduce_numero, cliente_id, empresa, cliente,
                        registrado_por, registrado_nombre, facturado_nombre,
                        subtotal, descuento_pct, descuento_monto, total, condicion, vence)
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
          v_sub, v.descuento, v_desc, v_total, p_condicion,
          (now() at time zone 'America/Santo_Domingo')::date
            + case when p_condicion = 'credito' then greatest(coalesce(p_dias, v_cli.credito_dias), 0) else 0 end)
  returning id into v_id;
  for l in select cl.*, p.referencia, p.nombre, p.calidad, pc.costo
             from conduce_lineas cl join piezas p on p.id = cl.pieza_id
             left join piezas_costos pc on pc.pieza_id = cl.pieza_id
            where cl.conduce_id = p_conduce order by cl.pieza_id loop
    insert into factura_lineas (factura_id, empresa_id, pieza_id, referencia, descripcion, calidad,
                                cantidad, precio, importe)
    values (v_id, v.empresa_id, l.pieza_id, l.referencia, l.nombre, l.calidad,
            l.cantidad, l.precio, l.cantidad * l.precio)
    returning id into v_linea;
    insert into factura_costos (linea_id, empresa_id, costo) values (v_linea, v.empresa_id, l.costo);
    perform _mover(l.pieza_id, 'salida', -l.cantidad, -l.cantidad, null, null, p_conduce, v_id);
  end loop;
  update conduces set estado = 'facturado', factura_id = v_id where id = p_conduce;

  -- Lo que el cliente tenía a favor (adelantos) paga primero esta factura.
  perform _aplicar_a_favor(v.cliente_id, v_id);
  v_resto := v_total - _pagado(v_id);
  if p_condicion = 'contado' and v_resto > 0 then
    if coalesce(p_metodo, '') not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
      raise exception 'Elija cómo pagó (efectivo, transferencia, tarjeta, cheque u otro)';
    end if;
    v_rec := _siguiente(v.empresa_id, 'recibo');
    insert into pagos (empresa_id, numero, cliente_id, monto, metodo, cuenta_id, referencia, factura_id, notas)
    values (v.empresa_id, v_rec, v.cliente_id, v_resto, p_metodo, _cuenta(v.empresa_id, p_cuenta),
            nullif(btrim(p_referencia), ''), v_id, 'Factura de contado F-' || lpad(v_num::text, 5, '0'))
    returning id into v_pago;
    insert into pago_aplicaciones (pago_id, factura_id, empresa_id, monto) values (v_pago, v_id, v.empresa_id, v_resto);
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'recibo', v_rec);
end $$;

/** Anula una factura: las piezas vuelven al inventario; el número queda usado. Lo que se había cobrado
    de ella queda a favor del cliente (se aplica a otra factura o se anula el recibo si se devuelve). */
create or replace function public.factura_anular(p_factura bigint, p_motivo text) returns void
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
  delete from pago_aplicaciones where factura_id = p_factura;
  update facturas set anulada = true, anulada_por = auth.uid(), anulada_en = now(),
                      motivo_anulacion = btrim(p_motivo)
   where id = p_factura;
  update conduces set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(),
                      motivo_anulacion = 'Factura ' || v.numero || ' anulada: ' || btrim(p_motivo)
   where id = v.conduce_id;
end $$;

-- ── 8. Gastos y transferencias entre cuentas ─────────────────────────────────
create table public.gastos (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references public.empresas(id),
  numero           int not null,
  fecha            date not null,
  categoria        text not null check (btrim(categoria) <> ''),
  descripcion      text not null check (btrim(descripcion) <> ''),
  monto            numeric(12,2) not null check (monto > 0),
  metodo           text not null check (metodo in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro')),
  cuenta_id        bigint not null references public.cuentas(id),
  beneficiario     text,
  documento        text,                                 -- factura o comprobante del gasto
  creado_por       uuid default auth.uid(),
  creado_en        timestamptz not null default now(),
  anulado          boolean not null default false,
  anulado_por      uuid,
  anulado_en       timestamptz,
  motivo_anulacion text,
  unique (empresa_id, numero)
);
create index on public.gastos (empresa_id, fecha);

create function public.gasto_registrar(
  p_categoria text, p_descripcion text, p_monto numeric, p_cuenta bigint default null,
  p_metodo text default 'efectivo', p_fecha date default null, p_beneficiario text default null,
  p_documento text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_id bigint; v_num int;
begin
  if v_emp is null or not tengo_permiso('gastos') then raise exception 'No tiene permiso para registrar gastos'; end if;
  if nullif(btrim(p_categoria), '') is null then raise exception 'Elija la categoría del gasto'; end if;
  if nullif(btrim(p_descripcion), '') is null then raise exception 'Escriba en qué se gastó'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  if coalesce(p_metodo, '') not in ('efectivo', 'transferencia', 'tarjeta', 'cheque', 'otro') then
    raise exception 'Elija cómo se pagó';
  end if;
  if p_fecha > (now() at time zone 'America/Santo_Domingo')::date then raise exception 'La fecha del gasto no puede ser futura'; end if;
  v_num := _siguiente(v_emp, 'gasto');
  insert into gastos (empresa_id, numero, fecha, categoria, descripcion, monto, metodo, cuenta_id, beneficiario, documento)
  values (v_emp, v_num, coalesce(p_fecha, (now() at time zone 'America/Santo_Domingo')::date),
          btrim(p_categoria), btrim(p_descripcion), round(p_monto, 2), p_metodo, _cuenta(v_emp, p_cuenta),
          nullif(btrim(p_beneficiario), ''), nullif(btrim(p_documento), ''))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

create function public.gasto_anular(p_gasto bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v gastos%rowtype;
begin
  if not tengo_permiso('gastos') then raise exception 'No tiene permiso para anular gastos'; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into v from gastos where id = p_gasto and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El gasto no existe'; end if;
  if v.anulado then raise exception 'El gasto ya está anulado'; end if;
  update gastos set anulado = true, anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_gasto;
end $$;

create table public.transferencias (
  id         bigint generated always as identity primary key,
  empresa_id bigint not null references public.empresas(id),
  numero     int not null,
  fecha      timestamptz not null default now(),
  de_cuenta  bigint not null references public.cuentas(id),
  a_cuenta   bigint not null references public.cuentas(id),
  monto      numeric(12,2) not null check (monto > 0),
  notas      text,
  creado_por uuid default auth.uid(),
  check (de_cuenta <> a_cuenta),
  unique (empresa_id, numero)
);

/** Mueve dinero de una cuenta a otra (p. ej. depósito de la caja al banco). */
create function public.cuenta_transferir(p_de bigint, p_a bigint, p_monto numeric, p_notas text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_id bigint; v_num int;
begin
  if v_emp is null or not tengo_permiso('finanzas') then raise exception 'No tiene permiso para mover dinero entre cuentas'; end if;
  if p_de = p_a then raise exception 'Elija dos cuentas distintas'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  perform _cuenta(v_emp, p_de); perform _cuenta(v_emp, p_a);
  v_num := _siguiente(v_emp, 'transferencia');
  insert into transferencias (empresa_id, numero, de_cuenta, a_cuenta, monto, notas)
  values (v_emp, v_num, p_de, p_a, round(p_monto, 2), nullif(btrim(p_notas), '')) returning id into v_id;
  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

-- ── 9. Vistas (respetan RLS: security_invoker) ───────────────────────────────
create view public.vista_ajustes with (security_invoker = true) as
select a.*, u.nombre as creado_nombre, t.lineas, t.salen, t.entran
from ajustes a
left join usuarios u on u.user_id = a.creado_por
cross join lateral (
  select count(*)::int as lineas,
         coalesce(sum(-l.cantidad) filter (where l.cantidad < 0), 0)::int as salen,
         coalesce(sum(l.cantidad) filter (where l.cantidad > 0), 0)::int as entran
  from ajuste_lineas l where l.ajuste_id = a.id) t;

create view public.vista_movimientos with (security_invoker = true) as
select m.*, p.referencia, p.nombre as pieza_nombre, u.nombre as usuario_nombre,
       c.numero as conduce_numero, f.numero as factura_numero, a.numero as ajuste_numero, e.numero as entrada_numero
from movimientos m
join piezas p on p.id = m.pieza_id
left join usuarios u on u.user_id = m.usuario
left join conduces c on c.id = m.conduce_id
left join facturas f on f.id = m.factura_id
left join ajustes a on a.id = m.ajuste_id
left join entradas e on e.id = m.entrada_id;

-- Estado de pago de cada factura: pagada · pendiente · vencida · anulada.
create view public.vista_facturas with (security_invoker = true) as
select f.id, f.empresa_id, f.numero, f.conduce_id, f.conduce_numero, f.cliente_id, f.fecha, f.vence, f.condicion,
       f.cliente ->> 'nombre' as cliente_nombre, cl.codigo as cliente_codigo, cl.telefono as cliente_telefono,
       f.subtotal, f.descuento_monto, f.total, f.anulada, f.motivo_anulacion,
       f.registrado_nombre, f.facturado_nombre,
       x.pagado, case when f.anulada then 0 else f.total - x.pagado end as saldo,
       case when f.anulada then 'anulada'
            when f.total - x.pagado <= 0 then 'pagada'
            when f.vence < (now() at time zone 'America/Santo_Domingo')::date then 'vencida'
            else 'pendiente' end as estado_pago,
       case when not f.anulada and f.total - x.pagado > 0
            then greatest((now() at time zone 'America/Santo_Domingo')::date - f.vence, 0) else 0 end as dias_vencida
from facturas f
join clientes cl on cl.id = f.cliente_id
cross join lateral (
  select coalesce(sum(a.monto), 0) as pagado from pago_aplicaciones a join pagos p on p.id = a.pago_id
   where a.factura_id = f.id and not p.anulado) x;

-- Cuentas por cobrar por cliente, con antigüedad del saldo y lo que tiene a favor.
create view public.vista_cxc with (security_invoker = true) as
select cl.id as cliente_id, cl.empresa_id, cl.codigo, cl.nombre, cl.telefono, cl.whatsapp,
       cl.credito_limite, cl.credito_dias,
       count(vf.id) filter (where vf.saldo > 0)::int as facturas,
       coalesce(sum(vf.saldo), 0) as saldo,
       coalesce(sum(vf.saldo) filter (where vf.estado_pago = 'vencida'), 0) as vencido,
       count(vf.id) filter (where vf.estado_pago = 'vencida')::int as facturas_vencidas,
       coalesce(sum(vf.saldo) filter (where vf.saldo > 0 and vf.dias_vencida = 0), 0) as corriente,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida between 1 and 30), 0) as d1_30,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida between 31 and 60), 0) as d31_60,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida between 61 and 90), 0) as d61_90,
       coalesce(sum(vf.saldo) filter (where vf.dias_vencida > 90), 0) as d90,
       coalesce(max(vf.dias_vencida), 0) as dias_max,
       min(vf.vence) filter (where vf.saldo > 0) as vence_primera,
       coalesce((select sum(p.monto - coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0))
                   from pagos p where p.cliente_id = cl.id and not p.anulado), 0) as a_favor
from clientes cl
left join vista_facturas vf on vf.cliente_id = cl.id and not vf.anulada
group by cl.id;

create view public.vista_pagos with (security_invoker = true) as
select p.*, cl.codigo as cliente_codigo, cl.nombre as cliente_nombre, c.nombre as cuenta_nombre,
       u.nombre as creado_nombre, f.numero as factura_numero,
       coalesce((select sum(a.monto) from pago_aplicaciones a where a.pago_id = p.id), 0) as aplicado
from pagos p
join clientes cl on cl.id = p.cliente_id
join cuentas c on c.id = p.cuenta_id
left join usuarios u on u.user_id = p.creado_por
left join facturas f on f.id = p.factura_id;

create view public.vista_gastos with (security_invoker = true) as
select g.*, c.nombre as cuenta_nombre, u.nombre as creado_nombre
from gastos g join cuentas c on c.id = g.cuenta_id left join usuarios u on u.user_id = g.creado_por;

-- Entradas y salidas de dinero de cada cuenta (solo lo no anulado).
create view public.vista_cuenta_movimientos with (security_invoker = true) as
select p.cuenta_id, p.empresa_id, p.fecha, 'cobro'::text as tipo, p.id as doc_id, p.numero,
       'Cobro de ' || cl.nombre as descripcion, p.monto
  from pagos p join clientes cl on cl.id = p.cliente_id where not p.anulado
union all
select g.cuenta_id, g.empresa_id, (g.fecha + time '12:00') at time zone 'America/Santo_Domingo', 'gasto', g.id, g.numero, g.categoria || ': ' || g.descripcion, -g.monto
  from gastos g where not g.anulado
union all
select t.de_cuenta, t.empresa_id, t.fecha, 'transferencia', t.id, t.numero, 'Transferencia a ' || c.nombre, -t.monto
  from transferencias t join cuentas c on c.id = t.a_cuenta
union all
select t.a_cuenta, t.empresa_id, t.fecha, 'transferencia', t.id, t.numero, 'Transferencia desde ' || c.nombre, t.monto
  from transferencias t join cuentas c on c.id = t.de_cuenta;

create view public.vista_cuentas with (security_invoker = true) as
select c.*, c.saldo_inicial + coalesce((select sum(m.monto) from vista_cuenta_movimientos m where m.cuenta_id = c.id), 0) as saldo
from cuentas c;

-- ── 10. Resumen y reportes ───────────────────────────────────────────────────
/** Métricas del período (fechas de República Dominicana). Utilidad y costo solo con el permiso 'costos'. */
create function public.finanzas_resumen(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_costos boolean := tengo_permiso('costos'); r jsonb;
  v_hoy date := (now() at time zone 'America/Santo_Domingo')::date;
begin
  if v_emp is null or not tengo_permiso('finanzas') then raise exception 'No tiene permiso para ver los reportes de finanzas'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Revise las fechas del reporte'; end if;
  if p_hasta - p_desde > 366 then raise exception 'El reporte es de hasta un año'; end if;
  with fac as (
    select f.* from facturas f
     where f.empresa_id = v_emp and not f.anulada
       and (f.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta),
  lin as (
    select fl.*, fc.costo from factura_lineas fl join fac on fac.id = fl.factura_id
      left join factura_costos fc on fc.linea_id = fl.id),
  pag as (
    select p.* from pagos p where p.empresa_id = v_emp and not p.anulado
       and (p.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta),
  gas as (
    select g.* from gastos g where g.empresa_id = v_emp and not g.anulado and g.fecha between p_desde and p_hasta),
  pend as (
    select f.id, f.vence, f.total - _pagado(f.id) as saldo from facturas f
     where f.empresa_id = v_emp and not f.anulada)
  select jsonb_build_object(
    'ventas', (select coalesce(sum(total), 0) from fac),
    'facturas', (select count(*) from fac),
    'ventas_contado', (select coalesce(sum(total), 0) from fac where condicion = 'contado'),
    'ventas_credito', (select coalesce(sum(total), 0) from fac where condicion = 'credito'),
    'descuentos', (select coalesce(sum(descuento_monto), 0) from fac),
    'ticket_promedio', (select coalesce(round(avg(total), 2), 0) from fac),
    'unidades', (select coalesce(sum(cantidad), 0) from lin),
    'cobrado', (select coalesce(sum(monto), 0) from pag),
    'cobrado_metodo', (select coalesce(jsonb_object_agg(metodo, t), '{}') from (select metodo, sum(monto) t from pag group by 1) x),
    'gastos', (select coalesce(sum(monto), 0) from gas),
    'gastos_categoria', (select coalesce(jsonb_agg(jsonb_build_object('categoria', categoria, 'total', t) order by t desc), '[]')
                           from (select categoria, sum(monto) t from gas group by 1) x),
    'costo_ventas', case when v_costos then (select coalesce(round(sum(cantidad * costo), 2), 0) from lin) end,
    'lineas_sin_costo', case when v_costos then (select count(*) from lin where costo is null) end,
    'por_cobrar', (select coalesce(sum(saldo), 0) from pend where saldo > 0),
    'vencido', (select coalesce(sum(saldo), 0) from pend where saldo > 0 and vence < v_hoy),
    'facturas_vencidas', (select count(*) from pend where saldo > 0 and vence < v_hoy),
    'por_dia', (select coalesce(jsonb_agg(jsonb_build_object('dia', d, 'ventas', v, 'cobrado', c, 'gastos', g) order by d), '[]') from (
                  select d::date as d,
                         (select coalesce(sum(total), 0) from fac where (fecha at time zone 'America/Santo_Domingo')::date = d::date) v,
                         (select coalesce(sum(monto), 0) from pag where (fecha at time zone 'America/Santo_Domingo')::date = d::date) c,
                         (select coalesce(sum(monto), 0) from gas where fecha = d::date) g
                    from generate_series(p_desde::timestamp, p_hasta::timestamp, interval '1 day') d) x),
    'top_clientes', (select coalesce(jsonb_agg(jsonb_build_object('cliente_id', cliente_id, 'nombre', n, 'facturas', k, 'total', t) order by t desc), '[]') from (
                       select cliente_id, max(cliente ->> 'nombre') n, count(*) k, sum(total) t from fac
                        group by 1 order by 4 desc limit 10) x),
    'top_piezas', (select coalesce(jsonb_agg(jsonb_build_object('pieza_id', pieza_id, 'referencia', ref, 'nombre', n, 'cantidad', k, 'total', t) order by t desc), '[]') from (
                     select pieza_id, max(referencia) ref, max(descripcion) n, sum(cantidad) k, sum(importe) t from lin
                      group by 1 order by 5 desc limit 10) x)
  ) into r;
  -- Las líneas se venden con el descuento del cliente: el costo se compara con lo facturado (después del descuento).
  if v_costos then
    r := r || jsonb_build_object('utilidad_bruta', (r ->> 'ventas')::numeric - coalesce((r ->> 'costo_ventas')::numeric, 0));
  end if;
  return r;
end $$;

-- ── 11. RLS ──────────────────────────────────────────────────────────────────
alter table public.ajustes           enable row level security;
alter table public.ajuste_lineas     enable row level security;
alter table public.cuentas           enable row level security;
alter table public.factura_costos    enable row level security;
alter table public.pagos             enable row level security;
alter table public.pago_aplicaciones enable row level security;
alter table public.gastos            enable row level security;
alter table public.transferencias    enable row level security;

create policy aju_sel on public.ajustes        for select to authenticated using (empresa_id = mi_empresa());
create policy ajl_sel on public.ajuste_lineas  for select to authenticated using (empresa_id = mi_empresa());
create policy cue_sel on public.cuentas        for select to authenticated using (empresa_id = mi_empresa());
create policy cue_ins on public.cuentas        for insert to authenticated with check (empresa_id = mi_empresa() and tengo_permiso('finanzas'));
create policy cue_upd on public.cuentas        for update to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('finanzas')) with check (empresa_id = mi_empresa());
create policy fco_sel on public.factura_costos for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('costos'));
create policy pag_sel on public.pagos          for select to authenticated using (empresa_id = mi_empresa());
create policy pap_sel on public.pago_aplicaciones for select to authenticated using (empresa_id = mi_empresa());
create policy gas_sel on public.gastos         for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('gastos', 'finanzas'));
create policy tra_sel on public.transferencias for select to authenticated using (empresa_id = mi_empresa() and tengo_permiso('finanzas'));

-- ── 12. Privilegios (Supabase da todo por defecto: se quita y se concede a mano) ─
revoke all on public.ajustes, public.ajuste_lineas, public.cuentas, public.factura_costos, public.pagos,
              public.pago_aplicaciones, public.gastos, public.transferencias,
              public.vista_ajustes, public.vista_movimientos, public.vista_facturas, public.vista_cxc,
              public.vista_pagos, public.vista_gastos, public.vista_cuenta_movimientos, public.vista_cuentas
  from anon, authenticated;
revoke all on function public.ajuste_registrar(text, text, jsonb), public._cuenta(bigint, bigint),
  public._pagado(bigint), public._libre(bigint), public._aplicar_a_favor(bigint, bigint),
  public.pago_registrar(bigint, numeric, text, bigint, text, text, jsonb, boolean),
  public.cliente_aplicar_a_favor(bigint), public.pago_anular(bigint, text),
  public.conduce_facturar(bigint, text, text, bigint, text, int), public.factura_anular(bigint, text),
  public.gasto_registrar(text, text, numeric, bigint, text, date, text, text), public.gasto_anular(bigint, text),
  public.cuenta_transferir(bigint, bigint, numeric, text), public.finanzas_resumen(date, date)
  from public, anon, authenticated;

grant select on public.ajustes, public.ajuste_lineas, public.cuentas, public.factura_costos, public.pagos,
                public.pago_aplicaciones, public.gastos, public.transferencias,
                public.vista_ajustes, public.vista_movimientos, public.vista_facturas, public.vista_cxc,
                public.vista_pagos, public.vista_gastos, public.vista_cuenta_movimientos, public.vista_cuentas
  to authenticated;
grant insert (nombre, tipo, numero, saldo_inicial), update (nombre, tipo, numero, activa)
  on public.cuentas to authenticated;
grant insert (credito_limite, credito_dias), update (credito_limite, credito_dias) on public.clientes to authenticated;
grant usage on all sequences in schema public to authenticated;

grant execute on function public.ajuste_registrar(text, text, jsonb),
  public.pago_registrar(bigint, numeric, text, bigint, text, text, jsonb, boolean),
  public.cliente_aplicar_a_favor(bigint), public.pago_anular(bigint, text),
  public.conduce_facturar(bigint, text, text, bigint, text, int), public.factura_anular(bigint, text),
  public.gasto_registrar(text, text, numeric, bigint, text, date, text, text), public.gasto_anular(bigint, text),
  public.cuenta_transferir(bigint, bigint, numeric, text), public.finanzas_resumen(date, date)
  to authenticated;
