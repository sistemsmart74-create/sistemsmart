import { useMemo, useState } from "react";
import { rd } from "../lib/formato";
import { Enlace } from "../lib/ruta";
import { Insignia } from "../lib/ui";
import { ESTADO_TR } from "../ventas/Pedidos";

// Secciones de la ficha de la pieza: transferencias de este sistema (TR y TA) e historial
// traído de Expherto (pieza_historial_anterior, 0034).

const dia = (f) => (f ? String(f).slice(0, 10).split("-").reverse().join("/") : "");
const cant = (n) => (Number(n) ? Number(n).toLocaleString("es-DO", { maximumFractionDigits: 2 }) : "");
const TONO_TR = { en_proceso: "contorno", en_camino: "aviso", recibida: "ok", anulada: "gris" };

/** Transferencias de este sistema en las que va la pieza. lineas: vista_traslado_lineas · traslados: vista_traslados. */
export function TransferenciasPieza({ lineas, traslados }) {
  const filas = lineas
    .map((l) => ({ ...l, t: traslados.find((t) => t.id === l.traslado_id) }))
    .filter((l) => l.t)
    .sort((a, b) => String(b.t.creada_en).localeCompare(String(a.t.creada_en)));
  return (
    <Marco titulo={`Transferencias${filas.length ? ` · ${filas.length}` : ""}`}>
      {filas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">No ha ido en ninguna transferencia en este sistema.</p> : (
        <TablaSimple columnas={["Transferencia", "Fecha", "De → a", "Cliente", "Cant.", "Estado"]}>
          {filas.map((l) => (
            <tr key={l.id} className="border-t border-borde">
              <td className="px-4 py-2"><Enlace a={`/inventario/transferencias/${l.t.id}`} className="whitespace-nowrap font-mono underline underline-offset-4">{l.t.documento}</Enlace></td>
              <td className="whitespace-nowrap px-4 py-2">{dia(l.t.creada_en)}</td>
              <td className="whitespace-nowrap px-4 py-2">{l.t.origen} → {l.t.destino}</td>
              <td className="px-4 py-2">{l.t.cliente_nombre ?? <span className="text-suave">Abastecimiento</span>}</td>
              <td className="px-4 py-2 tabular-nums">{l.cantidad}{l.cantidad < l.pedida && <span className="text-xs text-suave"> de {l.pedida}</span>}</td>
              <td className="px-4 py-2"><Insignia tono={TONO_TR[l.t.estado]}>{ESTADO_TR[l.t.estado]}</Insignia></td>
            </tr>
          ))}
        </TablaSimple>
      )}
    </Marco>
  );
}

const TIPOS = {
  SIC: "Venta (conduce)", FCN: "Compra", TME: "Transferencia (entra)", TMS: "Transferencia (sale)",
  DFV: "Devolución de cliente", DFC: "Devolución a proveedor", EIM: "Entrada de almacén", SIM: "Salida de almacén",
  EIR: "Retorno de mercancía",
};
const PESTANAS = [
  ["tarjetero", "Tarjetero", () => true],
  ["ventas", "Ventas", (h) => h.tipo === "SIC" || h.tipo === "DFV"],
  ["compras", "Compras", (h) => h.tipo === "FCN" || h.tipo === "DFC"],
  ["transferencias", "Transferencias", (h) => h.tipo === "TMS"],
];

