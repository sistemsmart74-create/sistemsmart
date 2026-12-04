// Edge Function "ecf" (AlmacenSmart) · facturación electrónica con certificación propia ante la DGII.
// Acciones (POST JSON, con la sesión del usuario):
//   certificado { p12_base64, clave }      carga el certificado digital de la empresa (permiso fiscal): lo abre para
//                                           comprobar la clave, lo CIFRA con ECF_CLAVE_MAESTRA y guarda sus datos públicos
//   enviar      { envio_id? }              firma y envía a la DGII (un envío o todos los pendientes de la empresa)
//   consultar   { envio_id? }              consulta el trackId de los enviados (o uno)
//   anular      { anulacion_id }           envía una anulación de rango (ANECF)
//   aprobacion  { recibido_id }            envía la aprobación o el rechazo comercial (ACECF) de un e-CF recibido
//   probar_conexion {}                     se autentica con la DGII (semilla firmada → token) y no envía nada
// Secretos (Supabase → Edge Functions → Secrets): ECF_CLAVE_MAESTRA (32 bytes en base64: `openssl rand -base64 32`).
// Deploy (usa ../_shared): supabase functions deploy ecf
import { createClient } from "jsr:@supabase/supabase-js@2";
import forge from "npm:node-forge@1.3.1";
import { SignedXml } from "npm:xml-crypto@6.0.0";
import { xmlAnulacion, xmlAprobacion, xmlEcf, xmlRfce, type DatosEcf } from "../_shared/ecf/xml.ts";
import { b64, cifrar, firmarEcf, firmarXml, leerP12, texto } from "../_shared/ecf/firma.ts";
import { cargarCertificado } from "../_shared/ecf/servidor.ts";
import { type Ambiente, nombreArchivo, soloDigitos } from "../_shared/ecf/formato.ts";
import { ClienteDgii } from "../_shared/ecf/dgii.ts";

