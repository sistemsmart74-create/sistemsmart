import { useEffect, useState } from "react";
import { MODO_DEMO, db, llamarFuncion, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace } from "../lib/ruta";
import { dia, fecha, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Pildoras, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { xmlEcf } from "../../../supabase/functions/_shared/ecf/xml.ts";
import { timbreDe } from "./timbre";

// FACTURACIÓN ELECTRÓNICA (e-CF, certificación propia ante la DGII · migración 0013 y Edge Functions ecf / ecf-receptor).
// Preparación: lista de lo que falta (lo que se pide a la empresa), certificado, ambiente y receptor.
// Envíos: la cola de e-CF con su estado en la DGII. Recibidos: e-CF de proveedores (aprobación comercial).

const ANTE = "Finanzas · Comprobantes fiscales";
export const ESTADOS_ECF = {
  pendiente: ["Pendiente", "aviso"], firmado: ["Firmado", "aviso"], enviado: ["Enviado", "gris"], en_proceso: ["En proceso", "gris"],
  aceptado: ["Aceptado", "ok"], aceptado_condicional: ["Aceptado condicional", "ok"], rechazado: ["Rechazado", "error"], error: ["Error", "error"],
};
const AMBIENTES = {
  prueba: ["Prueba (TesteCF)", "Para probar la conexión. Los comprobantes no tienen valor."],
  certificacion: ["Certificación (CerteCF)", "El set de pruebas que pide la DGII para autorizar al sistema como emisor."],
  produccion: ["Producción (eCF)", "Comprobantes con valor fiscal. Solo después de que la DGII apruebe la certificación."],
};
export const EstadoEcf = ({ estado }) => {
  const [t, tono] = ESTADOS_ECF[estado] ?? [estado, "gris"];
  return <Insignia tono={tono}>{t}</Insignia>;
};
const urlReceptor = (slug) => `${import.meta.env.VITE_SUPABASE_URL ?? "https://<proyecto>.supabase.co"}/functions/v1/ecf-receptor/${slug}`;

function Paso({ ok, titulo, children, accion }) {
  return (
    <li className="flex gap-3 border-b border-borde px-4 py-3 last:border-0">
      <span className={`mt-0.5 grid h-6 w-6 shrink-0 place-items-center rounded-full ${ok ? "bg-emerald-100 text-emerald-700" : "bg-amber-100 text-amber-700"}`}>
        <Icono nombre={ok ? "ok" : "aviso"} />
      </span>
      <div className="min-w-0 flex-1">
        <div className="font-medium">{titulo}</div>
        <div className="text-sm text-suave">{children}</div>
      </div>
      {accion && <div className="shrink-0 self-center">{accion}</div>}
    </li>
  );
}

/** Preparación: qué falta, certificado, ambiente, receptor y anulación de rangos. */
export function EcfPreparacion() {
  const { puede, perfil, empresa } = useSesion();
  const [e, setE] = useState(null);
  const [error, setError] = useState("");
  const [cert, setCert] = useState(false);
  const [aviso, setAviso] = useState("");
  const cargar = () => q(db.rpc("ecf_estado")).then(setE).catch((x) => setError(x.message));
  useEffect(() => { cargar(); }, []);

  async function ambiente(a) {
    setError("");
    try { await q(db.rpc("ecf_config_guardar", { p_ambiente: a, p_url_receptor: urlReceptor(empresa.slug) })); cargar(); } catch (x) { setError(x.message); }
  }
  async function probar() {
    setError(""); setAviso("");
    try { await llamarFuncion("ecf", { accion: "probar_conexion" }); setAviso("Conexión con la DGII correcta: el certificado se aceptó y se obtuvo el token."); }
    catch (x) { setError(x.message); }
  }
  if (!e) return <><MensajeError>{error}</MensajeError><Cargando /></>;
  const sec = e.secuencias ?? {};
  const faltan = [e.activado, e.rnc && e.razon_social && e.direccion, e.certificado_vigente && e.certificado_rnc_coincide,
                  sec.E31 > 0 && sec.E32 > 0 && sec.E34 > 0].filter((x) => !x).length;
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={e.certificado_vigente && puede("fiscal") && <button className="btn-secundario" onClick={probar}><Icono nombre="enviar" />Probar conexión con la DGII</button>}>
        Facturación electrónica
      </Titulo>
      <p className="-mt-3 mb-4 max-w-3xl text-sm text-suave">
        Emisión con certificación propia: el sistema arma cada comprobante con el formato de la DGII, lo firma con el certificado digital de la empresa y lo envía.
        Cuando todo lo de abajo esté en verde, solo queda pasar el set de pruebas de certificación y luego producción.
      </p>
      {MODO_DEMO && <Aviso titulo="Vista previa">Aquí no hay conexión con la DGII ni se cargan certificados: se ve la preparación, la cola y el XML de cada comprobante.</Aviso>}
      <MensajeError>{error}</MensajeError>
      {aviso && <Aviso tono="ok">{aviso}</Aviso>}
      <div className="grid gap-4 lg:grid-cols-[1fr_340px]">
        <section className="tarjeta">
          <div className="flex items-center justify-between border-b border-borde px-4 py-3">
            <h2 className="font-semibold">Lo que se necesita</h2>
            {faltan === 0 ? <Insignia tono="ok">Listo para certificar</Insignia> : <Insignia tono="aviso">Faltan {faltan}</Insignia>}
          </div>
          <ul>
            <Paso ok={e.activado} titulo="Comprobantes electrónicos activados">
              Lo activa el administrador de la plataforma (opciones fiscales de la empresa: comprobantes «electrónico»).
            </Paso>
            <Paso ok={e.rnc && e.razon_social && e.direccion} titulo="Datos del emisor: RNC, razón social y dirección"
              accion={perfil?.es_admin && <Enlace a="/configuracion" className="btn-fantasma text-sm">Completar</Enlace>}>
              Salen en cada e-CF tal como están registrados en la DGII.{!e.direccion && " Falta la dirección."}{!e.rnc && " Falta el RNC."}
            </Paso>
            <Paso ok={e.certificado_vigente && e.certificado_rnc_coincide} titulo="Certificado digital para procesos tributarios (.p12) y su contraseña"
              accion={puede("fiscal") && <button className="btn-secundario text-sm" onClick={() => setCert(true)}>{e.certificado ? "Reemplazar" : "Cargar"}</button>}>
              {e.certificado
                ? <>{e.certificado_sujeto} · vence el {dia(e.certificado_vence)}{!e.certificado_vigente && " (VENCIDO)"}{!e.certificado_rnc_coincide && " · no es del RNC de la empresa"}</>
                : "Lo emite una entidad certificadora autorizada (Avansi, Cámara de Comercio de Santo Domingo…) a nombre de la empresa. Si ya factura e-CF con otro proveedor, pida el mismo archivo."}
            </Paso>
            <Paso ok={sec.E31 > 0 && sec.E32 > 0 && sec.E34 > 0} titulo="Secuencias de e-NCF autorizadas (E31, E32, E34)"
              accion={<Enlace a="/finanzas/fiscal/secuencias" className="btn-fantasma text-sm">Secuencias</Enlace>}>
              Disponibles: E31 {sec.E31 ?? 0} · E32 {sec.E32 ?? 0} · E34 {sec.E34 ?? 0}. Si viene de otro proveedor, registre cada rango
              empezando en el número siguiente al último que usó (para no repetir ni saltar).
            </Paso>
            <Paso ok={!!e.url_receptor} titulo="Dirección para recibir e-CF de proveedores">
              Regístrela en la Oficina Virtual de la DGII (recepción, aprobación comercial y autenticación):
              <code className="mt-1 block break-all rounded bg-zinc-100 px-2 py-1 text-xs text-zinc-800">{urlReceptor(empresa?.slug)}</code>
            </Paso>
            <Paso ok titulo="Acceso a la Oficina Virtual de la DGII (lo hace la empresa)">
              Para solicitar las secuencias, registrar las direcciones del receptor, iniciar la certificación y, si viene de otro proveedor, avisar el cambio de sistema.
            </Paso>
          </ul>
        </section>
        <div className="grid content-start gap-4">
          <section className="tarjeta p-4">
            <h2 className="mb-2 font-semibold">Ambiente</h2>
            <div className="grid gap-2">
              {Object.entries(AMBIENTES).map(([k, [t, d]]) => (
                <label key={k} className={`flex cursor-pointer gap-3 rounded-lg border p-3 ${e.ambiente === k ? "border-zinc-900 bg-zinc-50" : "border-borde"}`}>
                  <input type="radio" name="amb" checked={e.ambiente === k} disabled={!puede("fiscal")} onChange={() => ambiente(k)} />
                  <span><span className="block text-sm font-medium">{t}</span><span className="text-xs text-suave">{d}</span></span>
                </label>
              ))}
            </div>
          </section>
          <section className="tarjeta grid grid-cols-3 divide-x divide-borde text-center">
            {[["Por enviar", e.pendientes], ["Aceptados", e.aceptados], ["Rechazados", e.rechazados]].map(([t, n]) => (
              <Enlace key={t} a="/finanzas/fiscal/ecf/envios" className="p-3 hover:bg-zinc-50"><div className="text-xl font-semibold tabular-nums">{n}</div><div className="rotulo">{t}</div></Enlace>
            ))}
          </section>
        </div>
      </div>
      {puede("fiscal") && <Anulaciones />}
      {cert && <CargarCertificado onCerrar={() => setCert(false)} onListo={() => { setCert(false); cargar(); }} />}
    </>
  );
}

