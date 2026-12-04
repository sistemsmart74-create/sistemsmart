// Edge Function "ecf-receptor" (AlmacenSmart) · servicios PÚBLICOS que la DGII y los proveedores llaman para
// entregar e-CF a la empresa (la empresa registra estas direcciones en la Oficina Virtual de la DGII):
//   GET  /ecf-receptor/<empresa>/fe/autenticacion/api/semilla               semilla para autenticarse
//   POST /ecf-receptor/<empresa>/fe/autenticacion/api/validacioncertificado semilla firmada → token
//   POST /ecf-receptor/<empresa>/fe/recepcion/api/ecf                       recibe un e-CF → acuse de recibo firmado (ARECF)
//   POST /ecf-receptor/<empresa>/fe/aprobacioncomercial/api/ecf             aprobación comercial de una factura NUESTRA
// <empresa> = código de la empresa (empresas.slug). Sin sesión de Supabase (verify_jwt = false al publicarla).
// Secretos: ECF_CLAVE_MAESTRA (la misma de "ecf") y ECF_TOKEN_SECRETO (para firmar los tokens que entrega).
// Deploy: supabase functions deploy ecf-receptor --no-verify-jwt
import { createClient } from "jsr:@supabase/supabase-js@2";
import { SignedXml } from "npm:xml-crypto@6.0.0";
import { DOMParser } from "npm:@xmldom/xmldom@0.9.8";
import { leerEcf, xmlAcuse } from "../_shared/ecf/xml.ts";
import { firmarXml, verificarFirma } from "../_shared/ecf/firma.ts";
import { soloDigitos } from "../_shared/ecf/formato.ts";
import { cargarCertificado } from "../_shared/ecf/servidor.ts";

const xmlResp = (body: string, status = 200) => new Response(body, { status, headers: { "Content-Type": "application/xml" } });
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

async function hmac(datos: string) {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(Deno.env.get("ECF_TOKEN_SECRETO") ?? ""),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(datos)))));
}
async function tokenValido(auth: string | null, slug: string) {
  const [datos, firma] = (auth ?? "").replace(/^Bearer\s+/i, "").split(".");
  if (!datos || !firma || firma !== await hmac(datos)) return false;
  const [s, vence] = atob(datos).split("|");
  return s === slug && Number(vence) > Date.now();
}
async function leerXml(req: Request) {
  const tipo = req.headers.get("content-type") ?? "";
  if (tipo.includes("multipart")) {
    const f = (await req.formData()).get("xml");
    return f instanceof File ? await f.text() : String(f ?? "");
  }
  return await req.text();
}

Deno.serve(async (req) => {
  const partes = new URL(req.url).pathname.split("/").filter(Boolean);
  const i = partes.indexOf("ecf-receptor");
  const slug = partes[i + 1] ?? "";
  const ruta = partes.slice(i + 2).join("/").toLowerCase();
  const srv = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: emp } = await srv.from("empresas").select("id, rnc").eq("slug", slug).maybeSingle();
  if (!emp) return json({ error: "Empresa no encontrada" }, 404);

  try {
    if (ruta === "fe/autenticacion/api/semilla" && req.method === "GET") {
      const valor = crypto.randomUUID().replace(/-/g, "");
      return xmlResp(`<?xml version="1.0" encoding="utf-8"?><SemillaModel><valor>${valor}</valor><fecha>${new Date().toISOString()}</fecha></SemillaModel>`);
    }
    if (ruta === "fe/autenticacion/api/validacioncertificado" && req.method === "POST") {
      const xml = await leerXml(req);
      if (!verificarFirma(xml, SignedXml, DOMParser)) return json({ error: "Firma no válida" }, 401);
      const datos = btoa(`${slug}|${Date.now() + 60 * 60 * 1000}`);
      return json({ token: `${datos}.${await hmac(datos)}`, expira: new Date(Date.now() + 3600000).toISOString() });
    }
    if (!(await tokenValido(req.headers.get("authorization"), slug))) return json({ error: "Token no válido" }, 401);

    if (ruta === "fe/recepcion/api/ecf" && req.method === "POST") {
      const xml = await leerXml(req);
      const d = leerEcf(xml);
      const nuestro = soloDigitos(emp.rnc);
      const firmaOk = verificarFirma(xml, SignedXml, DOMParser);
      const paraNosotros = soloDigitos(d.rnc_comprador) === nuestro;
      const recibido = firmaOk && paraNosotros && !!d.encf;
      await srv.rpc("_ecf_recibido_registrar", { p_emp: emp.id, p: { ...d, xml, acuse: recibido ? "recibido" : "no_recibido",
        acuse_motivo: !firmaOk ? "Firma no válida" : !paraNosotros ? "No es para este RNC" : null } });
      const cert = await cargarCertificado(srv, emp.id);
      // Motivos de no recibido (DGII): 1 error de especificación, 2 error de firma, 4 RNC comprador no corresponde.
      const acuse = xmlAcuse({ rncEmisor: d.rnc_emisor ?? "", rncComprador: nuestro, encf: d.encf ?? "", recibido,
                               motivo: !firmaOk ? 2 : !paraNosotros ? 4 : 1 });
      return xmlResp(firmarXml(acuse, cert, SignedXml));
    }
    if (ruta === "fe/aprobacioncomercial/api/ecf" && req.method === "POST") {
      const xml = await leerXml(req);
      const encf = xml.match(/<eNCF>([^<]+)</)?.[1];
      const estado = xml.match(/<Estado>([^<]+)</)?.[1];
      const { data: v } = await srv.from("ecf_envios").select("id, mensajes").eq("empresa_id", emp.id).eq("encf", encf ?? "").maybeSingle();
      if (v) await srv.rpc("_ecf_resultado", { p_envio: v.id, p: { mensajes: [...(v.mensajes ?? []),
        { aprobacion_comercial: estado === "1" ? "aprobada" : "rechazada", motivo: xml.match(/<DetalleMotivoRechazo>([^<]+)</)?.[1] ?? null,
          recibida_en: new Date().toISOString() }] } });
      return json({ ok: true });
    }
    return json({ error: "Ruta no encontrada" }, 404);
  } catch (e) {
    return json({ error: (e as Error).message }, 400);
  }
});
