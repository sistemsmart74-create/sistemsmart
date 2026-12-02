import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { fecha, nombreCalidad, numeroDoc, pct, rd } from "../lib/formato";
import { Cargando, MensajeError, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { EstadoConduce } from "./Conduces";
import { codigoCliente } from "../clientes/Clientes";

// Detalle del conduce: imprimir la orden de búsqueda (por ubicación), marcar como buscado,
// facturar o anular (libera las piezas). Cada acción revisa el permiso en la base.
export default function Conduce({ id }) {
  const { puede, empresa, articulo } = useSesion();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");

  async function cargar() {
    try {
      const c = await q(db.from("vista_conduces").select("*").eq("id", id).maybeSingle());
      if (!c) return setD({ noExiste: true });
      const [lineas, cliente] = await Promise.all([
        q(db.from("conduce_lineas").select("*").eq("conduce_id", id).order("id")),
        q(db.from("clientes").select("*").eq("id", c.cliente_id).maybeSingle()),
      ]);
      const piezas = lineas.length ? await q(db.from("piezas").select("id, referencia, nombre, ubicacion, calidad").in("id", lineas.map((l) => l.pieza_id))) : [];
      setD({ c, cliente, lineas: lineas.map((l) => ({ ...l, ...piezas.find((p) => p.id === l.pieza_id), id: l.id })) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="El conduce no existe" />;
  const { c, cliente, lineas } = d;
  const abierto = c.estado === "retenido" || c.estado === "preparado";

  async function accion(tipo) {
    setError("");
    try {
      if (tipo === "preparar") {
        setOcupado(tipo);
        await q(db.rpc("conduce_preparar", { p_conduce: id }));
        await cargar();
      } else if (tipo === "facturar") {
        if (!confirm(`¿Facturar el conduce ${numeroDoc("C", c.numero)} por ${rd(c.total)}? Las piezas salen del inventario.`)) return;
        setOcupado(tipo);
        const f = await q(db.rpc("conduce_facturar", { p_conduce: id }));
        ir(`/facturas/${f.id}`);
      } else if (tipo === "anular") {
        const motivo = prompt("Motivo de la anulación (las piezas vuelven a estar disponibles):");
        if (motivo == null) return;
        setOcupado(tipo);
        await q(db.rpc("conduce_anular", { p_conduce: id, p_motivo: motivo }));
        await cargar();
      }
    } catch (e) { setError(e.message); }
    finally { setOcupado(""); }
  }

  const porUbicacion = [...lineas].sort((a, b) => (a.ubicacion ?? "~").localeCompare(b.ubicacion ?? "~", "es", { numeric: true }));

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/conduces")}><Icono nombre="volver" />Conduces</button>
        <div className="mb-5 flex flex-wrap items-center gap-3">
          <h1 className="text-2xl font-semibold tracking-tight">Conduce {numeroDoc("C", c.numero)}</h1>
          <EstadoConduce estado={c.estado} />
          <span className="text-sm text-suave">Registró {c.creado_nombre} · {fecha(c.creado_en)}</span>
        </div>

        <div className="mb-4 flex flex-wrap gap-2">
          {abierto && <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="lista" />Imprimir orden de búsqueda</button>}
          {c.estado === "retenido" && puede("preparar") && (
            <button className="btn-secundario" onClick={() => accion("preparar")} disabled={!!ocupado}><Icono nombre="caja" />{ocupado === "preparar" ? "Guardando…" : "Marcar como buscado"}</button>
          )}
          {abierto && puede("facturar") && (
            <button className="btn-primario" onClick={() => accion("facturar")} disabled={!!ocupado}>{ocupado === "facturar" ? "Facturando…" : "Facturar"}</button>
          )}
          {c.factura_id && <button className="btn-primario" onClick={() => ir(`/facturas/${c.factura_id}`)}>Ver factura {numeroDoc("F", c.factura_numero)}</button>}
          {abierto && puede("conduces") && <button className="btn-fantasma ml-auto text-error" onClick={() => accion("anular")} disabled={!!ocupado}>Anular conduce</button>}
        </div>
        <MensajeError>{error}</MensajeError>
        {c.estado === "anulado" && c.motivo_anulacion && <p className="mb-4 rounded-md bg-zinc-100 px-3 py-2 text-sm">Anulado: {c.motivo_anulacion}</p>}

        <section className="tarjeta mb-4 grid gap-4 p-4 sm:grid-cols-3">
          <div><div className="rotulo mb-0.5">Cliente</div><div className="font-medium">{c.cliente_nombre}</div><div className="text-sm text-suave">{codigoCliente(cliente?.codigo ?? 0)}</div></div>
          <div><div className="rotulo mb-0.5">Contacto</div><div className="text-sm">{[cliente?.telefono, cliente?.whatsapp && `WhatsApp ${cliente.whatsapp}`].filter(Boolean).join(" · ") || "—"}</div><div className="text-sm text-suave">{cliente?.direccion}</div></div>
          <div><div className="rotulo mb-0.5">Notas</div><div className="text-sm">{c.notas ?? "—"}</div></div>
        </section>

        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Referencia", "Descripción", "Calidad", "Ubicación"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Cant.</th><th className="rotulo px-4 py-2.5 text-right">Precio</th><th className="rotulo px-4 py-2.5 text-right">Importe</th>
            </tr></thead>
            <tbody>
              {lineas.map((l) => (
                <tr key={l.id} className="border-b border-borde last:border-0">
                  <td className="px-4 py-2.5"><Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{l.referencia}</Enlace></td>
                  <td className="px-4 py-2.5">{l.nombre}</td>
                  <td className="px-4 py-2.5">{l.calidad ? nombreCalidad(l.calidad) : "—"}</td>
                  <td className="px-4 py-2.5 font-medium">{l.ubicacion ?? "—"}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{l.cantidad}</td>
                  <td className="num px-4 py-2.5">{rd(l.precio)}</td>
                  <td className="num px-4 py-2.5">{rd(l.cantidad * l.precio)}</td>
                </tr>
              ))}
            </tbody>
            <tfoot className="text-sm">
              <tr className="border-t border-borde"><td colSpan={6} className="px-4 pt-2.5 text-right text-suave">Subtotal</td><td className="num px-4 pt-2.5">{rd(c.subtotal)}</td></tr>
              {Number(c.descuento) > 0 && <tr><td colSpan={6} className="px-4 text-right text-suave">Descuento ({pct(c.descuento)})</td><td className="num px-4">− {rd(c.subtotal - c.total)}</td></tr>}
              <tr className="font-semibold"><td colSpan={6} className="px-4 pb-2.5 text-right">Total</td><td className="num px-4 pb-2.5">{rd(c.total)}</td></tr>
            </tfoot>
          </table>
        </section>
      </div>

      {/* Lo que se imprime: orden de búsqueda, ordenada por ubicación para recorrer el almacén una sola vez */}
      <div className="solo-imprimir text-[12px] text-black">
        <div className="mb-3 flex items-start justify-between border-b-2 border-black pb-2">
          <div><div className="text-lg font-bold">ORDEN DE BÚSQUEDA</div><div>{empresa?.nombre}</div></div>
          <div className="text-right"><div className="text-lg font-bold">{numeroDoc("C", c.numero)}</div><div>{fecha(c.creado_en)}</div></div>
        </div>
        <div className="mb-3">Cliente: <b>{c.cliente_nombre}</b> · Registró: {c.creado_nombre}{c.notas ? ` · Nota: ${c.notas}` : ""}</div>
        <table className="w-full border-collapse">
          <thead><tr className="border-b border-black text-left">
            <th className="py-1 pr-2">Ubicación</th><th className="py-1 pr-2">Referencia</th><th className="py-1 pr-2">Descripción</th>
            <th className="py-1 pr-2 text-right">Cant.</th><th className="py-1 text-center">Encontrada</th>
          </tr></thead>
          <tbody>
            {porUbicacion.map((l) => (
              <tr key={l.id} className="border-b border-zinc-400">
                <td className="py-1.5 pr-2 text-[14px] font-bold">{l.ubicacion ?? "SIN UBICACIÓN"}</td>
                <td className="py-1.5 pr-2 font-mono">{l.referencia}</td>
                <td className="py-1.5 pr-2">{l.nombre}</td>
                <td className="py-1.5 pr-2 text-right text-[14px] font-bold">{l.cantidad}</td>
                <td className="py-1.5 text-center">☐</td>
              </tr>
            ))}
          </tbody>
        </table>
        <div className="mt-8 flex gap-10"><div>Buscado por: ______________________</div><div>Hora: __________</div></div>
        <div className="mt-2 text-[10px]">{lineas.length} {articulo.plural.toLowerCase()} · {lineas.reduce((s, l) => s + l.cantidad, 0)} unidades</div>
      </div>
    </>
  );
}