function CargarCertificado({ onCerrar, onListo }) {
  const [archivo, setArchivo] = useState(null);
  const [clave, setClave] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  async function subir() {
    setError(""); setOcupado(true);
    try {
      const bytes = new Uint8Array(await archivo.arrayBuffer());
      let s = ""; for (const b of bytes) s += String.fromCharCode(b);
      await llamarFuncion("ecf", { accion: "certificado", p12_base64: btoa(s), clave });
      onListo();
    } catch (x) { setError(x.message); } finally { setOcupado(false); }
  }
  return (
    <Ventana titulo="Certificado digital de la empresa" onCerrar={onCerrar} ancho="max-w-lg">
      <p className="mb-4 text-sm text-suave">El archivo y la contraseña se guardan cifrados en el servidor; nadie los puede descargar desde el sistema. Se comprueba que la contraseña abre el certificado, que está vigente y que es del RNC de la empresa.</p>
      <div className="grid gap-4">
        <Campo etiqueta="Archivo .p12 o .pfx"><input type="file" accept=".p12,.pfx" className="campo" onChange={(x) => setArchivo(x.target.files?.[0] ?? null)} /></Campo>
        <Campo etiqueta="Contraseña del certificado"><input type="password" className="campo" value={clave} onChange={(x) => setClave(x.target.value)} autoComplete="off" /></Campo>
      </div>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" disabled={!archivo || !clave || ocupado} onClick={subir}>{ocupado ? "Comprobando…" : "Cargar certificado"}</button>
      </div>
    </Ventana>
  );
}

