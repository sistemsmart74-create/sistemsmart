// e-CF · formatos y direcciones de la DGII (República Dominicana). Sin dependencias: lo usan la Edge Function
// (Deno), la web (vista del XML, QR de la factura) y las pruebas en Node.
//
// IMPORTANTE (certificación): las direcciones y los nombres de campos siguen la documentación técnica de la DGII
// (formato e-CF v1.0). Revíselas con la versión vigente al iniciar el proceso de certificación; están todas aquí.

export type Ambiente = "prueba" | "certificacion" | "produccion";

/** Segmento de la dirección de la DGII por ambiente. */
export const AMBIENTE_DGII: Record<Ambiente, string> = { prueba: "testecf", certificacion: "certecf", produccion: "ecf" };

export function urlsDgii(ambiente: Ambiente) {
  const a = AMBIENTE_DGII[ambiente];
  const ecf = `https://ecf.dgii.gov.do/${a}`;
  const fc = `https://fc.dgii.gov.do/${a}`;
  return {
    semilla: `${ecf}/autenticacion/api/Autenticacion/Semilla`,
    validarSemilla: `${ecf}/autenticacion/api/Autenticacion/ValidarSemilla`,
    recepcion: `${ecf}/recepcion/api/FacturasElectronicas`,
    estado: `${ecf}/consultaresultado/api/Consultas/Estado`,
    anulacion: `${ecf}/anulacionrangos/api/operaciones/anularrango`,
    aprobacionComercial: `${ecf}/aprobacioncomercial/api/AprobacionComercial`,
    recepcionRfce: `${fc}/recepcionfc/api/recepcion/ecf`,
    autenticacionFc: `${fc}/autenticacion/api/Autenticacion`,
    timbre: `${ecf}/ConsultaTimbre`,
    timbreFc: `${fc}/ConsultaTimbreFC`,
  };
}

/** Monto con 2 decimales (punto decimal, sin separador de miles). */
export const monto = (n: unknown) => (Math.round(Number(n ?? 0) * 100) / 100).toFixed(2);

/** "2026-12-03" → "03-12-2026". */
export function fechaDgii(iso: string | null | undefined): string {
  if (!iso) return "";
  const [a, m, d] = String(iso).slice(0, 10).split("-");
  return `${d}-${m}-${a}`;
}

/** Fecha y hora de República Dominicana: "03-12-2026 14:05:09". */
export function fechaHoraDgii(fecha: Date = new Date()): string {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-GB", {
    timeZone: "America/Santo_Domingo", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hour12: false,
  }).formatToParts(fecha).map((x) => [x.type, x.value]));
  return `${p.day}-${p.month}-${p.year} ${p.hour === "24" ? "00" : p.hour}:${p.minute}:${p.second}`;
}

export const soloDigitos = (t: unknown) => String(t ?? "").replace(/\D/g, "");

/** Escapa texto para XML y lo recorta al largo máximo del campo. */
export function x(t: unknown, max = 0): string {
  let s = String(t ?? "").replace(/\s+/g, " ").trim();
  if (max && s.length > max) s = s.slice(0, max);
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&apos;");
}

/** Elemento XML; se omite si el valor viene vacío (los opcionales no van vacíos). */
export function el(nombre: string, valor: unknown, max = 0): string {
  if (valor === null || valor === undefined || valor === "") return "";
  return `<${nombre}>${x(valor, max)}</${nombre}>`;
}

/** Nombre del archivo que pide la DGII: RNC del emisor + e-NCF. */
export const nombreArchivo = (rncEmisor: string, encf: string) => `${soloDigitos(rncEmisor)}${encf}.xml`;

/** Código de seguridad: los primeros 6 caracteres del valor de la firma (SignatureValue). */
export function codigoSeguridad(xmlFirmado: string): string {
  const m = xmlFirmado.match(/<(?:\w+:)?SignatureValue[^>]*>([^<]+)</);
  return m ? m[1].replace(/\s/g, "").slice(0, 6) : "";
}

/** Dirección del QR de la factura impresa (consulta del timbre en la DGII). */
export function urlTimbre(o: {
  ambiente: Ambiente; rncEmisor: string; rncComprador?: string | null; encf: string; fechaEmision: string;
  montoTotal: number | string; fechaFirma: string; codigoSeguridad: string;
}): string {
  const u = urlsDgii(o.ambiente);
  const e = encodeURIComponent;
  // Consumo menor de RD$ 250,000: consulta corta del resumen (RFCE).
  if (o.encf.startsWith("E32") && Number(o.montoTotal) < 250000) {
    return `${u.timbreFc}?RncEmisor=${e(soloDigitos(o.rncEmisor))}&ENCF=${e(o.encf)}&MontoTotal=${e(monto(o.montoTotal))}&CodigoSeguridad=${e(o.codigoSeguridad)}`;
  }
  return `${u.timbre}?RncEmisor=${e(soloDigitos(o.rncEmisor))}` +
    (o.rncComprador ? `&RncComprador=${e(soloDigitos(o.rncComprador))}` : "") +
    `&ENCF=${e(o.encf)}&FechaEmision=${e(fechaDgii(o.fechaEmision))}&MontoTotal=${e(monto(o.montoTotal))}` +
    `&FechaFirma=${e(o.fechaFirma)}&CodigoSeguridad=${e(o.codigoSeguridad)}`;
}

/** Estado que devuelve la DGII → estado del envío. */
export function estadoDesdeDgii(t: unknown): string {
  const s = String(t ?? "").toLowerCase();
  if (s.includes("condicional")) return "aceptado_condicional";
  if (s.includes("aceptado")) return "aceptado";
  if (s.includes("rechazado")) return "rechazado";
  if (s.includes("proceso")) return "en_proceso";
  return "enviado";
}
