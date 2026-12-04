-- ════════════════════════════════════════════════════════════════════════════
-- 0012 · Contabilidad: catálogo de cuentas (República Dominicana), libro diario con asientos
--        automáticos, asientos manuales, saldos iniciales, cierre de período y reportes
--        (balanza de comprobación, libro mayor; la web arma el estado de resultados y el balance general).
--
-- CATÁLOGO (cuentas_contables): cada empresa recibe uno completo al crearse (_catalogo_crear).
--   Código jerárquico 1 · 1.1 · 1.1.01 · 1.1.01.01 … Solo las cuentas SIN subcuentas reciben movimientos.
--   1 Activos · 2 Pasivos · 3 Patrimonio · 4 Ingresos · 5 Costos · 6 Gastos. Las cuentas que el sistema usa
--   en los asientos automáticos llevan clave_sistema (cxc, inventario, ventas, itbis_ventas…): se pueden
--   renombrar pero no desactivar ni dividir en subcuentas.
--   Cada caja o banco (tabla cuentas) tiene su subcuenta bajo 1.1.01 (cuentas.contable_id, automático).
--   Cada categoría de gasto tiene su cuenta (clave 'gasto:<CATEGORIA>'); una categoría nueva crea su cuenta
--   bajo 6.2. «Compras de mercancía» = pago a proveedores (rebaja cuentas por pagar).
--
-- ASIENTOS AUTOMÁTICOS (al confirmar la transacción: triggers diferidos → _contabilizar):
--   Factura           Dr CxC (total) / Cr Ventas (sin ITBIS) / Cr ITBIS por pagar ; Dr Costo de ventas / Cr Inventario
--   Cobro             Dr Caja o banco / Cr CxC
--   Nota de crédito   Dr Devoluciones en ventas + Dr ITBIS por pagar / Cr CxC ; reembolso: Dr CxC / Cr Caja
--   Devolución        (lo que vuelve al inventario) Dr Inventario / Cr Costo de ventas
--   Gasto             Dr cuenta de la categoría / Cr Caja o banco
--   Transferencia     Dr cuenta destino / Cr cuenta origen
--   Compra (orden enviada al inventario) Dr Inventario / Cr Cuentas por pagar proveedores
--   Ajuste            sobrante Dr Inventario / Cr Sobrantes ; faltante Dr Mermas / Cr Inventario
--   Anular el documento = asiento de reverso con la fecha de la anulación (el original queda).
--   Nada de esto se escribe a mano: un asiento automático solo cambia anulando su documento.
-- ASIENTOS MANUALES (permiso contabilidad): asiento_registrar (también el de apertura) y asiento_anular (reverso).
-- PERÍODO CERRADO (empresas.contabilidad_cerrada_hasta): no entran asientos manuales con fecha ≤ cierre;
--   los automáticos de documentos con fecha cerrada toman el primer día abierto.
-- Permiso nuevo: contabilidad.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 1. Catálogos que crecen ──────────────────────────────────────────────────
alter table public.usuarios drop constraint usuarios_permisos_check;
alter table public.usuarios add constraint usuarios_permisos_check
  check (permisos <@ array['editar_piezas', 'editar_ubicacion', 'editar_precios', 'costos',
                           'entradas', 'ajustar_inventario', 'clientes', 'descuentos',
                           'conduces', 'preparar', 'facturar', 'anular_facturas',
                           'cobros', 'gastos', 'finanzas',
                           'devoluciones', 'editar_conduces', 'autorizar_credito', 'fiscal',
                           'contabilidad']::text[]);

alter table public.contadores drop constraint contadores_tipo_check;
alter table public.contadores add constraint contadores_tipo_check
  check (tipo in ('cliente', 'conduce', 'factura', 'entrada', 'ajuste', 'recibo', 'gasto', 'transferencia',
                  'devolucion', 'nota_credito', 'proforma', 'asiento'));

alter table public.empresas add column contabilidad_cerrada_hasta date;

-- ── 2. Catálogo de cuentas ───────────────────────────────────────────────────
create table public.cuentas_contables (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null references public.empresas(id),
  codigo        text not null check (codigo ~ '^[1-6](\.[0-9]{1,3}){0,5}$'),
  nombre        text not null check (btrim(nombre) <> ''),
  tipo          text not null check (tipo in ('activo', 'pasivo', 'patrimonio', 'ingreso', 'costo', 'gasto')),
  naturaleza    text not null check (naturaleza in ('deudora', 'acreedora')),
  padre_id      bigint references public.cuentas_contables(id),
  nivel         int not null,
  clave_sistema text,
  activa        boolean not null default true,
  creado_en     timestamptz not null default now(),
  unique (empresa_id, codigo)
);
create unique index cuentas_contables_clave on public.cuentas_contables (empresa_id, clave_sistema) where clave_sistema is not null;
create index on public.cuentas_contables (padre_id);

alter table public.cuentas add column contable_id bigint references public.cuentas_contables(id);

/** Orden natural del código (1.1.2 antes que 1.1.10). */
create function public._codigo_orden(p text) returns int[]
language sql immutable parallel safe as $$ select string_to_array(p, '.')::int[] $$;

