import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { ir } from "../lib/ruta";
import { anios, filasTotales, nombreCalidad, numeroDoc, pct, rd, totalesVenta } from "../lib/formato";
import { Cargando, Campo, MensajeError, Vacio, Ventana } from "../lib/ui";
import { useCatalogo } from "../lib/catalogo";
import { AvisosCredito, useCredito } from "../clientes/credito";
import Icono from "../lib/Icono";
import { PanelFiltros, filtrosRpc, filtrosVacios, hayFiltros } from "../inventario/filtros";
import { FormCliente, codigoCliente } from "../clientes/Clientes";
import DocumentoConduce, { plantillaDe } from "./DocumentoConduce";
import { PorAlmacen } from "../inventario/almacenes";

// Nuevo conduce: cliente de la cartera (o uno nuevo) + piezas del inventario (misma búsqueda que
// Inventario). Solo deja pedir hasta lo disponible; al crear, las piezas quedan RETENIDAS.
// Con `editar` (id): el mismo formulario edita un conduce sin facturar (permiso editar_conduces).
export default function NuevoConduce({ editar = null }) {
  const { articulo, puede, campo, empresa, perfil, opciones } = useSesion();
  const catalogo = useCatalogo();
  const [original, setOriginal] = useState(editar ? null : {});
  const ver = (k) => campo(k).activo;
  const [vista, setVista] = useState(false);
  const [cliente, setCliente] = useState(null);
  const [lineas, setLineas] = useState([]);
  const [notas, setNotas] = useState("");
  const [error, setError] = useState("");
  const [creando, setCreando] = useState(false);

  const poner = (i, v) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, cantidad: v } : l)));
  const subtotal = lineas.reduce((s, l) => s + (Number(l.cantidad) || 0) * l.precio, 0);
  const t = totalesVenta(subtotal, cliente?.descuento, opciones, cliente);
  const credito = useCredito(cliente?.id);

  // Editar: carga el conduce; lo disponible de cada pieza incluye lo que este conduce ya retiene.
  useEffect(() => {
    if (!editar || !catalogo) return;
    (async () => {
      try {
        const c = await q(db.from("vista_conduces").select("*").eq("id", editar).maybeSingle());
        if (!c) return setOriginal({ error: "El conduce no existe." });
        if (!["retenido", "preparado"].includes(c.estado)) return setOriginal({ error: `El conduce está ${c.estado}: solo se edita uno sin facturar.` });
        const [ls, cli] = await Promise.all([
          q(db.from("conduce_lineas").select("*").eq("conduce_id", editar).order("id")),
          q(db.from("clientes").select("*").eq("id", c.cliente_id).maybeSingle()),
        ]);
        const ps = ls.length ? await q(db.from("piezas").select("*").in("id", ls.map((l) => l.pieza_id))) : [];
        setCliente(cli); setNotas(c.notas ?? "");
        setLineas(ls.map((l) => {
          const p = ps.find((x) => x.id === l.pieza_id);
          return { ...p, marca: catalogo.marca(p.marca_id)?.nombre, modelo: catalogo.modelo(p.modelo_id)?.nombre,
                   disponible: p.existencia - p.retenido + l.cantidad, precio: Number(l.precio), cantidad: String(l.cantidad) };
        }));
        setOriginal(c);
      } catch (e) { setOriginal({ error: e.message }); }
    })();
  }, [editar, catalogo]);

  function agregar(p) {
    if (lineas.some((l) => l.id === p.id)) return;
    setError("");
    setLineas((ls) => [...ls, { ...p, cantidad: "1" }]);
  }

  async function crear() {
    setError("");
    if (!cliente) return setError("Elija el cliente.");
    if (credito?.cerrado) return setError(`El cliente está CERRADO: ${credito.cerrado_motivo}.`);
    if (!lineas.length) return setError(`Agregue al menos un${articulo.singular.toLowerCase().endsWith("a") ? "a" : ""} ${articulo.singular.toLowerCase()}.`);
    const mala = lineas.find((l) => !(Number(l.cantidad) > 0) || !Number.isInteger(Number(l.cantidad)) || Number(l.cantidad) > l.disponible);
    if (mala) return setError(`Revise la cantidad de ${mala.referencia}: debe ser un número entero entre 1 y ${mala.disponible}.`);
    setCreando(true);
    try {
      if (editar) {
        await q(db.rpc("conduce_editar", {
          p_conduce: editar, p_cliente: cliente.id, p_notas: notas || null,
          p_lineas: lineas.map((l) => ({ pieza_id: l.id, cantidad: Number(l.cantidad) })),
        }));
        return ir(`/conduces/${editar}?editado=1`, { reemplazar: true });
      }
      const r = await q(db.rpc("conduce_crear", {
        p_cliente: cliente.id, p_lineas: lineas.map((l) => ({ pieza_id: l.id, cantidad: Number(l.cantidad) })), p_notas: notas || null,
      }));
      ir(`/conduces/${r.id}?nuevo=1`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setCreando(false); }
  }

  if (editar ? !puede("editar_conduces") : !puede("conduces")) return <Vacio titulo={editar ? "No tiene permiso para editar conduces" : "No tiene permiso para crear conduces"} />;
  if (!editar && opciones.ordenes) {
    return (
      <Vacio icono="lista" titulo="El conduce sale de una orden (OC)">
        Cree la orden con el cliente y las piezas; si algo está en otro almacén, la orden pide la transferencia.
        <div className="mt-4"><button className="btn-primario" onClick={() => ir("/ventas/ordenes/nueva", { reemplazar: true })}><Icono nombre="mas" />Nueva orden</button></div>
      </Vacio>
    );
  }
  if (!original) return <Cargando />;
  if (original.error) return <><MensajeError>{original.error}</MensajeError><button className="btn-secundario mt-4" onClick={() => ir(`/conduces/${editar}`)}>Volver al conduce</button></>;

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir(editar ? `/conduces/${editar}` : "/conduces")}><Icono nombre="volver" />{editar ? `Conduce ${numeroDoc("C", original.numero)}` : "Conduces"}</button>
      <h1 className="mb-1 text-2xl font-semibold tracking-tight">{editar ? `Editar conduce ${numeroDoc("C", original.numero)}` : "Nuevo conduce"}</h1>
      {editar ? <p className="mb-5 text-sm text-suave">Lo que suba se retiene y lo que baje se libera al guardar. {original.estado === "preparado" && "Si cambian las piezas, vuelve a «por buscar»."} Cada cambio queda escrito.</p> : <div className="mb-5" />}

      <ElegirCliente cliente={cliente} onElegir={setCliente} />
      <div className="mt-4"><AvisosCredito k={credito} total={t.total} clienteId={cliente?.id} /></div>

      <section className="tarjeta mt-4 overflow-hidden">
        <AgregarPiezas onAgregar={agregar} enConduce={new Set(lineas.map((l) => l.id))} />
        {lineas.length === 0 ? <Vacio icono="caja" titulo={`Sin ${articulo.plural.toLowerCase()}`}>Búsquelas arriba y toque «Agregar».</Vacio> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-y border-borde bg-zinc-50 text-left">
                <th className="rotulo px-4 py-2.5">Artículo</th>
                {(ver("marca") || ver("modelo")) && <th className="rotulo px-3 py-2.5">{[ver("marca") && campo("marca").nombre, ver("modelo") && campo("modelo").nombre].filter(Boolean).join(" / ")}</th>}
                {ver("anio") && <th className="rotulo px-3 py-2.5">{campo("anio").nombre}</th>}
                {ver("calidad") && <th className="rotulo px-3 py-2.5">{campo("calidad").nombre}</th>}
                {ver("ubicacion") && <th className="rotulo px-3 py-2.5">{campo("ubicacion").nombre}</th>}
                <th className="rotulo px-3 py-2.5 text-right">Disponible</th><th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
                <th className="rotulo px-3 py-2.5 text-right">Precio</th><th className="rotulo px-3 py-2.5 text-right">Importe</th><th />
              </tr></thead>
              <tbody>
                {lineas.map((l, i) => {
                  const n = Number(l.cantidad);
                  const mal = !(n > 0) || !Number.isInteger(n) || n > l.disponible;
                  return (
                    <tr key={l.id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2">
                        <div className="font-mono font-medium">{l.referencia}{ver("codigo_alterno") && l.codigo_alterno && <span className="ml-2 font-normal text-suave">{l.codigo_alterno}</span>}</div>
                        <div>{l.nombre}</div>
                      </td>
                      {(ver("marca") || ver("modelo")) && <td className="px-3 py-2">{[ver("marca") && l.marca, ver("modelo") && l.modelo].filter(Boolean).join(" · ") || "—"}</td>}
                      {ver("anio") && <td className="px-3 py-2 tabular-nums">{anios(l.anio_desde, l.anio_hasta)}</td>}
                      {ver("calidad") && <td className="px-3 py-2">{l.calidad ? nombreCalidad(l.calidad) : "—"}</td>}
                      {ver("ubicacion") && <td className="px-3 py-2 font-medium">{l.ubicacion ?? "—"}</td>}
                      <td className="px-3 py-2 text-right tabular-nums">{l.disponible}</td>
                      <td className="px-3 py-2 text-right">
                        <input className={`campo w-20 text-right tabular-nums ${mal ? "border-red-400" : ""}`} value={l.cantidad} onChange={(e) => poner(i, e.target.value)} inputMode="numeric" />
                        {mal && <div className="mt-0.5 whitespace-nowrap text-xs text-error">{n > l.disponible ? `Solo hay ${l.disponible} disponible${l.disponible === 1 ? "" : "s"}` : "Cantidad no válida"}</div>}
                      </td>
                      <td className="num px-3 py-2">{rd(l.precio)}</td>
                      <td className="num px-3 py-2 font-medium">{rd((n || 0) * l.precio)}</td>
                      <td className="px-2 py-2"><button className="btn-fantasma py-1" aria-label="Quitar" onClick={() => setLineas((ls) => ls.filter((_, j) => j !== i))}><Icono nombre="cerrar" /></button></td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <div className="mt-4 grid gap-4 md:grid-cols-[1fr_20rem]">
        <Campo etiqueta="Notas (opcional)"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Ej.: pasa a buscarlo en la tarde" /></Campo>
        <div className="tarjeta space-y-1.5 p-4 text-sm">
          {filasTotales(t, cliente?.descuento).map((x) => (
            <div key={x.texto} className={`flex justify-between ${x.fuerte ? "border-t border-borde pt-1.5 text-base font-semibold" : x.nota ? "text-xs text-suave" : ""}`}>
              <span className={x.fuerte || x.nota ? "" : "text-suave"}>{x.texto}</span><span className="tabular-nums">{x.valor < 0 ? `− ${rd(-x.valor)}` : rd(x.valor)}</span>
            </div>
          ))}
        </div>
      </div>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex items-center justify-end gap-3">
        <span className="mr-auto flex items-center gap-1.5 text-sm text-suave"><Icono nombre="candado" className="size-4" />{editar ? "Al guardar, las diferencias se retienen o se liberan en el acto." : "Al crear el conduce, las cantidades quedan retenidas en el acto: ya no se pueden vender en otro conduce."}</span>
        <button className="btn-secundario" onClick={() => setVista(true)} disabled={!lineas.length}><Icono nombre="lista" />Vista previa</button>
        <button className="btn-primario" onClick={crear} disabled={creando || credito?.cerrado}>{creando ? "Guardando…" : editar ? "Guardar cambios" : "Crear conduce"}</button>
      </div>
      {vista && (
        <Ventana titulo="Vista previa del conduce" onCerrar={() => setVista(false)} ancho="max-w-5xl">
          <div className="overflow-x-auto rounded-md border border-borde bg-white p-6">
            <DocumentoConduce
              c={{ numero: editar ? original.numero : null, creado_en: editar ? original.creado_en : new Date().toISOString(), cliente_nombre: cliente?.nombre ?? "(sin cliente)", creado_nombre: perfil.nombre,
                   notas: notas || null, subtotal, total: t.total, descuento: cliente?.descuento ?? 0 }}
              cliente={cliente} empresa={empresa} plantilla={plantillaDe(empresa, campo)} campo={campo} articulo={articulo}
              lineas={lineas.map((l) => ({ ...l, cantidad: Number(l.cantidad) || 0 }))} />
          </div>
          <p className="mt-3 text-sm text-suave">El número del conduce se pone al crearlo. Qué columnas salen se cambia en Configuración → Plantilla del conduce.</p>
          <div className="mt-4 flex justify-end gap-2">
            <button className="btn-secundario" onClick={() => setVista(false)}>Seguir editando</button>
            <button className="btn-primario" onClick={() => { setVista(false); crear(); }} disabled={creando || credito?.cerrado}>{editar ? "Guardar cambios" : "Crear conduce"}</button>
          </div>
        </Ventana>
      )}
    </>
  );
}

export function ElegirCliente({ cliente, onElegir }) {
  const { puede } = useSesion();
  const [t, setT] = useState("");
  const [res, setRes] = useState([]);
  const [nuevo, setNuevo] = useState(false);
  const turno = useRef(0);
  useEffect(() => {
    if (!t.trim()) return setRes([]);
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      const r = await q(db.rpc("clientes_buscar", { p_texto: t, p_limite: 8 }));
      if (mio === turno.current) setRes(r);
    }, 200);
    return () => clearTimeout(h);
  }, [t]);

  if (cliente) {
    return (
      <section className="tarjeta flex flex-wrap items-center gap-4 p-4">
        <span className="grid size-10 place-items-center rounded-full bg-zinc-100 text-zinc-600"><Icono nombre="usuario" /></span>
        <div className="flex-1">
          <div className="font-semibold">{cliente.nombre} <span className="font-mono text-sm font-normal text-suave">{codigoCliente(cliente.codigo)}</span></div>
          <div className="text-sm text-suave">{[cliente.rnc_cedula, cliente.telefono, cliente.direccion].filter(Boolean).join(" · ") || "Sin más datos"}</div>
        </div>
        {Number(cliente.descuento) > 0 && <span className="rounded bg-zinc-100 px-2 py-1 text-sm">Descuento {pct(cliente.descuento)}</span>}
        <button className="btn-secundario" onClick={() => onElegir(null)}>Cambiar cliente</button>
      </section>
    );
  }
  return (
    <section className="tarjeta relative p-4">
      <div className="mb-1 text-sm font-medium">Cliente</div>
      <div className="flex gap-2">
        <div className="relative flex-1">
          <Icono nombre="buscar" className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-zinc-400" />
          <input className="campo pl-9" value={t} onChange={(e) => setT(e.target.value)} placeholder="Busque en la cartera: nombre, código, teléfono o RNC" autoFocus />
        </div>
        {puede("clientes") && <button className="btn-secundario" onClick={() => setNuevo(true)}><Icono nombre="mas" />Cliente nuevo</button>}
      </div>
      {t.trim() && (
        <ul className="mt-2 divide-y divide-borde rounded-md border border-borde">
          {res.length === 0 ? <li className="px-3 py-2 text-sm text-suave">No está en la cartera.{puede("clientes") && " Créelo con «Cliente nuevo»."}</li> : res.map((c) => (
            <li key={c.id}>
              <button className="flex w-full items-center gap-3 px-3 py-2 text-left text-sm hover:bg-zinc-50" onClick={() => onElegir(c)}>
                <span className="w-20 font-mono text-suave">{codigoCliente(c.codigo)}</span>
                <span className="flex-1 font-medium">{c.nombre}</span>
                <span className="text-suave">{c.telefono ?? ""}</span>
              </button>
            </li>
          ))}
        </ul>
      )}
      {nuevo && <FormCliente nombreInicial={t} onCerrar={() => setNuevo(false)} onGuardado={(c) => onElegir(c)} />}
    </section>
  );
}

/** Buscar y agregar piezas. En el conduce solo lo disponible; en la proforma también lo que no hay (cotizar). */
export function AgregarPiezas({ onAgregar, enConduce, cotizar = false }) {
  const { articulo, campo } = useSesion();
  // Por defecto solo lo que tiene disponible: sin existencia no se puede vender.
  const [f, setF] = useState(() => ({ ...filtrosVacios(), sin: cotizar }));
  const [res, setRes] = useState([]);
  const turno = useRef(0);
  useEffect(() => {
    if (!hayFiltros({ ...f, sin: true })) return setRes([]);
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      const r = await q(db.rpc("piezas_buscar", { ...filtrosRpc(f), p_limite: 40 }));
      if (mio === turno.current) setRes(r);
    }, 220);
    return () => clearTimeout(h);
  }, [f]);
  const ver = (k) => campo(k).activo;

  return (
    <div className="space-y-3 border-b border-borde p-4">
      <div className="text-sm font-medium">Agregar {articulo.plural.toLowerCase()}</div>
      <PanelFiltros f={f} setF={setF} />
      {hayFiltros({ ...f, sin: true }) && (res.length === 0 ? <p className="text-sm text-suave">No hay {articulo.plural.toLowerCase()} con esos filtros.</p> : (
        <>
          {res.length === 40 && <p className="text-xs text-suave">Se muestran los primeros 40: agregue otro dato para afinar.</p>}
          <div className="max-h-96 overflow-auto rounded-md border border-borde">
            <table className="w-full text-sm">
              <thead className="sticky top-0 bg-zinc-50"><tr className="text-left">
                <th className="rotulo px-3 py-2">Referencia</th><th className="rotulo px-3 py-2">Descripción</th>
                {(ver("marca") || ver("modelo")) && <th className="rotulo px-3 py-2">Marca / modelo</th>}
                {ver("anio") && <th className="rotulo px-3 py-2">{campo("anio").nombre}</th>}
                {ver("calidad") && <th className="rotulo px-3 py-2">{campo("calidad").nombre}</th>}
                {ver("ubicacion") && <th className="rotulo px-3 py-2">{campo("ubicacion").nombre}</th>}
                <th className="rotulo px-3 py-2 text-right">Disponible</th><th className="rotulo px-3 py-2 text-right">Precio</th><th />
              </tr></thead>
              <tbody>
                {res.map((p) => (
                  <tr key={p.id} className="border-t border-borde hover:bg-zinc-50">
                    <td className="px-3 py-1.5 font-mono font-medium">{p.referencia}</td>
                    <td className="px-3 py-1.5">{p.nombre}</td>
                    {(ver("marca") || ver("modelo")) && <td className="px-3 py-1.5">{[p.marca, p.modelo].filter(Boolean).join(" · ") || "—"}</td>}
                    {ver("anio") && <td className="px-3 py-1.5 tabular-nums">{anios(p.anio_desde, p.anio_hasta)}</td>}
                    {ver("calidad") && <td className="px-3 py-1.5">{p.calidad ? nombreCalidad(p.calidad) : "—"}</td>}
                    {ver("ubicacion") && <td className="px-3 py-1.5">{p.ubicacion ?? "—"}</td>}
                    <td className="px-3 py-1.5 text-right tabular-nums">{p.disponible}<PorAlmacen almacenes={p.almacenes} />{p.retenido > 0 && <div className="whitespace-nowrap text-xs text-aviso">{p.retenido} retenida{p.retenido === 1 ? "" : "s"} en otros conduces</div>}</td>
                    <td className="num px-3 py-1.5">{p.precio > 0 ? rd(p.precio) : <span className="text-suave">Sin precio</span>}</td>
                    <td className="px-3 py-1.5 text-right">
                      {enConduce.has(p.id) ? <span className="text-xs text-suave">Agregado</span>
                        : p.disponible <= 0 && !cotizar ? <span className="text-xs text-suave">{p.retenido > 0 ? "Todo retenido" : "Sin existencia"}</span>
                        : !(p.precio > 0) ? <span className="text-xs text-suave">Sin precio</span>
                        : <button className="btn-secundario px-2.5 py-1" onClick={() => onAgregar(p)}><Icono nombre="mas" />Agregar</button>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      ))}
    </div>
  );
}
