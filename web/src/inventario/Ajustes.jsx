import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { TIPOS_MOVIMIENTO, fecha, numeroDoc } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import ElegirPieza from "./ElegirPieza";
import { useAlmacenes } from "./almacenes";

// Ajustes de inventario: documento numerado (A-00001) con justificación obligatoria.
// Cada línea pasa por el kardex con el número del ajuste (rpc ajuste_registrar, todo o nada).
export const TIPOS_AJUSTE = {
  cruce: { nombre: "Cruce de piezas", corto: "Cruce", desc: "Sale una pieza y entra otra porque estaban cruzadas (registrada una, en el tramo otra).", icono: "cruce" },
  salida: { nombre: "Salida directa", corto: "Salida directa", desc: "Sale sin venta: dañada, pérdida, uso interno, garantía…", icono: "salir" },
  entrada: { nombre: "Entrada por ajuste", corto: "Entrada", desc: "Apareció mercancía que no estaba registrada (sobrante).", icono: "subir" },
  conteo: { nombre: "Conteo físico", corto: "Conteo", desc: "Se cuenta y la existencia queda en lo contado.", icono: "lista" },
};
const MOTIVOS = {
  cruce: ["Referencia cruzada al recibir", "Calidad equivocada al registrar", "Ubicación cruzada en el tramo"],
  salida: ["Dañada en el almacén", "Llegó dañada del suplidor", "Pérdida o robo", "Uso interno", "Garantía al cliente", "Muestra"],
  entrada: ["Sobrante en el conteo", "Devolución sin factura", "Mercancía sin registrar"],
  conteo: ["Conteo físico de fin de mes", "Conteo por tramo", "Revisión por diferencia"],
};

