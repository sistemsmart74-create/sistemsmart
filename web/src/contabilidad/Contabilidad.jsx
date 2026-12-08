import { Fragment, useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { dia, fecha, hoyRD, numeroDoc, sumarDias } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Pildoras, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// CONTABILIDAD (permiso contabilidad, migración 0012): libro diario con los asientos automáticos de cada documento
// y los manuales, libro mayor, balanza de comprobación, estado de resultados, balance general, catálogo de cuentas,
// saldos iniciales (cuadre con los módulos) y cierre de período. Los estados financieros salen de la balanza.

const ANTE = "Contabilidad";
const fmt = new Intl.NumberFormat("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
/** Monto contable: sin símbolo, negativos entre paréntesis, cero vacío (opcional). */
const m = (n, { cero = "" } = {}) => {
  const v = Number(n) || 0;
  if (Math.abs(v) < 0.005) return cero;
  return v < 0 ? `(${fmt.format(-v)})` : fmt.format(v);
};
const orden = (a, b) => {
  const x = a.split(".").map(Number), y = b.split(".").map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) if ((x[i] ?? -1) !== (y[i] ?? -1)) return (x[i] ?? -1) - (y[i] ?? -1);
  return 0;
};
const ORIGENES = {
  manual: "Manual", apertura: "Apertura", factura: "Factura", cobro: "Cobro", nota_credito: "Nota de crédito",
  devolucion: "Devolución", gasto: "Gasto", gasto_itbis: "Corrección ITBIS", transferencia: "Transferencia", compra: "Compra", ajuste: "Ajuste",
};
const TIPOS = { activo: "Activos", pasivo: "Pasivos", patrimonio: "Patrimonio", ingreso: "Ingresos", costo: "Costos", gasto: "Gastos" };

// ── Períodos ────────────────────────────────────────────────────────────────
function rango(clave, libre) {
  const hoy = hoyRD();
  const [a, mes] = hoy.split("-").map(Number);
  const primero = `${a}-${String(mes).padStart(2, "0")}-01`;
  if (clave === "mes") return [primero, hoy];
  if (clave === "anterior") { const fin = sumarDias(primero, -1); return [`${fin.slice(0, 8)}01`, fin]; }
  if (clave === "anio") return [`${a}-01-01`, hoy];
  if (clave === "anio_pasado") return [`${a - 1}-01-01`, `${a - 1}-12-31`];
  return [libre.desde, libre.hasta];
}

function usePeriodo(inicial = "mes") {
  const [clave, setClave] = useState(inicial);
  const [libre, setLibre] = useState({ desde: `${hoyRD().slice(0, 4)}-01-01`, hasta: hoyRD() });
  const [desde, hasta] = rango(clave, libre);
  const selector = (
    <div className="no-imprimir mb-4 flex flex-wrap items-end gap-3">
      <Pildoras valor={clave} onCambiar={setClave}
        opciones={[["mes", "Este mes"], ["anterior", "Mes pasado"], ["anio", "Este año"], ["anio_pasado", "Año pasado"], ["libre", "Otras fechas"]]} />
      {clave === "libre" && (
        <div className="mb-4 flex gap-2">
          <input type="date" className="campo" value={libre.desde} onChange={(e) => setLibre({ ...libre, desde: e.target.value })} />
          <input type="date" className="campo" value={libre.hasta} onChange={(e) => setLibre({ ...libre, hasta: e.target.value })} />
        </div>
      )}
    </div>
  );
  return { desde, hasta, selector };
}

function useRpc(nombre, args, deps) {
  const [r, setR] = useState(null);
  const [error, setError] = useState("");
  const [n, setN] = useState(0);
  useEffect(() => {
    setR(null); setError("");
    q(db.rpc(nombre, args)).then(setR).catch((e) => setError(e.message));
  }, [...deps, n]);
  return [r, error, () => setN((x) => x + 1)];
}

/** Catálogo completo (para elegir cuentas). */
function useCatalogo() {
  const [c, setC] = useState(null);
  useEffect(() => {
    q(db.from("cuentas_contables").select("*")).then((f) => setC(f.sort((a, b) => orden(a.codigo, b.codigo))));
  }, []);
  return c;
}

/** Elegir una cuenta: solo las que reciben movimientos (sin subcuentas), salvo que se pidan todas. */
function ElegirCuenta({ catalogo, valor, onCambiar, todas = false, className = "campo" }) {
  const madres = useMemo(() => new Set((catalogo ?? []).map((c) => c.padre_id)), [catalogo]);
  const lista = (catalogo ?? []).filter((c) => c.activa && (todas || !madres.has(c.id)));
  return (
    <select className={className} value={valor ?? ""} onChange={(e) => onCambiar(e.target.value ? Number(e.target.value) : null)}>
      <option value="">Elija la cuenta…</option>
      {Object.entries(TIPOS).map(([t, nombre]) => (
        <optgroup key={t} label={nombre}>
          {lista.filter((c) => c.tipo === t).map((c) => (
            <option key={c.id} value={c.id}>{"  ".repeat(todas ? c.nivel - 1 : 0)}{c.codigo} · {c.nombre}</option>
          ))}
        </optgroup>
      ))}
    </select>
  );
}

function Encabezado({ titulo, detalle }) {
  const { empresa } = useSesion();
  return (
    <div className="solo-imprimir mb-4 text-center">
      <div className="text-lg font-semibold">{empresa?.nombre}</div>
      {empresa?.rnc && <div className="text-xs">RNC {empresa.rnc}</div>}
      <div className="mt-1 font-medium">{titulo}</div>
      <div className="text-xs">{detalle}</div>
    </div>
  );
}

const BotonImprimir = () => <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>;

// ── Libro diario ────────────────────────────────────────────────────────────
export function Diario() {
  const { desde, hasta, selector } = usePeriodo();
  const [tipo, setTipo] = useState("todos");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [lineas, setLineas] = useState({});
  const [error, setError] = useState("");
  const [abierto, setAbierto] = useState(null);
  const [anular, setAnular] = useState(null);
  const [n, setN] = useState(0);

  useEffect(() => {
    setFilas(null); setError("");
    (async () => {
      const a = await q(db.from("vista_asientos").select("*").gte("fecha", desde).lte("fecha", hasta).order("fecha").order("numero"));
      const ls = a.length ? await q(db.from("vista_asiento_lineas").select("*").in("asiento_id", a.map((x) => x.id)).order("id")) : [];
      const por = {};
      for (const l of ls) (por[l.asiento_id] ??= []).push(l);
      setLineas(por); setFilas(a);
    })().catch((e) => setError(e.message));
  }, [desde, hasta, n]);

  const t = texto.trim().toLowerCase();
  const vis = (filas ?? []).filter((a) =>
    (tipo === "todos" || (tipo === "manuales" ? ["manual", "apertura"].includes(a.origen) : !["manual", "apertura"].includes(a.origen))) &&
    (!t || `${a.concepto} ${a.documento ?? ""} ${numeroDoc("AS", a.numero)}`.toLowerCase().includes(t)));
  const total = vis.reduce((s, a) => s + Number(a.total), 0);

  return (
    <>
      <Titulo antetitulo={ANTE} acciones={<>
        <BotonImprimir />
        <Enlace a="/contabilidad/diario/nuevo" className="btn-primario"><Icono nombre="mas" />Nuevo asiento</Enlace>
      </>}>Libro diario</Titulo>
      {selector}
      <div className="no-imprimir mb-4 flex flex-wrap items-center gap-3">
        <Pildoras valor={tipo} onCambiar={setTipo} opciones={[["todos", "Todos"], ["automaticos", "Automáticos"], ["manuales", "Manuales"]]} />
        <input className="campo mb-4 max-w-xs" placeholder="Buscar concepto o documento" value={texto} onChange={(e) => setTexto(e.target.value)} />
      </div>
      <Encabezado titulo="Libro diario" detalle={`Del ${dia(desde)} al ${dia(hasta)}`} />
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vis.length === 0 ? <div className="tarjeta"><Vacio icono="lista" titulo="Sin asientos en el período">Los documentos (facturas, cobros, gastos, compras…) se asientan solos.</Vacio></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              <th className="rotulo px-4 py-2.5">Asiento</th><th className="rotulo px-4 py-2.5">Fecha</th>
              <th className="rotulo px-4 py-2.5">Cuenta / concepto</th>
              <th className="rotulo px-4 py-2.5 text-right">Debe</th><th className="rotulo px-4 py-2.5 text-right">Haber</th>
            </tr></thead>
            <tbody>
              {vis.map((a) => {
                const ver = abierto === a.id || abierto === "todos";
                return (
                  <Fragment key={a.id}>
                    <tr className="cursor-pointer border-t border-borde bg-zinc-50/60 hover:bg-zinc-100" onClick={() => setAbierto(ver ? null : a.id)}>
                      <td className="whitespace-nowrap px-4 py-2 font-mono text-xs font-medium">{numeroDoc("AS", a.numero)}</td>
                      <td className="whitespace-nowrap px-4 py-2">{dia(a.fecha)}</td>
                      <td className="px-4 py-2">
                        <span className="font-medium">{a.concepto}</span>
                        <span className="ml-2 inline-flex gap-1 align-middle">
                          <Insignia>{ORIGENES[a.origen]}</Insignia>
                          {a.evento === "anulacion" && <Insignia tono="aviso">Reverso{a.revierte_numero ? ` de ${numeroDoc("AS", a.revierte_numero)}` : ""}</Insignia>}
                          {a.reversado_por && <Insignia tono="error">Reversado por {numeroDoc("AS", a.reversado_numero)}</Insignia>}
                        </span>
                      </td>
                      <td className="px-4 py-2 text-right tabular-nums text-suave">{m(a.total)}</td>
                      <td className="px-4 py-2 text-right tabular-nums text-suave">{m(a.total)}</td>
                    </tr>
                    {ver && (lineas[a.id] ?? []).map((l) => (
                      <tr key={l.id} className="text-[13px]">
                        <td /><td />
                        <td className={`px-4 py-1 ${Number(l.haber) > 0 ? "pl-12" : ""}`}>
                          <span className="font-mono text-xs text-suave">{l.codigo}</span> {l.cuenta}
                          {l.detalle && <span className="text-suave"> · {l.detalle}</span>}
                        </td>
                        <td className="px-4 py-1 text-right tabular-nums">{m(l.debe)}</td>
                        <td className="px-4 py-1 text-right tabular-nums">{m(l.haber)}</td>
                      </tr>
                    ))}
                    {ver && (
                      <tr className="no-imprimir"><td /><td /><td colSpan={3} className="px-4 pb-2 text-xs text-suave">
                        {a.creado_nombre ? `Registró ${a.creado_nombre} · ` : ""}{fecha(a.creado_en)}
                        {["manual", "apertura"].includes(a.origen) && a.evento === "registro" && !a.reversado_por && (
                          <button className="btn-fantasma ml-3 py-0.5 text-xs" onClick={(e) => { e.stopPropagation(); setAnular(a); }}>Anular (reverso)</button>
                        )}
                      </td></tr>
                    )}
                  </Fragment>
                );
              })}
            </tbody>
            <tfoot><tr className="border-t-2 border-zinc-300 font-semibold">
              <td colSpan={3} className="px-4 py-2.5">
                {vis.length} asientos
                <button className="no-imprimir btn-fantasma ml-3 py-0.5 text-xs" onClick={() => setAbierto(abierto === "todos" ? null : "todos")}>
                  {abierto === "todos" ? "Ocultar líneas" : "Ver todas las líneas"}
                </button>
              </td>
              <td className="px-4 py-2.5 text-right tabular-nums">{m(total)}</td>
              <td className="px-4 py-2.5 text-right tabular-nums">{m(total)}</td>
            </tr></tfoot>
          </table>
        </section>
      )}
      {anular && <AnularAsiento asiento={anular} onCerrar={() => setAnular(null)} onListo={() => { setAnular(null); setN((x) => x + 1); }} />}
    </>
  );
}