/** Catálogo inicial de una empresa (normas de República Dominicana, NIIF para PYMES). Idempotente. */
create function public._catalogo_crear(p_emp bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into cuentas_contables (empresa_id, codigo, nombre, tipo, naturaleza, nivel, clave_sistema)
  select p_emp, c.codigo, c.nombre, r.tipo, coalesce(c.nat, r.nat), array_length(string_to_array(c.codigo, '.'), 1), c.clave
    from (values
      ('1',          'ACTIVOS', null, null),
      ('1.1',        'Activos corrientes', null, null),
      ('1.1.01',     'Efectivo y equivalentes de efectivo', null, null),
      ('1.1.01.01',  'Cajas', 'grupo_caja', null),
      ('1.1.01.02',  'Bancos', 'grupo_banco', null),
      ('1.1.01.03',  'Otros fondos', 'grupo_otro', null),
      ('1.1.02',     'Cuentas por cobrar', null, null),
      ('1.1.02.01',  'Clientes', 'cxc', null),
      ('1.1.02.02',  'Otras cuentas por cobrar', null, null),
      ('1.1.02.03',  'Préstamos a empleados', null, null),
      ('1.1.02.04',  'Estimación para cuentas incobrables', null, 'acreedora'),
      ('1.1.03',     'Inventarios', null, null),
      ('1.1.03.01',  'Inventario de mercancía', 'inventario', null),
      ('1.1.03.02',  'Mercancía en tránsito', null, null),
      ('1.1.04',     'Gastos pagados por adelantado', null, null),
      ('1.1.04.01',  'Seguros pagados por adelantado', null, null),
      ('1.1.04.02',  'Alquileres pagados por adelantado', null, null),
      ('1.1.04.03',  'Anticipos a proveedores', null, null),
      ('1.1.05',     'Impuestos pagados por adelantado', null, null),
      ('1.1.05.01',  'ITBIS pagado en compras', 'itbis_compras', null),
      ('1.1.05.02',  'Anticipos de ISR', null, null),
      ('1.1.05.03',  'Retenciones de ISR a favor', null, null),
      ('1.1.05.04',  'ITBIS retenido por terceros', null, null),
      ('1.2',        'Activos no corrientes', null, null),
      ('1.2.01',     'Propiedad, planta y equipo', null, null),
      ('1.2.01.01',  'Terrenos', null, null),
      ('1.2.01.02',  'Edificaciones', null, null),
      ('1.2.01.03',  'Mobiliario y equipo de oficina', null, null),
      ('1.2.01.04',  'Equipo de cómputo', null, null),
      ('1.2.01.05',  'Vehículos', null, null),
      ('1.2.01.06',  'Maquinarias y herramientas', null, null),
      ('1.2.01.07',  'Mejoras en propiedad arrendada', null, null),
      ('1.2.02',     'Depreciación acumulada', null, 'acreedora'),
      ('1.2.02.01',  'Depreciación acumulada de edificaciones', null, 'acreedora'),
      ('1.2.02.02',  'Depreciación acumulada de mobiliario y equipo', null, 'acreedora'),
      ('1.2.02.03',  'Depreciación acumulada de equipo de cómputo', null, 'acreedora'),
      ('1.2.02.04',  'Depreciación acumulada de vehículos', null, 'acreedora'),
      ('1.2.02.05',  'Depreciación acumulada de maquinarias', null, 'acreedora'),
      ('1.2.03',     'Otros activos', null, null),
      ('1.2.03.01',  'Depósitos en garantía', null, null),
      ('1.2.03.02',  'Programas y licencias', null, null),
      ('2',          'PASIVOS', null, null),
      ('2.1',        'Pasivos corrientes', null, null),
      ('2.1.01',     'Cuentas por pagar', null, null),
      ('2.1.01.01',  'Proveedores locales', 'cxp', null),
      ('2.1.01.02',  'Proveedores del exterior', null, null),
      ('2.1.01.03',  'Otras cuentas por pagar', null, null),
      ('2.1.02',     'Impuestos por pagar', null, null),
      ('2.1.02.01',  'ITBIS por pagar', 'itbis_ventas', null),
      ('2.1.02.02',  'ITBIS retenido a terceros', null, null),
      ('2.1.02.03',  'Retenciones de ISR por pagar', null, null),
      ('2.1.02.04',  'Impuesto sobre la renta por pagar', null, null),
      ('2.1.02.05',  'Anticipos de ISR por pagar', null, null),
      ('2.1.03',     'Obligaciones laborales', null, null),
      ('2.1.03.01',  'Sueldos por pagar', null, null),
      ('2.1.03.02',  'TSS por pagar (SFS, AFP y riesgos laborales)', null, null),
      ('2.1.03.03',  'INFOTEP por pagar', null, null),
      ('2.1.03.04',  'Regalía pascual por pagar', null, null),
      ('2.1.03.05',  'Vacaciones y prestaciones por pagar', null, null),
      ('2.1.04',     'Anticipos de clientes', 'anticipos', null),
      ('2.1.05',     'Préstamos y tarjetas de crédito a corto plazo', null, null),
      ('2.2',        'Pasivos no corrientes', null, null),
      ('2.2.01',     'Préstamos bancarios a largo plazo', null, null),
      ('2.2.02',     'Cuentas por pagar a socios', null, null),
      ('3',          'PATRIMONIO', null, null),
      ('3.1',        'Capital', null, null),
      ('3.1.01',     'Capital social', 'capital', null),
      ('3.1.02',     'Aportes para futuras capitalizaciones', null, null),
      ('3.2',        'Reservas', null, null),
      ('3.2.01',     'Reserva legal', null, null),
      ('3.3',        'Resultados', null, null),
      ('3.3.01',     'Resultados acumulados', 'resultados_acumulados', null),
      ('3.3.02',     'Saldos iniciales por distribuir', 'saldos_iniciales', null),
      ('4',          'INGRESOS', null, null),
      ('4.1',        'Ingresos operacionales', null, null),
      ('4.1.01',     'Ventas de mercancía', 'ventas', null),
      ('4.1.02',     'Devoluciones en ventas', 'devoluciones_ventas', 'deudora'),
      ('4.1.03',     'Descuentos en ventas', null, 'deudora'),
      ('4.2',        'Otros ingresos', null, null),
      ('4.2.01',     'Sobrantes de inventario', 'sobrantes', null),
      ('4.2.02',     'Ingresos financieros', null, null),
      ('4.2.03',     'Otros ingresos', null, null),
      ('5',          'COSTOS', null, null),
      ('5.1',        'Costo de ventas', null, null),
      ('5.1.01',     'Costo de la mercancía vendida', 'costo_ventas', null),
      ('5.1.02',     'Mermas y faltantes de inventario', 'mermas', null),
      ('5.1.03',     'Fletes y gastos de importación', null, null),
      ('6',          'GASTOS', null, null),
      ('6.1',        'Gastos de personal', null, null),
      ('6.1.01',     'Sueldos y salarios', 'gasto:' || clave('Nómina'), null),
      ('6.1.02',     'Regalía pascual', null, null),
      ('6.1.03',     'Aportes a la TSS (SFS, AFP y riesgos laborales)', null, null),
      ('6.1.04',     'INFOTEP', null, null),
      ('6.1.05',     'Bonificaciones e incentivos', null, null),
      ('6.1.06',     'Comisiones a vendedores', null, null),
      ('6.1.07',     'Prestaciones laborales', null, null),
      ('6.2',        'Gastos generales y administrativos', 'grupo_gastos', null),
      ('6.2.01',     'Alquiler', 'gasto:' || clave('Alquiler'), null),
      ('6.2.02',     'Electricidad', 'gasto:' || clave('Electricidad'), null),
      ('6.2.03',     'Agua', 'gasto:' || clave('Agua'), null),
      ('6.2.04',     'Teléfono e internet', 'gasto:' || clave('Teléfono e internet'), null),
      ('6.2.05',     'Combustible', 'gasto:' || clave('Combustible'), null),
      ('6.2.06',     'Transporte y envíos', 'gasto:' || clave('Transporte y envíos'), null),
      ('6.2.07',     'Mantenimiento y reparaciones', 'gasto:' || clave('Mantenimiento y reparaciones'), null),
      ('6.2.08',     'Publicidad y mercadeo', 'gasto:' || clave('Publicidad'), null),
      ('6.2.09',     'Materiales de oficina', 'gasto:' || clave('Materiales de oficina'), null),
      ('6.2.10',     'Limpieza', 'gasto:' || clave('Limpieza'), null),
      ('6.2.11',     'Seguros', null, null),
      ('6.2.12',     'Honorarios profesionales', null, null),
      ('6.2.13',     'Otros gastos generales', 'gasto:' || clave('Otros'), null),
      ('6.3',        'Gastos financieros', null, null),
      ('6.3.01',     'Comisiones bancarias', 'gasto:' || clave('Comisiones bancarias'), null),
      ('6.3.02',     'Intereses', null, null),
      ('6.3.03',     'Diferencia cambiaria', null, null),
      ('6.4',        'Depreciación y amortización', null, null),
      ('6.4.01',     'Depreciación', null, null),
      ('6.4.02',     'Amortización', null, null),
      ('6.5',        'Impuestos y otros gastos', null, null),
      ('6.5.01',     'Impuestos y tasas', 'gasto:' || clave('Impuestos'), null),
      ('6.5.02',     'Gastos no deducibles', null, null)
    ) c(codigo, nombre, clave, nat)
    join (values ('1', 'activo', 'deudora'), ('2', 'pasivo', 'acreedora'), ('3', 'patrimonio', 'acreedora'),
                 ('4', 'ingreso', 'acreedora'), ('5', 'costo', 'deudora'), ('6', 'gasto', 'deudora')) r(raiz, tipo, nat)
      on r.raiz = split_part(c.codigo, '.', 1)
  on conflict (empresa_id, codigo) do nothing;
  update cuentas_contables h set padre_id = p.id
    from cuentas_contables p
   where h.empresa_id = p_emp and p.empresa_id = p_emp and h.padre_id is null and h.nivel > 1
     and p.codigo = regexp_replace(h.codigo, '\.[0-9]+$', '');
end $$;

/** Subcuenta nueva con el siguiente código bajo p_padre (dos dígitos: 1.1.01.01, …). */
create function public._cuenta_hija(p_padre bigint, p_nombre text, p_clave text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare p cuentas_contables%rowtype; v_n int; v_id bigint;
begin
  select * into p from cuentas_contables where id = p_padre for update;
  if not found then raise exception 'La cuenta madre no existe'; end if;
  if p.nivel >= 6 then raise exception 'La cuenta % ya está en el último nivel', p.codigo; end if;
  select coalesce(max(split_part(codigo, '.', p.nivel + 1)::int), 0) + 1 into v_n
    from cuentas_contables where padre_id = p.id;
  insert into cuentas_contables (empresa_id, codigo, nombre, tipo, naturaleza, padre_id, nivel, clave_sistema)
  values (p.empresa_id, p.codigo || '.' || lpad(v_n::text, 2, '0'), btrim(p_nombre), p.tipo, p.naturaleza, p.id, p.nivel + 1, p_clave)
  returning id into v_id;
  return v_id;
end $$;

/** Cuenta del sistema por su clave (cxc, inventario, ventas…). */
create function public._cc(p_emp bigint, p_clave text) returns bigint
language plpgsql stable security definer set search_path = public as $$
declare v bigint;
begin
  select id into v from cuentas_contables where empresa_id = p_emp and clave_sistema = p_clave;
  if v is null then raise exception 'Falta la cuenta contable del sistema «%»: revise el catálogo', p_clave; end if;
  return v;
end $$;

/** Cuenta contable de una caja o banco (la crea si falta). */
create function public._cc_cuenta(p_cuenta bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare c cuentas%rowtype; v bigint;
begin
  select * into c from cuentas where id = p_cuenta;
  if not found then raise exception 'La cuenta de dinero no existe'; end if;
  if c.contable_id is not null then return c.contable_id; end if;
  v := _cuenta_hija(_cc(c.empresa_id, 'grupo_' || c.tipo), c.nombre);
  update cuentas set contable_id = v where id = c.id;
  return v;
end $$;

/** Cuenta de la categoría de gasto; una categoría nueva crea su cuenta bajo 6.2. */
create function public._cc_gasto(p_emp bigint, p_categoria text) returns bigint
language plpgsql security definer set search_path = public as $$
declare k text := 'gasto:' || coalesce(clave(p_categoria), 'OTROS'); v bigint;
begin
  if k = 'gasto:' || clave('Compras de mercancía') then return _cc(p_emp, 'cxp'); end if;   -- pago a proveedores
  select id into v from cuentas_contables where empresa_id = p_emp and clave_sistema = k;
  if v is null then v := _cuenta_hija(_cc(p_emp, 'grupo_gastos'), p_categoria, k); end if;
  return v;
end $$;

-- Cada caja o banco nuevo recibe su subcuenta; si cambia el nombre, la subcuenta también.
create function public._cuentas_contable() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform _catalogo_crear(new.empresa_id) where not exists (select 1 from cuentas_contables where empresa_id = new.empresa_id);
    new.contable_id := _cuenta_hija(_cc(new.empresa_id, 'grupo_' || new.tipo), new.nombre);
  elsif new.nombre is distinct from old.nombre and new.contable_id is not null then
    update cuentas_contables set nombre = btrim(new.nombre) where id = new.contable_id;
  end if;
  return new;
end $$;
create trigger cuentas_contable before insert or update of nombre on public.cuentas
  for each row execute function public._cuentas_contable();

-- Empresa nueva → su catálogo.
create function public._empresas_catalogo() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform _catalogo_crear(new.id); return null; end $$;
create trigger empresas_catalogo after insert on public.empresas
  for each row execute function public._empresas_catalogo();

-- ── 3. Libro diario ──────────────────────────────────────────────────────────
create table public.asientos (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null references public.empresas(id),
  numero        int not null,
  fecha         date not null,
  concepto      text not null check (btrim(concepto) <> ''),
  origen        text not null check (origen in ('manual', 'apertura', 'factura', 'cobro', 'nota_credito', 'devolucion',
                                                'gasto', 'transferencia', 'compra', 'ajuste')),
  origen_id     bigint,                                -- el documento (factura, cobro…) si es automático
  evento        text not null default 'registro' check (evento in ('registro', 'anulacion')),
  documento     text,                                  -- F-00012, R-00003…
  revierte_id   bigint references public.asientos(id), -- este asiento reversa a otro
  reversado_por bigint references public.asientos(id),
  creado_por    uuid default auth.uid(),
  creado_en     timestamptz not null default now(),
  unique (empresa_id, numero)
);
create unique index asientos_un_documento on public.asientos (empresa_id, origen, origen_id, evento) where origen_id is not null;
create index on public.asientos (empresa_id, fecha);

create table public.asiento_lineas (
  id         bigint generated always as identity primary key,
  asiento_id bigint not null references public.asientos(id),
  empresa_id bigint not null references public.empresas(id),
  cuenta_id  bigint not null references public.cuentas_contables(id),
  debe       numeric(14,2) not null default 0 check (debe >= 0),
  haber      numeric(14,2) not null default 0 check (haber >= 0),
  detalle    text,
  check ((debe > 0) <> (haber > 0))
);
create index on public.asiento_lineas (asiento_id);
create index on public.asiento_lineas (cuenta_id);

create function public._dia(p timestamptz) returns date
language sql stable as $$ select (p at time zone 'America/Santo_Domingo')::date $$;

/** Línea de asiento para _asentar. */
create function public._l(p_cuenta bigint, p_debe numeric, p_haber numeric, p_detalle text default null) returns jsonb
language sql immutable as $$
  select jsonb_build_object('c', p_cuenta, 'd', coalesce(p_debe, 0), 'h', coalesce(p_haber, 0), 'x', p_detalle)
$$;

/** Registra un asiento. Líneas: [{c: cuenta, d: debe, h: haber, x: detalle}]; las de cero se omiten y un monto
    negativo pasa al otro lado. Si no queda nada que asentar devuelve null. Debe cuadrar. Automático con fecha
    cerrada → primer día abierto; manual → error. */
create function public._asentar(
  p_emp bigint, p_fecha date, p_concepto text, p_origen text, p_origen_id bigint, p_evento text,
  p_documento text, p_lineas jsonb, p_auto boolean default true, p_revierte bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_fecha date := p_fecha; v_cierre date; v_d numeric; v_h numeric; v_mala text; v_lin jsonb;
begin
  -- Normaliza: cada línea a un solo lado, sin ceros, en el orden recibido.
  select coalesce(jsonb_agg(jsonb_build_object('c', c, 'd', greatest(m, 0), 'h', greatest(-m, 0), 'x', x) order by n), '[]')
    into v_lin
    from (select (j ->> 'c')::bigint as c, round(coalesce((j ->> 'd')::numeric, 0) - coalesce((j ->> 'h')::numeric, 0), 2) as m,
                 nullif(btrim(j ->> 'x'), '') as x, n
            from jsonb_array_elements(coalesce(p_lineas, '[]')) with ordinality as t(j, n)
           where jsonb_typeof(j) = 'object') l
   where m <> 0;
  select coalesce(sum(d), 0), coalesce(sum(h), 0) into v_d, v_h from jsonb_to_recordset(v_lin) as l(d numeric, h numeric);
  if v_d = 0 and v_h = 0 then return null; end if;
  if v_d <> v_h then
    raise exception 'El asiento no cuadra: débitos % y créditos % (diferencia %)', v_d, v_h, v_d - v_h;
  end if;
  if exists (select 1 from jsonb_to_recordset(v_lin) as l(c bigint)
              where l.c is null or not exists (select 1 from cuentas_contables c where c.id = l.c and c.empresa_id = p_emp)) then
    raise exception 'La cuenta contable no existe';
  end if;
  select c.codigo || ' ' || c.nombre into v_mala from jsonb_to_recordset(v_lin) as l(c bigint) join cuentas_contables c on c.id = l.c
   where exists (select 1 from cuentas_contables h where h.padre_id = c.id) limit 1;
  if v_mala is not null then raise exception 'La cuenta % tiene subcuentas: use una de ellas', v_mala; end if;
  if not p_auto then
    select c.codigo || ' ' || c.nombre into v_mala from jsonb_to_recordset(v_lin) as l(c bigint) join cuentas_contables c on c.id = l.c
     where not c.activa limit 1;
    if v_mala is not null then raise exception 'La cuenta % está inactiva', v_mala; end if;
  end if;

  select contabilidad_cerrada_hasta into v_cierre from empresas where id = p_emp;
  if v_cierre is not null and v_fecha <= v_cierre then
    if p_auto then v_fecha := v_cierre + 1;
    else raise exception 'La contabilidad está cerrada hasta el %: use una fecha posterior', to_char(v_cierre, 'DD/MM/YYYY');
    end if;
  end if;

  insert into asientos (empresa_id, numero, fecha, concepto, origen, origen_id, evento, documento, revierte_id)
  values (p_emp, _siguiente(p_emp, 'asiento'), v_fecha, left(btrim(p_concepto), 300), p_origen, p_origen_id,
          coalesce(p_evento, 'registro'), p_documento, p_revierte)
  returning id into v_id;
  insert into asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber, detalle)
  select v_id, p_emp, (j ->> 'c')::bigint, (j ->> 'd')::numeric, (j ->> 'h')::numeric, j ->> 'x'
    from jsonb_array_elements(v_lin) with ordinality as t(j, n) order by n;
  return v_id;
end $$;

/** Reverso del asiento de un documento anulado (una sola vez). */
create function public._revertir(p_emp bigint, p_origen text, p_id bigint, p_fecha date, p_concepto text) returns bigint
language plpgsql security definer set search_path = public as $$
declare a asientos%rowtype; v bigint;
begin
  select * into a from asientos where empresa_id = p_emp and origen = p_origen and origen_id = p_id and evento = 'registro';
  if not found or a.reversado_por is not null then return null; end if;
  v := _asentar(p_emp, p_fecha, p_concepto, p_origen, p_id, 'anulacion', a.documento,
                (select jsonb_agg(_l(cuenta_id, haber, debe, detalle) order by id) from asiento_lineas where asiento_id = a.id),
                true, a.id);
  update asientos set reversado_por = v where id = a.id;
  return v;
end $$;

create function public._existe_asiento(p_emp bigint, p_origen text, p_id bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from asientos where empresa_id = p_emp and origen = p_origen and origen_id = p_id and evento = 'registro')
$$;

-- ── 4. Asientos automáticos ──────────────────────────────────────────────────
/** Pone al día el asiento de un documento: lo registra si falta y lo reversa si se anuló. Idempotente. */
create function public._contabilizar(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  f facturas%rowtype; p pagos%rowtype; n notas_credito%rowtype; d devoluciones%rowtype; g gastos%rowtype;
  t transferencias%rowtype; e entradas%rowtype; a ajustes%rowtype;
  v_costo numeric; v_mas numeric; v_menos numeric; v_itbis numeric; v_reemb numeric; v_doc text; v_nom text;
begin
  if p_origen = 'factura' then
    select * into f from facturas where id = p_id;
    if not found then return; end if;
    v_doc := _doc('F', f.numero);
    if not f.anulada and not _existe_asiento(f.empresa_id, 'factura', f.id) then
      select coalesce(sum(l.cantidad * fc.costo), 0) into v_costo
        from factura_lineas l join factura_costos fc on fc.linea_id = l.id where l.factura_id = f.id and fc.costo is not null;
      v_nom := coalesce(f.cliente ->> 'nombre', 'cliente');
      perform _asentar(f.empresa_id, _dia(f.fecha),
        'Venta ' || v_doc || coalesce(' · ' || f.ncf, '') || ' · ' || v_nom, 'factura', f.id, 'registro', v_doc,
        jsonb_build_array(
          _l(_cc(f.empresa_id, 'cxc'), f.total, 0, v_nom),
          _l(_cc(f.empresa_id, 'ventas'), 0, f.total - coalesce(f.itbis, 0)),
          _l(_cc(f.empresa_id, 'itbis_ventas'), 0, coalesce(f.itbis, 0)),
          _l(_cc(f.empresa_id, 'costo_ventas'), v_costo, 0, 'Costo de lo vendido'),
          _l(_cc(f.empresa_id, 'inventario'), 0, v_costo, 'Salida de inventario')));
    elsif f.anulada then
      perform _revertir(f.empresa_id, 'factura', f.id, _dia(coalesce(f.anulada_en, now())), 'Anulación de la factura ' || v_doc);
    end if;

  elsif p_origen = 'cobro' then
    select * into p from pagos where id = p_id;
    if not found or p.tipo <> 'cobro' then return; end if;
    v_doc := _doc('R', p.numero);
    if not p.anulado and not _existe_asiento(p.empresa_id, 'cobro', p.id) then
      select nombre into v_nom from clientes where id = p.cliente_id;
      perform _asentar(p.empresa_id, _dia(p.fecha), 'Cobro ' || v_doc || ' · ' || v_nom, 'cobro', p.id, 'registro', v_doc,
        jsonb_build_array(_l(_cc_cuenta(p.cuenta_id), p.monto, 0, p.metodo || coalesce(' ' || p.referencia, '')),
                          _l(_cc(p.empresa_id, 'cxc'), 0, p.monto, v_nom)));
    elsif p.anulado then
      perform _revertir(p.empresa_id, 'cobro', p.id, _dia(coalesce(p.anulado_en, now())), 'Anulación del cobro ' || v_doc);
    end if;

  elsif p_origen = 'nota_credito' then
    select * into n from notas_credito where id = p_id;
    if not found then return; end if;
    v_doc := _doc('NC', n.numero);
    if not n.anulada and not _existe_asiento(n.empresa_id, 'nota_credito', n.id) then
      v_itbis := coalesce(n.itbis, 0);
      select coalesce(sum(reembolsado), 0) into v_reemb from pagos where nota_credito_id = n.id;
      select nombre into v_nom from clientes where id = n.cliente_id;
      perform _asentar(n.empresa_id, _dia(n.fecha), 'Nota de crédito ' || v_doc || coalesce(' · ' || n.ncf, '') || ' · ' || v_nom,
        'nota_credito', n.id, 'registro', v_doc,
        jsonb_build_array(
          _l(_cc(n.empresa_id, 'devoluciones_ventas'), n.monto - v_itbis, 0),
          _l(_cc(n.empresa_id, 'itbis_ventas'), v_itbis, 0, 'ITBIS de la devolución'),
          _l(_cc(n.empresa_id, 'cxc'), 0, n.monto, v_nom),
          _l(_cc(n.empresa_id, 'cxc'), v_reemb, 0, 'Reembolso al cliente'),
          case when v_reemb > 0 then _l(_cc_cuenta(n.reembolso_cuenta_id), 0, v_reemb, 'Reembolso ' || coalesce(n.reembolso_metodo, '')) end));
    elsif n.anulada then
      perform _revertir(n.empresa_id, 'nota_credito', n.id, _dia(coalesce(n.anulada_en, now())), 'Anulación de la nota de crédito ' || v_doc);
    end if;

  elsif p_origen = 'devolucion' then
    select * into d from devoluciones where id = p_id;
    if not found then return; end if;
    v_doc := _doc('D', d.numero);
    if not d.anulada and not _existe_asiento(d.empresa_id, 'devolucion', d.id) then
      select coalesce(sum(dl.cantidad * fc.costo), 0) into v_costo
        from devolucion_lineas dl join factura_costos fc on fc.linea_id = dl.factura_linea_id
       where dl.devolucion_id = d.id and dl.reingresa and fc.costo is not null;
      perform _asentar(d.empresa_id, _dia(d.fecha), 'Devolución ' || v_doc || ': mercancía que vuelve al inventario',
        'devolucion', d.id, 'registro', v_doc,
        jsonb_build_array(_l(_cc(d.empresa_id, 'inventario'), v_costo, 0), _l(_cc(d.empresa_id, 'costo_ventas'), 0, v_costo)));
    elsif d.anulada then
      perform _revertir(d.empresa_id, 'devolucion', d.id, _dia(coalesce(d.anulada_en, now())), 'Anulación de la devolución ' || v_doc);
    end if;

  elsif p_origen = 'gasto' then
    select * into g from gastos where id = p_id;
    if not found then return; end if;
    v_doc := _doc('G', g.numero);
    if not g.anulado and not _existe_asiento(g.empresa_id, 'gasto', g.id) then
      perform _asentar(g.empresa_id, g.fecha, 'Gasto ' || v_doc || ' · ' || g.categoria || ': ' || g.descripcion,
        'gasto', g.id, 'registro', v_doc,
        jsonb_build_array(_l(_cc_gasto(g.empresa_id, g.categoria), g.monto, 0, coalesce(g.beneficiario, g.descripcion)),
                          _l(_cc_cuenta(g.cuenta_id), 0, g.monto, g.metodo || coalesce(' · doc. ' || g.documento, ''))));
    elsif g.anulado then
      perform _revertir(g.empresa_id, 'gasto', g.id, _dia(coalesce(g.anulado_en, now())), 'Anulación del gasto ' || v_doc);
    end if;

  elsif p_origen = 'transferencia' then
    select * into t from transferencias where id = p_id;
    if not found or _existe_asiento(t.empresa_id, 'transferencia', t.id) then return; end if;
    v_doc := _doc('T', t.numero);
    perform _asentar(t.empresa_id, _dia(t.fecha), 'Transferencia ' || v_doc || coalesce(' · ' || t.notas, ''),
      'transferencia', t.id, 'registro', v_doc,
      jsonb_build_array(_l(_cc_cuenta(t.a_cuenta), t.monto, 0), _l(_cc_cuenta(t.de_cuenta), 0, t.monto)));

  elsif p_origen = 'compra' then
    select * into e from entradas where id = p_id;
    if not found then return; end if;
    v_doc := _doc('OC', e.numero);
    if e.estado = 'costeada' and not _existe_asiento(e.empresa_id, 'compra', e.id) then
      select coalesce(sum(l.cantidad * c.costo_unitario), 0) into v_costo
        from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = e.id;
      select nombre into v_nom from proveedores where id = e.proveedor_id;
      perform _asentar(e.empresa_id, _dia(coalesce(e.enviada_en, e.costeada_en, e.creado_en)),
        'Compra ' || v_doc || coalesce(' · ' || v_nom, '') || coalesce(' · doc. ' || e.documento, ''),
        'compra', e.id, 'registro', v_doc,
        jsonb_build_array(_l(_cc(e.empresa_id, 'inventario'), v_costo, 0, 'Entrada al inventario'),
                          _l(_cc(e.empresa_id, 'cxp'), 0, v_costo, coalesce(v_nom, 'Proveedor'))));
    elsif e.estado = 'anulada' then
      perform _revertir(e.empresa_id, 'compra', e.id, _dia(coalesce(e.anulada_en, now())), 'Anulación de la compra ' || v_doc);
    end if;

  elsif p_origen = 'ajuste' then
    select * into a from ajustes where id = p_id;
    if not found or _existe_asiento(a.empresa_id, 'ajuste', a.id) then return; end if;
    v_doc := _doc('A', a.numero);
    select coalesce(sum(l.cantidad * pc.costo) filter (where l.cantidad > 0), 0),
           coalesce(sum(-l.cantidad * pc.costo) filter (where l.cantidad < 0), 0)
      into v_mas, v_menos
      from ajuste_lineas l join piezas_costos pc on pc.pieza_id = l.pieza_id
     where l.ajuste_id = a.id and pc.costo is not null;
    perform _asentar(a.empresa_id, _dia(a.creado_en), 'Ajuste de inventario ' || v_doc || ' · ' || a.motivo,
      'ajuste', a.id, 'registro', v_doc,
      jsonb_build_array(_l(_cc(a.empresa_id, 'inventario'), v_mas, 0, 'Sobrante'),
                        _l(_cc(a.empresa_id, 'sobrantes'), 0, v_mas),
                        _l(_cc(a.empresa_id, 'mermas'), v_menos, 0),
                        _l(_cc(a.empresa_id, 'inventario'), 0, v_menos, 'Faltante')));
  end if;
end $$;

-- Al confirmar la transacción (cuando el documento ya tiene líneas, costos y pagos), se pone al día su asiento.
create function public._contab_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _contabilizar(tg_argv[0], new.id);
  return null;
end $$;
create constraint trigger contab_facturas after insert or update on public.facturas
  deferrable initially deferred for each row execute function public._contab_trg('factura');
create constraint trigger contab_pagos after insert or update on public.pagos
  deferrable initially deferred for each row execute function public._contab_trg('cobro');
create constraint trigger contab_notas after insert or update on public.notas_credito
  deferrable initially deferred for each row execute function public._contab_trg('nota_credito');
create constraint trigger contab_devoluciones after insert or update on public.devoluciones
  deferrable initially deferred for each row execute function public._contab_trg('devolucion');
create constraint trigger contab_gastos after insert or update on public.gastos
  deferrable initially deferred for each row execute function public._contab_trg('gasto');
create constraint trigger contab_transferencias after insert on public.transferencias
  deferrable initially deferred for each row execute function public._contab_trg('transferencia');
create constraint trigger contab_entradas after insert or update on public.entradas
  deferrable initially deferred for each row execute function public._contab_trg('compra');
create constraint trigger contab_ajustes after insert on public.ajustes
  deferrable initially deferred for each row execute function public._contab_trg('ajuste');

/** Pone al día los asientos de todos los documentos de una empresa (en orden de fecha). Devuelve cuántos creó. */
create function public._contabilizar_todo(p_emp bigint) returns int
language plpgsql security definer set search_path = public as $$
declare r record; v_antes int; v_despues int;
begin
  perform pg_advisory_xact_lock(hashtext('contabilizar'), p_emp::int);
  perform _catalogo_crear(p_emp);
  perform _cc_cuenta(id) from cuentas where empresa_id = p_emp and contable_id is null;
  select count(*) into v_antes from asientos where empresa_id = p_emp;
  for r in
    select 'compra' as o, id, coalesce(enviada_en, costeada_en, creado_en) as f from entradas where empresa_id = p_emp
    union all select 'ajuste', id, creado_en from ajustes where empresa_id = p_emp
    union all select 'factura', id, fecha from facturas where empresa_id = p_emp
    union all select 'cobro', id, fecha from pagos where empresa_id = p_emp and tipo = 'cobro'
    union all select 'devolucion', id, fecha from devoluciones where empresa_id = p_emp
    union all select 'nota_credito', id, fecha from notas_credito where empresa_id = p_emp
    union all select 'gasto', id, (fecha + time '12:00') at time zone 'America/Santo_Domingo' from gastos where empresa_id = p_emp
    union all select 'transferencia', id, fecha from transferencias where empresa_id = p_emp
    order by 3, 1, 2
  loop
    perform _contabilizar(r.o, r.id);
  end loop;
  select count(*) into v_despues from asientos where empresa_id = p_emp;
  return v_despues - v_antes;
end $$;

-- ── 5. Para la pantalla (permiso contabilidad) ───────────────────────────────
create function public._exigir_contabilidad() returns bigint
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := mi_empresa();
begin
  if v_emp is null or not tengo_permiso('contabilidad') then raise exception 'No tiene permiso para la contabilidad'; end if;
  return v_emp;
end $$;

/** Revisa que todos los documentos tengan su asiento (los crea si falta). */
create function public.contabilidad_revisar() returns int
language plpgsql security definer set search_path = public as $$
begin return _contabilizar_todo(_exigir_contabilidad()); end $$;

/** Asiento manual. Líneas: [{cuenta_id, debe, haber, detalle}]. p_apertura: asiento de saldos iniciales. */
create function public.asiento_registrar(p_fecha date, p_concepto text, p_lineas jsonb, p_apertura boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); v_id bigint;
begin
  if p_fecha is null then raise exception 'Escriba la fecha del asiento'; end if;
  if p_fecha > _hoy() then raise exception 'La fecha del asiento no puede ser futura'; end if;
  if nullif(btrim(p_concepto), '') is null then raise exception 'Escriba el concepto del asiento'; end if;
  if jsonb_typeof(p_lineas) is distinct from 'array' or jsonb_array_length(p_lineas) < 2 then
    raise exception 'El asiento necesita al menos dos líneas';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_lineas) x(debe numeric, haber numeric)
              where coalesce(x.debe, 0) < 0 or coalesce(x.haber, 0) < 0) then
    raise exception 'Los montos no pueden ser negativos';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_lineas) x(debe numeric, haber numeric)
              where coalesce(x.debe, 0) > 0 and coalesce(x.haber, 0) > 0) then
    raise exception 'Cada línea va al debe o al haber, no a los dos';
  end if;
  v_id := _asentar(v_emp, p_fecha, p_concepto, case when p_apertura then 'apertura' else 'manual' end, null, 'registro', null,
                   (select jsonb_agg(_l((x ->> 'cuenta_id')::bigint, (x ->> 'debe')::numeric, (x ->> 'haber')::numeric, x ->> 'detalle'))
                      from jsonb_array_elements(p_lineas) x),
                   false);
  if v_id is null then raise exception 'El asiento no tiene montos'; end if;
  return jsonb_build_object('id', v_id, 'numero', (select numero from asientos where id = v_id));
