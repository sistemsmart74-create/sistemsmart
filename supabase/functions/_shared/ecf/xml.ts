// e-CF · arma los XML de la DGII (sin firmar) a partir de los datos de la base (_ecf_datos).
// Puros: mismo resultado en Deno, en el navegador y en Node. El orden de los elementos es el del esquema (XSD).
import { el, fechaDgii, fechaHoraDgii, monto, soloDigitos } from "./formato.ts";

export interface DatosEcf {
  documento: "factura" | "nota_credito"; id: number; tipo: string; encf: string;
  fecha_vence_secuencia: string | null; fecha_emision: string; indicador_monto_gravado: 0 | 1;
  tipo_ingresos: string; tipo_pago: 1 | 2 | 3; fecha_limite_pago: string | null;
  formas_pago: { forma: number; monto: number }[];
  emisor: { rnc: string; razon_social: string; direccion?: string | null; telefono?: string | null; correo?: string | null };
  comprador: { rnc?: string | null; razon_social?: string | null };
  items: { linea: number; nombre: string; referencia?: string; cantidad: number; precio: number; importe: number;
           descuento: number; monto: number; indicador_facturacion: number }[];
  totales: { monto_gravado: number; monto_exento: number; itbis_tasa: number | null; itbis: number; monto_total: number };
  referencia: { ncf_modificado: string; fecha_ncf_modificado: string; codigo_modificacion: number; razon?: string } | null;
}

const XMLDECL = '<?xml version="1.0" encoding="utf-8"?>';
const telefono = (t?: string | null) => {
  const d = soloDigitos(t);
  return d.length === 10 ? `${d.slice(0, 3)}-${d.slice(3, 6)}-${d.slice(6)}` : "";
};

/** Formas de pago agrupadas (la DGII pide una fila por forma). */
function formasPago(d: DatosEcf): string {
  const por = new Map<number, number>();
  for (const f of d.formas_pago ?? []) por.set(f.forma, (por.get(f.forma) ?? 0) + Number(f.monto));
  if (!por.size) return "";
  return `<TablaFormasPago>${[...por].map(([f, m]) => `<FormaDePago><FormaPago>${f}</FormaPago><MontoPago>${monto(m)}</MontoPago></FormaDePago>`).join("")}</TablaFormasPago>`;
}

function totales(d: DatosEcf): string {
  const t = d.totales;
  const gravado = Number(t.monto_gravado) > 0;
  return "<Totales>" +
    (gravado ? el("MontoGravadoTotal", monto(t.monto_gravado)) + el("MontoGravadoI1", monto(t.monto_gravado)) : "") +
    (Number(t.monto_exento) > 0 ? el("MontoExento", monto(t.monto_exento)) : "") +
    (gravado ? el("ITBIS1", String(Math.round(Number(t.itbis_tasa ?? 18)))) + el("TotalITBIS", monto(t.itbis)) + el("TotalITBIS1", monto(t.itbis)) : "") +
    el("MontoTotal", monto(t.monto_total)) +
    "</Totales>";
}

function comprador(d: DatosEcf): string {
  const rnc = soloDigitos(d.comprador?.rnc);
  if (!rnc && !d.comprador?.razon_social) return "";
  return "<Comprador>" + el("RNCComprador", rnc) + el("RazonSocialComprador", d.comprador?.razon_social, 150) + "</Comprador>";
}

