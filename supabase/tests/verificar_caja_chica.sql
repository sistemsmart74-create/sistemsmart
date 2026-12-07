-- ════════════════════════════════════════════════════════════════════════════
-- Caja chica como fondo fijo (0018). Transacción + ROLLBACK.
-- ════════════════════════════════════════════════════════════════════════════
create schema prueba;
create table prueba.r (n int, ok boolean, prueba text, detalle text);
create table prueba.v (k text primary key, id bigint);
grant usage on schema prueba to authenticated;
grant all on all tables in schema prueba to authenticated;
create function prueba.ok(c boolean, m text, d text default null) returns void language sql as $$
  insert into prueba.r select coalesce(max(n), 0) + 1, coalesce(c, false), m, d from prueba.r
$$;
create function prueba.falla(p_sql text, p_frag text, m text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
    perform prueba.ok(false, m, 'no dio error');
  exception when others then
    perform prueba.ok(sqlerrm ilike '%' || p_frag || '%', m, sqlerrm);
  end;
end $$;
create function prueba.id(p_k text) returns bigint language sql stable as $$ select id from prueba.v where k = p_k $$;
create function prueba.guarda(p_k text, p_id bigint) returns bigint language sql as $$
  insert into prueba.v values (p_k, p_id) on conflict (k) do update set id = excluded.id returning id
$$;
create function prueba.como(p_user uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  if p_user is not null then execute 'set local role authenticated'; end if;
end $$;
create function prueba.saldo() returns numeric language sql stable security definer as $$
  select _caja_chica_saldo(prueba.id('cc'))
$$;
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000002', 'fin@a'),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'caja@a'), ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000002', prueba.id('empA'), 'Finanzas', 'fin', false, '{finanzas,gastos}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Caja', 'caja', false, '{gastos}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

-- ══ APERTURA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla('select caja_chica_abrir(20000)', 'administrador', 'Con permiso finanzas pero sin ser admin no abre la caja');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('cc', (caja_chica_abrir(200) ->> 'id')::bigint);
select prueba.ok(prueba.saldo() = 200, 'El admin abre la caja con su fondo; saldo = fondo');
select prueba.ok((select count(*) = 1 from cajas_chicas_movimientos where caja_id = prueba.id('cc') and tipo = 'apertura' and monto = 200),
                 'La apertura queda como movimiento');
select prueba.falla('select caja_chica_abrir(500)', 'ya hay una caja', 'No se abre una segunda caja');

-- ══ EGRESOS ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select caja_chica_egreso(prueba.id('cc'), 'Suministros', 'Papel', 188);
select prueba.ok(prueba.saldo() = 12, 'Egreso baja el saldo');
select prueba.falla(format('select caja_chica_egreso(%s, %L, %L, 50)', prueba.id('cc'), 'Comida', 'Almuerzo'), 'mayor que el saldo',
                    'Un egreso no pasa del saldo');
select prueba.falla(format('select caja_chica_fondo(%s, 20000)', prueba.id('cc')), 'administrador', 'Quien no es admin no cambia el fondo');
select prueba.falla(format('select caja_chica_reponer(%s)', prueba.id('cc')), 'permiso', 'Sin finanzas no repone');

-- ══ CAMBIAR EL FONDO ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select caja_chica_fondo(prueba.id('cc'), 20000);
select prueba.ok((select monto_inicial = 20000 from cajas_chicas where id = prueba.id('cc')) and prueba.saldo() = 19812,
                 'Subir el fondo a 20,000 suma la diferencia al saldo (12 + 19,800)');
select prueba.ok((select count(*) = 2 from asientos where concepto like '%CC-00001' and origen = 'apertura'),
                 'Apertura y aumento del fondo tienen su asiento');
select prueba.falla(format('select caja_chica_fondo(%s, 100)', prueba.id('cc')), 'reponga primero', 'No baja el fondo por debajo de lo gastado');

-- ══ REPONER ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000002');
select prueba.falla(format('select caja_chica_reponer(%s, 500)', prueba.id('cc')), 'faltante', 'La reposición no pasa del faltante (188)');
select prueba.ok((select (r ->> 'monto')::numeric = 100 and (r ->> 'faltante')::numeric = 88
                    from caja_chica_reponer(prueba.id('cc'), 100, 'cheque', null, '123') r),
                 'Reposición parcial deja el resto como faltante');
select prueba.ok((select (r ->> 'monto')::numeric = 88 from caja_chica_reponer(prueba.id('cc')) r), 'Sin monto repone todo el faltante');
select prueba.ok(prueba.saldo() = 20000, 'Repuesto el faltante, el saldo vuelve al fondo');
select prueba.ok((select estado = 'abierta' from cajas_chicas where id = prueba.id('cc')), 'Reponer no cierra la caja');
select prueba.falla(format('select caja_chica_reponer(%s)', prueba.id('cc')), 'completa', 'Con la caja completa no hay nada que reponer');

-- ══ CORREGIR MOVIMIENTOS ══ (caja: fondo 20,000, saldo 20,000)
select caja_chica_egreso(prueba.id('cc'), 'Comida', 'Almuerzo', 300);
select prueba.guarda('eg', (select id from cajas_chicas_movimientos where caja_id = prueba.id('cc') and tipo = 'egreso' and monto = 300));
select prueba.guarda('ap', (select id from cajas_chicas_movimientos where caja_id = prueba.id('cc') and tipo = 'apertura' order by id limit 1));
select prueba.falla(format('select caja_chica_movimiento_editar(%s, %L, %L, 250, %L)', prueba.id('eg'), 'Comida', 'Almuerzo', ''),
                    'motivo', 'Corregir exige motivo');
select caja_chica_movimiento_editar(prueba.id('eg'), 'Comida', 'Almuerzo', 250, 'Se digitó mal');
select prueba.falla(format('select caja_chica_movimiento_editar(%s, %L, %L, 250, %L)', prueba.id('eg'), 'Comida', 'Almuerzo', 'x'),
                    'no hay cambios', 'Editar sin cambios avisa');
select prueba.ok(prueba.saldo() = 19750 and (select editado from cajas_chicas_movimientos where id = prueba.id('eg'))
                 and (select count(*) = 1 from cajas_chicas_cambios where movimiento_id = prueba.id('eg') and accion = 'editar'
                        and (antes ->> 'monto')::numeric = 300 and (despues ->> 'monto')::numeric = 250),
                 'Editar un egreso cambia el saldo y queda en la bitácora con lo de antes y lo de después');
select prueba.falla(format('select caja_chica_movimiento_editar(%s, null, %L, 1, %L)', prueba.id('ap'), 'x', 'x'), 'apertura', 'La apertura no se edita');
select prueba.falla(format('select caja_chica_movimiento_editar(%s, %L, %L, 30000, %L)', prueba.id('eg'), 'Comida', 'Almuerzo', 'x'),
                    'negativo', 'Una corrección no deja la caja en negativo');
select caja_chica_reponer(prueba.id('cc'));
select prueba.falla(format('select caja_chica_movimiento_anular(%s, %L)', prueba.id('eg'), 'Duplicado'), 'pasaría de lo gastado',
                    'No se anula un egreso ya repuesto (el saldo pasaría del fondo)');
select prueba.guarda('rp', (select max(id) from cajas_chicas_movimientos where caja_id = prueba.id('cc') and tipo = 'reposicion'));
select caja_chica_movimiento_anular(prueba.id('rp'), 'Reposición duplicada');
select caja_chica_movimiento_anular(prueba.id('eg'), 'Gasto duplicado');
select prueba.ok(prueba.saldo() = 20000 and (select anulado from cajas_chicas_movimientos where id = prueba.id('eg')),
                 'Anular reposición y egreso los saca del saldo (no se borran)');
select prueba.falla(format('select caja_chica_movimiento_anular(%s, %L)', prueba.id('eg'), 'otra vez'), 'ya está anulado', 'No se anula dos veces');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select caja_chica_movimiento_anular(%s, %L)', prueba.id('rp'), 'x'), 'permiso', 'Sin finanzas no corrige');
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');

-- ══ BAJAR EL FONDO, ESCRITURA DIRECTA, OTRA EMPRESA ══
select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select caja_chica_fondo(prueba.id('cc'), 5000);
select prueba.ok(prueba.saldo() = 5000 and (select count(*) = 1 from cajas_chicas_movimientos where caja_id = prueba.id('cc') and tipo = 'retiro' and monto = 15000),
                 'Bajar el fondo registra el retiro');
select prueba.falla(format('update cajas_chicas set monto_inicial = 1 where id = %s', prueba.id('cc')), 'permission', 'La web no cambia la caja directo');
select prueba.falla(format($$insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, descripcion, monto) values (%s, %s, 'reposicion', 'x', 1)$$,
                           prueba.id('cc'), prueba.id('empA')), 'permission', 'La web no escribe movimientos directo');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from cajas_chicas) + (select count(*) from cajas_chicas_movimientos) = 0, 'Otra empresa no ve la caja');
select prueba.falla(format('select caja_chica_reponer(%s)', prueba.id('cc')), 'no existe', 'Otra empresa no repone una caja ajena');
select prueba.como(null);