end $$;

/** Anula un asiento manual con un asiento de reverso de hoy (el original queda en el diario). */
create function public.asiento_anular(p_asiento bigint, p_motivo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); a asientos%rowtype; v bigint;
begin
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select * into a from asientos where id = p_asiento and empresa_id = v_emp for update;
  if not found then raise exception 'El asiento no existe'; end if;
  if a.origen not in ('manual', 'apertura') then
    raise exception 'Es un asiento automático de %: se anula anulando el documento', coalesce(a.documento, a.origen);
  end if;
  if a.revierte_id is not null then raise exception 'Es un asiento de reverso: no se anula'; end if;
  if a.reversado_por is not null then raise exception 'El asiento ya está anulado'; end if;
  v := _asentar(v_emp, _hoy(), 'Reverso del asiento ' || _doc('AS', a.numero) || ': ' || btrim(p_motivo), a.origen, null, 'anulacion', null,
                (select jsonb_agg(_l(cuenta_id, haber, debe, detalle) order by id) from asiento_lineas where asiento_id = a.id),
                false, a.id);
  update asientos set reversado_por = v where id = a.id;
  return jsonb_build_object('id', v, 'numero', (select numero from asientos where id = v));
end $$;

/** Subcuenta nueva. No bajo una cuenta que ya tiene movimientos ni bajo una cuenta del sistema. */
create function public.cuenta_contable_crear(p_padre bigint, p_nombre text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); p cuentas_contables%rowtype; v bigint;
begin
  if nullif(btrim(p_nombre), '') is null then raise exception 'Escriba el nombre de la cuenta'; end if;
  select * into p from cuentas_contables where id = p_padre and empresa_id = v_emp;
  if not found then raise exception 'La cuenta madre no existe'; end if;
  if not p.activa then raise exception 'La cuenta % está inactiva', p.codigo; end if;
  if p.clave_sistema is not null and p.clave_sistema not like 'grupo_%' then
    raise exception 'La cuenta % la usa el sistema en los asientos automáticos: no se divide en subcuentas', p.codigo;
  end if;
  if exists (select 1 from cuentas where contable_id = p.id) then
    raise exception 'La cuenta % es de una caja o banco: no se divide', p.codigo;
  end if;
  if exists (select 1 from asiento_lineas where cuenta_id = p.id) then
    raise exception 'La cuenta % ya tiene movimientos: cree la subcuenta en otra cuenta madre', p.codigo;
  end if;
  if exists (select 1 from cuentas_contables where padre_id = p.id and clave(nombre) = clave(p_nombre)) then
    raise exception 'Ya existe la cuenta «%» en %', btrim(p_nombre), p.codigo;
  end if;
  v := _cuenta_hija(p.id, p_nombre);
  return jsonb_build_object('id', v, 'codigo', (select codigo from cuentas_contables where id = v));
