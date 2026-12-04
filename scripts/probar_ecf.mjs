// Prueba la parte de facturación electrónica que no depende de la DGII: arma los XML con el formato e-CF,
// genera un certificado .p12 de prueba, lo lee, lo cifra y descifra, firma (RSA-SHA256 + C14N), verifica la
// firma, saca el código de seguridad y el QR, y recorre el cliente de la DGII contra un servidor simulado.
// Uso: node scripts/probar_ecf.mjs   (Node 22.18+ ejecuta los .ts directamente)
import forge from "node-forge";
import { SignedXml } from "xml-crypto";
import { DOMParser } from "@xmldom/xmldom";
import { xmlEcf, xmlRfce, xmlAcuse, xmlAprobacion, xmlAnulacion, leerEcf } from "../supabase/functions/_shared/ecf/xml.ts";
import { firmarEcf, firmarXml, verificarFirma, leerP12, cifrar, descifrar, texto } from "../supabase/functions/_shared/ecf/firma.ts";
import { urlTimbre, fechaDgii, monto, codigoSeguridad, estadoDesdeDgii } from "../supabase/functions/_shared/ecf/formato.ts";
import { ClienteDgii } from "../supabase/functions/_shared/ecf/dgii.ts";

let bien = 0, mal = 0;
const ok = (c, m, d = "") => { if (c) { bien++; console.log(`  ok   ${m}`); } else { mal++; console.log(`  MAL  ${m} ${d}`); } };

// ── Certificado de prueba (como el que entrega una entidad certificadora, con el RNC en el sujeto) ──
const llaves = forge.pki.rsa.generateKeyPair(2048);
const cert = forge.pki.createCertificate();
cert.publicKey = llaves.publicKey;
cert.serialNumber = "0a1b2c";
cert.validity.notBefore = new Date();
cert.validity.notAfter = new Date(Date.now() + 365 * 86400000);
const sujeto = [{ name: "commonName", value: "EMPRESA DEMO SRL" }, { shortName: "OU", value: "RNC 101000001" }, { name: "countryName", value: "DO" }];
cert.setSubject(sujeto); cert.setIssuer(sujeto);
cert.sign(llaves.privateKey, forge.md.sha256.create());
const p12 = forge.asn1.toDer(forge.pkcs12.toPkcs12Asn1(llaves.privateKey, [cert], "clave-secreta", { algorithm: "3des" })).getBytes();
const bytes = Uint8Array.from(p12, (c) => c.charCodeAt(0));

console.log("Certificado");
let c;
try { leerP12(bytes, "otra", forge); ok(false, "Clave equivocada da error"); } catch (e) { ok(/contraseña/.test(e.message), "Clave equivocada: error claro", e.message); }
c = leerP12(bytes, "clave-secreta", forge);
ok(c.clavePem.includes("PRIVATE KEY") && c.certPem.includes("CERTIFICATE"), "Lee la llave privada y el certificado del .p12");
ok(c.rnc === "101000001" && c.serie === "0a1b2c", "Saca el RNC del sujeto y la serie", `${c.rnc} ${c.serie}`);
ok(c.vence > c.desde, "Saca las fechas de vigencia", `${c.desde} → ${c.vence}`);
const maestra = Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64");
const guardado = await cifrar(bytes, maestra);
ok(!guardado.includes("clave-secreta") && (await descifrar(guardado, maestra)).length === bytes.length, "Cifra y descifra el .p12 (AES-GCM)");
const claveCif = await cifrar(texto.a("clave-secreta"), maestra);
ok(texto.de(await descifrar(claveCif, maestra)) === "clave-secreta", "Cifra y descifra la contraseña");
try { await descifrar(guardado, Buffer.from(new Uint8Array(32)).toString("base64")); ok(false, "Otra clave maestra no descifra"); }
catch { ok(true, "Con otra clave maestra no se puede descifrar"); }

// ── Datos como los devuelve _ecf_datos (factura de crédito fiscal con descuento e ITBIS) ──
const datos = {
  documento: "factura", id: 7, tipo: "E31", encf: "E310000000001", fecha_vence_secuencia: "2027-12-31", fecha_emision: "2026-12-03",
  indicador_monto_gravado: 0, tipo_ingresos: "01", tipo_pago: 1, fecha_limite_pago: null,
  formas_pago: [{ forma: 1, monto: 300 }, { forma: 2, monto: 125.2 }],
  emisor: { rnc: "1-01-00000-1", razon_social: "Empresa Demo & Cía", direccion: "Av. Principal #1", telefono: "8095550000", correo: "a@b.do" },
  comprador: { rnc: "130123456", razon_social: "Taller <El Primo>" },
  items: [
    { linea: 1, nombre: "BUMPER DELANTERO", cantidad: 1, precio: 200, importe: 200, descuento: 20, monto: 180, indicador_facturacion: 1 },
    { linea: 2, nombre: "FARO", cantidad: 2, precio: 100, importe: 200, descuento: 20, monto: 180, indicador_facturacion: 1 },
  ],
  totales: { monto_gravado: 360, monto_exento: 0, itbis_tasa: 18, itbis: 64.8, monto_total: 424.8 },
  referencia: null,
};

