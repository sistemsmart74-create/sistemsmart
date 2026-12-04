// PDF de la factura (con su NCF / e-CF si lo tiene; si no, constancia de entrega). Se arma con los datos COPIADOS en la
// factura (empresa, cliente y líneas), así siempre sale igual que cuando se emitió.
import { NOMBRE_COMPROBANTE, dia, filasTotales, numeroDoc, totalesDe } from "../lib/formato";
import { timbreDe } from "../finanzas/timbre";

const dinero = (n) => `RD$ ${Number(n ?? 0).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const fechaCorta = (d) => new Date(d).toLocaleString("es-DO", { timeZone: "America/Santo_Domingo", day: "2-digit", month: "2-digit", year: "numeric", hour: "numeric", minute: "2-digit" });

async function imagenComoDato(url) {
  try {
    const r = await fetch(url);
    if (!r.ok) return null;
    const b = await r.blob();
    return await new Promise((ok) => { const fr = new FileReader(); fr.onload = () => ok(fr.result); fr.readAsDataURL(b); });
  } catch { return null; }
}

export async function pdfFactura(f, lineas) {
  const [{ jsPDF }, { default: autoTable }] = await Promise.all([import("jspdf"), import("jspdf-autotable")]);
  const doc = new jsPDF({ unit: "mm", format: "letter" });
  const e = f.empresa ?? {}, c = f.cliente ?? {};
  const ancho = doc.internal.pageSize.getWidth();
  let y = 15;

  // Encabezado: logo + empresa | factura
  let x = 15;
  if (e.logo_path) {
    const img = await imagenComoDato(e.logo_path);
    if (img) { try { doc.addImage(img, 15, y - 2, 22, 22); x = 41; } catch { /* sin logo */ } }
  }
  doc.setFont("helvetica", "bold").setFontSize(14).text(e.nombre ?? "", x, y + 3);
  doc.setFont("helvetica", "normal").setFontSize(9);
  [e.rnc && `RNC: ${e.rnc}`, e.direccion, [e.telefono && `Tel.: ${e.telefono}`, e.whatsapp && `WhatsApp: ${e.whatsapp}`].filter(Boolean).join("  ·  "), e.correo]
    .filter(Boolean).forEach((t, i) => doc.text(t, x, y + 8 + i * 4.2));
  const titulo = (f.tipo_comprobante ? NOMBRE_COMPROBANTE[f.tipo_comprobante] ?? "Factura" : "Factura").toUpperCase();
  doc.setFont("helvetica", "bold").setFontSize(f.ncf ? 12 : 16).text(titulo, ancho - 15, y + 3, { align: "right" });
  let yd = y + 10;
  if (f.ncf) {
    doc.setFontSize(12).text(`${f.tipo_comprobante?.startsWith("E") ? "e-NCF" : "NCF"}: ${f.ncf}`, ancho - 15, yd, { align: "right" }); yd += 5;
    if (f.ncf_vence) { doc.setFont("helvetica", "normal").setFontSize(9).text(`Válido hasta ${dia(f.ncf_vence)}`, ancho - 15, yd, { align: "right" }); yd += 4.5; }
    doc.setFont("helvetica", "normal").setFontSize(9).text(`Factura ${numeroDoc("F", f.numero)}`, ancho - 15, yd, { align: "right" }); yd += 4.5;
  } else {
    doc.setFontSize(12).text(numeroDoc("F", f.numero), ancho - 15, yd, { align: "right" }); yd += 5;
  }
  doc.setFont("helvetica", "normal").setFontSize(9)
    .text(`Conduce ${numeroDoc("C", f.conduce_numero)}`, ancho - 15, yd, { align: "right" })
    .text(fechaCorta(f.fecha), ancho - 15, yd + 4.5, { align: "right" })
    .text(f.condicion === "credito" ? `Crédito · vence ${dia(f.vence)}` : "Contado", ancho - 15, yd + 9, { align: "right" });
  if (f.anulada) doc.setTextColor(185, 28, 28).setFont("helvetica", "bold").text("ANULADA", ancho - 15, yd + 14, { align: "right" }).setTextColor(0);
  y = Math.max(y + 34, yd + 19);

  // Cliente
  doc.setDrawColor(200).line(15, y, ancho - 15, y);
  y += 5;
  doc.setFont("helvetica", "bold").setFontSize(9).text("CLIENTE", 15, y);
  doc.setFont("helvetica", "normal").text(`${c.nombre ?? ""}${c.codigo ? `  (CL-${String(c.codigo).padStart(4, "0")})` : ""}`, 35, y);
  const otros = [c.rnc_cedula && `RNC/Cédula: ${c.rnc_cedula}`, c.telefono && `Tel.: ${c.telefono}`, c.direccion].filter(Boolean);
  otros.forEach((t, i) => doc.text(t, 35, y + 4.5 * (i + 1)));
  y += 4.5 * (otros.length + 1) + 2;

  // Líneas
  autoTable(doc, {
    startY: y,
    head: [["Referencia", "Descripción", "Cant.", "Precio", "Importe"]],
    body: lineas.map((l) => [l.referencia, l.descripcion, String(l.cantidad), dinero(l.precio), dinero(l.importe)]),
    styles: { fontSize: 9, cellPadding: 1.8 },
    headStyles: { fillColor: [39, 39, 42], textColor: 255 },
    columnStyles: { 0: { cellWidth: 38, font: "courier" }, 2: { halign: "right", cellWidth: 14 }, 3: { halign: "right", cellWidth: 30 }, 4: { halign: "right", cellWidth: 32 } },
    margin: { left: 15, right: 15 },
    didParseCell: (d) => { if (d.section === "head" && d.column.index >= 2) d.cell.styles.halign = "right"; },
  });
  y = doc.lastAutoTable.finalY + 6;

  // Totales
  const fila = (t, v, negrita) => {
    doc.setFont("helvetica", negrita ? "bold" : "normal").setFontSize(negrita ? 11 : 9);
    doc.text(t, ancho - 55, y, { align: "right" }).text(v, ancho - 15, y, { align: "right" });
    y += negrita ? 6 : 5;
  };
  for (const x of filasTotales(totalesDe(f), f.descuento_pct)) {
    fila(x.fuerte ? "TOTAL" : x.texto, x.valor < 0 ? `- ${dinero(-x.valor)}` : dinero(x.valor), x.fuerte);
  }

  doc.setFont("helvetica", "normal").setFontSize(8.5).setTextColor(90)
    .text(`Registró el conduce: ${f.registrado_nombre ?? "—"}   ·   Facturó: ${f.facturado_nombre ?? "—"}`, 15, y + 2);
  y += 8;
  if (e.pie_factura) { doc.text(doc.splitTextToSize(e.pie_factura, ancho - 30), 15, y); y += 8; }
  doc.setTextColor(0);

  // e-CF firmado: QR de consulta en la DGII, código de seguridad y fecha de firma (antes del recibido conforme).
  const t = await timbreDe(f);
  if (t) {
    const yq = Math.max(y + 2, 190);
    doc.addImage(t.qr, "PNG", 15, yq, 26, 26);
    doc.setFont("helvetica", "normal").setFontSize(8.5).setTextColor(40)
      .text(`Código de seguridad: ${t.codigo}`, 45, yq + 9)
      .text(`Fecha de firma digital: ${t.fechaFirma}`, 45, yq + 14);
    doc.setFontSize(7.5).setTextColor(120).text("Escanee el código para verificar este comprobante en la DGII.", 45, yq + 19);
    doc.setTextColor(0);
    y = yq + 28;
  }

  // Recibido conforme: firma y sello
  y = Math.max(y + 6, 225);
  doc.setDrawColor(120).roundedRect(15, y, ancho - 30, 34, 2, 2);
  doc.setFont("helvetica", "bold").setFontSize(9).text("RECIBIDO CONFORME", 19, y + 6);
  doc.setFont("helvetica", "normal").setFontSize(9)
    .text("Nombre: ________________________________", 19, y + 15)
    .text("Cédula: ____________________", 19, y + 24)
    .text("Fecha: ____ / ____ / ________", 19, y + 31)
    .text("Firma y sello", ancho - 60, y + 31, { align: "center" });
  doc.line(ancho - 90, y + 26, ancho - 30, y + 26);
  if (!f.ncf) doc.setFontSize(7.5).setTextColor(120).text("Documento sin valor fiscal.", ancho / 2, 272, { align: "center" });
  return doc;
}
