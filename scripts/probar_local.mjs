// Prueba las migraciones SIN Supabase: un Postgres real que corre dentro de Node (PGlite).
// Aplica supabase/tests/_supabase_local.sql (roles y auth de mentira), todas las migraciones
// en orden y luego supabase/tests/verificar_*.sql dentro de una transacción con ROLLBACK.
//   node scripts/probar_local.mjs            → todas las pruebas
//   node scripts/probar_local.mjs fase1      → solo los archivos que contienen "fase1"
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const raiz = join(dirname(fileURLToPath(import.meta.url)), "..");
const leer = (...p) => readFileSync(join(raiz, ...p), "utf8");
const filtro = process.argv[2] ?? "";

const db = new PGlite();
await db.exec(leer("supabase", "tests", "_supabase_local.sql"));
for (const f of readdirSync(join(raiz, "supabase", "migrations")).filter((f) => f.endsWith(".sql")).sort()) {
  try {
    await db.exec(leer("supabase", "migrations", f));
  } catch (e) {
    console.error(`✗ La migración ${f} falló: ${e.message}`);
    process.exit(1);
  }
  console.log(`· migración ${f} aplicada`);
}

let fallas = 0;
const pruebas = readdirSync(join(raiz, "supabase", "tests"))
  .filter((f) => f.startsWith("verificar_") && f.endsWith(".sql") && f.includes(filtro)).sort();
for (const f of pruebas) {
  await db.exec("begin");
  try {
    await db.exec(leer("supabase", "tests", f));
    const { rows } = await db.query("select n, ok, prueba, detalle from prueba.r order by n");
    for (const r of rows) {
      console.log(`${r.ok ? "  ok " : "  ✗  "} ${String(r.n).padStart(3)}  ${r.prueba}${r.ok ? "" : `  →  ${r.detalle ?? ""}`}`);
      if (!r.ok) fallas++;
    }
    console.log(`${f}: ${rows.filter((r) => r.ok).length} de ${rows.length} bien`);
  } catch (e) {
    console.error(`✗ ${f} se detuvo: ${e.message}${e.where ? `\n  ${e.where}` : ""}`);
    fallas++;
  } finally {
    await db.exec("rollback");
  }
}
process.exit(fallas ? 1 : 0);