export function Ajustes() {
  const { puede } = useSesion();
  const [tipo, setTipo] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    setFilas(null);
    let c = db.from("vista_ajustes").select("*").order("numero", { ascending: false }).limit(300);
    if (tipo) c = c.eq("tipo", tipo);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [tipo]);

  return (
    <>
      <Titulo antetitulo="Inventario" acciones={puede("ajustar_inventario") && <button className="btn-primario" onClick={() => ir("/inventario/ajustes/nuevo")}><Icono nombre="mas" />Nuevo ajuste</button>}>Ajustes registrados</Titulo>
      <Pildoras valor={tipo} onCambiar={setTipo} opciones={[["", "Todos"], ...Object.entries(TIPOS_AJUSTE).map(([k, t]) => [k, t.corto])]} />
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="cruce" titulo="No hay ajustes registrados" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Ajuste", "Fecha", "Tipo", "Justificación"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Salen</th><th className="rotulo px-4 py-2.5 text-right">Entran</th><th className="rotulo px-4 py-2.5">Registró</th>
            </tr></thead>
            <tbody>
              {filas.map((a) => (
                <tr key={a.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/inventario/ajustes/${a.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("A", a.numero)}</Enlace></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(a.creado_en)}</td>
                  <td className="px-4 py-2.5">{TIPOS_AJUSTE[a.tipo]?.corto}</td>
                  <td className="max-w-md px-4 py-2.5">{a.motivo}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums text-error">{a.salen ? `−${a.salen}` : "—"}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums text-ok">{a.entran ? `+${a.entran}` : "—"}</td>
                  <td className="px-4 py-2.5">{a.creado_nombre}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

export function NuevoAjuste() {
  const { puede, articulo } = useSesion();
  const { params } = useRuta();
  const [tipo, setTipo] = useState(TIPOS_AJUSTE[params.get("tipo")] ? params.get("tipo") : "cruce");
  const [motivo, setMotivo] = useState("");
  const [lineas, setLineas] = useState([]);      // {pieza, valor, lado: "sale"|"entra"}
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);
  const almacenes = useAlmacenes();
  const [almacen, setAlmacen] = useState(null);   // null = principal

  if (!puede("ajustar_inventario")) return <Vacio titulo="No tiene permiso para ajustar el inventario" />;
  // Con varios almacenes, lo que se ve y se valida es lo del almacén elegido.
  const varios = (almacenes?.length ?? 0) > 1;
  const almId = almacen ?? almacenes?.[0]?.id;
  const enAlmacen = (p) => {
    if (!varios) return p;
    const a = (p.almacenes ?? []).find((x) => x.id === almId);
    return { ...p, existencia: a?.existencia ?? 0, retenido: (a?.existencia ?? 0) - (a?.disponible ?? 0) };
  };

  const cambiarTipo = (t) => { setTipo(t); setLineas([]); setError(""); ir(`/inventario/ajustes/nuevo?tipo=${t}`, { reemplazar: true }); };
  const agregar = (p0, lado) => { const p = enAlmacen(p0); setLineas((ls) => [...ls, { pieza: p, valor: tipo === "conteo" ? String(p.existencia) : "1", lado }]); };
  const poner = (i, v) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, valor: v } : l)));
  const quitar = (i) => setLineas((ls) => ls.filter((_, j) => j !== i));
  const lado = (l) => (tipo === "cruce" ? l.lado : tipo === "salida" ? "sale" : "entra");
  const n = (l) => Number(l.valor);
  const valida = (l) => Number.isInteger(n(l)) && (tipo === "conteo" ? n(l) >= l.pieza.retenido : n(l) > 0)
    && (lado(l) !== "sale" || tipo === "conteo" || n(l) <= l.pieza.existencia - l.pieza.retenido);
  const salen = lineas.filter((l) => lado(l) === "sale").reduce((s, l) => s + (n(l) || 0), 0);
  const entran = lineas.filter((l) => lado(l) === "entra").reduce((s, l) => s + (n(l) || 0), 0);

  async function registrar() {
    setError("");
    if (!lineas.length) return setError(`Agregue al menos un${articulo.singular.toLowerCase().endsWith("a") ? "a" : ""} ${articulo.singular.toLowerCase()}.`);
    const mala = lineas.find((l) => !valida(l));
    if (mala) {
      return setError(tipo === "conteo" ? `Revise lo contado de ${mala.pieza.referencia}: no puede ser menos de lo retenido (${mala.pieza.retenido}).`
        : `Revise la cantidad de ${mala.pieza.referencia}${lado(mala) === "sale" ? `: se pueden sacar hasta ${mala.pieza.existencia - mala.pieza.retenido}` : ""}.`);
    }
    if (tipo === "cruce" && (!salen || !entran)) return setError("En un cruce ponga la pieza que sale y la que entra.");
    if (tipo === "cruce" && salen !== entran) return setError(`Deben salir y entrar las mismas unidades (salen ${salen}, entran ${entran}).`);
    if (motivo.trim().length < 10) return setError("Escriba la justificación del ajuste (al menos 10 letras): queda registrada.");
    const resumen = tipo === "conteo" ? `${lineas.length} conteo(s)` : `${salen ? `salen ${salen}` : ""}${salen && entran ? " y " : ""}${entran ? `entran ${entran}` : ""}`;
    if (!confirm(`¿Registrar el ajuste (${TIPOS_AJUSTE[tipo].nombre.toLowerCase()}: ${resumen})? El inventario cambia en el acto y no se puede borrar.`)) return;
    setGuardando(true);
    try {
      const r = await q(db.rpc("ajuste_registrar", {
        p_tipo: tipo, p_motivo: motivo.trim(), p_almacen: varios ? almId : null,
        p_lineas: lineas.map((l) => tipo === "conteo" ? { pieza_id: l.pieza.id, contado: n(l) } : { pieza_id: l.pieza.id, cantidad: lado(l) === "sale" ? -n(l) : n(l) }),
      }));
      ir(`/inventario/ajustes/${r.id}?nuevo=1`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setGuardando(false); }
  }

  const ids = new Set(lineas.map((l) => l.pieza.id));
  const sinDisponible = (p0) => { const p = enAlmacen(p0); return p.existencia - p.retenido <= 0 ? "Sin disponible" : null; };

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/inventario/ajustes")}><Icono nombre="volver" />Ajustes</button>
      <h1 className="mb-5 text-2xl font-semibold tracking-tight">Nuevo ajuste de inventario</h1>
      {varios && (
        <div className="mb-4 flex flex-wrap items-center gap-2 text-sm">
          <span className="font-medium">Almacén:</span>
          {almacenes.map((a) => (
            <button key={a.id} className={a.id === almId ? "btn-primario py-1" : "btn-secundario py-1"}
                    onClick={() => { if (a.id !== almId) { setAlmacen(a.id); setLineas([]); } }}>{a.nombre}</button>
          ))}
          <span className="text-suave">Las cantidades y el ajuste son de este almacén.</span>
        </div>
      )}

      <div className="mb-4 grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
        {Object.entries(TIPOS_AJUSTE).map(([k, t]) => (
          <button key={k} onClick={() => cambiarTipo(k)} aria-pressed={tipo === k}
            className={`tarjeta p-3 text-left transition-colors ${tipo === k ? "border-zinc-900 ring-1 ring-zinc-900" : "hover:bg-zinc-50"}`}>
            <div className="flex items-center gap-2 font-medium"><Icono nombre={t.icono} />{t.nombre}</div>
            <div className="mt-1 text-xs text-suave">{t.desc}</div>
          </button>
        ))}
      </div>

      {tipo === "cruce" ? (
        <div className="grid gap-4 lg:grid-cols-2">
          <Lado titulo="Sale (la que está registrada)" tono="text-error" lineas={lineas} filtro="sale" tipo={tipo} poner={poner} quitar={quitar} valida={valida}>
            <ElegirPieza onElegir={(p) => agregar(p, "sale")} elegidas={ids} textoBoton="Sale" puedeElegir={sinDisponible} />
          </Lado>
          <Lado titulo="Entra (la que realmente hay)" tono="text-ok" lineas={lineas} filtro="entra" tipo={tipo} poner={poner} quitar={quitar} valida={valida}>
            <ElegirPieza onElegir={(p) => agregar(p, "entra")} elegidas={ids} textoBoton="Entra" />
          </Lado>
        </div>
      ) : (
        <Lado titulo={tipo === "salida" ? "Salen" : tipo === "entrada" ? "Entran" : "Contado"} tono={tipo === "salida" ? "text-error" : ""} lineas={lineas} filtro={null} tipo={tipo} poner={poner} quitar={quitar} valida={valida}>
          <ElegirPieza onElegir={(p) => agregar(p, tipo === "salida" ? "sale" : "entra")} elegidas={ids} textoBoton="Agregar" puedeElegir={tipo === "salida" ? sinDisponible : undefined} />
        </Lado>
      )}

      <section className="tarjeta mt-4 p-4">
        <Campo etiqueta="Justificación (obligatoria, queda en el kardex)">
          <textarea className="campo min-h-20" value={motivo} onChange={(e) => setMotivo(e.target.value)} placeholder="Explique qué pasó y quién lo comprobó" />
        </Campo>
        <div className="mt-2 flex flex-wrap gap-1.5">
          {MOTIVOS[tipo].map((m) => <button key={m} type="button" className="rounded-full bg-zinc-100 px-2.5 py-0.5 text-xs hover:bg-zinc-200" onClick={() => setMotivo((v) => (v.trim() ? `${m}. ${v}` : `${m}: `))}>{m}</button>)}
        </div>
      </section>

      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex flex-wrap items-center justify-end gap-3">
        {tipo === "cruce" && <span className="mr-auto text-sm text-suave">Salen <b className="text-error">{salen}</b> · entran <b className="text-ok">{entran}</b> (deben ser iguales)</span>}
        <button className="btn-primario" onClick={registrar} disabled={guardando}>{guardando ? "Registrando…" : "Registrar ajuste"}</button>
      </div>
    </>
  );
}

