-- ════════════════════════════════════════════════════════════════════════════
-- 0018 · Caja chica como fondo fijo
--
--   Apertura (SOLO el administrador): abre la caja con su fondo o, si ya está abierta, cambia el fondo
--     (sube o baja). Queda como movimiento 'apertura' / 'retiro' y en contabilidad
--     Dr. Caja chica / Cr. Saldos iniciales (al revés si baja).
--   Egreso: no puede pasar del saldo de la caja.
--   Reponer: devuelve a la caja lo gastado (por defecto, todo el faltante). La caja SIGUE ABIERTA.
--   Saldo = fondo − egresos + reposiciones. Faltante = fondo − saldo.
--   Nada de esto se escribe directo: solo con estas rpc.
-- ════════════════════════════════════════════════════════════════════════════

alter table public.cajas_chicas_movimientos drop constraint if exists cajas_chicas_movimientos_tipo_check;
alter table public.cajas_chicas_movimientos add constraint cajas_chicas_movimientos_tipo_check
  check (tipo in ('apertura', 'retiro', 'egreso', 'reposicion'));
alter table public.cajas_chicas_movimientos add column if not exists cuenta_id bigint references public.cuentas(id);
alter table public.cajas_chicas_movimientos add column if not exists anulado boolean not null default false;
alter table public.cajas_chicas_movimientos add column if not exists editado boolean not null default false;

-- Bitácora de correcciones (editar / anular un movimiento): qué había, qué quedó, por qué y quién.
create table if not exists public.cajas_chicas_cambios (
  id             bigint generated always as identity primary key,
  empresa_id     bigint not null default public.mi_empresa() references public.empresas(id),
  movimiento_id  bigint not null references public.cajas_chicas_movimientos(id),
  accion         text not null check (accion in ('editar', 'anular')),
  antes          jsonb not null,
  despues        jsonb,
  motivo         text not null,
  creado_en      timestamptz not null default now(),
  creado_por     uuid default auth.uid()
);
create index if not exists cajas_chicas_cambios_mov on public.cajas_chicas_cambios (movimiento_id);
alter table public.cajas_chicas_cambios enable row level security;
create policy cajas_chicas_cambios_aislamiento on public.cajas_chicas_cambios for select using (empresa_id = mi_empresa());

-- Las cajas ya abiertas reciben su movimiento de apertura (para verlo en la lista).
insert into public.cajas_chicas_movimientos (caja_id, empresa_id, fecha, tipo, descripcion, monto, creado_en, creado_por)
select c.id, c.empresa_id, c.fecha_apertura, 'apertura', 'Apertura de la caja chica', c.monto_inicial, c.creado_en, c.creado_por
  from public.cajas_chicas c
 where not exists (select 1 from public.cajas_chicas_movimientos m where m.caja_id = c.id and m.tipo = 'apertura');