/** e-CF completo (E31, E32, E34, E44…), sin FechaHoraFirma ni firma (las pone firmarEcf). */
export function xmlEcf(d: DatosEcf): string {
  if (!d.encf?.startsWith("E")) throw new Error("El documento no tiene e-NCF");
  if (!soloDigitos(d.emisor?.rnc)) throw new Error("Falta el RNC de la empresa");
  if (!d.items?.length) throw new Error("El comprobante no tiene líneas");
  const tipo = d.encf.slice(1, 3);
  const esNota = tipo === "34" || tipo === "33";
  const idDoc = "<IdDoc>" +
    el("TipoeCF", tipo) + el("eNCF", d.encf) +
    (esNota ? "" : el("FechaVencimientoSecuencia", fechaDgii(d.fecha_vence_secuencia))) +
    (esNota ? "" : el("IndicadorMontoGravado", String(d.indicador_monto_gravado ?? 0))) +
    el("TipoIngresos", d.tipo_ingresos ?? "01") +
    el("TipoPago", String(d.tipo_pago ?? 1)) +
    (d.tipo_pago === 2 ? el("FechaLimitePago", fechaDgii(d.fecha_limite_pago)) : "") +
    formasPago(d) +
    "</IdDoc>";
  const tel = telefono(d.emisor.telefono);
  const emisor = "<Emisor>" +
    el("RNCEmisor", soloDigitos(d.emisor.rnc)) + el("RazonSocialEmisor", d.emisor.razon_social, 150) +
    el("DireccionEmisor", d.emisor.direccion, 100) +
    (tel ? `<TablaTelefonoEmisor><TelefonoEmisor>${tel}</TelefonoEmisor></TablaTelefonoEmisor>` : "") +
    el("CorreoEmisor", d.emisor.correo, 80) +
    el("FechaEmision", fechaDgii(d.fecha_emision)) +
    "</Emisor>";
  const items = "<DetallesItems>" + d.items.map((i) =>
    "<Item>" +
      el("NumeroLinea", String(i.linea)) +
      el("IndicadorFacturacion", String(i.indicador_facturacion)) +
      el("NombreItem", i.nombre, 80) +
      el("IndicadorBienoServicio", "1") +
      el("CantidadItem", monto(i.cantidad)) +
      el("PrecioUnitarioItem", monto(i.precio)) +
      (Number(i.descuento) > 0
        ? el("DescuentoMonto", monto(i.descuento)) +
          `<TablaSubDescuento><SubDescuento><TipoSubDescuento>$</TipoSubDescuento><MontoSubDescuento>${monto(i.descuento)}</MontoSubDescuento></SubDescuento></TablaSubDescuento>`
        : "") +
      el("MontoItem", monto(i.monto)) +
    "</Item>").join("") + "</DetallesItems>";
  const ref = d.referencia
    ? "<InformacionReferencia>" + el("NCFModificado", d.referencia.ncf_modificado) +
      el("FechaNCFModificado", fechaDgii(d.referencia.fecha_ncf_modificado)) +
      el("CodigoModificacion", String(d.referencia.codigo_modificacion)) + el("RazonModificacion", d.referencia.razon, 90) +
      "</InformacionReferencia>"
    : "";
  return `${XMLDECL}<ECF><Encabezado><Version>1.0</Version>${idDoc}${emisor}${comprador(d)}${totales(d)}</Encabezado>${items}${ref}</ECF>`;
}

/** Resumen de factura de consumo menor de RD$ 250,000 (RFCE): lleva el código de seguridad del e-CF completo. */
export function xmlRfce(d: DatosEcf, codigoSeguridadEcf: string): string {
  const idDoc = "<IdDoc>" + el("TipoeCF", d.encf.slice(1, 3)) + el("eNCF", d.encf) + el("TipoIngresos", d.tipo_ingresos ?? "01") +
    el("TipoPago", String(d.tipo_pago ?? 1)) + formasPago(d) + "</IdDoc>";
  const emisor = "<Emisor>" + el("RNCEmisor", soloDigitos(d.emisor.rnc)) + el("RazonSocialEmisor", d.emisor.razon_social, 150) +
    el("FechaEmision", fechaDgii(d.fecha_emision)) + "</Emisor>";
  return `${XMLDECL}<RFCE><Encabezado><Version>1.0</Version>${idDoc}${emisor}${comprador(d)}${totales(d)}` +
    `${el("CodigoSeguridadeCF", codigoSeguridadEcf)}</Encabezado></RFCE>`;
}

