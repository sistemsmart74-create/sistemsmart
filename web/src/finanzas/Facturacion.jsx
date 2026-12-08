import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { dia, fecha, numeroDoc, rd, totales } from "../lib/formato";
import { Campo, Cargando, EstadoPago, MensajeError, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { EstadoConduce } from "../conduces/Conduces";
import VentanaFacturar from "./VentanaFacturar";

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();
/** "15", "C-15", "c-00015" → 15 */
const numeroDe = (t) => { const m = String(t).match(/^\s*[A-Za-z]{0,2}-?0*(\d+)\s*$/); return m ? Number(m[1]) : null; };

/** Facturar: se busca el conduce (número, cliente o teléfono) entre los que están por facturar y se factura. */
export function Facturar() {
  const { puede, opciones } = useSesion();
  const [filas, setFilas] = useState(null);
  const [texto, setTexto] = useState("");
  const [elegido, setElegido] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    q(db.from("vista_conduces").select("*").in("estado", ["retenido", "preparado"]).order("numero", { ascending: false }).limit(500))
      .then(setFilas).catch((e) => setError(e.message));
  }, []);

  if (!puede("facturar")) return <Vacio titulo="No tiene permiso para facturar" />;
  const n = numeroDe(texto);
  const t = normal(texto.trim());
  const vistas = (filas ?? []).filter((c) => !t || c.numero === n || normal(c.cliente_nombre).includes(t)
    || (c.cliente_telefono ?? "").replace(/\D/g, "").includes(t.replace(/\D/g, "") || "~"));

  return (
    <>
      <Titulo antetitulo="Ventas · Facturación">Facturar conduce</Titulo>
      <section className="tarjeta mb-4 p-4">
        <div className="relative">
          <Icono nombre="buscar" className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-zinc-400" />
          <input className="campo pl-9" value={texto} onChange={(e) => setTexto(e.target.value)} autoFocus
            placeholder="Número del conduce (15 o C-00015), nombre del cliente o teléfono" />
        </div>
        <p className="mt-2 text-xs text-suave">Salen los conduces por facturar (retenidos o ya buscados). Al facturar elige contado o crédito.</p>
      </section>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="lista" titulo={texto ? "Ningún conduce por facturar coincide" : "No hay conduces por facturar"}>{texto && "Revise el número: los facturados y anulados no salen aquí."}</Vacio></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Conduce", "Fecha", "Cliente", "Artículos", "Estado"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Total</th><th />
            </tr></thead>
            <tbody>
              {vistas.map((c) => (
                <tr key={c.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${n && c.numero === n ? "bg-zinc-50" : ""}`}>
                  <td className="px-4 py-2.5"><Enlace a={`/conduces/${c.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("C", c.numero)}</Enlace></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(c.creado_en)}</td>
                  <td className="px-4 py-2.5">{c.cliente_nombre}<div className="text-xs text-suave">{c.cliente_telefono}</div></td>
                  <td className="px-4 py-2.5 tabular-nums">{c.lineas} <span className="text-suave">({c.piezas} unid.)</span></td>
                  <td className="px-4 py-2.5"><EstadoConduce estado={c.estado} /></td>
                  <td className="num px-4 py-2.5 font-medium">{rd(totales(c.subtotal, c.descuento, opciones).total)}</td>
                  <td className="px-4 py-2.5 text-right"><button className="btn-primario py-1.5" onClick={() => setElegido(c)}>Facturar</button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {elegido && <VentanaFacturar c={elegido} onCerrar={() => setElegido(null)} onListo={(f) => ir(`/facturas/${f.id}?nuevo=1`)} />}
    </>
  );
}

/** Consultar facturas: estado de pago, condición, fechas y búsqueda por número o cliente. */
export function Facturas() {
  const { params } = useRuta();
  const [estado, setEstado] = useState(params.get("estado") ?? "");
  const [condicion, setCondicion] = useState("");
  const [desde, setDesde] = useState("");
  const [hasta, setHasta] = useState("");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    setFilas(null);
    let c = db.from("vista_facturas").select("*").order("numero", { ascending: false }).limit(500);
    if (estado === "porcobrar") c = c.in("estado_pago", ["pendiente", "vencida"]);
    else if (estado) c = c.eq("estado_pago", estado);
    if (condicion) c = c.eq("condicion", condicion);
    if (desde) c = c.gte("fecha", `${desde}T00:00:00-04:00`);
    if (hasta) c = c.lte("fecha", `${hasta}T23:59:59-04:00`);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [estado, condicion, desde, hasta]);

  const n = numeroDe(texto), t = normal(texto.trim());
  const vistas = (filas ?? []).filter((f) => !t || f.numero === n || f.conduce_numero === n || normal(f.cliente_nombre).includes(t));
  const validas = vistas.filter((f) => !f.anulada);
  const suma = (k) => validas.reduce((s, f) => s + Number(f[k]), 0);

  return (
    <>
      <Titulo antetitulo="Ventas · Facturación">Consultar facturas</Titulo>
      <Pildoras valor={estado} onCambiar={setEstado} opciones={[["", "Todas"], ["porcobrar", "Por cobrar"], ["vencida", "Vencidas"], ["pendiente", "Pendientes al día"], ["pagada", "Pagadas"], ["anulada", "Anuladas"]]} />
      <section className="tarjeta mb-4 grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-[1fr_10rem_10rem_10rem]">
        <Campo etiqueta="Buscar"><input className="campo" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Factura, conduce o cliente" /></Campo>
        <Campo etiqueta="Condición">
          <select className="campo" value={condicion} onChange={(e) => setCondicion(e.target.value)}>
            <option value="">Contado y crédito</option><option value="contado">Contado</option><option value="credito">Crédito</option>
          </select>
        </Campo>
        <Campo etiqueta="Desde"><input type="date" className="campo" value={desde} onChange={(e) => setDesde(e.target.value)} /></Campo>
        <Campo etiqueta="Hasta"><input type="date" className="campo" value={hasta} onChange={(e) => setHasta(e.target.value)} /></Campo>
      </section>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="recibo" titulo="No hay facturas con esos filtros" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Factura", "Fecha", "Cliente", "Condición", "Vence"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              {["Total", "Cobrado", "Saldo"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
              <th className="rotulo px-4 py-2.5">Estado</th>
            </tr></thead>
            <tbody>
              {vistas.map((f) => (
                <tr key={f.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${f.anulada ? "text-suave" : ""}`}>
                  <td className="px-4 py-2.5"><Enlace a={`/facturas/${f.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("F", f.numero)}</Enlace><div className="font-mono text-xs text-suave">{numeroDoc("C", f.conduce_numero)}</div></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(f.fecha)}</td>
                  <td className="px-4 py-2.5"><Enlace a={`/finanzas/clientes/${f.cliente_id}`} className="hover:underline">{f.cliente_nombre}</Enlace></td>
                  <td className="px-4 py-2.5">{f.condicion === "credito" ? "Crédito" : "Contado"}</td>
                  <td className="whitespace-nowrap px-4 py-2.5">{f.condicion === "credito" ? dia(f.vence) : "—"}</td>
                  <td className="num px-4 py-2.5">{rd(f.total)}</td>
                  <td className="num px-4 py-2.5">{rd(f.pagado)}</td>
                  <td className={`num px-4 py-2.5 font-medium ${f.saldo > 0 ? "text-error" : ""}`}>{rd(f.saldo)}</td>
                  <td className="px-4 py-2.5"><EstadoPago estado={f.estado_pago} dias={f.dias_vencida} /></td>
                </tr>
              ))}
            </tbody>
            <tfoot><tr className="border-t-2 border-borde font-semibold">
              <td colSpan={5} className="px-4 py-2.5">{validas.length} factura{validas.length === 1 ? "" : "s"} (sin anuladas){filas.length === 500 && " · primeras 500: use las fechas"}</td>
              <td className="num px-4 py-2.5">{rd(suma("total"))}</td><td className="num px-4 py-2.5">{rd(suma("pagado"))}</td><td className="num px-4 py-2.5">{rd(suma("saldo"))}</td><td />
            </tr></tfoot>
          </table>
        </section>
      )}
    </>
  );
}
