import { Fragment, useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { anios, numeroDoc, preciosItbis, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, Disponible, MensajeError, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { CAMPOS_FILTRO as CAMPOS, PanelFiltros, filtrosRpc } from "./filtros";
import { PorAlmacen, nombreCorto, useAlmacenes } from "./almacenes";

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
  // Cliente (como en Expherto): su descuento fijo da el precio que pagaría. El % se puede cambiar a mano.
  const [cliente, setCliente] = useState({ id: null, nombre: "", descuento: "" });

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
        <PanelFiltros f={f} setF={setF} autoFocus extra={<ClienteDescuento valor={cliente} onCambio={setCliente} />} />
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
      {!res ? <Cargando /> : <Resultados filas={res} admin={admin ? lista : null} onCotizar={setCotizar} verCompras={puedeCotizar} descuento={Number(cliente.descuento) || 0} />}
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

// Precio en la tabla: solo el número (como Expherto), para que las columnas entren y cuadren.
const num = (n) => Number(n).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 });

// Ubicación corta: sin la palabra «tramo» (A-17, no «Tramo A-17»).
const ubiCorta = (u) => (u ? u.replace(/\btramos?\b[\s:.-]*/gi, "").trim() || u : "—");

/** Cuánto de la pieza va por compras (a cotizar, backorder, en camino). */
function EnCompras({ p }) {
  const partes = [[p.a_cotizar, "cotizar", "text-suave"], [p.en_backorder, "BO", "text-aviso"], [p.en_camino, "camino", "text-sky-700"]]
    .filter(([n]) => n > 0);
  if (!partes.length) return null;
  return <div className="mt-0.5 whitespace-nowrap text-xs">{partes.map(([n, t, c], i) => <span key={t} className={c}>{i > 0 && " · "}{t} {n}</span>)}</div>;
}

