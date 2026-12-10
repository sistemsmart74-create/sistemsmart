import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { anios, fecha, nombreCalidad, numeroDoc, pct, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { ESTADOS_ORDEN } from "./Ordenes";
import RecibirOrdenada, { LiquidacionVer } from "./Recibir";
import SimularOrden from "./Simular";
import { PanelFiltros, filtrosRpc, filtrosVacios, hayFiltros } from "../inventario/filtros";
import { leerLineasOrden } from "../inventario/excelInventario";
import { celdasDeExcel, descargarPlantillaOrden } from "../inventario/exportarInventario";

// Orden de compra: proveedor y, por cada pieza, cantidad, COSTO y MARGEN (cada pieza el suyo);
// el sistema calcula el precio de venta. Se guarda como borrador y "Recibir orden de compra" suma la
// existencia y deja la pieza con ese costo, ese margen y ese precio (rpc orden_guardar; entra SOLO con «Recibir orden
// de compra», ordenada_recibir, que pide los datos de la factura: 0027).
export default function Orden({ id }) {
  const { puede, empresa, articulo } = useSesion();
  const { params } = useRuta();
  const verCostos = puede("costos");
  const [orden, setOrden] = useState(id ? null : { estado: "borrador" });
  const [cab, setCab] = useState({ proveedor_id: "", documento: "", notas: "", llegada: "" });
  const [lineas, setLineas] = useState([]);
  const [proveedores, setProveedores] = useState([]);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");
  const [avisoImport, setAvisoImport] = useState(null);
  const [recibir, setRecibir] = useState(() => params.get("recibir") === "1");
  const [corregir, setCorregir] = useState(false);
  const [simular, setSimular] = useState(false);
  /** Moneda de la orden: la del proveedor elegido (en borrador) o la que quedó guardada. */
  const monedaActual = () => (orden?.estado === "borrador" || !orden?.moneda
    ? proveedores.find((p) => String(p.id) === cab.proveedor_id)?.moneda ?? "DOP" : orden.moneda);
  const [recibida, setRecibida] = useState(null);

  /** Agrega (o actualiza) líneas desde un Excel: busca cada referencia en el inventario. */
  async function importarExcel(archivo) {
    setError(""); setAvisoImport(null); setOcupado("importar");
    try {
      const r = leerLineasOrden(await celdasDeExcel(await archivo.arrayBuffer()));
      if (r.errores.length) throw new Error(r.errores.join(" "));
      const refs = r.lineas.map((l) => l.referencia);
      const piezas = [];
      for (let i = 0; i < refs.length; i += 300) {
        piezas.push(...await q(db.from("piezas").select("id, referencia, nombre, existencia, precio").in("referencia", refs.slice(i, i + 300))));
      }
      const porRef = new Map(piezas.map((p) => [p.referencia, p]));
      const costos = new Map();
      if (verCostos && piezas.length) {
        for (let i = 0; i < piezas.length; i += 300) {
          (await q(db.from("piezas_costos").select("pieza_id, costo, margen").in("pieza_id", piezas.slice(i, i + 300).map((p) => p.id))))
            .forEach((c) => costos.set(c.pieza_id, c));
        }
      }
      const faltan = r.lineas.filter((l) => !porRef.has(l.referencia));
      let agregadas = 0, actualizadas = 0;
      setLineas((actuales) => {
        const nuevas = [...actuales];
        for (const l of r.lineas) {
          const p = porRef.get(l.referencia);
          if (!p) continue;
          const c = costos.get(p.id);
          const datos = {
            cantidad: String(l.cantidad),
            ...(verCostos ? {
              costo: l.costo != null ? String(l.costo) : c?.costo != null && monedaActual() !== "USD" ? String(c.costo) : "",
              margen: l.margen != null ? String(l.margen) : c?.margen != null ? String(c.margen) : "",
            } : {}),
          };
          const i = nuevas.findIndex((x) => x.pieza_id === p.id);
          if (i >= 0) { nuevas[i] = { ...nuevas[i], ...datos }; actualizadas++; }
          else {
            nuevas.push({ pieza_id: p.id, referencia: p.referencia, nombre: p.nombre, existencia: p.existencia,
                          costo: "", margen: "", precio: p.precio > 0 ? String(p.precio) : "", ...datos });
            agregadas++;
          }
        }
        return nuevas;
      });
      setAvisoImport({ archivo: archivo.name, total: r.lineas.length, faltan, malas: r.malas });
    } catch (e) { setError(e.message); }
    finally { setOcupado(""); }
  }

  const cargarProveedores = () => q(db.from("proveedores").select("id, nombre, moneda").eq("activo", true).order("nombre")).then(setProveedores);

  async function cargar() {
    if (!id) return;
    {
      try {
        const o = await q(db.from("vista_ordenes").select("*").eq("id", id).maybeSingle());
        if (!o) return setOrden({ noExiste: true });
        const ls = await q(db.from("entradas_lineas").select("*").eq("entrada_id", id).order("id"));
        const ids = ls.map((l) => l.pieza_id);
        const [piezas, costos] = await Promise.all([
          ids.length ? q(db.from("piezas").select("id, referencia, nombre, existencia, retenido").in("id", ids)) : [],
          verCostos && ls.length ? q(db.from("entradas_costos").select("*").in("linea_id", ls.map((l) => l.id))) : [],
        ]);
        setOrden(o);
        setCab({ proveedor_id: o.proveedor_id ? String(o.proveedor_id) : "", documento: o.documento ?? "", notas: o.notas ?? "", llegada: o.llegada ?? "" });
        setLineas(ls.map((l) => {
          const p = piezas.find((x) => x.id === l.pieza_id) ?? {};
          const c = costos.find((x) => x.linea_id === l.id);
          // En dólares el costo de la línea es el del proveedor (US$); el de pesos queda aparte (al darle entrada).
          const costo = o.moneda === "USD" ? c?.costo_moneda : c?.costo_unitario ?? c?.costo_moneda;
          return { linea_id: l.id, pieza_id: l.pieza_id, referencia: p.referencia, nombre: p.nombre, existencia: p.existencia, cantidad: String(l.cantidad),
                   costo: costo != null ? String(costo) : "", costo_rd: c?.costo_unitario, margen: c?.margen != null ? String(c.margen) : "",
                   precio: l.precio_nuevo != null ? String(l.precio_nuevo) : "",
                   costo_promedio: c?.costo_promedio, precio_anterior: l.precio_anterior };
        }));
      } catch (e) { setError(e.message); }
    }
  }

  useEffect(() => {
    cargarProveedores().catch((e) => setError(e.message));
    cargar();
  }, [id]);

  if (!orden) return <Cargando />;
  if (orden.noExiste) return <Vacio titulo="La orden no existe" />;
  const editable = orden.estado === "borrador";
  const ordenada = orden.estado === "ordenada";
  const recibidaYa = orden.estado === "costeada";
  const usd = monedaActual() === "USD";
  const lineasEditables = editable || (corregir && ordenada);
  /** Montos de la orden en la moneda del proveedor (US$ o RD$). */
  const mon = (n) => (usd ? `US$ ${Number(n ?? 0).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` : rd(n));
  const sobrePrecio = empresa.margen_modo === "precio";
  const margen = (c, p) => {
    c = Number(c); p = Number(p);
    if (!(c > 0 && p > 0)) return null;
    return sobrePrecio ? (1 - c / p) * 100 : (p / c - 1) * 100;
  };
  /** Precio de venta = costo + margen de la pieza (igual que la base: _precio_de). */
  const precioDe = (c, m) => {
    if (c === "" || m === "" || c == null || m == null) return null;
    c = Number(c); m = Number(m);
    if (!(c > 0) || !(m >= 0) || (sobrePrecio && m >= 100)) return null;
    return Math.round((sobrePrecio ? c / (1 - m / 100) : c * (1 + m / 100)) * 100) / 100;
  };
  const precioLinea = (l) => (editable && usd ? null : editable && verCostos ? precioDe(l.costo, l.margen) : l.precio === "" ? null : Number(l.precio));
  const tot = lineas.reduce((t, l) => ({
    unidades: t.unidades + (Number(l.cantidad) || 0),
    costo: t.costo + (Number(l.cantidad) || 0) * (Number(l.costo) || 0),
    venta: t.venta + (Number(l.cantidad) || 0) * (precioLinea(l) || 0),
  }), { unidades: 0, costo: 0, venta: 0 });

  const poner = (i, k, v) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, [k]: v } : l)));
  function agregar(p, actual) {
    if (lineas.some((l) => l.pieza_id === p.id)) return setError(`${p.referencia} ya está en la orden.`);
    setError(""); setAvisoImport(null);
    setLineas((ls) => [...ls, { pieza_id: p.id, referencia: p.referencia, nombre: p.nombre, existencia: p.existencia, cantidad: "1",
      costo: actual?.costo != null && !usd ? String(actual.costo) : "", margen: actual?.margen != null ? String(actual.margen) : "",
      precio: p.precio > 0 ? String(p.precio) : "" }]);
  }

  async function guardar() {
    const datos = lineas.map((l) => ({
      pieza_id: l.pieza_id, cantidad: Number(l.cantidad),
      ...(verCostos ? { costo: l.costo === "" ? null : Number(l.costo), margen: l.margen === "" ? null : Number(l.margen) } : {}),
    }));
    if (datos.some((l) => !(l.cantidad > 0) || !Number.isInteger(l.cantidad))) throw new Error("Revise las cantidades: deben ser números enteros mayores que cero.");
    const r = await q(db.rpc("orden_guardar", {
      p_orden: id ?? null, p_proveedor: cab.proveedor_id ? Number(cab.proveedor_id) : null,
      p_documento: cab.documento, p_notas: cab.notas, p_lineas: datos,
    }));
    return r.id;
  }

  async function accion(tipo) {
    setError(""); setOcupado(tipo);
    try {
      if (tipo === "guardar") {
        const nuevo = await guardar();
        if (!id) ir(`/compras/${nuevo}`, { reemplazar: true }); else await cargar();
      } else if (tipo === "enviar") {
        // Toda compra (local o en dólares) entra con «Recibir orden de compra»: factura, condiciones, NCF, ITBIS y descuento.
        const nuevo = await guardar();
        if (!id) return ir(`/compras/${nuevo}?recibir=1`, { reemplazar: true });
        await cargar();
        setRecibir(true);
      } else if (tipo === "corregir") {
        await q(db.rpc("ordenada_editar", {
          p_orden: id, p_documento: cab.documento, p_llegada: cab.llegada || null, p_notas: cab.notas,
          p_lineas: ordenada ? lineas.map((l) => ({ linea_id: l.linea_id, cantidad: Number(l.cantidad), precio: l.costo === "" ? null : Number(l.costo) })) : null,
        }));
        setCorregir(false);
        await cargar();
      } else if (tipo === "anular") {
        const motivo = prompt("¿Por qué se anula? Las cantidades vuelven al backorder como pendientes.");
        if (motivo == null) return;
        await q(db.rpc("ordenada_anular", { p_orden: id, p_motivo: motivo }));
        await cargar();
      } else if (tipo === "descartar") {
        if (!confirm("¿Descartar este borrador? No toca el inventario.")) return;
        await q(db.rpc("orden_descartar", { p_orden: id }));
        ir("/compras");
      }
    } catch (e) { setError(e.message); }
    finally { setOcupado(""); }
  }

  const estado = ESTADOS_ORDEN[orden.estado];
  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/compras")}><Icono nombre="volver" />Órdenes de compra</button>
      <div className="mb-5 flex flex-wrap items-center gap-3">
        <h1 className="text-2xl font-semibold tracking-tight">{id ? `Orden ${numeroDoc("OC", orden.numero)}` : "Nueva orden de compra"}</h1>
        <span className={`rounded px-2 py-0.5 text-xs font-medium ${estado?.clase}`}>{estado?.texto}</span>
        {orden.enviada_en && <span className="text-sm text-suave">Recibida el {fecha(orden.enviada_en)} por {orden.enviada_nombre}{orden.tasa && ` · tasa RD$ ${Number(orden.tasa).toLocaleString("es-DO")} por US$`}</span>}
        {orden.estado === "costeada" && orden.dias_credito != null && (
          <span className="basis-full text-sm text-suave">
            {[`Factura ${orden.documento}`, orden.ncf && `NCF ${orden.ncf}`, orden.ncf_fecha && `del ${fecha(orden.ncf_fecha)}`,
              Number(orden.dias_credito) ? `${orden.dias_credito} días · vence ${fecha(orden.vence)}` : "Contado",
              Number(orden.descuento_pct) > 0 && `descuento ${Number(orden.descuento_pct)} % (${rd(orden.descuento)})`,
              Number(orden.itbis) > 0 && `ITBIS ${rd(orden.itbis)}`].filter(Boolean).join(" · ")}
          </span>
        )}
      </div>

      {ordenada && (
        <div className="tarjeta mb-4 flex flex-wrap items-center gap-x-6 gap-y-2 p-4 text-sm">
          <span>Moneda: <b>{orden.moneda === "USD" ? "Dólares (US$)" : "Pesos (RD$)"}</b></span>
          {corregir ? (
            <label className="inline-flex items-center gap-2">Llegada estimada: <input type="date" className="campo w-40" value={cab.llegada} onChange={(e) => setCab({ ...cab, llegada: e.target.value })} /></label>
          ) : <span>Llegada estimada: <b>{orden.llegada ? orden.llegada.split("-").reverse().join("/") : "—"}</b></span>}
          {orden.backorder_id && <Enlace a={`/compras/backorders/${orden.backorder_id}`} className="underline decoration-zinc-300 underline-offset-4">Ver el backorder</Enlace>}
          <span className="text-suave">En camino: todavía no está en el inventario. El precio de venta se pone al recibirla.</span>
          {verCostos && puede("entradas") && !recibir && !corregir && (
            <span className="ml-auto flex flex-wrap gap-2">
              <button className="btn-secundario" onClick={() => setSimular(!simular)}><Icono nombre="grafico" />Simular costos y precios</button>
              <button className="btn-primario" onClick={() => { setSimular(false); setRecibir(true); }}><Icono nombre="caja" />Recibir la orden</button>
            </span>
          )}
        </div>
      )}
      {recibida && (
        <Aviso tono="ok" titulo="Orden recibida">
          Entraron {recibida.unidades} unidades al inventario con su costo, margen y precio de venta.
          {recibida.faltan > 0 && ` ${recibida.faltan} no llegaron y volvieron al backorder.`}
        </Aviso>
      )}
      {(ordenada || editable) && simular && !recibir && id && verCostos && puede("entradas") && <SimularOrden orden={orden} onCerrar={() => setSimular(false)} />}
      {(ordenada || editable) && recibir && id && (
        <RecibirOrdenada orden={orden} onCancelar={() => setRecibir(false)}
          onListo={async (r) => { setRecibir(false); setRecibida(r); await cargar(); }} />
      )}
      {recibidaYa && verCostos && id && <LiquidacionVer orden={orden} />}
      <section className="tarjeta mb-4 grid gap-4 p-4 sm:grid-cols-3">
        <Campo etiqueta="Proveedor">
          <div className="flex gap-2">
            <select className="campo" value={cab.proveedor_id} onChange={(e) => setCab({ ...cab, proveedor_id: e.target.value })} disabled={!editable}>
              <option value="">Sin proveedor</option>
              {proveedores.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
            {editable && <NuevoProveedor onCreado={async (p) => { await cargarProveedores(); setCab((c) => ({ ...c, proveedor_id: String(p) })); }} onError={setError} />}
          </div>
        </Campo>
        <Campo etiqueta="Factura del proveedor"><input className="campo" value={cab.documento} onChange={(e) => setCab({ ...cab, documento: e.target.value })} disabled={!editable && !corregir} /></Campo>
        <Campo etiqueta="Notas"><input className="campo" value={cab.notas} onChange={(e) => setCab({ ...cab, notas: e.target.value })} disabled={!editable && !corregir} /></Campo>
      </section>

      {!recibir && <section className="tarjeta overflow-hidden">
        {editable && (
          <AgregarArticulos onElegir={agregar} verCostos={verCostos} enOrden={new Set(lineas.map((l) => l.pieza_id))}
            abiertoInicial={!id} onImportar={importarExcel} importando={ocupado === "importar"} />
        )}
        {avisoImport && (
          <div className="border-b border-borde bg-zinc-50 px-4 py-3 text-sm">
            <b>{avisoImport.archivo}:</b> {avisoImport.total - avisoImport.faltan.length} de {avisoImport.total} artículos quedaron en la orden.
            {" "}Revise cantidades, costos y márgenes y guarde el borrador.
            {avisoImport.faltan.length > 0 && (
              <div className="mt-2 text-aviso">
                {avisoImport.faltan.length} referencias no están en el inventario (agréguelas primero en Inventario):{" "}
                <span className="font-mono text-xs">{avisoImport.faltan.slice(0, 30).map((l) => l.referencia).join(" · ")}{avisoImport.faltan.length > 30 ? " …" : ""}</span>
              </div>
            )}
            {avisoImport.malas?.length > 0 && (
              <div className="mt-2 text-aviso">{avisoImport.malas.length} filas con cantidad no válida no se tomaron: <span className="text-xs">{avisoImport.malas.slice(0, 10).join(" · ")}</span></div>
            )}
          </div>
        )}
        {lineas.length === 0 ? <Vacio icono="caja" titulo="Sin artículos">Busque arriba por referencia o nombre y agréguelos.</Vacio> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-y border-borde bg-zinc-50 text-left">
                  <th className="rotulo px-4 py-2.5">Artículo</th>
                  <th className="rotulo px-3 py-2.5 text-right">Hay hoy</th>
                  <th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
                  {verCostos && <th className="rotulo px-3 py-2.5 text-right">Costo unit.{usd && " US$"}</th>}
                  {verCostos && usd && recibidaYa && <th className="rotulo px-3 py-2.5 text-right">Costo RD$</th>}
                  {verCostos && <th className="rotulo px-3 py-2.5 text-right">Margen %</th>}
                  <th className="rotulo px-3 py-2.5 text-right">Precio de venta</th>
                  {verCostos && <th className="rotulo px-3 py-2.5 text-right">Total{usd && " US$"}</th>}
                  {editable && <th />}
                </tr>
              </thead>
              <tbody>
                {lineas.map((l, i) => {
                  const pv = precioLinea(l);
                  return (
                    <tr key={l.pieza_id} className="border-b border-borde last:border-0 align-middle">
                      <td className="px-4 py-2"><div className="font-mono font-medium">{l.referencia}</div><div className="text-suave">{l.nombre}</div></td>
                      <td className="px-3 py-2 text-right tabular-nums text-suave">{l.existencia ?? "—"}</td>
                      <td className="px-3 py-2 text-right"><Numero v={l.cantidad} on={(v) => poner(i, "cantidad", v)} editable={lineasEditables} ancho="w-20" /></td>
                      {verCostos && <td className="px-3 py-2 text-right">{lineasEditables ? <Numero v={l.costo} on={(v) => poner(i, "costo", v)} editable /> : <span className="tabular-nums">{l.costo === "" ? "—" : mon(l.costo)}</span>}</td>}
                      {verCostos && usd && recibidaYa && <td className="num px-3 py-2">{rd(l.costo_rd)}</td>}
                      {verCostos && <td className="px-3 py-2 text-right"><Numero v={l.margen} on={(v) => poner(i, "margen", v)} editable={editable} ancho="w-20" /></td>}
                      <td className="px-3 py-2 text-right">
                        <span className={`tabular-nums ${pv ? "font-semibold" : "text-suave"}`}>{ordenada ? "al recibir" : editable && usd ? "con la tasa, al dar entrada" : pv ? rd(pv) : verCostos && editable ? "Ponga costo y margen" : "—"}</span>
                        {l.precio_anterior != null && Number(l.precio_anterior) !== pv && <div className="text-xs text-suave">antes {rd(l.precio_anterior)}</div>}
                        {editable && !l.precio_anterior && l.precio !== "" && pv != null && Number(l.precio) !== pv && <div className="text-xs text-suave">hoy {rd(l.precio)}</div>}
                      </td>
                      {verCostos && <td className="num px-3 py-2">{mon((Number(l.cantidad) || 0) * (Number(l.costo) || 0))}</td>}
                      {editable && <td className="px-2 py-2"><button className="btn-fantasma py-1" aria-label="Quitar" onClick={() => setLineas((ls) => ls.filter((_, j) => j !== i))}><Icono nombre="cerrar" /></button></td>}
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr className="border-t border-borde bg-zinc-50 font-medium">
                  <td className="px-4 py-2.5">{lineas.length} artículos</td>
                  <td />
                  <td className="px-3 py-2.5 text-right tabular-nums">{tot.unidades}</td>
                  {verCostos && <td />}
                  {verCostos && usd && recibidaYa && <td className="num px-3 py-2.5">{rd(lineas.reduce((s, l) => s + (Number(l.cantidad) || 0) * (Number(l.costo_rd) || 0), 0))}</td>}
                  {verCostos && <td className="px-3 py-2.5 text-right tabular-nums text-suave" title="Margen de toda la orden">{tot.costo > 0 && tot.venta > 0 ? pct(Math.round(margen(tot.costo, tot.venta) * 100) / 100) : "—"}</td>}
                  <td className="num px-3 py-2.5">{ordenada || (editable && usd) ? "" : rd(tot.venta)}</td>
                  {verCostos && <td className="num px-3 py-2.5">{mon(tot.costo)}</td>}
                  {editable && <td />}
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>}

      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      {(ordenada || recibidaYa) && !recibir && verCostos && puede("entradas") && (
        <div className="mt-4 flex flex-wrap items-center justify-end gap-2">
          {corregir ? <>
            <span className="mr-auto text-sm text-suave">{ordenada
              ? "Corrija factura, llegada, notas, cantidades (0 = no viene) y precios del proveedor. Lo que cambia vuelve o sale del backorder."
              : "Ya entró al inventario: aquí solo se corrige la factura y las notas. Cantidades con un ajuste de inventario; costo y precio en la ficha de la pieza."}</span>
            <button className="btn-secundario" onClick={() => { setCorregir(false); cargar(); }} disabled={!!ocupado}>Cancelar</button>
            <button className="btn-primario" onClick={() => accion("corregir")} disabled={!!ocupado}>{ocupado === "corregir" ? "Guardando…" : "Guardar la corrección"}</button>
          </> : <>
            <button className="btn-secundario" onClick={() => setCorregir(true)} disabled={!!ocupado}><Icono nombre="lapiz" />{ordenada ? "Corregir" : "Corregir factura y notas"}</button>
            {ordenada && <button className="btn-fantasma text-error" onClick={() => accion("anular")} disabled={!!ocupado}>{ocupado === "anular" ? "Anulando…" : "Anular (vuelve al backorder)"}</button>}
          </>}
        </div>
      )}
      {editable && !recibir && (
        <div className="mt-4 flex flex-wrap items-center justify-end gap-2">
          {!verCostos && <span className="mr-auto text-sm text-suave">El costo y el margen los pone quien tiene el permiso de costos; después se envía al inventario.</span>}
          {verCostos && <span className="mr-auto text-sm text-suave">{usd
            ? "Proveedor en dólares: escriba el costo en US$. Al dar entrada se pone la tasa del día y sale el costo en pesos y el precio de venta."
            : `Precio de venta = costo ${sobrePrecio ? "÷ (1 − margen)" : "× (1 + margen)"}. Cada pieza con su margen.`}</span>}
          {id && <button className="btn-fantasma text-error" onClick={() => accion("descartar")} disabled={!!ocupado}>Descartar</button>}
          {id && verCostos && puede("entradas") && <button className="btn-secundario" onClick={() => setSimular(!simular)} disabled={!!ocupado} title="Con lo guardado del borrador"><Icono nombre="grafico" />Simular costos y precios</button>}
          <button className="btn-secundario" onClick={() => accion("guardar")} disabled={!!ocupado || !lineas.length}>{ocupado === "guardar" ? "Guardando…" : "Guardar borrador"}</button>
          {verCostos && puede("entradas") && (
            <button className="btn-primario" onClick={() => accion("enviar")} disabled={!!ocupado || !lineas.length}>
              <Icono nombre="caja" />{ocupado === "enviar" ? "Guardando…" : "Recibir orden de compra"}
            </button>
          )}
        </div>
      )}
    </>
  );
}

function Numero({ v, on, editable, ancho = "w-28" }) {
  if (!editable) return <span className="tabular-nums">{v === "" ? "—" : Number(v).toLocaleString("es-DO", { maximumFractionDigits: 2 })}</span>;
  return <input className={`campo ${ancho} text-right tabular-nums`} value={v} onChange={(e) => on(e.target.value)} inputMode="decimal" />;
}

/** Agregar artículos: mismas barras de búsqueda que el inventario, o desde un Excel. */
function AgregarArticulos({ onElegir, verCostos, enOrden, abiertoInicial, onImportar, importando }) {
  const { articulo, campo } = useSesion();
  const [abierto, setAbierto] = useState(abiertoInicial);
  const [f, setF] = useState(filtrosVacios);
  const [res, setRes] = useState([]);
  const turno = useRef(0);

  useEffect(() => {
    if (!abierto || !hayFiltros(f)) return setRes([]);
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      const filas = await q(db.rpc("piezas_buscar", { ...filtrosRpc(f), p_limite: 40 }));
      if (mio === turno.current) setRes(filas);
    }, 220);
    return () => clearTimeout(h);
  }, [f, abierto]);

  async function elegir(p) {
    // Se proponen el costo y el margen que la pieza tiene hoy (se pueden cambiar).
    const actual = verCostos ? await q(db.from("piezas_costos").select("costo, margen").eq("pieza_id", p.id).maybeSingle()) : null;
    onElegir(p, actual);
  }
  const ver = (k) => campo(k).activo;

  return (
    <div className="border-b border-borde">
      <div className="flex flex-wrap items-center gap-2 px-4 py-3">
        <button className="btn-secundario" onClick={() => setAbierto(!abierto)}>
          <Icono nombre={abierto ? "cerrar" : "buscar"} />{abierto ? "Cerrar búsqueda" : `Buscar ${articulo.plural.toLowerCase()}`}
        </button>
        <label className={`btn-secundario cursor-pointer ${importando ? "pointer-events-none opacity-50" : ""}`}>
          <Icono nombre="subir" />{importando ? "Leyendo…" : "Importar Excel"}
          <input type="file" accept=".xlsx" className="sr-only" disabled={importando}
            onChange={(e) => { const a = e.target.files?.[0]; e.target.value = ""; if (a) onImportar(a); }} />
        </label>
        <button className="text-sm font-medium underline underline-offset-2" onClick={() => descargarPlantillaOrden()}>Plantilla</button>
        <span className="text-xs text-suave">Excel: Referencia · Cantidad · Costo · Margen %</span>
      </div>
      {abierto && (
        <div className="space-y-3 px-4 pb-4">
          <PanelFiltros f={f} setF={setF} autoFocus />
          {hayFiltros(f) && (
            res.length === 0 ? <p className="py-3 text-sm text-suave">No hay {articulo.plural.toLowerCase()} con esos filtros.</p> : (
              <>
              {res.length === 40 && <p className="text-xs text-suave">Se muestran los primeros 40: agregue otro dato (modelo, año…) para afinar.</p>}
              <div className="max-h-96 overflow-auto rounded-md border border-borde">
                <table className="w-full text-sm">
                  <thead className="sticky top-0 bg-zinc-50">
                    <tr className="text-left">
                      {["Referencia", "Descripción", ver("marca") || ver("modelo") ? "Marca / modelo" : null, ver("anio") ? campo("anio").nombre : null,
                        ver("calidad") ? campo("calidad").nombre : null, ver("ubicacion") ? campo("ubicacion").nombre : null].filter(Boolean)
                        .map((t) => <th key={t} className="rotulo px-3 py-2">{t}</th>)}
                      <th className="rotulo px-3 py-2 text-right">Hay</th>
                      <th />
                    </tr>
                  </thead>
                  <tbody>
                    {res.map((p) => (
                      <tr key={p.id} className="border-t border-borde hover:bg-zinc-50">
                        <td className="px-3 py-1.5 font-mono font-medium">{p.referencia}</td>
                        <td className="px-3 py-1.5">{p.nombre}</td>
                        {(ver("marca") || ver("modelo")) && <td className="px-3 py-1.5">{[p.marca, p.modelo].filter(Boolean).join(" · ") || "—"}</td>}
                        {ver("anio") && <td className="px-3 py-1.5 tabular-nums">{anios(p.anio_desde, p.anio_hasta)}</td>}
                        {ver("calidad") && <td className="px-3 py-1.5">{p.calidad ? nombreCalidad(p.calidad) : "—"}</td>}
                        {ver("ubicacion") && <td className="px-3 py-1.5">{p.ubicacion ?? "—"}</td>}
                        <td className="px-3 py-1.5 text-right tabular-nums">{p.existencia}</td>
                        <td className="px-3 py-1.5 text-right">
                          {enOrden.has(p.id) ? <span className="text-xs text-suave">En la orden</span>
                            : <button className="btn-secundario px-2.5 py-1" onClick={() => elegir(p)}><Icono nombre="mas" />Agregar</button>}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              </>
            )
          )}
        </div>
      )}
    </div>
  );
}

function NuevoProveedor({ onCreado, onError }) {
  const [abierto, setAbierto] = useState(false);
  const [nombre, setNombre] = useState("");
  if (!abierto) return <button type="button" className="btn-secundario shrink-0 px-2.5" title="Nuevo proveedor" aria-label="Nuevo proveedor" onClick={() => setAbierto(true)}><Icono nombre="mas" /></button>;
  return (
    <form className="absolute z-10 mt-11 flex gap-2 rounded-md border border-borde bg-superficie p-2 shadow-lg"
      onSubmit={async (e) => {
        e.preventDefault(); onError("");
        try {
          const p = await q(db.from("proveedores").insert({ nombre: nombre.trim() }).select().single());
          setAbierto(false); setNombre(""); onCreado(p.id);
        } catch (err) { onError(err.message); }
      }}>
      <input className="campo w-56" value={nombre} onChange={(e) => setNombre(e.target.value)} placeholder="Nombre del proveedor" autoFocus />
      <button className="btn-primario">Crear</button>
      <button type="button" className="btn-fantasma" onClick={() => setAbierto(false)}>Cancelar</button>
    </form>
  );
}