function AnularAsiento({ asiento, onCerrar, onListo }) {
  const [motivo, setMotivo] = useState("");
  const [error, setError] = useState("");
  async function anular() {
    try { await q(db.rpc("asiento_anular", { p_asiento: asiento.id, p_motivo: motivo })); onListo(); } catch (e) { setError(e.message); }
  }
  return (
    <Ventana titulo={`Anular el asiento ${numeroDoc("AS", asiento.numero)}`} onCerrar={onCerrar} ancho="max-w-lg">
      <p className="mb-3 text-sm text-suave">El asiento queda en el diario y se registra hoy un asiento de reverso con los mismos montos al lado contrario.</p>
      <Campo etiqueta="Motivo"><input className="campo" value={motivo} onChange={(e) => setMotivo(e.target.value)} autoFocus /></Campo>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn bg-red-700 text-white hover:bg-red-800" onClick={anular}>Anular con reverso</button>
      </div>
    </Ventana>
  );
}

// ── Nuevo asiento manual ─────────────────────────────────────────────────────
const lineaVacia = () => ({ k: Math.random(), cuenta_id: null, detalle: "", debe: "", haber: "" });

export function NuevoAsiento() {
  const catalogo = useCatalogo();
  const [f, setF] = useState({ fecha: hoyRD(), concepto: "" });
  const [lineas, setLineas] = useState([lineaVacia(), lineaVacia()]);
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);
  const num = (v) => Number(String(v).replace(/,/g, "")) || 0;
  const debe = lineas.reduce((s, l) => s + num(l.debe), 0);
  const haber = lineas.reduce((s, l) => s + num(l.haber), 0);
  const dif = Math.round((debe - haber) * 100) / 100;
  const poner = (i, k, v) => setLineas(lineas.map((l, j) => (j === i ? { ...l, [k]: v, ...(k === "debe" && v ? { haber: "" } : k === "haber" && v ? { debe: "" } : {}) } : l)));

  async function guardar() {
    setError(""); setGuardando(true);
    try {
      const r = await q(db.rpc("asiento_registrar", {
        p_fecha: f.fecha, p_concepto: f.concepto,
        p_lineas: lineas.filter((l) => l.cuenta_id || num(l.debe) || num(l.haber))
          .map((l) => ({ cuenta_id: l.cuenta_id, debe: num(l.debe), haber: num(l.haber), detalle: l.detalle || null })),
      }));
      ir("/contabilidad/diario");
      return r;
    } catch (e) { setError(e.message); } finally { setGuardando(false); }
  }

  if (!catalogo) return <Cargando />;
  return (
    <>
      <Titulo antetitulo={ANTE}>Nuevo asiento</Titulo>
      <p className="-mt-3 mb-4 text-sm text-suave">Para lo que no viene de un documento: depreciación, nómina por pagar, préstamos, aportes de capital, reclasificaciones. Las ventas, cobros, gastos y compras se asientan solos.</p>
      <section className="tarjeta p-4">
        <div className="grid gap-4 sm:grid-cols-[180px_1fr]">
          <Campo etiqueta="Fecha"><input type="date" className="campo" value={f.fecha} max={hoyRD()} onChange={(e) => setF({ ...f, fecha: e.target.value })} /></Campo>
          <Campo etiqueta="Concepto"><input className="campo" value={f.concepto} onChange={(e) => setF({ ...f, concepto: e.target.value })} placeholder="Depreciación de diciembre" /></Campo>
        </div>
        <table className="mt-4 w-full text-sm">
          <thead><tr className="border-b border-borde text-left">
            <th className="rotulo py-2 pr-2">Cuenta</th><th className="rotulo px-2 py-2">Detalle</th>
            <th className="rotulo w-36 px-2 py-2 text-right">Debe</th><th className="rotulo w-36 px-2 py-2 text-right">Haber</th><th className="w-8" />
          </tr></thead>
          <tbody>
            {lineas.map((l, i) => (
              <tr key={l.k} className="border-b border-borde">
                <td className="py-1.5 pr-2"><ElegirCuenta catalogo={catalogo} valor={l.cuenta_id} onCambiar={(v) => poner(i, "cuenta_id", v)} /></td>
                <td className="px-2 py-1.5"><input className="campo" value={l.detalle} onChange={(e) => poner(i, "detalle", e.target.value)} /></td>
                <td className="px-2 py-1.5"><input className="campo text-right tabular-nums" inputMode="decimal" value={l.debe} onChange={(e) => poner(i, "debe", e.target.value)} /></td>
                <td className="px-2 py-1.5"><input className="campo text-right tabular-nums" inputMode="decimal" value={l.haber} onChange={(e) => poner(i, "haber", e.target.value)} /></td>
                <td className="py-1.5 text-right">{lineas.length > 2 && <button className="btn-fantasma px-1.5 py-1" title="Quitar" onClick={() => setLineas(lineas.filter((_, j) => j !== i))}><Icono nombre="cerrar" /></button>}</td>
              </tr>
            ))}
          </tbody>
          <tfoot><tr className="font-semibold">
            <td className="py-2"><button className="btn-fantasma text-sm" onClick={() => setLineas([...lineas, lineaVacia()])}><Icono nombre="mas" />Agregar línea</button></td>
            <td className="px-2 py-2 text-right">
              {dif === 0 ? (debe > 0 && <span className="text-emerald-700">Cuadrado</span>) : <span className="text-red-700">Diferencia {m(Math.abs(dif))} {dif > 0 ? "al debe" : "al haber"}</span>}
            </td>
            <td className="px-2 py-2 text-right tabular-nums">{m(debe, { cero: "0.00" })}</td>
            <td className="px-2 py-2 text-right tabular-nums">{m(haber, { cero: "0.00" })}</td><td />
          </tr></tfoot>
        </table>
        <div className="mt-4"><MensajeError>{error}</MensajeError></div>
        <div className="mt-4 flex justify-end gap-2">
          <Enlace a="/contabilidad/diario" className="btn-secundario">Cancelar</Enlace>
          <button className="btn-primario" disabled={guardando || dif !== 0 || debe === 0} onClick={guardar}>Registrar asiento</button>
        </div>
      </section>
    </>
  );
}

