-- ════════════════════════════════════════════════════════════════════════════
-- 0015 · Verificación y corrección de cuentas bancarias
--
-- Propósito:
--   Asegurar que todas las cuentas bancarias (tipo='banco') tengan su subcuenta
--   contable vinculada bajo el grupo 1.1.01.02 (Bancos). Si falta, se crea.
--   Si el banco BHD no existe, se crea con saldo inicial de 10,000.00 RD$.
--
-- ════════════════════════════════════════════════════════════════════════════

-- Para cada empresa, crear BHD si no existe y saldo está en 0 o no hay bancos
do $$
declare
  v_emp record;
  v_cuenta_id bigint;
begin
  for v_emp in select id, slug from public.empresas loop
    -- Verificar si existe BHD
    if not exists (select 1 from public.cuentas
                   where empresa_id = v_emp.id and tipo = 'banco' and
                         (nombre ilike 'BHD%' or nombre = 'BHD')) then
      -- Crear BHD con saldo inicial de 10,000
      insert into public.cuentas (empresa_id, nombre, tipo, saldo_inicial, activa)
      values (v_emp.id, 'BHD', 'banco', 10000.00, true)
      on conflict do nothing;

      raise notice 'Creado banco BHD para empresa %', v_emp.slug;
    end if;
  end loop;
end $$;

-- Para cada cuenta bancaria sin subcuenta contable, vincularla
do $$
declare
  v_cuenta record;
  v_grupo_id bigint;
  v_contable_id bigint;
begin
  for v_cuenta in select c.id, c.empresa_id, c.nombre, c.tipo
                   from public.cuentas c
                   where c.tipo = 'banco' and c.contable_id is null
  loop
    -- Obtener el grupo_banco para esta empresa
    select id into v_grupo_id
    from public.cuentas_contables
    where empresa_id = v_cuenta.empresa_id and clave_sistema = 'grupo_banco';

    if v_grupo_id is not null then
      -- Crear subcuenta contable bajo el grupo
      v_contable_id := public._cuenta_hija(v_grupo_id, v_cuenta.nombre);

      -- Vincular subcuenta a la cuenta
      update public.cuentas
      set contable_id = v_contable_id
      where id = v_cuenta.id;

      raise notice 'Vinculada subcuenta contable % para banco % (empresa %)',
                   v_contable_id, v_cuenta.nombre, v_cuenta.empresa_id;
    else
      raise warning 'No se encontró grupo_banco para empresa %', v_cuenta.empresa_id;
    end if;
  end loop;
end $$;
