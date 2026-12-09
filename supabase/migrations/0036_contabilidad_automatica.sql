-- ════════════════════════════════════════════════════════════════════════════
-- 0036 · Lo que faltaba asentar solo, y el cuadre que lo vigila
--   · Inventario inicial: toda carga con existencia (Excel o Expherto: kardex «inicial») queda
--     en la contabilidad al confirmar: Dr. Inventario / Cr. Saldos iniciales por distribuir, por
--     el valor existencia × costo de la pieza. Un asiento por carga (origen inventario_inicial).
--   · Caja chica: gasto (Dr. gasto de la categoría / Cr. caja chica), reposición (Dr. caja chica /
--     Cr. la caja o el banco de donde salió; sin indicar = la primera caja), corrección (asiento
--     por la diferencia) y anulación (reverso).
--   · contabilidad_cuadre: además de cajas/bancos, inventario y CxC, compara cada caja chica y
--     CxP. contabilidad_avisos: subcuentas de caja/banco que quedaron sin caja o banco y piezas
--     con existencia sin costo (el inventario las cuenta en cero).
--   · contabilidad_revisar: pone al día también el inventario inicial y la caja chica.
-- ════════════════════════════════════════════════════════════════════════════

alter table public.asientos drop constraint asientos_origen_check;
alter table public.asientos add constraint asientos_origen_check
  check (origen in ('manual', 'apertura', 'factura', 'cobro', 'nota_credito', 'devolucion',
                    'gasto', 'gasto_itbis', 'transferencia', 'compra', 'compra_itbis', 'ajuste', 'pago_proveedor',
                    'inventario_inicial', 'caja_chica', 'caja_chica_cambio'));

-- ── 1. Inventario inicial ────────────────────────────────────────────────────
/** Asienta lo cargado al kardex como «inicial» que todavía no está en la contabilidad.
    El asiento guarda en origen_id el último movimiento que cubre. Devuelve el asiento (o null). */
