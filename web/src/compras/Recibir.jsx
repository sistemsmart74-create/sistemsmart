import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { pct, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError } from "../lib/ui";
import Icono from "../lib/Icono";

// Recibir la orden ordenada (compras fase 3, rpc ordenada_recibir): llega el contenedor.
// Costo RD$ = precio del proveedor × tasa del día. Margen = el último de cada pieza (así el precio sigue al costo);
// el admin puede cambiar margen o precio. Lo que no llegó vuelve al backorder.
// Compra internacional: «Liquidación aduanal» (como la del BL): los gastos sin ITBIS se reparten por valor
// (factor = 1 + gastos ÷ mercancía en RD$) y entran al costo de cada pieza. Compra local: NCF e ITBIS de la factura.
export const MARGEN_ALTO = 100;
export const MARGEN_BAJO = 80;

const usd = (n) => (n == null ? "—" : `US$ ${Number(n).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
const r2 = (n) => Math.round(n * 100) / 100;
const num = (v) => (v === "" || v == null ? 0 : Number(v));

// Renglones de la liquidación (mismos nombres que la recepción de compras y el BL del Portal).
export const ADUANA_CIF = [["valor_fob", "Valor FOB (RD$ declarado)"], ["seguro", "Seguro"], ["flete", "Flete / embarque"], ["otros_impuestos", "Otros impuestos"]];
export const ADUANA = [["gravamen", "Gravamen"], ["selectivo", "Selectivo"], ["itbis_aduana", "ITBIS de aduana"], ["recargo", "Recargo"], ["otros_aduana", "Otros"]];
export const LOCALES = [["acarreo", "Acarreo"], ["almacenaje", "Almacenaje"], ["gestion", "Gestión (agente aduanal)"], ["courier", "Courier"], ["otros_locales", "Otros"], ["itbis_locales", "ITBIS de gastos locales"]];
const MONTOS = [...ADUANA_CIF, ...ADUANA, ...LOCALES].map(([k]) => k);
/** Gastos que van al costo: todo menos los dos ITBIS (son crédito fiscal). Misma cuenta que la base. */
export const capitalizable = (l) => MONTOS.filter((k) => k !== "valor_fob" && k !== "itbis_aduana" && k !== "itbis_locales").reduce((s, k) => s + num(l[k]), 0);
export const totalesLiquidacion = (l) => ({
  cif: num(l.valor_fob) + num(l.seguro) + num(l.flete) + num(l.otros_impuestos),
  aduana: num(l.seguro) + num(l.flete) + num(l.otros_impuestos) + ADUANA.reduce((s, [k]) => s + num(l[k]), 0),
  locales: LOCALES.reduce((s, [k]) => s + num(l[k]), 0),
  itbis: num(l.itbis_aduana) + num(l.itbis_locales),
  capitalizable: capitalizable(l),
});

export default function RecibirOrdenada({ orden, onListo, onCancelar }) {
  const { perfil, empresa } = useSesion();
  const admin = !!perfil.es_admin;
  const sobrePrecio = empresa.margen_modo === "precio";
  const enDolares = orden.moneda === "USD";
  const [lineas, setLineas] = useState(null);
  const [tasa, setTasa] = useState("");
  const [conLiq, setConLiq] = useState(enDolares);
  const [liq, setLiq] = useState({ bl: "", naviera: "", contenedores: "", dua: "", ...Object.fromEntries(MONTOS.map((k) => [k, ""])) });
  const [fiscal, setFiscal] = useState({ ncf: "", itbis_proveedor: "" });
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
  // Mercancía en RD$ de lo que llega (base del reparto) y factor de gastos.
  const mercancia = lineas.reduce((s, l) => s + (Number(l.llego) || 0) * (l.costo_moneda != null && t > 0 ? r2(Number(l.costo_moneda) * t) : 0), 0);
  const tl = totalesLiquidacion(liq);
  const factor = conLiq && tl.capitalizable > 0 && mercancia > 0 ? 1 + tl.capitalizable / mercancia : 1;
  const precioDe = (c, m) => (c > 0 && m >= 0 && !(sobrePrecio && m >= 100) ? r2(sobrePrecio ? c / (1 - m / 100) : c * (1 + m / 100)) : null);
  const margenDe = (c, p) => (c > 0 && p > 0 ? r2(sobrePrecio ? (1 - c / p) * 100 : (p / c - 1) * 100) : null);
  /** Lo que va a quedar en cada pieza (la misma cuenta que la base). */
  const calc = (l) => {
    const costo = t > 0 && l.costo_moneda != null ? r2(Number(l.costo_moneda) * t * factor) : null;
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
    if (conLiq && MONTOS.some((k) => liq[k] !== "" && !(Number(liq[k]) >= 0))) return setError("Revise la liquidación: solo números, sin negativos.");
    if (!confirm(`Entran ${tot.u} unidades al inventario${faltan ? ` y ${faltan} vuelven al backorder` : ""}. ¿Recibir la orden?`)) return;
    setOcupado(true);
    try {
      const r = await q(db.rpc("ordenada_recibir", {
        p_orden: orden.id, p_tasa: enDolares ? t : null,
        p_lineas: lineas.map((l) => ({
          linea_id: l.linea_id, cantidad: Number(l.llego),
          ...(admin ? { margen: l.margen === "" ? null : Number(l.margen), precio: l.precio === "" ? null : Number(l.precio) } : {}),
        })),
        p_liquidacion: {
          ...(conLiq ? { ...liq, ...Object.fromEntries(MONTOS.map((k) => [k, num(liq[k])])) } : {}),
          ...(!enDolares ? { ncf: fiscal.ncf || null, itbis_proveedor: num(fiscal.itbis_proveedor) } : {}),
        },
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

      {!enDolares && (
        <div className="grid gap-3 border-b border-borde p-4 sm:grid-cols-[14rem_12rem_1fr]">
          <Campo etiqueta="NCF de la factura del proveedor"><input className="campo font-mono uppercase" value={fiscal.ncf} placeholder="B0100000001" onChange={(e) => setFiscal((f) => ({ ...f, ncf: e.target.value }))} /></Campo>
          <Campo etiqueta="ITBIS de la factura (RD$)"><input className="campo text-right tabular-nums" inputMode="decimal" value={fiscal.itbis_proveedor} placeholder="0.00" onChange={(e) => setFiscal((f) => ({ ...f, itbis_proveedor: e.target.value }))} /></Campo>
          <p className="self-end pb-2 text-xs text-suave">El ITBIS no entra al costo de las piezas: va como crédito fiscal, se suma a lo que se le debe al proveedor y sale en el 606.</p>
        </div>
      )}

      <div className="border-b border-borde p-4">
        <label className="inline-flex items-center gap-2 text-sm font-medium">
          <input type="checkbox" className="size-4 accent-zinc-900" checked={conLiq} onChange={(e) => setConLiq(e.target.checked)} />
          Liquidación aduanal y gastos de importación
        </label>
        {conLiq && (
          <div className="mt-3 space-y-4">
            <div className="grid gap-3 sm:grid-cols-4">
              <Campo etiqueta="BL"><input className="campo font-mono uppercase" value={liq.bl} onChange={(e) => setLiq((x) => ({ ...x, bl: e.target.value }))} placeholder="142650532107" /></Campo>
              <Campo etiqueta="Naviera"><input className="campo" value={liq.naviera} onChange={(e) => setLiq((x) => ({ ...x, naviera: e.target.value }))} placeholder="EVERGREEN" /></Campo>
              <Campo etiqueta="Contenedores"><input className="campo font-mono uppercase" value={liq.contenedores} onChange={(e) => setLiq((x) => ({ ...x, contenedores: e.target.value }))} placeholder="EGHU1234567, …" /></Campo>
              <Campo etiqueta="DUA (declaración)"><input className="campo font-mono" value={liq.dua} onChange={(e) => setLiq((x) => ({ ...x, dua: e.target.value }))} /></Campo>
            </div>
            <div className="grid gap-4 lg:grid-cols-4">
              <Bloque titulo="Valor CIF" filas={ADUANA_CIF} liq={liq} setLiq={setLiq} total={["Total CIF", tl.cif]}
                extra={mercancia > 0 && <button type="button" className="btn-fantasma px-0 py-0.5 text-xs" onClick={() => setLiq((x) => ({ ...x, valor_fob: String(r2(mercancia)) }))}>FOB = mercancía ({rd(mercancia)})</button>} />
              <Bloque titulo="Gastos de aduana" filas={ADUANA} liq={liq} setLiq={setLiq} total={["Total gasto aduanas", tl.aduana]} nota="Incluye flete y seguro" />
              <Bloque titulo="Gastos locales" filas={LOCALES} liq={liq} setLiq={setLiq} total={["Total gasto local", tl.locales]} />
              <div className="rounded-md bg-zinc-50 p-3 text-sm">
                <dl className="space-y-1.5">
                  <Fila t="Mercancía (US$ × tasa)" v={rd(mercancia)} />
                  <Fila t="Total gastos" v={rd(tl.aduana + tl.locales)} />
                  <Fila t="Total general" v={rd(mercancia + tl.aduana + tl.locales)} fuerte />
                  <Fila t="ITBIS (crédito fiscal)" v={rd(tl.itbis)} />
                  <Fila t="Gastos que van al costo" v={rd(tl.capitalizable)} />
                  <Fila t="% de gastos" v={mercancia > 0 ? pct(r2((factor - 1) * 100)) : "—"} fuerte />
                </dl>
                <p className="mt-2 text-xs text-suave">Costo de cada pieza = precio US$ × tasa × {factor.toFixed(4)}. Los dos ITBIS no entran al costo.</p>
              </div>
            </div>
          </div>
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
              <th className="rotulo px-3 py-2.5 text-right">{factor > 1 ? "Costo unit. RD$ con gastos" : "Costo unit. RD$"}</th>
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

function Bloque({ titulo, filas, liq, setLiq, total, nota, extra }) {
  return (
    <div className="space-y-1.5">
      <div className="rotulo">{titulo}</div>
      {filas.map(([k, t]) => (
        <label key={k} className="flex items-center justify-between gap-2 text-sm">
          <span className="text-suave">+ {t}</span>
          <input className="campo w-32 py-1 text-right tabular-nums" inputMode="decimal" value={liq[k]} placeholder="0.00"
            onChange={(e) => setLiq((x) => ({ ...x, [k]: e.target.value }))} />
        </label>
      ))}
      {extra}
      <div className="flex justify-between border-t border-borde pt-1.5 text-sm font-semibold"><span>{total[0]}</span><span className="tabular-nums">{rd(total[1])}</span></div>
      {nota && <div className="text-xs text-suave">{nota}</div>}
    </div>
  );
}

function Fila({ t, v, fuerte }) {
  return <div className={`flex justify-between gap-2 ${fuerte ? "font-semibold" : ""}`}><dt className="text-suave">{t}</dt><dd className="tabular-nums">{v}</dd></div>;
}

/** Liquidación guardada de una orden ya recibida (solo con el permiso de costos). */
export function LiquidacionVer({ orden }) {
  const [l, setL] = useState(undefined);
  useEffect(() => {
    q(db.from("vista_liquidaciones").select("*").eq("entrada_id", orden.id)).then((r) => setL(r[0] ?? null)).catch(() => setL(null));
  }, [orden.id]);
  if (!l) return null;
  const merc = Number(l.mercancia ?? 0);
  return (
    <section className="tarjeta mb-4 p-4">
      <h2 className="mb-1 font-semibold">Liquidación aduanal</h2>
      <p className="mb-3 text-sm text-suave">
        {[l.bl && `BL ${l.bl}`, l.naviera, l.contenedores && `Contenedores ${l.contenedores}`, l.dua && `DUA ${l.dua}`].filter(Boolean).join(" · ") || "Sin datos del BL"}
      </p>
      <div className="grid gap-4 text-sm sm:grid-cols-2 lg:grid-cols-4">
        {[["Valor CIF", ADUANA_CIF, l.cif], ["Gastos de aduana", ADUANA, l.total_aduana], ["Gastos locales", LOCALES, l.total_locales]].map(([t, filas, tot]) => (
          <dl key={t} className="space-y-1">
            <div className="rotulo">{t}</div>
            {filas.filter(([k]) => Number(l[k]) > 0).map(([k, n]) => <Fila key={k} t={n} v={rd(l[k])} />)}
            <div className="border-t border-borde pt-1"><Fila t="Total" v={rd(tot)} fuerte /></div>
          </dl>
        ))}
        <dl className="space-y-1 rounded-md bg-zinc-50 p-3">
          <Fila t="Mercancía" v={rd(merc)} />
          <Fila t="Gastos al costo" v={rd(l.capitalizable)} />
          <Fila t="ITBIS (crédito fiscal)" v={rd(l.itbis)} />
          <Fila t="Entró al inventario" v={rd(merc + Number(l.capitalizable))} fuerte />
          <Fila t="% de gastos" v={pct(r2((Number(l.factor) - 1) * 100))} fuerte />
        </dl>
      </div>
    </section>
  );
}
