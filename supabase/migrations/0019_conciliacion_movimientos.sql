-- ════════════════════════════════════════════════════════════════════════════
-- 0019 · Conciliación bancaria con los movimientos reales de la cuenta
--
--   - Los movimientos salen de vista_cuenta_movimientos (cobros, gastos, transferencias, reembolsos y ahora
--     pagos a proveedores): lo mismo que da el saldo de la cuenta.
--   - Saldo según sistema = saldo inicial + movimientos HASTA la fecha final (no el de hoy).
--   - Cada línea lleva descripción y monto con signo (entra +, sale −).
--   - Volver a iniciar la misma cuenta y fecha final reutiliza la conciliación abierta: actualiza saldos,
--     agrega lo nuevo y conserva lo ya marcado.
-- ════════════════════════════════════════════════════════════════════════════

-- Pagos a proveedores también sacan dinero de la cuenta.
create or replace view public.vista_cuenta_movimientos with (security_invoker = true) as
select p.cuenta_id, p.empresa_id, p.fecha, 'cobro'::text as tipo, p.id as doc_id, p.numero,
       'Cobro de ' || cl.nombre as descripcion, p.monto
  from pagos p join clientes cl on cl.id = p.cliente_id where not p.anulado and p.tipo = 'cobro'
union all
select g.cuenta_id, g.empresa_id, (g.fecha + time '12:00') at time zone 'America/Santo_Domingo', 'gasto', g.id, g.numero, g.categoria || ': ' || g.descripcion, -g.monto
  from gastos g where not g.anulado
union all
select t.de_cuenta, t.empresa_id, t.fecha, 'transferencia', t.id, t.numero, 'Transferencia a ' || c.nombre, -t.monto
  from transferencias t join cuentas c on c.id = t.a_cuenta
union all
select t.a_cuenta, t.empresa_id, t.fecha, 'transferencia', t.id, t.numero, 'Transferencia desde ' || c.nombre, t.monto
  from transferencias t join cuentas c on c.id = t.de_cuenta
union all
select n.reembolso_cuenta_id, n.empresa_id, n.fecha, 'reembolso', n.id, n.numero,
       'Devolución de dinero a ' || cl.nombre || ' (nota de crédito)', -p.reembolsado
  from notas_credito n join pagos p on p.nota_credito_id = n.id join clientes cl on cl.id = n.cliente_id
 where not n.anulada and p.reembolsado > 0 and n.reembolso_cuenta_id is not null
union all
select pp.cuenta_id, pp.empresa_id, pp.fecha, 'pago_proveedor', pp.id, pp.numero, 'Pago a ' || pr.nombre, -pp.monto
  from pagos_proveedores pp join proveedores pr on pr.id = pp.proveedor_id where not pp.anulado;

alter table public.conciliaciones_items drop constraint if exists conciliaciones_items_documento_tipo_check;
alter table public.conciliaciones_items add constraint conciliaciones_items_documento_tipo_check
  check (documento_tipo in ('cobro', 'gasto', 'transferencia', 'reembolso', 'pago_proveedor', 'otro'));
alter table public.conciliaciones_items add column if not exists descripcion text;
alter table public.conciliaciones_items add column if not exists doc_id bigint;

create or replace function public.conciliacion_iniciar(p_cuenta bigint, p_desde date, p_hasta date, p_saldo_banco numeric)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_id bigint; v_saldo numeric; c cuentas%rowtype; cb conciliaciones_bancarias%rowtype;
  v_items int;