function Lado({ titulo, tono, lineas, filtro, tipo, poner, quitar, valida, children }) {
  const mias = lineas.map((l, i) => [l, i]).filter(([l]) => !filtro || l.lado === filtro);
  return (
    <section className="tarjeta overflow-hidden">
      <h2 className={`border-b border-borde px-4 py-3 font-medium ${tono}`}>{titulo}</h2>
      {mias.length > 0 && (
        <table className="w-full text-sm">
          <thead><tr className="bg-zinc-50 text-left">
            <th className="rotulo px-4 py-2">Artículo</th>
            <th className="rotulo px-3 py-2 text-right">Existencia</th><th className="rotulo px-3 py-2 text-right">Retenido</th>
            <th className="rotulo px-3 py-2 text-right">{tipo === "conteo" ? "Contado" : "Cantidad"}</th>
            {tipo === "conteo" && <th className="rotulo px-3 py-2 text-right">Diferencia</th>}<th />
          </tr></thead>
          <tbody>
            {mias.map(([l, i]) => {
              const dif = Number(l.valor) - l.pieza.existencia;
              return (
                <tr key={l.pieza.id} className="border-t border-borde">
                  <td className="px-4 py-2"><div className="font-mono font-medium">{l.pieza.referencia}</div><div className="text-xs text-suave">{l.pieza.nombre} · {l.pieza.ubicacion ?? "sin ubicación"}</div></td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.pieza.existencia}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.pieza.retenido || "—"}</td>
                  <td className="px-3 py-2 text-right"><input className={`campo w-20 text-right tabular-nums ${valida(l) ? "" : "border-red-400"}`} value={l.valor} onChange={(e) => poner(i, e.target.value)} inputMode="numeric" /></td>
                  {tipo === "conteo" && <td className={`px-3 py-2 text-right font-medium tabular-nums ${dif > 0 ? "text-ok" : dif < 0 ? "text-error" : "text-suave"}`}>{Number.isFinite(dif) ? (dif > 0 ? `+${dif}` : dif) : "—"}</td>}
                  <td className="px-2 py-2"><button className="btn-fantasma py-1" aria-label="Quitar" onClick={() => quitar(i)}><Icono nombre="cerrar" /></button></td>
                </tr>
              );
            })}
          </tbody>
        </table>
      )}
      <div className="border-t border-borde p-4">{children}</div>
    </section>
  );
}