/** Acuse de recibo de un e-CF recibido (ARECF). estado 0 = recibido, 1 = no recibido. */
export function xmlAcuse(o: { rncEmisor: string; rncComprador: string; encf: string; recibido: boolean; motivo?: number; fecha?: Date }): string {
  return `${XMLDECL}<ARECF><DetalleAcusedeRecibo><Version>1.0</Version>${el("RNCEmisor", soloDigitos(o.rncEmisor))}` +
    `${el("RNCComprador", soloDigitos(o.rncComprador))}${el("eNCF", o.encf)}${el("Estado", o.recibido ? "0" : "1")}` +
    `${o.recibido ? "" : el("CodigoMotivoNoRecibido", String(o.motivo ?? 1))}` +
    `${el("FechaHoraAcuseRecibo", fechaHoraDgii(o.fecha))}</DetalleAcusedeRecibo></ARECF>`;
}

/** Aprobación (1) o rechazo (2) comercial de un e-CF recibido (ACECF). */
export function xmlAprobacion(o: { rncEmisor: string; encf: string; fechaEmision: string; montoTotal: number; rncComprador: string;
                                  aprobado: boolean; motivo?: string | null; fecha?: Date }): string {
  return `${XMLDECL}<ACECF><DetalleAprobacionComercial><Version>1.0</Version>${el("RNCEmisor", soloDigitos(o.rncEmisor))}` +
    `${el("eNCF", o.encf)}${el("FechaEmision", fechaDgii(o.fechaEmision))}${el("MontoTotal", monto(o.montoTotal))}` +
    `${el("RNCComprador", soloDigitos(o.rncComprador))}${el("Estado", o.aprobado ? "1" : "2")}` +
    `${o.aprobado ? "" : el("DetalleMotivoRechazo", o.motivo, 250)}` +
    `${el("FechaHoraAprobacionComercial", fechaHoraDgii(o.fecha))}</DetalleAprobacionComercial></ACECF>`;
}

/** Anulación de un rango de e-NCF no usados (ANECF). */
export function xmlAnulacion(o: { rncEmisor: string; tipo: string; desde: string; hasta: string; cantidad: number; fecha?: Date }): string {
  return `${XMLDECL}<ANECF><Encabezado><Version>1.0</Version>${el("RncEmisor", soloDigitos(o.rncEmisor))}` +
    `${el("CantidadeNCFAnulados", String(o.cantidad))}${el("FechaHoraAnulacioneNCF", fechaHoraDgii(o.fecha))}</Encabezado>` +
    `<DetalleAnulacion><Anulacion><NoLinea>1</NoLinea>${el("TipoeCF", o.tipo.slice(1, 3))}` +
    `<TablaRangoSecuenciasAnuladaseNCF><Secuencias>${el("SecuenciaeNCFDesde", o.desde)}${el("SecuenciaeNCFHasta", o.hasta)}</Secuencias>` +
    `</TablaRangoSecuenciasAnuladaseNCF>${el("CantidadeNCFAnulados", String(o.cantidad))}</Anulacion></DetalleAnulacion></ANECF>`;
}

/** Pone FechaHoraFirma al final del e-CF (va antes de la firma). */
export function conFechaFirma(xml: string, fecha: string): string {
  return xml.replace(/<\/ECF>$/, `<FechaHoraFirma>${fecha}</FechaHoraFirma></ECF>`);
}

/** Lee lo necesario de un e-CF recibido (sin librerías: los campos son únicos en el documento). */
export function leerEcf(xml: string) {
  const v = (n: string) => xml.match(new RegExp(`<${n}>([^<]*)</${n}>`))?.[1]?.trim() ?? null;
  return {
    rnc_emisor: v("RNCEmisor"), razon_social_emisor: v("RazonSocialEmisor"), rnc_comprador: v("RNCComprador"),
    encf: v("eNCF"), fecha_emision: v("FechaEmision")?.split("-").reverse().join("-") ?? null,
    monto_total: v("MontoTotal"), itbis: v("TotalITBIS"),
  };
}
