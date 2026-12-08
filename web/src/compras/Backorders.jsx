import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { anios, fecha, numeroDoc } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Pildoras, Titulo, Vacio, ElegirArchivo } from "../lib/ui";
import Icono from "../lib/Icono";
import { celdasDeExcel } from "../inventario/exportarInventario";
import { descargarExcelBackorder, leerPackingList } from "./excelCotizacion";

// BackOrder (compras, fase 2): lo que cada proveedor está fabricando. Llega su packing list / factura →
// se cruza con lo pendiente → se crea la orden de compra «ordenada» (en camino) y lo demás se queda.

export const dinero = (n, moneda) => (n == null ? "—"
  : `${moneda === "USD" ? "US$" : "RD$"} ${Number(n).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);

/** Lista de backorders. */
export function Backorders() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_backorders").select("*").order("proveedor")).then(setFilas).catch((e) => setError(e.message));
  }, []);
  const verCostos = puede("costos");
  return (
    <>
      <Titulo antetitulo="Compras">BackOrders</Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="caja" titulo="No hay backorders">
          Se crean al enviar piezas desde una cotización («Enviar al backorder»): uno por proveedor.
        </Vacio></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-borde bg-zinc-50 text-left">
                {["Backorder", "Proveedor", "Piezas pendientes", "Unidades pendientes", "Despachadas", ...(verCostos ? ["Monto pendiente"] : []), "Último agregado"].map((t) => (
                  <th key={t} className="rotulo px-4 py-2.5">{t}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {filas.map((b) => (
                <tr key={b.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/compras/backorders/${b.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">{numeroDoc("BO", b.numero)}</Enlace></td>
                  <td className="px-4 py-2.5 font-medium">{b.proveedor} <span className="text-xs text-suave">{b.moneda}</span></td>
                  <td className="px-4 py-2.5 tabular-nums">{b.piezas_pendientes}</td>
                  <td className="px-4 py-2.5 tabular-nums">{b.unidades_pendientes}</td>
                  <td className="px-4 py-2.5 tabular-nums text-suave">{b.unidades_despachadas}</td>
                  {verCostos && <td className="num px-4 py-2.5">{dinero(b.monto_pendiente, b.moneda)}</td>}
                  <td className="px-4 py-2.5 text-suave">{b.ultimo_agregado ? fecha(b.ultimo_agregado) : "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Un backorder: pendiente / despachado, agregar, cambiar, Excel y el cruce del packing list. */
export function Backorder({ id }) {
  const { puede, empresa } = useSesion();
  const verCostos = puede("costos");
  const editar = puede("entradas") && verCostos;
  const [bo, setBo] = useState(null);
  const [lineas, setLineas] = useState([]);
  const [ordenes, setOrdenes] = useState([]);
  const [ver, setVer] = useState("pendiente");
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [ocupado, setOcupado] = useState("");

  async function cargar() {
    try {
      setError("");
      const b = await q(db.from("vista_backorders").select("*").eq("id", id).maybeSingle());
      if (!b) return setBo({ noExiste: true });
      const [ls, os] = await Promise.all([
        q(db.rpc("backorder_detalle", { p_backorder: id })),
        q(db.from("vista_ordenes").select("*").eq("backorder_id", id).order("numero", { ascending: false })),
      ]);
      setBo(b); setLineas(ls); setOrdenes(os);
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  async function accion(nombre, fn, mensaje) {
    setError(""); setExito(""); setOcupado(nombre);
    try { await fn(); if (mensaje) setExito(mensaje); await cargar(); }
    catch (e) { setError(e.message); } finally { setOcupado(""); }
  }
  const cambiar = (l, cantidad, precio) => accion(`c${l.linea_id}`, () => q(db.rpc("backorder_cambiar", { p_linea: l.linea_id, p_cantidad: cantidad, p_precio: precio })));
  const quitar = (l) => {
    const msg = l.despachada > 0 ? `¿Quitar las ${l.pendiente} pendientes de ${l.referencia}? Lo ya despachado (${l.despachada}) se queda.` : `¿Quitar ${l.referencia} del backorder?`;
    if (confirm(msg)) accion(`q${l.linea_id}`, () => q(db.rpc("backorder_quitar", { p_linea: l.linea_id })), `${l.referencia}: pendiente quitado`);
  };

  if (!bo) return <Cargando />;
  if (bo.noExiste) return <Vacio titulo="El backorder no existe" />;

  const pendientes = lineas.filter((l) => l.pendiente > 0);
  const vistas = ver === "pendiente" ? pendientes : ver === "despachado" ? lineas.filter((l) => l.despachada > 0) : lineas;
  const monto = pendientes.reduce((s, l) => s + l.pendiente * (Number(l.precio) || 0), 0);
  /** Unidades que cuenta el total según la pestaña (pendiente, despachado o todo). */
  const unidadesDe = (l) => (ver === "pendiente" ? l.pendiente : ver === "despachado" ? l.despachada : l.cantidad);
  const totalVista = vistas.reduce((s, l) => s + unidadesDe(l) * (Number(l.precio) || 0), 0);
  const mon = bo.moneda === "USD" ? "US$" : "RD$";

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/compras/backorders")}><Icono nombre="volver" />BackOrders</button>
      <Titulo antetitulo={`Compras · backorder · ${bo.moneda === "USD" ? "en dólares" : "en pesos"}`} acciones={
        pendientes.length > 0 && (
          <button className="btn-secundario" onClick={() => descargarExcelBackorder({ numero: bo.numero, empresa: empresa?.nombre, proveedor: bo.proveedor, moneda: bo.moneda, filas: pendientes }).catch((e) => setError(e.message))}>
            <Icono nombre="descargar" />Excel del pendiente
          </button>
        )
      }>
        {numeroDoc("BO", bo.numero)} · {bo.proveedor}
      </Titulo>
      <div className="mb-3 space-y-2">
        <MensajeError>{error}</MensajeError>
        {exito && <Aviso tono="ok">{exito}</Aviso>}
      </div>

      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <div className="tarjeta p-4"><div className="rotulo">Piezas pendientes</div><div className="mt-1 text-2xl font-semibold tabular-nums">{pendientes.length}</div></div>
        <div className="tarjeta p-4"><div className="rotulo">Unidades pendientes</div><div className="mt-1 text-2xl font-semibold tabular-nums">{bo.unidades_pendientes}</div></div>
        <div className="tarjeta p-4"><div className="rotulo">Ya despachadas</div><div className="mt-1 text-2xl font-semibold tabular-nums">{bo.unidades_despachadas}</div></div>
        {verCostos && <div className="tarjeta p-4"><div className="rotulo">Monto pendiente</div><div className="mt-1 text-2xl font-semibold tabular-nums">{dinero(monto, bo.moneda)}</div></div>}
      </div>

      <Pildoras opciones={[["pendiente", `Pendiente (${pendientes.length})`], ["despachado", "Despachado"], ["todo", "Todo"]]} valor={ver} onCambiar={setVer} />
      <section className="tarjeta mb-5 overflow-x-auto">
        {vistas.length === 0 ? <Vacio icono="caja" titulo={ver === "pendiente" ? "Nada pendiente" : "Nada despachado todavía"} /> : (
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-borde bg-zinc-50 text-left">
                <th className="rotulo px-3 py-2.5">Referencia</th>
                <th className="rotulo px-3 py-2.5">Descripción</th>
                <th className="rotulo px-3 py-2.5">Agregado</th>
                <th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
                <th className="rotulo px-3 py-2.5 text-right">Despachada</th>
                <th className="rotulo px-3 py-2.5 text-right">Pendiente</th>
                {verCostos && <th className="rotulo px-3 py-2.5 text-right">Precio unit. {mon}</th>}
                {verCostos && <th className="rotulo px-3 py-2.5 text-right">Total {mon}</th>}
                {editar && <th className="px-3 py-2.5" />}
              </tr>
            </thead>
            <tbody>
              {vistas.map((l) => (
                <tr key={l.linea_id} className="border-b border-borde align-top last:border-0">
                  <td className="px-3 py-2">
                    <Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{l.referencia}</Enlace>
                    {l.codigo && <div className="font-mono text-xs text-suave">{l.codigo}</div>}
                  </td>
                  <td className="px-3 py-2">
                    <div>{l.nombre}</div>
                    <div className="text-xs text-suave">{[l.marca, l.modelo, l.anio_desde != null && anios(l.anio_desde, l.anio_hasta)].filter(Boolean).join(" · ")}{l.notas && ` · ${l.notas}`}</div>
                  </td>
                  <td className="whitespace-nowrap px-3 py-2 text-suave">{fecha(l.agregado_en).split(",")[0]}</td>
                  <td className="px-3 py-2 text-right">
                    {editar && l.pendiente > 0 ? (
                      <input type="number" min={Math.max(1, l.despachada)} className="campo w-20 text-right" defaultValue={l.cantidad} key={`c${l.linea_id}-${l.cantidad}`}
                        onBlur={(e) => { const n = Number(e.target.value); if (n > 0 && n !== l.cantidad) cambiar(l, n, l.precio); else e.target.value = l.cantidad; }} />
                    ) : <span className="tabular-nums">{l.cantidad}</span>}
                  </td>
                  <td className="px-3 py-2 text-right tabular-nums text-suave">{l.despachada}</td>
                  <td className="px-3 py-2 text-right font-semibold tabular-nums">{l.pendiente}</td>
                  {verCostos && (
                    <td className="px-3 py-2 text-right">
                      {editar && l.pendiente > 0 ? (
                        <input type="number" min="0" step="0.01" className="campo w-24 text-right" defaultValue={l.precio ?? ""} key={`p${l.linea_id}-${l.precio}`} placeholder="—"
                          onBlur={(e) => { const v = e.target.value === "" ? null : Number(e.target.value); if (v !== (l.precio == null ? null : Number(l.precio))) cambiar(l, l.cantidad, v); }} />
                      ) : <span className="tabular-nums">{dinero(l.precio, bo.moneda)}</span>}
                    </td>
                  )}
                  {verCostos && <td className="whitespace-nowrap px-3 py-2 text-right font-medium tabular-nums">{l.precio == null ? "—" : dinero(unidadesDe(l) * Number(l.precio), bo.moneda)}</td>}
                  {editar && (
                    <td className="px-3 py-2 text-right">
                      {l.pendiente > 0 && <button className="btn-fantasma" title="Quitar lo pendiente" onClick={() => quitar(l)} disabled={!!ocupado}><Icono nombre="cerrar" /></button>}
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr className="border-t border-borde bg-zinc-50 font-medium">
                <td className="px-3 py-2.5" colSpan={3}>{vistas.length} pieza{vistas.length === 1 ? "" : "s"}</td>
                <td className="px-3 py-2.5 text-right tabular-nums">{vistas.reduce((s, l) => s + l.cantidad, 0)}</td>
                <td className="px-3 py-2.5 text-right tabular-nums">{vistas.reduce((s, l) => s + l.despachada, 0)}</td>
                <td className="px-3 py-2.5 text-right tabular-nums">{vistas.reduce((s, l) => s + l.pendiente, 0)}</td>
                {verCostos && <td />}
                {verCostos && <td className="whitespace-nowrap px-3 py-2.5 text-right tabular-nums">{dinero(totalVista, bo.moneda)}</td>}
                {editar && <td />}
              </tr>
            </tfoot>
          </table>
        )}
      </section>

      {editar && (
        <div className="grid gap-5 lg:grid-cols-2">
          <CargarPackingList bo={bo} onOrdenada={(r) => ir(`/compras/${r.id}`)} />
          <AgregarAlBackorder bo={bo} onAgregado={async (m) => { await cargar(); setExito(m); }} />
        </div>
      )}

      {ordenes.length > 0 && (
        <section className="tarjeta mt-5 overflow-x-auto">
          <div className="border-b border-borde px-4 py-2.5 font-semibold">Órdenes de compra de este backorder</div>
          <table className="w-full text-sm">
            <tbody>
              {ordenes.map((o) => (
                <tr key={o.id} className="border-b border-borde last:border-0">
                  <td className="px-4 py-2.5"><Enlace a={`/compras/${o.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("OC", o.numero)}</Enlace></td>
                  <td className="px-4 py-2.5">{o.documento}</td>
                  <td className="px-4 py-2.5 tabular-nums">{o.unidades} unidades</td>
                  <td className="px-4 py-2.5">{o.llegada ? `Llega ${o.llegada.split("-").reverse().join("/")}` : ""}</td>
                  <td className="px-4 py-2.5">{o.estado === "ordenada" ? <Insignia tono="aviso">Ordenada · en camino</Insignia> : o.estado === "anulada" ? <Insignia>Anulada</Insignia> : <Insignia tono="ok">Recibida</Insignia>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Llegó el aviso del contenedor: packing list / factura → cruce → orden de compra ordenada. */
function CargarPackingList({ bo, onOrdenada }) {
  const [archivo, setArchivo] = useState(null);
  const [documento, setDocumento] = useState("");
  const [llegada, setLlegada] = useState("");
  const [filas, setFilas] = useState(null);
  const [cruce, setCruce] = useState(null);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");

  async function cruzar() {
    setError(""); setCruce(null); setOcupado("cruzar");
    try {
      const r = leerPackingList(await celdasDeExcel(await archivo.arrayBuffer()));
      if (r.errores.length) throw new Error(r.errores.join(" "));
      setFilas(r.filas);
      setCruce(await q(db.rpc("backorder_cruzar", { p_backorder: bo.id, p_filas: r.filas })));
    } catch (e) { setError(e.message); } finally { setOcupado(""); }
  }
  async function ordenar() {
    setError(""); setOcupado("ordenar");
    try {
      const r = await q(db.rpc("backorder_ordenar", { p_backorder: bo.id, p_filas: filas, p_documento: documento, p_llegada: llegada || null }));
      onOrdenada(r);
    } catch (e) { setError(e.message); setOcupado(""); }
  }

  const unidades = cruce?.viene.reduce((s, v) => s + v.cantidad, 0) ?? 0;
  const total = cruce?.viene.reduce((s, v) => s + v.cantidad * (Number(v.precio) || 0), 0) ?? 0;
  return (
    <section className="tarjeta space-y-3 p-5 lg:col-span-2">
      <h2 className="font-semibold">Llegó el aviso del contenedor: cargar packing list / factura</h2>
      <p className="text-sm text-suave">
        Suba el Excel del proveedor (o el «Excel del pendiente» con la columna «Cantidad que envía» llena). Se cruza con lo pendiente
        por Referencia o por su Código. Lo que viene se convierte en la orden de compra <b>ordenada</b> (en camino); lo demás se queda en el backorder.
      </p>
      <MensajeError>{error}</MensajeError>
      <div className="grid gap-3 sm:grid-cols-3">
        <Campo etiqueta="Archivo (Excel)"><ElegirArchivo archivo={archivo} onElegir={(a) => { setArchivo(a); setCruce(null); }} /></Campo>
        <Campo etiqueta="Factura / packing list del proveedor"><input className="campo w-full" value={documento} onChange={(e) => setDocumento(e.target.value)} placeholder="INV-2026-118" /></Campo>
        <Campo etiqueta="Llegada estimada"><input type="date" className="campo w-full" value={llegada} onChange={(e) => setLlegada(e.target.value)} /></Campo>
      </div>
      <div className="flex justify-end">
        <button className="btn-secundario" onClick={cruzar} disabled={!archivo || !!ocupado}><Icono nombre="cruce" />{ocupado === "cruzar" ? "Cruzando…" : "Cruzar con el backorder"}</button>
      </div>

      {cruce && (
        <div className="space-y-3">
          {cruce.problemas.length > 0 && (
            <Aviso tono="error" titulo="Viene más de lo pendiente">
              {cruce.problemas.map((p) => `${p.referencia}: pendiente ${p.pendiente}, viene ${p.viene}`).join(" · ")}. Aumente la cantidad en el backorder o corrija el archivo.
            </Aviso>
          )}
          <div className="overflow-x-auto rounded-md border border-borde">
            <div className="border-b border-borde bg-green-50 px-3 py-2 text-sm font-medium text-ok">
              Viene: {cruce.viene.length} pieza{cruce.viene.length === 1 ? "" : "s"} · {unidades} unidades · {dinero(total, bo.moneda)}
            </div>
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde text-left">
                {["Referencia", "Descripción", "Pendiente", "Viene", "Precio acordado", "Precio factura", "Total"].map((t) => <th key={t} className="rotulo px-3 py-2">{t}</th>)}
              </tr></thead>
              <tbody>
                {cruce.viene.map((v) => (
                  <tr key={v.linea_id} className="border-b border-borde last:border-0">
                    <td className="px-3 py-1.5 font-mono">{v.referencia}</td>
                    <td className="px-3 py-1.5">{v.nombre}</td>
                    <td className="px-3 py-1.5 tabular-nums">{v.pendiente}</td>
                    <td className={`px-3 py-1.5 font-semibold tabular-nums ${v.cantidad > v.pendiente ? "text-error" : ""}`}>{v.cantidad}</td>
                    <td className="px-3 py-1.5 tabular-nums">{dinero(v.precio_acordado, bo.moneda)}</td>
                    <td className={`px-3 py-1.5 tabular-nums ${v.cambio_precio ? "font-semibold text-aviso" : ""}`}>{dinero(v.precio, bo.moneda)}{v.cambio_precio && " (cambió)"}</td>
                    <td className="whitespace-nowrap px-3 py-1.5 font-medium tabular-nums">{v.precio == null ? "—" : dinero(v.cantidad * Number(v.precio), bo.moneda)}</td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr className="border-t border-borde font-medium">
                <td className="px-3 py-1.5" colSpan={3}>Total del documento</td>
                <td className="px-3 py-1.5 tabular-nums">{unidades}</td>
                <td colSpan={2} />
                <td className="whitespace-nowrap px-3 py-1.5 tabular-nums">{dinero(total, bo.moneda)}</td>
              </tr></tfoot>
            </table>
          </div>
          {cruce.queda.length > 0 && (
            <div className="rounded-md border border-borde p-3 text-sm">
              <div className="mb-1 font-medium">Se queda en el backorder ({cruce.queda.reduce((s, x) => s + x.queda, 0)} unidades)</div>
              <div className="text-suave">{cruce.queda.map((x) => `${x.referencia} × ${x.queda}`).join(" · ")}</div>
            </div>
          )}
          {cruce.no_encontradas.length > 0 && (
            <Aviso tono="aviso" titulo={`No están pendientes en este backorder (${cruce.no_encontradas.length}): no entran a la orden`}>
              <span className="font-mono text-xs">{cruce.no_encontradas.map((x) => `${x.referencia} × ${x.cantidad}`).join(" · ")}</span>
              <div className="mt-1 text-xs">Si son piezas que sí pidió, agréguelas al backorder y vuelva a cruzar.</div>
            </Aviso>
          )}
          <div className="flex justify-end">
            <button className="btn-primario" onClick={ordenar} disabled={!!ocupado || cruce.problemas.length > 0 || cruce.viene.length === 0 || !documento.trim()}>
              <Icono nombre="enviar" />{ocupado === "ordenar" ? "Creando…" : "Crear la orden de compra (ordenada)"}
            </button>
          </div>
          {!documento.trim() && <div className="text-right text-xs text-suave">Escriba el número de la factura o packing list.</div>}
        </div>
      )}
    </section>
  );
}

/** Agregar una pieza directo al backorder (sin cotización). */
function AgregarAlBackorder({ bo, onAgregado }) {
  const [ref, setRef] = useState("");
  const [opciones, setOpciones] = useState(null);
  const [pieza, setPieza] = useState(null);
  const [cantidad, setCantidad] = useState("1");
  const [precio, setPrecio] = useState("");
  const [error, setError] = useState("");

  async function buscar(e) {
    e.preventDefault();
    setError(""); setPieza(null);
    try { setOpciones(await q(db.rpc("piezas_buscar", { p_referencia: ref.trim(), p_limite: 8 }))); }
    catch (err) { setError(err.message); }
  }
  async function agregar(e) {
    e.preventDefault();
    setError("");
    try {
      const n = Number(cantidad);
      if (!(n > 0) || !Number.isInteger(n)) throw new Error("Escriba una cantidad entera mayor que cero");
      await q(db.rpc("backorder_agregar", { p_proveedor: bo.proveedor_id, p_pieza: pieza.id, p_cantidad: n, p_precio: precio === "" ? null : Number(precio), p_notas: null }));
      const m = `${pieza.referencia} × ${n} agregada al backorder`;
      setPieza(null); setOpciones(null); setRef(""); setCantidad("1"); setPrecio("");
      await onAgregado(m);
    } catch (err) { setError(err.message); }
  }

  return (
    <section className="tarjeta space-y-3 p-5">
      <h2 className="font-semibold">Agregar una pieza al backorder</h2>
      <p className="text-sm text-suave">Para lo que se pidió sin cotización. Si ya está, se suma la cantidad.</p>
      <MensajeError>{error}</MensajeError>
      {!pieza ? (
        <>
          <form onSubmit={buscar} className="flex gap-2">
            <input className="campo w-full" value={ref} onChange={(e) => setRef(e.target.value)} placeholder="Referencia" />
            <button className="btn-secundario" disabled={!ref.trim()}><Icono nombre="buscar" />Buscar</button>
          </form>
          {opciones && (opciones.length === 0 ? <div className="text-sm text-suave">No hay piezas con esa referencia.</div> : (
            <ul className="divide-y divide-borde rounded-md border border-borde text-sm">
              {opciones.map((p) => (
                <li key={p.id}><button type="button" className="w-full px-3 py-2 text-left hover:bg-zinc-50" onClick={() => setPieza(p)}>
                  <span className="font-mono font-medium">{p.referencia}</span> · {p.nombre} <span className="text-suave">{[p.marca, p.modelo].filter(Boolean).join(" ")}</span>
                </button></li>
              ))}
            </ul>
          ))}
        </>
      ) : (
        <form onSubmit={agregar} className="space-y-3">
          <div className="text-sm"><span className="font-mono font-medium">{pieza.referencia}</span> · {pieza.nombre}</div>
          <div className="grid grid-cols-2 gap-3">
            <Campo etiqueta="Cantidad"><input type="number" min="1" className="campo w-full" value={cantidad} onChange={(e) => setCantidad(e.target.value)} autoFocus /></Campo>
            <Campo etiqueta={`Precio (${bo.moneda})`}><input type="number" min="0" step="0.01" className="campo w-full" value={precio} onChange={(e) => setPrecio(e.target.value)} /></Campo>
          </div>
          <div className="flex justify-end gap-2">
            <button type="button" className="btn-secundario" onClick={() => setPieza(null)}>Cambiar pieza</button>
            <button className="btn-primario"><Icono nombre="mas" />Agregar</button>
          </div>
        </form>
      )}
    </section>
  );
}
