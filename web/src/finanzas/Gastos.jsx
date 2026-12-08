import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { METODOS, dia, fecha, hoyRD, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Metrica, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { TIPOS_606 } from "./Fiscal";

export const CATEGORIAS_GASTO = ["Alquiler", "Nómina", "Electricidad", "Agua", "Teléfono e internet", "Combustible", "Transporte y envíos",
  "Mantenimiento y reparaciones", "Impuestos", "Publicidad", "Materiales de oficina", "Limpieza", "Compras de mercancía", "Comisiones bancarias",
  "Pago de impuestos aduanales", "Pago de flete de importación", "Pago de gastos de importación", "Otros"];

/** Tipo del 606 que se propone según la categoría (la base propone lo mismo si no se elige). */
const tipoDe = (c) => ({ "Nómina": "01", Alquiler: "03", "Comisiones bancarias": "07", "Compras de mercancía": "09", Impuestos: "06" }[c] ?? "02");

const primeroDelMes = () => `${hoyRD().slice(0, 8)}01`;

/** Gastos del negocio, por fecha y categoría. Se anulan con motivo; no se borran. */
export function Gastos() {
  const { puede } = useSesion();
  const { params } = useRuta();
  const [desde, setDesde] = useState(primeroDelMes);
  const [hasta, setHasta] = useState(hoyRD);
  const [categoria, setCategoria] = useState("");
  const [anulados, setAnulados] = useState(false);
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [recarga, setRecarga] = useState(0);

  useEffect(() => {
    setFilas(null);
    let c = db.from("vista_gastos").select("*").order("fecha", { ascending: false }).order("numero", { ascending: false }).limit(1000);
    if (desde) c = c.gte("fecha", desde);
    if (hasta) c = c.lte("fecha", hasta);
    if (categoria) c = c.eq("categoria", categoria);
    if (!anulados) c = c.eq("anulado", false);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [desde, hasta, categoria, anulados, recarga]);

  if (!puede("gastos", "finanzas")) return <Vacio titulo="No tiene permiso para ver los gastos" />;

  async function anular(g) {
    const motivo = prompt(`Motivo para anular el gasto ${numeroDoc("G", g.numero)} (${rd(g.monto)}):`);
    if (motivo == null) return;
    setError("");
    try { await q(db.rpc("gasto_anular", { p_gasto: g.id, p_motivo: motivo })); setRecarga((n) => n + 1); }
    catch (e) { setError(e.message); }
  }

  const validos = (filas ?? []).filter((g) => !g.anulado);
  const total = validos.reduce((s, g) => s + Number(g.monto), 0);
  const porCategoria = Object.entries(validos.reduce((a, g) => ({ ...a, [g.categoria]: (a[g.categoria] ?? 0) + Number(g.monto) }), {})).sort((a, b) => b[1] - a[1]);

  return (
    <>
      <Titulo antetitulo="Finanzas" acciones={puede("gastos") && <button className="btn-primario" onClick={() => ir("/finanzas/gastos/nuevo")}><Icono nombre="mas" />Registrar gasto</button>}>Gastos</Titulo>
      {params.get("nuevo") && <Aviso tono="ok">Gasto registrado.</Aviso>}
      <section className="tarjeta mb-4 grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-[10rem_10rem_1fr_auto]">
        <Campo etiqueta="Desde"><input type="date" className="campo" value={desde} onChange={(e) => setDesde(e.target.value)} /></Campo>
        <Campo etiqueta="Hasta"><input type="date" className="campo" value={hasta} onChange={(e) => setHasta(e.target.value)} /></Campo>
        <Campo etiqueta="Categoría">
          <select className="campo" value={categoria} onChange={(e) => setCategoria(e.target.value)}>
            <option value="">Todas</option>{CATEGORIAS_GASTO.map((c) => <option key={c}>{c}</option>)}
          </select>
        </Campo>
        <label className="flex items-center gap-2 self-end pb-2 text-sm"><input type="checkbox" className="size-4 accent-zinc-900" checked={anulados} onChange={(e) => setAnulados(e.target.checked)} />Ver anulados</label>
      </section>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Total del período" valor={rd(total)} detalle={`${validos.length} gasto${validos.length === 1 ? "" : "s"}`} />
            {porCategoria.slice(0, 3).map(([c, v]) => <Metrica key={c} titulo={c} valor={rd(v)} detalle={total > 0 ? `${Math.round((v / total) * 100)} % del total` : ""} />)}
          </div>
          {filas.length === 0 ? <div className="tarjeta"><Vacio icono="dinero" titulo="No hay gastos en estas fechas" /></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  {["Gasto", "Fecha", "Categoría", "Descripción", "Pagado a", "Forma de pago", "Cuenta"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                  <th className="rotulo px-4 py-2.5 text-right">Monto</th><th className="rotulo px-4 py-2.5">Registró</th><th />
                </tr></thead>
                <tbody>
                  {filas.map((g) => (
                    <tr key={g.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${g.anulado ? "text-suave" : ""}`}>
                      <td className={`px-4 py-2.5 font-mono ${g.anulado ? "line-through" : ""}`}>{numeroDoc("G", g.numero)}</td>
                      <td className="whitespace-nowrap px-4 py-2.5">{dia(g.fecha)}</td>
                      <td className="px-4 py-2.5">{g.categoria}</td>
                      <td className="px-4 py-2.5">{g.descripcion}{(g.ncf || g.documento) && <div className="text-xs text-suave">{g.ncf ? <>NCF <span className="font-mono">{g.ncf}</span></> : <>Comprobante {g.documento}</>}{Number(g.itbis) > 0 && ` · ITBIS ${rd(g.itbis)}`}</div>}{g.anulado && <div className="text-xs text-error">Anulado: {g.motivo_anulacion}</div>}</td>
                      <td className="px-4 py-2.5">{g.beneficiario ?? "—"}</td>
                      <td className="px-4 py-2.5">{METODOS[g.metodo]}</td>
                      <td className="px-4 py-2.5">{g.cuenta_nombre}</td>
                      <td className={`num px-4 py-2.5 font-medium ${g.anulado ? "line-through" : ""}`}>{rd(g.monto)}</td>
                      <td className="px-4 py-2.5">{g.creado_nombre}</td>
                      <td className="px-2 py-2.5 text-right">{!g.anulado && puede("gastos") && <button className="btn-fantasma py-1 text-error" onClick={() => anular(g)}>Anular</button>}</td>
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

export function NuevoGasto() {
  const { puede } = useSesion();
  const [cuentas, setCuentas] = useState([]);
  const [f, setF] = useState({ fecha: hoyRD(), categoria: "", descripcion: "", monto: "", metodo: "efectivo", cuenta: "", beneficiario: "", documento: "", rnc: "", ncf: "", tipo: "", itbis: "" });
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);
  const poner = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.value }));

  useEffect(() => {
    q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("id")).then((c) => {
      setCuentas(c);
      const caja = c.find((x) => x.tipo === "caja") ?? c[0];
      if (caja) setF((v) => ({ ...v, cuenta: String(caja.id) }));
    }).catch(() => {});
  }, []);

  if (!puede("gastos")) return <Vacio titulo="No tiene permiso para registrar gastos" />;

  function metodo(e) {
    const m = e.target.value;
    const x = cuentas.find((k) => k.tipo === (m === "efectivo" ? "caja" : "banco"));
    setF((v) => ({ ...v, metodo: m, cuenta: x ? String(x.id) : v.cuenta }));
  }

  async function guardar(e) {
    e.preventDefault(); setError("");
    if (!f.categoria) return setError("Elija la categoría.");
    if (!f.descripcion.trim()) return setError("Escriba en qué se gastó.");
    if (!(Number(f.monto) > 0)) return setError("Escriba el monto.");
    if (f.fecha > hoyRD()) return setError("La fecha no puede ser futura.");
    if (f.itbis && !(Number(f.itbis) >= 0 && Number(f.itbis) <= Number(f.monto))) return setError("El ITBIS no puede pasar del monto.");
    setGuardando(true);
    try {
      await q(db.rpc("gasto_registrar", {
        p_categoria: f.categoria, p_descripcion: f.descripcion.trim(), p_monto: Number(f.monto), p_cuenta: f.cuenta ? Number(f.cuenta) : null,
        p_metodo: f.metodo, p_fecha: f.fecha, p_beneficiario: f.beneficiario || null, p_documento: f.documento || null,
        p_rnc: f.rnc || null, p_ncf: f.ncf || null, p_tipo_gasto: f.tipo || tipoDe(f.categoria), p_itbis: f.itbis ? Number(f.itbis) : 0,
      }));
      ir("/finanzas/gastos?nuevo=1", { reemplazar: true });
    } catch (err) { setError(err.message); }
    finally { setGuardando(false); }
  }

  return (
    <div className="mx-auto max-w-2xl">
      <h1 className="mb-4 text-2xl font-semibold tracking-tight">Registrar gasto</h1>
      <form onSubmit={guardar} className="tarjeta grid gap-4 p-5 sm:grid-cols-2">
        <Campo etiqueta="Fecha"><input type="date" className="campo" value={f.fecha} max={hoyRD()} onChange={poner("fecha")} /></Campo>
        <Campo etiqueta="Categoría">
          <select className="campo" value={f.categoria} onChange={poner("categoria")} required>
            <option value="">Elija…</option>{CATEGORIAS_GASTO.map((c) => <option key={c}>{c}</option>)}
          </select>
        </Campo>
        <Campo etiqueta="Descripción" className="sm:col-span-2"><input className="campo" value={f.descripcion} onChange={poner("descripcion")} placeholder="Ej.: factura de luz de noviembre" required /></Campo>
        <Campo etiqueta="Monto (RD$)"><input className="campo text-lg font-semibold tabular-nums" value={f.monto} onChange={poner("monto")} inputMode="decimal" required /></Campo>
        <Campo etiqueta="Pagado a (opcional)"><input className="campo" value={f.beneficiario} onChange={poner("beneficiario")} placeholder="Suplidor o persona" /></Campo>
        <Campo etiqueta="Forma de pago"><select className="campo" value={f.metodo} onChange={metodo}>{Object.entries(METODOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></Campo>
        <Campo etiqueta="Sale de la cuenta">
          <select className="campo" value={f.cuenta} onChange={poner("cuenta")}>
            {cuentas.length === 0 && <option value="">Caja general</option>}
            {cuentas.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
          </select>
        </Campo>
        <Campo etiqueta="Recibo o factura (opcional)" ayuda="Número interno del documento del gasto."><input className="campo" value={f.documento} onChange={poner("documento")} /></Campo>
        <fieldset className="grid gap-4 rounded-md border border-borde p-4 sm:col-span-2 sm:grid-cols-2">
          <legend className="px-1 text-sm font-semibold">Comprobante fiscal del suplidor (Formato 606)</legend>
          <p className="-mt-1 text-xs text-suave sm:col-span-2">Si el suplidor dio factura con NCF, llénelo para que el gasto vaya al 606. Sin NCF el gasto queda fuera del 606.</p>
          <Campo etiqueta="RNC / cédula del suplidor"><input className="campo font-mono" value={f.rnc} onChange={poner("rnc")} placeholder="9 u 11 dígitos" /></Campo>
          <Campo etiqueta="NCF"><input className="campo font-mono uppercase" value={f.ncf} onChange={poner("ncf")} placeholder="B0100000001" /></Campo>
          <Campo etiqueta="ITBIS incluido en el monto (RD$)"><input className="campo tabular-nums" inputMode="decimal" value={f.itbis} onChange={poner("itbis")} placeholder="0.00" /></Campo>
          <Campo etiqueta="Tipo de gasto (DGII)">
            <select className="campo" value={f.tipo || tipoDe(f.categoria)} onChange={poner("tipo")}>
              {Object.entries(TIPOS_606).map(([k, t]) => <option key={k} value={k}>{k} · {t}</option>)}
            </select>
          </Campo>
        </fieldset>
        <div className="sm:col-span-2"><MensajeError>{error}</MensajeError></div>
        <div className="flex justify-end gap-2 sm:col-span-2">
          <button type="button" className="btn-secundario" onClick={() => ir("/finanzas/gastos")}>Cancelar</button>
          <button className="btn-primario" disabled={guardando}>{guardando ? "Guardando…" : "Registrar gasto"}</button>
        </div>
      </form>
    </div>
  );
}

const TIPOS_CUENTA = { caja: "Caja", banco: "Banco", otro: "Otra" };

/** Caja y bancos: saldo de cada cuenta, cuentas nuevas y transferencias entre ellas. */
export function Cuentas() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [nueva, setNueva] = useState(false);
  const [transferir, setTransferir] = useState(false);
  const [recarga, setRecarga] = useState(0);
  useEffect(() => { q(db.from("vista_cuentas").select("*").order("id")).then(setFilas).catch((e) => setError(e.message)); }, [recarga]);
  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para ver las cuentas" />;
  const activas = (filas ?? []).filter((c) => c.activa);

  return (
    <>
      <Titulo antetitulo="Finanzas" acciones={<>
        <button className="btn-secundario" onClick={() => setTransferir(true)} disabled={activas.length < 2}><Icono nombre="cruce" />Transferir</button>
        <button className="btn-primario" onClick={() => setNueva(true)}><Icono nombre="mas" />Nueva cuenta</button>
      </>}>Caja y bancos</Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="banco" titulo="Todavía no hay cuentas">Cree la caja y las cuentas de banco. Si factura de contado sin cuentas, se crea «Caja general».</Vacio></div> : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            {filas.map((c) => (
              <Enlace key={c.id} a={`/finanzas/cuentas/${c.id}`} className={`tarjeta block p-4 hover:bg-zinc-50 ${c.activa ? "" : "opacity-60"}`}>
                <div className="flex items-center gap-2 text-sm"><Icono nombre={c.tipo === "banco" ? "banco" : "dinero"} className="size-4 text-suave" /><span className="font-medium">{c.nombre}</span></div>
                <div className={`mt-2 text-2xl font-semibold tabular-nums ${c.saldo < 0 ? "text-error" : ""}`}>{rd(c.saldo)}</div>
                <div className="text-xs text-suave">{TIPOS_CUENTA[c.tipo]}{c.numero ? ` · ${c.numero}` : ""}{c.activa ? "" : " · inactiva"}</div>
              </Enlace>
            ))}
          </div>
          <p className="text-sm text-suave">Total en cuentas activas: <b className="text-tinta tabular-nums">{rd(activas.reduce((s, c) => s + Number(c.saldo), 0))}</b>. Saldo = saldo inicial + cobros − gastos ± transferencias.</p>
        </>
      )}
      {nueva && <FormCuenta onCerrar={() => setNueva(false)} onListo={() => setRecarga((n) => n + 1)} />}
      {transferir && <Transferir cuentas={activas} onCerrar={() => setTransferir(false)} onListo={() => setRecarga((n) => n + 1)} />}
    </>
  );
}

function FormCuenta({ cuenta, onCerrar, onListo }) {
  const [f, setF] = useState({ nombre: cuenta?.nombre ?? "", tipo: cuenta?.tipo ?? "banco", numero: cuenta?.numero ?? "", saldo_inicial: String(cuenta?.saldo_inicial ?? "0"), activa: cuenta?.activa ?? true });
  const [error, setError] = useState("");
  const poner = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }));
  async function guardar(e) {
    e.preventDefault(); setError("");
    if (!f.nombre.trim()) return setError("Escriba el nombre de la cuenta.");
    try {
      if (cuenta) await q(db.from("cuentas").update({ nombre: f.nombre.trim(), tipo: f.tipo, numero: f.numero.trim() || null, activa: f.activa }).eq("id", cuenta.id));
      else await q(db.rpc("cuenta_crear", { p_nombre: f.nombre.trim(), p_tipo: f.tipo, p_numero: f.numero.trim() || null, p_saldo_inicial: Number(f.saldo_inicial) || 0 }));
      onListo(); onCerrar();
    } catch (err) { setError(err.message); }
  }
  return (
    <Ventana titulo={cuenta ? `Editar ${cuenta.nombre}` : "Nueva cuenta"} onCerrar={onCerrar} ancho="max-w-md">
      <form onSubmit={guardar} className="space-y-4">
        <Campo etiqueta="Nombre"><input className="campo" value={f.nombre} onChange={poner("nombre")} placeholder="Ej.: Banco Popular corriente" autoFocus /></Campo>
        <div className="grid grid-cols-2 gap-4">
          <Campo etiqueta="Tipo"><select className="campo" value={f.tipo} onChange={poner("tipo")}>{Object.entries(TIPOS_CUENTA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></Campo>
          <Campo etiqueta="Número (opcional)"><input className="campo" value={f.numero} onChange={poner("numero")} /></Campo>
        </div>
        {!cuenta && <Campo etiqueta="Saldo inicial (RD$)" ayuda="Lo que hay hoy en la cuenta."><input className="campo tabular-nums" value={f.saldo_inicial} onChange={poner("saldo_inicial")} inputMode="decimal" /></Campo>}
        {cuenta && <label className="flex items-center gap-2 text-sm"><input type="checkbox" className="size-4 accent-zinc-900" checked={f.activa} onChange={poner("activa")} />Cuenta activa</label>}
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2"><button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button><button className="btn-primario">Guardar</button></div>
      </form>
    </Ventana>
  );
}

function Transferir({ cuentas, onCerrar, onListo }) {
  const [de, setDe] = useState(String(cuentas.find((c) => c.tipo === "caja")?.id ?? cuentas[0]?.id ?? ""));
  const [a, setA] = useState(String(cuentas.find((c) => c.tipo === "banco")?.id ?? cuentas[1]?.id ?? ""));
  const [monto, setMonto] = useState("");
  const [notas, setNotas] = useState("");
  const [error, setError] = useState("");
  async function guardar(e) {
    e.preventDefault(); setError("");
    if (de === a) return setError("Elija dos cuentas distintas.");
    if (!(Number(monto) > 0)) return setError("Escriba el monto.");
    try { await q(db.rpc("cuenta_transferir", { p_de: Number(de), p_a: Number(a), p_monto: Number(monto), p_notas: notas || null })); onListo(); onCerrar(); }
    catch (err) { setError(err.message); }
  }
  const opciones = cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre} ({rd(c.saldo)})</option>);
  return (
    <Ventana titulo="Transferir entre cuentas" onCerrar={onCerrar} ancho="max-w-md">
      <form onSubmit={guardar} className="space-y-4">
        <Campo etiqueta="De"><select className="campo" value={de} onChange={(e) => setDe(e.target.value)}>{opciones}</select></Campo>
        <Campo etiqueta="A"><select className="campo" value={a} onChange={(e) => setA(e.target.value)}>{opciones}</select></Campo>
        <Campo etiqueta="Monto (RD$)"><input className="campo tabular-nums" value={monto} onChange={(e) => setMonto(e.target.value)} inputMode="decimal" autoFocus /></Campo>
        <Campo etiqueta="Notas"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Ej.: depósito del día" /></Campo>
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2"><button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button><button className="btn-primario">Transferir</button></div>
      </form>
    </Ventana>
  );
}

/** Movimientos de una cuenta con saldo corrido. */
export function Cuenta({ id }) {
  const { puede } = useSesion();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [editar, setEditar] = useState(false);
  const [recarga, setRecarga] = useState(0);
  useEffect(() => {
    (async () => {
      try {
        const [c, movs] = await Promise.all([
          q(db.from("vista_cuentas").select("*").eq("id", id).maybeSingle()),
          q(db.from("vista_cuenta_movimientos").select("*").eq("cuenta_id", id).order("fecha")),
        ]);
        setD({ c, movs });
      } catch (e) { setError(e.message); }
    })();
  }, [id, recarga]);
  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para ver las cuentas" />;
  if (error) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (!d.c) return <Vacio titulo="La cuenta no existe" />;
  let saldo = Number(d.c.saldo_inicial);
  const filas = d.movs.map((m) => ({ ...m, saldo: (saldo += Number(m.monto)) })).reverse();
  const enlace = (m) => m.tipo === "cobro" ? `/finanzas/cobros/${m.doc_id}` : m.tipo === "gasto" ? "/finanzas/gastos" : null;
  const prefijo = { cobro: "R", gasto: "G", transferencia: "T" };

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/finanzas/cuentas")}><Icono nombre="volver" />Caja y bancos</button>
      <Titulo antetitulo={TIPOS_CUENTA[d.c.tipo]} acciones={<button className="btn-secundario" onClick={() => setEditar(true)}><Icono nombre="lapiz" />Editar</button>}>
        {d.c.nombre} · <span className="tabular-nums">{rd(d.c.saldo)}</span>
      </Titulo>
      <section className="tarjeta overflow-x-auto">
        <table className="w-full text-sm">
          <thead><tr className="border-b border-borde bg-zinc-50 text-left">
            {["Fecha", "Documento", "Detalle"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
            {["Entra", "Sale", "Saldo"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
          </tr></thead>
          <tbody>
            {filas.map((m, i) => (
              <tr key={i} className="border-b border-borde">
                <td className="whitespace-nowrap px-4 py-2">{m.tipo === "gasto" ? dia(m.fecha) : fecha(m.fecha)}</td>
                <td className="px-4 py-2 font-mono">{enlace(m) ? <Enlace a={enlace(m)} className="underline underline-offset-4">{numeroDoc(prefijo[m.tipo], m.numero)}</Enlace> : numeroDoc(prefijo[m.tipo], m.numero)}</td>
                <td className="px-4 py-2">{m.descripcion}</td>
                <td className="num px-4 py-2 text-ok">{m.monto > 0 ? rd(m.monto) : ""}</td>
                <td className="num px-4 py-2 text-error">{m.monto < 0 ? rd(-m.monto) : ""}</td>
                <td className="num px-4 py-2 font-medium">{rd(m.saldo)}</td>
              </tr>
            ))}
            <tr><td colSpan={5} className="px-4 py-2 text-suave">Saldo inicial</td><td className="num px-4 py-2">{rd(d.c.saldo_inicial)}</td></tr>
          </tbody>
        </table>
      </section>
      {editar && <FormCuenta cuenta={d.c} onCerrar={() => setEditar(false)} onListo={() => setRecarga((n) => n + 1)} />}
    </>
  );
}
