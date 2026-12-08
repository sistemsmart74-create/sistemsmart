import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { METODOS, dia, fecha, hoyRD, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Metrica, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

// CUADRE Y CIERRE DE CAJA DIARIO: ventas del día (contado / crédito), cobros por forma de pago y notas de
// crédito; lo esperado en cuatro formas (efectivo, transferencia, tarjeta, notas de crédito) contra lo contado.
// El cierre se guarda (caja_cerrar), uno por día; solo el administrador lo anula para rehacerlo.

const FORMAS = [
  ["efectivo", "Efectivo", "Cobros en efectivo menos devoluciones de dinero en efectivo"],
  ["transferencia", "Transferencia", "Incluye cheques y otros medios"],
  ["tarjeta", "Tarjeta", "Débito y crédito"],
  ["notas_credito", "Notas de crédito", "Emitidas en el día"],
];
const n = (v) => Number(v ?? 0);
const hora = (d) => new Intl.DateTimeFormat("es-DO", { timeZone: "America/Santo_Domingo", hour: "numeric", minute: "2-digit" }).format(new Date(d));
const cero = (v) => Math.abs(v) < 0.005;
const tonoDif = (v) => (cero(v) ? "text-ok" : v > 0 ? "text-aviso" : "text-error");
const textoDif = (v) => (cero(v) ? "Cuadra" : v > 0 ? `Sobra ${rd(v)}` : `Falta ${rd(-v)}`);

/** Cuadre de caja de un día y su cierre. */
export function CuadreCaja() {
  const { puede, perfil } = useSesion();
  const { params } = useRuta();
  const [dia_, setDia] = useState(params.get("fecha") ?? hoyRD());
  const [r, setR] = useState(null);
  const [error, setError] = useState("");
  const [recarga, setRecarga] = useState(0);
  const [contado, setContado] = useState({ efectivo: "", transferencia: "", tarjeta: "", notas_credito: "" });
  const [notas, setNotas] = useState("");
  const [guardando, setGuardando] = useState(false);
  const [listo, setListo] = useState("");

  useEffect(() => {
    setR(null); setError("");
    q(db.rpc("caja_cuadre", { p_fecha: dia_ })).then((x) => {
      setR(x);
      setContado({ efectivo: "", transferencia: "", tarjeta: "", notas_credito: x.formas.notas_credito ? String(x.formas.notas_credito) : "" });
    }).catch((e) => setError(e.message));
  }, [dia_, recarga]);

  if (!puede("facturar", "cobros", "finanzas")) return <Vacio titulo="No tiene permiso para el cuadre de caja" />;

  const cierre = r?.cierre ?? null;
  const formas = r?.formas ?? {};
  const esperadoTotal = FORMAS.reduce((s, [k]) => s + n(formas[k]), 0);
  const contadoTotal = FORMAS.reduce((s, [k]) => s + n(contado[k]), 0);
  const cambioDespues = cierre && FORMAS.some(([k]) => !cero(n(cierre.sistema?.formas?.[k]) - n(formas[k])));

  async function cerrar(e) {
    e.preventDefault(); setError(""); setListo("");
    if (FORMAS.some(([k]) => contado[k] !== "" && !(Number(contado[k]) >= 0))) return setError("Revise lo contado: solo números, sin negativos.");
    const dif = contadoTotal - esperadoTotal;
    if (!confirm(`¿Cerrar la caja del ${dia(dia_)}?\n\nEsperado: ${rd(esperadoTotal)}\nContado: ${rd(contadoTotal)}\n${textoDif(dif)}\n\nDespués solo el administrador puede anular el cierre.`)) return;
    setGuardando(true);
    try {
      const x = await q(db.rpc("caja_cerrar", {
        p_fecha: dia_, p_contado: Object.fromEntries(FORMAS.map(([k]) => [k, contado[k] === "" ? 0 : Number(contado[k])])), p_notas: notas || null,
      }));
      setListo(`Caja cerrada. ${textoDif(Number(x.diferencia))}.`);
      setNotas("");
      setRecarga((v) => v + 1);
    } catch (err) { setError(err.message); }
    finally { setGuardando(false); }
  }

  async function anular() {
    const motivo = prompt(`Motivo para anular el cierre del ${dia(dia_)}:`);
    if (motivo == null) return;
    setError("");
    try { await q(db.rpc("caja_cierre_anular", { p_id: cierre.id, p_motivo: motivo })); setListo("Cierre anulado: puede cerrar de nuevo."); setRecarga((v) => v + 1); }
    catch (e) { setError(e.message); }
  }

  // Desglose de cobros por método (cheque y otros se ven aparte aunque sumen en Transferencia).
  const porMetodo = Object.entries((r?.cobros ?? []).reduce((a, c) => ({ ...a, [c.metodo]: (a[c.metodo] ?? 0) + n(c.monto) }), {}));
  const reembolsos = (r?.notas_credito ?? []).filter((x) => x.destino === "reembolso" && n(x.reembolsado) > 0);

  return (
    <>
      <Titulo antetitulo="Ventas · Facturación" acciones={<>
        <button className="btn-secundario no-imprimir" onClick={() => window.print()} disabled={!r}><Icono nombre="imprimir" />Imprimir</button>
        <button className="btn-secundario no-imprimir" onClick={() => ir("/finanzas/cierres-caja")}><Icono nombre="lista" />Cierres anteriores</button>
      </>}>Cuadre y cierre de caja</Titulo>

      <div className="no-imprimir mb-4 flex flex-wrap items-end gap-3">
        <Campo etiqueta="Día"><input type="date" className="campo" value={dia_} max={hoyRD()} onChange={(e) => e.target.value && setDia(e.target.value)} /></Campo>
        <button className="btn-fantasma" onClick={() => setRecarga((v) => v + 1)}>Actualizar</button>
      </div>
      <p className="solo-imprimir mb-4 text-sm">Día: <b>{dia(dia_)}</b> · impreso {fecha(new Date())}</p>
      <MensajeError>{error}</MensajeError>
      {listo && <Aviso tono="ok">{listo}</Aviso>}

      {!r ? (!error && <Cargando />) : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Ventas del día" valor={rd(r.ventas.total)} detalle={`${r.ventas.cantidad} factura${r.ventas.cantidad === 1 ? "" : "s"}`} />
            <Metrica titulo="Al contado" valor={rd(r.ventas.contado)} detalle={`${r.ventas.contado_n} factura${r.ventas.contado_n === 1 ? "" : "s"}`} />
            <Metrica titulo="A crédito" valor={rd(r.ventas.credito)} detalle={`${r.ventas.credito_n} factura${r.ventas.credito_n === 1 ? "" : "s"} · van a cuentas por cobrar`} />
            <Metrica titulo="Cobrado en el día" valor={rd(r.cobrado.total)} detalle={`Ventas de hoy ${rd(r.cobrado.ventas_hoy)} · abonos ${rd(r.cobrado.abonos)}`} />
          </div>

          {cierre && (
            <Aviso tono={cero(n(cierre.diferencia)) ? "ok" : "aviso"} icono="candado" titulo={`Caja cerrada · ${textoDif(n(cierre.diferencia))}`}
              acciones={perfil?.es_admin && <button className="btn-secundario no-imprimir py-1.5" onClick={anular}>Anular cierre</button>}>
              Cerró {cierre.cerrado_nombre ?? "—"} el {fecha(cierre.cerrado_en)}.{cierre.notas && <> Nota: {cierre.notas}</>}
              {cambioDespues && <div className="mt-1 font-medium">Después del cierre hubo movimientos en este día: lo esperado de hoy ya no es igual a lo cerrado.</div>}
            </Aviso>
          )}

          <form onSubmit={cerrar} className="tarjeta mb-6 overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                <th className="rotulo px-4 py-2.5">Forma de pago</th>
                <th className="rotulo px-4 py-2.5 text-right">Esperado (sistema)</th>
                <th className="rotulo px-4 py-2.5 text-right">Contado</th>
                <th className="rotulo px-4 py-2.5 text-right">Diferencia</th>
              </tr></thead>
              <tbody>
                {FORMAS.map(([k, t, ayuda]) => {
                  const esp = cierre ? n(cierre.sistema?.formas?.[k]) : n(formas[k]);
                  const con = cierre ? n(cierre.contado?.[k]) : n(contado[k]);
                  const vacio = !cierre && contado[k] === "";
                  return (
                    <tr key={k} className="border-b border-borde">
                      <td className="px-4 py-3"><div className="font-medium">{t}</div><div className="text-xs text-suave">{ayuda}</div></td>
                      <td className="num px-4 py-3 font-medium">{rd(esp)}</td>
                      <td className="px-4 py-3 text-right">
                        {cierre ? <span className="tabular-nums">{rd(con)}</span> : (
                          <input className="campo ml-auto w-36 text-right tabular-nums" inputMode="decimal" value={contado[k]} placeholder="0.00"
                            onChange={(e) => setContado((c) => ({ ...c, [k]: e.target.value }))} aria-label={`Contado en ${t}`} />
                        )}
                      </td>
                      <td className={`num px-4 py-3 font-medium ${vacio ? "text-zinc-300" : tonoDif(con - esp)}`}>{vacio ? "—" : textoDif(con - esp)}</td>
                    </tr>
                  );
                })}
                <tr className="bg-zinc-50 font-semibold">
                  <td className="px-4 py-3">Total</td>
                  <td className="num px-4 py-3">{rd(cierre ? FORMAS.reduce((s, [k]) => s + n(cierre.sistema?.formas?.[k]), 0) : esperadoTotal)}</td>
                  <td className="num px-4 py-3">{rd(cierre ? FORMAS.reduce((s, [k]) => s + n(cierre.contado?.[k]), 0) : contadoTotal)}</td>
                  <td className={`num px-4 py-3 ${tonoDif(cierre ? n(cierre.diferencia) : contadoTotal - esperadoTotal)}`}>
                    {textoDif(cierre ? n(cierre.diferencia) : contadoTotal - esperadoTotal)}
                  </td>
                </tr>
              </tbody>
            </table>
            {!cierre && (
              <div className="no-imprimir flex flex-wrap items-end gap-3 border-t border-borde p-4">
                <Campo etiqueta="Nota del cierre (opcional)" className="min-w-64 flex-1"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Ej.: faltante de 50 por cambio" /></Campo>
                <button className="btn-primario" disabled={guardando}><Icono nombre="candado" />{guardando ? "Cerrando…" : `Cerrar caja del ${dia(dia_)}`}</button>
              </div>
            )}
          </form>

          <div className="mb-6 grid gap-4 lg:grid-cols-2">
            <section className="tarjeta overflow-x-auto">
              <h2 className="border-b border-borde px-4 py-2.5 font-semibold">Cobros por forma de pago</h2>
              {porMetodo.length === 0 && reembolsos.length === 0 ? <p className="px-4 py-6 text-center text-sm text-suave">Sin cobros en el día.</p> : (
                <table className="w-full text-sm"><tbody>
                  {porMetodo.map(([m, v]) => (
                    <tr key={m} className="border-b border-borde last:border-0"><td className="px-4 py-2">{METODOS[m] ?? m}</td><td className="num px-4 py-2">{rd(v)}</td></tr>
                  ))}
                  {reembolsos.map((x) => (
                    <tr key={`r${x.id}`} className="border-b border-borde last:border-0 text-error">
                      <td className="px-4 py-2">Devolución de dinero {numeroDoc("NC", x.numero)} ({METODOS[x.reembolso_metodo] ?? x.reembolso_metodo})</td>
                      <td className="num px-4 py-2">−{rd(x.reembolsado)}</td>
                    </tr>
                  ))}
                </tbody></table>
              )}
            </section>
            <section className="tarjeta overflow-x-auto">
              <h2 className="border-b border-borde px-4 py-2.5 font-semibold">Notas de crédito del día</h2>
              {r.notas_credito.length === 0 ? <p className="px-4 py-6 text-center text-sm text-suave">Sin notas de crédito.</p> : (
                <table className="w-full text-sm"><tbody>
                  {r.notas_credito.map((x) => (
                    <tr key={x.id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><Enlace a={`/ventas/notas-credito/${x.id}`} className="font-mono underline underline-offset-4">{numeroDoc("NC", x.numero)}</Enlace>
                        <div className="text-xs text-suave">{x.cliente} · factura {numeroDoc("F", x.factura)}</div></td>
                      <td className="px-4 py-2 text-xs">{x.destino === "reembolso" ? "Devolución de dinero" : "Queda a favor"}</td>
                      <td className="num px-4 py-2">{rd(x.monto)}</td>
                    </tr>
                  ))}
                </tbody></table>
              )}
            </section>
          </div>

          <h2 className="mb-2 text-lg font-semibold">Facturas del día ({r.facturas.length})</h2>
          {r.facturas.length === 0 ? <div className="tarjeta mb-6"><Vacio icono="recibo" titulo="Sin facturas este día" /></div> : (
            <section className="tarjeta mb-6 overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  {["Factura", "Hora", "Cliente", "NCF", "Condición"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                  <th className="rotulo px-4 py-2.5 text-right">Total</th>
                </tr></thead>
                <tbody>
                  {r.facturas.map((f) => (
                    <tr key={f.id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><Enlace a={`/facturas/${f.id}`} className="font-mono underline underline-offset-4">{numeroDoc("F", f.numero)}</Enlace></td>
                      <td className="whitespace-nowrap px-4 py-2 tabular-nums">{hora(f.hora)}</td>
                      <td className="px-4 py-2">{f.cliente}</td>
                      <td className="px-4 py-2 font-mono text-xs">{f.ncf ?? "—"}</td>
                      <td className="px-4 py-2"><Insignia tono={f.condicion === "credito" ? "aviso" : "gris"}>{f.condicion === "credito" ? "Crédito" : "Contado"}</Insignia></td>
                      <td className="num px-4 py-2 font-medium">{rd(f.total)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}

          <h2 className="mb-2 text-lg font-semibold">Cobros del día ({r.cobros.length})</h2>
          {r.cobros.length === 0 ? <div className="tarjeta"><Vacio icono="dinero" titulo="Sin cobros este día" /></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  {["Recibo", "Cliente", "Forma de pago", "Cuenta", "De"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                  <th className="rotulo px-4 py-2.5 text-right">Monto</th>
                </tr></thead>
                <tbody>
                  {r.cobros.map((c) => (
                    <tr key={c.id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><Enlace a={`/finanzas/cobros/${c.id}`} className="font-mono underline underline-offset-4">{numeroDoc("R", c.numero)}</Enlace></td>
                      <td className="px-4 py-2">{c.cliente}</td>
                      <td className="px-4 py-2">{METODOS[c.metodo] ?? c.metodo}{c.referencia && <div className="text-xs text-suave">{c.referencia}</div>}</td>
                      <td className="px-4 py-2">{c.cuenta ?? "—"}</td>
                      <td className="px-4 py-2 text-xs">{c.de_hoy ? `Venta de hoy ${numeroDoc("F", c.factura)}` : c.factura ? `Abono a ${numeroDoc("F", c.factura)}` : "Abono / adelanto"}</td>
                      <td className="num px-4 py-2 font-medium">{rd(c.monto)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}
        </>
      )}
    </>
  );
}

/** Cierres de caja guardados. */
export function CierresCaja() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [anulados, setAnulados] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    let c = db.from("vista_cierres_caja").select("*").order("fecha", { ascending: false }).order("id", { ascending: false }).limit(366);
    if (!anulados) c = c.eq("anulado", false);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [anulados]);
  if (!puede("facturar", "cobros", "finanzas")) return <Vacio titulo="No tiene permiso para ver los cierres de caja" />;
  const suma = (o) => FORMAS.reduce((s, [k]) => s + n(o?.[k]), 0);

  return (
    <>
      <Titulo antetitulo="Ventas · Facturación" acciones={<button className="btn-primario" onClick={() => ir("/finanzas/caja-diaria")}><Icono nombre="candado" />Cuadre de hoy</button>}>Cierres de caja</Titulo>
      <label className="mb-4 inline-flex items-center gap-2 text-sm"><input type="checkbox" className="size-4 accent-zinc-900" checked={anulados} onChange={(e) => setAnulados(e.target.checked)} />Ver anulados</label>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="candado" titulo="Todavía no hay cierres de caja">Se cierran desde «Cuadre y cierre de caja».</Vacio></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Día", "Cerró"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              {["Ventas contado", "Ventas crédito", ...FORMAS.map(([, t]) => t), "Diferencia"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-4 py-2.5 text-right">{x}</th>)}
            </tr></thead>
            <tbody>
              {filas.map((c) => (
                <tr key={c.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${c.anulado ? "text-suave line-through" : ""}`}>
                  <td className="whitespace-nowrap px-4 py-2.5"><Enlace a={`/finanzas/caja-diaria?fecha=${c.fecha}`} className="font-medium underline underline-offset-4">{dia(c.fecha)}</Enlace></td>
                  <td className="px-4 py-2.5">{c.cerrado_nombre ?? "—"}<div className="text-xs text-suave">{fecha(c.cerrado_en)}</div>{c.anulado && <div className="text-xs text-error no-underline">Anulado: {c.motivo_anulacion}</div>}</td>
                  <td className="num px-4 py-2.5">{rd(c.sistema?.ventas?.contado)}</td>
                  <td className="num px-4 py-2.5">{rd(c.sistema?.ventas?.credito)}</td>
                  {FORMAS.map(([k]) => <td key={k} className="num px-4 py-2.5">{rd(c.contado?.[k])}</td>)}
                  <td className={`num px-4 py-2.5 font-medium ${tonoDif(n(c.diferencia))}`}>{textoDif(n(c.diferencia))}</td>
                </tr>
              ))}
            </tbody>
          </table>
          <p className="border-t border-borde px-4 py-2 text-xs text-suave">Las columnas de forma de pago muestran lo contado. Esperado total de lo listado: {rd(filas.filter((c) => !c.anulado).reduce((s, c) => s + suma(c.sistema?.formas), 0))}.</p>
        </section>
      )}
    </>
  );
}
