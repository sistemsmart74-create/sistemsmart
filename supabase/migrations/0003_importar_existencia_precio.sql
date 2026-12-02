-- ════════════════════════════════════════════════════════════════════════════
-- 0003 · Importar también existencia y precio del Excel (opcional, solo el admin)
-- Pedido el 1-dic-2026: al cargar el inventario del cliente, las piezas deben quedar con su
-- cantidad y su precio. La cantidad queda en el kardex como "Carga inicial" (tipo 'inicial')
-- con la diferencia contra lo que había; el precio entra como precio de venta (el costo y el
-- margen se ponen después). Todo en la misma transacción que el catálogo: todo o nada.
-- ════════════════════════════════════════════════════════════════════════════

alter function public.piezas_importar(jsonb) rename to _piezas_importar_catalogo;
revoke all on function public._piezas_importar_catalogo(jsonb) from public, anon, authenticated;

create function public.piezas_importar(p_filas jsonb, p_cargar_existencia boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_emp bigint := mi_empresa();
  v_res jsonb;
  v_exist int := 0; v_precios int := 0; v_fila int;
begin
  if p_cargar_existencia and not es_admin() then
    raise exception 'Solo el administrador carga existencia y precio desde el archivo';
  end if;
  v_res := _piezas_importar_catalogo(p_filas);         -- revisa permisos y crea/actualiza las piezas
  if not p_cargar_existencia then return v_res; end if;

  drop table if exists _cant;
  create temp table _cant on commit drop as
  select p.id, p.existencia, p.retenido, p.precio as precio_actual, c.existencia as nueva, c.precio, c.fila
    from (select distinct on (upper(btrim(f.referencia))) upper(btrim(f.referencia)) as referencia,
                 f.existencia, f.precio, f.fila
            from jsonb_to_recordset(p_filas) as f(referencia text, existencia int, precio numeric, fila int)
           order by upper(btrim(f.referencia)), f.fila) c
    join piezas p on p.empresa_id = v_emp and p.referencia = c.referencia;

  select fila into v_fila from _cant where nueva < 0 or precio < 0 order by fila limit 1;
  if found then raise exception 'Fila %: la existencia y el precio no pueden ser negativos', v_fila; end if;
  select fila into v_fila from _cant where nueva < retenido order by fila limit 1;
  if found then
    raise exception 'Fila %: la existencia no puede ser menor que lo retenido en conduces (%)', v_fila,
      (select retenido from _cant where fila = v_fila);
  end if;

  -- Existencia: misma lógica que _mover (kardex + bandera interna), pero en bloque.
  perform 1 from piezas where id in (select id from _cant where nueva is not null and nueva <> existencia) for update;
  insert into movimientos (empresa_id, pieza_id, tipo, d_existencia, d_retenido, existencia_despues, retenido_despues, motivo)
  select v_emp, id, 'inicial', nueva - existencia, 0, nueva, retenido, 'Carga desde Excel'
    from _cant where nueva is not null and nueva <> existencia;
  get diagnostics v_exist = row_count;
  perform set_config('inv.interno', '1', true);
  update piezas p set existencia = c.nueva from _cant c
   where p.id = c.id and c.nueva is not null and c.nueva <> c.existencia;
  perform set_config('inv.interno', '0', true);

  -- Precio de venta (queda en el historial de cambios)
  perform set_config('inv.rpc', '1', true);
  update piezas p set precio = c.precio from _cant c
   where p.id = c.id and c.precio is not null and c.precio is distinct from c.precio_actual;
  get diagnostics v_precios = row_count;
  perform set_config('inv.rpc', '0', true);

  return v_res || jsonb_build_object('existencias', v_exist, 'precios', v_precios);
end $$;

revoke all on function public.piezas_importar(jsonb, boolean) from public, anon;
grant execute on function public.piezas_importar(jsonb, boolean) to authenticated;
