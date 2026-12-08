import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { anios, numeroDoc, preciosItbis, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, Disponible, MensajeError, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { CAMPOS_FILTRO as CAMPOS, PanelFiltros, filtrosRpc } from "./filtros";
import { PorAlmacen } from "./almacenes";

// Una barra por dato; las que se llenan se combinan. Los filtros quedan en la dirección
// (?nombre=…&anio=…), así "Atrás" desde la ficha vuelve a la misma búsqueda.

function leerFiltros(params) {
  const f = Object.fromEntries(CAMPOS.map((c) => [c, params.get(c) ?? ""]));
  f.con = params.get("con") !== "0";
  f.sin = params.get("sin") !== "0";
  f.compras = params.get("compras") ?? "";
  return f;
}

export default function Buscador() {
  const { articulo, puede } = useSesion();
  const { params } = useRuta();
  const [f, setF] = useState(() => leerFiltros(params));
  const [res, setRes] = useState(null);
  const [error, setError] = useState("");
  const turno = useRef(0);

  // Modo Administración (compras): botón «Cotizar» en cada pieza; queda encendido en este navegador.
  const puedeCotizar = puede("entradas");
  const [admin, setAdmin] = useState(() => puedeCotizar && localStorage.getItem("buscador_admin") === "1");
  const [lista, setLista] = useState(null);          // { numero, piezas: Map(pieza_id → cantidad) }
  const [cotizar, setCotizar] = useState(null);      // pieza elegida
  const [aviso, setAviso] = useState("");
  const cambiarAdmin = () => {
    const v = !admin;
    setAdmin(v);
    localStorage.setItem("buscador_admin", v ? "1" : "0");
  };
  async function cargarLista() {
    try {
      const c = await q(db.from("cotizaciones").select("id, numero").eq("estado", "abierta").maybeSingle());
      const ls = c ? await q(db.from("cotizacion_lineas").select("pieza_id, cantidad").eq("cotizacion_id", c.id)) : [];
      setLista({ numero: c?.numero ?? null, piezas: new Map(ls.map((l) => [l.pieza_id, l.cantidad])) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { if (admin) cargarLista(); }, [admin]);

  // Buscar al escribir (pausa corta) y guardar los filtros en la dirección.
  useEffect(() => {
    const t = setTimeout(async () => {
      const sp = new URLSearchParams();
      CAMPOS.forEach((c) => f[c] && sp.set(c, f[c]));
      if (!f.con) sp.set("con", "0");
      if (!f.sin) sp.set("sin", "0");
      if (f.compras) sp.set("compras", f.compras);
      const qs = sp.toString();
      ir(`/inventario${qs ? `?${qs}` : ""}`, { reemplazar: true });

      const mio = ++turno.current;
      try {
        const filas = await q(db.rpc("piezas_buscar", { ...filtrosRpc(f), p_limite: 300, ...(f.compras ? { p_compras: f.compras } : {}) }));
        if (mio === turno.current) { setRes(filas); setError(""); }
      } catch (e) {
        if (mio === turno.current) setError(e.message);
      }
    }, 220);
    return () => clearTimeout(t);
  }, [f]);

  return (
    <>
      <Titulo antetitulo="Inventario" acciones={puedeCotizar && <>
        {admin && lista && (
          <button className="btn-secundario" onClick={() => ir("/compras/cotizar")}>
            <Icono nombre="lista" />Lista a cotizar{lista.piezas.size > 0 && ` (${lista.piezas.size})`}
          </button>
        )}
        <button className={admin ? "btn-primario" : "btn-secundario"} onClick={cambiarAdmin} aria-pressed={admin}
          title="Muestra «Cotizar» en cada pieza para mandarla a la lista de cotización">
          <Icono nombre="candado" />Administración{admin ? ": activa" : ""}
        </button>
      </>}>
        Buscar {articulo.plural.toLowerCase()}
      </Titulo>

      <section className="tarjeta mb-4 p-4" aria-label="Filtros">
        <PanelFiltros f={f} setF={setF} autoFocus />
        {puedeCotizar && (
          <div className="mt-3 flex flex-wrap items-center gap-1.5 border-t border-borde pt-3 text-sm">
            <span className="mr-1 text-xs font-medium text-suave">Compras</span>
            {[["", "Todas"], ["cotizar", "A cotizar"], ["backorder", "BackOrder"], ["en_camino", "Ordenadas · en camino"]].map(([v, t]) => (
              <button key={v} type="button" onClick={() => setF((x) => ({ ...x, compras: v }))}
                className={`rounded-full px-3 py-1 ${f.compras === v ? "bg-zinc-900 text-white" : "bg-superficie text-zinc-700 ring-1 ring-borde hover:bg-zinc-50"}`}>{t}</button>
            ))}
          </div>
        )}
      </section>

      <MensajeError>{error}</MensajeError>
      {aviso && <div className="mb-3"><Aviso tono="ok">{aviso}</Aviso></div>}
      {!res ? <Cargando /> : <Resultados filas={res} admin={admin ? lista : null} onCotizar={setCotizar} verCompras={puedeCotizar} />}
      {cotizar && (
        <VentanaCotizar pieza={cotizar} antes={lista?.piezas.get(cotizar.id)} onCerrar={() => setCotizar(null)}
          onListo={async (r) => {
            setCotizar(null);
            setAviso(`${cotizar.referencia}: ${r.cantidad} en la cotización ${numeroDoc("C", r.numero)}${r.antes ? ` (antes ${r.antes})` : ""}`);
            await cargarLista();
          }} />
      )}
    </>
  );
}

/** Pide la cantidad y manda la pieza a la lista «A cotizar». */
function VentanaCotizar({ pieza, antes, onCerrar, onListo }) {
  const [cantidad, setCantidad] = useState(String(antes ?? 1));
  const [notas, setNotas] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  async function enviar(e) {
    e.preventDefault();
    setError("");
    const n = Number(cantidad);
    if (!(n > 0) || !Number.isInteger(n)) return setError("Escriba una cantidad entera mayor que cero");
    setOcupado(true);
    try {
      onListo(await q(db.rpc("cotizar_agregar", { p_pieza: pieza.id, p_cantidad: n, p_notas: notas || null })));
    } catch (err) { setError(err.message); setOcupado(false); }
  }
  return (
    <Ventana titulo="Agregar a la cotización" onCerrar={onCerrar} ancho="max-w-md">
      <form onSubmit={enviar} className="space-y-4">
        <div>
          <div className="font-mono font-medium">{pieza.referencia}</div>
          <div>{pieza.nombre}</div>
          <div className="text-sm text-suave">{[pieza.marca, pieza.modelo, pieza.anio_desde != null && anios(pieza.anio_desde, pieza.anio_hasta)].filter(Boolean).join(" · ")} · disponible {pieza.disponible}</div>
        </div>
        {antes != null && <Aviso tono="aviso">Ya está en la lista con {antes}. La cantidad que escriba la reemplaza.</Aviso>}
        <MensajeError>{error}</MensajeError>
        <Campo etiqueta="Cantidad a cotizar">
          <input type="number" min="1" step="1" className="campo w-full" value={cantidad} onChange={(e) => setCantidad(e.target.value)} autoFocus onFocus={(e) => e.target.select()} />
        </Campo>
        <Campo etiqueta="Nota para el proveedor (opcional)">
          <input className="campo w-full" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Color, versión, con sensor…" />
        </Campo>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={ocupado}>{ocupado ? "Agregando…" : antes != null ? "Cambiar cantidad" : "Agregar a cotizar"}</button>
        </div>
      </form>
    </Ventana>
  );
}

function BotonCotizar({ p, admin, onCotizar }) {
  const ya = admin.piezas.get(p.id);
  return (
    <button type="button" className="btn-secundario whitespace-nowrap py-1 text-xs"
      onClick={(e) => { e.preventDefault(); e.stopPropagation(); onCotizar(p); }}
      title={ya ? "Ya está en la lista: cambiar la cantidad" : "Mandar a la lista de cotización"}>
      {ya ? <><Icono nombre="ok" className="size-3.5" />En lista · {ya}</> : <><Icono nombre="mas" className="size-3.5" />Cotizar</>}
    </button>
  );
}

// Ubicación corta: sin la palabra «tramo» (A-17, no «Tramo A-17»).
const ubiCorta = (u) => (u ? u.replace(/\btramos?\b[\s:.-]*/gi, "").trim() || u : "—");

/** Cuánto de la pieza va por compras (a cotizar, backorder, en camino). */
function EnCompras({ p }) {
  const partes = [[p.a_cotizar, "cotizar", "text-suave"], [p.en_backorder, "BO", "text-aviso"], [p.en_camino, "camino", "text-sky-700"]]
    .filter(([n]) => n > 0);
  if (!partes.length) return null;
  return <div className="mt-0.5 whitespace-nowrap text-xs">{partes.map(([n, t, c], i) => <span key={t} className={c}>{i > 0 && " · "}{t} {n}</span>)}</div>;
}

function Resultados({ filas, admin, onCotizar, verCompras }) {
  const { campo, articulo, opciones } = useSesion();
  const conItbis = !!preciosItbis(1, opciones);
  const ver = (k) => campo(k).activo;
  const columnas = [
    ["ref", "Referencia", true],
    ["desc", "Descripción", true],
    ["mm", [ver("marca") && campo("marca").nombre, ver("modelo") && campo("modelo").nombre].filter(Boolean).join(" / "), ver("marca") || ver("modelo")],
    ["anio", campo("anio").nombre, ver("anio")],
    ["ubic", "Ubi.", ver("ubicacion")],
  ].filter((c) => c[2]);
  const marcaModelo = (p) => [ver("marca") && p.marca, ver("modelo") && p.modelo].filter(Boolean).join(" · ");
  if (filas.length === 0) {
    return <div className="tarjeta"><Vacio icono="buscar" titulo={`No hay ${articulo.plural.toLowerCase()} con esos filtros`}>Pruebe quitando algún filtro o revise la referencia.</Vacio></div>;
  }
  return (
    <section className="tarjeta overflow-hidden">
      <div className="border-b border-borde px-4 py-2.5 text-sm text-suave">
        {filas.length === 300 ? `Primeras 300 ${articulo.plural.toLowerCase()}: afine la búsqueda`
          : `${filas.length} ${(filas.length === 1 ? articulo.singular : articulo.plural).toLowerCase()}`}
      </div>

      {/* Pantalla ancha: tabla */}
      <div className="hidden overflow-x-auto md:block">
      <table className="w-full text-sm">
        <thead>
          <tr className="border-b border-borde bg-zinc-50 text-left">
            {columnas.map(([k, t]) => <th key={k} className="rotulo px-3 py-2">{t}</th>)}
            <th className="rotulo px-3 py-2 text-right">Disponible</th>
            {conItbis ? <>
              <th className="rotulo px-3 py-2 text-right">Sin ITBIS</th>
              <th className="rotulo px-3 py-2 text-right">Con ITBIS</th>
            </> : <th className="rotulo px-3 py-2 text-right">Precio</th>}
            {admin && <th className="rotulo px-3 py-2 text-right">Cotizar</th>}
          </tr>
        </thead>
        <tbody>
          {filas.map((p) => (
            <tr key={p.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
              <td className="px-3 py-2">
                <Enlace a={`/inventario/pieza/${p.id}`} className="whitespace-nowrap font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">
                  {p.referencia}
                </Enlace>
                {ver("codigo_alterno") && p.codigo_alterno && <div className="whitespace-nowrap font-mono text-xs text-suave">{p.codigo_alterno}</div>}
              </td>
              <td className="min-w-56 px-3 py-2">{p.nombre}</td>
              {(ver("marca") || ver("modelo")) && <td className="min-w-32 px-3 py-2">{marcaModelo(p) || "—"}</td>}
              {ver("anio") && <td className="whitespace-nowrap px-3 py-2 tabular-nums">{anios(p.anio_desde, p.anio_hasta)}</td>}
                              {ver("ubicacion") && <td className="whitespace-nowrap px-3 py-2 font-medium">{ubiCorta(p.ubicacion)}</td>}
              <td className="px-3 py-2 text-right"><Disponible n={p.disponible} /><PorAlmacen almacenes={p.almacenes} />{p.retenido > 0 && <div className="mt-0.5 whitespace-nowrap text-xs text-aviso">{p.retenido} retenida{p.retenido === 1 ? "" : "s"}</div>}{verCompras && <EnCompras p={p} />}</td>
              {conItbis ? <>
                <td className="num whitespace-nowrap px-3 py-2 text-suave">{p.precio > 0 ? rd(preciosItbis(p.precio, opciones).sin) : "—"}</td>
                <td className="num whitespace-nowrap px-3 py-2 font-medium">{p.precio > 0 ? rd(preciosItbis(p.precio, opciones).con) : <span className="text-suave">Sin precio</span>}</td>
              </> : <td className="num px-3 py-2 font-medium">{p.precio > 0 ? rd(p.precio) : <span className="text-suave">Sin precio</span>}</td>}
              {admin && <td className="px-3 py-2 text-right"><BotonCotizar p={p} admin={admin} onCotizar={onCotizar} /></td>}
            </tr>
          ))}
        </tbody>
      </table>
      </div>

      {/* Teléfono: tarjetas */}
      <ul className="divide-y divide-borde md:hidden">
        {filas.map((p) => (
          <li key={p.id}>
            <Enlace a={`/inventario/pieza/${p.id}`} className="block px-4 py-3 active:bg-zinc-50">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="font-mono text-sm font-medium">{p.referencia}</div>
                  <div>{p.nombre}</div>
                  <div className="text-sm text-suave">{[marcaModelo(p), ver("anio") && anios(p.anio_desde, p.anio_hasta)].filter(Boolean).join(" · ")}</div>
                </div>
                <div className="shrink-0 text-right">
                  <div className="font-medium tabular-nums">{p.precio > 0 ? rd(conItbis ? preciosItbis(p.precio, opciones).con : p.precio) : "Sin precio"}</div>
                  {conItbis && p.precio > 0 && <div className="text-xs text-suave tabular-nums">{rd(preciosItbis(p.precio, opciones).sin)} sin ITBIS</div>}
                  <div className="mt-1"><Disponible n={p.disponible} /></div>
                  <PorAlmacen almacenes={p.almacenes} />
                  {p.retenido > 0 && <div className="text-xs text-aviso">{p.retenido} retenida{p.retenido === 1 ? "" : "s"}</div>}
                  {verCompras && <EnCompras p={p} />}
                </div>
              </div>
              <div className="mt-1.5 flex items-center gap-2 text-sm">
                              {ver("ubicacion") && <span className="inline-flex items-center gap-1 font-medium"><Icono nombre="ubicacion" className="size-3.5 text-suave" />{ubiCorta(p.ubicacion)}</span>}
              </div>
            </Enlace>
            {admin && <div className="px-4 pb-3"><BotonCotizar p={p} admin={admin} onCotizar={onCotizar} /></div>}
          </li>
        ))}
      </ul>
    </section>
  );
}
