// Comprueba que los datos de ejemplo de la vista previa (supabase/seed/demo.sql) cargan
// sobre las migraciones sin errores, y resume qué quedó.
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const raiz = join(dirname(fileURLToPath(import.meta.url)), "..");
const leer = (...p) => readFileSync(join(raiz, ...p), "utf8");
const db = new PGlite();
await db.exec(leer("supabase", "tests", "_supabase_local.sql"));
for (const f of readdirSync(join(raiz, "supabase", "migrations")).sort()) await db.exec(leer("supabase", "migrations", f));
await db.exec(leer("supabase", "seed", "demo.sql"));
const { rows } = await db.query(`select
  (select count(*) from piezas) piezas, (select count(*) from piezas where precio > 0) con_precio,
  (select sum(existencia) from piezas) existencia, (select sum(retenido) from piezas) retenido,
  (select count(*) from clientes) clientes, (select count(*) from conduces) conduces,
  (select count(*) from facturas) facturas, (select count(*) from historial where accion = 'editar') cambios,
  (select count(*) from asientos) asientos,
  (select sum(debe) = sum(haber) from asiento_lineas) asientos_cuadran`);
console.log(rows[0]);
