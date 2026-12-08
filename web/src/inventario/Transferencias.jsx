import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { anios, fecha, nombreCalidad, numeroDoc } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { ESTADO_TR, PedirMotivo, QuitarPiezas } from "../ventas/Ordenes";
import ElegirPieza from "./ElegirPieza";
import { nombreCorto, useAlmacenes } from "./almacenes";

// TRANSFERENCIAS entre almacenes (tabla `traslados`, 0029–0030). Dos tipos, con numeración distinta:
// · De VENTA (TR): nace al aplicar una orden (OC) con el MISMO número; el origen (HERRERA) la
//   imprime y la pone en camino; el principal da el recibido y sigue apartada para la orden.
// · De ABASTECIMIENTO (TA): la hace el almacén para surtir otro almacén, con numeración PROPIA;
//   al recibirla la mercancía queda libre en el destino.

const TONO = { en_proceso: "aviso", en_camino: "oscuro", recibida: "ok", anulada: "gris" };
const TIPO = {
  venta: { titulo: "Transferencias de órdenes de venta", corto: "TR", ruta: "/inventario/transferencias" },
  abastecimiento: { titulo: "Transferencias de abastecimiento", corto: "TA", ruta: "/inventario/abastecimiento" },
};

export function Transferencias({ tipo = "venta" }) {
  const { puede } = useSesion();
  const [ver, setVer] = useState(puede("recibir_transferencias") && !puede("transferencias") ? "en_camino" : "en_proceso");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_traslados").select("*").eq("tipo", tipo).order("numero", { ascending: false }).limit(500))
      .then(setFilas).catch((e) => setError(e.message));
  }, [tipo]);
  const cuenta = (e) => (filas ?? []).filter((t) => t.estado === e).length;
  const vistas = (filas ?? []).filter((t) => ver === "" || t.estado === ver);
  const venta = tipo === "venta";

  return (
    <>
      <Titulo antetitulo="Inventario" acciones={!venta && puede("transferencias", "recibir_transferencias") && (
        <button className="btn-primario" onClick={() => ir("/inventario/abastecimiento/nueva")}><Icono nombre="mas" />Nueva transferencia</button>
      )}>{TIPO[tipo].titulo}</Titulo>
      <p className="-mt-3 mb-4 text-sm text-suave">
        {venta ? "Las pide el vendedor al aplicar una orden: TR-00001 es la de la orden OC-00001. Al recibirlas siguen apartadas para la orden."
          : "Las hace el almacén para surtir otro almacén, con su propia numeración (TA-00001…). Al recibirlas la mercancía queda disponible en el destino."}
      </p>
      <Pildoras valor={ver} onCambiar={setVer} opciones={[
        ["en_proceso", `En proceso${cuenta("en_proceso") ? ` (${cuenta("en_proceso")})` : ""}`],
        ["en_camino", `En camino${cuenta("en_camino") ? ` (${cuenta("en_camino")})` : ""}`],
        ["recibida", "Recibidas"], ["anulada", "Anuladas"], ["", "Todas"]]} />
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="caja" titulo="No hay transferencias aquí" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Transferencia", "Fecha", "De → a", venta ? "Cliente (orden)" : "Notas", "Estado", "Impresa"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Unidades</th>
            </tr></thead>
            <tbody>
              {vistas.map((t) => (
                <tr key={t.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/inventario/transferencias/${t.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{t.documento}</Enlace></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(t.creada_en)}</td>
                  <td className="whitespace-nowrap px-4 py-2.5">{nombreCorto(t.origen)} → {nombreCorto(t.destino)}</td>
                  <td className="px-4 py-2.5">{venta ? <>{t.cliente_nombre} <span className="font-mono text-xs text-suave">{numeroDoc("OC", t.numero)}</span></> : <span className="text-suave">{t.notas ?? "—"}</span>}</td>
                  <td className="px-4 py-2.5"><Insignia tono={TONO[t.estado]}>{ESTADO_TR[t.estado]}</Insignia></td>
                  <td className="px-4 py-2.5 text-suave">{t.impresiones > 0 ? `Sí (${t.impresiones})` : "No"}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{t.unidades}{t.unidades !== t.pedidas && <span className="ml-1 text-xs text-error">de {t.pedidas}</span>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

export function Transferencia({ id }) {
  const { puede, empresa } = useSesion();
  const [t, setT] = useState(null);
  const [lineas, setLineas] = useState([]);
  const [bitacora, setBitacora] = useState([]);
  const [error, setError] = useState("");
  const [trabajando, setTrabajando] = useState(false);
  const [ventana, setVentana] = useState(null);   // "sacar" | "anular"
  const [cotejo, setCotejo] = useState({});
  const [n, setN] = useState(0);

  useEffect(() => {
    (async () => {
      try {
        const [x, ls, bs] = await Promise.all([
          q(db.from("vista_traslados").select("*").eq("id", id).maybeSingle()),
          q(db.from("vista_traslado_lineas").select("*").eq("traslado_id", id).order("ubicacion", { nullsFirst: false }).order("referencia")),
          q(db.from("vista_traslado_cambios").select("*").eq("traslado_id", id).order("en")),
        ]);
        setT(x ?? { noExiste: true }); setLineas(ls); setBitacora(bs); setCotejo({});
      } catch (e) { setError(e.message); setT({ noExiste: true }); }
    })();
  }, [id, n]);

  async function hacer(fn, args) {
    setError(""); setTrabajando(true);
    try { await q(db.rpc(fn, args)); setVentana(null); setN((x) => x + 1); }
    catch (e) { setError(e.message); }
    finally { setTrabajando(false); }
  }
  async function imprimir() {
    try { await q(db.rpc("traslado_impresa", { p_tr: id })); } catch { /* imprimir igual */ }
    window.print();
    setN((x) => x + 1);
  }

  if (!t) return <Cargando />;
  if (t.noExiste) return <><MensajeError>{error}</MensajeError><Vacio titulo="La transferencia no existe" /></>;
  const venta = t.tipo === "venta";
  const van = lineas.filter((l) => l.cantidad > 0);
  const cotejadas = van.every((l) => cotejo[l.id]);
  const abierta = ["en_proceso", "en_camino"].includes(t.estado);
  // Venta: despacha el origen (`transferencias`), recibe el principal (`recibir_transferencias`).
  // Abastecimiento: va en cualquier dirección; cualquiera de los dos permisos.
  const algunPermiso = puede("transferencias", "recibir_transferencias");
  const puedeDespachar = venta ? puede("transferencias") : algunPermiso;
  const puedeRecibir = venta ? puede("recibir_transferencias") : algunPermiso;
  const cotejando = t.estado === "en_camino" && puedeRecibir;

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir(TIPO[t.tipo].ruta)}><Icono nombre="volver" />{venta ? "Transferencias de órdenes" : "Transferencias de abastecimiento"}</button>
        <Titulo antetitulo={`Transferencia ${venta ? "de orden de venta" : "de abastecimiento"} · ${fecha(t.creada_en)}`} acciones={<Insignia tono={TONO[t.estado]}>{ESTADO_TR[t.estado]}</Insignia>}>{t.documento}</Titulo>
        <section className="tarjeta mb-4 flex flex-wrap gap-x-8 gap-y-2 p-4 text-sm">
          <div><div className="rotulo">De → a</div><span className="font-medium">{t.origen} → {t.destino}</span></div>
          {venta && <div><div className="rotulo">Orden</div><Enlace a={`/ventas/ordenes/${t.pedido_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("OC", t.numero)}</Enlace> <span className="text-suave">{t.cliente_nombre}</span></div>}
          <div><div className="rotulo">{venta ? "Pidió" : "Creó"}</div>{t.creada_nombre ?? "—"}</div>
          {t.notas && <div><div className="rotulo">Notas</div>{t.notas}</div>}
          {t.en_camino_en && <div><div className="rotulo">En camino</div>{fecha(t.en_camino_en)} · {t.en_camino_nombre ?? "—"}</div>}
          {t.recibida_en && <div><div className="rotulo">Recibida</div>{fecha(t.recibida_en)} · {t.recibida_nombre ?? "—"}</div>}
        </section>
        {t.estado === "anulada" && <Aviso tono="info" titulo="Transferencia anulada">{t.motivo_anulacion}</Aviso>}
        {cotejando && (
          <Aviso tono="info" icono="ok" titulo="Cotejo de recibido">Marque cada pieza al contarla. Si algo no llegó, sáquelo con «Sacar piezas» antes de dar el recibido.</Aviso>
        )}
        <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      </div>

      {/* Hoja impresa y tabla en pantalla */}
      <div className="solo-imprimir mb-4">
        <div className="text-lg font-bold">{empresa?.nombre}</div>
        <div className="text-xl font-bold">Transferencia {t.documento}{venta ? ` · Orden ${numeroDoc("OC", t.numero)}` : " · Abastecimiento"}</div>
        <div>{t.origen} → {t.destino} · {fecha(t.creada_en)}{venta ? ` · Cliente: ${t.cliente_nombre}` : ""} · {venta ? "Pidió" : "Creó"}: {t.creada_nombre ?? "—"}</div>
        {t.notas && <div>Notas: {t.notas}</div>}
      </div>
      <section className="tarjeta mt-4 overflow-x-auto print:mt-0 print:border-0 print:shadow-none">
        <table className="w-full text-sm">
          <thead><tr className="border-b border-borde bg-zinc-50 text-left print:bg-white">
            <th className="rotulo px-4 py-2.5">Ubicación en {nombreCorto(t.origen)}</th>
            <th className="rotulo px-3 py-2.5">Referencia</th><th className="rotulo px-3 py-2.5">Descripción</th>
            <th className="rotulo px-3 py-2.5">Marca / modelo</th><th className="rotulo px-3 py-2.5">Calidad</th>
            {!venta && <th className="rotulo px-3 py-2.5">Ubicación en {nombreCorto(t.destino)}</th>}
            <th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
            {cotejando && <th className="rotulo no-imprimir px-3 py-2.5 text-center">Llegó</th>}
            <th className="rotulo solo-imprimir px-3 py-2.5">Revisado</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className={`border-b border-borde last:border-0 ${l.cantidad === 0 ? "text-suave line-through" : ""}`}>
                <td className="px-4 py-2 font-mono text-base font-semibold">{l.ubicacion ?? "—"}</td>
                <td className="px-3 py-2 font-mono font-medium">{l.referencia}</td>
                <td className="px-3 py-2">{l.nombre}</td>
                <td className="px-3 py-2">{[l.marca, l.modelo, l.anio_desde != null && anios(l.anio_desde, l.anio_hasta)].filter(Boolean).join(" · ") || "—"}</td>
                <td className="px-3 py-2">{nombreCalidad(l.calidad)}</td>
                {!venta && <td className="px-3 py-2 font-mono">{l.ubicacion_destino ?? "—"}</td>}
                <td className="px-3 py-2 text-right text-base font-semibold tabular-nums">{l.cantidad}{l.cantidad !== l.pedida && <span className="ml-1 text-xs font-normal text-error no-underline">(pedidas {l.pedida})</span>}</td>
                {cotejando && (
                  <td className="no-imprimir px-3 py-2 text-center">{l.cantidad > 0 && <input type="checkbox" className="size-4 accent-zinc-900" checked={!!cotejo[l.id]} onChange={(e) => setCotejo((c) => ({ ...c, [l.id]: e.target.checked }))} aria-label={`Llegó ${l.referencia}`} />}</td>
                )}
                <td className="solo-imprimir px-3 py-2">☐</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
      <div className="solo-imprimir mt-10 grid grid-cols-2 gap-10 text-sm">
        <div className="border-t border-black pt-1">Despachado por ({t.origen})</div>
        <div className="border-t border-black pt-1">Recibido por ({t.destino})</div>
      </div>

      <div className="no-imprimir mt-4 flex flex-wrap justify-end gap-2">
        <button className="btn-secundario" onClick={imprimir}><Icono nombre="imprimir" />Imprimir</button>
        {abierta && !venta && algunPermiso && <button className="btn-secundario" onClick={() => setVentana("anular")} disabled={trabajando}>Anular</button>}
        {abierta && algunPermiso && <button className="btn-secundario" onClick={() => setVentana("sacar")} disabled={trabajando}>Sacar piezas</button>}
        {t.estado === "en_proceso" && puedeDespachar && (
          <button className="btn-primario" disabled={trabajando || !van.length} onClick={() => hacer("traslado_en_camino", { p_tr: id })}><Icono nombre="enviar" />Poner en camino</button>
        )}
        {cotejando && (
          <button className="btn-primario" disabled={trabajando || !cotejadas} onClick={() => hacer("traslado_recibir", { p_tr: id })}><Icono nombre="ok" />Dar recibido</button>
        )}
      </div>

      {bitacora.length > 0 && (
        <section className="tarjeta no-imprimir mt-6 p-4">
          <h2 className="mb-2 font-medium">Bitácora</h2>
          <ul className="space-y-1 text-sm">
            {bitacora.map((b) => <li key={b.id}><span className="text-suave">{fecha(b.en)} · {b.usuario_nombre ?? "—"}:</span> {b.detalle}</li>)}
          </ul>
        </section>
      )}

      {ventana === "sacar" && <QuitarPiezas lineas={van} titulo={`Sacar piezas de ${t.documento}`}
        ayuda={venta ? "Para lo que se extravió o no se puede mandar. Lo sacado deja de estar apartado en el almacén de origen; el vendedor lo quita de la orden antes del conduce."
          : "Para lo que se extravió o no se puede mandar. Lo sacado deja de estar apartado en el almacén de origen."}
        onCerrar={() => setVentana(null)} trabajando={trabajando}
        onOk={(ls, m) => hacer("traslado_editar", { p_tr: id, p_lineas: ls, p_motivo: m })} />}
      {ventana === "anular" && <PedirMotivo titulo={`Anular ${t.documento}`} texto="Lo apartado en el almacén de origen vuelve a estar disponible." boton="Anular transferencia"
        onCerrar={() => setVentana(null)} trabajando={trabajando}
        onOk={(m) => hacer("traslado_anular", { p_tr: id, p_motivo: m })} />}
    </>
  );
}

/** Nueva transferencia de ABASTECIMIENTO: de un almacén a otro, numeración propia (TA). */
export function NuevoAbastecimiento() {
  const { puede, articulo } = useSesion();
  const almacenes = useAlmacenes();
  const [origen, setOrigen] = useState(null);
  const [destino, setDestino] = useState(null);
  const [lineas, setLineas] = useState([]);    // {pieza, disponible, valor}
  const [notas, setNotas] = useState("");
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);

  if (!puede("transferencias", "recibir_transferencias")) return <Vacio titulo="No tiene permiso para hacer transferencias" />;
  if (!almacenes) return <Cargando />;
  if (almacenes.length < 2) return <Vacio titulo="Hace falta otro almacén">El administrador lo crea en Configuración › Almacenes.</Vacio>;

  // Por defecto: del otro almacén al principal (lo más común: surtir el principal).
  const ori = origen ?? almacenes.find((a) => !a.principal)?.id;
  const des = destino ?? almacenes.find((a) => a.id !== ori && a.principal)?.id ?? almacenes.find((a) => a.id !== ori)?.id;
  const nombre = (aid) => almacenes.find((a) => a.id === aid)?.nombre ?? "";
  const dispEn = (p) => (p.almacenes ?? []).find((a) => a.id === ori)?.disponible ?? 0;
  const ubiEn = (p) => (p.almacenes ?? []).find((a) => a.id === ori)?.ubicacion;
  const cambiarOrigen = (v) => { setOrigen(v); if (v === des) setDestino(almacenes.find((a) => a.id !== v)?.id); setLineas([]); };
  const valida = (l) => { const x = Number(l.valor); return Number.isInteger(x) && x > 0 && x <= l.disponible; };

  async function crear() {
    setError("");
    if (!lineas.length) return setError(`Agregue al menos un${articulo.singular.toLowerCase().endsWith("a") ? "a" : ""} ${articulo.singular.toLowerCase()}.`);
    const mala = lineas.find((l) => !valida(l));
    if (mala) return setError(`Revise la cantidad de ${mala.pieza.referencia}: hay ${mala.disponible} disponible(s) en ${nombre(ori)}.`);
    setGuardando(true);
    try {
      const r = await q(db.rpc("abastecimiento_crear", {
        p_origen: ori, p_destino: des, p_notas: notas.trim() || null,
        p_lineas: lineas.map((l) => ({ pieza_id: l.pieza.id, cantidad: Number(l.valor) })),
      }));
      ir(`/inventario/transferencias/${r.id}`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setGuardando(false); }
  }

  const selector = (etiqueta, valor, onCambiar, quitar) => (
    <Campo etiqueta={etiqueta}>
      <select className="campo" value={valor ?? ""} onChange={(e) => onCambiar(Number(e.target.value))}>
        {almacenes.filter((a) => a.id !== quitar).map((a) => <option key={a.id} value={a.id}>{a.nombre}</option>)}
      </select>
    </Campo>
  );

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/inventario/abastecimiento")}><Icono nombre="volver" />Transferencias de abastecimiento</button>
      <h1 className="mb-1 text-2xl font-semibold tracking-tight">Nueva transferencia de abastecimiento</h1>
      <p className="mb-5 text-sm text-suave">Lleva su propia numeración (TA). Al crearla se aparta en el almacén de origen; al recibirla queda disponible en el destino.</p>

      <section className="tarjeta mb-4 grid gap-3 p-4 sm:grid-cols-2">
        {selector("Sale de", ori, cambiarOrigen)}
        {selector("Va a", des, setDestino, ori)}
      </section>

      <section className="tarjeta overflow-hidden">
        {lineas.length > 0 && (
          <table className="w-full text-sm">
            <thead><tr className="bg-zinc-50 text-left">
              <th className="rotulo px-4 py-2">Artículo</th><th className="rotulo px-3 py-2">Ubicación en {nombreCorto(nombre(ori))}</th>
              <th className="rotulo px-3 py-2 text-right">Disponible</th><th className="rotulo px-3 py-2 text-right">Cantidad</th><th />
            </tr></thead>
            <tbody>
              {lineas.map((l, i) => (
                <tr key={l.pieza.id} className="border-t border-borde">
                  <td className="px-4 py-2"><div className="font-mono font-medium">{l.pieza.referencia}</div><div className="text-xs text-suave">{l.pieza.nombre}</div></td>
                  <td className="px-3 py-2 font-mono">{l.ubicacion ?? "—"}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.disponible}</td>
                  <td className="px-3 py-2 text-right"><input className={`campo w-20 text-right tabular-nums ${valida(l) ? "" : "border-red-400"}`} value={l.valor} inputMode="numeric"
                    onChange={(e) => setLineas((ls) => ls.map((x, j) => (j === i ? { ...x, valor: e.target.value } : x)))} /></td>
                  <td className="px-2 py-2"><button className="btn-fantasma py-1" aria-label="Quitar" onClick={() => setLineas((ls) => ls.filter((_, j) => j !== i))}><Icono nombre="cerrar" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        <div className="border-t border-borde p-4">
          <ElegirPieza elegidas={new Set(lineas.map((l) => l.pieza.id))} textoBoton="Agregar"
            puedeElegir={(p) => (dispEn(p) > 0 ? null : `Sin disponible en ${nombreCorto(nombre(ori))}`)}
            onElegir={(p) => setLineas((ls) => [...ls, { pieza: p, disponible: dispEn(p), ubicacion: ubiEn(p), valor: "1" }])} />
        </div>
      </section>

      <section className="tarjeta mt-4 p-4">
        <Campo etiqueta="Notas (opcional)"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Para qué es: surtir el tramo, mercancía de temporada…" /></Campo>
      </section>

      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end">
        <button className="btn-primario" onClick={crear} disabled={guardando}><Icono nombre="enviar" />{guardando ? "Creando…" : "Crear transferencia"}</button>
      </div>
    </>
  );
}
