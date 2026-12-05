-- ════════════════════════════════════════════════════════════════════════════
-- 0017 · Generar asientos iniciales faltantes
--
-- Propósito:
--   Ejecutar nuevamente el DO block de generación de asientos iniciales
--   para cualquier banco/caja creado DESPUÉS de que se aplicó 0016.
--   Esto asegura que todos los bancos/cajas con saldo_inicial > 0
--   tengan su asiento de apertura en contabilidad.
--
-- ════════════════════════════════════════════════════════════════════════════

do $$
declare
  v_emp record;
  v_cuenta record;
  v_saldos_id bigint;
  v_numero int;
  v_id bigint;
  v_count int := 0;
begin
  for v_emp in select id from public.empresas loop
    select id into v_saldos_id
    from public.cuentas_contables
    where empresa_id = v_emp.id and clave_sistema = 'saldos_iniciales';

    if v_saldos_id is not null then
      for v_cuenta in
        select c.id, c.nombre, c.tipo, c.contable_id, c.saldo_inicial
          from public.cuentas c
         where c.empresa_id = v_emp.id
           and c.tipo in ('banco', 'caja')
           and c.saldo_inicial > 0
           and c.contable_id is not null
      loop
        if not exists (
          select 1 from public.asientos a
           join public.asiento_lineas l on l.asiento_id = a.id
           where a.empresa_id = v_emp.id
             and a.origen = 'apertura'
             and l.cuenta_id = v_cuenta.contable_id
             and l.debe = v_cuenta.saldo_inicial
        ) then
          v_numero := public._siguiente(v_emp.id, 'asiento');
          insert into public.asientos (empresa_id, numero, fecha, origen, concepto)
          values (v_emp.id, v_numero, (now() at time zone 'America/Santo_Domingo')::date, 'apertura',
                  'Apertura: saldo inicial ' || v_cuenta.tipo)
          returning id into v_id;

          insert into public.asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
          values (v_id, v_emp.id, v_cuenta.contable_id, v_cuenta.saldo_inicial, 0);

          insert into public.asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
          values (v_id, v_emp.id, v_saldos_id, 0, v_cuenta.saldo_inicial);

          v_count := v_count + 1;
          raise notice 'Asiento de apertura creado para % % (empresa %): AS-% con %',
                       v_cuenta.tipo, v_cuenta.nombre, v_emp.id, v_numero, v_cuenta.saldo_inicial;
        end if;
      end loop;
    end if;
  end loop;

  if v_count > 0 then
    raise notice 'Total asientos de apertura generados: %', v_count;
  else
    raise notice 'No hay bancos/cajas sin asiento de apertura';
  end if;
end $$;

-- ════════════════════════════════════════════════════════════════════════════
-- RPC para crear cuentas (caja/banco) CON asiento de apertura automático
-- ════════════════════════════════════════════════════════════════════════════

create or replace function public.cuenta_crear(p_nombre text, p_tipo text, p_numero text default null, p_saldo_inicial numeric default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa();
  v_cuenta_id bigint;
  v_contable_id bigint;
  v_saldos_id bigint;
  v_numero_asiento int;
  v_asiento_id bigint;
begin
  if v_emp is null or not tengo_permiso('finanzas') then
    raise exception 'No tiene permiso para crear cuentas';
  end if;

  if btrim(coalesce(p_nombre, '')) = '' then
    raise exception 'El nombre de la cuenta es obligatorio';
  end if;

  if p_tipo is null or p_tipo not in ('caja', 'banco', 'otro') then
    raise exception 'El tipo debe ser «caja», «banco» u «otro»';
  end if;

  p_saldo_inicial := coalesce(p_saldo_inicial, 0);
  if p_saldo_inicial < 0 then
    raise exception 'El saldo inicial no puede ser negativo';
  end if;

  -- Crear la cuenta
  insert into public.cuentas (empresa_id, nombre, tipo, numero, saldo_inicial)
  values (v_emp, btrim(p_nombre), p_tipo, btrim(nullif(p_numero, '')), round(p_saldo_inicial, 2))
  returning id, contable_id into v_cuenta_id, v_contable_id;

  -- Si tiene saldo_inicial > 0, generar asiento de apertura
  if p_saldo_inicial > 0 and v_contable_id is not null then
    select id into v_saldos_id
    from public.cuentas_contables
    where empresa_id = v_emp and clave_sistema = 'saldos_iniciales';

    if v_saldos_id is not null then
      -- Crear asiento de apertura
      v_numero_asiento := public._siguiente(v_emp, 'asiento');
      insert into public.asientos (empresa_id, numero, fecha, origen, concepto)
      values (v_emp, v_numero_asiento, (now() at time zone 'America/Santo_Domingo')::date, 'apertura',
              'Apertura: saldo inicial ' || p_tipo)
      returning id into v_asiento_id;

      -- Dr. Banco/Caja
      insert into public.asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
      values (v_asiento_id, v_emp, v_contable_id, p_saldo_inicial, 0);

      -- Cr. Saldos iniciales
      insert into public.asiento_lineas (asiento_id, empresa_id, cuenta_id, debe, haber)
      values (v_asiento_id, v_emp, v_saldos_id, 0, p_saldo_inicial);

      raise notice 'Cuenta % % creada con asiento de apertura AS-%',
                   p_tipo, p_nombre, v_numero_asiento;
    end if;
  end if;

  return jsonb_build_object('id', v_cuenta_id, 'nombre', p_nombre, 'tipo', p_tipo, 'saldo_inicial', p_saldo_inicial);
end $$;

grant execute on function public.cuenta_crear to authenticated;