create function public._contabilizar_inicial(p_emp bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_desde bigint; v_hasta bigint; v_valor numeric; v_n int; v_sin int;
begin
  perform pg_advisory_xact_lock(hashtext('inventario_inicial'), p_emp::int);
  select coalesce(max(origen_id), 0) into v_desde from asientos where empresa_id = p_emp and origen = 'inventario_inicial';
  select max(m.id), round(sum(m.d_existencia * coalesce(pc.costo, 0)), 2),
         count(distinct m.pieza_id), count(distinct m.pieza_id) filter (where pc.costo is null)
    into v_hasta, v_valor, v_n, v_sin
    from movimientos m left join piezas_costos pc on pc.pieza_id = m.pieza_id
   where m.empresa_id = p_emp and m.tipo = 'inicial' and m.id > v_desde;
  if v_hasta is null or coalesce(v_valor, 0) = 0 then return null; end if;
  perform _catalogo_crear(p_emp);
  return _asentar(p_emp, (now() at time zone 'America/Santo_Domingo')::date,
    'Inventario inicial: carga de ' || v_n || ' pieza(s)'
      || case when v_sin > 0 then ' (' || v_sin || ' sin costo: van en cero)' else '' end,
    'inventario_inicial', v_hasta, 'registro', null,
    jsonb_build_array(_l(_cc(p_emp, 'inventario'), v_valor, 0, 'Existencia cargada × costo'),
                      _l(_cc(p_emp, 'saldos_iniciales'), 0, v_valor, 'Inventario inicial')));
end $$;

create function public._inicial_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform _contabilizar_inicial(new.empresa_id); return null; end $$;
create constraint trigger contab_inventario_inicial after insert on public.movimientos
  deferrable initially deferred for each row when (new.tipo = 'inicial')
  execute function public._inicial_trg();

-- ── 2. Caja chica ────────────────────────────────────────────────────────────
/** Subcuenta de la caja chica (Caja chica CC-00001 bajo Cajas), la misma que usa su apertura (0018). */
create function public._cc_caja_chica(p_caja bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare c cajas_chicas%rowtype; v_grupo bigint; v bigint; v_nom text;
begin
  select * into c from cajas_chicas where id = p_caja;
  v_grupo := _cc(c.empresa_id, 'grupo_caja');
  v_nom := 'Caja chica CC-' || lpad(c.numero::text, 5, '0');
  select id into v from cuentas_contables where padre_id = v_grupo and nombre = v_nom;
  if v is null then v := _cuenta_hija(v_grupo, v_nom); end if;
  return v;
end $$;

/** Líneas del asiento de un movimiento de caja chica (p_signo -1 = al revés, para corregir). */
create function public._caja_chica_lineas(p_caja bigint, p_tipo text, p_categoria text, p_monto numeric,
                                          p_cuenta bigint, p_detalle text, p_signo int default 1) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := (select empresa_id from cajas_chicas where id = p_caja); v_cc bigint := _cc_caja_chica(p_caja);
        v_m numeric := p_monto * p_signo; v_de bigint;
begin
  if p_tipo = 'egreso' then
    return jsonb_build_array(_l(_cc_gasto(v_emp, coalesce(nullif(btrim(p_categoria), ''), 'Gastos de caja chica')), v_m, 0, p_detalle),
                             _l(v_cc, 0, v_m, p_detalle));
  end if;
  v_de := coalesce(p_cuenta, (select id from cuentas where empresa_id = v_emp and tipo = 'caja' and activa order by id limit 1));
  if v_de is null then
    raise exception 'Para reponer la caja chica indique de qué caja o banco sale el dinero (créelo en Finanzas › Caja y bancos)';
  end if;
  return jsonb_build_array(_l(v_cc, v_m, 0, p_detalle), _l(_cc_cuenta(v_de), 0, v_m, p_detalle));
end $$;

/** Asiento del movimiento de caja chica (si falta). Idempotente. */
create function public._contabilizar_caja_chica(p_mov bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare m cajas_chicas_movimientos%rowtype; v_doc text;
begin
  select * into m from cajas_chicas_movimientos where id = p_mov;
  if not found or m.anulado or m.tipo not in ('egreso', 'reposicion') or _existe_asiento(m.empresa_id, 'caja_chica', m.id) then
    return null;
  end if;
  v_doc := 'CC-' || lpad((select numero from cajas_chicas where id = m.caja_id)::text, 5, '0');
  return _asentar(m.empresa_id, m.fecha,
    case m.tipo when 'egreso' then 'Caja chica ' || v_doc || ' · ' || coalesce(m.categoria || ': ', '') || m.descripcion
                else 'Reposición de caja chica ' || v_doc end,
    'caja_chica', m.id, 'registro', v_doc,
    _caja_chica_lineas(m.caja_id, m.tipo, m.categoria, m.monto, m.cuenta_id, m.descripcion));
end $$;

create function public._caja_chica_mov_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform _contabilizar_caja_chica(new.id); return null; end $$;
create constraint trigger contab_caja_chica after insert on public.cajas_chicas_movimientos
  deferrable initially deferred for each row execute function public._caja_chica_mov_trg();

/** Corrección (asiento por la diferencia: lo de antes al revés + lo nuevo) y anulación (reverso de todo). */
create function public._caja_chica_cambio_trg() returns trigger
language plpgsql security definer set search_path = public as $$
declare m cajas_chicas_movimientos%rowtype; v_doc text; r record; v_hoy date := (now() at time zone 'America/Santo_Domingo')::date;
begin
  select * into m from cajas_chicas_movimientos where id = new.movimiento_id;
  v_doc := 'CC-' || lpad((select numero from cajas_chicas where id = m.caja_id)::text, 5, '0');
  perform _contabilizar_caja_chica(m.id) where new.accion = 'editar';   -- por si el original no se había asentado
  if new.accion = 'editar' and _existe_asiento(m.empresa_id, 'caja_chica', m.id) then
    perform _asentar(m.empresa_id, v_hoy, 'Corrección de caja chica ' || v_doc || ': ' || new.motivo,
      'caja_chica_cambio', new.id, 'registro', v_doc,
      _caja_chica_lineas(m.caja_id, m.tipo, new.antes ->> 'categoria', (new.antes ->> 'monto')::numeric, m.cuenta_id, new.antes ->> 'descripcion', -1)
        || _caja_chica_lineas(m.caja_id, m.tipo, new.despues ->> 'categoria', (new.despues ->> 'monto')::numeric, m.cuenta_id, new.despues ->> 'descripcion'));
  elsif new.accion = 'anular' then
    perform _revertir(m.empresa_id, 'caja_chica', m.id, v_hoy, 'Anulación en caja chica ' || v_doc || ': ' || new.motivo);
    for r in select id from cajas_chicas_cambios where movimiento_id = m.id and accion = 'editar' order by id loop
      perform _revertir(m.empresa_id, 'caja_chica_cambio', r.id, v_hoy, 'Anulación en caja chica ' || v_doc || ' (corrección)');
    end loop;
  end if;
  return null;
end $$;
create trigger contab_caja_chica_cambio after insert on public.cajas_chicas_cambios
  for each row execute function public._caja_chica_cambio_trg();

-- ── 3. Cuadre y avisos ───────────────────────────────────────────────────────
/** Compara lo que dicen los módulos con la contabilidad. La diferencia es lo que falta asentar. */
create or replace function public.contabilidad_cuadre() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); r jsonb;
begin
  perform _cc_cuenta(id) from cuentas where empresa_id = v_emp and contable_id is null;
  perform _cc_caja_chica(id) from cajas_chicas where empresa_id = v_emp;
  with saldo as (
    select l.cuenta_id, sum(l.debe - l.haber) as s from asiento_lineas l where l.empresa_id = v_emp group by l.cuenta_id),
  filas as (
    select 1 as orden, c.contable_id as cuenta_id, case c.tipo when 'caja' then 'Saldo de la caja' when 'banco' then 'Saldo del banco' else 'Saldo de la cuenta' end as fuente,
           c.saldo_inicial + coalesce((select sum(m.monto) from vista_cuenta_movimientos m where m.cuenta_id = c.id), 0) as modulo
      from cuentas c where c.empresa_id = v_emp
    union all
    select 1, _cc_caja_chica(k.id), 'Saldo de la caja chica', _caja_chica_saldo(k.id)
      from cajas_chicas k where k.empresa_id = v_emp
    union all
    select 2, _cc(v_emp, 'inventario'), 'Existencia × costo',
           coalesce((select sum(p.existencia * pc.costo) from piezas p join piezas_costos pc on pc.pieza_id = p.id
                      where p.empresa_id = v_emp and pc.costo is not null and p.existencia > 0), 0)
    union all
    select 3, _cc(v_emp, 'cxc'), 'Saldo de clientes (menos lo que tienen a favor)',
           coalesce((select sum(x.saldo - x.a_favor) from vista_cxc x where x.empresa_id = v_emp), 0)
    union all
    select 4, _cc(v_emp, 'cxp'), 'Lo que se debe a proveedores (menos adelantos), en negativo por ser deuda',
           -coalesce((select sum(x.saldo - x.a_favor) from vista_cxp x where x.empresa_id = v_emp), 0))
  select coalesce(jsonb_agg(jsonb_build_object(
           'cuenta_id', f.cuenta_id, 'codigo', cc.codigo, 'nombre', cc.nombre, 'fuente', f.fuente,
           'modulo', round(f.modulo, 2), 'contable', coalesce(s.s, 0), 'diferencia', round(f.modulo - coalesce(s.s, 0), 2))
         order by f.orden, _codigo_orden(cc.codigo)), '[]')
    into r
    from filas f join cuentas_contables cc on cc.id = f.cuenta_id left join saldo s on s.cuenta_id = f.cuenta_id;
  return r;
end $$;

/** Cosas del catálogo que conviene revisar: [{tipo, texto, detalle}]. */
create function public.contabilidad_avisos() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); v jsonb := '[]'; r record;
begin
  -- Subcuenta de caja o banco que quedó sin su caja/banco (p. ej. después de reiniciar la empresa).
  for r in
    select cc.codigo, cc.nombre, coalesce((select sum(l.debe - l.haber) from asiento_lineas l where l.cuenta_id = cc.id), 0) as saldo
      from cuentas_contables cc
     where cc.empresa_id = v_emp and cc.padre_id in (_cc(v_emp, 'grupo_caja'), _cc(v_emp, 'grupo_banco'))
       and cc.activa
       and not exists (select 1 from cuentas c where c.contable_id = cc.id)
       and not exists (select 1 from cajas_chicas k where k.empresa_id = v_emp and 'Caja chica CC-' || lpad(k.numero::text, 5, '0') = cc.nombre)
       and not exists (select 1 from cuentas_contables h where h.padre_id = cc.id)
     order by _codigo_orden(cc.codigo)
  loop
    v := v || jsonb_build_array(jsonb_build_object('tipo', 'subcuenta',
      'texto', r.codigo || ' ' || r.nombre || ' no tiene caja ni banco en Finanzas',
      'detalle', 'Créela en Finanzas › Caja y bancos con el mismo nombre (usa esta subcuenta) o desactive la subcuenta'
                 || case when r.saldo <> 0 then '. Tiene saldo ' || to_char(r.saldo, 'FM999,999,999,990.00') else '' end));
  end loop;
  -- Piezas con existencia y sin costo: el inventario contable las cuenta en cero.
  select count(*) as n, coalesce(sum(p.existencia), 0) as u into r
    from piezas p left join piezas_costos pc on pc.pieza_id = p.id
   where p.empresa_id = v_emp and p.existencia > 0 and pc.costo is null;
  if r.n > 0 then
    v := v || jsonb_build_array(jsonb_build_object('tipo', 'sin_costo',
      'texto', r.n || ' pieza(s) con existencia (' || r.u || ' unidades) no tienen costo',
      'detalle', 'El inventario de la contabilidad las cuenta en cero hasta que tengan costo (ficha › Costo y margen o una compra)'));
  end if;
  return v;
end $$;

/** Revisa que todo tenga su asiento (documentos, inventario inicial, caja chica) y crea lo que falte. */
create or replace function public.contabilidad_revisar() returns int
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := _exigir_contabilidad(); v_antes int; r record;
begin
  select count(*) into v_antes from asientos where empresa_id = v_emp;
  perform _contabilizar_todo(v_emp);
  perform _contabilizar_inicial(v_emp);
  for r in select id from cajas_chicas_movimientos where empresa_id = v_emp and not anulado order by fecha, id loop
    perform _contabilizar_caja_chica(r.id);
  end loop;
  return (select count(*) from asientos where empresa_id = v_emp) - v_antes;
end $$;

-- ── 4. Poner al día lo que ya existe ─────────────────────────────────────────
do $$
declare e record; r record;
begin
  for e in select id from empresas order by id loop
    perform _contabilizar_inicial(e.id);
    for r in select id from cajas_chicas_movimientos where empresa_id = e.id and not anulado order by fecha, id loop
      begin
        perform _contabilizar_caja_chica(r.id);
      exception when others then
        raise notice 'Caja chica, movimiento %: %', r.id, sqlerrm;   -- queda en el cuadre para revisarlo
      end;
    end loop;
  end loop;
end $$;

-- ── Privilegios ──────────────────────────────────────────────────────────────
revoke all on function public._contabilizar_inicial(bigint), public._inicial_trg(), public._cc_caja_chica(bigint),
                       public._caja_chica_lineas(bigint, text, text, numeric, bigint, text, int),
                       public._contabilizar_caja_chica(bigint), public._caja_chica_mov_trg(), public._caja_chica_cambio_trg()
  from public, anon, authenticated;
revoke all on function public.contabilidad_avisos() from public, anon;
grant execute on function public.contabilidad_avisos(), public.contabilidad_cuadre(), public.contabilidad_revisar() to authenticated;