const VERSION = 1;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method === "GET") return json({ funcion: "ecf", version: VERSION });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const llamante = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
  const [{ data: empresa }, { data: fiscal }, { data: facturar }] = await Promise.all([
    llamante.rpc("mi_empresa"), llamante.rpc("tengo_permiso", { p_permisos: ["fiscal"] }),
    llamante.rpc("tengo_permiso", { p_permisos: ["fiscal", "facturar"] }),
  ]);
  if (!empresa) return json({ error: "Inicie sesión" }, 401);
  const { data: { user } } = await llamante.auth.getUser();

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Cuerpo inválido" }, 400); }
  const srv = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const accion = String(body.accion ?? "");

  try {
    // ── Cargar el certificado ──
    if (accion === "certificado") {
      if (fiscal !== true) return json({ error: "No tiene permiso para cargar el certificado" }, 403);
      const maestra = Deno.env.get("ECF_CLAVE_MAESTRA");
      if (!maestra) return json({ error: "Falta configurar ECF_CLAVE_MAESTRA en el servidor" }, 500);
      const p12 = b64.de(String(body.p12_base64 ?? ""));
      const clave = String(body.clave ?? "");
      const c = leerP12(p12, clave, forge);
      const { data: emp } = await srv.from("empresas").select("rnc").eq("id", empresa).single();
      if (c.rnc && soloDigitos(emp?.rnc) && c.rnc !== soloDigitos(emp?.rnc)) {
        return json({ error: `El certificado es del RNC ${c.rnc} y la empresa tiene ${emp?.rnc}` }, 400);
      }
      if (c.vence < new Date().toISOString().slice(0, 10)) return json({ error: `El certificado venció el ${c.vence}` }, 400);
      const { error } = await srv.rpc("_ecf_certificado_guardar", {
        p_emp: empresa, p_usuario: user?.id ?? null,
        p: { sujeto: c.sujeto, serie: c.serie, rnc: c.rnc, desde: c.desde, vence: c.vence },
        p_p12: await cifrar(p12, maestra), p_clave: await cifrar(texto.a(clave), maestra),
      });
      if (error) throw new Error(error.message);
      return json({ ok: true, sujeto: c.sujeto, vence: c.vence, rnc: c.rnc });
    }

    const { data: cfg } = await srv.from("ecf_config").select("*").eq("empresa_id", empresa).maybeSingle();
    const ambiente = (cfg?.ambiente ?? "prueba") as Ambiente;
    const cert = await cargarCertificado(srv, Number(empresa));
    const firmar = (xml: string) => firmarXml(xml, cert, SignedXml);
    const dgii = new ClienteDgii(ambiente, firmar);
    const { data: emp } = await srv.from("empresas").select("rnc").eq("id", empresa).single();
    const rnc = soloDigitos(emp?.rnc);

    if (accion === "probar_conexion") {
      if (fiscal !== true) return json({ error: "No tiene permiso" }, 403);
      await dgii.autenticar();
      return json({ ok: true, ambiente });
    }

    // ── Firmar y enviar ──
    if (accion === "enviar") {
      if (facturar !== true) return json({ error: "No tiene permiso para enviar comprobantes" }, 403);
      let q = srv.from("ecf_envios").select("*").eq("empresa_id", empresa).in("estado", ["pendiente", "firmado", "error"]).order("id").limit(50);
      if (body.envio_id) q = q.eq("id", Number(body.envio_id));
      const { data: envios, error } = await q;
      if (error) throw new Error(error.message);
      const resultados = [];
      for (const v of envios ?? []) {
        const guardar = (p: Record<string, unknown>) => srv.rpc("_ecf_resultado", { p_envio: v.id, p: { ...p, ambiente } });
        try {
          const { data: datos, error: e1 } = await srv.rpc("_ecf_datos", { p_documento: v.documento, p_id: v.documento_id });
          if (e1) throw new Error(e1.message);
          const f = firmarEcf(xmlEcf(datos as DatosEcf), cert, SignedXml);
          await guardar({ estado: "firmado", xml: f.xml, codigo_seguridad: f.codigoSeguridad, fecha_firma: f.fechaFirmaIso });
          if (v.modalidad === "rfce") {
            const r = await dgii.enviarRfce(firmar(xmlRfce(datos as DatosEcf, f.codigoSeguridad)), nombreArchivo(rnc, v.encf));
            await guardar({ estado: r.estado, mensajes: r.mensajes, intento: true });
            resultados.push({ id: v.id, encf: v.encf, estado: r.estado });
          } else {
            const r = await dgii.enviarEcf(f.xml, nombreArchivo(rnc, v.encf));
            await guardar({ estado: "enviado", track_id: r.trackId, intento: true });
            resultados.push({ id: v.id, encf: v.encf, estado: "enviado", track_id: r.trackId });
          }
        } catch (e) {
          await guardar({ estado: "error", mensajes: [{ mensaje: (e as Error).message }], intento: true });
          resultados.push({ id: v.id, encf: v.encf, estado: "error", error: (e as Error).message });
        }
      }
      return json({ ok: true, resultados });
    }

    // ── Consultar el resultado ──
    if (accion === "consultar") {
      let q = srv.from("ecf_envios").select("*").eq("empresa_id", empresa).in("estado", ["enviado", "en_proceso"]).not("track_id", "is", null).limit(50);
      if (body.envio_id) q = q.eq("id", Number(body.envio_id));
      const { data: envios } = await q;
      const resultados = [];
      for (const v of envios ?? []) {
        const r = await dgii.consultarEstado(v.track_id);
        await srv.rpc("_ecf_resultado", { p_envio: v.id, p: { estado: r.estado, mensajes: r.mensajes } });
        resultados.push({ id: v.id, encf: v.encf, estado: r.estado });
      }
      return json({ ok: true, resultados });
    }

    // ── Anulación de rango ──
    if (accion === "anular") {
      if (fiscal !== true) return json({ error: "No tiene permiso" }, 403);
      const { data: a } = await srv.from("ecf_anulaciones").select("*").eq("id", Number(body.anulacion_id)).eq("empresa_id", empresa).single();
      if (!a) return json({ error: "La anulación no existe" }, 404);
      const n = (k: number) => `${a.tipo}${String(k).padStart(10, "0")}`;
      const xml = firmar(xmlAnulacion({ rncEmisor: rnc, tipo: a.tipo, desde: n(a.desde), hasta: n(a.hasta), cantidad: a.hasta - a.desde + 1 }));
      const r = await dgii.anularRango(xml, `${rnc}${n(a.desde)}.xml`);
      const estado = /aceptad|anulad/i.test(String(r?.estado ?? "")) ? "aceptada" : "rechazada";
      await srv.from("ecf_anulaciones").update({ estado, respuesta: r }).eq("id", a.id);
      return json({ ok: true, estado, respuesta: r });
    }

    // ── Aprobación comercial de un e-CF recibido ──
    if (accion === "aprobacion") {
      if (fiscal !== true) return json({ error: "No tiene permiso" }, 403);
      const { data: r } = await srv.from("ecf_recibidos").select("*").eq("id", Number(body.recibido_id)).eq("empresa_id", empresa).single();
      if (!r) return json({ error: "El comprobante recibido no existe" }, 404);
      if (r.aprobacion === "pendiente") return json({ error: "Primero apruebe o rechace el comprobante" }, 400);
      const xml = firmar(xmlAprobacion({ rncEmisor: r.rnc_emisor, encf: r.encf, fechaEmision: r.fecha_emision, montoTotal: r.monto_total,
                                         rncComprador: rnc, aprobado: r.aprobacion === "aprobado", motivo: r.aprobacion_motivo }));
      const resp = await dgii.aprobacionComercial(xml, `${rnc}${r.encf}.xml`);
      await srv.from("ecf_recibidos").update({ aprobacion_enviada: true, aprobacion_respuesta: resp }).eq("id", r.id);
      return json({ ok: true, respuesta: resp });
    }

    return json({ error: "Acción desconocida" }, 400);
  } catch (e) {
    return json({ error: (e as Error).message }, 400);
  }
});
