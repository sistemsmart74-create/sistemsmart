import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { ir } from "../lib/ruta";
import { fecha, numeroDoc, pct, rd } from "../lib/formato";
import { Campo, Cargando, MensajeError, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { ESTADOS_ORDEN } from "./Ordenes";

// Orden de compra: proveedor y, por cada pieza, cantidad, COSTO y MARGEN (cada pieza el suyo);
// el sistema calcula el precio de venta. Se guarda como borrador y "Enviar al inventario" suma la
// existencia y deja la pieza con ese costo, ese margen y ese precio (rpc orden_guardar / orden_enviar).
export default function Orden({ id }) {
  const { puede, empresa, articulo } = useSesion();
  const verCostos = puede("costos");
  const [orden, setOrden] = useState(id ? null : { estado: "borrador" });
  const [cab, setCab] = useState({ proveedor_id: "", documento: "", notas: "" });
  const [lineas, setLineas] = useState([]);
  const [proveedores, setProveedores] = useState([]);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");

  const cargarProveedores = () => q(db.from("proveedores").select("id, nombre").eq("activo", true).order("nombre")).then(setProveedores);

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
        setCab({ proveedor_id: o.proveedor_id ? String(o.proveedor_id) : "", documento: o.documento ?? "", notas: o.notas ?? "" });
        setLineas(ls.map((l) => {
          const p = piezas.find((x) => x.id === l.pieza_id) ?? {};
          const c = costos.find((x) => x.linea_id === l.id);
          return { pieza_id: l.pieza_id, referencia: p.referencia, nombre: p.nombre, existencia: p.existencia, cantidad: String(l.cantidad),
                   costo: c?.costo_unitario != null ? String(c.costo_unitario) : "", margen: c?.margen != null ? String(c.margen) : "",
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
  const precioLinea = (l) => (editable && verCostos ? precioDe(l.costo, l.margen) : l.precio === "" ? null : Number(l.precio));
  const tot = lineas.reduce((t, l) => ({
    unidades: t.unidades + (Number(l.cantidad) || 0),
    costo: t.costo + (Number(l.cantidad) || 0) * (Number(l.costo) || 0),
    venta: t.venta + (Number(l.cantidad) || 0) * (precioLinea(l) || 0),
  }), { unidades: 0, costo: 0, venta: 0 });

  const poner = (i, k, v) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, [k]: v } : l)));
  function agregar(p, actual) {
    if (lineas.some((l) => l.pieza_id === p.id)) return setError(`${p.referencia} ya está en la orden.`);
    setError("");
    setLineas((ls) => [...ls, { pieza_id: p.id, referencia: p.referencia, nombre: p.nombre, existencia: p.existencia, cantidad: "1",
      costo: actual?.costo != null ? String(actual.costo) : "", margen: actual?.margen != null ? String(actual.margen) : "",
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
        if (!confirm(`Se suman ${tot.unidades} unidades al inventario y se ponen los precios de venta. ¿Enviar al inventario?`)) return;
        const nuevo = await guardar();
        await q(db.rpc("orden_enviar", { p_orden: nuevo }));
        if (!id) ir(`/compras/${nuevo}`, { reemplazar: true }); else await cargar();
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
        {orden.enviada_en && <span className="text-sm text-suave">Enviada el {fecha(orden.enviada_en)} por {orden.enviada_nombre}</span>}
      </div>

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
        <Campo etiqueta="Factura del proveedor"><input className="campo" value={cab.documento} onChange={(e) => setCab({ ...cab, documento: e.target.value })} disabled={!editable} /></Campo>
        <Campo etiqueta="Notas"><input className="campo" value={cab.notas} onChange={(e) => setCab({ ...cab, notas: e.target.value })} disabled={!editable} /></Campo>
      </section>

      <section className="tarjeta overflow-hidden">
        {editable && <BuscarPieza onElegir={agregar} verCostos={verCostos} articulo={articulo} />}
        {lineas.length === 0 ? <Vacio icono="caja" titulo="Sin artículos">Busque arriba por referencia o nombre y agréguelos.</Vacio> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-y border-borde bg-zinc-50 text-left">
                  <th className="rotulo px-4 py-2.5">Artículo</th>
                  <th className="rotulo px-3 py-2.5 text-right">Hay hoy</th>
                  <th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
                  {verCostos && <th className="rotulo px-3 py-2.5 text-right">Costo unit.</th>}
                  {verCostos && <th className="rotulo px-3 py-2.5 text-right">Margen %</th>}
                  <th className="rotulo px-3 py-2.5 text-right">Precio de venta</th>
                  {verCostos && <th className="rotulo px-3 py-2.5 text-right">Subtotal costo</th>}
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
                      <td className="px-3 py-2 text-right"><Numero v={l.cantidad} on={(v) => poner(i, "cantidad", v)} editable={editable} ancho="w-20" /></td>
                      {verCostos && <td className="px-3 py-2 text-right"><Numero v={l.costo} on={(v) => poner(i, "costo", v)} editable={editable} /></td>}
                      {verCostos && <td className="px-3 py-2 text-right"><Numero v={l.margen} on={(v) => poner(i, "margen", v)} editable={editable} ancho="w-20" /></td>}
                      <td className="px-3 py-2 text-right">
                        <span className={`tabular-nums ${pv ? "font-semibold" : "text-suave"}`}>{pv ? rd(pv) : verCostos && editable ? "Ponga costo y margen" : "—"}</span>
                        {l.precio_anterior != null && Number(l.precio_anterior) !== pv && <div className="text-xs text-suave">antes {rd(l.precio_anterior)}</div>}
                        {editable && !l.precio_anterior && l.precio !== "" && pv != null && Number(l.precio) !== pv && <div className="text-xs text-suave">hoy {rd(l.precio)}</div>}
                      </td>
                      {verCostos && <td className="num px-3 py-2">{rd((Number(l.cantidad) || 0) * (Number(l.costo) || 0))}</td>}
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
                  {verCostos && <td className="px-3 py-2.5 text-right tabular-nums text-suave" title="Margen de toda la orden">{tot.costo > 0 && tot.venta > 0 ? pct(Math.round(margen(tot.costo, tot.venta) * 100) / 100) : "—"}</td>}
                  <td className="num px-3 py-2.5">{rd(tot.venta)}</td>
                  {verCostos && <td className="num px-3 py-2.5">{rd(tot.costo)}</td>}
                  {editable && <td />}
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>

      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      {editable && (
        <div className="mt-4 flex flex-wrap items-center justify-end gap-2">
          {!verCostos && <span className="mr-auto text-sm text-suave">El costo y el margen los pone quien tiene el permiso de costos; después se envía al inventario.</span>}
          {verCostos && <span className="mr-auto text-sm text-suave">Precio de venta = costo {sobrePrecio ? "÷ (1 − margen)" : "× (1 + margen)"}. Cada pieza con su margen.</span>}
          {id && <button className="btn-fantasma text-error" onClick={() => accion("descartar")} disabled={!!ocupado}>Descartar</button>}
          <button className="btn-secundario" onClick={() => accion("guardar")} disabled={!!ocupado || !lineas.length}>{ocupado === "guardar" ? "Guardando…" : "Guardar borrador"}</button>
          {verCostos && puede("entradas") && (
            <button className="btn-primario" onClick={() => accion("enviar")} disabled={!!ocupado || !lineas.length}>
              <Icono nombre="caja" />{ocupado === "enviar" ? "Enviando…" : "Enviar al inventario"}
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

/** Buscar por referencia o nombre y agregar a la orden. */
function BuscarPieza({ onElegir, verCostos, articulo }) {
  const [t, setT] = useState("");
  const [res, setRes] = useState([]);
  const turno = useRef(0);
  useEffect(() => {
    if (t.trim().length < 2) return setRes([]);
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      const [porRef, porNombre] = await Promise.all([
        q(db.rpc("piezas_buscar", { p_referencia: t, p_limite: 8 })),
        q(db.rpc("piezas_buscar", { p_nombre: t, p_limite: 8 })),
      ]);
      if (mio !== turno.current) return;
      const vistos = new Set();
      setRes([...porRef, ...porNombre].filter((p) => !vistos.has(p.id) && vistos.add(p.id)).slice(0, 10));
    }, 200);
    return () => clearTimeout(h);
  }, [t]);

  async function elegir(p) {
    // Se proponen el costo y el margen que la pieza tiene hoy (se pueden cambiar).
    const actual = verCostos ? await q(db.from("piezas_costos").select("costo, margen").eq("pieza_id", p.id).maybeSingle()) : null;
    onElegir(p, actual);
    setT(""); setRes([]);
  }

  return (
    <div className="relative border-b border-borde p-3">
      <div className="relative">
        <Icono nombre="buscar" className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-zinc-400" />
        <input className="campo pl-9" value={t} onChange={(e) => setT(e.target.value)} placeholder={`Agregar ${articulo.singular.toLowerCase()}: escriba la referencia o el nombre`} />
      </div>
      {res.length > 0 && (
        <ul className="absolute inset-x-3 top-full z-10 mt-1 max-h-80 overflow-y-auto rounded-md border border-borde bg-superficie shadow-lg">
          {res.map((p) => (
            <li key={p.id}>
              <button className="flex w-full items-center gap-3 px-3 py-2 text-left text-sm hover:bg-zinc-50" onClick={() => elegir(p)}>
                <span className="w-40 shrink-0 font-mono font-medium">{p.referencia}</span>
                <span className="flex-1 truncate">{p.nombre} <span className="text-suave">{[p.marca, p.modelo].filter(Boolean).join(" · ")}</span></span>
                <span className="text-xs text-suave">hay {p.existencia}</span>
              </button>
            </li>
          ))}
        </ul>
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
