import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace } from "../lib/ruta";
import { METODOS, dia, hoyRD, numeroDoc, pct, rd, sumarDias } from "../lib/formato";
import { Aviso, Campo, Cargando, EstadoPago, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

// Resumen de finanzas (permiso 'finanzas'): métricas del período, avisos de facturas vencidas y
// gráfico de ventas por día. Reportes: el mismo cálculo (finanzas_resumen) con fechas libres y tablas.

function periodo(clave) {
  const hoy = hoyRD();
  const [a, m] = hoy.split("-").map(Number);
  const primero = `${a}-${String(m).padStart(2, "0")}-01`;
  if (clave === "hoy") return [hoy, hoy];
  if (clave === "7") return [sumarDias(hoy, -6), hoy];
  if (clave === "mes") return [primero, hoy];
  if (clave === "anterior") {
    const fin = sumarDias(primero, -1);
    return [`${fin.slice(0, 8)}01`, fin];
  }
  return [`${a}-01-01`, hoy];
}

function useResumen(desde, hasta) {
  const [r, setR] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    setR(null); setError("");
    if (!desde || !hasta) return;
    q(db.rpc("finanzas_resumen", { p_desde: desde, p_hasta: hasta })).then(setR).catch((e) => setError(e.message));
  }, [desde, hasta]);
  return [r, error];
}

export function Resumen() {
  const { puede } = useSesion();
  const [p, setP] = useState("mes");
  const [desde, hasta] = periodo(p);
  const [r, error] = useResumen(desde, hasta);
  const [vencidas, setVencidas] = useState(null);

  useEffect(() => {
    q(db.from("vista_facturas").select("*").eq("estado_pago", "vencida").order("vence").limit(8)).then(setVencidas).catch(() => setVencidas([]));
  }, []);

  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para ver el resumen de finanzas">Pida al administrador el permiso «Reportes, cuentas y crédito».</Vacio>;

  return (
    <>
      <Titulo antetitulo="Finanzas">Resumen</Titulo>
      <Pildoras valor={p} onCambiar={setP} opciones={[["hoy", "Hoy"], ["7", "Últimos 7 días"], ["mes", "Este mes"], ["anterior", "Mes pasado"], ["anio", "Este año"]]} />
      <MensajeError>{error}</MensajeError>

      {r && Number(r.facturas_vencidas) > 0 && (
        <Aviso tono="error" titulo={`${r.facturas_vencidas} factura${r.facturas_vencidas === 1 ? "" : "s"} vencida${r.facturas_vencidas === 1 ? "" : "s"} por ${rd(r.vencido)}`}
          acciones={<Enlace a="/finanzas/cobrar" className="btn-secundario py-1">Ver cuentas por cobrar</Enlace>}>
          Clientes a crédito que pasaron la fecha de pago.
        </Aviso>
      )}

      {!r ? (!error && <Cargando />) : (
        <>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Ventas" valor={rd(r.ventas)} detalle={[Number(r.itbis) > 0 && `Incluye ITBIS ${rd(r.itbis)}`, Number(r.notas_credito) > 0 ? `Netas ${rd(r.ventas_netas)} · notas de crédito ${rd(r.notas_credito)}` : `${r.facturas} factura${r.facturas === 1 ? "" : "s"} · ticket promedio ${rd(r.ticket_promedio)}`].filter(Boolean).join(" · ")} />
            <Metrica titulo="Cobrado" valor={rd(r.cobrado)} detalle={Object.entries(r.cobrado_metodo ?? {}).map(([k, v]) => `${METODOS[k]} ${rd(v)}`).join(" · ") || "Sin cobros"} />
            <Metrica titulo="Gastos" valor={rd(r.gastos)} detalle={r.gastos_categoria?.[0] ? `Mayor: ${r.gastos_categoria[0].categoria}` : "Sin gastos"} />
            {r.utilidad_bruta != null
              ? <Metrica titulo="Utilidad bruta" valor={rd(r.utilidad_bruta)} tono={r.utilidad_bruta < 0 ? "text-error" : ""}
                  detalle={`${r.ventas > 0 ? `Margen ${pct((r.utilidad_bruta / r.ventas) * 100)} · ` : ""}después de gastos ${rd(r.utilidad_bruta - r.gastos)}`} />
              : <Metrica titulo="Resultado de caja" valor={rd(r.cobrado - r.gastos)} detalle="Cobrado − gastos" />}
          </div>
          <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Por cobrar (total)" valor={rd(r.por_cobrar)} detalle={<Enlace a="/finanzas/cobrar" className="underline underline-offset-4">Cuentas por cobrar</Enlace>} />
            <Metrica titulo="Vencido" valor={rd(r.vencido)} tono={r.vencido > 0 ? "text-error" : ""} detalle={`${r.facturas_vencidas} factura${r.facturas_vencidas === 1 ? "" : "s"}`} />
            <Metrica titulo="Ventas a crédito" valor={rd(r.ventas_credito)} detalle={`Contado ${rd(r.ventas_contado)}`} />
            <Metrica titulo="Unidades vendidas" valor={Number(r.unidades).toLocaleString("es-DO")} detalle={`Descuentos dados ${rd(r.descuentos)}`} />
          </div>

          {p !== "hoy" && <section className="tarjeta mt-4 p-4"><GraficoDias dias={r.por_dia} /></section>}

          <div className="mt-4 grid gap-4 lg:grid-cols-2">
            <section className="tarjeta overflow-hidden">
              <h2 className="flex items-center justify-between border-b border-borde px-4 py-3 font-medium">Facturas vencidas
                <Enlace a="/finanzas/facturas?estado=vencida" className="text-sm font-normal underline underline-offset-4">Ver todas</Enlace></h2>
              {!vencidas ? <Cargando /> : vencidas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">No hay facturas vencidas.</p> : (
                <table className="w-full text-sm"><tbody>
                  {vencidas.map((f) => (
                    <tr key={f.id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><Enlace a={`/facturas/${f.id}`} className="font-mono underline underline-offset-4">{numeroDoc("F", f.numero)}</Enlace></td>
                      <td className="px-4 py-2"><Enlace a={`/finanzas/clientes/${f.cliente_id}`} className="hover:underline">{f.cliente_nombre}</Enlace><div className="text-xs text-suave">Venció {dia(f.vence)}</div></td>
                      <td className="px-4 py-2"><EstadoPago estado="vencida" dias={f.dias_vencida} /></td>
                      <td className="num px-4 py-2 font-medium">{rd(f.saldo)}</td>
                    </tr>
                  ))}
                </tbody></table>
              )}
            </section>
            <TopClientes filas={r.top_clientes} />
          </div>
        </>
      )}
    </>
  );
}