end $$;

/** Cambia el nombre o activa/desactiva una cuenta (las del sistema y las que tienen saldo no se desactivan). */
create function public.cuenta_contable_editar(p_id bigint, p_nombre text default null, p_activa boolean default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); c cuentas_contables%rowtype;
begin
  select * into c from cuentas_contables where id = p_id and empresa_id = v_emp for update;
  if not found then raise exception 'La cuenta no existe'; end if;
  if p_nombre is not null and nullif(btrim(p_nombre), '') is null then raise exception 'Escriba el nombre de la cuenta'; end if;
  if p_activa = false and c.activa then
    if c.clave_sistema is not null or exists (select 1 from cuentas where contable_id = c.id) then
      raise exception 'La cuenta % la usa el sistema: no se desactiva', c.codigo;
    end if;
    if c.nivel <= 2 then raise exception 'Las cuentas de los dos primeros niveles no se desactivan'; end if;
    if exists (select 1 from cuentas_contables h where h.empresa_id = v_emp and h.activa and h.codigo like c.codigo || '.%') then
      raise exception 'Desactive primero sus subcuentas';
    end if;
    if coalesce((select sum(debe - haber) from asiento_lineas where cuenta_id = c.id), 0) <> 0 then
      raise exception 'La cuenta % tiene saldo: no se desactiva', c.codigo;
    end if;
  end if;
  update cuentas_contables set nombre = coalesce(btrim(p_nombre), nombre), activa = coalesce(p_activa, activa) where id = c.id;
  if p_nombre is not null then
    update cuentas set nombre = btrim(p_nombre) where contable_id = c.id and nombre is distinct from btrim(p_nombre);
  end if;