function Anulaciones() {
  const [filas, setFilas] = useState(null);
  const [f, setF] = useState({ tipo: "E32", hasta: "" });
  const [error, setError] = useState("");
  const cargar = () => q(db.from("ecf_anulaciones").select("*").order("id", { ascending: false })).then(setFilas).catch((x) => setError(x.message));
  useEffect(() => { cargar(); }, []);
  const n = (t, k) => `${t}${String(k).padStart(10, "0")}`;
  async function pedir() {
    setError("");
    try {
      const r = await q(db.rpc("ecf_anulacion_solicitar", { p_tipo: f.tipo, p_hasta: Number(f.hasta) }));
      if (!MODO_DEMO) await llamarFuncion("ecf", { accion: "anular", anulacion_id: r.id }).catch((x) => setError(`Reservado; falta enviarlo: ${x.message}`));
      setF({ ...f, hasta: "" }); cargar();
    } catch (x) { setError(x.message); }
  }
  async function enviar(a) {
    setError("");
    try { await llamarFuncion("ecf", { accion: "anular", anulacion_id: a.id }); cargar(); } catch (x) { setError(x.message); }
  }
  return (
    <section className="tarjeta mt-4 p-4">
      <h2 className="font-semibold">Anular e-NCF que no se usarán</h2>
      <p className="mb-3 text-sm text-suave">Por ejemplo, al terminar con un proveedor anterior o si sobran números de una secuencia. Se anula desde el siguiente número disponible hasta el que indique.</p>
      <div className="flex flex-wrap items-end gap-3">
        <Campo etiqueta="Tipo"><select className="campo" value={f.tipo} onChange={(x) => setF({ ...f, tipo: x.target.value })}>{["E31", "E32", "E34", "E44", "E45"].map((t) => <option key={t}>{t}</option>)}</select></Campo>
        <Campo etiqueta="Hasta el número"><input className="campo tabular-nums" inputMode="numeric" value={f.hasta} onChange={(x) => setF({ ...f, hasta: x.target.value })} /></Campo>
        <button className="btn-secundario" disabled={!f.hasta} onClick={pedir}>Anular rango</button>
      </div>
      <div className="mt-3"><MensajeError>{error}</MensajeError></div>
      {filas?.length > 0 && (
        <table className="mt-3 w-full text-sm">
          <tbody>{filas.map((a) => (
            <tr key={a.id} className="border-t border-borde">
              <td className="py-2 font-mono text-xs">{n(a.tipo, a.desde)} – {n(a.tipo, a.hasta)}</td>
              <td className="py-2 text-suave">{a.hasta - a.desde + 1} números · {fecha(a.creado_en)}</td>
              <td className="py-2"><Insignia tono={a.estado === "aceptada" ? "ok" : a.estado === "pendiente" ? "aviso" : "error"}>{a.estado}</Insignia></td>
              <td className="py-2 text-right">{a.estado !== "aceptada" && !MODO_DEMO && <button className="btn-fantasma py-0.5 text-xs" onClick={() => enviar(a)}>Enviar a la DGII</button>}</td>
            </tr>
          ))}</tbody>
        </table>
      )}
    </section>
  );
}

