// Ensayo de la carga desde Expherto en un Postgres local (PGlite), con el archivo real
// backup/migracion/expherto.json (lo genera scripts/expherto_exportar.ps1). Carga sobre la base
// de ejemplo (demo.sql), mide tiempos, compara totales por almacén y prueba el reinicio.
//   node scripts/probar_migracion.mjs
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const raiz = join(dirname(fileURLToPath(import.meta.url)), "..");
const leer = (...p) => readFileSync(join(raiz, ...p), "utf8");
const datos = JSON.parse(leer("backup", "migracion", "expherto.json"));
const db = new PGlite();
await db.exec(leer("supabase", "tests", "_supabase_local.sql"));
for (const f of readdirSync(join(raiz, "supabase", "migrations")).sort()) await db.exec(leer("supabase", "migrations", f));
await db.exec(leer("supabase", "seed", "demo.sql"));
await db.exec(`reset role; insert into auth.users (id, email) values ('ffffffff-0000-0000-0000-00000000000f', 'super@ensayo')
               on conflict do nothing; insert into plataforma_admins values ('ffffffff-0000-0000-0000-00000000000f') on conflict do nothing;`);
const emp = (await db.query("select id, slug from empresas order by id limit 1")).rows[0];

// Igual que la pantalla: cada parte en tandas, como el superusuario.
async function como(sql, params) {
  return db.transaction(async (tx) => {
    await tx.exec(`select set_config('request.jwt.claim.sub', 'ffffffff-0000-0000-0000-00000000000f', true); set local role authenticated;`);
    return (await tx.query(sql, params)).rows;
  });
}
const avisos = [];
for (const [parte, tanda] of [["marcas", 100], ["vendedores", 100], ["proveedores", 300], ["clientes", 300], ["piezas", 250], ["historial", 3000]]) {
  const t0 = Date.now(); let nuevos = 0, act = 0;
  for (let i = 0; i < datos[parte].length; i += tanda) {
    const [r] = parte === "historial"
      ? await como(`select migrar_historial($1, $2::jsonb, $3) as r`, [emp.id, JSON.stringify(datos[parte].slice(i, i + tanda)), i === 0])
      : await como(`select migrar_${parte}($1, $2::jsonb) as r`, [emp.id, JSON.stringify(datos[parte].slice(i, i + tanda))]);
    nuevos += r.r.nuevos; act += r.r.actualizados; avisos.push(...r.r.avisos);
  }
  console.log(`${parte}: ${datos[parte].length} → nuevos ${nuevos}, actualizados ${act} (${((Date.now() - t0) / 1000).toFixed(1)} s)`);
}
const esperado = {};
for (const p of datos.piezas) for (const a of p.almacenes) esperado[a.almacen] = (esperado[a.almacen] ?? 0) + Math.max(0, Number(a.existencia));
const { rows } = await db.query(`select a.nombre, sum(ex.existencia)::int as unidades, count(*) filter (where ex.existencia > 0)::int as piezas
  from existencias ex join almacenes a on a.id = ex.almacen_id join piezas p on p.id = ex.pieza_id
 where p.codigo_origen is not null and a.empresa_id = $1 group by a.nombre`, [emp.id]);
for (const r of rows) console.log(`  ${r.nombre}: ${r.unidades} unidades en ${r.piezas} piezas (archivo: ${esperado[r.nombre]})`);
console.log((await db.query(`select (select count(*) from clientes where descuento > 0 and codigo_origen is not null) con_descuento,
  (select count(*) from clientes where vendedor_id is not null) con_vendedor, (select count(*) from marcas) marcas, (select count(*) from modelos) modelos,
  (select sum(debe) = sum(haber) from asiento_lineas) asientos_cuadran`)).rows[0]);
console.log(`avisos de la carga: ${avisos.length}`); for (const a of avisos.slice(0, 12)) console.log("  · " + a);
const tipos = {}; for (const a of avisos) { const k = a.replace(/[0-9]+/g, "#").replace(/«[^»]*»/g, "«…»").replace(/\(.*?\)/g, "(…)").slice(0, 90); tipos[k] = (tipos[k] ?? 0) + 1; }
console.log(Object.entries(tipos).sort((x, y) => y[1] - x[1]).slice(0, 15));
for (const a of avisos.filter((x) => x.includes("no se cargó")).slice(0, 8)) console.log("  ✗ " + a);

// Historial: el saldo final del tarjetero contra la existencia cargada, y una pieza de muestra.
console.log("saldo del tarjetero = existencia cargada:", (await db.query(`with s as (select h.pieza_id, h.almacen, sum(h.entrada - h.salida) n from historial_anterior h group by 1, 2)
  select count(*)::int total, count(*) filter (where s.n = coalesce(ex.existencia, 0))::int cuadran
    from s join almacenes a on a.empresa_id = $1 and a.nombre = s.almacen
    left join existencias ex on ex.pieza_id = s.pieza_id and ex.almacen_id = a.id`, [emp.id])).rows[0]);
const [muestra] = (await db.query("select id, referencia, codigo_alterno, codigo_corto from piezas where codigo_origen = '1'")).rows;
console.log(muestra);
const t1 = Date.now();
const hist = await db.transaction(async (tx) => {
  await tx.exec("select set_config('request.jwt.claim.sub', (select user_id::text from usuarios where es_admin order by 1 limit 1), true); set local role authenticated;");
  return (await tx.query('select * from pieza_historial_anterior($1)', [muestra.id])).rows;
});
console.log(`tarjetero de la pieza: ${hist.length} filas en ${Date.now() - t1} ms`, hist.slice(0, 3));
console.log((await db.query("select string_agg(coalesce(codigo, '-') || '=' || nombre, ' ' order by nombre) m from marcas where empresa_id = " + emp.id + " and codigo is not null")).rows[0].m);

// Lo que el admin revisa después de la carga (0037/0038): márgenes objetivo de Expherto y piezas por corregir.
const revision = await db.transaction(async (tx) => {
  await tx.exec("select set_config('request.jwt.claim.sub', (select user_id::text from usuarios where es_admin order by 1 limit 1), true); set local role authenticated;");
  return {
    margenes: (await tx.query('select margenes_resumen() r')).rows[0].r,
    objetivo: (await tx.query(`select count(*) filter (where pc.margen is not null)::int con_margen, count(*) filter (where pc.margen = 95)::int en_95,
      count(*) filter (where pc.costo = 100)::int costo_100 from piezas p join piezas_costos pc on pc.pieza_id = p.id where p.codigo_origen is not null`)).rows[0],
  };
});
console.log('revisión después de la carga:', revision);

// Segunda carga: no duplica.
const [r2] = await como(`select migrar_piezas($1, $2::jsonb) as r`, [emp.id, JSON.stringify(datos.piezas.slice(0, 200))]);
console.log(`recarga de 200 piezas → nuevos ${r2.r.nuevos}, actualizados ${r2.r.actualizados}, existencias cambiadas ${r2.r.existencias}`);

const t0 = Date.now();
const [rr] = await como(`select plataforma_reiniciar($1, $2) as r`, [emp.id, emp.slug]);
console.log(`reinicio (${((Date.now() - t0) / 1000).toFixed(1)} s):`, Object.entries(rr.r).filter(([, n]) => n > 0).map(([t, n]) => `${t} ${n}`).join(", "));
console.log((await db.query(`select (select count(*) from piezas where empresa_id = $1) piezas, (select count(*) from usuarios where empresa_id = $1) usuarios,
  (select count(*) from almacenes where empresa_id = $1) almacenes`, [emp.id])).rows[0]);