end $$;

/** Cierra la contabilidad hasta una fecha (no entran asientos manuales con fecha anterior). Reabrir (fecha más
    vieja o null) solo el administrador. */
create function public.contabilidad_cerrar(p_hasta date) returns void
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); v_actual date;
begin
  select contabilidad_cerrada_hasta into v_actual from empresas where id = v_emp for update;
  if p_hasta >= _hoy() then raise exception 'Solo se cierran fechas pasadas'; end if;
  if (p_hasta is null or p_hasta < v_actual) and not es_admin() then
    raise exception 'Solo el administrador reabre un período cerrado';
  end if;
  update empresas set contabilidad_cerrada_hasta = p_hasta where id = v_emp;
end $$;

/** Estado: cierre, asientos y si hay documentos sin asiento. */
create function public.contabilidad_estado() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad();
begin
  return jsonb_build_object(
    'cerrada_hasta', (select contabilidad_cerrada_hasta from empresas where id = v_emp),
    'asientos', (select count(*) from asientos where empresa_id = v_emp),
    'primera_fecha', (select min(fecha) from asientos where empresa_id = v_emp),
    'cuentas', (select count(*) from cuentas_contables where empresa_id = v_emp));
end $$;

/** Balanza de comprobación: todas las cuentas (las madres suman a sus subcuentas). Saldo con el signo de su
    naturaleza (positivo = saldo normal). p_desde null = desde el principio. */
