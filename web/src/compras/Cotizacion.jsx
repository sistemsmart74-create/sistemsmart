import { useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { anios, fecha, numeroDoc } from "../lib/formato";
import { Cargando, Insignia, MensajeError, Titulo, Vacio, Aviso, ElegirArchivo } from "../lib/ui";
import Icono from "../lib/Icono";
import { celdasDeExcel } from "../inventario/exportarInventario";
import { descargarExcelCotizacion, leerRespuestaCotizacion, textoWhatsappCotizacion } from "./excelCotizacion";

// Cotizaciones a proveedores (compras, fase 1). La lista «A cotizar» es la cotización abierta: se llena
// desde el buscador (modo Administración), se manda a cada proveedor (Excel + WhatsApp) y se carga lo que responden.

const MES_CORTO = ["Ene", "Feb", "Mar", "Abr", "May", "Jun", "Jul", "Ago", "Sep", "Oct", "Nov", "Dic"];
const dinero = (n, moneda) => `${moneda === "USD" ? "US$" : "RD$"} ${Number(n).toLocaleString("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

/** Lista de cotizaciones. */
export function Cotizaciones() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    (async () => {
      try {
        const cots = await q(db.from("cotizaciones").select("*").order("numero", { ascending: false }).limit(200));
        const ids = cots.map((c) => c.id);
        const [lineas, resp] = ids.length === 0 ? [[], []] : await Promise.all([
          q(db.from("cotizacion_lineas").select("cotizacion_id").in("cotizacion_id", ids)),
          puede("costos") ? q(db.from("cotizacion_respuestas").select("cotizacion_id, proveedor_id").in("cotizacion_id", ids)) : [],
        ]);
        setFilas(cots.map((c) => ({
          ...c,
          piezas: lineas.filter((l) => l.cotizacion_id === c.id).length,
          proveedores: new Set(resp.filter((r) => r.cotizacion_id === c.id).map((r) => r.proveedor_id)).size,
        })));
      } catch (e) { setError(e.message); }
    })();
  }, []);

  return (
    <>
      <Titulo antetitulo="Compras" acciones={<button className="btn-primario" onClick={() => ir("/compras/cotizar")}><Icono nombre="lista" />Lista a cotizar</button>}>
        Cotizaciones
      </Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="lista" titulo="Todavía no hay cotizaciones">En el buscador del inventario active «Administración» y use «Cotizar» en cada pieza.</Vacio></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-borde bg-zinc-50 text-left">
                {["Cotización", "Fecha", "Piezas", ...(puede("costos") ? ["Respondieron"] : []), "Estado"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              </tr>
            </thead>
            <tbody>
              {filas.map((c) => (
                <tr key={c.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/compras/cotizaciones/${c.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">{numeroDoc("C", c.numero)}</Enlace></td>
                  <td className="px-4 py-2.5">{fecha(c.creado_en)}</td>
                  <td className="px-4 py-2.5 tabular-nums">{c.piezas}</td>
                  {puede("costos") && <td className="px-4 py-2.5 tabular-nums">{c.proveedores} proveedor{c.proveedores === 1 ? "" : "es"}</td>}
                  <td className="px-4 py-2.5">{c.estado === "abierta" ? <Insignia tono="aviso">Abierta · a cotizar</Insignia> : <Insignia>Cerrada</Insignia>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Una cotización. Sin id: la abierta («Lista a cotizar»). */
export function Cotizacion({ id }) {
  const { puede, empresa } = useSesion();
  const verCostos = puede("costos");
  const editar = puede("entradas");
  const [cot, setCot] = useState(undefined);       // undefined = cargando; null = no hay abierta
  const [lineas, setLineas] = useState([]);
  const [proveedores, setProveedores] = useState([]);
  const [respuestas, setRespuestas] = useState([]);
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [ocupado, setOcupado] = useState("");
  const [corregirPrecios, setCorregirPrecios] = useState(false);

  async function cargar() {
    try {
      setError("");
      const c = id
        ? await q(db.from("cotizaciones").select("*").eq("id", id).maybeSingle())
        : await q(db.from("cotizaciones").select("*").eq("estado", "abierta").maybeSingle());
      setCot(c);
      const provs = await q(db.from("proveedores").select("*").eq("activo", true).order("nombre"));
      setProveedores(provs);
      if (!c) { setLineas([]); setRespuestas([]); return; }
      const [det, resp, adj] = await Promise.all([
        q(db.rpc("cotizacion_detalle", { p_cotizacion: c.id })),
        verCostos ? q(db.from("cotizacion_respuestas").select("*").eq("cotizacion_id", c.id)) : [],
        q(db.from("cotizacion_lineas").select("id, adjudicada_a, backorder_linea_id").eq("cotizacion_id", c.id)),
      ]);
      const porId = Object.fromEntries(adj.map((a) => [a.id, a]));
      setLineas(det.map((l) => ({ ...l, adjudicada_a: porId[l.linea_id]?.adjudicada_a ?? null, enviada: porId[l.linea_id]?.backorder_linea_id != null })));
      setRespuestas(resp);
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  const abierta = cot?.estado === "abierta";

  async function accion(nombre, fn, mensaje) {
    setError(""); setExito(""); setOcupado(nombre);
    try {
      await fn();
      if (mensaje) setExito(mensaje);
      await cargar();
    } catch (e) { setError(e.message); } finally { setOcupado(""); }
  }

  const cambiarLinea = (l, cantidad, notas) => accion(`l${l.linea_id}`, () => q(db.rpc("cotizar_cambiar", { p_linea: l.linea_id, p_cantidad: cantidad, p_notas: notas })));
  const cambiarPrecio = (l, p, v) => accion(`p${l.linea_id}-${p.id}`, () => q(db.rpc("cotizacion_respuesta_cambiar", { p_linea: l.linea_id, p_proveedor: p.id, p_precio: v })));
  const quitar = (l) => accion(`q${l.linea_id}`, () => q(db.rpc("cotizar_quitar", { p_linea: l.linea_id })), `${l.referencia} quitada de la lista`);
  const cerrar = () => {
    if (!confirm("¿Cerrar esta cotización? Ya no se podrá cambiar; lo próximo que se agregue empieza otra lista.")) return;
    accion("cerrar", () => q(db.rpc("cotizacion_cerrar", { p_cotizacion: cot.id })), `Cotización ${numeroDoc("C", cot.numero)} cerrada`);
  };

  // Proveedores que respondieron, en el orden de la lista de proveedores.
  const respondieron = useMemo(() => proveedores.filter((p) => respuestas.some((r) => r.proveedor_id === p.id)), [proveedores, respuestas]);
  const precioDe = (l, p) => respuestas.find((r) => r.linea_id === l.linea_id && r.proveedor_id === p.id);
  const mejorDe = (l) => {
    const rs = respuestas.filter((r) => r.linea_id === l.linea_id);
    if (rs.length < 2 || new Set(rs.map((r) => r.moneda)).size > 1) return null;   // solo se compara en la misma moneda
    return rs.reduce((a, b) => (Number(b.precio) < Number(a.precio) ? b : a)).proveedor_id;
  };

  if (cot === undefined) return <Cargando />;
  if (cot === null) {
    return (
      <>
        <Titulo antetitulo="Compras">Lista a cotizar</Titulo>
        <MensajeError>{error}</MensajeError>
        <div className="tarjeta">
          <Vacio icono="lista" titulo="La lista está vacía">
            En el buscador del inventario active «Administración» y toque «Cotizar» en cada pieza: le pide la cantidad y la agrega aquí.
          </Vacio>
          <div className="flex justify-center gap-2 pb-8">
            <button className="btn-primario" onClick={() => ir("/inventario")}><Icono nombre="buscar" />Ir al buscador</button>
            <button className="btn-secundario" onClick={() => ir("/compras/cotizaciones")}>Cotizaciones anteriores</button>
          </div>
        </div>
      </>
    );
  }

  const meses = (() => {
    const hoy = new Date();
    return Array.from({ length: 12 }, (_, k) => MES_CORTO[(hoy.getMonth() - 11 + k + 12) % 12]);
  })();

  return (
    <>
      <Titulo antetitulo={abierta ? "Compras · lista a cotizar" : "Compras · cotización"} acciones={<>
        {abierta && editar && <button className="btn-secundario" onClick={() => ir("/inventario")}><Icono nombre="mas" />Agregar piezas</button>}
        {abierta && editar && verCostos && respondieron.length > 0 && (
          <button className={corregirPrecios ? "btn-primario" : "btn-secundario"} onClick={() => setCorregirPrecios(!corregirPrecios)}>
            <Icono nombre={corregirPrecios ? "ok" : "lapiz"} />{corregirPrecios ? "Listo" : "Corregir precios"}
          </button>
        )}
        {abierta && editar && lineas.length > 0 && <button className="btn-secundario" onClick={cerrar} disabled={!!ocupado}><Icono nombre="candado" />Cerrar cotización</button>}
      </>}>
        Cotización {numeroDoc("C", cot.numero)} {abierta ? <Insignia tono="aviso">Abierta</Insignia> : <Insignia>Cerrada</Insignia>}
      </Titulo>
      <div className="mb-3 space-y-2">
        <MensajeError>{error}</MensajeError>
        {exito && <Aviso tono="ok">{exito}</Aviso>}
      </div>

      {lineas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="lista" titulo="Sin piezas">Agregue piezas desde el buscador (modo Administración).</Vacio></div>
      ) : (
        <section className="tarjeta mb-5 overflow-x-auto">
          <div className="border-b border-borde px-4 py-2.5 text-sm text-suave">
            {lineas.length} pieza{lineas.length === 1 ? "" : "s"} · {lineas.reduce((s, l) => s + l.cantidad, 0)} unidades
            {respondieron.length > 0 && <> · en verde el mejor precio de cada pieza</>}
          </div>
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-borde bg-zinc-50 text-left">
                <th className="rotulo px-3 py-2.5">Referencia</th>
                <th className="rotulo px-3 py-2.5">Descripción</th>
                <th className="rotulo px-3 py-2.5 text-right">Exist.</th>
                <th className="rotulo px-3 py-2.5 text-right" title="Unidades vendidas en los últimos 12 meses">Vendidas 12 m</th>
                {verCostos && <th className="rotulo px-3 py-2.5 text-right">Último costo</th>}
                <th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
                <th className="rotulo px-3 py-2.5">Notas</th>
                {respondieron.map((p) => <th key={p.id} className="rotulo px-3 py-2.5 text-right">{p.nombre}<div className="font-normal normal-case">unit. {p.moneda === "USD" ? "US$" : "RD$"}</div></th>)}
                {abierta && editar && <th className="px-3 py-2.5" />}
              </tr>
            </thead>
            <tbody>
              {lineas.map((l) => {
                const mejor = mejorDe(l);
                return (
                  <tr key={l.linea_id} className="border-b border-borde align-top last:border-0">
                    <td className="px-3 py-2">
                      <Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{l.referencia}</Enlace>
                      {Object.keys(l.codigos ?? {}).length > 0 && (
                        <div className="font-mono text-xs text-suave">{proveedores.filter((p) => l.codigos[String(p.id)]).map((p) => l.codigos[String(p.id)]).join(" · ")}</div>
                      )}
                    </td>
                    <td className="px-3 py-2">
                      <div>{l.nombre}</div>
                      <div className="text-xs text-suave">{[l.marca, l.modelo, l.anio_desde != null && anios(l.anio_desde, l.anio_hasta)].filter(Boolean).join(" · ")}</div>
                      {l.enviada && <div className="mt-1"><Insignia tono="oscuro">BackOrder · {proveedores.find((p) => p.id === l.adjudicada_a)?.nombre ?? "proveedor"}</Insignia></div>}
                    </td>
                    <td className="px-3 py-2 text-right tabular-nums">{l.existencia}</td>
                    <td className="px-3 py-2 text-right tabular-nums" title={meses.map((m, k) => `${m}: ${l.ventas_meses?.[k] ?? 0}`).join("  ")}>
                      {l.ventas_12m}
                      {l.ventas_12m > 0 && <div className="text-[10px] text-suave">{l.ventas_meses.slice(-3).join(" · ")} (últ. 3 meses)</div>}
                    </td>
                    {verCostos && <td className="num px-3 py-2">{l.costo != null ? dinero(l.costo, "DOP") : "—"}</td>}
                    <td className="px-3 py-2 text-right">
                      {abierta && editar && !l.enviada ? (
                        <input type="number" min="1" className="campo w-20 text-right" defaultValue={l.cantidad} key={`${l.linea_id}-${l.cantidad}`}
                          onBlur={(e) => { const n = Number(e.target.value); if (n > 0 && n !== l.cantidad) cambiarLinea(l, n, l.notas); else e.target.value = l.cantidad; }} />
                      ) : <span className="tabular-nums">{l.cantidad}</span>}
                    </td>
                    <td className="px-3 py-2">
                      {abierta && editar && !l.enviada ? (
                        <input type="text" className="campo w-40" defaultValue={l.notas ?? ""} key={`n${l.linea_id}-${l.notas}`} placeholder="—"
                          onBlur={(e) => { if (e.target.value.trim() !== (l.notas ?? "")) cambiarLinea(l, l.cantidad, e.target.value); }} />
                      ) : (l.notas ?? "—")}
                    </td>
                    {respondieron.map((p) => {
                      const r = precioDe(l, p);
                      return (
                        <td key={p.id} className={`num px-3 py-2 ${mejor === p.id ? "bg-green-50 font-semibold text-ok" : ""}`}>
                          {corregirPrecios && !l.enviada ? (
                            <input type="number" min="0" step="0.01" className="campo w-24 text-right" defaultValue={r?.precio ?? ""} key={`${l.linea_id}-${p.id}-${r?.precio}`} placeholder="—"
                              onBlur={(e) => { const v = e.target.value === "" ? null : Number(e.target.value); if (v !== (r ? Number(r.precio) : null)) cambiarPrecio(l, p, v); }} />
                          ) : r ? dinero(r.precio, r.moneda) : <span className="text-suave">—</span>}
                          {r && !corregirPrecios && <div className="text-[10px] font-normal text-suave">total {dinero(l.cantidad * Number(r.precio), r.moneda)}</div>}
                          {r?.disponible != null && <div className="text-[10px] font-normal text-suave">disp. {r.disponible}</div>}
                          {r?.notas && <div className="text-[10px] font-normal text-suave">{r.notas}</div>}
                        </td>
                      );
                    })}
                    {abierta && editar && (
                      <td className="px-3 py-2 text-right">
                        {!l.enviada && <button className="btn-fantasma" title="Quitar de la lista" onClick={() => quitar(l)} disabled={!!ocupado}><Icono nombre="cerrar" /></button>}
                      </td>
                    )}
                  </tr>
                );
              })}
            </tbody>
            {respondieron.length > 0 && (
              <tfoot>
                <tr className="border-t border-borde bg-zinc-50 font-medium">
                  <td className="px-3 py-2.5" colSpan={verCostos ? 5 : 4}>Total por proveedor <span className="font-normal text-suave">(cantidad × precio de lo que cotizó)</span></td>
                  <td className="px-3 py-2.5 text-right tabular-nums">{lineas.reduce((s, l) => s + l.cantidad, 0)}</td>
                  <td />
                  {respondieron.map((p) => {
                    const rs = lineas.map((l) => [l, precioDe(l, p)]).filter(([, r]) => r);
                    return (
                      <td key={p.id} className="num whitespace-nowrap px-3 py-2.5">
                        {dinero(rs.reduce((s, [l, r]) => s + l.cantidad * Number(r.precio), 0), p.moneda)}
                        <div className="text-[10px] font-normal text-suave">{rs.length} de {lineas.length} piezas</div>
                      </td>
                    );
                  })}
                  {abierta && editar && <td />}
                </tr>
              </tfoot>
            )}
          </table>
        </section>
      )}

      {lineas.length > 0 && (
        <div className="grid gap-5 lg:grid-cols-2">
          <EnviarAProveedor cot={cot} lineas={lineas} proveedores={proveedores} empresa={empresa} />
          {verCostos && editar && lineas.some((l) => !l.enviada) && (
            <EnviarAlBackorder cot={cot} lineas={lineas.filter((l) => !l.enviada)} proveedores={proveedores} respuestas={respuestas}
              mejorDe={mejorDe} onEnviado={async (m) => { await cargar(); setExito(m); }} />
          )}
          {verCostos && editar && abierta && (
            <CargarRespuesta cot={cot} proveedores={proveedores} respondieron={respondieron}
              onCargado={async (m) => { await cargar(); setExito(m); }} />
          )}
        </div>
      )}
    </>
  );
}

/** Fase 2: cada pieza va al backorder del proveedor elegido (por defecto el del mejor precio o el único que respondió). */
function EnviarAlBackorder({ cot, lineas, proveedores, respuestas, mejorDe, onEnviado }) {
  const sugerido = (l) => {
    const rs = respuestas.filter((r) => r.linea_id === l.linea_id);
    if (rs.length === 1) return rs[0].proveedor_id;
    return mejorDe(l) ?? "";
  };
  const [eleccion, setEleccion] = useState({});
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const provDe = (l) => (eleccion[l.linea_id] !== undefined ? eleccion[l.linea_id] : sugerido(l));
  const listas = lineas.filter((l) => provDe(l) !== "" && provDe(l) !== "no");

  async function enviar() {
    setError(""); setOcupado(true);
    try {
      const r = await q(db.rpc("cotizacion_adjudicar", {
        p_cotizacion: cot.id,
        p_lineas: listas.map((l) => ({ linea_id: l.linea_id, proveedor_id: Number(provDe(l)) })),
      }));
      setEleccion({});
      await onEnviado(`${r.enviadas} pieza${r.enviadas === 1 ? "" : "s"} enviada${r.enviadas === 1 ? "" : "s"} al backorder${r.cotizacion_cerrada ? ". La cotización quedó cerrada: ya no le quedan piezas." : ""}`);
    } catch (e) { setError(e.message); } finally { setOcupado(false); }
  }

  return (
    <section className="tarjeta space-y-3 p-5 lg:col-span-2">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="font-semibold">Enviar al backorder</h2>
        <Enlace a="/compras/backorders" className="text-sm underline decoration-zinc-300 underline-offset-4">Ver backorders</Enlace>
      </div>
      <p className="text-sm text-suave">
        Elija a qué proveedor se le pide cada pieza (viene marcado el del mejor precio). Va a su backorder con la cantidad y el precio cotizado;
        lo que deje en «No enviar todavía» se queda en la cotización.
      </p>
      <MensajeError>{error}</MensajeError>
      <div className="overflow-x-auto rounded-md border border-borde">
        <table className="w-full text-sm">
          <tbody>
            {lineas.map((l) => {
              const v = provDe(l);
              const r = respuestas.find((x) => x.linea_id === l.linea_id && x.proveedor_id === Number(v));
              return (
                <tr key={l.linea_id} className="border-b border-borde last:border-0">
                  <td className="px-3 py-1.5 font-mono">{l.referencia}</td>
                  <td className="px-3 py-1.5">{l.nombre}</td>
                  <td className="px-3 py-1.5 text-right tabular-nums">{l.cantidad}</td>
                  <td className="px-3 py-1.5">
                    <select className="campo w-full min-w-44" value={v === "no" ? "" : v} onChange={(e) => setEleccion({ ...eleccion, [l.linea_id]: e.target.value === "" ? "no" : e.target.value })}>
                      <option value="">No enviar todavía</option>
                      {proveedores.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
                    </select>
                  </td>
                  <td className="num whitespace-nowrap px-3 py-1.5">{r ? dinero(r.precio, r.moneda) : v && v !== "no" ? <span className="text-suave">sin precio</span> : ""}</td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      <div className="flex justify-end">
        <button className="btn-primario" onClick={enviar} disabled={ocupado || listas.length === 0}>
          <Icono nombre="enviar" />{ocupado ? "Enviando…" : `Enviar ${listas.length} al backorder`}
        </button>
      </div>
    </section>
  );
}

/** Excel y WhatsApp para un proveedor. */
function EnviarAProveedor({ cot, lineas, proveedores, empresa }) {
  const [provId, setProvId] = useState("");
  const [error, setError] = useState("");
  const prov = proveedores.find((p) => String(p.id) === provId);
  const datos = () => ({ numero: cot.numero, empresa: empresa?.nombre, proveedor: prov, filas: lineas });

  async function excel() {
    setError("");
    try { await descargarExcelCotizacion(datos()); } catch (e) { setError(`No se pudo crear el Excel: ${e.message}`); }
  }
  async function whatsapp() {
    setError("");
    try {
      await descargarExcelCotizacion(datos());
      const dig = String(prov.telefono ?? "").replace(/\D/g, "");
      const numero = dig.length === 10 ? `1${dig}` : dig;
      window.open(`https://wa.me/${numero}?text=${encodeURIComponent(textoWhatsappCotizacion(datos()))}`, "_blank", "noopener");
    } catch (e) { setError(e.message); }
  }

  return (
    <section className="tarjeta space-y-3 p-5">
      <h2 className="font-semibold">Enviar a un proveedor</h2>
      <p className="text-sm text-suave">El Excel lleva las piezas, las cantidades y el código de ese proveedor; él llena Precio y Disponible y lo devuelve igual.</p>
      <MensajeError>{error}</MensajeError>
      <select className="campo w-full" value={provId} onChange={(e) => setProvId(e.target.value)}>
        <option value="">Elija el proveedor…</option>
        {proveedores.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.moneda === "USD" ? " · USD" : ""}</option>)}
      </select>
      {proveedores.length === 0 && <div className="text-sm text-suave">No hay proveedores. <Enlace a="/compras/proveedores" className="underline">Agregue uno</Enlace>.</div>}
      <div className="flex flex-wrap gap-2">
        <button className="btn-secundario" onClick={excel} disabled={!prov}><Icono nombre="descargar" />Descargar Excel</button>
        <button className="btn-primario" onClick={whatsapp} disabled={!prov}><Icono nombre="enviar" />WhatsApp</button>
      </div>
      {prov && !prov.telefono && <div className="text-xs text-aviso">Este proveedor no tiene teléfono: WhatsApp se abrirá para que elija el chat.</div>}
      <div className="text-xs text-suave">WhatsApp: se descarga el Excel y se abre el chat con la lista; adjunte el archivo descargado.</div>
    </section>
  );
}