/** Saldo de la caja: fondo − egresos + reposiciones. */
create or replace function public._caja_chica_saldo(p_caja bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select c.monto_inicial
         - coalesce((select sum(monto) from cajas_chicas_movimientos where caja_id = c.id and tipo = 'egreso' and not anulado), 0)
         + coalesce((select sum(monto) from cajas_chicas_movimientos where caja_id = c.id and tipo = 'reposicion' and not anulado), 0)
    from cajas_chicas c where c.id = p_caja
$$;

/** Asiento del fondo: Dr. Caja chica / Cr. Saldos iniciales (un monto negativo lo invierte). */
create or replace function public._caja_chica_asiento_fondo(p_caja bigint, p_monto numeric, p_concepto text) returns void
language plpgsql security definer set search_path = public as $$
declare c cajas_chicas%rowtype; v_doc text; v_saldos bigint; v_grupo bigint; v_cc bigint;
begin
  select * into c from cajas_chicas where id = p_caja;
  v_doc := 'CC-' || lpad(c.numero::text, 5, '0');
  select id into v_saldos from cuentas_contables where empresa_id = c.empresa_id and clave_sistema = 'saldos_iniciales';
  select id into v_grupo from cuentas_contables where empresa_id = c.empresa_id and clave_sistema = 'grupo_caja';
  if v_saldos is null or v_grupo is null then return; end if;
  select id into v_cc from cuentas_contables where padre_id = v_grupo and nombre = 'Caja chica ' || v_doc;
  if v_cc is null then v_cc := _cuenta_hija(v_grupo, 'Caja chica ' || v_doc); end if;
  perform _asentar(c.empresa_id, (now() at time zone 'America/Santo_Domingo')::date, p_concepto || ' ' || v_doc,
                   'apertura', null, 'registro', v_doc,   -- sin origen_id: una caja puede tener varios cambios de fondo
                   jsonb_build_array(_l(v_cc, p_monto, 0), _l(v_saldos, 0, p_monto)), true);
end $$;

/** Abre la caja chica con su fondo. Solo el administrador; una sola caja abierta. */
create or replace function public.caja_chica_abrir(p_monto_inicial numeric, p_responsable uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_emp bigint := mi_empresa(); v_num int; v_id bigint;
begin
  if v_emp is null or not es_admin() then
    raise exception 'Solo el administrador puede abrir la caja chica';
  end if;
  if p_monto_inicial is null or p_monto_inicial <= 0 then
    raise exception 'El monto inicial debe ser mayor que cero';
  end if;
  if exists (select 1 from cajas_chicas where empresa_id = v_emp and estado = 'abierta') then
    raise exception 'Ya hay una caja chica abierta: para cambiar su fondo use Apertura';
  end if;
  p_responsable := coalesce(p_responsable, auth.uid());
  if not exists (select 1 from auth.users where id = p_responsable) then
    raise exception 'El responsable no existe';
  end if;

  v_num := _siguiente(v_emp, 'caja_chica');
  insert into cajas_chicas (empresa_id, numero, monto_inicial, responsable_id)
  values (v_emp, v_num, round(p_monto_inicial, 2), p_responsable)
  returning id into v_id;
  insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, descripcion, monto)
  values (v_id, v_emp, 'apertura', 'Apertura de la caja chica', round(p_monto_inicial, 2));
  perform _caja_chica_asiento_fondo(v_id, round(p_monto_inicial, 2), 'Apertura: caja chica');

  return jsonb_build_object('id', v_id, 'numero', v_num);
end $$;

/** Cambia el fondo de la caja abierta (sube o baja). Solo el administrador. */
create or replace function public.caja_chica_fondo(p_caja bigint, p_monto numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v cajas_chicas%rowtype; v_dif numeric; v_saldo numeric;
begin
  if mi_empresa() is null or not es_admin() then
    raise exception 'Solo el administrador puede cambiar el fondo de la caja chica';
  end if;
  select * into v from cajas_chicas where id = p_caja and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La caja chica no existe'; end if;
  if v.estado <> 'abierta' then raise exception 'La caja chica ya está cerrada'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto del fondo debe ser mayor que cero'; end if;
  v_dif := round(p_monto, 2) - v.monto_inicial;
  if v_dif = 0 then raise exception 'El fondo ya es de RD$ %', to_char(v.monto_inicial, 'FM999,999,990.00'); end if;
  v_saldo := _caja_chica_saldo(p_caja);
  if v_saldo + v_dif < 0 then
    raise exception 'No se puede bajar el fondo a RD$ %: la caja solo tiene RD$ % (reponga primero)',
      to_char(p_monto, 'FM999,999,990.00'), to_char(v_saldo, 'FM999,999,990.00');
  end if;

  update cajas_chicas set monto_inicial = round(p_monto, 2) where id = p_caja;
  insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, descripcion, monto)
  values (p_caja, v.empresa_id, case when v_dif > 0 then 'apertura' else 'retiro' end,
          case when v_dif > 0 then 'Aumento del fondo' else 'Disminución del fondo' end
            || ' a RD$ ' || to_char(p_monto, 'FM999,999,990.00'),
          abs(v_dif));
  perform _caja_chica_asiento_fondo(p_caja, v_dif, case when v_dif > 0 then 'Aumento del fondo:' else 'Disminución del fondo:' end);

  return jsonb_build_object('id', p_caja, 'monto_inicial', round(p_monto, 2), 'saldo', v_saldo + v_dif);
end $$;

/** Egreso de la caja abierta: no puede pasar del saldo. */
create or replace function public.caja_chica_egreso(p_caja bigint, p_categoria text, p_descripcion text, p_monto numeric)
returns void
language plpgsql security definer set search_path = public as $$
declare v cajas_chicas%rowtype; v_saldo numeric;
begin
  if not tengo_permiso('gastos') then raise exception 'No tiene permiso para registrar gastos de caja chica'; end if;
  select * into v from cajas_chicas where id = p_caja and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La caja chica no existe'; end if;
  if v.estado <> 'abierta' then raise exception 'La caja chica ya está cerrada'; end if;
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  if nullif(btrim(p_descripcion), '') is null then raise exception 'Escriba la descripción del gasto'; end if;
  v_saldo := _caja_chica_saldo(p_caja);
  if round(p_monto, 2) > v_saldo then
    raise exception 'El egreso (RD$ %) es mayor que el saldo de la caja (RD$ %)',
      to_char(p_monto, 'FM999,999,990.00'), to_char(v_saldo, 'FM999,999,990.00');
  end if;

  insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, categoria, descripcion, monto)
  values (p_caja, v.empresa_id, 'egreso', nullif(btrim(p_categoria), ''), btrim(p_descripcion), round(p_monto, 2));
