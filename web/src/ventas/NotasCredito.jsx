import { useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { MESES, METODOS, MOTIVOS_DEVOLUCION, dia, fecha, hoyRD, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { codigoCliente } from "../clientes/Clientes";

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();
const numeroDe = (t) => { const d = String(t ?? "").replace(/\D/g, ""); return d ? Number(d) : null; };

/** Cómo se usó el monto de la nota: factura, a favor o devuelto. */
function Destino({ n }) {
  if (n.anulada) return <span className="text-suave">Anulada</span>;
  return (
    <div className="space-y-0.5 text-xs">
      {n.aplicado > 0 && <div>A facturas: <b className="tabular-nums">{rd(n.aplicado)}</b></div>}
      {n.a_favor > 0 && <div className="text-ok">A favor: <b className="tabular-nums">{rd(n.a_favor)}</b></div>}
      {n.reembolsado > 0 && <div className="text-aviso">Devuelto ({METODOS[n.reembolso_metodo] ?? "—"}): <b className="tabular-nums">{rd(n.reembolsado)}</b></div>}
    </div>
  );
}

/** Consultar notas de crédito. */
export function NotasCredito() {
  const { puede } = useSesion();
  const [ver, setVer] = useState("");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_notas_credito").select("*").order("numero", { ascending: false }).limit(500)).then(setFilas).catch((e) => setError(e.message));
  }, []);
  const n = numeroDe(texto), t = normal(texto.trim());
  const vistas = (filas ?? []).filter((x) => (ver === "anuladas" ? x.anulada : !x.anulada)
    && (!t || x.numero === n || x.factura_numero === n || x.devolucion_numero === n || normal(x.cliente_nombre).includes(t) || normal(x.ncf).includes(t)));
  const total = vistas.filter((x) => !x.anulada).reduce((s, x) => s + Number(x.monto), 0);

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={<>
        <Enlace a="/ventas/notas-credito/reporte" className="btn-secundario"><Icono nombre="grafico" />Reporte mensual</Enlace>
        {puede("devoluciones") && <button className="btn-primario" onClick={() => ir("/ventas/notas-credito/nueva")}><Icono nombre="nota" />Nueva nota de crédito</button>}
      </>}>Notas de crédito</Titulo>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <Pildoras valor={ver} onCambiar={setVer} opciones={[["", "Vigentes"], ["anuladas", "Anuladas"]]} />
        <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Nota, factura, devolución, NCF o cliente" />
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="nota" titulo="No hay notas de crédito aquí" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Nota", "Fecha", "Cliente", "Afecta", "Concepto"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Monto</th><th className="rotulo px-4 py-2.5">Se usó en</th>
            </tr></thead>
            <tbody>
              {vistas.map((x) => (
                <tr key={x.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${x.anulada ? "text-suave" : ""}`}>
                  <td className="px-4 py-2.5"><Enlace a={`/ventas/notas-credito/${x.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("NC", x.numero)}</Enlace>{x.ncf && <div className="font-mono text-xs text-suave">{x.ncf}</div>}</td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(x.fecha)}</td>
                  <td className="px-4 py-2.5">{x.cliente_nombre}</td>
                  <td className="whitespace-nowrap px-4 py-2.5"><Enlace a={`/facturas/${x.factura_id}`} className="font-mono hover:underline">{numeroDoc("F", x.factura_numero)}</Enlace><div className="font-mono text-xs text-suave">{numeroDoc("D", x.devolucion_numero)}</div></td>
                  <td className="max-w-72 px-4 py-2.5">{x.concepto}</td>
                  <td className="num px-4 py-2.5 font-medium">{rd(x.monto)}</td>
                  <td className="px-4 py-2.5"><Destino n={x} /></td>
                </tr>
              ))}
            </tbody>
            {ver === "" && <tfoot><tr className="border-t-2 border-borde font-semibold"><td colSpan={5} className="px-4 py-2.5">{vistas.length} nota{vistas.length === 1 ? "" : "s"}</td><td className="num px-4 py-2.5">{rd(total)}</td><td /></tr></tfoot>}
          </table>
        </section>
      )}
    </>
  );
}