export function Ajuste({ id }) {
  const { params } = useRuta();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    (async () => {
      try {
        const a = await q(db.from("vista_ajustes").select("*").eq("id", id).maybeSingle());
        if (!a) return setD({ noExiste: true });
        const lineas = await q(db.from("ajuste_lineas").select("*").eq("ajuste_id", id).order("cantidad"));
        const piezas = lineas.length ? await q(db.from("piezas").select("id, referencia, nombre, ubicacion").in("id", lineas.map((l) => l.pieza_id))) : [];
        setD({ a, lineas: lineas.map((l) => ({ ...l, pieza: piezas.find((p) => p.id === l.pieza_id) })) });
      } catch (e) { setError(e.message); }
    })();
  }, [id]);

  if (error) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="El ajuste no existe" />;
  const { a, lineas } = d;
  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/inventario/ajustes")}><Icono nombre="volver" />Ajustes</button>
        {params.get("nuevo") && <Aviso tono="ok" titulo={`Ajuste ${numeroDoc("A", a.numero)} registrado`}>El inventario ya cambió y cada línea quedó en el kardex con este número.</Aviso>}
      </div>
      <div className="mb-5 flex flex-wrap items-center gap-3">
        <h1 className="text-2xl font-semibold tracking-tight">Ajuste {numeroDoc("A", a.numero)}</h1>
        <span className="rounded bg-zinc-100 px-2 py-0.5 text-xs font-medium">{TIPOS_AJUSTE[a.tipo]?.nombre}</span>
        <span className="text-sm text-suave">Registró {a.creado_nombre} · {fecha(a.creado_en)}</span>
        <button className="btn-secundario no-imprimir ml-auto" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
      </div>
      <section className="tarjeta mb-4 p-4"><div className="rotulo mb-1">Justificación</div><p>{a.motivo}</p></section>
      <section className="tarjeta overflow-x-auto">
        <table className="w-full text-sm">
          <thead><tr className="border-b border-borde bg-zinc-50 text-left">
            {["Referencia", "Descripción", "Ubicación", "Movimiento"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
            <th className="rotulo px-4 py-2.5 text-right">Había</th><th className="rotulo px-4 py-2.5 text-right">Cambio</th><th className="rotulo px-4 py-2.5 text-right">Quedó</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className="border-b border-borde last:border-0">
                <td className="px-4 py-2.5"><Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{l.pieza?.referencia}</Enlace></td>
                <td className="px-4 py-2.5">{l.pieza?.nombre}</td>
                <td className="px-4 py-2.5">{l.pieza?.ubicacion ?? "—"}</td>
                <td className="px-4 py-2.5">{l.cantidad < 0 ? "Sale" : "Entra"}</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{l.antes}</td>
                <td className={`px-4 py-2.5 text-right font-medium tabular-nums ${l.cantidad < 0 ? "text-error" : "text-ok"}`}>{l.cantidad > 0 ? `+${l.cantidad}` : l.cantidad}</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{l.despues}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
      <div className="mt-10 hidden grid-cols-2 gap-16 print:grid">
        <div className="border-t border-zinc-500 pt-1 text-center text-sm">Registró</div>
        <div className="border-t border-zinc-500 pt-1 text-center text-sm">Autorizó</div>
      </div>
    </>
  );
}

