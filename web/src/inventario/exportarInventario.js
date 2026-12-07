// Excel del inventario: exportar con el mismo formato que se importa, y leer las celdas
// de un archivo. exceljs se carga solo cuando se usa (no pesa en la carga inicial).
import { db, q } from "../lib/conexion";

/** Celdas de la primera hoja como arreglo de filas (índice 0 = columna A). */
export async function celdasDeExcel(buffer) {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  await wb.xlsx.load(buffer);
  const ws = wb.worksheets[0];
  const filas = [];
  ws.eachRow({ includeEmpty: true }, (fila, n) => {
    const v = [];
    fila.eachCell({ includeEmpty: true }, (c, j) => { v[j - 1] = valor(c.value); });
    filas[n - 1] = v;
  });
  return filas;
}
function valor(v) {
  if (v == null) return null;
  if (typeof v === "object" && !(v instanceof Date)) {
    if ("result" in v) return v.result;                         // fórmula
    if (v.richText) return v.richText.map((t) => t.text).join("");
    if ("text" in v) return v.text;                             // hipervínculo
  }
  return v;
}

/** Trae todo lo que coincide con los filtros (de 1000 en 1000). */
async function todo(filtros) {
  const filas = [];
  for (let desde = 0; ; desde += 1000) {
    const lote = await q(db.rpc("piezas_buscar", { ...filtros, p_limite: 1000, p_desde: desde }));
    filas.push(...lote);
    if (lote.length < 1000) return filas;
  }
}

/** Costo y margen de todas las piezas (solo quien tiene el permiso de costos los recibe). */
async function costos() {
  const mapa = new Map();
  for (let desde = 0; ; desde += 1000) {
    const lote = await q(db.from("piezas_costos").select("pieza_id, costo, margen").order("pieza_id").range(desde, desde + 999));
    lote.forEach((c) => mapa.set(c.pieza_id, c));
    if (lote.length < 1000) return mapa;
  }
}

const COLUMNAS = [
  ["Referencia", 22], ["Alterno", 20], ["Nombre", 42], ["Marca", 12], ["Modelo", 24],
  ["Año", 12], ["Ubic.", 10], ["Exist.", 9], ["Precio 1", 14],
];

export function encabezado(ws, columnas) {
  const enc = ws.getRow(4);
  columnas.forEach(([t, ancho], i) => {
    const c = enc.getCell(i + 1);
    c.value = t;
    c.font = { bold: true, color: { argb: "FFFFFFFF" } };
    c.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FF27272A" } };
    c.alignment = { vertical: "middle" };
    ws.getColumn(i + 1).width = ancho;
  });
  enc.height = 20;
}

export async function bajar(wb, nombre) {
  const buf = await wb.xlsx.writeBuffer();
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([buf], { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" }));
  a.download = nombre;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}

/** Plantilla para importar las líneas de una orden de compra. */
export async function descargarPlantillaOrden() {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Orden de compra");
  ws.getCell("A1").value = "Orden de compra";
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value = "Referencia y Cantidad son obligatorios. Costo = precio de compra; con el Margen el sistema calcula el precio de venta.";
  ws.getCell("A2").font = { color: { argb: "FF71717A" } };
  encabezado(ws, [["Referencia", 22], ["Cantidad", 10], ["Costo", 12], ["Margen %", 10]]);
  ws.getRow(5).values = ["52119-0K010-R", 4, 4000, 45];
  await bajar(wb, "Plantilla orden de compra.xlsx");
}

/** Plantilla vacía para la carga inicial de una empresa (con un ejemplo). */
export async function descargarPlantilla() {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Inventario");
  ws.getCell("A1").value = "Plantilla de inventario";
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value = "Referencia y Nombre son obligatorios. Precio + Costo → el margen se calcula; Costo + Margen → el precio se calcula.";
  ws.getCell("A2").font = { color: { argb: "FF71717A" } };
  const cols = [...COLUMNAS, ["Costo", 12], ["Margen %", 10]];
  encabezado(ws, cols);
  ws.getRow(5).values = ["52119-0K010-R", "52119-0K010", "BUMPER DELANTERO", "TY", "HILUX/FORTUNER", "2016-2020", "A-01", 5, 1300, 1000, 30];
  await bajar(wb, "Plantilla inventario.xlsx");
}

/** Exporta con las columnas del formato de importación (se puede editar y volver a subir). */
export async function exportarInventario({ filtros, empresa, conCostos = false }) {
  const [ExcelJS, filas, mapaCostos] = await Promise.all([
    import("exceljs").then((m) => m.default), todo(filtros), conCostos ? costos() : null]);
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Inventario", { views: [{ state: "frozen", ySplit: 4 }] });
  const hoy = new Date().toLocaleDateString("es-DO", { timeZone: "America/Santo_Domingo" });

  ws.getCell("A1").value = empresa?.nombre ?? "";
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value = `Inventario al ${hoy} · ${filas.length.toLocaleString("es-DO")} artículos`;
  ws.getCell("A2").font = { color: { argb: "FF71717A" } };

  const columnas = mapaCostos ? [...COLUMNAS, ["Costo", 12], ["Margen %", 10]] : COLUMNAS;
  encabezado(ws, columnas);
  ws.autoFilter = { from: { row: 4, column: 1 }, to: { row: 4, column: columnas.length } };

  filas.forEach((p, i) => {
    const r = ws.getRow(5 + i);
    r.values = [
      p.referencia, p.codigo_alterno ?? "", p.nombre, p.marca_codigo ?? p.marca ?? "", p.modelo ?? "",
      p.anio_desde == null ? "" : p.anio_hasta == null ? String(p.anio_desde) : `${p.anio_desde}-${p.anio_hasta}`,
      p.ubicacion ?? "", p.existencia, p.precio,
      ...(mapaCostos ? [mapaCostos.get(p.id)?.costo ?? "", mapaCostos.get(p.id)?.margen ?? ""] : []),
    ];
    r.getCell(9).numFmt = '#,##0.00';
    if (mapaCostos) r.getCell(10).numFmt = '#,##0.00';
  });

  await bajar(wb, `Inventario ${hoy.replaceAll("/", "-")}.xlsx`);
  return filas.length;
}
