-- ════════════════════════════════════════════════════════════════════════════
-- Conciliación bancaria con los movimientos de la cuenta (0019). Transacción + ROLLBACK.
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
grant execute on all functions in schema prueba to authenticated;

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'admin@a'), ('aaaaaaaa-0000-0000-0000-000000000003', 'caja@a'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'admin@b');
with e as (insert into empresas (slug, nombre) values ('emp-a', 'Empresa A') returning id) insert into prueba.v select 'empA', id from e;
with e as (insert into empresas (slug, nombre) values ('emp-b', 'Empresa B') returning id) insert into prueba.v select 'empB', id from e;
insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values
  ('aaaaaaaa-0000-0000-0000-000000000001', prueba.id('empA'), 'Admin', 'admin', true, '{}'),
  ('aaaaaaaa-0000-0000-0000-000000000003', prueba.id('empA'), 'Caja', 'caja', false, '{gastos}'),
  ('bbbbbbbb-0000-0000-0000-000000000001', prueba.id('empB'), 'Admin B', 'adminb', true, '{}');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000001');
select prueba.guarda('banco', (cuenta_crear('Banco Popular', 'banco', '123', 100000) ->> 'id')::bigint);
select prueba.guarda('g1', (gasto_registrar('Alquiler', 'Alquiler del local', 25000, prueba.id('banco'), 'transferencia', current_date - 5) ->> 'id')::bigint);
select gasto_registrar('Otros', 'Gasto de noviembre', 1000, prueba.id('banco'), 'transferencia', current_date - 40);
select gasto_registrar('Otros', 'Gasto posterior', 500, prueba.id('banco'), 'transferencia', current_date - 1);

select prueba.guarda('c1', (conciliacion_iniciar(prueba.id('banco'), current_date - 10, current_date - 3, 70000) ->> 'id')::bigint);
select prueba.ok((select count(*) = 1 and min(documento_numero) = 'G-00001' and min(monto) = -25000 and min(descripcion) like 'Alquiler%'
                    from conciliaciones_items where conciliacion_id = prueba.id('c1')),
                 'Trae los movimientos de la cuenta en el período (con signo y descripción)',
                 (select string_agg(documento_numero || ' ' || monto, ', ') from conciliaciones_items where conciliacion_id = prueba.id('c1')));
select prueba.ok((select saldo_sistema = 74000 from conciliaciones_bancarias where id = prueba.id('c1')),
                 'Saldo según sistema al cierre del período: 100,000 − 1,000 − 25,000 (no cuenta el gasto posterior)',
                 (select saldo_sistema::text from conciliaciones_bancarias where id = prueba.id('c1')));
select prueba.guarda('it', (select id from conciliaciones_items where conciliacion_id = prueba.id('c1')));
select conciliacion_marcar_aclarado(prueba.id('it'), 'aclarado');
select prueba.ok((select (r ->> 'id')::bigint = prueba.id('c1') and (r ->> 'saldo_banco')::numeric = 74000
                    from conciliacion_iniciar(prueba.id('banco'), current_date - 10, current_date - 3, 74000) r),
                 'Volver a iniciar el mismo período reutiliza la conciliación y actualiza el saldo del banco');
select prueba.ok((select estado = 'aclarado' from conciliaciones_items where id = prueba.id('it'))
                 and (select count(*) = 1 from conciliaciones_items where conciliacion_id = prueba.id('c1')),
                 'Al reiniciar conserva lo marcado y no duplica líneas');
select gasto_anular(prueba.id('g1'), 'Error');
select conciliacion_iniciar(prueba.id('banco'), current_date - 10, current_date - 3, 74000);
select prueba.ok((select count(*) = 0 from conciliaciones_items where conciliacion_id = prueba.id('c1')),
                 'Un gasto anulado sale de la conciliación al volver a iniciarla');
select prueba.falla($$update conciliaciones_items set estado = 'aclarado'$$, 'permission', 'La web no cambia las líneas directo');

select prueba.como('aaaaaaaa-0000-0000-0000-000000000003');
select prueba.falla(format('select conciliacion_iniciar(%s, current_date, current_date, 1)', prueba.id('banco')), 'permiso', 'Sin finanzas no concilia');
select prueba.como('bbbbbbbb-0000-0000-0000-000000000001');
select prueba.ok((select count(*) from conciliaciones_bancarias) + (select count(*) from conciliaciones_items) = 0, 'Otra empresa no ve las conciliaciones');
select prueba.falla(format('select conciliacion_iniciar(%s, current_date, current_date, 1)', prueba.id('banco')), 'no existe', 'Otra empresa no concilia una cuenta ajena');
select prueba.como(null);