create function public.contabilidad_balanza(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); v_desde date := coalesce(p_desde, date '0001-01-01'); r jsonb;
begin
  if p_hasta is null or p_hasta < v_desde then raise exception 'Revise las fechas'; end if;
  with mov as (
    select l.cuenta_id,
           coalesce(sum(l.debe - l.haber) filter (where a.fecha < v_desde), 0) as ant,
           coalesce(sum(l.debe) filter (where a.fecha >= v_desde), 0) as d,
           coalesce(sum(l.haber) filter (where a.fecha >= v_desde), 0) as h
      from asiento_lineas l join asientos a on a.id = l.asiento_id
     where a.empresa_id = v_emp and a.fecha <= p_hasta
     group by l.cuenta_id),
  tot as (
    select c.id, coalesce(sum(m.ant), 0) as ant, coalesce(sum(m.d), 0) as d, coalesce(sum(m.h), 0) as h
      from cuentas_contables c
      left join cuentas_contables x on x.empresa_id = c.empresa_id and (x.id = c.id or x.codigo like c.codigo || '.%')
      left join mov m on m.cuenta_id = x.id
     where c.empresa_id = v_emp
     group by c.id)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'codigo', c.codigo, 'nombre', c.nombre, 'tipo', c.tipo, 'naturaleza', c.naturaleza,
           'nivel', c.nivel, 'padre_id', c.padre_id, 'activa', c.activa, 'sistema', c.clave_sistema is not null,
           'imputable', not exists (select 1 from cuentas_contables h where h.padre_id = c.id),
           'anterior', s.s * t.ant, 'debe', t.d, 'haber', t.h, 'saldo', s.s * (t.ant + t.d - t.h))
         order by _codigo_orden(c.codigo)), '[]')
    into r
    from cuentas_contables c join tot t on t.id = c.id
    cross join lateral (select case when c.naturaleza = 'deudora' then 1 else -1 end as s) s
   where c.empresa_id = v_emp;
  return r;
