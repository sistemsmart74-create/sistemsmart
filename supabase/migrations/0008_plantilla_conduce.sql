-- ════════════════════════════════════════════════════════════════════════════
-- 0008 · Plantilla del conduce (pedido del 2-dic-2026)
-- Cada empresa decide qué sale en su conduce impreso. La cambia el ADMIN de la empresa
-- (RLS emp_upd ya exige admin). Los nombres de los campos siguen siendo los del superusuario.
-- ════════════════════════════════════════════════════════════════════════════
alter table public.empresas add column plantilla_conduce jsonb not null default '{
  "codigo_alterno": false,
  "marca": true,
  "modelo": true,
  "anio": true,
  "calidad": true,
  "ubicacion": true,
  "precios": false,
  "casilla_encontrada": true,
  "notas": true,
  "registro": true,
  "buscado_por": true,
  "recibido_por": false,
  "ordenar_por_ubicacion": true
}'::jsonb;

grant update (plantilla_conduce) on public.empresas to authenticated;