// ── Libro mayor ─────────────────────────────────────────────────────────────
export function Mayor() {
  const { params } = useRuta();
  const catalogo = useCatalogo();
  const [cuenta, setCuenta] = useState(params.get("cuenta") ? Number(params.get("cuenta")) : null);
  const { desde, hasta, selector } = usePeriodo(params.get("desde") ? "libre" : "mes");
  const [r, setR] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    if (!cuenta) return;
    setR(null); setError("");
    q(db.rpc("contabilidad_mayor", { p_cuenta: cuenta, p_desde: desde, p_hasta: hasta })).then(setR).catch((e) => setError(e.message));
  }, [cuenta, desde, hasta]);
  const movs = r?.movimientos ?? [];
  const final = movs.length ? movs[movs.length - 1].saldo : r?.anterior;
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={r && <BotonImprimir />}>Libro mayor</Titulo>
      <div className="no-imprimir mb-4 max-w-xl">
        {catalogo && <ElegirCuenta catalogo={catalogo} valor={cuenta} onCambiar={setCuenta} todas />}
      </div>
      {selector}
      <MensajeError>{error}</MensajeError>
      {!cuenta ? <div className="tarjeta"><Vacio icono="lista" titulo="Elija una cuenta">Una cuenta madre muestra los movimientos de todas sus subcuentas.</Vacio></div> : !r ? <Cargando /> : (
        <>
          <Encabezado titulo={`Libro mayor · ${r.cuenta.codigo} ${r.cuenta.nombre}`} detalle={`Del ${dia(desde)} al ${dia(hasta)}`} />
          <div className="mb-3 flex flex-wrap items-baseline gap-x-6 gap-y-1">
            <h2 className="text-lg font-semibold"><span className="font-mono text-base text-suave">{r.cuenta.codigo}</span> {r.cuenta.nombre}</h2>
            <span className="text-sm text-suave">Naturaleza {r.cuenta.naturaleza}</span>
            <span className="ml-auto text-sm">Saldo al {dia(hasta)}: <b className="tabular-nums">{m(final, { cero: "0.00" })}</b></span>
          </div>
          <section className="tarjeta overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                {["Fecha", "Asiento", "Concepto"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                {["Debe", "Haber", "Saldo"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
              </tr></thead>
              <tbody>
                <tr className="border-b border-borde text-suave">
                  <td className="px-4 py-2">{dia(desde)}</td><td /><td className="px-4 py-2 italic">Saldo anterior</td><td /><td />
                  <td className="px-4 py-2 text-right tabular-nums">{m(r.anterior, { cero: "0.00" })}</td>
                </tr>
                {movs.map((x) => (
                  <tr key={x.linea} className="border-b border-borde last:border-0">
                    <td className="whitespace-nowrap px-4 py-2">{dia(x.fecha)}</td>
                    <td className="whitespace-nowrap px-4 py-2 font-mono text-xs">{numeroDoc("AS", x.numero)}</td>
                    <td className="px-4 py-2">{x.concepto}{(x.detalle || x.codigo !== r.cuenta.codigo) && (
                      <div className="text-xs text-suave">{x.codigo !== r.cuenta.codigo && `${x.codigo} ${x.cuenta}`}{x.detalle && ` · ${x.detalle}`}</div>)}</td>
                    <td className="px-4 py-2 text-right tabular-nums">{m(x.debe)}</td>
                    <td className="px-4 py-2 text-right tabular-nums">{m(x.haber)}</td>
                    <td className="px-4 py-2 text-right font-medium tabular-nums">{m(x.saldo, { cero: "0.00" })}</td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr className="border-t-2 border-zinc-300 font-semibold">
                <td colSpan={3} className="px-4 py-2.5">{movs.length} movimientos</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{m(movs.reduce((s, x) => s + Number(x.debe), 0), { cero: "0.00" })}</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{m(movs.reduce((s, x) => s + Number(x.haber), 0), { cero: "0.00" })}</td>
                <td className="px-4 py-2.5 text-right tabular-nums">{m(final, { cero: "0.00" })}</td>
              </tr></tfoot>
            </table>
          </section>
        </>
      )}
    </>
  );
}

// ── Balanza de comprobación ─────────────────────────────────────────────────
export function Balanza() {
  const { desde, hasta, selector } = usePeriodo();
  const [nivel, setNivel] = useState("4");
  const [conCero, setConCero] = useState(false);
  const [r, error] = useRpc("contabilidad_balanza", { p_desde: desde, p_hasta: hasta }, [desde, hasta]);
  const filas = (r ?? []).filter((c) => c.nivel <= Number(nivel) && (conCero || Number(c.anterior) || Number(c.debe) || Number(c.haber)));
  const raiz = (r ?? []).filter((c) => c.nivel === 1);
  const tot = (k) => raiz.reduce((s, c) => s + Number(c[k]), 0);
  // Saldos por lado (deudor / acreedor) como en una balanza tradicional.
  const lado = (c, k) => {
    const v = Number(c[k]) * (c.naturaleza === "deudora" ? 1 : -1);   // + deudor, − acreedor
    return [v > 0 ? v : 0, v < 0 ? -v : 0];
  };
  const totLado = (k) => raiz.reduce(([d, h], c) => { const [x, y] = lado(c, k); return [d + x, h + y]; }, [0, 0]);
  const [antD, antH] = totLado("anterior");
  const [finD, finH] = totLado("saldo");
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={<BotonImprimir />}>Balanza de comprobación</Titulo>
      {selector}
      <div className="no-imprimir mb-4 flex flex-wrap items-center gap-4 text-sm">
        <label className="flex items-center gap-2">Nivel
          <select className="campo w-auto py-1" value={nivel} onChange={(e) => setNivel(e.target.value)}>
            <option value="1">1 · Grupos</option><option value="2">2</option><option value="3">3</option><option value="4">4</option><option value="6">Todas</option>
          </select>
        </label>
        <label className="flex items-center gap-2"><input type="checkbox" checked={conCero} onChange={(e) => setConCero(e.target.checked)} />Mostrar cuentas sin movimiento</label>
      </div>
      <Encabezado titulo="Balanza de comprobación" detalle={`Del ${dia(desde)} al ${dia(hasta)}`} />
      <MensajeError>{error}</MensajeError>
      {!r ? <Cargando /> : (
        <>
          {Math.abs(tot("debe") - tot("haber")) >= 0.01 && <Aviso tono="error" titulo="La balanza no cuadra">Débitos {m(tot("debe"))} y créditos {m(tot("haber"))}.</Aviso>}
          <section className="tarjeta overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="bg-zinc-50 text-center">
                  <th colSpan={2} /><th colSpan={2} className="rotulo border-l border-borde px-3 pt-2">Saldo anterior</th>
                  <th colSpan={2} className="rotulo border-l border-borde px-3 pt-2">Movimientos</th>
                  <th colSpan={2} className="rotulo border-l border-borde px-3 pt-2">Saldo final</th>
                </tr>
                <tr className="border-b border-borde bg-zinc-50 text-left">
                  <th className="rotulo px-3 py-2">Código</th><th className="rotulo px-3 py-2">Cuenta</th>
                  {["Deudor", "Acreedor", "Debe", "Haber", "Deudor", "Acreedor"].map((x, i) => <th key={i} className={`rotulo px-3 py-2 text-right ${i % 2 === 0 ? "border-l border-borde" : ""}`}>{x}</th>)}
                </tr>
              </thead>
              <tbody>
                {filas.map((c) => {
                  const [ad, ah] = lado(c, "anterior");
                  const [fd, fh] = lado(c, "saldo");
                  return (
                    <tr key={c.id} className={`border-b border-borde last:border-0 ${c.nivel === 1 ? "bg-zinc-50 font-semibold" : c.nivel === 2 ? "font-medium" : ""}`}>
                      <td className="whitespace-nowrap px-3 py-1.5 font-mono text-xs">{c.codigo}</td>
                      <td className="px-3 py-1.5" style={{ paddingLeft: `${0.75 + (c.nivel - 1) * 0.9}rem` }}>
                        <Enlace a={`/contabilidad/mayor?cuenta=${c.id}`} className="hover:underline">{c.nombre}</Enlace>
                      </td>
                      <td className="border-l border-borde px-3 py-1.5 text-right tabular-nums">{m(ad)}</td>
                      <td className="px-3 py-1.5 text-right tabular-nums">{m(ah)}</td>
                      <td className="border-l border-borde px-3 py-1.5 text-right tabular-nums">{m(c.debe)}</td>
                      <td className="px-3 py-1.5 text-right tabular-nums">{m(c.haber)}</td>
                      <td className="border-l border-borde px-3 py-1.5 text-right tabular-nums">{m(fd)}</td>
                      <td className="px-3 py-1.5 text-right tabular-nums">{m(fh)}</td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot><tr className="border-t-2 border-zinc-300 font-semibold">
                <td colSpan={2} className="px-3 py-2.5">Totales</td>
                <td className="border-l border-borde px-3 py-2.5 text-right tabular-nums">{m(antD, { cero: "0.00" })}</td>
                <td className="px-3 py-2.5 text-right tabular-nums">{m(antH, { cero: "0.00" })}</td>
                <td className="border-l border-borde px-3 py-2.5 text-right tabular-nums">{m(tot("debe"), { cero: "0.00" })}</td>
                <td className="px-3 py-2.5 text-right tabular-nums">{m(tot("haber"), { cero: "0.00" })}</td>
                <td className="border-l border-borde px-3 py-2.5 text-right tabular-nums">{m(finD, { cero: "0.00" })}</td>
                <td className="px-3 py-2.5 text-right tabular-nums">{m(finH, { cero: "0.00" })}</td>
              </tr></tfoot>
            </table>
          </section>
        </>
      )}
    </>
  );
}

// ── Estados financieros (salen de la balanza) ───────────────────────────────
/** Índice por código; saldo(c) con el signo de la naturaleza de la cuenta; aporte(c, madre) con el de la madre. */
function indice(r) {
  const por = Object.fromEntries((r ?? []).map((c) => [c.codigo, c]));
  const saldo = (codigo) => Number(por[codigo]?.saldo ?? 0);
  const aporte = (c, nat) => Number(c.saldo) * (c.naturaleza === nat ? 1 : -1);
  const hijas = (codigo) => (r ?? []).filter((c) => c.codigo.startsWith(`${codigo}.`) && c.codigo.split(".").length === codigo.split(".").length + 1);
  return { por, saldo, aporte, hijas };
}

/** Una sección: el grupo, sus cuentas con saldo (y, con detalle, las subcuentas) y el total. */
function Seccion({ ix, codigo, titulo, detalle, base, signo = 1, total = true }) {
  const g = ix.por[codigo];
  if (!g) return null;
  const filas = [];
  const bajar = (c, prof) => {
    for (const h of ix.hijas(c.codigo)) {
      const v = ix.aporte(h, g.naturaleza) * signo;
      if (Math.abs(v) < 0.005) continue;
      filas.push({ c: h, v, prof });
      if (detalle && !h.imputable) bajar(h, prof + 1);
    }
  };
  bajar(g, 0);
  const t = ix.saldo(codigo) * signo;
  return (
    <>
      <tr><td colSpan={3} className="px-4 pb-1 pt-4 font-semibold">{titulo ?? g.nombre}</td></tr>
      {filas.length === 0 && <tr><td colSpan={3} className="px-8 py-1 text-suave">Sin movimientos</td></tr>}
      {filas.map(({ c, v, prof }) => (
        <tr key={c.id} className={prof === 0 ? "" : "text-suave"}>
          <td className="py-1 pr-4" style={{ paddingLeft: `${2 + prof * 1.2}rem` }}>
            <Enlace a={`/contabilidad/mayor?cuenta=${c.id}`} className="hover:underline">{c.nombre}</Enlace>
          </td>
          <td className="px-4 py-1 text-right tabular-nums">{m(v)}</td>
          <td className="w-20 px-4 py-1 text-right text-xs tabular-nums text-suave">{base ? porc(v, base) : ""}</td>
        </tr>
      ))}
      {total && <Total texto={`Total ${(titulo ?? g.nombre).toLowerCase()}`} valor={t} base={base} />}
    </>
  );
}
const porc = (v, base) => (base ? `${((v / base) * 100).toLocaleString("es-DO", { maximumFractionDigits: 1 })} %` : "");
function Total({ texto, valor, base, fuerte = false, doble = false }) {
  return (
    <tr className={`${fuerte ? "text-base font-semibold" : "font-medium"}`}>
      <td className="px-4 py-1.5">{texto}</td>
      <td className={`px-4 py-1.5 text-right tabular-nums ${doble ? "border-b-4 border-double border-zinc-400" : ""} border-t border-zinc-300 ${valor < 0 ? "text-red-700" : ""}`}>{m(valor, { cero: "0.00" })}</td>
      <td className="w-20 px-4 py-1.5 text-right text-xs tabular-nums text-suave">{base ? porc(valor, base) : ""}</td>
    </tr>
  );
}

export function EstadoResultados() {
  const { desde, hasta, selector } = usePeriodo("anio");
  const [detalle, setDetalle] = useState(false);
  const [r, error] = useRpc("contabilidad_balanza", { p_desde: desde, p_hasta: hasta }, [desde, hasta]);
  const ix = indice(r);
  const ventas = ix.saldo("4.1");
  const costo = ix.saldo("5");
  const bruta = ventas - costo;
  const operativos = ix.saldo("6.1") + ix.saldo("6.2") + ix.saldo("6.4");
  const operacion = bruta - operativos;
  const antes = operacion + ix.saldo("4.2") - ix.saldo("6.3");
  const neto = antes - ix.saldo("6.5");
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={<BotonImprimir />}>Estado de resultados</Titulo>
      {selector}
      <label className="no-imprimir mb-4 flex items-center gap-2 text-sm"><input type="checkbox" checked={detalle} onChange={(e) => setDetalle(e.target.checked)} />Detalle por subcuenta</label>
      <MensajeError>{error}</MensajeError>
      {!r ? <Cargando /> : (
        <section className="tarjeta mx-auto max-w-3xl p-2 sm:p-6">
          <Encabezado titulo="Estado de resultados" detalle={`Del ${dia(desde)} al ${dia(hasta)} · valores en RD$`} />
          <div className="no-imprimir mb-2 px-4 text-sm text-suave">Del {dia(desde)} al {dia(hasta)} · RD$ · % sobre ventas netas</div>
          <table className="w-full text-sm">
            <tbody>
              <Seccion ix={ix} codigo="4.1" titulo="Ingresos operacionales" detalle={detalle} base={ventas} total={false} />
              <Total texto="Ventas netas" valor={ventas} base={ventas} />
              <Seccion ix={ix} codigo="5" titulo="Costo de ventas" detalle={detalle} base={ventas} total={false} />
              <Total texto="Utilidad bruta" valor={bruta} base={ventas} fuerte />
              <Seccion ix={ix} codigo="6.1" detalle={detalle} base={ventas} />
              <Seccion ix={ix} codigo="6.2" detalle={detalle} base={ventas} />
              <Seccion ix={ix} codigo="6.4" detalle={detalle} base={ventas} />
              <Total texto="Utilidad en operaciones" valor={operacion} base={ventas} fuerte />
              <Seccion ix={ix} codigo="4.2" detalle={detalle} base={ventas} />
              <Seccion ix={ix} codigo="6.3" detalle={detalle} base={ventas} />
              <Total texto="Utilidad antes de impuestos" valor={antes} base={ventas} fuerte />
              <Seccion ix={ix} codigo="6.5" detalle={detalle} base={ventas} />
              <Total texto={neto >= 0 ? "Utilidad neta del período" : "Pérdida neta del período"} valor={neto} base={ventas} fuerte doble />
            </tbody>
          </table>
          <p className="mt-4 px-4 text-xs text-suave">Sin el impuesto sobre la renta (ISR) del ejercicio: regístrelo con un asiento manual al cierre (6.5 contra 2.1.02.04).</p>
        </section>
      )}
    </>
  );
}

export function BalanceGeneral() {
  const [corte, setCorte] = useState(hoyRD());
  const [detalle, setDetalle] = useState(false);
  const inicioAnio = `${corte.slice(0, 4)}-01-01`;
  const [r, error] = useRpc("contabilidad_balanza", { p_desde: null, p_hasta: corte }, [corte]);
  const [ra, errorA] = useRpc("contabilidad_balanza", { p_desde: inicioAnio, p_hasta: corte }, [corte]);
  const ix = indice(r);
  const res = (x) => x.saldo("4") - x.saldo("5") - x.saldo("6");
  const total = r ? res(ix) : 0;
  const ejercicio = ra ? (() => {
    // Resultado del año: movimientos del año (sin el saldo anterior).
    const mov = (c) => (Number(ra.find((x) => x.codigo === c)?.debe ?? 0) - Number(ra.find((x) => x.codigo === c)?.haber ?? 0));
    return -(mov("4") + mov("5") + mov("6"));
  })() : 0;
  const anteriores = total - ejercicio;
  const activos = ix.saldo("1");
  const pasivos = ix.saldo("2");
  const patrimonio = ix.saldo("3") + total;
  const dif = Math.round((activos - pasivos - patrimonio) * 100) / 100;
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={<BotonImprimir />}>Balance general</Titulo>
      <div className="no-imprimir mb-4 flex flex-wrap items-end gap-4">
        <Campo etiqueta="Al"><input type="date" className="campo" value={corte} max={hoyRD()} onChange={(e) => setCorte(e.target.value || hoyRD())} /></Campo>
        <label className="mb-2 flex items-center gap-2 text-sm"><input type="checkbox" checked={detalle} onChange={(e) => setDetalle(e.target.checked)} />Detalle por subcuenta</label>
      </div>
      <MensajeError>{error || errorA}</MensajeError>
      {!r || !ra ? <Cargando /> : (
        <section className="tarjeta mx-auto max-w-3xl p-2 sm:p-6">
          <Encabezado titulo="Balance general (estado de situación financiera)" detalle={`Al ${dia(corte)} · valores en RD$`} />
          <div className="no-imprimir mb-2 px-4 text-sm text-suave">Al {dia(corte)} · RD$</div>
          {dif !== 0 && <Aviso tono="error" titulo="El balance no cuadra">Diferencia de {m(dif)}. Revise el libro diario.</Aviso>}
          <table className="w-full text-sm">
            <tbody>
              <tr><td colSpan={3} className="px-4 pt-2 text-xs font-semibold uppercase tracking-wide text-suave">Activos</td></tr>
              <Seccion ix={ix} codigo="1.1" detalle={detalle} />
              <Seccion ix={ix} codigo="1.2" detalle={detalle} />
              <Total texto="TOTAL ACTIVOS" valor={activos} fuerte doble />
              <tr><td colSpan={3} className="px-4 pt-6 text-xs font-semibold uppercase tracking-wide text-suave">Pasivos y patrimonio</td></tr>
              <Seccion ix={ix} codigo="2.1" detalle={detalle} />
              <Seccion ix={ix} codigo="2.2" detalle={detalle} />
              <Total texto="Total pasivos" valor={pasivos} fuerte />
              <tr><td colSpan={3} className="px-4 pb-1 pt-4 font-semibold">Patrimonio</td></tr>
              {ix.hijas("3").flatMap((g) => ix.hijas(g.codigo)).filter((c) => Math.abs(Number(c.saldo)) >= 0.005).map((c) => (
                <tr key={c.id}><td className="py-1 pl-8 pr-4"><Enlace a={`/contabilidad/mayor?cuenta=${c.id}`} className="hover:underline">{c.nombre}</Enlace></td>
                  <td className="px-4 py-1 text-right tabular-nums">{m(c.saldo)}</td><td /></tr>
              ))}
              {Math.abs(anteriores) >= 0.005 && <tr><td className="py-1 pl-8 pr-4">Resultados de años anteriores (sin cerrar)</td><td className="px-4 py-1 text-right tabular-nums">{m(anteriores)}</td><td /></tr>}
              <tr><td className="py-1 pl-8 pr-4">Resultado del ejercicio {corte.slice(0, 4)}</td><td className={`px-4 py-1 text-right tabular-nums ${ejercicio < 0 ? "text-red-700" : ""}`}>{m(ejercicio, { cero: "0.00" })}</td><td /></tr>
              <Total texto="Total patrimonio" valor={patrimonio} fuerte />
              <Total texto="TOTAL PASIVOS Y PATRIMONIO" valor={pasivos + patrimonio} fuerte doble />
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

// ── Catálogo de cuentas ─────────────────────────────────────────────────────
export function CatalogoCuentas() {
  const [r, error, recargar] = useRpc("contabilidad_balanza", { p_desde: null, p_hasta: hoyRD() }, []);
  const [tipo, setTipo] = useState("todos");
  const [texto, setTexto] = useState("");
  const [inactivas, setInactivas] = useState(false);
  const [nueva, setNueva] = useState(null);
  const [editar, setEditar] = useState(null);
  const t = texto.trim().toLowerCase();
  const filas = (r ?? []).filter((c) => (tipo === "todos" || c.tipo === tipo) && (inactivas || c.activa) &&
    (!t || `${c.codigo} ${c.nombre}`.toLowerCase().includes(t)));
  return (
    <>
      <Titulo antetitulo={ANTE} acciones={<BotonImprimir />}>Catálogo de cuentas</Titulo>
      <p className="-mt-3 mb-4 text-sm text-suave">Las cuentas marcadas «Sistema» las usan los asientos automáticos: se pueden renombrar, no dividir ni desactivar. Cada caja y banco tiene su subcuenta en 1.1.01.</p>
      <div className="no-imprimir flex flex-wrap items-center gap-3">
        <Pildoras valor={tipo} onCambiar={setTipo} opciones={[["todos", "Todas"], ...Object.entries(TIPOS)]} />
        <input className="campo mb-4 max-w-xs" placeholder="Buscar código o nombre" value={texto} onChange={(e) => setTexto(e.target.value)} />
        <label className="mb-4 flex items-center gap-2 text-sm"><input type="checkbox" checked={inactivas} onChange={(e) => setInactivas(e.target.checked)} />Ver inactivas</label>
      </div>
      <Encabezado titulo="Catálogo de cuentas" detalle={`Al ${dia(hoyRD())}`} />
      <MensajeError>{error}</MensajeError>
      {!r ? <Cargando /> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              <th className="rotulo px-4 py-2.5">Código</th><th className="rotulo px-4 py-2.5">Cuenta</th>
              <th className="rotulo px-4 py-2.5">Naturaleza</th><th className="rotulo px-4 py-2.5 text-right">Saldo</th><th className="no-imprimir" />
            </tr></thead>
            <tbody>
              {filas.map((c) => (
                <tr key={c.id} className={`group border-b border-borde last:border-0 ${c.nivel === 1 ? "bg-zinc-50 font-semibold" : c.nivel === 2 ? "font-medium" : ""} ${c.activa ? "" : "text-suave line-through"}`}>
                  <td className="whitespace-nowrap px-4 py-1.5 font-mono text-xs">{c.codigo}</td>
                  <td className="px-4 py-1.5" style={{ paddingLeft: `${1 + (c.nivel - 1) * 1.1}rem` }}>
                    {c.nombre}
                    {c.sistema && <span className="ml-2 align-middle"><Insignia>Sistema</Insignia></span>}
                  </td>
                  <td className="px-4 py-1.5 text-xs text-suave">{c.naturaleza}</td>
                  <td className="px-4 py-1.5 text-right tabular-nums">
                    {c.imputable || c.nivel <= 3
                      ? <Enlace a={`/contabilidad/mayor?cuenta=${c.id}`} className="hover:underline">{m(c.saldo, { cero: "—" })}</Enlace> : ""}
                  </td>
                  <td className="no-imprimir whitespace-nowrap px-2 py-1 text-right opacity-0 group-hover:opacity-100">
                    {c.activa && c.nivel < 6 && <button className="btn-fantasma py-0.5 text-xs" onClick={() => setNueva(c)}>Subcuenta</button>}
                    <button className="btn-fantasma py-0.5 text-xs" onClick={() => setEditar(c)}>Editar</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {nueva && <NuevaCuenta madre={nueva} onCerrar={() => setNueva(null)} onListo={() => { setNueva(null); recargar(); }} />}
      {editar && <EditarCuenta cuenta={editar} onCerrar={() => setEditar(null)} onListo={() => { setEditar(null); recargar(); }} />}
    </>
  );
}

function NuevaCuenta({ madre, onCerrar, onListo }) {
  const [nombre, setNombre] = useState("");
  const [error, setError] = useState("");
  async function crear() {
    try { await q(db.rpc("cuenta_contable_crear", { p_padre: madre.id, p_nombre: nombre })); onListo(); } catch (e) { setError(e.message); }
  }
  return (
    <Ventana titulo="Nueva subcuenta" onCerrar={onCerrar} ancho="max-w-lg">
      <p className="mb-3 text-sm">Bajo <span className="font-mono">{madre.codigo}</span> {madre.nombre}. El código se asigna solo.</p>
      <Campo etiqueta="Nombre de la cuenta"><input className="campo" value={nombre} onChange={(e) => setNombre(e.target.value)} autoFocus /></Campo>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" onClick={crear}>Crear</button>
      </div>
    </Ventana>
  );
}

function EditarCuenta({ cuenta, onCerrar, onListo }) {
  const [nombre, setNombre] = useState(cuenta.nombre);
  const [activa, setActiva] = useState(cuenta.activa);
  const [error, setError] = useState("");
  async function guardar() {
    try {
      await q(db.rpc("cuenta_contable_editar", { p_id: cuenta.id, p_nombre: nombre === cuenta.nombre ? null : nombre, p_activa: activa === cuenta.activa ? null : activa }));
      onListo();
    } catch (e) { setError(e.message); }
  }
  return (
    <Ventana titulo={`Cuenta ${cuenta.codigo}`} onCerrar={onCerrar} ancho="max-w-lg">
      <Campo etiqueta="Nombre"><input className="campo" value={nombre} onChange={(e) => setNombre(e.target.value)} autoFocus /></Campo>
      <label className="mt-4 flex items-center gap-2 text-sm"><input type="checkbox" checked={activa} onChange={(e) => setActiva(e.target.checked)} />Activa (recibe asientos manuales)</label>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" onClick={guardar}>Guardar</button>
      </div>
    </Ventana>
  );
}

// ── Saldos iniciales y cuadre ───────────────────────────────────────────────
export function Apertura() {
  const catalogo = useCatalogo();
  const [r, error, recargar] = useRpc("contabilidad_cuadre", {}, []);
  const [f, setF] = useState({ fecha: hoyRD(), contra: null });
  const [msg, setMsg] = useState("");
  const [err, setErr] = useState("");
  const contra = f.contra ?? catalogo?.find((c) => c.clave_sistema === "saldos_iniciales")?.id;
  const difs = (r ?? []).filter((x) => Math.abs(Number(x.diferencia)) >= 0.01);
  const neto = difs.reduce((s, x) => s + Number(x.diferencia), 0);

  async function revisar() {
    setErr(""); setMsg("");
    try { const n = await q(db.rpc("contabilidad_revisar")); setMsg(n ? `Se crearon ${n} asientos que faltaban.` : "Todos los documentos ya tenían su asiento."); recargar(); }
    catch (e) { setErr(e.message); }
  }
  async function apertura() {
    setErr(""); setMsg("");
    const lineas = difs.map((x) => ({ cuenta_id: x.cuenta_id, debe: Math.max(Number(x.diferencia), 0), haber: Math.max(-Number(x.diferencia), 0), detalle: x.fuente }));
    lineas.push({ cuenta_id: contra, debe: Math.max(-neto, 0), haber: Math.max(neto, 0), detalle: "Contrapartida de los saldos iniciales" });
    try {
      const a = await q(db.rpc("asiento_registrar", { p_fecha: f.fecha, p_concepto: "Asiento de apertura: saldos iniciales", p_lineas: lineas, p_apertura: true }));
      setMsg(`Asiento de apertura ${numeroDoc("AS", a.numero)} registrado.`); recargar();
    } catch (e) { setErr(e.message); }
  }

  return (
    <>
      <Titulo antetitulo={ANTE} acciones={<button className="btn-secundario" onClick={revisar}><Icono nombre="ok" />Revisar documentos sin asiento</button>}>Saldos iniciales y cuadre</Titulo>
      <p className="-mt-3 mb-4 max-w-3xl text-sm text-suave">
        Compara lo que dicen los módulos con la contabilidad. Una diferencia es algo que existía antes de usar el sistema
        (saldo inicial de cajas y bancos, mercancía cargada desde Excel, deudas de clientes de antes) o que se movió sin documento.
        El asiento de apertura la lleva a la contabilidad; después reparta «Saldos iniciales por distribuir» a Capital y a las cuentas que correspondan con un asiento manual.
      </p>
      <MensajeError>{error || err}</MensajeError>
      {msg && <Aviso tono="ok">{msg}</Aviso>}
      {!r ? <Cargando /> : (
        <>
          <section className="tarjeta mb-4 overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                <th className="rotulo px-4 py-2.5">Cuenta</th><th className="rotulo px-4 py-2.5">Según</th>
                {["Módulos", "Contabilidad", "Diferencia"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
              </tr></thead>
              <tbody>
                {r.map((x) => {
                  const d = Number(x.diferencia);
                  return (
                    <tr key={x.cuenta_id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><span className="font-mono text-xs text-suave">{x.codigo}</span> {x.nombre}</td>
                      <td className="px-4 py-2 text-suave">{x.fuente}</td>
                      <td className="px-4 py-2 text-right tabular-nums">{m(x.modulo, { cero: "0.00" })}</td>
                      <td className="px-4 py-2 text-right tabular-nums">{m(x.contable, { cero: "0.00" })}</td>
                      <td className={`px-4 py-2 text-right font-medium tabular-nums ${Math.abs(d) >= 0.01 ? "text-amber-700" : "text-emerald-700"}`}>
                        {Math.abs(d) >= 0.01 ? m(d) : <span className="inline-flex items-center gap-1"><Icono nombre="ok" />Cuadra</span>}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </section>
          {difs.length > 0 && (
            <section className="tarjeta p-4">
              <h2 className="mb-1 font-semibold">Asiento de apertura</h2>
              <p className="mb-4 text-sm text-suave">Lleva las {difs.length} diferencias a la contabilidad contra la cuenta elegida ({m(Math.abs(neto))} {neto >= 0 ? "al haber" : "al debe"}).</p>
              <div className="grid gap-4 sm:grid-cols-[180px_1fr_auto] sm:items-end">
                <Campo etiqueta="Fecha"><input type="date" className="campo" value={f.fecha} max={hoyRD()} onChange={(e) => setF({ ...f, fecha: e.target.value })} /></Campo>
                <Campo etiqueta="Contrapartida">{catalogo && <ElegirCuenta catalogo={catalogo} valor={contra} onCambiar={(v) => setF({ ...f, contra: v })} />}</Campo>
                <button className="btn-primario" disabled={!contra} onClick={apertura}>Registrar asiento de apertura</button>
              </div>
            </section>
          )}
        </>
      )}
    </>
  );
}

// ── Cierre de período ───────────────────────────────────────────────────────
export function Cierre() {
  const { perfil } = useSesion();
  const [r, error, recargar] = useRpc("contabilidad_estado", {}, []);
  const finMesPasado = sumarDias(`${hoyRD().slice(0, 8)}01`, -1);
  const [hasta, setHasta] = useState(finMesPasado);
  const [err, setErr] = useState("");
  async function cerrar(fechaCierre) {
    setErr("");
    const txt = fechaCierre ? `¿Cerrar la contabilidad hasta el ${dia(fechaCierre)}? No entrarán asientos manuales con fecha igual o anterior.` : "¿Reabrir toda la contabilidad?";
    if (!confirm(txt)) return;
    try { await q(db.rpc("contabilidad_cerrar", { p_hasta: fechaCierre })); recargar(); } catch (e) { setErr(e.message); }
  }
  return (
    <>
      <Titulo antetitulo={ANTE}>Cierre de período</Titulo>
      <MensajeError>{error || err}</MensajeError>
      {!r ? <Cargando /> : (
        <div className="grid max-w-3xl gap-4">
          <section className="tarjeta p-5">
            <div className="rotulo">Estado</div>
            <div className="mt-1 text-xl font-semibold">{r.cerrada_hasta ? `Cerrada hasta el ${dia(r.cerrada_hasta)}` : "Abierta"}</div>
            <div className="mt-1 text-sm text-suave">{r.asientos} asientos{r.primera_fecha ? ` desde el ${dia(r.primera_fecha)}` : ""} · {r.cuentas} cuentas en el catálogo</div>
            {r.cerrada_hasta && perfil?.es_admin && <button className="btn-secundario mt-3" onClick={() => cerrar(null)}>Reabrir (administrador)</button>}
          </section>
          <section className="tarjeta p-5">
            <h2 className="font-semibold">Cerrar hasta una fecha</h2>
            <p className="mb-4 mt-1 text-sm text-suave">
              Después de revisar el mes (balanza, conciliación de bancos, ITBIS declarado), ciérrelo: no entran asientos manuales con esa fecha o anterior.
              Un documento con fecha cerrada (por ejemplo, un gasto atrasado) se asienta en el primer día abierto. Solo el administrador reabre.
            </p>
            <div className="flex flex-wrap items-end gap-3">
              <Campo etiqueta="Cerrar hasta"><input type="date" className="campo" value={hasta} max={sumarDias(hoyRD(), -1)} onChange={(e) => setHasta(e.target.value)} /></Campo>
              <button className="btn-primario" disabled={!hasta} onClick={() => cerrar(hasta)}><Icono nombre="candado" />Cerrar período</button>
            </div>
          </section>
        </div>
      )}
    </>
  );
}
