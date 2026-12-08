// Cotejo de clientes contra un archivo (Excel del cliente, CSV o el TXT del registro de RNC de la DGII).
// Puro: no toca la base; solo compara y dice lo que no coincide. exceljs se carga solo al usarlo.

const sinAcentos = (t) => String(t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "");
export const digitos = (t) => String(t ?? "").replace(/\D/g, "");
/** Nombre para comparar: sin acentos, sin puntuación, mayúsculas y un espacio. "Taller, S.R.L." = "TALLER SRL". */
export const nombreComparable = (t) => sinAcentos(t).toUpperCase().replace(/[^A-Z0-9Ñ ]/g, "").replace(/\s+/g, " ").trim();
export const rncValido = (r) => r.length === 9 || r.length === 11;

const ES_CODIGO = /^c[oó]d/i;
const ES_NOMBRE = /nombre|raz[oó]n|cliente/i;
const ES_RNC = /rnc|c[eé]dula|identific|documento/i;

/** Busca las columnas por su encabezado. Devuelve { fila, codigo, nombre, rnc } o null. */
function columnas(filas) {
  for (let i = 0; i < Math.min(filas.length, 15); i++) {
    const f = filas[i].map((c) => sinAcentos(c).trim());
    const rnc = f.findIndex((c) => ES_RNC.test(c));
    const nombre = f.findIndex((c, j) => j !== rnc && ES_NOMBRE.test(c) && !ES_CODIGO.test(c));
    if (rnc >= 0 || nombre >= 0) return { fila: i, codigo: f.findIndex((c) => ES_CODIGO.test(c)), nombre, rnc };
  }
  return null;
}

/** Lee el archivo y devuelve { filas: [{codigo, nombre, rnc, linea}], formato, avisos }. */
export async function leerArchivo(archivo) {
  const nombre = archivo.name.toLowerCase();
  let tabla;
  let formato;
  if (nombre.endsWith(".xlsx")) {
    const ExcelJS = (await import("exceljs")).default;
    const wb = new ExcelJS.Workbook();
    await wb.xlsx.load(await archivo.arrayBuffer());
    const ws = wb.worksheets[0];
    if (!ws) throw new Error("El Excel no tiene hojas.");
    tabla = [];
    ws.eachRow({ includeEmpty: false }, (row) => {
      const v = [];
      row.eachCell({ includeEmpty: true }, (c, j) => { const x = c.value; v[j - 1] = x && typeof x === "object" ? (x.text ?? x.result ?? x.richText?.map((r) => r.text).join("") ?? "") : (x ?? ""); });
      tabla.push(v.map((x) => String(x ?? "")));
    });
    formato = "Excel";
  } else {
    const buf = await archivo.arrayBuffer();
    let texto = new TextDecoder("utf-8").decode(buf);
    if (texto.includes("�")) texto = new TextDecoder("windows-1252").decode(buf);
    const lineas = texto.split(/\r?\n/).filter((l) => l.trim());
    const muestra = lineas.slice(0, 5).join("\n");
    const sep = muestra.includes("|") ? "|" : muestra.includes("\t") ? "\t" : muestra.includes(";") ? ";" : ",";
    tabla = lineas.map((l) => l.split(sep).map((c) => c.replace(/^"|"$/g, "").trim()));
    formato = sep === "|" ? "TXT" : "CSV";
  }
  const avisos = [];
  let col = columnas(tabla);
  if (!col) {
    // Sin encabezado (como el registro de RNC de la DGII): 1.ª columna RNC, 2.ª nombre.
    col = { fila: -1, codigo: -1, rnc: 0, nombre: 1 };
    avisos.push("El archivo no tiene encabezado: se toma la primera columna como RNC/cédula y la segunda como nombre (formato del registro de RNC de la DGII).");
  }
  if (col.rnc < 0) avisos.push("No se encontró la columna RNC / Cédula: se compara solo por código.");
  const filas = [];
  for (let i = col.fila + 1; i < tabla.length; i++) {
    const f = tabla[i];
    const codigo = col.codigo >= 0 ? digitos(f[col.codigo]) : "";
    const rnc = col.rnc >= 0 ? digitos(f[col.rnc]) : "";
    const nom = col.nombre >= 0 ? String(f[col.nombre] ?? "").trim() : "";
    if (!codigo && !rnc && !nom) continue;
    filas.push({ codigo: codigo ? Number(codigo) : null, rnc, nombre: nom, linea: i + 1 });
  }
  if (!filas.length) throw new Error("El archivo no tiene filas con datos de clientes.");
  return { filas, formato, avisos };
}

export const GRUPOS = {
  coinciden: { texto: "Coinciden", tono: "ok" },
  nombre: { texto: "Nombre distinto", tono: "aviso" },
  rnc: { texto: "RNC distinto", tono: "error" },
  falta_cartera: { texto: "No están en la cartera", tono: "aviso" },
  falta_archivo: { texto: "No están en el archivo", tono: "aviso" },
  invalido_archivo: { texto: "RNC no válido en el archivo", tono: "error" },
  cartera: { texto: "Problemas en la cartera", tono: "error" },
};

/**
 * Compara la cartera con las filas del archivo. Cruza por RNC/cédula; si no hay RNC, por código.
 * Devuelve { [grupo]: [{ cliente?, archivo?, detalle }] }.
 */