end $$;

/** Libro mayor de una cuenta (con sus subcuentas): saldo anterior y cada movimiento con saldo corrido. */
create function public.contabilidad_mayor(p_cuenta bigint, p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); c cuentas_contables%rowtype; v_s int; v_ant numeric; r jsonb;
begin
  select * into c from cuentas_contables where id = p_cuenta and empresa_id = v_emp;
  if not found then raise exception 'La cuenta no existe'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Revise las fechas'; end if;
  v_s := case when c.naturaleza = 'deudora' then 1 else -1 end;
  select v_s * coalesce(sum(l.debe - l.haber), 0) into v_ant
    from asiento_lineas l join asientos a on a.id = l.asiento_id join cuentas_contables x on x.id = l.cuenta_id
   where a.empresa_id = v_emp and a.fecha < p_desde and (x.id = c.id or x.codigo like c.codigo || '.%');
  select coalesce(jsonb_agg(m order by m.fecha, m.numero, m.linea), '[]') into r
    from (select a.id as asiento_id, a.numero, a.fecha, a.concepto, a.documento, a.origen, l.id as linea,
                 x.codigo, x.nombre as cuenta, l.detalle, l.debe, l.haber,
                 v_ant + v_s * sum(l.debe - l.haber) over (order by a.fecha, a.numero, l.id) as saldo
            from asiento_lineas l join asientos a on a.id = l.asiento_id join cuentas_contables x on x.id = l.cuenta_id
           where a.empresa_id = v_emp and a.fecha between p_desde and p_hasta
             and (x.id = c.id or x.codigo like c.codigo || '.%')) m;
  return jsonb_build_object('cuenta', jsonb_build_object('id', c.id, 'codigo', c.codigo, 'nombre', c.nombre, 'naturaleza', c.naturaleza),
                            'anterior', v_ant, 'movimientos', r);