console.log("XML del e-CF");
const xml = xmlEcf(datos);
const doc = new DOMParser().parseFromString(xml, "text/xml");
const t = (n) => doc.getElementsByTagName(n)[0]?.textContent;
ok(doc.documentElement.nodeName === "ECF", "Raíz ECF y XML bien formado");
ok(t("TipoeCF") === "31" && t("eNCF") === "E310000000001" && t("Version") === "1.0", "IdDoc: tipo 31 y e-NCF");
ok(t("RNCEmisor") === "101000001" && t("RNCComprador") === "130123456", "RNC sin guiones");
ok(t("FechaEmision") === "03-12-2026" && t("FechaVencimientoSecuencia") === "31-12-2027", "Fechas dd-MM-aaaa");
ok(t("RazonSocialEmisor") === "Empresa Demo & Cía" && xml.includes("&amp;") && xml.includes("&lt;El Primo&gt;"), "Escapa & y < >");
ok(t("TelefonoEmisor") === "809-555-0000", "Teléfono con el formato 809-000-0000");
ok(doc.getElementsByTagName("FormaDePago").length === 2 && t("MontoPago") === "300.00", "Formas de pago");
ok(t("MontoGravadoTotal") === "360.00" && t("ITBIS1") === "18" && t("TotalITBIS") === "64.80" && t("MontoTotal") === "424.80", "Totales con ITBIS");
ok(doc.getElementsByTagName("Item").length === 2 && t("DescuentoMonto") === "20.00" && t("MontoItem") === "180.00", "Líneas con descuento");
const orden = ["Encabezado", "DetallesItems"].map((n) => xml.indexOf(`<${n}>`));
ok(orden[0] < orden[1] && xml.indexOf("<Emisor>") < xml.indexOf("<Comprador>") && xml.indexOf("<Comprador>") < xml.indexOf("<Totales>"), "Elementos en el orden del esquema");
const consumo = xmlEcf({ ...datos, tipo: "E32", encf: "E320000000005", comprador: { razon_social: "Carlos (de paso)" },
  items: [{ ...datos.items[0], descuento: 0, monto: 200, indicador_facturacion: 4 }],
  totales: { monto_gravado: 0, monto_exento: 200, itbis_tasa: null, itbis: 0, monto_total: 200 } });
ok(!consumo.includes("<RNCComprador>") && consumo.includes("<MontoExento>200.00</MontoExento>") && !consumo.includes("ITBIS1"), "Consumo exento sin RNC del comprador");
const nota = xmlEcf({ ...datos, tipo: "E34", encf: "E340000000001", referencia: { ncf_modificado: "E310000000001", fecha_ncf_modificado: "2026-12-03", codigo_modificacion: 3, razon: "Devolución" } });
ok(nota.includes("<NCFModificado>E310000000001</NCFModificado>") && !nota.includes("FechaVencimientoSecuencia"), "Nota de crédito con información de referencia");
try { xmlEcf({ ...datos, items: [] }); ok(false, "Sin líneas da error"); } catch (e) { ok(/líneas/.test(e.message), "Sin líneas: error claro"); }

console.log("Firma");
const f = firmarEcf(xml, c, SignedXml, new Date("2026-12-03T18:05:09Z"));
ok(f.fechaFirma === "03-12-2026 14:05:09", "FechaHoraFirma en hora de República Dominicana", f.fechaFirma);
ok(f.xml.includes("<FechaHoraFirma>03-12-2026 14:05:09</FechaHoraFirma><Signature"), "FechaHoraFirma justo antes de la firma");
ok(/<SignatureMethod Algorithm="http:\/\/www.w3.org\/2001\/04\/xmldsig-more#rsa-sha256"/.test(f.xml) && f.xml.includes("xmlenc#sha256"), "RSA-SHA256 y digest SHA-256");
ok(f.xml.includes('<Reference URI="">') && f.xml.includes("enveloped-signature") && f.xml.includes("<X509Certificate>"), "Firma envolvente con el certificado X509");
ok(f.codigoSeguridad.length === 6 && f.codigoSeguridad === codigoSeguridad(f.xml), "Código de seguridad de 6 caracteres", f.codigoSeguridad);
ok(verificarFirma(f.xml, SignedXml, DOMParser), "La firma verifica");
ok(!verificarFirma(f.xml.replace("424.80", "999.80"), SignedXml, DOMParser), "Si se cambia un monto, la firma ya no verifica");
const rfce = firmarXml(xmlRfce({ ...datos, encf: "E320000000005" }, f.codigoSeguridad), c, SignedXml);
ok(rfce.includes("<RFCE>") && rfce.includes(`<CodigoSeguridadeCF>${f.codigoSeguridad}</CodigoSeguridadeCF>`) && verificarFirma(rfce, SignedXml, DOMParser), "Resumen RFCE firmado con el código del e-CF");
ok(verificarFirma(firmarXml(xmlAcuse({ rncEmisor: "130123456", rncComprador: "101000001", encf: "E310000000099", recibido: true }), c, SignedXml), SignedXml, DOMParser), "Acuse de recibo (ARECF) firmado");
ok(xmlAprobacion({ rncEmisor: "1", encf: "E31", fechaEmision: "2026-12-01", montoTotal: 5, rncComprador: "2", aprobado: false, motivo: "Precio" }).includes("<Estado>2</Estado><DetalleMotivoRechazo>Precio"), "Rechazo comercial (ACECF) con motivo");
ok(xmlAnulacion({ rncEmisor: "101000001", tipo: "E32", desde: "E320000000010", hasta: "E320000000020", cantidad: 11 }).includes("<CantidadeNCFAnulados>11</CantidadeNCFAnulados>"), "Anulación de rango (ANECF)");
const leido = leerEcf(f.xml);
ok(leido.encf === "E310000000001" && leido.rnc_emisor === "101000001" && leido.fecha_emision === "2026-12-03" && leido.monto_total === "424.80", "Lee un e-CF recibido");

