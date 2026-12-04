import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { METODOS, MOTIVOS_DEVOLUCION, NOMBRE_COMPROBANTE, TIPOS_ANULACION, dia, fecha, filasTotales, numeroDoc, rd, totalesDe } from "../lib/formato";
import { Aviso, Campo, Cargando, EstadoPago, MensajeError, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { pdfFactura } from "./pdfFactura";
import { TimbreEcf } from "../finanzas/Ecf";

// Factura: imprimir, PDF y WhatsApp. Con comprobante fiscal (NCF / e-CF) si la empresa lo usa;
// si no, es constancia de entrega sin valor fiscal.
// Todo sale de la COPIA guardada en la factura: si mañana cambia un precio o el cliente, no cambia.
export default function Factura({ id }) {
  const { puede } = useSesion();
  const { params } = useRuta();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");
  const [anulando, setAnulando] = useState(false);

  async function cargar() {
    try {
      const f = await q(db.from("facturas").select("*").eq("id", id).maybeSingle());
      if (!f) return setD({ noExiste: true });
      const [lineas, estado, aplicaciones, devoluciones] = await Promise.all([
        q(db.from("factura_lineas").select("*").eq("factura_id", id).order("id")),
        q(db.from("vista_facturas").select("*").eq("id", id).maybeSingle()),
        q(db.from("pago_aplicaciones").select("*").eq("factura_id", id).order("id")),
        q(db.from("vista_devoluciones").select("*").eq("factura_id", id).order("numero")),
      ]);
      const pagos = aplicaciones.length ? await q(db.from("vista_pagos").select("*").in("id", aplicaciones.map((a) => a.pago_id))) : [];
      setD({ f, lineas, estado, devoluciones, cobros: aplicaciones.map((a) => ({ ...a, pago: pagos.find((p) => p.id === a.pago_id) })) });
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

  const titulo = f.tipo_comprobante ? NOMBRE_COMPROBANTE[f.tipo_comprobante] ?? "Factura" : "Factura";

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir(`/conduces/${f.conduce_id}`)}><Icono nombre="volver" />Conduce {numeroDoc("C", f.conduce_numero)}</button>
        <div className="mb-4 flex flex-wrap items-center gap-2">
          <button className="btn-primario" onClick={whatsapp} disabled={!!ocupado}><Icono nombre="enviar" />{ocupado === "wa" ? "Preparando…" : "Enviar por WhatsApp"}</button>
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
          <button className="btn-secundario" onClick={descargar} disabled={!!ocupado}><Icono nombre="descargar" />{ocupado === "pdf" ? "Creando…" : "Descargar PDF"}</button>
          {!f.anulada && puede("devoluciones") && <Enlace a={`/ventas/devoluciones/nueva?factura=${f.id}`} className="btn-secundario"><Icono nombre="devolucion" />Registrar devolución</Enlace>}
          {!f.anulada && puede("anular_facturas") && !d.devoluciones.some((x) => !x.anulada) && <button className="btn-fantasma ml-auto text-error" onClick={() => setAnulando(true)}>Anular factura</button>}
        </div>
        <MensajeError>{error}</MensajeError>
        {anulando && <VentanaAnular f={f} onCerrar={() => setAnulando(false)} onListo={() => { setAnulando(false); cargar(); }} />}
        {["pendiente", "firmado", "error", "rechazado"].includes(f.ecf_estado) && !f.anulada && (
          <Aviso tono={f.ecf_estado === "pendiente" ? "aviso" : "error"} titulo={f.ecf_estado === "rechazado" ? "La DGII rechazó este comprobante electrónico" : "Comprobante electrónico pendiente de envío a la DGII"}
            acciones={<Enlace a="/finanzas/fiscal/ecf/envios" className="btn-secundario">Envíos a la DGII</Enlace>}>
            El e-CF {f.ncf} ya está numerado. {f.ecf_estado === "rechazado" ? "Revise el motivo en Envíos a la DGII." : "Se firma y se envía desde Envíos a la DGII; el código de seguridad y el QR salen en la factura al firmarlo."}
          </Aviso>
        )}
        {params.get("nuevo") && <Aviso tono="ok" titulo={`Factura ${numeroDoc("F", f.numero)} creada`}>
          {f.condicion === "credito" ? `A crédito: vence el ${dia(f.vence)}. Queda en Cuentas por cobrar.` : "De contado: el cobro quedó registrado con su recibo."} Las piezas salieron del inventario.
        </Aviso>}
        <EstadoCobro d={d} puedeCobrar={puede("cobros")} />
        {d.devoluciones.length > 0 && (
          <section className="tarjeta mb-4 p-4 text-sm">
            <div className="rotulo mb-2">Devoluciones de esta factura</div>
            <ul className="divide-y divide-borde">
              {d.devoluciones.map((x) => (
                <li key={x.id} className={`flex flex-wrap items-center gap-x-4 gap-y-1 py-1.5 ${x.anulada ? "text-suave line-through" : ""}`}>
                  <Enlace a={`/ventas/devoluciones/${x.id}`} className="font-mono underline underline-offset-4">{numeroDoc("D", x.numero)}</Enlace>
                  <span>{dia(x.fecha)}</span><span>{x.unidades} unid. · {MOTIVOS_DEVOLUCION[x.motivo]}</span>
                  {x.nota_id ? <Enlace a={`/ventas/notas-credito/${x.nota_id}`} className="font-mono underline underline-offset-4">{numeroDoc("NC", x.nota_numero)}</Enlace>
                    : !x.anulada && <span className="text-xs text-aviso">Sin nota de crédito</span>}
                  <span className="ml-auto tabular-nums">{rd(x.total)}</span>
                </li>
              ))}
            </ul>
          </section>
        )}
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
            <div className={`${f.ncf ? "text-base" : "text-xl"} font-bold uppercase tracking-wide`}>{titulo}</div>
            {f.ncf && <div className="font-mono text-lg font-semibold">{f.tipo_comprobante?.startsWith("E") ? "e-NCF" : "NCF"}: {f.ncf}</div>}
            {f.ncf_vence && <div className="text-zinc-600">Válido hasta {dia(f.ncf_vence)}</div>}
            <div className={`font-mono ${f.ncf ? "" : "text-lg font-semibold"}`}>{numeroDoc("F", f.numero)}</div>
            <div className="text-zinc-600">Conduce {numeroDoc("C", f.conduce_numero)}</div>
            <div className="text-zinc-600">{fecha(f.fecha)}</div>
            <div className="text-zinc-600">{f.condicion === "credito" ? `Crédito · vence ${dia(f.vence)}` : "Contado"}</div>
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
            {filasTotales(totalesDe(f), f.descuento_pct).map((x) => (
              <div key={x.texto} className={`flex justify-between ${x.fuerte ? "border-t border-zinc-800 pt-1 text-base font-bold" : x.nota ? "text-xs text-zinc-500" : ""}`}>
                <dt className={x.fuerte || x.nota ? "" : "text-zinc-600"}>{x.fuerte ? "TOTAL" : x.texto}</dt>
                <dd className="tabular-nums">{x.valor < 0 ? `− ${rd(-x.valor)}` : rd(x.valor)}</dd>
              </div>
            ))}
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
        <TimbreEcf factura={f} />
        {!f.ncf && <p className="mt-4 text-center text-[11px] text-zinc-500">Documento sin valor fiscal.</p>}
      </article>
    </>
  );
}

/** Anular: motivo y, si tiene NCF, el tipo de anulación que pide la DGII (formato 608). */
function VentanaAnular({ f, onCerrar, onListo }) {
  const [motivo, setMotivo] = useState("");
  const [tipo, setTipo] = useState("04");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  async function anular() {
    setError(""); setOcupado(true);
    try { await q(db.rpc("factura_anular", { p_factura: f.id, p_motivo: motivo, p_tipo_anulacion: tipo })); onListo(); }
    catch (e) { setError(e.message); }
    finally { setOcupado(false); }
  }
  return (
    <Ventana titulo={`Anular la factura ${numeroDoc("F", f.numero)}`} onCerrar={onCerrar} ancho="max-w-lg">
      <div className="space-y-4">
        <p className="text-sm text-suave">Las piezas vuelven al inventario y el número queda usado. Lo cobrado queda a favor del cliente.</p>
        {f.ncf && (
          <Campo etiqueta="Tipo de anulación (DGII · 608)" ayuda={`El NCF ${f.ncf} saldrá en el reporte 608 del mes.`}>
            <select className="campo" value={tipo} onChange={(e) => setTipo(e.target.value)}>
              {Object.entries(TIPOS_ANULACION).map(([k, t]) => <option key={k} value={k}>{k} · {t}</option>)}
            </select>
          </Campo>
        )}
        <Campo etiqueta="Motivo"><input className="campo" value={motivo} onChange={(e) => setMotivo(e.target.value)} autoFocus /></Campo>
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn bg-red-700 text-white hover:bg-red-800" onClick={anular} disabled={ocupado || !motivo.trim()}>{ocupado ? "Anulando…" : "Anular factura"}</button>
        </div>
      </div>
    </Ventana>
  );
}

/** Cuánto se ha cobrado de la factura y con qué recibos (no se imprime). */
function EstadoCobro({ d, puedeCobrar }) {
  const { f, estado: e, cobros } = d;
  if (!e) return null;
  return (
    <section className="tarjeta mb-4 p-4 text-sm">
      <div className="flex flex-wrap items-center gap-x-6 gap-y-2">
        <div><span className="rotulo mr-2">Pago</span><EstadoPago estado={e.estado_pago} dias={e.dias_vencida} /></div>
        <div><span className="text-suave">Condición:</span> {f.condicion === "credito" ? `Crédito, vence ${dia(f.vence)}` : "Contado"}</div>
        <div><span className="text-suave">Cobrado:</span> <b className="tabular-nums">{rd(e.pagado)}</b></div>
        <div><span className="text-suave">Saldo:</span> <b className={`tabular-nums ${e.saldo > 0 ? "text-error" : ""}`}>{rd(e.saldo)}</b></div>
        {e.saldo > 0 && puedeCobrar && <Enlace a={`/finanzas/cobros/nuevo?cliente=${f.cliente_id}&factura=${f.id}`} className="btn-primario ml-auto">Registrar cobro</Enlace>}
      </div>
      {cobros.length > 0 && (
        <ul className="mt-3 divide-y divide-borde border-t border-borde">
          {cobros.map((x) => (
            <li key={x.id} className={`flex flex-wrap gap-x-4 py-1.5 ${x.pago?.anulado ? "text-suave line-through" : ""}`}>
              {x.pago?.tipo === "nota_credito"
                ? <Enlace a={`/ventas/notas-credito/${x.pago.nota_credito_id}`} className="font-mono underline underline-offset-4">{numeroDoc("NC", x.pago?.numero)}</Enlace>
                : <Enlace a={`/finanzas/cobros/${x.pago_id}`} className="font-mono underline underline-offset-4">{numeroDoc("R", x.pago?.numero)}</Enlace>}
              <span>{fecha(x.pago?.fecha)}</span><span>{x.pago?.tipo === "nota_credito" ? "Nota de crédito" : METODOS[x.pago?.metodo]}</span><span>{x.pago?.cuenta_nombre}</span>
              <span className="ml-auto tabular-nums">{rd(x.monto)}</span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
