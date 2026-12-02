// Lee la hoja del inventario (el mismo formato que exporta el sistema actual del cliente:
// Referencia · Alterno · Nombre · Marca · Modelo · Año · Ubic. · Exist. · Precio 1).
// Funciones puras (sin navegador): también las usa scripts/probar_importar.mjs.
//
// - El encabezado se busca en las primeras 30 filas (la fila que dice "Referencia").
// - Las columnas se reconocen por su nombre, en cualquier orden.
// - Exist. y Precio se leen; se cargan solo si el admin marca "Cargar existencia y precio".

const norm = (v) => String(v ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase().replace(/[^A-Z0-9]/g, "");

const COLUMNAS = [
  ["referencia", (h) => h === "REFERENCIA" || h === "REF"],
  ["alterno", (h) => h.startsWith("ALTERNO") || h === "CODIGOALTERNO"],
  ["nombre", (h) => h === "NOMBRE" || h.startsWith("DESCRIPCION")],
  ["marca", (h) => h === "MARCA"],
  ["modelo", (h) => h === "MODELO"],
  ["anio", (h) => h === "ANO" || h === "ANIO" || h === "ANOS"],
  ["ubicacion", (h) => h.startsWith("UBIC")],
  ["existencia", (h) => h.startsWith("EXIST") || h === "CANTIDAD"],
  ["precio", (h) => h.startsWith("PRECIO")],
  ["costo", (h) => h.startsWith("COSTO")],
  ["margen", (h) => h.startsWith("MARGEN")],
];

/** Texto de una celda: números enteros sin ".0" (los códigos numéricos vienen como número). */
function texto(v) {
  if (v == null) return "";
  if (typeof v === "number") return Number.isInteger(v) ? String(v) : String(v);
  if (v instanceof Date) return v.toISOString().slice(0, 10);
  return String(v).trim();
}

/** "2016-2020", "2007/2010", 2015, 20212023 → {desde, hasta}; lo demás → null (aviso). */
export function leerAnio(v) {
  if (v == null || v === "") return { desde: null, hasta: null, ok: true };
  const ok = (a) => a >= 1950 && a <= 2100;
  if (typeof v === "number") {
    if (Number.isInteger(v) && ok(v)) return { desde: v, hasta: null, ok: true };
    if (Number.isInteger(v) && v >= 19500000 && v <= 21002100) {
      const d = Math.floor(v / 10000), h = v % 10000;
      if (ok(d) && ok(h) && h >= d) return { desde: d, hasta: h, ok: true };
    }
    return { desde: null, hasta: null, ok: false };
  }
  const s = String(v).trim();
  let m = s.match(/^(\d{4})$/);
  if (m && ok(+m[1])) return { desde: +m[1], hasta: null, ok: true };
  m = s.match(/^(\d{4})\s*[-/]\s*(\d{4})$/);
  if (m && ok(+m[1]) && ok(+m[2]) && +m[2] >= +m[1]) return { desde: +m[1], hasta: +m[1] === +m[2] ? null : +m[2], ok: true };
  return { desde: null, hasta: null, ok: false };
}

/**
 * matriz: filas de celdas (arreglo de arreglos, índice 0 = columna A). numeroFila(i) = fila de Excel.
 * Devuelve { filas, avisos, errores, ignoradas } listo para la vista previa y para rpc piezas_importar.
 */
export function leerInventario(matriz) {
  const iEnc = matriz.slice(0, 30).findIndex((f) => (f ?? []).some((c) => norm(c) === "REFERENCIA"));
  if (iEnc < 0) return { errores: ["No se encontró la fila de encabezados (una celda que diga «Referencia»)."], filas: [], avisos: [] };

  const col = {};
  (matriz[iEnc] ?? []).forEach((c, j) => {
    const h = norm(c);
    const hallada = COLUMNAS.find(([k, prueba]) => !(k in col) && h && prueba(h));
    if (hallada) col[hallada[0]] = j;
  });
  const faltan = ["referencia", "nombre"].filter((k) => !(k in col));
  if (faltan.length) return { errores: [`Faltan las columnas: ${faltan.join(", ")}.`], filas: [], avisos: [] };

  const filas = [];
  const aniosMalos = [];
  const negativas = [];
  const decimales = [];
  const num = (v) => {
    if (v == null || v === "") return null;
    const n = typeof v === "number" ? v : Number(String(v).replace(/[^\d.-]/g, ""));
    return Number.isFinite(n) ? n : null;
  };
  const sinNombre = [];
  for (let i = iEnc + 1; i < matriz.length; i++) {
    const f = matriz[i] ?? [];
    const val = (k) => (k in col ? f[col[k]] : null);
    const referencia = texto(val("referencia"));
    const nombre = texto(val("nombre"));
    if (!referencia && !nombre) continue;                       // fila vacía
    if (!referencia || !nombre) { sinNombre.push(i + 1); continue; }
    const anio = leerAnio(val("anio"));
    if (!anio.ok) aniosMalos.push({ fila: i + 1, valor: texto(val("anio")), referencia });
    const marca = texto(val("marca"));
    let existencia = num(val("existencia"));
    if (existencia != null && existencia < 0) { negativas.push({ fila: i + 1, referencia, valor: existencia }); existencia = 0; }
    if (existencia != null && !Number.isInteger(existencia)) { decimales.push({ fila: i + 1, referencia, valor: existencia }); existencia = Math.round(existencia); }
    const precio = num(val("precio"));
    const costo = num(val("costo"));
    let margen = num(val("margen"));
    if (margen != null && margen > 0 && margen < 1 && typeof val("margen") === "number") margen = margen * 100;   // 30 % guardado como 0.3
    filas.push({
      fila: i + 1,
      referencia: referencia.toUpperCase(),
      alterno: texto(val("alterno")) || null,
      nombre,
      marca: /[A-Za-z0-9]/.test(marca) ? marca : null,          // ". . ." = sin marca
      modelo: texto(val("modelo")) || null,
      anio_desde: anio.desde,
      anio_hasta: anio.hasta,
      ubicacion: texto(val("ubicacion")) || null,
      existencia,
      precio: precio != null && precio >= 0 ? Math.round(precio * 100) / 100 : null,
      costo: costo != null && costo >= 0 ? Math.round(costo * 100) / 100 : null,
      margen: margen != null && margen >= 0 ? Math.round(margen * 100) / 100 : null,
    });
  }

  // Referencias repetidas (exactas) y parecidas (iguales sin guiones ni espacios)
  const porRef = new Map();
  const porClave = new Map();
  for (const r of filas) {
    porRef.set(r.referencia, [...(porRef.get(r.referencia) ?? []), r]);
    const k = norm(r.referencia);
    porClave.set(k, [...(porClave.get(k) ?? []), r]);
  }
  const repetidas = [...porRef.values()].filter((v) => v.length > 1);
  const parecidas = [...porClave.values()].filter((v) => new Set(v.map((r) => r.referencia)).size > 1);

  const calidad = (ref) => (/-G$/.test(ref) ? "genuina" : /-U$/.test(ref) ? "usada" : /-R$/.test(ref) ? "reemplazo" : /G$/.test(ref) ? "genuina" : "reemplazo");
  const cuenta = { genuina: 0, reemplazo: 0, usada: 0 };
  filas.forEach((r) => { cuenta[calidad(r.referencia)]++; });

  const avisos = [];
  if (negativas.length) avisos.push({ tipo: "aviso", texto: `${negativas.length} filas tienen existencia negativa: se cargan en 0.`, detalle: negativas.map((a) => `Fila ${a.fila}: ${a.referencia} → ${a.valor}`) });
  if (decimales.length) avisos.push({ tipo: "aviso", texto: `${decimales.length} filas tienen existencia con decimales: se redondea.`, detalle: decimales.map((a) => `Fila ${a.fila}: ${a.referencia} → ${a.valor}`) });
  if (repetidas.length) avisos.push({ tipo: "aviso", texto: `${repetidas.length} referencias están repetidas en el archivo: se importa la primera fila de cada una.`, detalle: repetidas.map((v) => `${v[0].referencia} (filas ${v.map((r) => r.fila).join(", ")})`) });
  if (parecidas.length) avisos.push({ tipo: "aviso", texto: `${parecidas.length} grupos de referencias casi iguales (solo cambian guiones o espacios). Se importan como piezas distintas; conviene revisarlas.`, detalle: parecidas.map((v) => [...new Set(v.map((r) => r.referencia))].join("  ·  ")) });
  if (aniosMalos.length) avisos.push({ tipo: "aviso", texto: `${aniosMalos.length} filas tienen el año mal escrito: se importan sin año.`, detalle: aniosMalos.map((a) => `Fila ${a.fila}: ${a.referencia} → «${a.valor}»`) });
  if (sinNombre.length) avisos.push({ tipo: "aviso", texto: `${sinNombre.length} filas sin referencia o sin nombre: no se importan.`, detalle: sinNombre.map((n) => `Fila ${n}`) });
  avisos.push({ tipo: "info", texto: `Calidad por la referencia: ${cuenta.genuina.toLocaleString("es-DO")} genuinas, ${cuenta.reemplazo.toLocaleString("es-DO")} reemplazo y ${cuenta.usada.toLocaleString("es-DO")} usadas (sin guion: termina en G = genuina; si no, reemplazo).` });

  const traeCantidades = ["existencia", "precio", "costo", "margen"].some((k) => k in col);
  const resumen = {
    existencia: filas.reduce((s, r) => s + (r.existencia ?? 0), 0),
    conExistencia: filas.filter((r) => r.existencia > 0).length,
    conPrecio: filas.filter((r) => r.precio > 0).length,
    conCosto: filas.filter((r) => r.costo > 0).length,
    traeCosto: "costo" in col,
    traeMargen: "margen" in col,
  };
  return { filas, avisos, errores: [], columnas: Object.keys(col), traeCantidades, resumen };
}

/**
 * Líneas de una orden de compra desde Excel: Referencia + Cantidad (o Exist.) + Costo (o Precio,
 * que se toma como precio de compra) + Margen. Referencias repetidas se suman.
 */
export function leerLineasOrden(matriz) {
  const iEnc = matriz.slice(0, 30).findIndex((f) => (f ?? []).some((c) => norm(c) === "REFERENCIA"));
  if (iEnc < 0) return { errores: ["No se encontró la fila de encabezados (una celda que diga «Referencia»)."], lineas: [] };
  const col = {};
  (matriz[iEnc] ?? []).forEach((c, j) => {
    const h = norm(c);
    const k = h === "REFERENCIA" || h === "REF" ? "referencia"
      : h === "CANTIDAD" || h === "CANT" || h.startsWith("EXIST") ? "cantidad"
      : h.startsWith("COSTO") ? "costo"
      : h.startsWith("PRECIO") ? "precio"
      : h.startsWith("MARGEN") ? "margen" : null;
    if (k && !(k in col)) col[k] = j;
  });
  if (!("cantidad" in col)) return { errores: ["Falta la columna «Cantidad»."], lineas: [] };
  const num = (v) => {
    if (v == null || v === "") return null;
    const n = typeof v === "number" ? v : Number(String(v).replace(/[^\d.-]/g, ""));
    return Number.isFinite(n) ? n : null;
  };
  const porRef = new Map();
  const malas = [];
  for (let i = iEnc + 1; i < matriz.length; i++) {
    const f = matriz[i] ?? [];
    const referencia = texto(f[col.referencia]).toUpperCase();
    if (!referencia) continue;
    const cantidad = num(f[col.cantidad]);
    if (!(cantidad > 0) || !Number.isInteger(cantidad)) { malas.push(`Fila ${i + 1}: ${referencia} → cantidad «${texto(f[col.cantidad])}»`); continue; }
    const costo = num("costo" in col ? f[col.costo] : f[col.precio]);
    let margen = num(f[col.margen]);
    if (margen != null && margen > 0 && margen < 1 && typeof f[col.margen] === "number") margen *= 100;
    const previa = porRef.get(referencia);
    porRef.set(referencia, {
      fila: previa?.fila ?? i + 1, referencia,
      cantidad: (previa?.cantidad ?? 0) + cantidad,
      costo: costo != null && costo >= 0 ? costo : previa?.costo ?? null,
      margen: margen != null && margen >= 0 ? Math.round(margen * 100) / 100 : previa?.margen ?? null,
    });
  }
  return { lineas: [...porRef.values()], malas, errores: [], traeCosto: "costo" in col || "precio" in col, traeMargen: "margen" in col };
}