begin
  if v_emp is null or not tengo_permiso('finanzas') then
    raise exception 'No tiene permiso para hacer conciliaciones';
  end if;
  select * into c from cuentas where id = p_cuenta and empresa_id = v_emp;
  if not found then raise exception 'La cuenta no existe'; end if;
  if p_desde is null or p_hasta is null then raise exception 'Indique el período a conciliar'; end if;
  if p_hasta < p_desde then raise exception 'Las fechas están invertidas'; end if;
  if p_saldo_banco is null then raise exception 'Escriba el saldo según el banco'; end if;

  -- Saldo según sistema al cierre del período.
  v_saldo := c.saldo_inicial + coalesce((
    select sum(m.monto) from vista_cuenta_movimientos m
     where m.cuenta_id = c.id and m.empresa_id = v_emp
       and (m.fecha at time zone 'America/Santo_Domingo')::date <= p_hasta), 0);

  select * into cb from conciliaciones_bancarias
   where empresa_id = v_emp and cuenta_id = c.id and periodo_hasta = p_hasta for update;
  if found then
    if cb.estado = 'cerrada' then
      raise exception 'Ya hay una conciliación cerrada de esta cuenta hasta el %', to_char(p_hasta, 'DD/MM/YYYY');
    end if;
    v_id := cb.id;
    update conciliaciones_bancarias set periodo_desde = p_desde, saldo_sistema = v_saldo, saldo_banco = round(p_saldo_banco, 2)
     where id = v_id;
    -- Fuera lo que ya no está en el período (anulado o con otra fecha); lo marcado que sigue, se conserva.
    delete from conciliaciones_items i
     where i.conciliacion_id = v_id and i.doc_id is not null
       and not exists (select 1 from vista_cuenta_movimientos m
                        where m.cuenta_id = c.id and m.empresa_id = v_emp and m.tipo = i.documento_tipo and m.doc_id = i.doc_id
                          and (m.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta);
  else
    insert into conciliaciones_bancarias (empresa_id, cuenta_id, periodo_desde, periodo_hasta, saldo_sistema, saldo_banco)
    values (v_emp, c.id, p_desde, p_hasta, v_saldo, round(p_saldo_banco, 2))
    returning id into v_id;
  end if;

  insert into conciliaciones_items (conciliacion_id, documento_tipo, doc_id, documento_numero, descripcion, monto, fecha)
  select v_id, m.tipo, m.doc_id,
         case m.tipo when 'cobro' then 'R-' when 'gasto' then 'G-' when 'transferencia' then 'T-'
                     when 'reembolso' then 'NC-' when 'pago_proveedor' then 'P-' else '' end || lpad(m.numero::text, 5, '0'),
         m.descripcion, m.monto, (m.fecha at time zone 'America/Santo_Domingo')::date
    from vista_cuenta_movimientos m
   where m.cuenta_id = c.id and m.empresa_id = v_emp
     and (m.fecha at time zone 'America/Santo_Domingo')::date between p_desde and p_hasta
     and not exists (select 1 from conciliaciones_items i where i.conciliacion_id = v_id and i.documento_tipo = m.tipo and i.doc_id = m.doc_id)
   order by m.fecha;

  select count(*) into v_items from conciliaciones_items where conciliacion_id = v_id;
  return jsonb_build_object('id', v_id, 'saldo_sistema', v_saldo, 'saldo_banco', round(p_saldo_banco, 2),
                            'diferencia', round(p_saldo_banco - v_saldo, 2), 'movimientos', v_items);
end $$;

/** Marca una línea (aclarado / pendiente / en tránsito) de una conciliación abierta de mi empresa. */
create or replace function public.conciliacion_marcar_aclarado(p_item bigint, p_estado text default 'aclarado') returns void
language plpgsql security definer set search_path = public as $$
declare v_estado text;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para actualizar conciliaciones'; end if;
  if p_estado not in ('aclarado', 'pendiente', 'en_transito') then
    raise exception 'Estado inválido (aclarado, pendiente, en_transito)';
  end if;
  select cb.estado into v_estado from conciliaciones_items i join conciliaciones_bancarias cb on cb.id = i.conciliacion_id
   where i.id = p_item and cb.empresa_id = mi_empresa();
  if not found then raise exception 'El movimiento de la conciliación no existe'; end if;
  if v_estado <> 'abierta' then raise exception 'La conciliación ya está cerrada'; end if;
  update conciliaciones_items set estado = p_estado,
         aclarado_en = case when p_estado = 'pendiente' then null else now() end,
         aclarado_por = case when p_estado = 'pendiente' then null else auth.uid() end
   where id = p_item;
end $$;

-- La web solo lee las conciliaciones; los cambios van por las rpc.
revoke insert, update, delete on public.conciliaciones_bancarias, public.conciliaciones_items from anon, authenticated;
grant select on public.vista_cuenta_movimientos to authenticated;
