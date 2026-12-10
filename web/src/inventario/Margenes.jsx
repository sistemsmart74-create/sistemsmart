import { useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace } from "../lib/ruta";
import { fecha, pct, rd } from "../lib/formato";
import { Aviso, Cargando, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

// Márgenes y precios (0037). Cada pieza tiene un MARGEN OBJETIVO (piezas_costos.margen); el margen REAL es el
// precio de hoy contra el último costo (lo que cuesta reponerla). Si el flete o el dólar suben y el precio no,
// la pieza cae «por debajo de su margen». El precio nunca baja solo: las que podrían bajar solo se avisan.
// Solo el admin ajusta (precios_ajustar, con motivo y bitácora).

const PASO = 200;

export function Margenes() {
  const { perfil, articulo } = useSesion();
  const admin = !!perfil?.es_admin;
  const [tol, setTol] = useState("1");
  const [filas, setFilas] = useState(null);
  const [estado, setEstado] = useState("bajo");
  const [texto, setTexto] = useState("");
  const [soloExist, setSoloExist] = useState(false);
  const [limite, setLimite] = useState(PASO);
  const [sel, setSel] = useState(() => new Set());
  const [motivo, setMotivo] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const [error, setError] = useState("");
  const [hecho, setHecho] = useState(null);

  async function cargar() {
    setFilas(null); setError("");
    try { setFilas(await q(db.rpc("margenes_lista", { p_tolerancia: Number(tol) || 0 }))); }   // jsonb: sin el tope de 1,000 filas
    catch (e) { setError(e.message); setFilas([]); }
  }
  useEffect(() => { cargar(); }, [tol]);
  useEffect(() => { setSel(new Set()); setLimite(PASO); }, [estado, texto, soloExist]);

  const resumen = useMemo(() => {
    const r = { bajo: 0, falta: 0, alto: 0, sobra: 0 };
    for (const f of filas ?? []) {
      const ex = Math.max(Number(f.existencia), 0), d = Number(f.diferencia);
      if (f.estado === "bajo") { r.bajo++; r.falta += ex * d; } else { r.alto++; r.sobra += ex * -d; }
    }
    return r;
  }, [filas]);

  const lista = useMemo(() => {
    const t = texto.trim().toUpperCase();
    return (filas ?? []).filter((f) => f.estado === estado && (!soloExist || f.existencia > 0)
      && (!t || [f.referencia, f.nombre, f.marca].some((v) => (v ?? "").toUpperCase().includes(t))));
  }, [filas, estado, texto, soloExist]);

  const marcar = (id) => setSel((s) => { const n = new Set(s); n.has(id) ? n.delete(id) : n.add(id); return n; });
  const todas = lista.length > 0 && lista.every((f) => sel.has(f.pieza_id));

  async function ajustar() {
    setError(""); setHecho(null);
    if (!sel.size) return setError(`Marque ${articulo.plural.toLowerCase()} de la lista.`);
    if (!motivo.trim()) return setError("Escriba el motivo del ajuste (por ejemplo: subió el flete del contenedor).");
    const accion = estado === "bajo" ? "subir" : "bajar";
    if (!confirm(`Se va a ${accion} el precio de ${sel.size} ${sel.size === 1 ? "pieza" : "piezas"} al precio sugerido (último costo + su margen). ¿Seguir?`)) return;
    setOcupado(true);
    try {
      const r = await q(db.rpc("precios_ajustar", { p_piezas: [...sel], p_motivo: motivo.trim() }));
      setHecho(r); setSel(new Set()); setMotivo("");
      await cargar();
    } catch (e) { setError(e.message); }
    finally { setOcupado(false); }
  }

  return (
    <>
      <Titulo antetitulo="Inventario" acciones={<Enlace a="/inventario/margenes/ajustes" className="btn-secundario"><Icono nombre="lista" />Ajustes de precio</Enlace>}>
        Márgenes y precios
      </Titulo>
      <p className="-mt-2 mb-4 max-w-3xl text-sm text-suave">
        Cada pieza tiene su margen objetivo. Aquí se compara con el margen real: el precio de hoy contra el último costo
        (con flete y gastos del último contenedor). Al recibir una compra, si el costo sube el precio sube solo; si baja, el precio se queda y la pieza aparece en «Podrían bajar».
      </p>

      <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Metrica titulo="Por debajo de su margen" valor={filas ? resumen.bajo.toLocaleString("es-DO") : "…"} tono={resumen.bajo ? "text-error" : ""}
          detalle="Precio que no siguió al costo" />
        <Metrica titulo="Ganancia que falta" valor={filas ? rd(resumen.falta) : "…"} detalle="Con la existencia de hoy, si se vende al precio de hoy" />
        <Metrica titulo="Podrían bajar" valor={filas ? resumen.alto.toLocaleString("es-DO") : "…"} detalle="Margen real por encima del objetivo" />
        <Metrica titulo="Por encima del objetivo" valor={filas ? rd(resumen.sobra) : "…"} detalle="Con la existencia de hoy" />
      </div>

      {hecho && (
        <Aviso tono="ok" titulo="Precios ajustados">
          {hecho.piezas} {hecho.piezas === 1 ? "pieza" : "piezas"} con precio nuevo
          {hecho.subieron ? ` · ${hecho.subieron} subieron` : ""}{hecho.bajaron ? ` · ${hecho.bajaron} bajaron` : ""}. Quedó en la bitácora de ajustes de precio.
        </Aviso>
      )}
      <MensajeError>{error}</MensajeError>

      <Pildoras valor={estado} onCambiar={setEstado} opciones={[
        ["bajo", `Por debajo de su margen (${resumen.bajo.toLocaleString("es-DO")})`],
        ["alto", `Podrían bajar (${resumen.alto.toLocaleString("es-DO")})`],
      ]} />
      <div className="tarjeta mb-3 flex flex-wrap items-end gap-3 p-3">
        <label className="block min-w-56 flex-1">
          <span className="mb-1 block text-xs font-medium text-suave">Buscar</span>
          <input className="campo" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Referencia, nombre o marca" />
        </label>
        <label className="block">
          <span className="mb-1 block text-xs font-medium text-suave">Tolerancia (puntos de margen)</span>
          <input type="number" min="0" step="0.5" className="campo w-32 text-right tabular-nums" value={tol} onChange={(e) => setTol(e.target.value)} />
        </label>
        <label className="inline-flex items-center gap-2 pb-2 text-sm">
          <input type="checkbox" className="size-4 accent-zinc-900" checked={soloExist} onChange={(e) => setSoloExist(e.target.checked)} />
          Solo con existencia
        </label>
      </div>

      {estado === "alto" && (
        <Aviso titulo="El precio no baja solo">
          Bajó el costo (flete o dólar más baratos) o el precio se puso a mano por encima del margen. Usted decide si lo baja.
        </Aviso>
      )}

      {admin && lista.length > 0 && (
        <div className="tarjeta mb-3 flex flex-wrap items-end gap-3 p-3">
          <div className="text-sm"><b className="tabular-nums">{sel.size}</b> marcada{sel.size === 1 ? "" : "s"}</div>
          <label className="block min-w-64 flex-1">
            <span className="mb-1 block text-xs font-medium text-suave">Motivo (obligatorio)</span>
            <input className="campo" value={motivo} onChange={(e) => setMotivo(e.target.value)}
              placeholder={estado === "bajo" ? "Subió el flete del contenedor" : "Bajó el costo de importación"} />
          </label>
          <button className="btn-primario" onClick={ajustar} disabled={ocupado || !sel.size}>
            <Icono nombre={estado === "bajo" ? "subir" : "descargar"} />
            {ocupado ? "Ajustando…" : `Poner el precio sugerido${sel.size ? ` a ${sel.size}` : ""}`}
          </button>
        </div>
      )}
      {!admin && filas?.length > 0 && <p className="mb-3 text-sm text-suave">Los precios los ajusta el administrador.</p>}

      {!filas ? <Cargando /> : lista.length === 0 ? (
        <div className="tarjeta"><Vacio icono="ok" titulo={estado === "bajo" ? "Todas las piezas están en su margen" : "Ninguna pieza por encima de su margen"} /></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {admin && <th className="px-3 py-2.5"><input type="checkbox" className="size-4 accent-zinc-900" checked={todas} title="Marcar todas las de la lista"
                onChange={() => setSel(todas ? new Set() : new Set(lista.map((f) => f.pieza_id)))} /></th>}
              <th className="rotulo px-3 py-2.5">{articulo.singular}</th>
              <th className="rotulo px-3 py-2.5 text-right">Exist.</th>
              <th className="rotulo px-3 py-2.5 text-right">Último costo</th>
              <th className="rotulo px-3 py-2.5 text-right">Margen objetivo</th>
              <th className="rotulo px-3 py-2.5 text-right">Precio hoy</th>
              <th className="rotulo px-3 py-2.5 text-right">Margen real</th>
              <th className="rotulo px-3 py-2.5 text-right">Precio sugerido</th>
              <th className="rotulo px-3 py-2.5 text-right">Diferencia</th>
              <th className="rotulo px-3 py-2.5 text-right" title="Existencia × diferencia">Con la existencia</th>
            </tr></thead>
            <tbody>
              {lista.slice(0, limite).map((f) => (
                <tr key={f.pieza_id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${sel.has(f.pieza_id) ? "bg-zinc-50" : ""}`}>
                  {admin && <td className="px-3 py-2"><input type="checkbox" className="size-4 accent-zinc-900" checked={sel.has(f.pieza_id)} onChange={() => marcar(f.pieza_id)} /></td>}
                  <td className="px-3 py-2">
                    <Enlace a={`/inventario/pieza/${f.pieza_id}`} className="whitespace-nowrap font-mono font-medium underline decoration-zinc-300 underline-offset-4">{f.referencia}</Enlace>
                    <div className="text-suave">{f.nombre}{f.marca ? ` · ${f.marca}` : ""}</div>
                  </td>
                  <td className="px-3 py-2 text-right tabular-nums">{f.existencia}</td>
                  <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums">{rd(f.costo)}<div className="text-xs text-suave">{fecha(f.costo_en).split(",")[0]}</div></td>
                  <td className="px-3 py-2 text-right tabular-nums">{pct(f.margen)}</td>
                  <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums">{rd(f.precio)}</td>
                  <td className={`px-3 py-2 text-right font-medium tabular-nums ${f.estado === "bajo" ? "text-error" : "text-ok"}`}>{f.margen_real == null ? "Sin precio" : pct(f.margen_real)}</td>
                  <td className="whitespace-nowrap px-3 py-2 text-right font-semibold tabular-nums">{rd(f.precio_sugerido)}</td>
                  <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums">{Number(f.diferencia) > 0 ? "+" : ""}{rd(f.diferencia)}</td>
                  <td className="whitespace-nowrap px-3 py-2 text-right tabular-nums text-suave">{f.existencia > 0 ? rd(f.existencia * Math.abs(f.diferencia)) : "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {lista.length > limite && (
            <div className="border-t border-borde p-3 text-center text-sm">
              Se ven {limite.toLocaleString("es-DO")} de {lista.length.toLocaleString("es-DO")}.{" "}
              <button className="btn-fantasma inline-flex" onClick={() => setLimite((n) => n + PASO)}>Mostrar {PASO} más</button>
            </div>
          )}
        </section>
      )}
    </>
  );
}

/** Bitácora: cada ajuste de precios con su motivo; al abrirlo, pieza por pieza. */
export function AjustesPrecio() {
  const [filas, setFilas] = useState(null);
  const [abierto, setAbierto] = useState(null);
  const [lineas, setLineas] = useState({});
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_precios_ajustes").select("*").order("creado_en", { ascending: false }).limit(300)).then(setFilas).catch((e) => setError(e.message));
  }, []);
  async function abrir(id) {
    setAbierto(abierto === id ? null : id);
    if (lineas[id]) return;
    try {
      const ls = await q(db.from("vista_precios_ajustes_lineas").select("*").eq("ajuste_id", id).order("referencia"));
      setLineas((x) => ({ ...x, [id]: ls }));
    } catch (e) { setError(e.message); }
  }
  return (
    <>
      <Titulo antetitulo="Inventario" acciones={<Enlace a="/inventario/margenes" className="btn-secundario"><Icono nombre="grafico" />Márgenes y precios</Enlace>}>Ajustes de precio</Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="lista" titulo="Todavía no hay ajustes de precio" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Fecha", "Motivo", "Hizo"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Piezas</th><th className="rotulo px-4 py-2.5 text-right">Subieron</th><th className="rotulo px-4 py-2.5 text-right">Bajaron</th>
            </tr></thead>
            <tbody>
              {filas.map((a) => (
                <FilaAjuste key={a.id} a={a} abierto={abierto === a.id} lineas={lineas[a.id]} onAbrir={() => abrir(a.id)} />
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

function FilaAjuste({ a, abierto, lineas, onAbrir }) {
  return (
    <>
      <tr className="cursor-pointer border-b border-borde hover:bg-zinc-50" onClick={onAbrir}>
        <td className="whitespace-nowrap px-4 py-2.5"><Icono nombre={abierto ? "abajo" : "derecha"} className="mr-1 inline size-3.5" />{fecha(a.creado_en)}</td>
        <td className="max-w-md px-4 py-2.5">{a.motivo}</td>
        <td className="px-4 py-2.5">{a.creado_nombre}</td>
        <td className="px-4 py-2.5 text-right tabular-nums">{a.piezas}</td>
        <td className="px-4 py-2.5 text-right tabular-nums">{a.subieron || "—"}</td>
        <td className="px-4 py-2.5 text-right tabular-nums">{a.bajaron || "—"}</td>
      </tr>
      {abierto && (
        <tr className="border-b border-borde bg-zinc-50">
          <td colSpan={6} className="px-4 py-3">
            {!lineas ? <Cargando /> : (
              <table className="w-full text-sm">
                <thead><tr className="text-left">
                  <th className="rotulo py-1.5">Pieza</th><th className="rotulo py-1.5 text-right">Costo</th><th className="rotulo py-1.5 text-right">Margen</th>
                  <th className="rotulo py-1.5 text-right">Precio anterior</th><th className="rotulo py-1.5 text-right">Precio nuevo</th>
                </tr></thead>
                <tbody>
                  {lineas.map((l) => (
                    <tr key={l.id} className="border-t border-borde">
                      <td className="py-1.5"><Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono underline decoration-zinc-300 underline-offset-4">{l.referencia}</Enlace> <span className="text-suave">{l.nombre}</span></td>
                      <td className="py-1.5 text-right tabular-nums">{rd(l.costo)}</td>
                      <td className="py-1.5 text-right tabular-nums">{pct(l.margen)}</td>
                      <td className="py-1.5 text-right tabular-nums">{rd(l.precio_anterior)}</td>
                      <td className={`py-1.5 text-right font-medium tabular-nums ${Number(l.precio_nuevo) > Number(l.precio_anterior) ? "text-error" : "text-ok"}`}>{rd(l.precio_nuevo)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </td>
        </tr>
      )}
    </>
  );
}

/** Aviso para el inicio: piezas por debajo de su margen (solo con el permiso de costos). */
export function AvisoMargenes() {
  const { puede } = useSesion();
  const [r, setR] = useState(null);
  useEffect(() => {
    if (puede("costos")) q(db.rpc("margenes_resumen")).then(setR).catch(() => setR(null));
  }, []);
  if (!r || !(Number(r.bajo) > 0)) return null;
  return (
    <Aviso tono="aviso" titulo={`${Number(r.bajo).toLocaleString("es-DO")} piezas están por debajo de su margen`}
      acciones={<Enlace a="/inventario/margenes" className="btn-secundario">Revisar precios</Enlace>}>
      El precio no siguió al costo (flete, dólar o gastos de importación). Con la existencia de hoy se dejan de ganar {rd(r.falta)}.
      {Number(r.alto) > 0 && ` Además, ${Number(r.alto).toLocaleString("es-DO")} podrían bajar.`}
    </Aviso>
  );
}