/** Ventas por día: una serie (sin leyenda; el título la nombra), barras finas, tooltip por barra y tabla. */
function GraficoDias({ dias }) {
  const [hover, setHover] = useState(null);
  const [tabla, setTabla] = useState(false);
  // Muchos días: se agrupan por mes para que las barras no queden de un píxel.
  const filas = dias.length > 62 ? Object.values(dias.reduce((acc, d) => {
    const k = d.dia.slice(0, 7);
    acc[k] ??= { dia: k, ventas: 0, cobrado: 0, gastos: 0, mes: true };
    acc[k].ventas += Number(d.ventas); acc[k].cobrado += Number(d.cobrado); acc[k].gastos += Number(d.gastos);
    return acc;
  }, {})) : dias.map((d) => ({ ...d, ventas: Number(d.ventas), cobrado: Number(d.cobrado), gastos: Number(d.gastos) }));
  const max = Math.max(...filas.map((d) => d.ventas), 1);
  const etiqueta = (d) => (d.mes ? new Date(`${d.dia}-15T12:00:00Z`).toLocaleDateString("es-DO", { month: "short", year: "2-digit", timeZone: "UTC" }) : dia(d.dia).slice(0, 5));
  const cada = Math.ceil(filas.length / 10);

  return (
    <>
      <div className="mb-3 flex items-center justify-between">
        <h2 className="font-medium">Ventas por {filas[0]?.mes ? "mes" : "día"}</h2>
        <button className="btn-fantasma py-1 text-xs" onClick={() => setTabla(!tabla)}>{tabla ? "Ver gráfico" : "Ver como tabla"}</button>
      </div>
      {tabla ? (
        <div className="max-h-72 overflow-auto">
          <table className="w-full text-sm">
            <thead className="sticky top-0 bg-superficie"><tr className="text-left"><th className="rotulo py-1">Fecha</th><th className="rotulo py-1 text-right">Ventas</th><th className="rotulo py-1 text-right">Cobrado</th><th className="rotulo py-1 text-right">Gastos</th></tr></thead>
            <tbody>{filas.map((d) => <tr key={d.dia} className="border-t border-borde"><td className="py-1">{etiqueta(d)}</td><td className="num py-1">{rd(d.ventas)}</td><td className="num py-1">{rd(d.cobrado)}</td><td className="num py-1">{rd(d.gastos)}</td></tr>)}</tbody>
          </table>
        </div>
      ) : (
        <div className="relative">
          <div className="absolute inset-x-0 top-0 border-t border-dashed border-zinc-200 text-[10px] text-suave"><span className="bg-superficie pr-1">{rd(max)}</span></div>
          <div className="flex h-48 items-end gap-0.5 border-b border-zinc-300 pt-4" onMouseLeave={() => setHover(null)}>
            {filas.map((d, i) => (
              <div key={d.dia} className="group relative flex h-full flex-1 items-end justify-center" onMouseEnter={() => setHover(i)}
                   tabIndex={0} onFocus={() => setHover(i)} aria-label={`${etiqueta(d)}: ventas ${rd(d.ventas)}`}>
                <div className={`w-full max-w-6 rounded-t ${hover === i ? "bg-zinc-600" : "bg-zinc-800"}`} style={{ height: `${(d.ventas / max) * 100}%`, minHeight: d.ventas > 0 ? 2 : 0 }} />
                {hover === i && (
                  <div className={`pointer-events-none absolute bottom-full z-10 mb-1 w-44 rounded-md border border-borde bg-superficie p-2 text-xs shadow-lg ${i > filas.length / 2 ? "right-0" : "left-0"}`}>
                    <div className="mb-1 font-medium">{d.mes ? etiqueta(d) : dia(d.dia)}</div>
                    <div className="flex justify-between"><span className="text-suave">Ventas</span><b className="tabular-nums">{rd(d.ventas)}</b></div>
                    <div className="flex justify-between"><span className="text-suave">Cobrado</span><span className="tabular-nums">{rd(d.cobrado)}</span></div>
                    <div className="flex justify-between"><span className="text-suave">Gastos</span><span className="tabular-nums">{rd(d.gastos)}</span></div>
                  </div>
                )}
              </div>
            ))}
          </div>
          <div className="mt-1 flex gap-0.5 text-[10px] text-suave">
            {filas.map((d, i) => <div key={d.dia} className="flex-1 truncate text-center">{i % cada === 0 ? etiqueta(d) : ""}</div>)}
          </div>
        </div>
      )}
    </>
  );
}

