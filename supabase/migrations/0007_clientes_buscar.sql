-- ════════════════════════════════════════════════════════════════════════════
-- 0007 · Buscar clientes de la cartera (para crear el conduce y en la lista de clientes)
-- Busca por nombre (todas las palabras), código, teléfono, WhatsApp o RNC/cédula.
-- ════════════════════════════════════════════════════════════════════════════
create function public.clientes_buscar(p_texto text default null, p_limite int default 30, p_inactivos boolean default false)
returns setof public.clientes
language sql stable set search_path = public as $$
  with q as (select clave(p_texto) t, regexp_replace(coalesce(p_texto, ''), '\D', '', 'g') d)
  select c.* from clientes c cross join q
   where c.empresa_id = mi_empresa() and (p_inactivos or c.activo)
     and (q.t is null
          or not exists (select 1 from unnest(string_to_array(q.t, ' ')) w where strpos(c.clave, w) = 0)
          or (q.d <> '' and (c.codigo::text = q.d
                             or regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g') like '%' || q.d || '%'
                             or regexp_replace(coalesce(c.whatsapp, ''), '\D', '', 'g') like '%' || q.d || '%'
                             or regexp_replace(coalesce(c.rnc_cedula, ''), '\D', '', 'g') like '%' || q.d || '%')))
   order by case when q.d <> '' and c.codigo::text = q.d then 0 else 1 end, c.nombre
   limit greatest(1, least(coalesce(p_limite, 30), 500))
$$;
revoke all on function public.clientes_buscar(text, int, boolean) from public, anon;
grant execute on function public.clientes_buscar(text, int, boolean) to authenticated;
