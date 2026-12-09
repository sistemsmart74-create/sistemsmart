import { useCallback, useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { useCatalogo } from "../lib/catalogo";
import { MOTIVOS_DEVOLUCION, TIPOS_MOVIMIENTO, anios, fecha, nombreCalidad, numeroDoc, pct, rd, preciosItbis } from "../lib/formato";
import { Enlace } from "../lib/ruta";
import { VentanaEtiqueta } from "./Etiqueta";
import { Campo, Cargando, MensajeError, Insignia, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import FormPieza from "./FormPieza";
import { nombreCorto } from "./almacenes";
import { HistorialExpherto, TransferenciasPieza } from "./HistorialFicha";

/** Existencia y ubicación de la pieza en cada almacén (0029). La ubicación se cambia aquí por almacén. */
function PorAlmacenFicha({ pieza, almacenes, existencias, onCambio }) {
  const { puede } = useSesion();
  const [editando, setEditando] = useState(null);   // { almacen_id, valor }
  const [error, setError] = useState("");
  async function guardar() {
    setError("");
    try {
      await q(db.rpc("ubicacion_cambiar", { p_pieza: pieza.id, p_almacen: editando.almacen_id, p_ubicacion: editando.valor }));
      setEditando(null); onCambio();
    } catch (e) { setError(e.message); }
  }
  return (
    <div className="mt-4 border-t border-borde pt-4">
      <h2 className="rotulo mb-2">Por almacén</h2>
      <table className="w-full text-sm">
        <thead><tr className="text-left text-xs text-suave"><th className="py-1 font-normal">Almacén</th><th className="py-1 text-right font-normal">Exist.</th><th className="py-1 text-right font-normal">Disp.</th><th className="py-1 pl-3 font-normal">Ubicación</th></tr></thead>
        <tbody>
          {almacenes.filter((a) => a.activo || existencias.some((e) => e.almacen_id === a.id && e.existencia > 0)).map((a) => {
            const e = existencias.find((x) => x.almacen_id === a.id);
            const ubic = a.principal ? pieza.ubicacion : e?.ubicacion;
            return (
              <tr key={a.id} className="border-t border-borde">
                <td className="py-1.5 font-medium">{nombreCorto(a.nombre)}</td>
                <td className="py-1.5 text-right tabular-nums">{e?.existencia ?? 0}</td>
                <td className="py-1.5 text-right font-medium tabular-nums">{e?.disponible ?? 0}</td>
                <td className="py-1.5 pl-3">
                  {editando?.almacen_id === a.id ? (
                    <span className="flex gap-1">
                      <input className="campo w-24 py-1 text-xs" value={editando.valor} onChange={(x) => setEditando({ ...editando, valor: x.target.value })} autoFocus />
                      <button className="btn-primario px-2 py-1 text-xs" onClick={guardar}>OK</button>
                    </span>
                  ) : (
                    <button className="font-mono text-xs underline decoration-zinc-300 underline-offset-4 disabled:no-underline" disabled={!puede("editar_ubicacion")}
                            onClick={() => setEditando({ almacen_id: a.id, valor: ubic ?? "" })}>{ubic ?? "—"}</button>
                  )}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
      {error && <p className="mt-1 text-xs text-error">{error}</p>}
    </div>
  );
}

// Ficha interna de la pieza: datos, cantidades, en qué conduce está retenida, a quién se
// vendió, kardex, costo/margen (permiso 'costos') e historial de cambios (admin).
export default function Ficha({ id }) {
  const { perfil, puede, campo, articulo, opciones } = useSesion();
  const ver = (k) => campo(k).activo;
  const catalogo = useCatalogo();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [editar, setEditar] = useState(false);
  const [costear, setCostear] = useState(false);
  const [etiqueta, setEtiqueta] = useState(false);

  const cargar = useCallback(async () => {
    try {
      const pieza = await q(db.from("piezas").select("*").eq("id", id).maybeSingle());
      if (!pieza) return setD({ pieza: null });
      const [retenciones, ventas, movimientos, costo, historial, devoluciones, compras, almacenes, existencias, trLineas, anterior] = await Promise.all([
        q(db.from("vista_retenciones").select("*").eq("pieza_id", id).order("creado_en")),
        q(db.from("vista_ventas_pieza").select("*").eq("pieza_id", id).order("fecha", { ascending: false }).limit(50)),
        q(db.from("movimientos").select("*").eq("pieza_id", id).order("fecha", { ascending: false }).order("id", { ascending: false }).limit(50)),
        puede("costos") ? q(db.from("piezas_costos").select("*").eq("pieza_id", id).maybeSingle()) : undefined,
        perfil.es_admin ? q(db.from("historial").select("*").eq("registro_id", id).in("tabla", ["piezas", "piezas_costos"]).order("en", { ascending: false }).order("id", { ascending: false }).limit(50)) : null,
        q(db.from("vista_devoluciones_pieza").select("*").eq("pieza_id", id).order("fecha", { ascending: false }).limit(50)),
        puede("entradas", "costos") ? q(db.rpc("pieza_compras", { p_pieza: Number(id) })) : null,
        q(db.from("almacenes").select("*").order("principal", { ascending: false }).order("nombre")),
        q(db.from("vista_existencias").select("*").eq("pieza_id", id)),
        q(db.from("vista_traslado_lineas").select("id, traslado_id, cantidad, pedida").eq("pieza_id", id)),
        q(db.rpc("pieza_historial_anterior", { p_pieza: Number(id) })).catch(() => []),
      ]);
      const ids = [...new Set(trLineas.map((l) => l.traslado_id))];
      const traslados = ids.length ? await q(db.from("vista_traslados").select("*").in("id", ids)) : [];
      setD({ pieza, retenciones, ventas, movimientos, costo, historial, devoluciones, compras, almacenes, existencias, trLineas, traslados, anterior });
    } catch (e) {
      setError(e.message);
    }
  }, [id, perfil]);

  useEffect(() => { cargar(); }, [cargar]);

  if (error) return <MensajeError>{error}</MensajeError>;
  if (!d || !catalogo) return <Cargando />;
  if (!d.pieza) return <Vacio titulo={`${articulo.singular} no encontrada`}>Vuelva al inventario y búsquela otra vez.</Vacio>;

  const p = d.pieza;
  const marca = catalogo.marca(p.marca_id)?.nombre;
  const modelo = catalogo.modelo(p.modelo_id);
  const disponible = p.existencia - p.retenido;
  const puedeEditar = puede("editar_piezas", "editar_ubicacion", "editar_precios");

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => history.back()}>
        <Icono nombre="volver" />Volver al inventario
      </button>

      <div className="grid gap-4 lg:grid-cols-[1fr_20rem]">
        {/* Datos */}
        <section className="tarjeta p-5">
          <div className="flex flex-wrap items-start gap-5">
            <div className="grid size-28 shrink-0 place-items-center rounded-md border border-dashed border-zinc-300 bg-zinc-50 text-zinc-400">
              {p.foto_path ? <img src={p.foto_path} alt="" className="size-full rounded-md object-cover" /> : <Icono nombre="foto" className="size-8" />}
            </div>
            <div className="min-w-0 flex-1">
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-mono text-lg font-semibold">{p.referencia}</span>
                {ver("calidad") && p.calidad && <Insignia tono="contorno">{nombreCalidad(p.calidad)}</Insignia>}
                {!p.activa && <Insignia tono="oscuro">Inactiva</Insignia>}
              </div>
              <h1 className="mt-1 text-2xl font-semibold tracking-tight">{p.nombre}</h1>
              <div className="mt-1 text-suave">
                {[ver("marca") && marca, ver("modelo") && modelo?.nombre, ver("anio") && anios(p.anio_desde, p.anio_hasta)].filter(Boolean).join(" · ")}
              </div>
              {ver("modelo") && modelo?.incluye.length > 0 && (
                <div className="mt-1 text-sm text-suave">
                  Sirve para: {modelo.incluye.map((i) => catalogo.modelo(i)?.nombre).join(", ")}
                </div>
              )}
            </div>
            <div className="flex flex-wrap gap-2">
              <button className="btn-secundario" onClick={() => setEtiqueta(true)}><Icono nombre="etiqueta" />Imprimir etiqueta</button>
              {puedeEditar && <button className="btn-secundario" onClick={() => setEditar(true)}><Icono nombre="lapiz" />Editar</button>}
            </div>
          </div>

          <dl className="mt-5 grid grid-cols-2 gap-x-6 gap-y-4 border-t border-borde pt-5 text-sm sm:grid-cols-4">
            {ver("ubicacion") && <Dato t={campo("ubicacion").nombre}><span className="inline-flex items-center gap-1 text-base font-semibold"><Icono nombre="ubicacion" className="size-4 text-suave" />{p.ubicacion ?? "Sin ubicación"}</span></Dato>}
            {preciosItbis(p.precio, opciones) && p.precio > 0 ? <>
              <Dato t="Precio sin ITBIS"><span className="text-base font-semibold tabular-nums">{rd(preciosItbis(p.precio, opciones).sin)}</span></Dato>
              <Dato t={`Con ITBIS (${preciosItbis(p.precio, opciones).tasa} %)`}><span className="text-base font-semibold tabular-nums">{rd(preciosItbis(p.precio, opciones).con)}</span></Dato>
            </> : <Dato t="Precio"><span className="text-base font-semibold tabular-nums">{p.precio > 0 ? rd(p.precio) : "Sin precio"}</span></Dato>}
            {ver("codigo_alterno") && <Dato t={campo("codigo_alterno").nombre}><span className="font-mono">{p.codigo_alterno ?? "—"}</span></Dato>}
            {ver("codigo_corto") && <Dato t={campo("codigo_corto").nombre}><span className="font-mono">{p.codigo_corto ?? "—"}</span></Dato>}
            <Dato t="Stock mínimo">{p.stock_minimo}</Dato>
            {p.notas && <Dato t="Notas" className="col-span-2 sm:col-span-4">{p.notas}</Dato>}
          </dl>
        </section>

        {/* Cantidades */}
        <section className="tarjeta p-5">
          <h2 className="rotulo mb-3">Cantidades</h2>
          <div className="grid grid-cols-3 gap-2 text-center">
            <Cifra t="Existencia" n={p.existencia} />
            <Cifra t="Retenido" n={p.retenido} />
            <Cifra t="Disponible" n={disponible} fuerte tono={disponible <= 0 ? "text-zinc-400" : disponible <= p.stock_minimo ? "text-aviso" : "text-ok"} />
          </div>
          <p className="mt-3 text-xs text-suave">Disponible = existencia − retenido en conduces y pedidos sin facturar.</p>
          {d.almacenes.length > 1 && <PorAlmacenFicha pieza={p} almacenes={d.almacenes} existencias={d.existencias} onCambio={cargar} />}
          {d.costo !== undefined && (
            <div className="mt-4 border-t border-borde pt-4">
              <div className="mb-2 flex items-center justify-between">
                <h2 className="rotulo flex items-center gap-1.5"><Icono nombre="candado" className="size-3.5" />Costo y margen</h2>
                <button className="btn-fantasma -mr-2 py-1 text-xs" onClick={() => setCostear(true)}>Cambiar</button>
              </div>
              <dl className="grid grid-cols-2 gap-2 text-sm">
                <Dato t="Costo">{rd(d.costo?.costo)}</Dato>
                <Dato t="Margen">{pct(d.costo?.margen)}</Dato>
              </dl>
            </div>
          )}
        </section>
      </div>

      <div className="mt-4 grid gap-4 lg:grid-cols-2">
        <Tabla titulo="Retenida en conduces" vacio="No está retenida en ningún conduce."
          columnas={["Conduce", "Cliente", "Fecha", "Cant."]} filas={d.retenciones}
          fila={(r) => [<span className="font-mono">{numeroDoc("C", r.conduce_numero)}</span>,
                        <>{r.cliente_nombre}<div className="text-xs text-suave">Registró {r.creado_nombre} · {r.estado === "preparado" ? "Ya buscado" : "Por buscar"}</div></>,
                        fecha(r.creado_en), <b className="tabular-nums">{r.cantidad}</b>]} />
        <Tabla titulo="Ventas" vacio="Todavía no se ha vendido."
          columnas={["Factura", "Cliente", "Fecha", "Cant.", "Precio"]} filas={d.ventas}
          fila={(v) => [<span className={`font-mono ${v.anulada ? "line-through text-suave" : ""}`}>{numeroDoc("F", v.factura_numero)}</span>,
                        <>{v.cliente_nombre}{v.anulada && <div className="text-xs text-error">Anulada</div>}</>,
                        fecha(v.fecha), <span className="tabular-nums">{v.cantidad}</span>, <span className="tabular-nums">{rd(v.precio)}</span>]} />
      </div>

      {d.compras && (
        <div className="mt-4">
          <Tabla titulo={`Compras${resumenCompras(d.compras)}`} vacio="No está en compras ni se ha comprado."
            columnas={["Dónde", "Documento", "Fecha", "Proveedor", "Cant.", "Costo"]} filas={d.compras}
            fila={(c) => [<Insignia tono={ETAPAS[c.etapa].tono}>{ETAPAS[c.etapa].texto}</Insignia>,
                          <Enlace a={ETAPAS[c.etapa].ruta(c.documento_id)} className="whitespace-nowrap font-mono underline underline-offset-4">{numeroDoc(ETAPAS[c.etapa].pre, c.numero)}</Enlace>,
                          <>{fecha(c.fecha)}{c.llegada && <div className="text-xs text-suave">Llega {c.llegada.split("-").reverse().join("/")}</div>}</>,
                          c.proveedor ?? <span className="text-suave">—</span>, <b className="tabular-nums">{c.cantidad}</b>,
                          <span className="whitespace-nowrap tabular-nums">{c.costo == null ? "—" : c.moneda === "USD" ? `US$ ${Number(c.costo).toLocaleString("es-DO", { minimumFractionDigits: 2 })}` : rd(c.costo)}</span>]} />
        </div>
      )}

      <div className="mt-4">
        <Tabla titulo={`Devoluciones${d.devoluciones.length ? ` · ${d.devoluciones.filter((x) => !x.anulada).reduce((s, x) => s + x.cantidad, 0)} unidad(es)` : ""}`} vacio="Nadie la ha devuelto."
          columnas={["Devolución", "Fecha", "Cliente", "Cant.", "Por qué la devolvieron", "Inventario"]} filas={d.devoluciones}
          fila={(x) => [<Enlace a={`/ventas/devoluciones/${x.devolucion_id}`} className={`font-mono underline underline-offset-4 ${x.anulada ? "line-through text-suave" : ""}`}>{numeroDoc("D", x.numero)}</Enlace>,
                        fecha(x.fecha), <>{x.cliente_nombre}<div className="font-mono text-xs text-suave">{numeroDoc("F", x.factura_numero)}</div></>,
                        <span className="tabular-nums">{x.cantidad}</span>,
                        <><b className="font-medium">{MOTIVOS_DEVOLUCION[x.motivo]}</b><div className="text-xs text-suave">{x.detalle}</div>{x.anulada && <div className="text-xs text-error">Anulada</div>}</>,
                        x.reingresa ? "Volvió" : <span className="text-aviso">Dañada</span>]} />
      </div>

      <div className="mt-4">
        <Tabla titulo="Tarjetero (kardex) de este sistema" vacio="Sin movimientos."
          columnas={["Fecha", "Movimiento", "Existencia", "Retenido", "Quién", "Detalle"]} filas={d.movimientos}
          fila={(m) => [fecha(m.fecha), <>{TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo}{d.almacenes.length > 1 && <div className="text-xs text-suave">{nombreCorto(d.almacenes.find((a) => a.id === m.almacen_id)?.nombre)}</div>}</>,
                        <Cambio d={m.d_existencia} queda={m.existencia_despues} />, <Cambio d={m.d_retenido} queda={m.retenido_despues} />,
                        catalogo.usuario(m.usuario), <span className="text-suave">{m.motivo ?? ""}</span>]} />
      </div>

      <div className="mt-4"><TransferenciasPieza lineas={d.trLineas} traslados={d.traslados} /></div>

      {d.anterior.length > 0 && <div className="mt-4"><HistorialExpherto filas={d.anterior} verCostos={puede("costos")} /></div>}

      {d.historial && (
        <div className="mt-4">
          <Tabla titulo="Historial de cambios" vacio="Sin cambios."
            columnas={["Fecha", "Quién", "Qué cambió"]} filas={d.historial}
            fila={(h) => [fecha(h.en), catalogo.usuario(h.usuario),
                          h.accion === "crear" ? (h.tabla === "piezas" ? "Creó la pieza" : "Puso costo y margen")
                            : Object.entries(h.cambios ?? {}).map(([k, [a, b]]) => (
                                <div key={k}><span className="text-suave">{ETIQUETAS[k] ?? k}:</span> {valor(k, a)} → <b>{valor(k, b)}</b></div>))]} />
        </div>
      )}

      {editar && <FormPieza pieza={p} onCerrar={() => setEditar(false)} onGuardado={cargar} />}
      {etiqueta && <VentanaEtiqueta pieza={p} marca={marca} modelo={modelo?.nombre} onCerrar={() => setEtiqueta(false)} />}
      {costear && <CostoMargen pieza={p} costo={d.costo} onCerrar={() => setCostear(false)} onGuardado={cargar} />}
    </>
  );
}

// Recorrido de la pieza en compras (pieza_compras).
const ETAPAS = {
  cotizar: { texto: "A cotizar", tono: "gris", pre: "C", ruta: (id) => `/compras/cotizaciones/${id}` },
  backorder: { texto: "BackOrder", tono: "aviso", pre: "BO", ruta: (id) => `/compras/backorders/${id}` },
  en_camino: { texto: "En camino", tono: "oscuro", pre: "OC", ruta: (id) => `/compras/${id}` },
  recibida: { texto: "Comprada", tono: "ok", pre: "OC", ruta: (id) => `/compras/${id}` },
};
function resumenCompras(cs) {
  const suma = (e) => cs.filter((c) => c.etapa === e).reduce((s, c) => s + c.cantidad, 0);
  const partes = [["cotizar", "a cotizar"], ["backorder", "en backorder"], ["en_camino", "en camino"]]
    .map(([e, t]) => suma(e) && `${suma(e)} ${t}`).filter(Boolean);
  return partes.length ? ` · ${partes.join(" · ")}` : "";
}

const ETIQUETAS = { nombre: "Descripción", referencia: "Referencia", codigo_alterno: "Código alterno", codigo_corto: "Código corto", marca_id: "Marca",
  modelo_id: "Modelo", anio_desde: "Año desde", anio_hasta: "Año hasta", calidad: "Calidad", ubicacion: "Ubicación",
  precio: "Precio", stock_minimo: "Stock mínimo", notas: "Notas", activa: "Activa", costo: "Costo", margen: "Margen" };
const valor = (k, v) => (v == null ? "—" : k === "precio" || k === "costo" ? rd(v) : k === "margen" ? pct(v) : k === "calidad" ? nombreCalidad(v) : String(v));

function Dato({ t, children, className = "" }) {
  return <div className={className}><dt className="rotulo mb-0.5">{t}</dt><dd>{children}</dd></div>;
}
function Cifra({ t, n, fuerte, tono = "" }) {
  return (
    <div className={`rounded-md py-3 ${fuerte ? "bg-zinc-50" : ""}`}>
      <div className={`text-2xl font-semibold tabular-nums ${tono}`}>{n}</div>
      <div className="text-xs text-suave">{t}</div>
    </div>
  );
}
function Cambio({ d, queda }) {
  if (!d) return <span className="text-suave tabular-nums">{queda}</span>;
  return <span className="tabular-nums"><b className={d > 0 ? "text-ok" : "text-error"}>{d > 0 ? `+${d}` : d}</b> <span className="text-suave">→ {queda}</span></span>;
}
function Tabla({ titulo, columnas, filas, fila, vacio }) {
  return (
    <section className="tarjeta overflow-hidden">
      <h2 className="border-b border-borde px-4 py-3 font-medium">{titulo}</h2>
      {filas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">{vacio}</p> : (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="bg-zinc-50 text-left">{columnas.map((c) => <th key={c} className="rotulo whitespace-nowrap px-4 py-2">{c}</th>)}</tr></thead>
            <tbody>
              {filas.map((f, i) => (
                <tr key={i} className="border-t border-borde align-top">{fila(f).map((c, j) => <td key={j} className="px-4 py-2">{c}</td>)}</tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

/** Costo y margen: el sistema calcula el precio (sobre el costo o sobre el precio, según la empresa). */
function CostoMargen({ pieza, costo, onCerrar, onGuardado }) {
  const { empresa, puede } = useSesion();
  const [c, setC] = useState(costo?.costo != null ? String(costo.costo) : "");
  const [m, setM] = useState(costo?.margen != null ? String(costo.margen) : "");
  const [aplicar, setAplicar] = useState(true);
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);

  const nc = Number(c), nm = Number(m);
  const valido = c !== "" && m !== "" && nc >= 0 && nm >= 0 && (empresa.margen_modo !== "precio" || nm < 100);
  const sugerido = valido ? Math.round((empresa.margen_modo === "precio" ? nc / (1 - nm / 100) : nc * (1 + nm / 100)) * 100) / 100 : null;
  const puedePrecio = puede("editar_precios");

  async function guardar(e) {
    e.preventDefault();
    if (!valido) return setError("Revise el costo y el margen.");
    setGuardando(true); setError("");
    try {
      if (costo) await q(db.from("piezas_costos").update({ costo: nc, margen: nm }).eq("pieza_id", pieza.id));
      else await q(db.from("piezas_costos").insert({ pieza_id: pieza.id, costo: nc, margen: nm }));
      if (aplicar && puedePrecio && sugerido !== pieza.precio) await q(db.from("piezas").update({ precio: sugerido }).eq("id", pieza.id));
      onGuardado(); onCerrar();
    } catch (err) {
      setError(err.message);
    } finally {
      setGuardando(false);
    }
  }

  return (
    <Ventana titulo="Costo y margen" onCerrar={onCerrar} ancho="max-w-md">
      <form onSubmit={guardar} className="space-y-4">
        <div className="grid grid-cols-2 gap-4">
          <Campo etiqueta="Costo (RD$)"><input className="campo tabular-nums" value={c} onChange={(e) => setC(e.target.value)} inputMode="decimal" autoFocus /></Campo>
          <Campo etiqueta="Margen (%)"><input className="campo tabular-nums" value={m} onChange={(e) => setM(e.target.value)} inputMode="decimal" /></Campo>
        </div>
        <div className="rounded-md bg-zinc-50 p-3 text-sm">
          <div className="flex justify-between"><span className="text-suave">Precio que calcula el sistema</span><b className="tabular-nums">{rd(sugerido)}</b></div>
          <div className="flex justify-between"><span className="text-suave">Precio actual</span><span className="tabular-nums">{rd(pieza.precio)}</span></div>
          <div className="mt-1 text-xs text-suave">Margen {empresa.margen_modo === "precio" ? "sobre el precio de venta" : "sobre el costo"}.</div>
        </div>
        {puedePrecio && (
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" className="size-4 accent-zinc-900" checked={aplicar} onChange={(e) => setAplicar(e.target.checked)} />
            Usar el precio calculado como precio de venta
          </label>
        )}
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={guardando}>{guardando ? "Guardando…" : "Guardar"}</button>
        </div>
      </form>
    </Ventana>
  );
}