function TopClientes({ filas }) {
  return (
    <section className="tarjeta overflow-hidden">
      <h2 className="border-b border-borde px-4 py-3 font-medium">Mejores clientes del período</h2>
      {filas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">Sin ventas en el período.</p> : (
        <table className="w-full text-sm"><tbody>
          {filas.map((c, i) => (
            <tr key={c.cliente_id} className="border-b border-borde last:border-0">
              <td className="w-8 px-4 py-2 text-suave tabular-nums">{i + 1}</td>
              <td className="px-2 py-2"><Enlace a={`/finanzas/clientes/${c.cliente_id}`} className="hover:underline">{c.nombre}</Enlace><div className="text-xs text-suave">{c.facturas} factura{c.facturas === 1 ? "" : "s"}</div></td>
              <td className="num px-4 py-2 font-medium">{rd(c.total)}</td>
            </tr>
          ))}
        </tbody></table>
      )}
    </section>
  );
}

/** Reportes con fechas libres: ventas, cobros, gastos, utilidad, mejores clientes y artículos. */
export function Reportes() {
  const { puede, articulo, empresa } = useSesion();
  const [inicio, fin] = periodo("mes");
  const [desde, setDesde] = useState(inicio);
  const [hasta, setHasta] = useState(fin);
  const [r, error] = useResumen(desde, hasta);
  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para ver los reportes" />;

  return (
    <>
      <Titulo antetitulo="Finanzas" acciones={<button className="btn-secundario no-imprimir" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>}>Reportes</Titulo>
      <section className="tarjeta no-imprimir mb-4 flex flex-wrap items-end gap-3 p-4">
        <Campo etiqueta="Desde"><input type="date" className="campo" value={desde} onChange={(e) => setDesde(e.target.value)} /></Campo>
        <Campo etiqueta="Hasta"><input type="date" className="campo" value={hasta} onChange={(e) => setHasta(e.target.value)} /></Campo>
        <div className="flex flex-wrap gap-1.5 pb-1">
          {[["mes", "Este mes"], ["anterior", "Mes pasado"], ["anio", "Este año"]].map(([k, t]) => (
            <button key={k} className="rounded-full bg-zinc-100 px-3 py-1 text-sm hover:bg-zinc-200" onClick={() => { const [a, b] = periodo(k); setDesde(a); setHasta(b); }}>{t}</button>
          ))}
        </div>
      </section>
      <p className="mb-3 hidden text-sm print:block">{empresa.nombre} · del {dia(desde)} al {dia(hasta)}</p>
      <MensajeError>{error}</MensajeError>
      {!r ? (!error && <Cargando />) : (
        <div className="space-y-4">
          <section className="tarjeta overflow-hidden">
            <h2 className="border-b border-borde px-4 py-3 font-medium">Estado de resultados (simple)</h2>
            <table className="w-full text-sm"><tbody>
              <Fila t="Ventas facturadas (sin anuladas)" v={r.ventas} fuerte />
              <Fila t="  De contado" v={r.ventas_contado} suave />
              <Fila t="  A crédito" v={r.ventas_credito} suave />
              <Fila t="  Descuentos dados a clientes" v={r.descuentos} suave />
              {Number(r.itbis) > 0 && <Fila t="  ITBIS facturado (se paga a la DGII, no es ingreso)" v={-r.itbis} suave />}
              <Fila t={`  Notas de crédito (${r.notas_credito_cantidad ?? 0})${Number(r.itbis_notas_credito) > 0 ? " sin su ITBIS" : ""}`} v={-(r.notas_credito - (r.itbis_notas_credito ?? 0))} suave />
              <Fila t={Number(r.itbis) > 0 ? "Ventas netas (sin ITBIS)" : "Ventas netas"} v={r.ventas_netas} fuerte />
              {r.costo_ventas != null && <Fila t="Costo de lo vendido" v={-r.costo_ventas} />}
              {r.utilidad_bruta != null && <Fila t="Utilidad bruta" v={r.utilidad_bruta} fuerte />}
              <Fila t="Gastos" v={-r.gastos} />
              {r.utilidad_bruta != null && <Fila t="Resultado (utilidad bruta − gastos)" v={r.utilidad_bruta - r.gastos} fuerte />}
              <Fila t="Cobrado en el período" v={r.cobrado} />
              <Fila t="Por cobrar hoy (todas las fechas)" v={r.por_cobrar} />
              <Fila t="  Vencido" v={r.vencido} suave />
            </tbody></table>
            {Number(r.lineas_sin_costo) > 0 && <p className="border-t border-borde px-4 py-2 text-xs text-aviso">{r.lineas_sin_costo} línea(s) vendida(s) sin costo registrado: la utilidad sale mayor de lo real.</p>}
            {!puede("costos") && <p className="border-t border-borde px-4 py-2 text-xs text-suave">El costo y la utilidad se ven con el permiso de costos.</p>}
          </section>

          <section className="tarjeta p-4"><GraficoDias dias={r.por_dia} /></section>

          <div className="grid gap-4 lg:grid-cols-2">
            <TopClientes filas={r.top_clientes} />
            <section className="tarjeta overflow-hidden">
              <h2 className="border-b border-borde px-4 py-3 font-medium">{articulo.plural} más vendid{articulo.singular.toLowerCase().endsWith("a") ? "as" : "os"}</h2>
              {r.top_piezas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">Sin ventas en el período.</p> : (
                <table className="w-full text-sm"><tbody>
                  {r.top_piezas.map((p) => (
                    <tr key={p.pieza_id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><Enlace a={`/inventario/pieza/${p.pieza_id}`} className="font-mono underline decoration-zinc-300 underline-offset-4">{p.referencia}</Enlace><div className="text-xs text-suave">{p.nombre}</div></td>
                      <td className="px-4 py-2 text-right tabular-nums">{p.cantidad} unid.</td>
                      <td className="num px-4 py-2 font-medium">{rd(p.total)}</td>
                    </tr>
                  ))}
                </tbody></table>
              )}
            </section>
            <section className="tarjeta overflow-hidden">
              <h2 className="border-b border-borde px-4 py-3 font-medium">Gastos por categoría</h2>
              {r.gastos_categoria.length === 0 ? <p className="px-4 py-6 text-sm text-suave">Sin gastos en el período.</p> : (
                <table className="w-full text-sm"><tbody>
                  {r.gastos_categoria.map((g) => (
                    <tr key={g.categoria} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2">{g.categoria}</td>
                      <td className="px-4 py-2 text-right text-suave tabular-nums">{r.gastos > 0 ? pct((g.total / r.gastos) * 100) : ""}</td>
                      <td className="num px-4 py-2 font-medium">{rd(g.total)}</td>
                    </tr>
                  ))}
                </tbody></table>
              )}
            </section>
            <section className="tarjeta overflow-hidden">
              <h2 className="border-b border-borde px-4 py-3 font-medium">Cobrado por forma de pago</h2>
              {Object.keys(r.cobrado_metodo ?? {}).length === 0 ? <p className="px-4 py-6 text-sm text-suave">Sin cobros en el período.</p> : (
                <table className="w-full text-sm"><tbody>
                  {Object.entries(r.cobrado_metodo).map(([k, v]) => (
                    <tr key={k} className="border-b border-borde last:border-0"><td className="px-4 py-2">{METODOS[k]}</td><td className="num px-4 py-2 font-medium">{rd(v)}</td></tr>
                  ))}
                </tbody></table>
              )}
            </section>
          </div>
        </div>
      )}
    </>
  );
}

function Fila({ t, v, fuerte, suave }) {
  return (
    <tr className={`border-b border-borde last:border-0 ${fuerte ? "font-semibold" : ""} ${suave ? "text-suave" : ""}`}>
      <td className="whitespace-pre px-4 py-2">{t}</td>
      <td className={`num px-4 py-2 ${Number(v) < 0 ? "text-error" : ""}`}>{rd(v)}</td>
    </tr>
  );
}
