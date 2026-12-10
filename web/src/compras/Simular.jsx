import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { fecha, numeroDoc, pct, rd } from "../lib/formato";
import { Aviso, Cargando, MensajeError, Metrica } from "../lib/ui";
import Icono from "../lib/Icono";

// Simular la orden ANTES de recibirla (0037): con la tasa, el descuento y un % de gastos estimado
// (el del último contenedor, o calculado con el flete y los gastos que se esperan) muestra, pieza por pieza,
// el costo que va a quedar, el margen que daría el precio de HOY y el precio con el que va a quedar
// (sube con su margen; si baja, se queda el de hoy). No guarda nada.

const r2 = (n) => Math.round(n * 100) / 100;
const num = (v) => (v === "" || v == null ? 0 : Number(v));
const dinero = (n, usd) => (n == null ? "—" : usd ? `US$ ${Number(n).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` : rd(n));

export default function SimularOrden({ orden, onCerrar }) {
  const { empresa } = useSesion();
  const sobrePrecio = empresa.margen_modo === "precio";
  const enDolares = orden.moneda === "USD";
  const [lineas, setLineas] = useState(null);
  const [hist, setHist] = useState([]);
  const [tasa, setTasa] = useState("");
  const [desc, setDesc] = useState("0");
  const [gastos, setGastos] = useState("");
  const [flete, setFlete] = useState("");
  const [otros, setOtros] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    (async () => {
      try {
        const [ls, h, ultima] = await Promise.all([
          q(db.rpc("ordenada_para_recibir", { p_orden: orden.id })),
          q(db.rpc("gastos_importacion_historial", { p_limite: 8, p_excluir: orden.id })),
          enDolares ? q(db.from("vista_ordenes").select("tasa, enviada_en").gt("tasa", 0).order("enviada_en", { ascending: false }).limit(1)) : [],
        ]);
        setLineas(ls); setHist(h);
        if (h[0]) setGastos(String(h[0].pct));
        else setGastos("0");
        if (ultima[0]?.tasa) setTasa(String(ultima[0].tasa));
      } catch (e) { setError(e.message); }
    })();
  }, [orden.id]);

  if (!lineas) return <section className="tarjeta mb-4 p-4">{error ? <MensajeError>{error}</MensajeError> : <Cargando />}</section>;

  const t = enDolares ? num(tasa) : 1;
  const d = 1 - Math.min(Math.max(num(desc), 0), 99.999) / 100;
  const factor = 1 + Math.max(num(gastos), 0) / 100;
  const mercancia = lineas.reduce((s, l) => s + l.cantidad * (l.costo_moneda != null ? r2(Number(l.costo_moneda) * d * t) : 0), 0);
  // Ayuda: % = (flete × tasa + otros gastos) ÷ mercancía. Sin el ITBIS de aduana (va al crédito fiscal).
  const pctCalculado = mercancia > 0 && (num(flete) > 0 || num(otros) > 0) ? r2(((num(flete) * t) + num(otros)) / mercancia * 100) : null;

  const precioDe = (c, m) => (c > 0 && m >= 0 && !(sobrePrecio && m >= 100) ? r2(sobrePrecio ? c / (1 - m / 100) : c * (1 + m / 100)) : null);
  const margenDe = (c, p) => (c > 0 && p > 0 ? r2(sobrePrecio ? (1 - c / p) * 100 : (p / c - 1) * 100) : null);

  const filas = lineas.map((l) => {
    const costo = t > 0 && l.costo_moneda != null ? r2(Number(l.costo_moneda) * d * t * factor) : null;
    const m = l.margen_linea ?? l.margen_anterior;
    const objetivo = m == null ? null : Number(m);
    const hoy = Number(l.precio_actual) || 0;
    const calculado = objetivo == null ? null : precioDe(costo, objetivo);
    const queda = calculado == null ? null : Math.max(calculado, hoy);
    const realHoy = margenDe(costo, hoy);
    const estado = calculado == null ? "sin" : hoy <= 0 || calculado > hoy + 0.009 ? "sube" : calculado < hoy - 0.009 ? "podria" : "igual";
    return { l, costo, objetivo, hoy, calculado, queda, realHoy, estado };
  });
  const suben = filas.filter((f) => f.estado === "sube");
  const podrian = filas.filter((f) => f.estado === "podria");
  const sinMargen = filas.filter((f) => f.estado === "sin");
  const tot = filas.reduce((s, f) => ({
    costo: s.costo + f.l.cantidad * (f.costo || 0),
    hoy: s.hoy + f.l.cantidad * f.hoy,
    queda: s.queda + f.l.cantidad * (f.queda || 0),
  }), { costo: 0, hoy: 0, queda: 0 });
  const ultimo = hist[0] ? Number(hist[0].pct) : null;
  const masCaro = ultimo != null && num(gastos) - ultimo >= 5;

  return (
    <section className="tarjeta mb-4 overflow-hidden">
      <div className="flex flex-wrap items-start gap-3 border-b border-borde p-4">
        <div className="min-w-0 flex-1">
          <h2 className="text-lg font-semibold">Simular costos y precios</h2>
          <p className="text-sm text-suave">Antes de que llegue: con un % de gastos estimado ve qué piezas quedarían por debajo de su margen con el precio de hoy. No guarda nada.</p>
        </div>
        <button className="btn-secundario" onClick={onCerrar}><Icono nombre="cerrar" />Cerrar</button>
      </div>

      <div className="grid gap-4 border-b border-borde p-4 lg:grid-cols-[auto_1fr]">
        <div className="flex flex-wrap items-end gap-3">
          {enDolares && (
            <label className="block">
              <span className="mb-1 block text-xs font-medium text-suave">Tasa (RD$ por US$)</span>
              <input type="number" min="0" step="0.01" className="campo w-32 text-right tabular-nums" value={tasa} onChange={(e) => setTasa(e.target.value)} />
            </label>
          )}
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-suave">Descuento %</span>
            <input type="number" min="0" max="99" step="0.01" className="campo w-24 text-right tabular-nums" value={desc} onChange={(e) => setDesc(e.target.value)} />
          </label>
          <label className="block">
            <span className="mb-1 block text-xs font-medium text-suave">% de gastos estimado</span>
            <input type="number" min="0" step="0.01" className="campo w-32 text-right tabular-nums" value={gastos} onChange={(e) => setGastos(e.target.value)} />
          </label>
        </div>
        <div className="rounded-md bg-zinc-50 p-3 text-sm">
          <div className="mb-2 font-medium">Calcular el % con lo que se espera pagar</div>
          <div className="flex flex-wrap items-end gap-3">
            <label className="block">
              <span className="mb-1 block text-xs text-suave">Flete ({enDolares ? "US$" : "RD$"})</span>
              <input type="number" min="0" step="0.01" className="campo w-32 text-right tabular-nums" value={flete} onChange={(e) => setFlete(e.target.value)} placeholder="8800" />
            </label>
            <label className="block">
              <span className="mb-1 block text-xs text-suave">Aduana y gastos locales (RD$, sin ITBIS)</span>
              <input type="number" min="0" step="0.01" className="campo w-40 text-right tabular-nums" value={otros} onChange={(e) => setOtros(e.target.value)} />
            </label>
            <div className="pb-2 tabular-nums">÷ mercancía {rd(mercancia)} = <b>{pctCalculado == null ? "—" : pct(pctCalculado)}</b></div>
            {pctCalculado != null && <button className="btn-secundario" onClick={() => setGastos(String(pctCalculado))}>Usar este %</button>}
          </div>
        </div>
      </div>

      <div className="p-4 pb-0">
        {enDolares && !(t > 0) && <Aviso tono="aviso">Escriba la tasa del dólar para calcular.</Aviso>}
        {masCaro && (
          <Aviso tono="aviso" titulo="Más caro que el último contenedor">
            El % estimado ({pct(num(gastos))}) es mayor que el del último contenedor recibido ({pct(ultimo)}, {numeroDoc("OC", hist[0].numero)}).
          </Aviso>
        )}
        <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Metrica titulo="Suben de precio" valor={suben.length} tono={suben.length ? "text-error" : ""} detalle="Con el precio de hoy quedarían por debajo de su margen" />
          <Metrica titulo="Podrían bajar" valor={podrian.length} detalle="El precio se queda; usted decide después" />
          <Metrica titulo="Margen con precios de hoy" valor={tot.costo > 0 && tot.hoy > 0 ? pct(margenDe(tot.costo, tot.hoy)) : "—"} detalle="De toda la orden" />
          <Metrica titulo="Margen al recibir" valor={tot.costo > 0 && tot.queda > 0 ? pct(margenDe(tot.costo, tot.queda)) : "—"} detalle={`Venta ${rd(tot.queda)}`} />
        </div>
        {sinMargen.length > 0 && <Aviso tono="aviso">{sinMargen.length} pieza{sinMargen.length === 1 ? "" : "s"} sin margen anterior: al recibir, el administrador debe ponerle margen o precio.</Aviso>}
      </div>

      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead><tr className="border-y border-borde bg-zinc-50 text-left">
            <th className="rotulo px-4 py-2.5">Artículo</th>
            <th className="rotulo px-3 py-2.5 text-right">Cant.</th>
            <th className="rotulo px-3 py-2.5 text-right">Unit. {enDolares ? "US$" : "RD$"}</th>
            <th className="rotulo px-3 py-2.5 text-right">Costo estimado</th>
            <th className="rotulo px-3 py-2.5 text-right">Costo anterior</th>
            <th className="rotulo px-3 py-2.5 text-right">Margen objetivo</th>
            <th className="rotulo px-3 py-2.5 text-right">Precio hoy</th>
            <th className="rotulo px-3 py-2.5 text-right">Margen con precio de hoy</th>
            <th className="rotulo px-3 py-2.5 text-right">Precio al recibir</th>
          </tr></thead>
          <tbody>
            {filas.map((f) => (
              <tr key={f.l.linea_id} className="border-b border-borde last:border-0">
                <td className="px-4 py-2"><div className="whitespace-nowrap font-mono font-medium">{f.l.referencia}</div><div className="text-suave">{f.l.nombre}</div></td>
                <td className="px-3 py-2 text-right tabular-nums">{f.l.cantidad}</td>
                <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums text-suave">{dinero(f.l.costo_moneda, enDolares)}</td>
                <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums">{rd(f.costo)}</td>
                <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums text-suave">{rd(f.l.costo_anterior)}</td>
                <td className="px-3 py-2 text-right tabular-nums">{pct(f.objetivo)}</td>
                <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums">{f.hoy > 0 ? rd(f.hoy) : "—"}</td>
                <td className={`px-3 py-2 text-right font-medium tabular-nums ${f.estado === "sube" ? "text-error" : ""}`}>{f.realHoy == null ? "—" : pct(f.realHoy)}</td>
                <td className="whitespace-nowrap px-3 py-2 text-right">
                  <span className="font-semibold tabular-nums">{rd(f.queda)}</span>
                  {f.estado === "sube" && f.hoy > 0 && <div className="text-xs text-error">sube {pct(r2((f.queda / f.hoy - 1) * 100))}</div>}
                  {f.estado === "podria" && <div className="text-xs text-suave">se queda · podría bajar a {rd(f.calculado)}</div>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {hist.length > 0 && (
        <div className="border-t border-borde p-4">
          <div className="mb-2 font-medium">% de gastos de los últimos contenedores</div>
          <table className="text-sm">
            <thead><tr className="text-left">
              {["Orden", "Recibida", "Proveedor", "BL"].map((x) => <th key={x} className="rotulo py-1 pr-6">{x}</th>)}
              <th className="rotulo py-1 pr-6 text-right">Flete</th><th className="rotulo py-1 pr-6 text-right">Mercancía</th><th className="rotulo py-1 text-right">% de gastos</th>
            </tr></thead>
            <tbody>
              {hist.map((h) => (
                <tr key={h.entrada_id} className="border-t border-borde">
                  <td className="py-1 pr-6 font-mono">{numeroDoc("OC", h.numero)}</td>
                  <td className="py-1 pr-6">{fecha(h.recibida).split(",")[0]}</td>
                  <td className="py-1 pr-6">{h.proveedor}</td>
                  <td className="py-1 pr-6 font-mono">{h.bl ?? "—"}</td>
                  <td className="py-1 pr-6 text-right tabular-nums">{rd(h.flete)}</td>
                  <td className="py-1 pr-6 text-right tabular-nums">{rd(h.mercancia)}</td>
                  <td className="py-1 text-right font-semibold tabular-nums">{pct(h.pct)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