export function cotejar(clientes, filas) {
  const r = Object.fromEntries(Object.keys(GRUPOS).map((k) => [k, []]));
  const porRnc = new Map();
  for (const c of clientes) {
    const d = digitos(c.rnc_cedula);
    if (d) porRnc.set(d, [...(porRnc.get(d) ?? []), c]);
  }
  const porCodigo = new Map(clientes.map((c) => [c.codigo, c]));
  const vistos = new Set();
  const enArchivo = new Set();

  for (const f of filas) {
    if (f.rnc) enArchivo.add(f.rnc);
    if (f.rnc && !rncValido(f.rnc)) { r.invalido_archivo.push({ archivo: f, detalle: `${f.rnc.length} dígitos (RNC 9, cédula 11)` }); continue; }
    let c = f.rnc ? porRnc.get(f.rnc)?.[0] : null;
    if (!c && f.codigo != null) {
      const x = porCodigo.get(f.codigo);
      if (x) {
        vistos.add(x.id);
        const d = digitos(x.rnc_cedula);
        if (f.rnc && d !== f.rnc) { r.rnc.push({ cliente: x, archivo: f, detalle: `Cartera: ${d || "sin RNC"} · Archivo: ${f.rnc}` }); continue; }
        c = x;
      }
    }
    if (!c) { r.falta_cartera.push({ archivo: f, detalle: f.rnc ? "Ningún cliente con ese RNC/cédula" : "Ningún cliente con ese código" }); continue; }
    vistos.add(c.id);
    if (f.nombre && nombreComparable(f.nombre) !== nombreComparable(c.nombre)) {
      r.nombre.push({ cliente: c, archivo: f, detalle: `Cartera: ${c.nombre} · Archivo: ${f.nombre}` });
    } else r.coinciden.push({ cliente: c, archivo: f, detalle: "" });
  }

  for (const c of clientes) {
    const d = digitos(c.rnc_cedula);
    if (d && !rncValido(d)) r.cartera.push({ cliente: c, detalle: `RNC/cédula con ${d.length} dígitos (RNC 9, cédula 11)` });
    else if (d && (porRnc.get(d)?.length ?? 0) > 1 && porRnc.get(d)[0].id === c.id) {
      r.cartera.push({ cliente: c, detalle: `RNC/cédula repetido en ${porRnc.get(d).length} clientes: ${porRnc.get(d).map((x) => x.nombre).join(", ")}` });
    }
    if (!d && c.tipo_comprobante === "01") r.cartera.push({ cliente: c, detalle: "Pide crédito fiscal (01) y no tiene RNC: el e-CF E31 no se puede emitir" });
    if (!vistos.has(c.id) && c.activo && (d ? !enArchivo.has(d) : true)) {
      r.falta_archivo.push({ cliente: c, detalle: d ? "Su RNC/cédula no aparece en el archivo" : "No tiene RNC/cédula" });
    }
  }
  return r;
}

/** Descarga la cartera con el mismo formato que se puede volver a cotejar. */
export async function exportarClientes(clientes) {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Clientes");
  const cols = [["Código", 10], ["Nombre", 40], ["RNC / Cédula", 16], ["Tipo de comprobante", 12], ["Teléfono", 15], ["WhatsApp", 15],
    ["Correo", 28], ["Dirección", 40], ["Límite de crédito", 14], ["Días de crédito", 10], ["Activo", 8]];
  ws.columns = cols.map(([header, width]) => ({ header, width }));
  ws.getRow(1).font = { bold: true };
  ws.views = [{ state: "frozen", ySplit: 1 }];
  for (const c of clientes) {
    ws.addRow([c.codigo, c.nombre, c.rnc_cedula ?? "", c.tipo_comprobante ?? "", c.telefono ?? "", c.whatsapp ?? "", c.correo ?? "",
      c.direccion ?? "", Number(c.credito_limite ?? 0), c.credito_dias ?? "", c.activo ? "Sí" : "No"]);
  }
  ws.getColumn(3).numFmt = "@";
  await bajar(wb, "Clientes.xlsx");
}

/** Descarga las diferencias encontradas. */
export async function exportarDiferencias(r) {
  const ExcelJS = (await import("exceljs")).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Cotejo");
  ws.columns = [["Resultado", 24], ["Código", 10], ["Nombre en la cartera", 36], ["RNC en la cartera", 16], ["Nombre en el archivo", 36],
    ["RNC en el archivo", 16], ["Línea del archivo", 10], ["Detalle", 60]].map(([header, width]) => ({ header, width }));
  ws.getRow(1).font = { bold: true };
  for (const [k, lista] of Object.entries(r)) {
    if (k === "coinciden") continue;
    for (const x of lista) {
      ws.addRow([GRUPOS[k].texto, x.cliente?.codigo ?? x.archivo?.codigo ?? "", x.cliente?.nombre ?? "", x.cliente?.rnc_cedula ?? "",
        x.archivo?.nombre ?? "", x.archivo?.rnc ?? "", x.archivo?.linea ?? "", x.detalle]);
    }
  }
  await bajar(wb, "Cotejo de clientes.xlsx");
}

async function bajar(wb, nombre) {
  const buf = await wb.xlsx.writeBuffer();
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([buf], { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" }));
  a.download = nombre;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}
