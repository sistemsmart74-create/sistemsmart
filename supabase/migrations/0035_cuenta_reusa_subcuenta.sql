-- ════════════════════════════════════════════════════════════════════════════
-- 0035 · Caja o banco nuevo reutiliza su subcuenta del catálogo
--   El reinicio de empresa (0031) borra las cajas y bancos (cuentas) pero deja el catálogo
--   contable. Al crear otra vez «Banco Popular», en lugar de abrir 1.1.01.02.03 repetida,
--   toma la subcuenta del mismo nombre que quedó sin caja/banco en su grupo.
-- ════════════════════════════════════════════════════════════════════════════
create or replace function public._cuentas_contable() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_grupo bigint;
begin
  if tg_op = 'INSERT' then
    perform _catalogo_crear(new.empresa_id) where not exists (select 1 from cuentas_contables where empresa_id = new.empresa_id);
    v_grupo := _cc(new.empresa_id, 'grupo_' || new.tipo);
    select cc.id into new.contable_id
      from cuentas_contables cc
     where cc.empresa_id = new.empresa_id and cc.padre_id = v_grupo and clave(cc.nombre) = clave(new.nombre)
       and not exists (select 1 from cuentas c where c.contable_id = cc.id)
       and not exists (select 1 from cuentas_contables h where h.padre_id = cc.id)
     order by cc.codigo limit 1;
    if new.contable_id is not null then
      update cuentas_contables set activa = true, nombre = btrim(new.nombre) where id = new.contable_id;
    else
      new.contable_id := _cuenta_hija(v_grupo, new.nombre);
    end if;
  elsif new.nombre is distinct from old.nombre and new.contable_id is not null then
    update cuentas_contables set nombre = btrim(new.nombre) where id = new.contable_id;
  end if;
  return new;
end $$;
revoke all on function public._cuentas_contable() from public, anon, authenticated;