end $$;

/** Repone lo gastado (por defecto todo el faltante). La caja sigue abierta. */
drop function if exists public.caja_chica_reponer(bigint);
create function public.caja_chica_reponer(p_caja bigint, p_monto numeric default null, p_metodo text default 'efectivo',
                                          p_cuenta bigint default null, p_referencia text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v cajas_chicas%rowtype; v_saldo numeric; v_falta numeric; v_monto numeric;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para reponer caja chica'; end if;
  select * into v from cajas_chicas where id = p_caja and empresa_id = mi_empresa() for update;
  if not found then raise exception 'La caja chica no existe'; end if;
  if v.estado <> 'abierta' then raise exception 'La caja chica ya está cerrada'; end if;
  if p_cuenta is not null and not exists (select 1 from cuentas where id = p_cuenta and empresa_id = v.empresa_id) then
    raise exception 'La cuenta no existe';
  end if;
  v_saldo := _caja_chica_saldo(p_caja);
  v_falta := v.monto_inicial - v_saldo;
  if v_falta <= 0 then raise exception 'La caja chica está completa: no hay nada que reponer'; end if;
  v_monto := round(coalesce(p_monto, v_falta), 2);
  if v_monto <= 0 then raise exception 'El monto de reposición debe ser mayor que cero'; end if;
  if v_monto > v_falta then
    raise exception 'La reposición (RD$ %) es mayor que el faltante (RD$ %): para subir el fondo use Apertura',
      to_char(v_monto, 'FM999,999,990.00'), to_char(v_falta, 'FM999,999,990.00');
  end if;

  insert into cajas_chicas_movimientos (caja_id, empresa_id, tipo, descripcion, monto, cuenta_id)
  values (p_caja, v.empresa_id, 'reposicion',
          'Reposición' || coalesce(' · ' || nullif(btrim(p_metodo), ''), '') || coalesce(' ' || nullif(btrim(p_referencia), ''), ''),
          v_monto, p_cuenta);

  return jsonb_build_object('id', p_caja, 'monto', v_monto, 'saldo', v_saldo + v_monto, 'faltante', v_falta - v_monto);
end $$;

/** Comprueba la caja después de una corrección: saldo no negativo y no más que el fondo. */
create or replace function public._caja_chica_cuadra(p_caja bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_saldo numeric := _caja_chica_saldo(p_caja); v_fondo numeric;
begin
  select monto_inicial into v_fondo from cajas_chicas where id = p_caja;
  if v_saldo < 0 then
    raise exception 'Con ese cambio la caja quedaría en negativo (RD$ %)', to_char(v_saldo, 'FM999,999,990.00');
  end if;
  if v_saldo > v_fondo then
    raise exception 'Con ese cambio lo repuesto pasaría de lo gastado: el saldo (RD$ %) sería mayor que el fondo (RD$ %)',
      to_char(v_saldo, 'FM999,999,990.00'), to_char(v_fondo, 'FM999,999,990.00');
  end if;
end $$;

/** Movimiento de la caja abierta que se puede corregir (egreso o reposición, no anulado). */
create or replace function public._caja_chica_mov(p_mov bigint, p_motivo text) returns cajas_chicas_movimientos
language plpgsql security definer set search_path = public as $$
declare m cajas_chicas_movimientos%rowtype; v_estado text;
begin
  if not tengo_permiso('finanzas') then raise exception 'No tiene permiso para corregir movimientos de caja chica'; end if;
  select * into m from cajas_chicas_movimientos where id = p_mov and empresa_id = mi_empresa() for update;
  if not found then raise exception 'El movimiento no existe'; end if;
  select estado into v_estado from cajas_chicas where id = m.caja_id for update;
  if v_estado <> 'abierta' then raise exception 'La caja chica ya está cerrada'; end if;
  if m.anulado then raise exception 'El movimiento ya está anulado'; end if;
  if m.tipo not in ('egreso', 'reposicion') then
    raise exception 'La apertura no se edita: para cambiar el fondo use Apertura';
  end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo de la corrección'; end if;
  return m;
end $$;

/** Corrige un egreso o una reposición (categoría, descripción, monto). Queda en cajas_chicas_cambios. */
create or replace function public.caja_chica_movimiento_editar(p_mov bigint, p_categoria text, p_descripcion text,
                                                               p_monto numeric, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare m cajas_chicas_movimientos%rowtype := _caja_chica_mov(p_mov, p_motivo); n cajas_chicas_movimientos%rowtype;
begin
  if p_monto is null or p_monto <= 0 then raise exception 'El monto debe ser mayor que cero'; end if;
  if nullif(btrim(p_descripcion), '') is null then raise exception 'Escriba la descripción'; end if;
  update cajas_chicas_movimientos
     set categoria = case when tipo = 'egreso' then nullif(btrim(p_categoria), '') else categoria end,
         descripcion = btrim(p_descripcion), monto = round(p_monto, 2), editado = true
   where id = p_mov returning * into n;
  if n.categoria is not distinct from m.categoria and n.descripcion = m.descripcion and n.monto = m.monto then
    raise exception 'No hay cambios que guardar';
  end if;
  perform _caja_chica_cuadra(m.caja_id);
  insert into cajas_chicas_cambios (empresa_id, movimiento_id, accion, antes, despues, motivo)
  values (m.empresa_id, p_mov, 'editar',
          jsonb_build_object('categoria', m.categoria, 'descripcion', m.descripcion, 'monto', m.monto),
          jsonb_build_object('categoria', n.categoria, 'descripcion', n.descripcion, 'monto', n.monto),
          btrim(p_motivo));
end $$;

/** Anula un egreso o una reposición equivocados (no se borran). */
create or replace function public.caja_chica_movimiento_anular(p_mov bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare m cajas_chicas_movimientos%rowtype := _caja_chica_mov(p_mov, p_motivo);
begin
  update cajas_chicas_movimientos set anulado = true where id = p_mov;
  perform _caja_chica_cuadra(m.caja_id);
  insert into cajas_chicas_cambios (empresa_id, movimiento_id, accion, antes, motivo)
  values (m.empresa_id, p_mov, 'anular',
          jsonb_build_object('categoria', m.categoria, 'descripcion', m.descripcion, 'monto', m.monto), btrim(p_motivo));
end $$;

-- Privilegios: la web solo lee; todo cambio pasa por las rpc.
revoke insert, update, delete on public.cajas_chicas, public.cajas_chicas_movimientos from anon, authenticated;
revoke all on public.cajas_chicas_cambios from anon, authenticated;
grant select on public.cajas_chicas_cambios to authenticated;
revoke all on function public._caja_chica_cuadra(bigint) from public, anon, authenticated;
revoke all on function public._caja_chica_mov(bigint, text) from public, anon, authenticated;
revoke all on function public.caja_chica_movimiento_editar(bigint, text, text, numeric, text) from public, anon;
revoke all on function public.caja_chica_movimiento_anular(bigint, text) from public, anon;
grant execute on function public.caja_chica_movimiento_editar(bigint, text, text, numeric, text) to authenticated;
grant execute on function public.caja_chica_movimiento_anular(bigint, text) to authenticated;
revoke all on function public._caja_chica_saldo(bigint) from public, anon, authenticated;
revoke all on function public._caja_chica_asiento_fondo(bigint, numeric, text) from public, anon, authenticated;
revoke all on function public.caja_chica_fondo(bigint, numeric) from public, anon;
revoke all on function public.caja_chica_reponer(bigint, numeric, text, bigint, text) from public, anon;
grant execute on function public.caja_chica_abrir(numeric, uuid) to authenticated;
grant execute on function public.caja_chica_egreso(bigint, text, text, numeric) to authenticated;
grant execute on function public.caja_chica_fondo(bigint, numeric) to authenticated;
grant execute on function public.caja_chica_reponer(bigint, numeric, text, bigint, text) to authenticated;
