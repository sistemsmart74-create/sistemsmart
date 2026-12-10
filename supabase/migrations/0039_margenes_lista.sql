-- ════════════════════════════════════════════════════════════════════════════
-- 0039 · Márgenes y precios: la lista completa en un solo resultado
--   Supabase devuelve como máximo 1,000 filas por consulta: margenes_revisar (0037) traía solo las
--   primeras 1,000 («Podrían bajar») y «Por debajo de su margen» salía en 0. margenes_lista devuelve
--   todas las filas como un arreglo jsonb (un solo valor, sin ese límite).
-- ════════════════════════════════════════════════════════════════════════════

create function public.margenes_lista(p_tolerancia numeric default 1) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(m)), '[]'::jsonb) from margenes_revisar(p_tolerancia) m
$$;

revoke all on function public.margenes_lista(numeric) from public, anon;
grant execute on function public.margenes_lista(numeric) to authenticated;