/** Todos los movimientos del inventario (kardex general), con filtros por tipo y fecha. */
export function Movimientos() {
  const [tipo, setTipo] = useState("");
  const [desde, setDesde] = useState("");
  const [hasta, setHasta] = useState("");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    setFilas(null);
    let c = db.from("vista_movimientos").select("*").order("fecha", { ascending: false }).order("id", { ascending: false }).limit(500);
    if (tipo) c = c.eq("tipo", tipo);
    if (desde) c = c.gte("fecha", `${desde}T00:00:00-04:00`);
    if (hasta) c = c.lte("fecha", `${hasta}T23:59:59-04:00`);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [tipo, desde, hasta]);

  const t = texto.trim().toUpperCase();
  const vistas = (filas ?? []).filter((m) => !t || m.referencia.toUpperCase().includes(t) || m.pieza_nombre.toUpperCase().includes(t) || (m.motivo ?? "").toUpperCase().includes(t));
  const doc = (m) => m.ajuste_id ? <Enlace a={`/inventario/ajustes/${m.ajuste_id}`} className="font-mono underline underline-offset-4">{numeroDoc("A", m.ajuste_numero)}</Enlace>
    : m.factura_id ? <Enlace a={`/facturas/${m.factura_id}`} className="font-mono underline underline-offset-4">{numeroDoc("F", m.factura_numero)}</Enlace>
    : m.conduce_id ? <Enlace a={`/conduces/${m.conduce_id}`} className="font-mono underline underline-offset-4">{numeroDoc("C", m.conduce_numero)}</Enlace>
    : m.entrada_id ? <Enlace a={`/compras/${m.entrada_id}`} className="font-mono underline underline-offset-4">{numeroDoc("OC", m.entrada_numero)}</Enlace> : "—";

  return (
    <>
      <Titulo antetitulo="Inventario">Movimientos (kardex)</Titulo>
      <Pildoras valor={tipo} onCambiar={setTipo} opciones={[["", "Todos"], ...Object.entries(TIPOS_MOVIMIENTO)]} />
      <section className="tarjeta mb-4 grid gap-3 p-4 sm:grid-cols-[1fr_10rem_10rem]">
        <Campo etiqueta="Buscar"><input className="campo" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Referencia, descripción o motivo" /></Campo>
        <Campo etiqueta="Desde"><input type="date" className="campo" value={desde} onChange={(e) => setDesde(e.target.value)} /></Campo>
        <Campo etiqueta="Hasta"><input type="date" className="campo" value={hasta} onChange={(e) => setHasta(e.target.value)} /></Campo>
      </section>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="lista" titulo="Sin movimientos con esos filtros" /></div> : (
        <section className="tarjeta overflow-x-auto">
          {filas.length === 500 && <p className="border-b border-borde px-4 py-2 text-xs text-suave">Se muestran los últimos 500: use las fechas para ver otros.</p>}
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Fecha", "Referencia", "Movimiento", "Existencia", "Retenido", "Documento", "Quién", "Detalle"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-4 py-2.5">{x}</th>)}
            </tr></thead>
            <tbody>
              {vistas.map((m) => (
                <tr key={m.id} className="border-b border-borde align-top last:border-0">
                  <td className="whitespace-nowrap px-4 py-2">{fecha(m.fecha)}</td>
                  <td className="px-4 py-2"><Enlace a={`/inventario/pieza/${m.pieza_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{m.referencia}</Enlace><div className="text-xs text-suave">{m.pieza_nombre}</div></td>
                  <td className="whitespace-nowrap px-4 py-2">{TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo}</td>
                  <td className="px-4 py-2"><Cambio d={m.d_existencia} queda={m.existencia_despues} /></td>
                  <td className="px-4 py-2"><Cambio d={m.d_retenido} queda={m.retenido_despues} /></td>
                  <td className="whitespace-nowrap px-4 py-2">{doc(m)}</td>
                  <td className="px-4 py-2">{m.usuario_nombre ?? "—"}</td>
                  <td className="max-w-xs px-4 py-2 text-suave">{m.motivo ?? ""}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

function Cambio({ d, queda }) {
  if (!d) return <span className="tabular-nums text-suave">{queda}</span>;
  return <span className="whitespace-nowrap tabular-nums"><b className={d > 0 ? "text-ok" : "text-error"}>{d > 0 ? `+${d}` : d}</b> <span className="text-suave">→ {queda}</span></span>;
}
