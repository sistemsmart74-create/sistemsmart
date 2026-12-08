import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { pct, rd } from "../lib/formato";
import { Aviso, Cargando, MensajeError } from "../lib/ui";
import Icono from "../lib/Icono";

// Recibir la orden ordenada (compras fase 3, rpc ordenada_recibir): llega el contenedor.
// Costo RD$ = precio del proveedor × tasa del día. Margen = el último de cada pieza (así el precio sigue al costo);
// el admin puede cambiar margen o precio. Lo que no llegó vuelve al backorder.
export const MARGEN_ALTO = 100;
export const MARGEN_BAJO = 80;

const usd = (n) => (n == null ? "—" : `US$ ${Number(n).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
const r2 = (n) => Math.round(n * 100) / 100;

export default function RecibirOrdenada({ orden, onListo, onCancelar }) {
  const { perfil, empresa } = useSesion();
  const admin = !!perfil.es_admin;
  const sobrePrecio = empresa.margen_modo === "precio";
  const enDolares = orden.moneda === "USD";
  const [lineas, setLineas] = useState(null);
  const [tasa, setTasa] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);

  useEffect(() => {
    (async () => {
      try {
        const [ls, ultima] = await Promise.all([
          q(db.rpc("ordenada_para_recibir", { p_orden: orden.id })),
          enDolares ? q(db.from("vista_ordenes").select("tasa, enviada_en").gt("tasa", 0).order("enviada_en", { ascending: false }).limit(1)) : [],
        ]);
        setLineas(ls.map((l) => ({ ...l, llego: String(l.cantidad), margen: "", precio: "" })));
        if (ultima[0]?.tasa) setTasa(String(ultima[0].tasa));
      } catch (e) { setError(e.message); }
    })();
  }, [orden.id]);

  if (!lineas) return error ? <MensajeError>{error}</MensajeError> : <Cargando />;

  const t = enDolares ? Number(tasa) : 1;
  const precioDe = (c, m) => (c > 0 && m >= 0 && !(sobrePrecio && m >= 100) ? r2(sobrePrecio ? c / (1 - m / 100) : c * (1 + m / 100)) : null);
  const margenDe = (c, p) => (c > 0 && p > 0 ? r2(sobrePrecio ? (1 - c / p) * 100 : (p / c - 1) * 100) : null);
  /** Lo que va a quedar en cada pieza (la misma cuenta que la base). */
  const calc = (l) => {
    const costo = t > 0 && l.costo_moneda != null ? r2(Number(l.costo_moneda) * t) : null;
    if (l.precio !== "" && Number(l.precio) > 0) return { costo, precio: Number(l.precio), margen: margenDe(costo, Number(l.precio)) };
    const base = l.margen_linea ?? l.margen_anterior;       // el de la línea (borrador) o el último de la pieza
    const m = l.margen !== "" ? Number(l.margen) : base != null ? Number(base) : null;
    return { costo, margen: m, precio: m == null ? null : precioDe(costo, m) };
  };
  const poner = (i, k, v) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, [k]: v } : l)));
  const filas = lineas.map((l) => ({ l, c: calc(l), n: Number(l.llego) }));
  const llegan = filas.filter((f) => f.n > 0);
  const faltan = filas.reduce((s, f) => s + Math.max(0, f.l.cantidad - (f.n || 0)), 0);
  const sinPrecio = llegan.filter((f) => !(f.c.precio > 0));
  const altos = llegan.filter((f) => f.c.margen > MARGEN_ALTO).length;
  const bajos = llegan.filter((f) => f.c.margen != null && f.c.margen < MARGEN_BAJO).length;
  const tot = llegan.reduce((s, f) => ({ costo: s.costo + f.n * (f.c.costo || 0), venta: s.venta + f.n * (f.c.precio || 0), u: s.u + f.n }), { costo: 0, venta: 0, u: 0 });

  async function recibir() {
    setError("");
    if (enDolares && !(t > 0)) return setError("Escriba la tasa del dólar de hoy.");
    if (filas.some((f) => !Number.isInteger(f.n) || f.n < 0 || f.n > f.l.cantidad)) return setError("Revise lo que llegó: entero, de 0 a lo ordenado.");
    if (!llegan.length) return setError("No llegó nada: si el contenedor no viene, anule la orden.");
    if (sinPrecio.length) return setError(`Falta margen o precio en: ${sinPrecio.map((f) => f.l.referencia).join(", ")}`);
    if (!confirm(`Entran ${tot.u} unidades al inventario${faltan ? ` y ${faltan} vuelven al backorder` : ""}. ¿Recibir la orden?`)) return;
    setOcupado(true);
    try {
      const r = await q(db.rpc("ordenada_recibir", {
        p_orden: orden.id, p_tasa: enDolares ? t : null,
        p_lineas: lineas.map((l) => ({
          linea_id: l.linea_id, cantidad: Number(l.llego),
          ...(admin ? { margen: l.margen === "" ? null : Number(l.margen), precio: l.precio === "" ? null : Number(l.precio) } : {}),
        })),
      }));
      onListo(r);
    } catch (e) { setError(e.message); setOcupado(false); }
  }

  return (
    <section className="tarjeta mb-4 overflow-hidden">
      <div className="flex flex-wrap items-end gap-4 border-b border-borde p-4">
        <div className="min-w-0 flex-1">
          <h2 className="text-lg font-semibold">{orden.estado === "borrador" ? "Dar entrada al inventario" : "Recibir la orden"}</h2>
          <p className="text-sm text-suave">
            Escriba lo que llegó. Cada pieza mantiene su último margen{admin ? "; puede cambiar margen o precio" : " (el margen y el precio los cambia el administrador)"}.
            Lo que no llegó vuelve al backorder.
          </p>
        </div>
        {enDolares && (
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-suave">Tasa del dólar de hoy (RD$ por US$)</span>
            <input type="number" min="0" step="0.01" className="campo w-40 text-right tabular-nums" value={tasa} onChange={(e) => setTasa(e.target.value)} autoFocus />
          </label>
        )}
      </div>

      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead>
            <tr className="border-b border-borde bg-zinc-50 text-left">
              <th className="rotulo px-4 py-2.5">Artículo</th>
              <th className="rotulo px-3 py-2.5 text-right">Ordenada</th>
              <th className="rotulo px-3 py-2.5 text-right">Llegó</th>
              {enDolares && <th className="rotulo px-3 py-2.5 text-right">Unit. US$</th>}
              {enDolares && <th className="rotulo px-3 py-2.5 text-right">Total US$</th>}
              <th className="rotulo px-3 py-2.5 text-right">Costo unit. RD$</th>
              <th className="rotulo px-3 py-2.5 text-right">Margen %</th>
              <th className="rotulo px-3 py-2.5 text-right">Precio de venta</th>
            </tr>
          </thead>
          <tbody>
            {filas.map(({ l, c, n }, i) => {
              const alto = c.margen > MARGEN_ALTO, bajo = c.margen != null && c.margen < MARGEN_BAJO;
              return (
                <tr key={l.linea_id} className={`border-b border-borde last:border-0 ${n === 0 ? "opacity-50" : ""}`}>
                  <td className="px-4 py-2"><div className="whitespace-nowrap font-mono font-medium">{l.referencia}</div><div className="text-suave">{l.nombre}</div></td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.cantidad}</td>
                  <td className="px-3 py-2 text-right">
                    <input type="number" min="0" max={l.cantidad} step="1" className="campo w-20 text-right tabular-nums" value={l.llego} onChange={(e) => poner(i, "llego", e.target.value)} />
                    {n < l.cantidad && n >= 0 && <div className="mt-0.5 whitespace-nowrap text-xs text-aviso">{l.cantidad - n} al backorder</div>}
                  </td>
                  {enDolares && <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums text-suave">{usd(l.costo_moneda)}</td>}
                  {enDolares && <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums">{l.costo_moneda == null ? "—" : usd((n || 0) * Number(l.costo_moneda))}</td>}
                  <td className="whitespace-nowrap px-3 py-2 text-right">
                    <span className="tabular-nums">{rd(c.costo)}</span>
                    {l.costo_anterior != null && c.costo != null && Number(l.costo_anterior) !== c.costo && <div className="text-xs text-suave">antes {rd(l.costo_anterior)}</div>}
                  </td>
                  <td className="px-3 py-2 text-right">
                    {admin ? (
                      <input type="number" min="0" step="0.01" className={`campo w-24 text-right tabular-nums ${alto || bajo ? "border-amber-400" : ""}`}
                        value={l.precio !== "" ? (c.margen ?? "") : l.margen} disabled={l.precio !== ""}
                        placeholder={(l.margen_linea ?? l.margen_anterior) != null ? String(Number(l.margen_linea ?? l.margen_anterior)) : "Margen"}
                        onChange={(e) => poner(i, "margen", e.target.value)} />
                    ) : <span className="tabular-nums">{pct(c.margen)}</span>}
                    {alto && <div className="mt-0.5 whitespace-nowrap text-xs text-aviso">Muy alto (más de {MARGEN_ALTO} %)</div>}
                    {bajo && <div className="mt-0.5 whitespace-nowrap text-xs text-aviso">Muy bajo (menos de {MARGEN_BAJO} %)</div>}
                    {(l.margen_linea ?? l.margen_anterior) == null && l.margen === "" && l.precio === "" && <div className="mt-0.5 whitespace-nowrap text-xs text-error">Sin margen anterior</div>}
                  </td>
                  <td className="px-3 py-2 text-right">
                    {admin ? (
                      <input type="number" min="0" step="0.01" className="campo w-28 text-right tabular-nums" value={l.precio}
                        placeholder={c.precio != null ? String(c.precio) : "Precio"} onChange={(e) => poner(i, "precio", e.target.value)} />
                    ) : <span className="font-semibold tabular-nums">{rd(c.precio)}</span>}
                    {l.precio_actual > 0 && c.precio != null && Number(l.precio_actual) !== c.precio && <div className="mt-0.5 whitespace-nowrap text-xs text-suave">hoy {rd(l.precio_actual)}</div>}
                  </td>
                </tr>
              );
            })}
          </tbody>
          <tfoot>
            <tr className="border-t border-borde bg-zinc-50 font-medium">
              <td className="px-4 py-2.5">{llegan.length} de {lineas.length} artículos</td>
              <td />
              <td className="px-3 py-2.5 text-right tabular-nums">{tot.u}</td>
              {enDolares && <td />}
              {enDolares && <td className="whitespace-nowrap px-3 py-2.5 text-right tabular-nums">{usd(llegan.reduce((s, f) => s + f.n * (Number(f.l.costo_moneda) || 0), 0))}</td>}
              <td className="whitespace-nowrap px-3 py-2.5 text-right tabular-nums">{rd(tot.costo)}</td>
              <td className="px-3 py-2.5 text-right tabular-nums text-suave" title="Margen de lo que llegó">{tot.costo > 0 && tot.venta > 0 ? pct(margenDe(tot.costo, tot.venta)) : "—"}</td>
              <td className="whitespace-nowrap px-3 py-2.5 text-right tabular-nums">{rd(tot.venta)}</td>
            </tr>
          </tfoot>
        </table>
      </div>

      <div className="border-t border-borde p-4">
        {(altos > 0 || bajos > 0) && (
          <Aviso tono="aviso" titulo="Revise los márgenes">
            {altos > 0 && <div>{altos} pieza{altos === 1 ? "" : "s"} con margen de más de {MARGEN_ALTO} %.</div>}
            {bajos > 0 && <div>{bajos} pieza{bajos === 1 ? "" : "s"} con margen de menos de {MARGEN_BAJO} %.</div>}
          </Aviso>
        )}
        <MensajeError>{error}</MensajeError>
        <div className="flex flex-wrap items-center justify-end gap-2">
          <span className="mr-auto text-sm text-suave">Precio de venta = costo {sobrePrecio ? "÷ (1 − margen)" : "× (1 + margen)"}.</span>
          <button className="btn-secundario" onClick={onCancelar} disabled={ocupado}>Cancelar</button>
          <button className="btn-primario" onClick={recibir} disabled={ocupado}><Icono nombre="caja" />{ocupado ? "Recibiendo…" : "Recibir y dar entrada al inventario"}</button>
        </div>
      </div>
    </section>
  );
}
