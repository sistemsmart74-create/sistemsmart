-- Script para verificar/crear el banco BHD en Supabase
-- Ejecutar en la consola SQL de Supabase con service_role

-- Verificar si existe el banco BHD
select 'Bancos existentes:' as estado;
select id, empresa_id, nombre, tipo, saldo_inicial, activa, contable_id from public.cuentas where tipo = 'banco' order by nombre;

-- Si no existe BHD, crear con el siguiente INSERT (descomentar):
-- insert into public.cuentas (empresa_id, nombre, tipo, saldo_inicial, activa)
-- select e.id, 'BHD', 'banco', 10000.00, true
-- from public.empresas e
-- where e.slug = (select current_setting('request.jwt.claims.sub', true))
-- on conflict do nothing;

-- Verificar catálogo de cuentas - grupo Bancos
select 'Catálogo - Bancos:' as estado;
select id, empresa_id, codigo, nombre, clave_sistema, padre_id from public.cuentas_contables
where clave_sistema = 'grupo_banco' or codigo like '1.1.01.02%'
order by codigo;

-- Si los bancos no tienen subcuentas contables, ejecutar:
-- select public._cuenta_hija(cc.id, c.nombre)
-- from public.cuentas c
-- join public.cuentas_contables cc on cc.empresa_id = c.empresa_id
--   and cc.clave_sistema = 'grupo_banco'
-- where c.tipo = 'banco' and c.contable_id is null
-- and cc.empresa_id = c.empresa_id;