console.log("QR y formato");
const qr = urlTimbre({ ambiente: "certificacion", rncEmisor: "101000001", rncComprador: "130123456", encf: "E310000000001", fechaEmision: "2026-12-03",
  montoTotal: 424.8, fechaFirma: f.fechaFirma, codigoSeguridad: f.codigoSeguridad });
ok(qr.startsWith("https://ecf.dgii.gov.do/certecf/ConsultaTimbre?RncEmisor=101000001&RncComprador=130123456&ENCF=E310000000001&FechaEmision=03-12-2026&MontoTotal=424.80&FechaFirma=03-12-2026%2014%3A05%3A09"), "QR del timbre", qr);
ok(urlTimbre({ ambiente: "produccion", rncEmisor: "101000001", encf: "E320000000005", fechaEmision: "2026-12-03", montoTotal: 200, fechaFirma: "", codigoSeguridad: "abc123" })
     .startsWith("https://fc.dgii.gov.do/ecf/ConsultaTimbreFC?"), "QR de consumo menor de 250,000 (resumen)");
ok(monto(1) === "1.00" && monto(2.005) === "2.01" && fechaDgii("2026-01-05") === "05-01-2026", "Montos y fechas");
ok(estadoDesdeDgii("Aceptado Condicional") === "aceptado_condicional" && estadoDesdeDgii("Rechazado") === "rechazado" && estadoDesdeDgii("En Proceso") === "en_proceso", "Estados de la DGII");

console.log("Cliente DGII (servidor simulado)");
const llamadas = [];
const falso = async (url, init = {}) => {
  llamadas.push(`${init.method ?? "GET"} ${url.replace(/^https:\/\/[^/]+/, "")}`);
  const r = (b) => new Response(typeof b === "string" ? b : JSON.stringify(b), { status: 200 });
  if (url.endsWith("/Semilla")) return r('<?xml version="1.0" encoding="utf-8"?><SemillaModel><valor>abc</valor><fecha>2026-12-03</fecha></SemillaModel>');
  if (url.endsWith("/ValidarSemilla")) {
    const firmada = await init.body.get("xml").text();
    return verificarFirma(firmada, SignedXml, DOMParser) ? r({ token: "TOKEN-1", expira: "x" }) : new Response('{"mensaje":"firma"}', { status: 400 });
  }
  if (url.includes("/recepcion/api/FacturasElectronicas")) {
    if (init.headers?.Authorization !== "Bearer TOKEN-1") return new Response("{}", { status: 401 });
    return r({ trackId: "TRK-99" });
  }
  if (url.includes("/Consultas/Estado")) return r({ estado: "Aceptado", mensajes: [] });
  if (url.includes("/recepcionfc/")) return r({ estado: "Aceptado", codigo: 1 });
  return new Response("no", { status: 404 });
};
const dgii = new ClienteDgii("prueba", (x) => firmarXml(x, c, SignedXml), falso);
const env = await dgii.enviarEcf(f.xml, "101000001E310000000001.xml");
ok(env.trackId === "TRK-99", "Autentica (semilla firmada → token) y envía el e-CF");
ok((await dgii.consultarEstado(env.trackId)).estado === "aceptado", "Consulta el estado con el trackId");
await dgii.enviarEcf(f.xml, "x.xml");
ok(llamadas.filter((l) => l.endsWith("/Semilla")).length === 1, "Reutiliza el token (una sola autenticación)");
ok((await dgii.enviarRfce(rfce, "x.xml")).estado === "aceptado", "Resumen de consumo a fc.dgii.gov.do");
ok(llamadas.every((l) => l.includes("/testecf/")), "Ambiente de prueba → /testecf/");

console.log(`\nprobar_ecf: ${bien} de ${bien + mal} bien`);
process.exit(mal ? 1 : 0);
