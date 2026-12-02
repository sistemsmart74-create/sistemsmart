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

/** Exporta con las columnas del formato de importación (se puede editar y volver a subir). */
export async function exportarInventario({ filtros, empresa }) {
  const [ExcelJS, filas] = await Promise.all([import("exceljs").then((m) => m.default), todo(filtros)]);
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Inventario", { views: [{ state: "frozen", ySplit: 4 }] });
  const hoy = new Date().toLocaleDateString("es-DO", { timeZone: "America/Santo_Domingo" });

  ws.getCell("A1").value = empresa?.nombre ?? "";
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value = `Inventario al ${hoy} · ${filas.length.toLocaleString("es-DO")} artículos`;
  ws.getCell("A2").font = { color: { argb: "FF71717A" } };

  const columnas = [
    ["Referencia", 22], ["Alterno", 20], ["Nombre", 42], ["Marca", 12], ["Modelo", 24],
    ["Año", 12], ["Ubic.", 10], ["Exist.", 9], ["Precio 1", 14],
  ];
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
  ws.autoFilter = { from: "A4", to: "I4" };

  filas.forEach((p, i) => {
    const r = ws.getRow(5 + i);
    r.values = [
      p.referencia, p.codigo_alterno ?? "", p.nombre, p.marca ?? "", p.modelo ?? "",
      p.anio_desde == null ? "" : p.anio_hasta == null ? String(p.anio_desde) : `${p.anio_desde}-${p.anio_hasta}`,
      p.ubicacion ?? "", p.existencia, p.precio,
    ];
    r.getCell(9).numFmt = '#,##0.00';
  });

  const buf = await wb.xlsx.writeBuffer();
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([buf], { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" }));
  a.download = `Inventario ${hoy.replaceAll("/", "-")}.xlsx`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
  return filas.length;
}
