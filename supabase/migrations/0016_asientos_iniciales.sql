-- ════════════════════════════════════════════════════════════════════════════
-- 0016 · Asientos iniciales para bancos y caja chica
--
-- Propósito:
--   Registrar en la contabilidad los saldos iniciales de bancos y cajas.
--   Cuando un banco se crea con saldo_inicial (tabla cuentas), genera:
--     Dr. Banco / Cr. Saldos iniciales por distribuir
--   Cuando se abre caja chica, genera:
--     Dr. Caja chica / Cr. Saldos iniciales por distribuir
--
-- ════════════════════════════════════════════════════════════════════════════

-- Para cada banco con saldo_inicial > 0 y sin asiento de apertura, crear asiento
do $$
declare
  v_emp record;
  v_cuenta record;
  v_saldos_id bigint;
  v_numero int;
  v_id bigint;
begin
  for v_emp in select id from public.empresas loop
    -- Buscar la cuenta de "Saldos iniciales por distribuir"
    select id into v_saldos_id
    from public.cuentas_contables
    where empresa_id = v_emp.id and clave_sistema = 'saldos_iniciales';

    if v_saldos_id is not null then
      -- Para cada banco con saldo_inicial > 0
      for v_cuenta in
        select c.id, c.contable_id, c.saldo_inicial
          from public.cuentas c
         where c.empresa_id = v_emp.id
           and c.tipo = 'banco'
           and c.saldo_inicial > 0
           and c.contable_id is not null
      loop
        -- Verificar si ya existe un asiento de apertura para esta cuenta
        if not exists (
          select 1 from public.asientos a
           join public.asiento_lineas l on l.asiento_id = a.id
           where a.empresa_id = v_emp.id
             and a.origen = 'apertura'
             and l.cuenta_id = v_cuenta.contable_id
        ) then
          -- Crear asiento de apertura
          v_numero := public._siguiente(v_emp.id, 'asiento');
          insert into public.asientos (empresa_id, numero, fecha, origen, concepto, total)
          values (v_emp.id, v_numero, (now() at time zone 'America/Santo_Domingo')::date, 'apertura',
                  'Apertura: saldo inicial banco', v_cuenta.saldo_inicial)
          returning id into v_id;

          -- Dr. Banco
          insert into public.asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
          values (v_id, v_emp.id, v_cuenta.contable_id, v_cuenta.saldo_inicial, 0);

          -- Cr. Saldos iniciales
          insert into public.asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
          values (v_id, v_emp.id, v_saldos_id, 0, v_cuenta.saldo_inicial);

          raise notice 'Creado asiento de apertura para banco % (empresa %): AS-% con %',
                       v_cuenta.id, v_emp.id, v_numero, v_cuenta.saldo_inicial;
        end if;
      end loop;
    end if;
  end loop;
end $$;

-- Modificar caja_chica_abrir para generar asiento inicial
create or replace function public.caja_chica_abrir(p_monto_inicial numeric, p_responsable uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa(); v_num int; v_id bigint;
  v_saldos_id bigint; v_caja_contable bigint; v_asiento_id bigint; v_asiento_num int;
begin
  if v_emp is null or not tengo_permiso('finanzas') then
    raise exception 'No tiene permiso para abrir caja chica';
  end if;
  if p_monto_inicial is null or p_monto_inicial <= 0 then
    raise exception 'El monto inicial debe ser mayor que cero';
  end if;
  if p_responsable is null then p_responsable := auth.uid(); end if;
  if not exists (select 1 from auth.users where id = p_responsable) then
    raise exception 'El responsable no existe';
  end if;

  v_num := _siguiente(v_emp, 'caja_chica');
  insert into cajas_chicas (empresa_id, numero, monto_inicial, responsable_id)
  values (v_emp, v_num, round(p_monto_inicial, 2), p_responsable)
  returning id into v_id;

  -- Generar asiento de apertura en contabilidad
  -- Buscar la cuenta de "Saldos iniciales por distribuir"
  select id into v_saldos_id
  from cuentas_contables
  where empresa_id = v_emp and clave_sistema = 'saldos_iniciales';

  if v_saldos_id is not null then
    -- Buscar o crear subcuenta para esta caja chica bajo "Cajas" (1.1.01.01)
    -- Primero, obtener el grupo de cajas
    select id into v_caja_contable
    from cuentas_contables
    where empresa_id = v_emp and clave_sistema = 'grupo_caja';

    if v_caja_contable is not null then
      -- Crear subcuenta para esta caja chica (CC-00001, etc.)
      v_caja_contable := _cuenta_hija(v_caja_contable, 'Caja chica CC-' || lpad(v_num::text, 5, '0'));

      -- Crear asiento de apertura
      v_asiento_num := _siguiente(v_emp, 'asiento');
      insert into asientos (empresa_id, numero, fecha, origen, concepto, total)
      values (v_emp, v_asiento_num, (now() at time zone 'America/Santo_Domingo')::date, 'apertura',
              'Apertura: caja chica CC-' || lpad(v_num::text, 5, '0'), p_monto_inicial)
      returning id into v_asiento_id;

      -- Dr. Caja chica
      insert into asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
      values (v_asiento_id, v_emp, v_caja_contable, p_monto_inicial, 0);

      -- Cr. Saldos iniciales
      insert into asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
      values (v_asiento_id, v_emp, v_saldos_id, 0, p_monto_inicial);
    end if;
  end if;

  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;
