import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { dia, fecha, numeroDoc, rd, totales } from "../lib/formato";
import { vencimientoRetencion } from "./Conduce";
import { Cargando, MensajeError, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

// Estados del conduce: Retenido (piezas apartadas) → Buscado → Facturado; o Anulado (se liberan).
export const ESTADOS_CONDUCE = {
  retenido: { texto: "Retenido · por buscar", clase: "bg-amber-50 text-aviso" },
  preparado: { texto: "Buscado · por facturar", clase: "bg-blue-50 text-blue-700" },
  facturado: { texto: "Facturado", clase: "bg-green-50 text-ok" },
  anulado: { texto: "Anulado", clase: "bg-zinc-100 text-zinc-500 line-through" },
};

export function EstadoConduce({ estado }) {
  const e = ESTADOS_CONDUCE[estado];
  return <span className={`whitespace-nowrap rounded px-2 py-0.5 text-xs font-medium ${e?.clase}`}>{e?.texto ?? estado}</span>;
}

export default function Conduces() {
  const { puede, empresa, opciones } = useSesion();
  const [estado, setEstado] = useState("abiertos");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    setFilas(null);
    let c = db.from("vista_conduces").select("*").order("numero", { ascending: false }).limit(300);
    if (estado === "abiertos") c = c.in("estado", ["retenido", "preparado"]);
    else if (estado) c = c.eq("estado", estado);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [estado]);

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={puede("conduces") && (
        <button className="btn-primario" onClick={() => ir("/conduces/nuevo")}><Icono nombre="mas" />Nuevo conduce</button>
      )}>Conduces</Titulo>
      <div className="mb-4 flex flex-wrap gap-1.5">
        {[["abiertos", "Por buscar y por facturar"], ["retenido", "Por buscar"], ["preparado", "Por facturar"], ["facturado", "Facturados"], ["anulado", "Anulados"], ["", "Todos"]].map(([v, t]) => (
          <button key={v} onClick={() => setEstado(v)}
            className={`rounded-full px-3 py-1 text-sm ${estado === v ? "bg-zinc-900 text-white" : "bg-superficie text-zinc-700 ring-1 ring-borde hover:bg-zinc-50"}`}>{t}</button>
        ))}
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="lista" titulo="No hay conduces aquí">{puede("conduces") && "Cree uno con «Nuevo conduce»."}</Vacio></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Conduce", "Fecha", "Cliente", "Artículos", "Registró"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Total</th>
              <th className="rotulo px-4 py-2.5">Estado</th>
              <th className="rotulo px-4 py-2.5">Retención</th>
              <th className="rotulo px-4 py-2.5">Factura</th>
            </tr></thead>
            <tbody>
              {filas.map((c) => (
                <tr key={c.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/conduces/${c.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">{numeroDoc("C", c.numero)}</Enlace></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(c.creado_en)}</td>
                  <td className="px-4 py-2.5">{c.cliente_nombre}</td>
                  <td className="px-4 py-2.5 tabular-nums">{c.lineas} <span className="text-suave">({c.piezas} unid.)</span></td>
                  <td className="px-4 py-2.5">{c.creado_nombre}</td>
                  <td className="num px-4 py-2.5">{rd(totales(c.subtotal, c.descuento, opciones).total)}</td>
                  <td className="px-4 py-2.5"><EstadoConduce estado={c.estado} /></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{["retenido", "preparado"].includes(c.estado) ? (() => {
                    const { vence, faltan } = vencimientoRetencion(c, empresa.dias_retencion ?? 3);
                    return faltan < 0 ? <span className="rounded bg-red-50 px-2 py-0.5 text-xs font-medium text-error">Vencida {dia(vence)}</span>
                      : <span className={faltan <= 1 ? "text-aviso" : "text-suave"}>Hasta {dia(vence)}</span>;
                  })() : "—"}</td>
                  <td className="px-4 py-2.5">{c.factura_id ? <Enlace a={`/facturas/${c.factura_id}`} className="font-mono underline underline-offset-4">{numeroDoc("F", c.factura_numero)}</Enlace> : "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}