/** Nueva nota de crédito: siempre de una devolución sin nota. Rebaja la factura; lo que sobra queda a favor o se devuelve. */
export function NuevaNotaCredito() {
  const { puede } = useSesion();
  const { params } = useRuta();
  const [pendientes, setPendientes] = useState(null);
  const [dev, setDev] = useState(null);           // { dv, factura, cuentas }
  const [destino, setDestino] = useState("a_favor");
  const [metodo, setMetodo] = useState("efectivo");
  const [cuenta, setCuenta] = useState("");
  const [concepto, setConcepto] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);

  useEffect(() => {
    q(db.from("vista_devoluciones").select("*").eq("anulada", false).is("nota_id", null).order("numero", { ascending: false }))
      .then(setPendientes).catch((e) => setError(e.message));
    if (params.get("devolucion")) elegir(Number(params.get("devolucion")));
  }, []);

  async function elegir(id) {
    setError("");
    try {
      const dv = await q(db.from("vista_devoluciones").select("*").eq("id", id).maybeSingle());
      if (!dv) return setError("La devolución no existe.");
      if (dv.anulada) return setError(`La devolución ${numeroDoc("D", dv.numero)} está anulada.`);
      if (dv.nota_id) return ir(`/ventas/notas-credito/${dv.nota_id}`, { reemplazar: true });
      const [factura, cuentas] = await Promise.all([
        q(db.from("vista_facturas").select("*").eq("id", dv.factura_id).maybeSingle()),
        q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("id")),
      ]);
      setDev({ dv, factura, cuentas });
      const caja = cuentas.find((x) => x.tipo === "caja") ?? cuentas[0];
      setCuenta(caja ? String(caja.id) : "");
    } catch (e) { setError(e.message); }
  }

  function elegirMetodo(m) {
    setMetodo(m);
    const x = dev?.cuentas.find((k) => k.tipo === (m === "efectivo" ? "caja" : "banco"));
    if (x) setCuenta(String(x.id));
  }

  async function guardar() {
    setError(""); setOcupado(true);
    try {
      const r = await q(db.rpc("nota_credito_registrar", {
        p_devolucion: dev.dv.id, p_destino: destino, p_cuenta: destino === "reembolso" && cuenta ? Number(cuenta) : null,
        p_metodo: metodo, p_concepto: concepto || null,
      }));
      ir(`/ventas/notas-credito/${r.id}?nuevo=1`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setOcupado(false); }
  }

  if (!puede("devoluciones")) return <Vacio titulo="No tiene permiso para hacer notas de crédito" />;
  const saldo = Math.max(Number(dev?.factura?.saldo ?? 0), 0);
  const monto = Number(dev?.dv.total ?? 0);
  const aFactura = Math.min(saldo, monto);
  const sobra = Math.round((monto - aFactura) * 100) / 100;

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/ventas/notas-credito")}><Icono nombre="volver" />Notas de crédito</button>
      <Titulo antetitulo="Ventas">Nueva nota de crédito</Titulo>
      <MensajeError>{error}</MensajeError>
      {!dev ? (
        <section className="tarjeta">
          <h2 className="border-b border-borde px-4 py-3 font-medium">Devoluciones sin nota de crédito</h2>
          {!pendientes ? <Cargando /> : pendientes.length === 0 ? <Vacio icono="devolucion" titulo="No hay devoluciones pendientes">Primero registre la devolución desde Ventas → Devoluciones.</Vacio> : (
            <ul className="divide-y divide-borde">
              {pendientes.map((d) => (
                <li key={d.id}>
                  <button className="flex w-full flex-wrap items-center gap-x-4 gap-y-1 px-4 py-3 text-left text-sm hover:bg-zinc-50" onClick={() => elegir(d.id)}>
                    <span className="w-24 font-mono font-medium">{numeroDoc("D", d.numero)}</span>
                    <span className="w-24 font-mono text-suave">{numeroDoc("F", d.factura_numero)}</span>
                    <span className="min-w-40 flex-1 font-medium">{d.cliente_nombre}<span className="ml-2 font-normal text-suave">{MOTIVOS_DEVOLUCION[d.motivo]}</span></span>
                    <span className="tabular-nums font-medium">{rd(d.total)}</span>
                    <Icono nombre="derecha" className="size-4 text-zinc-400" />
                  </button>
                </li>
              ))}
            </ul>
          )}
        </section>
      ) : (
        <div className="grid gap-4 lg:grid-cols-[1fr_22rem]">
          <section className="tarjeta space-y-4 p-5">
            <div className="flex flex-wrap items-center gap-x-8 gap-y-2 text-sm">
              <div><div className="rotulo">Devolución</div><Enlace a={`/ventas/devoluciones/${dev.dv.id}`} className="font-mono font-semibold underline underline-offset-4">{numeroDoc("D", dev.dv.numero)}</Enlace></div>
              <div><div className="rotulo">Factura</div><span className="font-mono">{numeroDoc("F", dev.dv.factura_numero)}</span></div>
              <div className="min-w-40 flex-1"><div className="rotulo">Cliente</div><span className="font-medium">{dev.dv.cliente_nombre}</span></div>
              <button className="btn-secundario" onClick={() => setDev(null)}>Otra devolución</button>
            </div>
            <div className="rounded-md bg-zinc-50 p-3 text-sm">{MOTIVOS_DEVOLUCION[dev.dv.motivo]} · {dev.dv.detalle}</div>
            <Campo etiqueta="Concepto (opcional)" ayuda="Si lo deja vacío: «Devolución D-… : motivo».">
              <input className="campo" value={concepto} onChange={(e) => setConcepto(e.target.value)} />
            </Campo>
            {sobra > 0 && (
              <div>
                <div className="mb-1.5 text-sm font-medium">Lo que sobra ({rd(sobra)})</div>
                <div className="grid gap-2 sm:grid-cols-2" role="radiogroup">
                  {[["a_favor", "Queda a favor del cliente", "Paga solo sus próximas facturas o lo pendiente"], ["reembolso", "Se le devuelve el dinero", "Sale de la caja o del banco"]].map(([v, t, sub]) => (
                    <button key={v} type="button" role="radio" aria-checked={destino === v} onClick={() => setDestino(v)}
                      className={`rounded-md border p-3 text-left text-sm ${destino === v ? "border-zinc-900 ring-1 ring-zinc-900" : "border-borde hover:bg-zinc-50"}`}>
                      <div className="font-medium">{t}</div><div className="text-xs text-suave">{sub}</div>
                    </button>
                  ))}
                </div>
                {destino === "reembolso" && (
                  <div className="mt-3 grid gap-3 sm:grid-cols-2">
                    <Campo etiqueta="Cómo se devuelve">
                      <select className="campo" value={metodo} onChange={(e) => elegirMetodo(e.target.value)}>
                        {Object.entries(METODOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                      </select>
                    </Campo>
                    <Campo etiqueta="Sale de la cuenta">
                      <select className="campo" value={cuenta} onChange={(e) => setCuenta(e.target.value)}>
                        {dev.cuentas.length === 0 && <option value="">Caja general</option>}
                        {dev.cuentas.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                      </select>
                    </Campo>
                  </div>
                )}
              </div>
            )}
          </section>
          <aside className="tarjeta h-fit space-y-2 p-5 text-sm">
            <div className="rotulo">Resumen</div>
            <div className="flex justify-between text-base font-semibold"><span>Nota de crédito</span><span className="tabular-nums">{rd(monto)}</span></div>
            <div className="flex justify-between"><span className="text-suave">Saldo de la factura</span><span className="tabular-nums">{rd(saldo)}</span></div>
            <div className="flex justify-between border-t border-borde pt-2"><span>Rebaja la factura</span><span className="tabular-nums">{rd(aFactura)}</span></div>
            {sobra > 0 && <div className="flex justify-between"><span>{destino === "reembolso" ? "Se devuelve en dinero" : "Queda a favor"}</span><span className="tabular-nums">{rd(sobra)}</span></div>}
            <MensajeError>{error}</MensajeError>
            <button className="btn-primario mt-2 w-full" onClick={guardar} disabled={ocupado}>{ocupado ? "Guardando…" : "Crear nota de crédito"}</button>
            <p className="text-xs text-suave">El número se pone solo. No se borra: se anula con motivo.</p>
          </aside>
        </div>
      )}
    </>
  );
}

/** Nota de crédito (imprimible) y anular. */
export function NotaCredito({ id }) {
  const { puede, empresa } = useSesion();
  const { params } = useRuta();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  async function cargar() {
    try {
      const n = await q(db.from("vista_notas_credito").select("*").eq("id", id).maybeSingle());
      if (!n) return setD({ noExiste: true });
      const [lineas, devolucion, apl, cliente] = await Promise.all([
        q(db.from("devolucion_lineas").select("*").eq("devolucion_id", n.devolucion_id).order("id")),
        q(db.from("devoluciones").select("*").eq("id", n.devolucion_id).maybeSingle()),
        n.pago_id ? q(db.from("pago_aplicaciones").select("*").eq("pago_id", n.pago_id).order("id")) : [],
        q(db.from("clientes").select("*").eq("id", n.cliente_id).maybeSingle()),
      ]);
      const facturas = apl.length ? await q(db.from("facturas").select("id, numero").in("id", apl.map((a) => a.factura_id))) : [];
      setD({ n, lineas, devolucion, cliente, apl: apl.map((a) => ({ ...a, numero: facturas.find((f) => f.id === a.factura_id)?.numero })) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);
  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="La nota de crédito no existe" />;
  const { n, lineas, devolucion: dv, cliente, apl } = d;

  async function anular() {
    const motivo = prompt("Motivo de la anulación (la factura vuelve a deber lo que la nota rebajó):");
    if (motivo == null) return;
    setError("");
    try { await q(db.rpc("nota_credito_anular", { p_nota: id, p_motivo: motivo })); await cargar(); }
    catch (e) { setError(e.message); }
  }

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/ventas/notas-credito")}><Icono nombre="volver" />Notas de crédito</button>
        {params.get("nuevo") && <Aviso tono="ok" titulo={`Nota de crédito ${numeroDoc("NC", n.numero)} creada por ${rd(n.monto)}`}>
          {[n.aplicado > 0 && `${rd(n.aplicado)} rebajados de facturas`, n.a_favor > 0 && `${rd(n.a_favor)} a favor del cliente`, n.reembolsado > 0 && `${rd(n.reembolsado)} devueltos desde ${n.cuenta_nombre}`].filter(Boolean).join(" · ")}.
        </Aviso>}
        <div className="mb-4 flex flex-wrap gap-2">
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
          <Enlace a={`/finanzas/clientes/${n.cliente_id}`} className="btn-secundario">Estado de cuenta</Enlace>
          {!n.anulada && puede("devoluciones") && <button className="btn-fantasma ml-auto text-error" onClick={anular}>Anular nota de crédito</button>}
        </div>
        <MensajeError>{error}</MensajeError>
      </div>
      <article className="tarjeta mx-auto max-w-4xl p-8 text-sm print:max-w-none print:border-0 print:p-0">
        <header className="flex flex-wrap items-start justify-between gap-4 border-b border-zinc-300 pb-4">
          <div>
            <div className="text-lg font-bold">{empresa.nombre}</div>
            <div className="text-zinc-600">{[empresa.rnc && `RNC: ${empresa.rnc}`, empresa.telefono && `Tel.: ${empresa.telefono}`].filter(Boolean).join(" · ")}</div>
            {empresa.direccion && <div className="text-zinc-600">{empresa.direccion}</div>}
          </div>
          <div className="text-right">
            <div className="text-xl font-bold tracking-wide">NOTA DE CRÉDITO</div>
            <div className="font-mono text-lg font-semibold">{numeroDoc("NC", n.numero)}</div>
            {n.ncf && <div className="font-mono">NCF: {n.ncf}</div>}
            {n.ncf_vence && <div className="text-zinc-600">Válido hasta {dia(n.ncf_vence)}</div>}
            <div className="text-zinc-600">{fecha(n.fecha)}</div>
            {n.anulada && <div className="mt-1 font-bold text-error">ANULADA{n.motivo_anulacion ? `: ${n.motivo_anulacion}` : ""}</div>}
          </div>
        </header>
        <dl className="grid gap-x-6 gap-y-2 border-b border-zinc-300 py-4 sm:grid-cols-[10rem_1fr]">
          <dt className="text-zinc-600">Cliente</dt>
          <dd><span className="font-semibold">{n.cliente_nombre}</span> <span className="font-mono text-zinc-500">{codigoCliente(cliente?.codigo ?? 0)}</span>{n.cliente_rnc && <span className="text-zinc-600"> · RNC/Cédula {n.cliente_rnc}</span>}</dd>
          <dt className="text-zinc-600">Afecta la factura</dt><dd className="font-mono">{numeroDoc("F", n.factura_numero)}{n.ncf_modificado ? ` · NCF modificado ${n.ncf_modificado}` : n.factura_ncf ? ` · NCF ${n.factura_ncf}` : ""}</dd>
          <dt className="text-zinc-600">Devolución</dt><dd>{numeroDoc("D", n.devolucion_numero)} · {MOTIVOS_DEVOLUCION[dv?.motivo]}: {dv?.detalle}</dd>
          <dt className="text-zinc-600">Concepto</dt><dd>{n.concepto}</dd>
        </dl>
        <table className="mt-4 w-full">
          <thead><tr className="border-b-2 border-zinc-800 text-left">
            <th className="py-2 pr-3">Referencia</th><th className="py-2 pr-3">Descripción</th>
            <th className="py-2 pr-3 text-right">Cant.</th><th className="py-2 pr-3 text-right">Precio</th><th className="py-2 text-right">Importe</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className="border-b border-zinc-200">
                <td className="py-2 pr-3 font-mono">{l.referencia}</td><td className="py-2 pr-3">{l.descripcion}</td>
                <td className="py-2 pr-3 text-right tabular-nums">{l.cantidad}</td><td className="py-2 pr-3 text-right tabular-nums">{rd(l.precio)}</td>
                <td className="py-2 text-right tabular-nums">{rd(l.importe)}</td>
              </tr>
            ))}
          </tbody>
        </table>
        <div className="mt-4 flex flex-wrap justify-between gap-6">
          <div className="min-w-60 flex-1">
            <div className="rotulo mb-1">Aplicación</div>
            <ul className="space-y-0.5">
              {apl.map((a) => <li key={a.id} className="flex justify-between gap-4"><span>Factura {numeroDoc("F", a.numero)}</span><span className="tabular-nums">{rd(a.monto)}</span></li>)}
              {!n.anulada && n.a_favor > 0 && <li className="flex justify-between gap-4"><span>Saldo a favor del cliente</span><span className="tabular-nums">{rd(n.a_favor)}</span></li>}
              {!n.anulada && n.reembolsado > 0 && <li className="flex justify-between gap-4"><span>Devuelto en {METODOS[n.reembolso_metodo]?.toLowerCase()} ({n.cuenta_nombre})</span><span className="tabular-nums">{rd(n.reembolsado)}</span></li>}
            </ul>
          </div>
          <dl className="w-72 space-y-1">
            <div className="flex justify-between"><dt className="text-zinc-600">Subtotal</dt><dd className="tabular-nums">{rd(dv?.subtotal)}</dd></div>
            {Number(dv?.descuento) > 0 && <div className="flex justify-between"><dt className="text-zinc-600">Descuento</dt><dd className="tabular-nums">− {rd(dv.descuento)}</dd></div>}
            {Number(n.itbis) > 0 && <>
              <div className="flex justify-between text-xs text-zinc-500"><dt>Base imponible</dt><dd className="tabular-nums">{rd(n.base)}</dd></div>
              <div className="flex justify-between"><dt className="text-zinc-600">ITBIS</dt><dd className="tabular-nums">{rd(n.itbis)}</dd></div>
            </>}
            <div className="flex justify-between border-t border-zinc-800 pt-1 text-base font-bold"><dt>TOTAL</dt><dd className="tabular-nums">{rd(n.monto)}</dd></div>
          </dl>
        </div>
        <p className="mt-4 text-xs text-zinc-600">Registró: {n.creado_nombre ?? "—"}</p>
        <div className="mt-12 grid grid-cols-2 gap-12">
          <div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Autorizado por</div>
          <div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Recibido por (cliente)</div>
        </div>
      </article>
    </>
  );
}

/** Reporte mensual de notas de crédito: por mes (cantidad, monto, cómo se usó) y por motivo. */
export function ReporteNotasCredito() {
  const [anio, setAnio] = useState(Number(hoyRD().slice(0, 4)));
  const [mes, setMes] = useState(null);
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    setFilas(null); setMes(null);
    q(db.from("vista_notas_credito").select("*").eq("anulada", false)
      .gte("fecha", `${anio}-01-01T00:00:00-04:00`).lte("fecha", `${anio}-12-31T23:59:59-04:00`).order("fecha"))
      .then(setFilas).catch((e) => setError(e.message));
  }, [anio]);

  const mesDe = (f) => Number(new Intl.DateTimeFormat("en-CA", { timeZone: "America/Santo_Domingo", month: "numeric" }).format(new Date(f))) - 1;
  const porMes = useMemo(() => MESES.map((nombre, i) => {
    const l = (filas ?? []).filter((x) => mesDe(x.fecha) === i);
    const s = (k) => l.reduce((t, x) => t + Number(x[k]), 0);
    return { i, nombre, cantidad: l.length, monto: s("monto"), aplicado: s("aplicado"), a_favor: s("a_favor"), reembolsado: s("reembolsado"), notas: l };
  }), [filas]);
  const elegidas = mes == null ? filas ?? [] : porMes[mes].notas;
  const porMotivo = Object.entries(elegidas.reduce((acc, x) => ({ ...acc, [x.devolucion_motivo]: (acc[x.devolucion_motivo] ?? 0) + Number(x.monto) }), {})).sort((a, b) => b[1] - a[1]);
  const total = (k) => porMes.reduce((t, m) => t + m[k], 0);
  const maximo = Math.max(...porMes.map((m) => m.monto), 1);

  return (
    <>
      <Titulo antetitulo="Ventas · Notas de crédito" acciones={<>
        <select className="campo w-28" value={anio} onChange={(e) => setAnio(Number(e.target.value))} aria-label="Año">
          {Array.from({ length: 5 }, (_, i) => Number(hoyRD().slice(0, 4)) - i).map((a) => <option key={a}>{a}</option>)}
        </select>
        <button className="btn-secundario no-imprimir" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
      </>}>Reporte mensual {anio}</Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Notas de crédito" valor={String(total("cantidad"))} detalle={`Año ${anio}, sin anuladas`} />
            <Metrica titulo="Monto total" valor={rd(total("monto"))} />
            <Metrica titulo="Rebajado de facturas" valor={rd(total("aplicado"))} />
            <Metrica titulo="Devuelto en dinero" valor={rd(total("reembolsado"))} tono={total("reembolsado") > 0 ? "text-aviso" : ""} detalle={`A favor de clientes: ${rd(total("a_favor"))}`} />
          </div>
          <div className="grid gap-4 lg:grid-cols-[1fr_20rem]">
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  <th className="rotulo px-4 py-2.5">Mes</th><th className="rotulo px-3 py-2.5 text-right">Notas</th>
                  {["Monto", "A facturas", "A favor", "Devuelto"].map((x) => <th key={x} className="rotulo px-3 py-2.5 text-right">{x}</th>)}
                  <th className="rotulo w-40 px-3 py-2.5" />
                </tr></thead>
                <tbody>
                  {porMes.map((m) => (
                    <tr key={m.i} onClick={() => m.cantidad && setMes(mes === m.i ? null : m.i)}
                      className={`border-b border-borde last:border-0 ${m.cantidad ? "cursor-pointer hover:bg-zinc-50" : "text-zinc-400"} ${mes === m.i ? "bg-zinc-100 font-medium" : ""}`}>
                      <td className="px-4 py-2">{m.nombre}</td><td className="px-3 py-2 text-right tabular-nums">{m.cantidad || "—"}</td>
                      <td className="num px-3 py-2 font-medium">{m.monto ? rd(m.monto) : "—"}</td>
                      <td className="num px-3 py-2">{m.aplicado ? rd(m.aplicado) : "—"}</td>
                      <td className="num px-3 py-2">{m.a_favor ? rd(m.a_favor) : "—"}</td>
                      <td className="num px-3 py-2">{m.reembolsado ? rd(m.reembolsado) : "—"}</td>
                      <td className="px-3 py-2"><div className="h-2 rounded-full bg-zinc-100"><div className="h-2 rounded-full bg-zinc-800" style={{ width: `${(m.monto / maximo) * 100}%` }} /></div></td>
                    </tr>
                  ))}
                </tbody>
                <tfoot><tr className="border-t-2 border-borde font-semibold">
                  <td className="px-4 py-2.5">Total</td><td className="px-3 py-2.5 text-right tabular-nums">{total("cantidad")}</td>
                  <td className="num px-3 py-2.5">{rd(total("monto"))}</td><td className="num px-3 py-2.5">{rd(total("aplicado"))}</td>
                  <td className="num px-3 py-2.5">{rd(total("a_favor"))}</td><td className="num px-3 py-2.5">{rd(total("reembolsado"))}</td><td />
                </tr></tfoot>
              </table>
            </section>
            <section className="tarjeta h-fit p-4">
              <h2 className="mb-3 font-medium">Por motivo {mes != null && <span className="text-suave">· {MESES[mes]}</span>}</h2>
              {porMotivo.length === 0 ? <p className="text-sm text-suave">Sin notas de crédito.</p> : (
                <ul className="space-y-2 text-sm">
                  {porMotivo.map(([k, v]) => (
                    <li key={k}>
                      <div className="flex justify-between"><span>{MOTIVOS_DEVOLUCION[k] ?? k}</span><span className="tabular-nums">{rd(v)}</span></div>
                      <div className="mt-1 h-1.5 rounded-full bg-zinc-100"><div className="h-1.5 rounded-full bg-zinc-700" style={{ width: `${(v / porMotivo[0][1]) * 100}%` }} /></div>
                    </li>
                  ))}
                </ul>
              )}
            </section>
          </div>
          {mes != null && (
            <section className="tarjeta mt-4 overflow-x-auto">
              <h2 className="border-b border-borde px-4 py-3 font-medium">Notas de {MESES[mes]} {anio}</h2>
              <table className="w-full text-sm">
                <thead><tr className="bg-zinc-50 text-left">{["Nota", "NCF", "Fecha", "Cliente", "Factura", "Motivo"].map((x) => <th key={x} className="rotulo px-4 py-2">{x}</th>)}<th className="rotulo px-4 py-2 text-right">Monto</th></tr></thead>
                <tbody>
                  {porMes[mes].notas.map((x) => (
                    <tr key={x.id} className="border-t border-borde">
                      <td className="px-4 py-2"><Enlace a={`/ventas/notas-credito/${x.id}`} className="font-mono underline underline-offset-4">{numeroDoc("NC", x.numero)}</Enlace></td>
                      <td className="px-4 py-2 font-mono">{x.ncf ?? "—"}</td><td className="px-4 py-2">{dia(x.fecha)}</td>
                      <td className="px-4 py-2">{x.cliente_nombre}</td><td className="px-4 py-2 font-mono">{numeroDoc("F", x.factura_numero)}</td>
                      <td className="px-4 py-2">{MOTIVOS_DEVOLUCION[x.devolucion_motivo]}</td><td className="num px-4 py-2">{rd(x.monto)}</td>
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