end $$;

/** Cuadre: lo que dicen los módulos (cajas y bancos, inventario valorado al costo, cuentas por cobrar) contra la
    contabilidad. La diferencia es lo que falta asentar (saldos iniciales, existencia cargada desde Excel…). */
create function public.contabilidad_cuadre() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); r jsonb;
begin
  perform _cc_cuenta(id) from cuentas where empresa_id = v_emp and contable_id is null;
  with saldo as (
    select l.cuenta_id, sum(l.debe - l.haber) as s from asiento_lineas l where l.empresa_id = v_emp group by l.cuenta_id),
  filas as (
    select 1 as orden, c.contable_id as cuenta_id, cc.codigo, cc.nombre, case c.tipo when 'caja' then 'Saldo de la caja' when 'banco' then 'Saldo del banco' else 'Saldo de la cuenta' end as fuente,
           c.saldo_inicial + coalesce((select sum(m.monto) from vista_cuenta_movimientos m where m.cuenta_id = c.id), 0) as modulo
      from cuentas c join cuentas_contables cc on cc.id = c.contable_id where c.empresa_id = v_emp
    union all
    select 2, _cc(v_emp, 'inventario'), null, null, 'Existencia × costo',
           coalesce((select sum(p.existencia * pc.costo) from piezas p join piezas_costos pc on pc.pieza_id = p.id
                      where p.empresa_id = v_emp and pc.costo is not null and p.existencia > 0), 0)
    union all
    select 3, _cc(v_emp, 'cxc'), null, null, 'Saldo de clientes (menos lo que tienen a favor)',
           coalesce((select sum(x.saldo - x.a_favor) from vista_cxc x where x.empresa_id = v_emp), 0))
  select coalesce(jsonb_agg(jsonb_build_object(
           'cuenta_id', f.cuenta_id, 'codigo', cc.codigo, 'nombre', cc.nombre, 'fuente', f.fuente,
           'modulo', round(f.modulo, 2), 'contable', coalesce(s.s, 0), 'diferencia', round(f.modulo - coalesce(s.s, 0), 2))
         order by f.orden, _codigo_orden(cc.codigo)), '[]')
    into r
    from filas f join cuentas_contables cc on cc.id = f.cuenta_id left join saldo s on s.cuenta_id = f.cuenta_id;
  return r;
end $$;

-- ── 6. Vistas ────────────────────────────────────────────────────────────────
create view public.vista_asientos with (security_invoker = true) as
select a.*, u.nombre as creado_nombre, t.debe as total,
       r.numero as reversado_numero, o.numero as revierte_numero
from asientos a
left join usuarios u on u.user_id = a.creado_por
left join asientos r on r.id = a.reversado_por
left join asientos o on o.id = a.revierte_id
cross join lateral (select coalesce(sum(l.debe), 0) as debe from asiento_lineas l where l.asiento_id = a.id) t;

create view public.vista_asiento_lineas with (security_invoker = true) as
select l.*, c.codigo, c.nombre as cuenta, c.tipo
from asiento_lineas l join cuentas_contables c on c.id = l.cuenta_id;

-- ── 7. Catálogo y asientos de lo que ya existe ───────────────────────────────
do $$
declare e record;
begin
  for e in select id from empresas order by id loop
    perform _contabilizar_todo(e.id);
  end loop;
end $$;

-- ── 8. RLS ───────────────────────────────────────────────────────────────────
alter table public.cuentas_contables enable row level security;
alter table public.asientos          enable row level security;
alter table public.asiento_lineas    enable row level security;
create policy ccn_sel on public.cuentas_contables for select to authenticated using (empresa_id = mi_empresa());
create policy asi_sel on public.asientos          for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('contabilidad'));
create policy asl_sel on public.asiento_lineas    for select to authenticated
  using (empresa_id = mi_empresa() and tengo_permiso('contabilidad'));

-- ── 9. Privilegios ───────────────────────────────────────────────────────────
revoke all on public.cuentas_contables, public.asientos, public.asiento_lineas,
              public.vista_asientos, public.vista_asiento_lineas
  from anon, authenticated;
revoke all on function public._codigo_orden(text), public._catalogo_crear(bigint), public._cuenta_hija(bigint, text, text),
  public._cc(bigint, text), public._cc_cuenta(bigint), public._cc_gasto(bigint, text), public._cuentas_contable(),
  public._empresas_catalogo(), public._dia(timestamptz), public._l(bigint, numeric, numeric, text),
  public._asentar(bigint, date, text, text, bigint, text, text, jsonb, boolean, bigint),
  public._revertir(bigint, text, bigint, date, text), public._existe_asiento(bigint, text, bigint),
  public._contabilizar(text, bigint), public._contab_trg(), public._contabilizar_todo(bigint), public._exigir_contabilidad(),
  public.contabilidad_revisar(), public.asiento_registrar(date, text, jsonb, boolean), public.asiento_anular(bigint, text),
  public.cuenta_contable_crear(bigint, text), public.cuenta_contable_editar(bigint, text, boolean),
  public.contabilidad_cerrar(date), public.contabilidad_estado(), public.contabilidad_balanza(date, date),
  public.contabilidad_mayor(bigint, date, date), public.contabilidad_cuadre()
  from public, anon, authenticated;

grant select on public.cuentas_contables, public.asientos, public.asiento_lineas,
                public.vista_asientos, public.vista_asiento_lineas
  to authenticated;
grant usage on all sequences in schema public to authenticated;

grant execute on function public._codigo_orden(text),
  public.contabilidad_revisar(), public.asiento_registrar(date, text, jsonb, boolean), public.asiento_anular(bigint, text),
  public.cuenta_contable_crear(bigint, text), public.cuenta_contable_editar(bigint, text, boolean),
  public.contabilidad_cerrar(date), public.contabilidad_estado(), public.contabilidad_balanza(date, date),
  public.contabilidad_mayor(bigint, date, date), public.contabilidad_cuadre()
  to authenticated;
