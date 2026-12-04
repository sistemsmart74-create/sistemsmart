// Timbre del e-CF (factura impresa y PDF): QR de consulta en la DGII, código de seguridad y fecha de firma.
import QRCode from "qrcode";
import { db, q } from "../lib/conexion";
import { fechaHoraDgii, urlTimbre } from "../../../supabase/functions/_shared/ecf/formato.ts";

/** null si la factura no es electrónica o todavía no está firmada. */
export async function timbreDe(f) {
  if (!f?.ncf?.startsWith("E")) return null;
  const t = await q(db.from("vista_ecf_timbre").select("*").eq("factura_id", f.id).maybeSingle()).catch(() => null);
  if (!t?.ecf_codigo_seguridad) return null;
  const fechaFirma = fechaHoraDgii(new Date(t.ecf_fecha_firma));
  const url = urlTimbre({
    ambiente: t.ambiente ?? "produccion", rncEmisor: f.empresa?.rnc, rncComprador: f.cliente?.rnc_cedula, encf: f.ncf,
    fechaEmision: new Intl.DateTimeFormat("en-CA", { timeZone: "America/Santo_Domingo" }).format(new Date(f.fecha)),
    montoTotal: f.total, fechaFirma, codigoSeguridad: t.ecf_codigo_seguridad,
  });
  const qr = await QRCode.toDataURL(url, { margin: 0, width: 240, errorCorrectionLevel: "M" });
  return { qr, url, codigo: t.ecf_codigo_seguridad, fechaFirma };
}