/** Carga el Excel que devolvió el proveedor. */
function CargarRespuesta({ cot, proveedores, respondieron, onCargado }) {
  const [provId, setProvId] = useState("");
  const [archivo, setArchivo] = useState(null);
  const [error, setError] = useState("");
  const [resultado, setResultado] = useState(null);
  const [ocupado, setOcupado] = useState(false);
  const prov = proveedores.find((p) => String(p.id) === provId);
  const yaRespondio = prov && respondieron.some((p) => p.id === prov.id);

  async function cargar() {
    setError(""); setResultado(null); setOcupado(true);
    try {
      const { filas, errores } = leerRespuestaCotizacion(await celdasDeExcel(await archivo.arrayBuffer()));
      if (errores.length) throw new Error(errores.join(" "));
      const r = await q(db.rpc("cotizacion_respuesta_cargar", { p_cotizacion: cot.id, p_proveedor: prov.id, p_filas: filas }));
      setResultado(r);
      setArchivo(null);
      await onCargado(`Respuesta de ${prov.nombre}: ${r.cargadas} precio${r.cargadas === 1 ? "" : "s"} cargado${r.cargadas === 1 ? "" : "s"}`);
    } catch (e) { setError(e.message); } finally { setOcupado(false); }
  }

  return (
    <section className="tarjeta space-y-3 p-5">
      <h2 className="font-semibold">Cargar la respuesta del proveedor</h2>
      <p className="text-sm text-suave">Suba el Excel que devolvió: se lee por Referencia o por su Código. Si ya había cargado uno de ese proveedor, lo reemplaza.</p>
      <MensajeError>{error}</MensajeError>
      <select className="campo w-full" value={provId} onChange={(e) => { setProvId(e.target.value); setResultado(null); }}>
        <option value="">¿De qué proveedor es?</option>
        {proveedores.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
      </select>
      <ElegirArchivo archivo={archivo} onElegir={setArchivo} />
      {yaRespondio && <div className="text-xs text-aviso">Ya hay precios de {prov.nombre}: se reemplazan con este archivo.</div>}
      <div className="flex justify-end">
        <button className="btn-primario" onClick={cargar} disabled={!prov || !archivo || ocupado}><Icono nombre="subir" />{ocupado ? "Leyendo…" : "Cargar respuesta"}</button>
      </div>
      {resultado && (
        <div className="space-y-1 rounded-md border border-borde p-3 text-sm">
          <div>{resultado.cargadas} con precio{resultado.sin_precio > 0 && ` · ${resultado.sin_precio} sin precio (no las cotizó)`}{resultado.codigos > 0 && ` · ${resultado.codigos} código${resultado.codigos === 1 ? "" : "s"} del proveedor guardado${resultado.codigos === 1 ? "" : "s"}`}</div>
          {resultado.no_encontradas.length > 0 && (
            <div className="text-aviso">No están en esta cotización ({resultado.no_encontradas.length}): <span className="font-mono">{resultado.no_encontradas.join(", ")}</span></div>
          )}
        </div>
      )}
    </section>
  );
}
