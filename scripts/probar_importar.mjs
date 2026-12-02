// Prueba la importación con un archivo real SIN Supabase: lee las celdas (JSON exportado de la
// hoja), las pasa por el mismo lector de la web y llama a piezas_importar en un Postgres local.
//   node scripts/probar_importar.mjs <celdas.json>
// (celdas.json = arreglo de filas; se genera con openpyxl. No se guarda en el repo.)
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { leerInventario } from "../web/src/inventario/excelInventario.js";

const raiz = join(dirname(fileURLToPath(import.meta.url)), "..");
const leer = (...p) => readFileSync(join(raiz, ...p), "utf8");
const matriz = JSON.parse(readFileSync(process.argv[2], "utf8"))
  .map((f) => f.map((c) => (typeof c === "string" && /^-?\d+(\.\d+)?$/.test(c) ? c : c)));

let t = Date.now();
const r = leerInventario(matriz);
console.log(`Lectura: ${r.filas.length} filas en ${Date.now() - t} ms`);
for (const a of r.avisos) console.log(` [${a.tipo}] ${a.texto}${a.detalle ? `  p. ej.: ${a.detalle.slice(0, 2).join(" | ")}` : ""}`);
if (r.errores.length) { console.log(r.errores); process.exit(1); }

const db = new PGlite();
await db.exec(leer("supabase", "tests", "_supabase_local.sql"));
for (const f of readdirSync(join(raiz, "supabase", "migrations")).sort()) await db.exec(leer("supabase", "migrations", f));
await db.exec(leer("supabase", "seed", "demo.sql"));

async function importar() {
  return db.transaction(async (tx) => {
    await tx.query("select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', true)");
    await tx.exec("set local role authenticated");
    return (await tx.query("select piezas_importar($1) as r", [JSON.stringify(r.filas)])).rows[0].r;
  });
}
t = Date.now();
console.log("1.ª importación:", await importar(), `${Date.now() - t} ms`);
t = Date.now();
console.log("2.ª importación (mismo archivo):", await importar(), `${Date.now() - t} ms`);

const q = async (sql) => (await db.query(sql)).rows;
console.log(await q(`select count(*) piezas, count(calidad) con_calidad, count(modelo_id) con_modelo, count(anio_desde) con_anio from piezas`));
console.log(await q(`select m.nombre, count(*) from modelos m where cardinality(incluye) > 0 group by 1 order by 2 desc limit 0`));
console.log(await q(`select (select count(*) from marcas) marcas, (select count(*) from modelos) modelos, (select count(*) from modelos where cardinality(incluye) > 0) combinados`));
const b = await db.transaction(async (tx) => {
  await tx.query("select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a2', true)");
  await tx.exec("set local role authenticated");
  const t0 = Date.now();
  const x = (await tx.query("select referencia, nombre, marca, modelo, anio_desde, anio_hasta, calidad, ubicacion from piezas_buscar(p_nombre => 'bumper', p_modelo => 'fortuner', p_anio => 2010, p_limite => 5)")).rows;
  return { ms: Date.now() - t0, x };
});
console.log(`Búsqueda bumper + fortuner + 2010 (${b.ms} ms):`, b.x);