/** Cola de comprobantes electrónicos y su estado en la DGII. */
export function EcfEnvios() {
  const { puede } = useSesion();
  const [estado, setEstado] = useState("todos");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [resultado, setResultado] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const [xml, setXml] = useState(null);
  const cargar = () => q(db.from("vista_ecf_envios").select("*").order("id", { ascending: false }).limit(300)).then(setFilas).catch((x) => setError(x.message));
  useEffect(() => { cargar(); }, []);

  async function accion(nombre, extra = {}) {
    setError(""); setResultado(""); setOcupado(true);
    try {
      const r = await llamarFuncion("ecf", { accion: nombre, ...extra });
      const n = r.resultados?.length ?? 0;
      const malos = (r.resultados ?? []).filter((x) => x.estado === "error" || x.estado === "rechazado").length;
      setResultado(n ? `${n} comprobantes procesados${malos ? `, ${malos} con error o rechazo` : ""}.` : "No había comprobantes para procesar.");
      cargar();
    } catch (x) { setError(x.message); } finally { setOcupado(false); }
  }
  async function verXml(v) {
    setError("");
    try {
      const firmado = (await q(db.from("ecf_envios").select("xml").eq("id", v.id).maybeSingle()))?.xml;
      if (firmado) return setXml({ v, texto: firmado, firmado: true });
      const datos = await q(db.rpc("ecf_datos", { p_documento: v.documento, p_id: v.documento_id }));
      setXml({ v, texto: xmlEcf(datos), firmado: false });
    } catch (x) { setError(x.message); }
  }
  const vis = (filas ?? []).filter((v) => estado === "todos" || (estado === "pendientes" ? ["pendiente", "firmado", "error"].includes(v.estado)
    : estado === "aceptados" ? v.estado.startsWith("aceptado") : estado === "rechazados" ? v.estado === "rechazado" : ["enviado", "en_proceso"].includes(v.estado)));
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={puede("fiscal", "facturar") && !MODO_DEMO && <>
        <button className="btn-secundario" disabled={ocupado} onClick={() => accion("consultar")}><Icono nombre="reloj" />Consultar resultados</button>
        <button className="btn-primario" disabled={ocupado} onClick={() => accion("enviar")}><Icono nombre="enviar" />{ocupado ? "Enviando…" : "Enviar pendientes"}</button>
      </>}>Envíos a la DGII</Titulo>
      <Pildoras valor={estado} onCambiar={setEstado} opciones={[["todos", "Todos"], ["pendientes", "Por enviar"], ["enviados", "En la DGII"], ["aceptados", "Aceptados"], ["rechazados", "Rechazados"]]} />
      <MensajeError>{error}</MensajeError>
      {resultado && <Aviso tono="ok">{resultado}</Aviso>}
      {!filas ? <Cargando /> : vis.length === 0 ? <div className="tarjeta"><Vacio icono="enviar" titulo="Sin comprobantes electrónicos">Las facturas y notas de crédito con e-NCF aparecen aquí al crearse.</Vacio></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["e-NCF", "Documento", "Cliente", "Fecha", "Envío", "Estado"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Total</th><th />
            </tr></thead>
            <tbody>
              {vis.map((v) => (
                <tr key={v.id} className="border-b border-borde align-top last:border-0">
                  <td className="px-4 py-2.5 font-mono text-xs font-medium">{v.encf}</td>
                  <td className="px-4 py-2.5">
                    <Enlace a={v.documento === "factura" ? `/facturas/${v.documento_id}` : `/ventas/notas-credito/${v.documento_id}`} className="hover:underline">
                      {numeroDoc(v.documento === "factura" ? "F" : "NC", v.numero)}
                    </Enlace>
                  </td>
                  <td className="px-4 py-2.5">{v.cliente}</td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(v.fecha)}</td>
                  <td className="px-4 py-2.5 text-xs text-suave">{v.modalidad === "rfce" ? "Resumen (consumo)" : "e-CF completo"}{v.intentos > 0 && ` · ${v.intentos} intento${v.intentos > 1 ? "s" : ""}`}</td>
                  <td className="px-4 py-2.5">
                    <EstadoEcf estado={v.estado} />
                    {(v.mensajes ?? []).filter((m) => m.mensaje || m.valor).slice(0, 2).map((m, i) => <div key={i} className="mt-1 max-w-xs text-xs text-error">{m.mensaje ?? m.valor}</div>)}
                    {v.codigo_seguridad && <div className="mt-1 font-mono text-[11px] text-suave">Código {v.codigo_seguridad}</div>}
                  </td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{rd(v.monto_total)}</td>
                  <td className="whitespace-nowrap px-2 py-2 text-right">
                    <button className="btn-fantasma py-1 text-xs" onClick={() => verXml(v)}>XML</button>
                    {!MODO_DEMO && puede("fiscal", "facturar") && ["pendiente", "firmado", "error"].includes(v.estado) &&
                      <button className="btn-fantasma py-1 text-xs" disabled={ocupado} onClick={() => accion("enviar", { envio_id: v.id })}>Enviar</button>}
                    {!MODO_DEMO && ["enviado", "en_proceso"].includes(v.estado) &&
                      <button className="btn-fantasma py-1 text-xs" disabled={ocupado} onClick={() => accion("consultar", { envio_id: v.id })}>Consultar</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {xml && (
        <Ventana titulo={`XML · ${xml.v.encf}`} onCerrar={() => setXml(null)} ancho="max-w-4xl">
          <p className="mb-2 text-sm text-suave">{xml.firmado ? "XML firmado tal como se envió a la DGII." : "Vista previa con el formato de la DGII (sin firmar: la firma se agrega al enviar)."}</p>
          <pre className="max-h-[60vh] overflow-auto rounded-lg bg-zinc-950 p-4 text-xs leading-relaxed text-zinc-100">{bonito(xml.texto)}</pre>
          <div className="mt-3 flex justify-end">
            <button className="btn-secundario" onClick={() => descargar(xml.texto, `${xml.v.encf}.xml`)}><Icono nombre="descargar" />Descargar</button>
          </div>
        </Ventana>
      )}
    </>
  );
}

function bonito(xml) {
  let n = 0;
  return xml.replace(/></g, ">\n<").split("\n").map((l) => {
    if (/^<\//.test(l)) n--;
    const s = "  ".repeat(Math.max(n, 0)) + l;
    if (/^<[^/!?][^>]*[^/]>$/.test(l) && !/<\/[^>]+>$/.test(l)) n++;
    return s;
  }).join("\n");
}
function descargar(texto, nombre) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([texto], { type: "application/xml" }));
  a.download = nombre; a.click(); URL.revokeObjectURL(a.href);
}

/** e-CF de proveedores (llegan al receptor): acuse automático y aprobación o rechazo comercial. */
export function EcfRecibidos() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [rechazar, setRechazar] = useState(null);
  const [motivo, setMotivo] = useState("");
  const cargar = () => q(db.from("ecf_recibidos").select("*").order("recibido_en", { ascending: false })).then(setFilas).catch((x) => setError(x.message));
  useEffect(() => { cargar(); }, []);
  async function responder(r, aprobado, m = null) {
    setError("");
    try {
      await q(db.rpc("ecf_recibido_responder", { p_id: r.id, p_aprobado: aprobado, p_motivo: m }));
      if (!MODO_DEMO) await llamarFuncion("ecf", { accion: "aprobacion", recibido_id: r.id });
      setRechazar(null); setMotivo(""); cargar();
    } catch (x) { setError(x.message); }
  }
  return (
    <>
      <Titulo antetitulo={ANTE}>e-CF recibidos de proveedores</Titulo>
      <p className="-mt-3 mb-4 max-w-3xl text-sm text-suave">Llegan solos a la dirección del receptor registrada en la DGII; el sistema responde el acuse de recibo. Aquí se aprueba o rechaza cada uno (aprobación comercial), y sirven para el reporte 606.</p>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="recibo" titulo="Sin comprobantes recibidos">Cuando un proveedor le facture electrónicamente, el comprobante aparecerá aquí.</Vacio></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Proveedor", "e-NCF", "Emitido", "Acuse", "Aprobación"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">ITBIS</th><th className="rotulo px-4 py-2.5 text-right">Total</th><th />
            </tr></thead>
            <tbody>{filas.map((r) => (
              <tr key={r.id} className="border-b border-borde last:border-0">
                <td className="px-4 py-2.5">{r.razon_social_emisor}<div className="font-mono text-xs text-suave">{r.rnc_emisor}</div></td>
                <td className="px-4 py-2.5 font-mono text-xs">{r.encf}</td>
                <td className="px-4 py-2.5">{dia(r.fecha_emision)}</td>
                <td className="px-4 py-2.5"><Insignia tono={r.acuse === "recibido" ? "ok" : "error"}>{r.acuse === "recibido" ? "Recibido" : "No recibido"}</Insignia></td>
                <td className="px-4 py-2.5"><Insignia tono={r.aprobacion === "aprobado" ? "ok" : r.aprobacion === "rechazado" ? "error" : "aviso"}>{r.aprobacion}</Insignia>
                  {r.aprobacion_motivo && <div className="text-xs text-suave">{r.aprobacion_motivo}</div>}</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{rd(r.itbis)}</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{rd(r.monto_total)}</td>
                <td className="whitespace-nowrap px-2 py-2 text-right">{puede("fiscal") && r.aprobacion === "pendiente" && <>
                  <button className="btn-fantasma py-1 text-xs" onClick={() => responder(r, true)}>Aprobar</button>
                  <button className="btn-fantasma py-1 text-xs" onClick={() => setRechazar(r)}>Rechazar</button>
                </>}</td>
              </tr>
            ))}</tbody>
          </table>
        </section>
      )}
      {rechazar && (
        <Ventana titulo={`Rechazar ${rechazar.encf}`} onCerrar={() => setRechazar(null)} ancho="max-w-lg">
          <Campo etiqueta="Motivo del rechazo (se envía al proveedor y a la DGII)"><input className="campo" value={motivo} onChange={(x) => setMotivo(x.target.value)} autoFocus /></Campo>
          <div className="mt-4 flex justify-end gap-2">
            <button className="btn-secundario" onClick={() => setRechazar(null)}>Cancelar</button>
            <button className="btn bg-red-700 text-white hover:bg-red-800" onClick={() => responder(rechazar, false, motivo)}>Rechazar</button>
          </div>
        </Ventana>
      )}
    </>
  );
}

/** Timbre de la factura impresa: QR de consulta en la DGII, código de seguridad y fecha de firma. */
export function TimbreEcf({ factura }) {
  const [t, setT] = useState(null);
  useEffect(() => { timbreDe(factura).then(setT); }, [factura?.id, factura?.ecf_codigo_seguridad]);
  if (!t) return null;
  return (
    <div className="mt-4 flex items-center gap-4 border-t border-zinc-200 pt-3 text-xs text-zinc-700">
      <img src={t.qr} alt="QR de consulta en la DGII" className="h-24 w-24" />
      <div>
        <div>Código de seguridad: <b className="font-mono">{t.codigo}</b></div>
        <div>Fecha de firma digital: {t.fechaFirma}</div>
        <div className="mt-1 text-zinc-500">Escanee el código para verificar este comprobante en la DGII.</div>
      </div>
    </div>
  );
}
