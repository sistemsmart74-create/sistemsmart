import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { ir } from "../lib/ruta";
import { fecha, numeroDoc, pct, rd } from "../lib/formato";
import { Cargando, MensajeError, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { pdfFactura } from "./pdfFactura";

// Factura (constancia de entrega, sin valor fiscal): imprimir, PDF y WhatsApp.
// Todo sale de la COPIA guardada en la factura: si mañana cambia un precio o el cliente, no cambia.
export default function Factura({ id }) {
  const { puede } = useSesion();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");

  async function cargar() {
    try {
      const f = await q(db.from("facturas").select("*").eq("id", id).maybeSingle());
      if (!f) return setD({ noExiste: true });
      const lineas = await q(db.from("factura_lineas").select("*").eq("factura_id", id).order("id"));
      setD({ f, lineas });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="La factura no existe" />;
  const { f, lineas } = d;
  const e = f.empresa ?? {}, c = f.cliente ?? {};
  const nombreArchivo = `Factura ${numeroDoc("F", f.numero)} - ${c.nombre ?? ""}.pdf`;

  async function descargar() {
    setOcupado("pdf"); setError("");
    try { (await pdfFactura(f, lineas)).save(nombreArchivo); }
    catch (err) { setError(`No se pudo crear el PDF: ${err.message}`); }
    finally { setOcupado(""); }
  }

  async function whatsapp() {
    setOcupado("wa"); setError("");
    try {
      const doc = await pdfFactura(f, lineas);
      const archivo = new File([doc.output("blob")], nombreArchivo, { type: "application/pdf" });
      const texto = `Hola ${c.nombre ?? ""}, le enviamos la factura ${numeroDoc("F", f.numero)} de ${e.nombre ?? ""} por ${rd(f.total)}. Gracias por su compra.`;
      // En el teléfono: se comparte el PDF directo (se elige WhatsApp). En la PC: se descarga y se abre WhatsApp con el mensaje.
      const telefono = matchMedia("(pointer: coarse)").matches;
      if (telefono && navigator.canShare?.({ files: [archivo] })) {
        await navigator.share({ files: [archivo], text: texto });
      } else {
        doc.save(nombreArchivo);
        const dig = String(c.whatsapp ?? c.telefono ?? "").replace(/\D/g, "");
        const numero = dig.length === 10 ? `1${dig}` : dig;
        window.open(`https://wa.me/${numero}?text=${encodeURIComponent(`${texto} (Le adjunto el PDF.)`)}`, "_blank", "noopener");
      }
    } catch (err) {
      if (err?.name !== "AbortError") setError(`No se pudo enviar: ${err.message}`);
    } finally { setOcupado(""); }
  }

  async function anular() {
    const motivo = prompt("Motivo de la anulación (las piezas vuelven al inventario; el número queda usado):");
    if (motivo == null) return;
    setError("");
    try { await q(db.rpc("factura_anular", { p_factura: id, p_motivo: motivo })); await cargar(); }
    catch (err) { setError(err.message); }
  }

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir(`/conduces/${f.conduce_id}`)}><Icono nombre="volver" />Conduce {numeroDoc("C", f.conduce_numero)}</button>
        <div className="mb-4 flex flex-wrap items-center gap-2">
          <button className="btn-primario" onClick={whatsapp} disabled={!!ocupado}><Icono nombre="enviar" />{ocupado === "wa" ? "Preparando…" : "Enviar por WhatsApp"}</button>
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
          <button className="btn-secundario" onClick={descargar} disabled={!!ocupado}><Icono nombre="descargar" />{ocupado === "pdf" ? "Creando…" : "Descargar PDF"}</button>
          {!f.anulada && puede("anular_facturas") && <button className="btn-fantasma ml-auto text-error" onClick={anular}>Anular factura</button>}
        </div>
        <MensajeError>{error}</MensajeError>
        {!(c.whatsapp || c.telefono) && <p className="mb-3 text-sm text-suave">El cliente no tiene WhatsApp ni teléfono: al enviar, se abrirá WhatsApp para elegir el contacto.</p>}
      </div>

      {/* Documento (se ve en pantalla y es lo que se imprime) */}
      <article className="tarjeta mx-auto max-w-4xl p-8 text-sm print:max-w-none print:border-0 print:p-0">
        <header className="flex flex-wrap items-start justify-between gap-6 border-b border-zinc-300 pb-5">
          <div className="flex items-start gap-4">
            {e.logo_path && <img src={e.logo_path} alt="" className="h-16 w-auto" />}
            <div>
              <div className="text-lg font-bold">{e.nombre}</div>
              <div className="text-zinc-600">
                {e.rnc && <div>RNC: {e.rnc}</div>}
                {e.direccion && <div>{e.direccion}</div>}
                <div>{[e.telefono && `Tel.: ${e.telefono}`, e.whatsapp && `WhatsApp: ${e.whatsapp}`].filter(Boolean).join(" · ")}</div>
                {e.correo && <div>{e.correo}</div>}
              </div>
            </div>
          </div>
          <div className="text-right">
            <div className="text-xl font-bold tracking-wide">FACTURA</div>
            <div className="font-mono text-lg font-semibold">{numeroDoc("F", f.numero)}</div>
            <div className="text-zinc-600">Conduce {numeroDoc("C", f.conduce_numero)}</div>
            <div className="text-zinc-600">{fecha(f.fecha)}</div>
            {f.anulada && <div className="mt-1 font-bold text-error">ANULADA{f.motivo_anulacion ? `: ${f.motivo_anulacion}` : ""}</div>}
          </div>
        </header>

        <section className="grid gap-1 border-b border-zinc-300 py-4 sm:grid-cols-[6rem_1fr]">
          <div className="rotulo pt-0.5">Cliente</div>
          <div>
            <div className="font-semibold">{c.nombre} {c.codigo && <span className="font-mono font-normal text-zinc-500">CL-{String(c.codigo).padStart(4, "0")}</span>}</div>
            <div className="text-zinc-600">{[c.rnc_cedula && `RNC/Cédula: ${c.rnc_cedula}`, c.telefono && `Tel.: ${c.telefono}`].filter(Boolean).join(" · ")}</div>
            {c.direccion && <div className="text-zinc-600">{c.direccion}</div>}
          </div>
        </section>

        <table className="mt-4 w-full">
          <thead><tr className="border-b-2 border-zinc-800 text-left">
            <th className="py-2 pr-3">Referencia</th><th className="py-2 pr-3">Descripción</th>
            <th className="py-2 pr-3 text-right">Cant.</th><th className="py-2 pr-3 text-right">Precio</th><th className="py-2 text-right">Importe</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className="border-b border-zinc-200">
                <td className="py-2 pr-3 font-mono">{l.referencia}</td>
                <td className="py-2 pr-3">{l.descripcion}</td>
                <td className="py-2 pr-3 text-right tabular-nums">{l.cantidad}</td>
                <td className="py-2 pr-3 text-right tabular-nums">{rd(l.precio)}</td>
                <td className="py-2 text-right tabular-nums">{rd(l.importe)}</td>
              </tr>
            ))}
          </tbody>
        </table>

        <div className="mt-4 flex justify-end">
          <dl className="w-72 space-y-1">
            <div className="flex justify-between"><dt className="text-zinc-600">Subtotal</dt><dd className="tabular-nums">{rd(f.subtotal)}</dd></div>
            {Number(f.descuento_monto) > 0 && <div className="flex justify-between"><dt className="text-zinc-600">Descuento ({pct(f.descuento_pct)})</dt><dd className="tabular-nums">− {rd(f.descuento_monto)}</dd></div>}
            <div className="flex justify-between border-t border-zinc-800 pt-1 text-base font-bold"><dt>TOTAL</dt><dd className="tabular-nums">{rd(f.total)}</dd></div>
          </dl>
        </div>

        <p className="mt-4 text-xs text-zinc-600">Registró el conduce: {f.registrado_nombre ?? "—"} · Facturó: {f.facturado_nombre ?? "—"}</p>
        {e.pie_factura && <p className="mt-2 text-xs text-zinc-600">{e.pie_factura}</p>}

        <section className="mt-8 rounded-md border border-zinc-400 p-4">
          <div className="mb-4 font-semibold">RECIBIDO CONFORME</div>
          <div className="grid gap-6 sm:grid-cols-2">
            <div className="space-y-5 text-zinc-700">
              <div>Nombre: ________________________________</div>
              <div>Cédula: ______________________</div>
              <div>Fecha: ____ / ____ / ________</div>
            </div>
            <div className="flex flex-col justify-end"><div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Firma y sello</div></div>
          </div>
        </section>
        <p className="mt-4 text-center text-[11px] text-zinc-500">Documento sin valor fiscal.</p>
      </article>
    </>
  );
}