/** Historial de Expherto (hasta el día de la carga). filas: pieza_historial_anterior. */
export function HistorialExpherto({ filas, verCostos }) {
  const [pestana, setPestana] = useState("tarjetero");
  const [todas, setTodas] = useState(false);
  const cuenta = useMemo(() => Object.fromEntries(PESTANAS.map(([k, , f]) => [k, filas.filter(f).length])), [filas]);
  if (!filas.length) return null;
  const elegidas = filas.filter(PESTANAS.find(([k]) => k === pestana)[2]);
  const vistas = todas ? elegidas : elegidas.slice(0, 100);
  const ventas = filas.filter((h) => h.tipo === "SIC");
  const unidades = ventas.reduce((s, h) => s + Number(h.salida), 0);
  const desde = filas.at(-1)?.fecha, hasta = filas[0]?.fecha;

  return (
    <Marco titulo={<>Historial de Expherto <span className="text-sm font-normal text-suave">· {dia(desde)} a {dia(hasta)} · vendidas {cant(unidades)} en {ventas.length} conduces</span></>}>
      <div className="flex flex-wrap gap-1 border-b border-borde px-3 py-2">
        {PESTANAS.map(([k, t]) => (
          <button key={k} type="button" onClick={() => { setPestana(k); setTodas(false); }}
            className={`rounded-md px-3 py-1 text-sm ${pestana === k ? "bg-zinc-900 text-white" : "text-suave hover:bg-zinc-100"}`}>
            {t} <span className="tabular-nums opacity-70">{cuenta[k]}</span>
          </button>
        ))}
      </div>
      {elegidas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">Nada en Expherto.</p> : (
        <div className="max-h-[32rem] overflow-auto">
          {pestana === "tarjetero" && (
            <TablaSimple columnas={["Fecha", "Movimiento", "Documento", "Almacén", "Entrada", "Salida", "Saldo alm.", "Saldo", "Detalle"]}>
              {vistas.map((h) => (
                <tr key={h.id} className="border-t border-borde">
                  <td className="whitespace-nowrap px-3 py-1.5">{dia(h.fecha)}</td>
                  <td className="whitespace-nowrap px-3 py-1.5">{TIPOS[h.tipo] ?? h.tipo}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{h.documento}</td>
                  <td className="px-3 py-1.5">{h.almacen}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums text-ok">{cant(h.entrada)}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums text-error">{cant(h.salida)}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums">{cant(h.saldo_almacen) || "0"}</td>
                  <td className="px-3 py-1.5 text-right font-medium tabular-nums">{cant(h.saldo) || "0"}</td>
                  <td className="px-3 py-1.5 text-suave">{h.tipo === "TME" || h.tipo === "TMS" ? `${h.origen ?? "?"} → ${h.destino ?? "?"}` : h.detalle}</td>
                </tr>
              ))}
            </TablaSimple>
          )}
          {pestana === "ventas" && (
            <TablaSimple columnas={["Fecha", "Conduce", "Factura", "Cliente", "Vendedor", "Cant.", "Precio", "Desc."]}>
              {vistas.map((h) => (
                <tr key={h.id} className="border-t border-borde">
                  <td className="whitespace-nowrap px-3 py-1.5">{dia(h.fecha)}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{h.tipo === "DFV" ? <span className="text-aviso">Devolución {h.documento}</span> : h.documento}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{h.factura}{h.ncf && <div className="text-suave">{h.ncf}</div>}</td>
                  <td className="px-3 py-1.5">{h.detalle}</td>
                  <td className="px-3 py-1.5 text-suave">{h.vendedor}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums">{h.tipo === "DFV" ? `+${cant(h.entrada)}` : cant(h.salida)}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 text-right tabular-nums">{h.precio != null ? rd(h.precio) : ""}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums">{h.descuento ? `${Number(h.descuento)}%` : ""}</td>
                </tr>
              ))}
            </TablaSimple>
          )}
          {pestana === "compras" && (
            <TablaSimple columnas={["Fecha", "Compra", "Factura del proveedor", "Proveedor", "Almacén", "Cant.", ...(verCostos ? ["Precio", "Costo"] : [])]}>
              {vistas.map((h) => (
                <tr key={h.id} className="border-t border-borde">
                  <td className="whitespace-nowrap px-3 py-1.5">{dia(h.fecha)}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{h.tipo === "DFC" ? <span className="text-aviso">Devolución {h.documento}</span> : h.documento}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{h.factura}{h.ncf && <div className="text-suave">{h.ncf}</div>}</td>
                  <td className="px-3 py-1.5">{h.detalle}</td>
                  <td className="px-3 py-1.5">{h.almacen}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums">{h.tipo === "DFC" ? `−${cant(h.salida)}` : cant(h.entrada)}</td>
                  {verCostos && <td className="whitespace-nowrap px-3 py-1.5 text-right tabular-nums">{h.precio != null ? rd(h.precio) : ""}</td>}
                  {verCostos && <td className="whitespace-nowrap px-3 py-1.5 text-right tabular-nums">{h.costo != null ? rd(h.costo) : ""}</td>}
                </tr>
              ))}
            </TablaSimple>
          )}
          {pestana === "transferencias" && (
            <TablaSimple columnas={["Fecha", "Transferencia", "De → a", "Cant."]}>
              {vistas.map((h) => (
                <tr key={h.id} className="border-t border-borde">
                  <td className="whitespace-nowrap px-3 py-1.5">{dia(h.fecha)}</td>
                  <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{h.documento}</td>
                  <td className="whitespace-nowrap px-3 py-1.5">{h.origen ?? h.almacen} → {h.destino ?? "?"}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums">{cant(h.salida)}</td>
                </tr>
              ))}
            </TablaSimple>
          )}
        </div>
      )}
      {!todas && elegidas.length > vistas.length && (
        <div className="border-t border-borde px-4 py-2 text-sm">
          <button type="button" className="btn-fantasma -ml-2 py-1" onClick={() => setTodas(true)}>Ver las {elegidas.length} (se ven las últimas 100)</button>
        </div>
      )}
    </Marco>
  );
}

function Marco({ titulo, children }) {
  return (
    <section className="tarjeta overflow-hidden">
      <h2 className="border-b border-borde px-4 py-3 font-medium">{titulo}</h2>
      {children}
    </section>
  );
}
function TablaSimple({ columnas, children }) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-sm">
        <thead className="sticky top-0"><tr className="bg-zinc-50 text-left">{columnas.map((c) => <th key={c} className="rotulo whitespace-nowrap px-3 py-2">{c}</th>)}</tr></thead>
        <tbody>{children}</tbody>
      </table>
    </div>
  );
}
