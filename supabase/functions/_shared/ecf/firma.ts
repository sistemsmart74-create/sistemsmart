// e-CF · firma XMLDSig (RSA-SHA256, C14N, firma envolvente con el certificado X509) y lectura del certificado .p12.
// Las librerías llegan por parámetro (xml-crypto y node-forge): la Edge Function las importa con "npm:" y las
// pruebas en Node desde node_modules.
import { codigoSeguridad, fechaHoraDgii } from "./formato.ts";
import { conFechaFirma } from "./xml.ts";

export interface Certificado { clavePem: string; certPem: string; sujeto: string; serie: string; rnc: string | null; desde: string; vence: string }

// deno-lint-ignore no-explicit-any
type Libreria = any;

/** Firma un XML (el documento completo; la firma va como último hijo de la raíz). */
export function firmarXml(xml: string, cert: Pick<Certificado, "clavePem" | "certPem">, SignedXml: Libreria): string {
  const sig = new SignedXml({
    privateKey: cert.clavePem,
    publicCert: cert.certPem,
    signatureAlgorithm: "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256",
    canonicalizationAlgorithm: "http://www.w3.org/TR/2001/REC-xml-c14n-20010315",
  });
  sig.addReference({
    xpath: "/*",
    uri: "",
    isEmptyUri: true,
    digestAlgorithm: "http://www.w3.org/2001/04/xmlenc#sha256",
    transforms: ["http://www.w3.org/2000/09/xmldsig#enveloped-signature"],
  });
  sig.computeSignature(xml.replace(/^<\?xml[^>]*\?>/, ""), { location: { reference: "/*", action: "append" } });
  return `<?xml version="1.0" encoding="utf-8"?>${sig.getSignedXml()}`;
}

/** Firma un e-CF: le pone FechaHoraFirma, lo firma y saca el código de seguridad. */
export function firmarEcf(xml: string, cert: Pick<Certificado, "clavePem" | "certPem">, SignedXml: Libreria, ahora = new Date()) {
  const fecha = fechaHoraDgii(ahora);
  const firmado = firmarXml(conFechaFirma(xml, fecha), cert, SignedXml);
  return { xml: firmado, fechaFirma: fecha, fechaFirmaIso: ahora.toISOString(), codigoSeguridad: codigoSeguridad(firmado) };
}

/** Comprueba la firma de un XML con el certificado que trae adentro (semilla firmada, e-CF recibido). */
export function verificarFirma(xml: string, SignedXml: Libreria, DOMParser: Libreria): boolean {
  const doc = new DOMParser().parseFromString(xml, "text/xml");
  const nodo = doc.getElementsByTagNameNS("http://www.w3.org/2000/09/xmldsig#", "Signature")[0];
  if (!nodo) return false;
  const cert = xml.match(/<(?:\w+:)?X509Certificate>([^<]+)</)?.[1]?.replace(/\s/g, "");
  if (!cert) return false;
  const sig = new SignedXml({ publicCert: `-----BEGIN CERTIFICATE-----\n${cert.match(/.{1,64}/g)!.join("\n")}\n-----END CERTIFICATE-----\n` });
  sig.loadSignature(nodo);
  try { return sig.checkSignature(xml.replace(/^<\?xml[^>]*\?>/, "")); } catch { return false; }
}

/** Abre el .p12 con su clave: llave privada, certificado y sus datos. Error claro si la clave no es. */
export function leerP12(bytes: Uint8Array, clave: string, forge: Libreria): Certificado {
  let p12;
  try {
    const der = forge.util.binary.raw.encode(bytes);
    p12 = forge.pkcs12.pkcs12FromAsn1(forge.asn1.fromDer(der), clave);
  } catch {
    throw new Error("No se pudo abrir el certificado: revise el archivo .p12 y su contraseña");
  }
  const bolsasCert = p12.getBags({ bagType: forge.pki.oids.certBag })[forge.pki.oids.certBag] ?? [];
  const bolsasClave = (p12.getBags({ bagType: forge.pki.oids.pkcs8ShroudedKeyBag })[forge.pki.oids.pkcs8ShroudedKeyBag] ?? [])
    .concat(p12.getBags({ bagType: forge.pki.oids.keyBag })[forge.pki.oids.keyBag] ?? []);
  const llave = bolsasClave[0]?.key;
  // El certificado de la empresa es el que corresponde a la llave (el .p12 puede traer la cadena).
  const cert = bolsasCert.map((b: Libreria) => b.cert).find((c: Libreria) =>
    llave && c.publicKey.n && c.publicKey.n.equals(llave.n)) ?? bolsasCert[0]?.cert;
  if (!llave || !cert) throw new Error("El archivo no trae la llave privada y el certificado");
  const sujeto = cert.subject.attributes.map((a: Libreria) => `${a.shortName ?? a.name}=${a.value}`).join(", ");
  const rnc = sujeto.match(/\b(\d{11}|\d{9})\b/)?.[1] ?? null;
  return {
    clavePem: forge.pki.privateKeyToPem(llave),
    certPem: forge.pki.certificateToPem(cert),
    sujeto, serie: cert.serialNumber, rnc,
    desde: cert.validity.notBefore.toISOString().slice(0, 10),
    vence: cert.validity.notAfter.toISOString().slice(0, 10),
  };
}

// ── Cifrado del certificado guardado (AES-256-GCM, clave maestra del servidor en base64) ──
const b64 = {
  de: (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0)),
  a: (b: Uint8Array) => { let s = ""; for (const x of b) s += String.fromCharCode(x); return btoa(s); },
};
async function llaveMaestra(claveB64: string) {
  const k = b64.de(claveB64);
  if (k.length !== 32) throw new Error("La clave maestra ECF_CLAVE_MAESTRA debe tener 32 bytes en base64");
  return crypto.subtle.importKey("raw", k, "AES-GCM", false, ["encrypt", "decrypt"]);
}
export async function cifrar(datos: Uint8Array, claveB64: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const c = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await llaveMaestra(claveB64), datos));
  const r = new Uint8Array(iv.length + c.length); r.set(iv); r.set(c, iv.length);
  return b64.a(r);
}
export async function descifrar(texto: string, claveB64: string): Promise<Uint8Array> {
  const r = b64.de(texto);
  return new Uint8Array(await crypto.subtle.decrypt({ name: "AES-GCM", iv: r.slice(0, 12) }, await llaveMaestra(claveB64), r.slice(12)));
}
export const texto = { a: (s: string) => new TextEncoder().encode(s), de: (b: Uint8Array) => new TextDecoder().decode(b) };
export { b64 };
