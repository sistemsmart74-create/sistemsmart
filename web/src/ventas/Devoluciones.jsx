import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { MOTIVOS_DEVOLUCION, dia, fecha, numeroDoc, pct, rd, totales } from "../lib/formato";
import { Aviso, Campo, Cargando, EstadoPago, MensajeError, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { codigoCliente } from "../clientes/Clientes";

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();
const numeroDe = (t) => { const d = String(t ?? "").replace(/\D/g, ""); return d ? Number(d) : null; };

/** Consultar devoluciones: con o sin nota de crédito, anuladas; búsqueda por número, factura o cliente. */
export function Devoluciones() {
  const { puede } = useSesion();
  const [ver, setVer] = useState("");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_devoluciones").select("*").order("numero", { ascending: false }).limit(500)).then(setFilas).catch((e) => setError(e.message));
  }, []);
  const n = numeroDe(texto), t = normal(texto.trim());
  const vistas = (filas ?? []).filter((d) =>
    (ver === "" ? !d.anulada : ver === "sin_nc" ? !d.anulada && !d.nota_id : ver === "con_nc" ? !!d.nota_id : d.anulada)
    && (!t || d.numero === n || d.factura_numero === n || normal(d.cliente_nombre).includes(t)));

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={puede("devoluciones") && <button className="btn-primario" onClick={() => ir("/ventas/devoluciones/nueva")}><Icono nombre="devolucion" />Registrar devolución</button>}>Devoluciones</Titulo>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <Pildoras valor={ver} onCambiar={setVer} opciones={[["", "Vigentes"], ["sin_nc", "Sin nota de crédito"], ["con_nc", "Con nota de crédito"], ["anuladas", "Anuladas"]]} />
        <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Devolución, factura o cliente" />
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="devolucion" titulo="No hay devoluciones aquí" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Devolución", "Fecha", "Factura", "Cliente", "Motivo"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Unid.</th><th className="rotulo px-4 py-2.5 text-right">Monto</th><th className="rotulo px-4 py-2.5">Nota de crédito</th>
            </tr></thead>
            <tbody>
              {vistas.map((d) => (
                <tr key={d.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${d.anulada ? "text-suave line-through" : ""}`}>
                  <td className="px-4 py-2.5"><Enlace a={`/ventas/devoluciones/${d.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("D", d.numero)}</Enlace></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(d.fecha)}</td>
                  <td className="px-4 py-2.5"><Enlace a={`/facturas/${d.factura_id}`} className="font-mono hover:underline">{numeroDoc("F", d.factura_numero)}</Enlace></td>
                  <td className="px-4 py-2.5">{d.cliente_nombre}</td>
                  <td className="px-4 py-2.5">{MOTIVOS_DEVOLUCION[d.motivo]}<div className="max-w-72 truncate text-xs text-suave">{d.detalle}</div></td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{d.unidades}{d.unidades > d.reingresan && <div className="text-xs text-aviso">{d.unidades - d.reingresan} dañada{d.unidades - d.reingresan === 1 ? "" : "s"}</div>}</td>
                  <td className="num px-4 py-2.5 font-medium">{rd(d.total)}</td>
                  <td className="px-4 py-2.5">{d.nota_id ? <Enlace a={`/ventas/notas-credito/${d.nota_id}`} className="font-mono underline underline-offset-4">{numeroDoc("NC", d.nota_numero)}</Enlace>
                    : d.anulada ? "—" : puede("devoluciones") ? <Enlace a={`/ventas/notas-credito/nueva?devolucion=${d.id}`} className="text-xs font-medium text-aviso underline underline-offset-4">Hacer nota de crédito</Enlace> : <span className="text-xs text-aviso">Pendiente</span>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Registrar devolución: se busca la FACTURA y se eligen sus piezas (cuántas y si vuelven al inventario). */
export function NuevaDevolucion() {
  const { puede } = useSesion();
  const { params } = useRuta();
  const [factura, setFactura] = useState(null);       // { f, lineas }
  const [error, setError] = useState("");

  async function abrir(id) {
    setError("");
    try {
      const [f, lineas, devs] = await Promise.all([
        q(db.from("vista_facturas").select("*").eq("id", id).maybeSingle()),
        q(db.from("factura_lineas").select("*").eq("factura_id", id).order("id")),
        q(db.from("devoluciones").select("id, anulada").eq("factura_id", id)),
      ]);
      if (!f) return setError("La factura no existe.");
      const vigentes = devs.filter((d) => !d.anulada).map((d) => d.id);
      const devueltas = vigentes.length ? await q(db.from("devolucion_lineas").select("factura_linea_id, cantidad").in("devolucion_id", vigentes)) : [];
      setFactura({ f, lineas: lineas.map((l) => ({ ...l, devuelto: devueltas.filter((x) => x.factura_linea_id === l.id).reduce((s, x) => s + x.cantidad, 0) })) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { if (params.get("factura")) abrir(Number(params.get("factura"))); }, []);

  if (!puede("devoluciones")) return <Vacio titulo="No tiene permiso para registrar devoluciones" />;
  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/ventas/devoluciones")}><Icono nombre="volver" />Devoluciones</button>
      <Titulo antetitulo="Ventas">Registrar devolución</Titulo>
      <MensajeError>{error}</MensajeError>
      {factura ? <FormDevolucion {...factura} onCambiar={() => setFactura(null)} />
        : <BuscarFactura onElegir={abrir} />}
    </>
  );
}

/** Buscar la factura por número, cliente o teléfono (solo facturas no anuladas). */
function BuscarFactura({ onElegir }) {
  const [t, setT] = useState("");
  const [res, setRes] = useState(null);
  useEffect(() => {
    const h = setTimeout(async () => {
      let c = db.from("vista_facturas").select("*").eq("anulada", false).order("numero", { ascending: false }).limit(30);
      const n = numeroDe(t);
      if (t.trim() && /^\s*[fF]?-?\s*\d+\s*$/.test(t)) c = c.eq("numero", n);
      else if (t.trim()) c = c.ilike("cliente_nombre", `%${t.trim()}%`);
      setRes(await q(c));
    }, 200);
    return () => clearTimeout(h);
  }, [t]);
  return (
    <section className="tarjeta p-4">
      <Campo etiqueta="¿De qué factura es la devolución?" ayuda="Escriba el número (F-00012 o 12) o el nombre del cliente.">
        <div className="relative">
          <Icono nombre="buscar" className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-zinc-400" />
          <input className="campo pl-9" value={t} onChange={(e) => setT(e.target.value)} placeholder="Número de factura o cliente" autoFocus />
        </div>
      </Campo>
      {!res ? <Cargando /> : res.length === 0 ? <p className="mt-3 text-sm text-suave">No hay facturas con esa búsqueda.</p> : (
        <ul className="mt-3 divide-y divide-borde rounded-md border border-borde">
          {res.map((f) => (
            <li key={f.id}>
              <button className="flex w-full flex-wrap items-center gap-x-4 gap-y-1 px-3 py-2.5 text-left text-sm hover:bg-zinc-50" onClick={() => onElegir(f.id)}>
                <span className="w-24 font-mono font-medium">{numeroDoc("F", f.numero)}</span>
                <span className="w-24 text-suave">{dia(f.fecha)}</span>
                <span className="min-w-40 flex-1 font-medium">{f.cliente_nombre}</span>
                <span className="tabular-nums">{rd(f.total)}</span>
                <EstadoPago estado={f.estado_pago} dias={f.dias_vencida} />
                <Icono nombre="derecha" className="size-4 text-zinc-400" />
              </button>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function FormDevolucion({ f, lineas, onCambiar }) {
  const [cant, setCant] = useState({});          // linea_id → texto
  const [vuelve, setVuelve] = useState({});      // linea_id → boolean (por defecto sí)
  const [motivo, setMotivo] = useState("");
  const [detalle, setDetalle] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const elegidas = lineas.filter((l) => Number(cant[l.id]) > 0);
  const subtotal = elegidas.reduce((s, l) => s + Number(cant[l.id]) * Number(l.precio), 0);
  const descPct = Number(f.descuento_pct ?? 0);
  // Mismo cálculo que la base: el ITBIS de la factura (o sin ITBIS si salió exenta).
  const t = totales(subtotal, descPct, { itbis: Number(f.itbis_tasa) > 0, itbis_tasa: Number(f.itbis_tasa), precio_incluye_itbis: !!f.itbis_incluido },
                    { exento: Number(f.itbis) === 0 });
  const descuento = t.descuento, total = t.total;

  async function guardar() {
    setError("");
    if (!elegidas.length) return setError("Ponga cuántas unidades devuelve de al menos una pieza.");
    const mala = elegidas.find((l) => !Number.isInteger(Number(cant[l.id])) || Number(cant[l.id]) > l.cantidad - l.devuelto);
    if (mala) return setError(`Revise ${mala.referencia}: puede devolver hasta ${mala.cantidad - mala.devuelto}.`);
    if (!motivo) return setError("Elija el motivo de la devolución.");
    if (detalle.trim().length < 5) return setError("Explique qué pasó con la pieza.");
    setOcupado(true);
    try {
      const r = await q(db.rpc("devolucion_registrar", {
        p_factura: f.id, p_motivo: motivo, p_detalle: detalle,
        p_lineas: elegidas.map((l) => ({ linea_id: l.id, cantidad: Number(cant[l.id]), reingresa: vuelve[l.id] !== false })),
      }));
      ir(`/ventas/devoluciones/${r.id}?nuevo=1`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setOcupado(false); }
  }

  return (
    <>
      <section className="tarjeta mb-4 flex flex-wrap items-center gap-x-8 gap-y-2 p-4 text-sm">
        <div><div className="rotulo">Factura</div><div className="font-mono text-base font-semibold">{numeroDoc("F", f.numero)}</div></div>
        <div><div className="rotulo">Fecha</div>{dia(f.fecha)}</div>
        <div className="min-w-40 flex-1"><div className="rotulo">Cliente</div><div className="font-medium">{f.cliente_nombre}</div></div>
        <div><div className="rotulo">Total</div><span className="tabular-nums">{rd(f.total)}</span></div>
        <div><div className="rotulo">Pago</div><EstadoPago estado={f.estado_pago} dias={f.dias_vencida} /></div>
        <button className="btn-secundario" onClick={onCambiar}>Otra factura</button>
      </section>

      <section className="tarjeta mb-4 overflow-x-auto">
        <table className="w-full text-sm">
          <thead><tr className="border-b border-borde bg-zinc-50 text-left">
            <th className="rotulo px-4 py-2.5">Pieza</th>
            {["Facturadas", "Ya devueltas", "Precio"].map((x) => <th key={x} className="rotulo px-3 py-2.5 text-right">{x}</th>)}
            <th className="rotulo px-3 py-2.5 text-right">Devuelve</th><th className="rotulo px-3 py-2.5">¿Vuelve al inventario?</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => {
              const queda = l.cantidad - l.devuelto;
              const n = Number(cant[l.id] || 0);
              const mal = cant[l.id] && (!Number.isInteger(n) || n < 0 || n > queda);
              return (
                <tr key={l.id} className={`border-b border-borde last:border-0 ${queda <= 0 ? "text-suave" : ""}`}>
                  <td className="px-4 py-2"><div className="font-mono font-medium">{l.referencia}</div><div>{l.descripcion}</div></td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.cantidad}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.devuelto || "—"}</td>
                  <td className="num px-3 py-2">{rd(l.precio)}</td>
                  <td className="px-3 py-2 text-right">
                    {queda <= 0 ? <span className="text-xs">Ya se devolvió todo</span> : (
                      <>
                        <div className="inline-flex items-center gap-1">
                          <input className={`campo w-20 text-right tabular-nums ${mal ? "border-red-400" : ""}`} value={cant[l.id] ?? ""} placeholder="0" inputMode="numeric"
                            onChange={(e) => setCant({ ...cant, [l.id]: e.target.value })} />
                          <button type="button" className="btn-fantasma px-2 py-1 text-xs" onClick={() => setCant({ ...cant, [l.id]: String(queda) })}>Todas</button>
                        </div>
                        {mal && <div className="text-xs text-error">Hasta {queda}</div>}
                      </>
                    )}
                  </td>
                  <td className="px-3 py-2">
                    {queda > 0 && (
                      <div className="inline-flex rounded-md border border-borde p-0.5 text-xs" role="radiogroup">
                        {[[true, "Sí, se puede vender"], [false, "No, está dañada"]].map(([v, t]) => (
                          <button key={t} type="button" role="radio" aria-checked={(vuelve[l.id] !== false) === v}
                            onClick={() => setVuelve({ ...vuelve, [l.id]: v })}
                            className={`rounded px-2 py-1 ${(vuelve[l.id] !== false) === v ? "bg-zinc-900 text-white" : "text-zinc-600 hover:bg-zinc-100"}`}>{t}</button>
                        ))}
                      </div>
                    )}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </section>

      <div className="grid gap-4 md:grid-cols-[1fr_20rem]">
        <section className="tarjeta grid gap-4 p-4 sm:grid-cols-[14rem_1fr]">
          <Campo etiqueta="Motivo">
            <select className="campo" value={motivo} onChange={(e) => setMotivo(e.target.value)}>
              <option value="">Elija…</option>
              {Object.entries(MOTIVOS_DEVOLUCION).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
            </select>
          </Campo>
          <Campo etiqueta="¿Qué pasó?" ayuda="Queda en el historial de cada pieza: sirve para ver por qué devuelven.">
            <textarea className="campo min-h-20" value={detalle} onChange={(e) => setDetalle(e.target.value)} placeholder="Ej.: el bumper llegó con la pestaña rota; no le sirve al modelo 2015" />
          </Campo>
        </section>
        <div className="tarjeta space-y-1.5 p-4 text-sm">
          <div className="flex justify-between"><span className="text-suave">Piezas devueltas</span><span className="tabular-nums">{rd(subtotal)}</span></div>
          {descuento > 0 && <div className="flex justify-between"><span className="text-suave">Descuento de la factura ({pct(descPct)})</span><span className="tabular-nums">− {rd(descuento)}</span></div>}
          {t.itbis > 0 && <div className="flex justify-between"><span className="text-suave">ITBIS{t.incluido ? " (incluido)" : ""}</span><span className="tabular-nums">{rd(t.itbis)}</span></div>}
          <div className="flex justify-between border-t border-borde pt-1.5 text-base font-semibold"><span>Valor de la devolución</span><span className="tabular-nums">{rd(total)}</span></div>
          <p className="pt-1 text-xs text-suave">El dinero se maneja con la nota de crédito (siguiente paso): rebaja la factura, queda a favor o se devuelve.</p>
        </div>
      </div>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end"><button className="btn-primario" onClick={guardar} disabled={ocupado}>{ocupado ? "Guardando…" : "Registrar devolución"}</button></div>
    </>
  );
}

/** Detalle de la devolución (imprimible): piezas, motivo, nota de crédito y anular. */
export function Devolucion({ id }) {
  const { puede, empresa } = useSesion();
  const { params } = useRuta();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  async function cargar() {
    try {
      const dv = await q(db.from("vista_devoluciones").select("*").eq("id", id).maybeSingle());
      if (!dv) return setD({ noExiste: true });
      const [lineas, cliente] = await Promise.all([
        q(db.from("devolucion_lineas").select("*").eq("devolucion_id", id).order("id")),
        q(db.from("clientes").select("*").eq("id", dv.cliente_id).maybeSingle()),
      ]);
      setD({ dv, lineas, cliente });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);
  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="La devolución no existe" />;
  const { dv, lineas, cliente } = d;

  async function anular() {
    const motivo = prompt("Motivo de la anulación (lo que volvió al inventario sale otra vez):");
    if (motivo == null) return;
    setError("");
    try { await q(db.rpc("devolucion_anular", { p_devolucion: id, p_motivo: motivo })); await cargar(); }
    catch (e) { setError(e.message); }
  }

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/ventas/devoluciones")}><Icono nombre="volver" />Devoluciones</button>
        {params.get("nuevo") && <Aviso tono="ok" titulo={`Devolución ${numeroDoc("D", dv.numero)} registrada`}
          acciones={puede("devoluciones") && !dv.nota_id && <Enlace a={`/ventas/notas-credito/nueva?devolucion=${id}`} className="btn-primario">Hacer la nota de crédito</Enlace>}>
          {dv.reingresan > 0 ? `${dv.reingresan} unidad(es) volvieron al inventario. ` : ""}{dv.unidades - dv.reingresan > 0 ? `${dv.unidades - dv.reingresan} quedaron como dañadas (no se venden). ` : ""}Falta la nota de crédito para el dinero.
        </Aviso>}
        <div className="mb-4 flex flex-wrap gap-2">
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
          {dv.nota_id ? <Enlace a={`/ventas/notas-credito/${dv.nota_id}`} className="btn-secundario"><Icono nombre="nota" />Nota de crédito {numeroDoc("NC", dv.nota_numero)}</Enlace>
            : !dv.anulada && puede("devoluciones") && <Enlace a={`/ventas/notas-credito/nueva?devolucion=${id}`} className="btn-primario"><Icono nombre="nota" />Hacer nota de crédito</Enlace>}
          {!dv.anulada && !dv.nota_id && puede("devoluciones") && <button className="btn-fantasma ml-auto text-error" onClick={anular}>Anular devolución</button>}
        </div>
        <MensajeError>{error}</MensajeError>
      </div>
      <article className="tarjeta mx-auto max-w-4xl p-8 text-sm print:max-w-none print:border-0 print:p-0">
        <header className="flex flex-wrap items-start justify-between gap-4 border-b border-zinc-300 pb-4">
          <div>
            <div className="text-lg font-bold">{empresa.nombre}</div>
            <div className="text-zinc-600">{[empresa.rnc && `RNC: ${empresa.rnc}`, empresa.telefono && `Tel.: ${empresa.telefono}`].filter(Boolean).join(" · ")}</div>
            {empresa.direccion && <div className="text-zinc-600">{empresa.direccion}</div>}
          </div>
          <div className="text-right">
            <div className="text-xl font-bold tracking-wide">DEVOLUCIÓN</div>
            <div className="font-mono text-lg font-semibold">{numeroDoc("D", dv.numero)}</div>
            <div className="text-zinc-600">{fecha(dv.fecha)}</div>
            <div className="text-zinc-600">De la factura {numeroDoc("F", dv.factura_numero)}{dv.factura_ncf ? ` · NCF ${dv.factura_ncf}` : ""}</div>
            {dv.anulada && <div className="mt-1 font-bold text-error">ANULADA{dv.motivo_anulacion ? `: ${dv.motivo_anulacion}` : ""}</div>}
          </div>
        </header>
        <dl className="grid gap-x-6 gap-y-2 border-b border-zinc-300 py-4 sm:grid-cols-[8rem_1fr]">
          <dt className="text-zinc-600">Cliente</dt><dd className="font-semibold">{dv.cliente_nombre} <span className="font-mono font-normal text-zinc-500">{codigoCliente(cliente?.codigo ?? 0)}</span></dd>
          <dt className="text-zinc-600">Motivo</dt><dd>{MOTIVOS_DEVOLUCION[dv.motivo]}</dd>
          <dt className="text-zinc-600">Qué pasó</dt><dd>{dv.detalle}</dd>
        </dl>
        <table className="mt-4 w-full">
          <thead><tr className="border-b-2 border-zinc-800 text-left">
            <th className="py-2 pr-3">Referencia</th><th className="py-2 pr-3">Descripción</th><th className="py-2 pr-3">Inventario</th>
            <th className="py-2 pr-3 text-right">Cant.</th><th className="py-2 pr-3 text-right">Precio</th><th className="py-2 text-right">Importe</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className="border-b border-zinc-200">
                <td className="py-2 pr-3"><Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono hover:underline">{l.referencia}</Enlace></td>
                <td className="py-2 pr-3">{l.descripcion}</td>
                <td className="py-2 pr-3">{l.reingresa ? "Volvió al inventario" : <span className="font-medium text-aviso">Dañada (no vuelve)</span>}</td>
                <td className="py-2 pr-3 text-right tabular-nums">{l.cantidad}</td>
                <td className="py-2 pr-3 text-right tabular-nums">{rd(l.precio)}</td>
                <td className="py-2 text-right tabular-nums">{rd(l.importe)}</td>
              </tr>
            ))}
          </tbody>
        </table>
        <div className="mt-4 flex justify-end">
          <dl className="w-72 space-y-1">
            <div className="flex justify-between"><dt className="text-zinc-600">Subtotal</dt><dd className="tabular-nums">{rd(dv.subtotal)}</dd></div>
            {Number(dv.descuento) > 0 && <div className="flex justify-between"><dt className="text-zinc-600">Descuento de la factura</dt><dd className="tabular-nums">− {rd(dv.descuento)}</dd></div>}
            {Number(dv.itbis) > 0 && <div className="flex justify-between"><dt className="text-zinc-600">ITBIS</dt><dd className="tabular-nums">{rd(dv.itbis)}</dd></div>}
            <div className="flex justify-between border-t border-zinc-800 pt-1 text-base font-bold"><dt>TOTAL</dt><dd className="tabular-nums">{rd(dv.total)}</dd></div>
          </dl>
        </div>
        <p className="mt-4 text-xs text-zinc-600">Registró: {dv.creado_nombre ?? "—"}{dv.nota_numero ? ` · Nota de crédito ${numeroDoc("NC", dv.nota_numero)}` : " · Sin nota de crédito todavía"}</p>
        <div className="mt-12 grid grid-cols-2 gap-12">
          <div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Entregó (cliente)</div>
          <div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Recibió</div>
        </div>
      </article>
    </>
  );
}