function Resultados({ filas, admin, onCotizar, verCompras, descuento = 0 }) {
  const { campo, articulo, opciones } = useSesion();
  const almacenes = useAlmacenes() ?? [];
  const [sel, setSel] = useState(0);
  const tabla = useRef(null);
  useEffect(() => { setSel(0); }, [filas]);
  useEffect(() => { tabla.current?.querySelector(`[data-fila="${sel}"]`)?.scrollIntoView({ block: "nearest" }); }, [sel]);

  const conItbis = !!preciosItbis(1, opciones);
  const ver = (k) => campo(k).activo;
  const principal = almacenes.find((a) => a.principal);
  const otros = almacenes.filter((a) => !a.principal);
  const verCompra = verCompras && filas.some((p) => p.a_cotizar > 0 || p.en_backorder > 0 || p.en_camino > 0);
  const marcaModelo = (p) => [ver("marca") && p.marca, ver("modelo") && p.modelo].filter(Boolean).join(" · ");
  const enAlm = (p, id) => (p.almacenes ?? []).find((a) => a.id === id);
  const abrir = (p) => ir(`/inventario/pieza/${p.id}`);
  const neto = (v) => v * (1 - descuento / 100);

  function teclas(e) {
    if (e.key === "ArrowDown") { e.preventDefault(); setSel((i) => Math.min(i + 1, filas.length - 1)); }
    else if (e.key === "ArrowUp") { e.preventDefault(); setSel((i) => Math.max(i - 1, 0)); }
    else if (e.key === "Enter" && filas[sel]) { e.preventDefault(); abrir(filas[sel]); }
  }

  if (filas.length === 0) {
    return <div className="tarjeta"><Vacio icono="buscar" titulo={`No hay ${articulo.plural.toLowerCase()} con esos filtros`}>Pruebe quitando algún filtro o revise la referencia.</Vacio></div>;
  }
  const th = "rotulo whitespace-nowrap px-1.5 py-1.5";
  return (
    <section className="tarjeta overflow-hidden">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-borde px-4 py-2 text-sm text-suave">
        <span>{filas.length === 300 ? `Primeras 300 ${articulo.plural.toLowerCase()}: afine la búsqueda`
          : `${filas.length} ${(filas.length === 1 ? articulo.singular : articulo.plural).toLowerCase()}`}</span>
        <span className="hidden text-xs md:inline">↑ ↓ para moverse · Enter o doble clic abre la ficha</span>
      </div>

      {/* Pantalla ancha: tabla como la de Expherto, una línea por pieza */}
      <div ref={tabla} className="hidden max-h-[70vh] overflow-auto outline-none md:block" tabIndex={0} onKeyDown={teclas}>
      <table className="w-full text-xs">
        <thead className="sticky top-0 z-10">
          <tr className="border-b border-borde bg-zinc-100 text-left">
            <th className={th}>Referencia</th>
            {ver("codigo_alterno") && <th className={th}>Alterno</th>}
            {ver("codigo_corto") && <th className={th}>Código</th>}
            <th className={th}>Nombre</th>
            {ver("marca") && <th className={th}>{campo("marca").nombre}</th>}
            {ver("modelo") && <th className={th}>{campo("modelo").nombre}</th>}
            {ver("anio") && <th className={th}>{campo("anio").nombre}</th>}
            {ver("ubicacion") && <th className={th}>Ubic.</th>}
            {otros.map((a) => <Fragment key={a.id}>
              <th className={`${th} text-right`}>{nombreCorto(a.nombre)}</th>
              {ver("ubicacion") && <th className={th}>Ubic.</th>}
            </Fragment>)}
            {otros.length > 0 && <th className={`${th} text-right`}>Princ.</th>}
            <th className={`${th} text-right`}>Exist.</th>
            {verCompra && <th className={th}>Compras</th>}
            <th className={`${th} text-right`}>Precio</th>
            {conItbis && <th className={`${th} text-right`}>Con ITBIS</th>}
            {descuento > 0 && <th className={`${th} text-right`}>Cliente −{descuento}%</th>}
            {admin && <th className={`${th} text-right`}>Cotizar</th>}
          </tr>
        </thead>
        <tbody>
          {filas.map((p, i) => {
            const activa = i === sel;
            const pr = principal ? enAlm(p, principal.id) : null;
            const precios = p.precio > 0 ? (preciosItbis(p.precio, opciones) ?? { sin: Number(p.precio), con: Number(p.precio) }) : null;
            const td = "whitespace-nowrap px-1.5 py-1";
            return (
              <tr key={p.id} data-fila={i} onClick={() => setSel(i)} onDoubleClick={() => abrir(p)}
                className={`cursor-default border-b border-borde last:border-0 ${activa ? "bg-zinc-900 text-white" : "hover:bg-zinc-50"}`}>
                <td className={`${td} font-mono font-medium`}>
                  <Enlace a={`/inventario/pieza/${p.id}`} className={`underline underline-offset-2 ${activa ? "decoration-zinc-500" : "decoration-zinc-300 hover:decoration-zinc-900"}`}>{p.referencia}</Enlace>
                </td>
                {ver("codigo_alterno") && <td className={`${td} font-mono`}>{p.codigo_alterno ?? ""}</td>}
                {ver("codigo_corto") && <td className={`${td} font-mono`}>{p.codigo_corto ?? ""}</td>}
                <td className={`${td} max-w-52 truncate`} title={p.nombre}>{p.nombre}</td>
                {ver("marca") && <td className={td} title={p.marca ?? ""}>{p.marca_codigo || p.marca || ""}</td>}
                {ver("modelo") && <td className={`${td} max-w-28 truncate`} title={p.modelo ?? ""}>{p.modelo ?? ""}</td>}
                {ver("anio") && <td className={`${td} tabular-nums`}>{p.anio_desde != null ? anios(p.anio_desde, p.anio_hasta) : ""}</td>}
                {ver("ubicacion") && <td className={`${td} font-medium`}>{ubiCorta(pr?.ubicacion ?? p.ubicacion)}</td>}
                {otros.map((a) => {
                  const x = enAlm(p, a.id);
                  return <Fragment key={a.id}>
                    <td className={`${td} text-right tabular-nums`}><Cant x={x} activa={activa} /></td>
                    {ver("ubicacion") && <td className={`${td} font-medium`}>{x?.ubicacion ? ubiCorta(x.ubicacion) : ""}</td>}
                  </Fragment>;
                })}
                {otros.length > 0 && <td className={`${td} text-right tabular-nums`}><Cant x={pr} activa={activa} /></td>}
                <td className={`${td} text-right font-semibold tabular-nums`}>
                  <Cant x={{ existencia: p.existencia, disponible: p.disponible }} activa={activa} />
                </td>
                {verCompra && <td className={td}><EnCompras p={p} /></td>}
                <td className={`${td} text-right tabular-nums`}>{precios ? num(precios.sin) : <span className={activa ? "" : "text-suave"}>—</span>}</td>
                {conItbis && <td className={`${td} text-right font-medium tabular-nums`}>{precios ? num(precios.con) : ""}</td>}
                {descuento > 0 && <td className={`${td} text-right font-semibold tabular-nums`}>{precios ? num(neto(conItbis ? precios.con : precios.sin)) : ""}</td>}
                {admin && <td className={`${td} text-right`}><BotonCotizar p={p} admin={admin} onCotizar={onCotizar} /></td>}
              </tr>
            );
          })}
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

/** Existencia en la tabla; si hay apartado, al lado lo que queda libre. */
function Cant({ x, activa }) {
  if (!x || !x.existencia) return <span className={activa ? "text-zinc-400" : "text-zinc-300"}>0</span>;
  const apartado = x.existencia - (x.disponible ?? x.existencia);
  return (
    <span title={apartado > 0 ? `${apartado} apartada${apartado === 1 ? "" : "s"}; libre ${x.disponible}` : undefined}>
      {x.existencia}{apartado > 0 && <span className={`ml-1 text-[10px] ${activa ? "text-amber-300" : "text-aviso"}`}>({x.disponible})</span>}
    </span>
  );
}

/** Cliente y % como en Expherto: al elegir el cliente toma su descuento fijo (se puede cambiar el %). */
function ClienteDescuento({ valor, onCambio }) {
  const [texto, setTexto] = useState(valor.nombre);
  const [lista, setLista] = useState([]);
  const [abierta, setAbierta] = useState(false);
  useEffect(() => {
    if (!abierta || texto.trim().length < 2) { setLista([]); return; }
    const t = setTimeout(async () => {
      try { setLista(await q(db.rpc("clientes_buscar", { p_texto: texto, p_limite: 8 }))); } catch { setLista([]); }
    }, 200);
    return () => clearTimeout(t);
  }, [texto, abierta]);
  const elegir = (c) => {
    setTexto(c.nombre); setAbierta(false);
    onCambio({ id: c.id, nombre: c.nombre, descuento: c.descuento ? String(Number(c.descuento)) : "" });
  };
  return (
    <div className="flex items-end gap-2">
      <label className="relative block flex-1">
        <span className="mb-1 block text-xs font-medium text-suave">Cliente (precio con su descuento)</span>
        <input className="campo" value={texto} placeholder="Nombre, código o RNC"
          onChange={(e) => { setTexto(e.target.value); setAbierta(true); if (!e.target.value) onCambio({ id: null, nombre: "", descuento: "" }); }}
          onBlur={() => setTimeout(() => setAbierta(false), 150)} />
        {abierta && lista.length > 0 && (
          <ul className="absolute z-20 mt-1 max-h-64 w-full overflow-auto rounded-md border border-borde bg-white text-sm shadow-lg">
            {lista.map((c) => (
              <li key={c.id}>
                <button type="button" className="flex w-full justify-between gap-3 px-3 py-1.5 text-left hover:bg-zinc-50" onMouseDown={(e) => e.preventDefault()} onClick={() => elegir(c)}>
                  <span><span className="font-mono text-xs text-suave">{c.codigo}</span> {c.nombre}</span>
                  {Number(c.descuento) > 0 && <span className="text-xs text-suave">{Number(c.descuento)}%</span>}
                </button>
              </li>
            ))}
          </ul>
        )}
      </label>
      <label className="block w-20">
        <span className="mb-1 block text-xs font-medium text-suave">%</span>
        <input className="campo text-right" inputMode="decimal" value={valor.descuento} placeholder="0"
          onChange={(e) => onCambio({ ...valor, descuento: e.target.value.replace(/[^\d.]/g, "") })} />
      </label>
    </div>
  );
}
