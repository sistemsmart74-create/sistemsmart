const dinero = new Intl.NumberFormat("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const rd = (n) => (n == null ? "—" : `RD$ ${dinero.format(n)}`);
export const pct = (n) => (n == null ? "—" : `${Number(n).toLocaleString("es-DO", { maximumFractionDigits: 2 })} %`);

const fechaHora = new Intl.DateTimeFormat("es-DO", {
  day: "2-digit", month: "2-digit", year: "numeric", hour: "numeric", minute: "2-digit",
  timeZone: "America/Santo_Domingo",
});
export const fecha = (d) => (d ? fechaHora.format(new Date(d)) : "—");

export const CALIDADES = [
  { valor: "genuina", nombre: "Genuina", sufijo: "-G" },
  { valor: "reemplazo", nombre: "Reemplazo", sufijo: "-R" },
  { valor: "usada", nombre: "Usada", sufijo: "-U" },
];
export const nombreCalidad = (v) => CALIDADES.find((c) => c.valor === v)?.nombre ?? v;
/** Igual que la base: el sufijo -G / -R / -U de la referencia decide la calidad (obligatorio). */
export const calidadPorSufijo = (ref) =>
  CALIDADES.find((c) => (ref ?? "").trim().toUpperCase().endsWith(c.sufijo))?.valor ?? null;
/** Sin guion: termina en G = genuina; todo lo demás = reemplazo (se puede cambiar a mano). */
export const calidadSugerida = (ref) => {
  const r = (ref ?? "").trim().toUpperCase();
  return calidadPorSufijo(r) ?? (r.endsWith("G") ? "genuina" : "reemplazo");
};

export const anios = (desde, hasta) =>
  desde == null ? "Todos" : hasta == null || hasta === desde ? String(desde) : `${desde}–${hasta}`;

export const numeroDoc = (prefijo, n) => (n == null ? "—" : `${prefijo}-${String(n).padStart(5, "0")}`);

export const TIPOS_MOVIMIENTO = {
  inicial: "Carga inicial", entrada: "Entrada", ajuste: "Ajuste", retencion: "Retenida",
  liberacion: "Liberada", salida: "Facturada", devolucion: "Devolución",
  cruce: "Cruce", salida_directa: "Salida directa", transferencia: "Transferencia",
};

export const METODOS = { efectivo: "Efectivo", transferencia: "Transferencia", tarjeta: "Tarjeta", cheque: "Cheque", otro: "Otro" };

/** Fecha de hoy en República Dominicana, "AAAA-MM-DD" (para campos de fecha y reportes). */
export const hoyRD = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Santo_Domingo" }).format(new Date());
/** Suma días a una fecha "AAAA-MM-DD". */
export const sumarDias = (iso, n) => {
  const d = new Date(`${iso}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
/** Fecha sin hora: acepta "AAAA-MM-DD" (columna date) o una fecha con hora. */
export const dia = (d) => {
  if (!d) return "—";
  if (/^\d{4}-\d{2}-\d{2}$/.test(String(d))) { const [a, m, x] = String(d).split("-"); return `${x}/${m}/${a}`; }
  return new Intl.DateTimeFormat("es-DO", { day: "2-digit", month: "2-digit", year: "numeric", timeZone: "America/Santo_Domingo" }).format(new Date(d));
};
/** Días completos entre hoy (RD) y una fecha "AAAA-MM-DD" (negativo = ya pasó). */
export const diasHasta = (iso) => Math.round((new Date(`${iso}T12:00:00Z`) - new Date(`${hoyRD()}T12:00:00Z`)) / 86400000);
/** Fecha (RD) de un momento, "AAAA-MM-DD". */
export const isoRD = (d) => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Santo_Domingo" }).format(new Date(d));

/** Motivos de devolución (el mismo catálogo que devoluciones.motivo en la base). */
export const MOTIVOS_DEVOLUCION = {
  defectuosa: "Defectuosa o dañada", equivocada: "Pieza equivocada", no_compatible: "No le sirve al vehículo",
  no_la_necesita: "Ya no la necesita", garantia: "Garantía", error_facturacion: "Error de facturación", otro: "Otro",
};

/** Notas del cliente (cliente_notas.tipo). */
export const TIPOS_NOTA_CLIENTE = {
  comentario: "Comentario", incidencia: "Incidencia", llamada: "Llamada", promesa_pago: "Promesa de pago",
  cierre: "Cierre", reapertura: "Reapertura", cotejo: "Autorización de crédito",
};

export const MESES = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre", "Octubre", "Noviembre", "Diciembre"];

// ── Fiscal (República Dominicana) ──
/** Tasa del ITBIS que cobra la empresa (0 si no cobra). */
export const tasaItbis = (op) => (op?.itbis ? Number(op.itbis_tasa) || 0 : 0);

/** Descuento, base, ITBIS y total: la misma cuenta que la base (_itbis). exento = régimen especial. */
export function totales(subtotal, descuentoPct, op, { exento = false } = {}) {
  const r2 = (n) => Math.round((n + Number.EPSILON) * 100) / 100;
  const sub = Number(subtotal) || 0;
  const descuento = r2(sub * (Number(descuentoPct) || 0) / 100);
  const tasa = tasaItbis(op);
  let base, itbis, total;
  if (tasa <= 0) { base = sub - descuento; itbis = 0; total = base; }
  else if (op.precio_incluye_itbis) { total = sub - descuento; itbis = r2(total - total / (1 + tasa / 100)); base = r2(total - itbis); }
  else { base = r2(sub - descuento); itbis = r2(base * tasa / 100); total = r2(base + itbis); }
  if (exento) { itbis = 0; total = base; }
  return { subtotal: sub, descuento, base, itbis, total, tasa, incluido: tasa > 0 && !!op.precio_incluye_itbis };
}

/** Precio sin y con ITBIS de una pieza (para el buscador y la ficha). */
export function preciosItbis(precio, op) {
  const tasa = tasaItbis(op), p = Number(precio) || 0;
  if (tasa <= 0) return null;
  return op.precio_incluye_itbis
    ? { sin: Math.round(p / (1 + tasa / 100) * 100) / 100, con: p, tasa }
    : { sin: p, con: Math.round(p * (1 + tasa / 100) * 100) / 100, tasa };
}

/** Tipos de comprobante que se eligen al facturar (código lógico → nombre). */
export const COMPROBANTES = {
  "01": "Crédito fiscal", "02": "Consumo", "14": "Régimen especial", "15": "Gubernamental",
};
export const NOMBRE_COMPROBANTE = {
  B01: "Factura de crédito fiscal", B02: "Factura de consumo", B04: "Nota de crédito", B11: "Comprobante de compras",
  B13: "Comprobante de gastos menores", B14: "Comprobante de regímenes especiales", B15: "Comprobante gubernamental",
  E31: "Factura de crédito fiscal electrónica", E32: "Factura de consumo electrónica", E34: "Nota de crédito electrónica",
  E41: "Comprobante de compras electrónico", E43: "Comprobante de gastos menores electrónico",
  E44: "Comprobante de regímenes especiales electrónico", E45: "Comprobante gubernamental electrónico",
};
/** Código del comprobante según la empresa use NCF (B) o e-CF (E). */
export function codigoComprobante(logico, op) {
  if (op?.comprobantes === "tradicional") return `B${logico}`;
  if (op?.comprobantes === "electronico") return { "01": "E31", "02": "E32", "04": "E34", "11": "E41", "13": "E43", "14": "E44", "15": "E45" }[logico];
  return null;
}
/** Tipo de comprobante que corresponde al cliente (el suyo, o crédito fiscal si tiene RNC de 9 dígitos). */
export const comprobanteDe = (cliente) =>
  cliente?.tipo_comprobante || (String(cliente?.rnc_cedula ?? "").replace(/\D/g, "").length === 9 ? "01" : "02");

/** Tipos de anulación del formato 608 de la DGII. */
export const TIPOS_ANULACION = {
  "01": "Deterioro de factura preimpresa", "02": "Errores de impresión (factura preimpresa)", "03": "Impresión defectuosa",
  "04": "Corrección de la información", "05": "Cambio de productos", "06": "Devolución de productos",
  "07": "Omisión de productos", "08": "Errores en secuencia de NCF", "09": "Por cese de operaciones", "10": "Pérdida o hurto de talonarios",
};

/** Filas de totales para mostrar: [{ texto, valor, fuerte?, nota? }]. t = totales(...) o una factura guardada. */
export function filasTotales(t, descuentoPct) {
  const f = [{ texto: "Subtotal", valor: Number(t.subtotal) }];
  if (Number(t.descuento) > 0) f.push({ texto: `Descuento${Number(descuentoPct) > 0 ? ` (${pct(descuentoPct)})` : ""}`, valor: -Number(t.descuento) });
  if (Number(t.tasa) > 0 && !t.incluido) {
    if (Number(t.descuento) > 0) f.push({ texto: "Base imponible", valor: Number(t.base), nota: true });
    f.push({ texto: Number(t.itbis) > 0 ? `ITBIS (${pct(t.tasa)})` : "ITBIS (exento)", valor: Number(t.itbis) });
  }
  f.push({ texto: "Total", valor: Number(t.total), fuerte: true });
  if (Number(t.tasa) > 0 && t.incluido) f.push({ texto: `Incluye ITBIS (${pct(t.tasa)}) · base ${rd(t.base)}`, valor: Number(t.itbis), nota: true });
  return f;
}

/** Totales guardados en una factura (o nota/devolución) con el mismo formato de totales(). */
export const totalesDe = (f) => ({
  subtotal: Number(f.subtotal), descuento: Number(f.descuento_monto ?? f.descuento ?? 0), base: Number(f.base ?? f.total),
  itbis: Number(f.itbis ?? 0), total: Number(f.total), tasa: Number(f.itbis_tasa ?? 0), incluido: !!f.itbis_incluido,
});

/** Totales de un conduce/proforma antes de facturar (régimen especial = sin ITBIS). */
export const totalesVenta = (subtotal, descuentoPct, op, cliente) =>
  totales(subtotal, descuentoPct, op, { exento: op?.comprobantes !== "ninguno" && cliente?.tipo_comprobante === "14" });
