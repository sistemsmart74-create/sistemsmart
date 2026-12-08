import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { fecha, numeroDoc, rd } from "../lib/formato";
import { Cargando, MensajeError, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

// Órdenes de compra: la mercancía entra al inventario SOLO al tocar "Recibir orden de compra" (con los datos de la factura).
export const ESTADOS_ORDEN = {
  borrador: { texto: "Borrador", clase: "bg-amber-50 text-aviso" },
  ordenada: { texto: "Ordenada · en camino", clase: "bg-sky-50 text-sky-800" },
  pendiente_costo: { texto: "En inventario · falta costo", clase: "bg-zinc-100 text-zinc-700" },
  costeada: { texto: "Enviada al inventario", clase: "bg-green-50 text-ok" },
  anulada: { texto: "Anulada", clase: "bg-zinc-100 text-zinc-500 line-through" },
};

export default function Ordenes() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [estado, setEstado] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    let consulta = db.from("vista_ordenes").select("*").order("numero", { ascending: false }).limit(300);
    if (estado) consulta = consulta.eq("estado", estado);
    q(consulta).then(setFilas).catch((e) => setError(e.message));
  }, [estado]);

  const verCostos = puede("costos");
  return (
    <>
      <Titulo antetitulo="Compras" acciones={
        <button className="btn-primario" onClick={() => ir("/compras/nueva")}><Icono nombre="mas" />Nueva orden de compra</button>
      }>
        Órdenes de compra
      </Titulo>
      <div className="mb-4 flex flex-wrap gap-1.5">
        {[["", "Todas"], ["borrador", "Borradores"], ["ordenada", "Ordenadas · en camino"], ["costeada", "Enviadas al inventario"], ["anulada", "Anuladas"]].map(([v, t]) => (
          <button key={v} onClick={() => setEstado(v)}
            className={`rounded-full px-3 py-1 text-sm ${estado === v ? "bg-zinc-900 text-white" : "bg-superficie text-zinc-700 ring-1 ring-borde hover:bg-zinc-50"}`}>{t}</button>
        ))}
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="lista" titulo="No hay órdenes">Cree una con «Nueva orden de compra».</Vacio></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-borde bg-zinc-50 text-left">
                {["Orden", "Fecha", "Proveedor", "Factura del proveedor", "Artículos"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
                {verCostos && <th className="rotulo px-4 py-2.5 text-right">Costo total</th>}
                <th className="rotulo px-4 py-2.5 text-right">Venta total</th>
                <th className="rotulo px-4 py-2.5">Estado</th>
              </tr>
            </thead>
            <tbody>
              {filas.map((o) => (
                <tr key={o.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/compras/${o.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">{numeroDoc("OC", o.numero)}</Enlace></td>
                  <td className="px-4 py-2.5 whitespace-nowrap">{fecha(o.creado_en)}</td>
                  <td className="px-4 py-2.5">{o.proveedor ?? "—"}</td>
                  <td className="px-4 py-2.5">{o.documento ?? "—"}</td>
                  <td className="px-4 py-2.5 tabular-nums">{o.lineas} <span className="text-suave">({o.unidades} unid.)</span></td>
                  {verCostos && <td className="num whitespace-nowrap px-4 py-2.5">{o.moneda === "USD" ? <>
                    US$ {Number(o.total_moneda ?? 0).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}
                    {o.total_costo != null && o.estado === "costeada" && <div className="text-xs text-suave">{rd(o.total_costo)}{o.tasa && ` · tasa ${Number(o.tasa)}`}</div>}
                  </> : rd(o.total_costo)}</td>}
                  <td className="num px-4 py-2.5">{o.estado === "ordenada" || (o.estado === "borrador" && o.moneda === "USD") ? <span className="text-suave">al dar entrada</span> : rd(o.total_venta)}</td>
                  <td className="px-4 py-2.5"><span className={`whitespace-nowrap rounded px-2 py-0.5 text-xs font-medium ${ESTADOS_ORDEN[o.estado]?.clase}`}>{ESTADOS_ORDEN[o.estado]?.texto}</span></td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}
