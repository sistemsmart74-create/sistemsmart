# Inventario y conduces para negocios de repuestos

El plan completo y las decisiones están en [PLAN.md](PLAN.md). Este archivo resume cómo trabajar en el repo.
Es un proyecto **aparte** del Portal LBC (`C:\Proyectos\metas-lbc`): otro repo, otro proyecto de Supabase, otro dominio. Reutiliza sus patrones, nunca sus datos.

## Reglas que no se rompen
- **Varias empresas:** toda tabla de datos lleva `empresa_id` (default `mi_empresa()`) y RLS `empresa_id = mi_empresa()`. La plataforma no ve datos de las empresas.
- **Existencia y retenido solo cambian con `_mover()`** (kardex `movimientos`). Columnas sin permiso de escritura + trigger `piezas_antes`.
- Conduces, entradas, facturas y movimientos **no se escriben directo**: solo con rpc (todo o nada). Facturas no se editan ni se borran; se anulan.
- **Permisos por persona** (`usuarios.permisos`, catálogo en el `check` y en PLAN.md); el admin (`es_admin`) los tiene todos. Las rpc usan `tengo_permiso()`. Un permiso nuevo = valor en el `check` + PLAN.md + pantalla.
- Costo y margen solo con el permiso `costos` (`piezas_costos`, `entradas_costos`).
- La factura guarda copia de empresa, cliente y piezas (jsonb y líneas): no depende de cambios posteriores.
- Numeración consecutiva por empresa y sin huecos con `_siguiente()` (`contadores`).
- **Privilegios:** la migración quita todo a `anon`/`authenticated` y concede por columna. Cada migración nueva repite el patrón (Supabase da todo por defecto).
- Las fases van en orden y **se pregunta al usuario antes de pasar a la siguiente**. Aplicar SQL a producción siempre pide aprobación.

## Convenciones
- Calidad por sufijo de la referencia: `-G` genuina, `-R` reemplazo, `-U` usada (`piezas_antes` la deduce y rechaza contradicciones).
- Modelo combinado = fila de `modelos` con `incluye` (ids de modelos sencillos). `piezas_buscar` lo expande.
- Año: `anio_desde`–`anio_hasta`; sin año = sirve para todos.
- Disponible = existencia − retenido. "Con existencia" en el buscador = disponible > 0.
- Margen: `empresas.margen_modo` 'costo' (costo × (1+m)) o 'precio' (costo ÷ (1−m)). Costo promedio ponderado en `_calculo_costo`.
- Textos de error en español, para mostrarlos tal cual en pantalla.
- Colores: rojos y grises (logo pendiente). Sin emojis en pantalla.

## Estructura
```
supabase/migrations/0001_esquema.sql   empresas, usuarios y permisos, catálogo, piezas, kardex, entradas, conduces, facturas, historial, buscador, RLS
supabase/tests/_supabase_local.sql     imita roles y auth de Supabase para probar en local (NO se aplica en Supabase)
supabase/tests/verificar_fase1.sql     99 comprobaciones (permisos, retención, facturas, buscador, aislamiento entre empresas)
scripts/probar_local.mjs               corre migraciones + pruebas en PGlite (Postgres dentro de Node), todo en ROLLBACK
```

## Cómo probar
```
npm install          # una vez
npm run probar       # aplica las migraciones en un Postgres local y corre supabase/tests/verificar_*.sql
```
Después de cualquier cambio en la base: `npm run probar` (todas deben salir ok).
