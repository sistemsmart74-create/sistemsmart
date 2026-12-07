// Excel de la cotización: el que se le manda al proveedor (con las columnas vacías para que las llene)
// y la lectura del mismo archivo cuando lo devuelve. Mismo formato de ida y vuelta.
import { anios, numeroDoc } from "../lib/formato";
import { bajar, encabezado } from "../inventario/exportarInventario";

const anioTxt = (l) => (l.anio_desde == null ? "" : anios(l.anio_desde, l.anio_hasta));

export const COLUMNAS_COTIZACION = [
  ["Referencia", 22], ["Código proveedor", 20], ["Descripción", 36], ["Marca", 10], ["Modelo", 22], ["Año", 12],
  ["Cantidad", 10], ["Precio", 12], ["Disponible", 11], ["Notas", 30],
];

/** Descarga el Excel para un proveedor: sus códigos ya puestos y Precio / Disponible / Notas vacíos. */
export async function descargarExcelCotizacion({ numero, empresa, proveedor, filas }) {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Cotización");
  const doc = numeroDoc("C", numero);
  ws.getCell("A1").value = `Cotización ${doc} · ${empresa ?? ""}`;
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value = `Para: ${proveedor.nombre}. Llene «Precio» (${proveedor.moneda === "USD" ? "en dólares" : "en pesos"}), «Disponible» y «Notas». `
    + "No cambie la Referencia ni el Código: con ellos el sistema lee su respuesta.";
  ws.getCell("A2").font = { color: { argb: "FF71717A" } };
  encabezado(ws, COLUMNAS_COTIZACION);
  filas.forEach((l, i) => {
    const fila = ws.getRow(5 + i);
    fila.values = [
      l.referencia, l.codigos?.[String(proveedor.id)] ?? "", l.nombre, l.marca ?? "", l.modelo ?? "",
      anioTxt(l), l.cantidad, null, null, l.notas ?? "",
    ];
    [8, 9, 10].forEach((c) => { fila.getCell(c).fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFFEF9C3" } }; });
  });
  ws.views = [{ state: "frozen", ySplit: 4 }];
  await bajar(wb, `Cotizacion ${doc} - ${proveedor.nombre}.xlsx`);
}

const norm = (v) => String(v ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase().replace(/[^A-Z0-9]/g, "");
const texto = (v) => (v == null ? "" : String(v).trim());

/**
 * Lee la respuesta del proveedor: busca la fila de encabezados (Referencia o Código) y toma
 * Referencia, Código, Precio (o Costo), Disponible y Notas. Devuelve filas para cotizacion_respuesta_cargar.
 */
export function leerRespuestaCotizacion(matriz) {
  const esEnc = (f) => (f ?? []).some((c) => ["REFERENCIA", "REF"].includes(norm(c)) || norm(c).startsWith("CODIGO"));
  const iEnc = matriz.slice(0, 30).findIndex(esEnc);
  if (iEnc < 0) return { errores: ["No se encontró la fila de encabezados (una celda que diga «Referencia» o «Código»)."], filas: [] };
  const col = {};
  (matriz[iEnc] ?? []).forEach((c, j) => {
    const h = norm(c);
    const k = h === "REFERENCIA" || h === "REF" ? "referencia"
      : h.startsWith("CODIGO") ? "codigo"
      : h.startsWith("PRECIO") || h.startsWith("COSTO") || h === "PRICE" ? "precio"
      : h.startsWith("DISPON") || h === "QTY" || h === "STOCK" ? "disponible"
      : h.startsWith("NOTA") || h.startsWith("OBSERV") ? "notas" : null;
    if (k && !(k in col)) col[k] = j;
  });
  if (!("precio" in col)) return { errores: ["Falta la columna «Precio»."], filas: [] };
  const num = (v) => {
    if (v == null || v === "") return "";
    if (typeof v === "number") return v;
    const s = String(v).replace(/[^\d.,-]/g, "");
    const n = Number(s.includes(",") && !s.includes(".") ? s.replace(",", ".") : s.replace(/,/g, ""));
    return Number.isFinite(n) ? n : String(v);
  };
  const filas = [];
  for (let i = iEnc + 1; i < matriz.length; i++) {
    const f = matriz[i] ?? [];
    const referencia = texto(f[col.referencia]).toUpperCase();
    const codigo = texto(f[col.codigo]).toUpperCase();
    if (!referencia && !codigo) continue;
    filas.push({ fila: i + 1, referencia, codigo, precio: num(f[col.precio]), disponible: num(f[col.disponible]), notas: texto(f[col.notas]) });
  }
  if (filas.length === 0) return { errores: ["El archivo no trae filas debajo de los encabezados."], filas: [] };
  return { filas, errores: [] };
}

/** Texto para WhatsApp con la lista de piezas. */
export function textoWhatsappCotizacion({ numero, empresa, proveedor, filas }) {
  const lineas = filas.map((l, i) => {
    const cod = l.codigos?.[String(proveedor.id)];
    const datos = [l.marca, l.modelo, anioTxt(l)].filter(Boolean).join(" ");
    return `${i + 1}. ${l.referencia}${cod ? ` (${cod})` : ""} · ${l.nombre}${datos ? ` · ${datos}` : ""} · Cant. ${l.cantidad}`;
  });
  return `Hola ${proveedor.contacto || proveedor.nombre}, de parte de ${empresa ?? ""}: le pedimos cotización ${numeroDoc("C", numero)} de estas piezas.\n\n`
    + `${lineas.join("\n")}\n\nLe envío el Excel: por favor llene Precio y Disponible y devuélvalo en el mismo archivo. Gracias.`;
}

// ── Backorder ────────────────────────────────────────────────────────────────

/** Excel del backorder para el proveedor: lo pendiente y una columna para que diga cuánto envía. */
export async function descargarExcelBackorder({ numero, empresa, proveedor, moneda, filas }) {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Backorder");
  const doc = numeroDoc("BO", numero);
  ws.getCell("A1").value = `Backorder ${doc} · ${empresa ?? ""} · ${proveedor}`;
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value = `Pendiente por despachar. Para el packing list / factura llene «Cantidad que envía» (y «Precio» si cambió, en ${moneda === "USD" ? "dólares" : "pesos"}). `
    + "No cambie la Referencia ni el Código.";
  ws.getCell("A2").font = { color: { argb: "FF71717A" } };
  encabezado(ws, [["Referencia", 22], ["Código proveedor", 20], ["Descripción", 36], ["Marca", 10], ["Modelo", 22], ["Año", 12],
                  ["Pendiente", 11], ["Precio", 12], ["Cantidad que envía", 18]]);
  filas.forEach((l, i) => {
    const fila = ws.getRow(5 + i);
    fila.values = [l.referencia, l.codigo ?? "", l.nombre, l.marca ?? "", l.modelo ?? "", anioTxt(l), l.pendiente, l.precio ?? null, null];
    fila.getCell(9).fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFFEF9C3" } };
  });
  ws.views = [{ state: "frozen", ySplit: 4 }];
  await bajar(wb, `Backorder ${doc} - ${proveedor}.xlsx`);
}

/**
 * Lee el packing list / factura del proveedor: Referencia y/o Código, la cantidad que viene y el precio.
 * La cantidad sale de «Cantidad que envía» (nuestro formato) o de Cantidad / Cant. / Qty / Quantity; nunca de «Pendiente».
 */
export function leerPackingList(matriz) {
  const esEnc = (f) => (f ?? []).some((c) => ["REFERENCIA", "REF"].includes(norm(c)) || norm(c).startsWith("CODIGO") || norm(c) === "PARTNO");
  const iEnc = matriz.slice(0, 30).findIndex(esEnc);
  if (iEnc < 0) return { errores: ["No se encontró la fila de encabezados (una celda que diga «Referencia» o «Código»)."], filas: [] };
  const col = {};
  (matriz[iEnc] ?? []).forEach((c, j) => {
    const h = norm(c);
    const k = h === "REFERENCIA" || h === "REF" || h === "OEM" ? "referencia"
      : h.startsWith("CODIGO") || h === "CODE" || h === "PARTNO" || h === "ITEMNO" ? "codigo"
      : h.startsWith("CANTIDADQUE") || h.startsWith("ENVIA") ? "envia"
      : h === "CANTIDAD" || h === "CANT" || h === "QTY" || h === "QUANTITY" ? "cantidad"
      : h.startsWith("PRECIO") || h === "PRICE" || h === "UNITPRICE" || h.startsWith("COSTO") ? "precio" : null;
    if (k && !(k in col)) col[k] = j;
  });
  const cCant = "envia" in col ? col.envia : col.cantidad;
  if (cCant == null) return { errores: ["Falta la columna de la cantidad que viene («Cantidad que envía», «Cantidad» o «Qty»)."], filas: [] };
  const num = (v) => {
    if (v == null || v === "") return "";
    if (typeof v === "number") return v;
    const s = String(v).replace(/[^\d.,-]/g, "");
    const n = Number(s.includes(",") && !s.includes(".") ? s.replace(",", ".") : s.replace(/,/g, ""));
    return Number.isFinite(n) ? n : String(v);
  };
  const filas = [];
  for (let i = iEnc + 1; i < matriz.length; i++) {
    const f = matriz[i] ?? [];
    const referencia = texto(f[col.referencia]).toUpperCase();
    const codigo = texto(f[col.codigo]).toUpperCase();
    if (!referencia && !codigo) continue;
    filas.push({ fila: i + 1, referencia, codigo, cantidad: num(f[cCant]), precio: num(f[col.precio]) });
  }
  if (filas.length === 0) return { errores: ["El archivo no trae filas debajo de los encabezados."], filas: [] };
  return { filas, errores: [] };
}
