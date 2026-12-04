import { useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { METODOS, dia, fecha, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, EstadoPago, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { codigoCliente } from "../clientes/Clientes";
import { ElegirCliente } from "../conduces/NuevoConduce";

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();

/** Cuentas por cobrar: quién debe, cuánto está vencido y desde cuándo (antigüedad del saldo). */
export function CuentasCobrar() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [ver, setVer] = useState("deben");
  const [texto, setTexto] = useState("");
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_cxc").select("*").order("vencido", { ascending: false }).order("saldo", { ascending: false }))
      .then(setFilas).catch((e) => setError(e.message));
  }, []);
  if (!puede("cobros", "finanzas")) return <Vacio titulo="No tiene permiso para ver las cuentas por cobrar" />;

  const t = normal(texto.trim());
  const vistas = (filas ?? []).filter((c) => (ver === "deben" ? c.saldo > 0 : ver === "vencidos" ? c.vencido > 0 : ver === "favor" ? c.a_favor > 0 : c.saldo > 0 || c.a_favor > 0)
    && (!t || normal(c.nombre).includes(t) || String(c.codigo) === t));
  const deben = (filas ?? []).filter((c) => c.saldo > 0);
  const total = (k, l = deben) => l.reduce((s, c) => s + Number(c[k]), 0);
  const vencidos = deben.filter((c) => c.vencido > 0);

  return (
    <>
      <Titulo antetitulo="Finanzas" acciones={puede("cobros") && <button className="btn-primario" onClick={() => ir("/finanzas/cobros/nuevo")}><Icono nombre="dinero" />Registrar cobro</button>}>Cuentas por cobrar</Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : (
        <>
          {vencidos.length > 0 && (
            <Aviso tono="error" titulo={`${vencidos.length} cliente${vencidos.length === 1 ? "" : "s"} con facturas vencidas: ${rd(total("vencido"))}`}>
              {vencidos.slice(0, 4).map((c) => `${c.nombre} (${c.facturas_vencidas} · ${c.dias_max} días)`).join(" · ")}{vencidos.length > 4 && " …"}
            </Aviso>
          )}
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Total por cobrar" valor={rd(total("saldo"))} detalle={`${deben.length} cliente${deben.length === 1 ? "" : "s"} · ${total("facturas")} factura${total("facturas") === 1 ? "" : "s"}`} />
            <Metrica titulo="Al día" valor={rd(total("corriente"))} />
            <Metrica titulo="Vencido" valor={rd(total("vencido"))} tono={total("vencido") > 0 ? "text-error" : ""} detalle={`Más de 90 días: ${rd(total("d90"))}`} />
            <Metrica titulo="Saldos a favor (adelantos)" valor={rd(total("a_favor", filas))} detalle="Se aplican solos a la próxima factura" />
          </div>
          <div className="flex flex-wrap items-start justify-between gap-3">
            <Pildoras valor={ver} onCambiar={setVer} opciones={[["deben", "Deben"], ["vencidos", "Con vencidas"], ["favor", "Con saldo a favor"], ["todos", "Todos"]]} />
            <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Buscar cliente" />
          </div>
          {vistas.length === 0 ? <div className="tarjeta"><Vacio icono="dinero" titulo="Nadie en esta lista" /></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  <th className="rotulo px-4 py-2.5">Cliente</th>
                  {["Saldo", "Al día", "1–30 d", "31–60 d", "61–90 d", "+90 d", "A favor"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-3 py-2.5 text-right">{x}</th>)}
                  <th className="rotulo px-3 py-2.5">Crédito</th><th />
                </tr></thead>
                <tbody>
                  {vistas.map((c) => (
                    <tr key={c.cliente_id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                      <td className="px-4 py-2.5">
                        <Enlace a={`/finanzas/clientes/${c.cliente_id}`} className="font-medium underline decoration-zinc-300 underline-offset-4">{c.nombre}</Enlace>
                        <div className="text-xs text-suave">{codigoCliente(c.codigo)} · {c.facturas} factura{c.facturas === 1 ? "" : "s"}{c.telefono ? ` · ${c.telefono}` : ""}</div>
                      </td>
                      <td className="num px-3 py-2.5 font-semibold">{rd(c.saldo)}</td>
                      <td className="num px-3 py-2.5">{c.corriente > 0 ? rd(c.corriente) : "—"}</td>
                      {["d1_30", "d31_60", "d61_90", "d90"].map((k) => <td key={k} className={`num px-3 py-2.5 ${c[k] > 0 ? "font-medium text-error" : "text-suave"}`}>{c[k] > 0 ? rd(c[k]) : "—"}</td>)}
                      <td className="num px-3 py-2.5 text-ok">{c.a_favor > 0 ? rd(c.a_favor) : "—"}</td>
                      <td className="whitespace-nowrap px-3 py-2.5 text-xs">{c.credito_limite > 0 ? <>{rd(c.credito_limite)}<div className="text-suave">{c.credito_dias} días</div></> : <span className="text-suave">Contado</span>}</td>
                      <td className="px-3 py-2.5 text-right">{puede("cobros") && c.saldo > 0 && <Enlace a={`/finanzas/cobros/nuevo?cliente=${c.cliente_id}`} className="btn-secundario py-1">Cobrar</Enlace>}</td>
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

/** Estado de cuenta del cliente: facturas y cobros con saldo corrido, imprimible. */
export function EstadoCuenta({ id }) {
  const { puede, empresa } = useSesion();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [aviso, setAviso] = useState("");
  const [ver, setVer] = useState("facturas");

  async function cargar() {
    try {
      const [cliente, cxc, facturas, pagos, notas] = await Promise.all([
        q(db.from("clientes").select("*").eq("id", id).maybeSingle()),
        q(db.from("vista_cxc").select("*").eq("cliente_id", id).maybeSingle()),
        q(db.from("vista_facturas").select("*").eq("cliente_id", id).order("fecha")),
        q(db.from("vista_pagos").select("*").eq("cliente_id", id).order("fecha")),
        q(db.from("vista_notas_credito").select("*").eq("cliente_id", id).order("fecha")),
      ]);
      setD({ cliente, cxc, facturas, pagos, notas });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  // Libro: cada documento una vez, en orden, con el saldo que va quedando.
  const movimientos = useMemo(() => {
    if (!d) return [];
    const nota = (pid) => d.notas.find((n) => n.pago_id === pid);
    const m = [
      ...d.facturas.filter((f) => !f.anulada).map((f) => ({ fecha: f.fecha, doc: numeroDoc("F", f.numero), a: `/facturas/${f.id}`, ncf: f.ncf,
        texto: f.condicion === "credito" ? `Factura a crédito · vence ${dia(f.vence)}` : "Factura de contado", cargo: Number(f.total), abono: 0, factura: f })),
      ...d.pagos.filter((p) => !p.anulado).map((p) => p.tipo === "nota_credito"
        ? { fecha: p.fecha, doc: numeroDoc("NC", p.numero), a: `/ventas/notas-credito/${p.nota_credito_id}`, ncf: nota(p.id)?.ncf,
            texto: `Nota de crédito · devolución ${numeroDoc("D", nota(p.id)?.devolucion_numero)} de ${numeroDoc("F", nota(p.id)?.factura_numero)}`, cargo: 0, abono: Number(p.monto) }
        : { fecha: p.fecha, doc: numeroDoc("R", p.numero), a: `/finanzas/cobros/${p.id}`,
            texto: `Cobro · ${METODOS[p.metodo]}${p.referencia ? ` ${p.referencia}` : ""}`, cargo: 0, abono: Number(p.monto) }),
      ...d.notas.filter((n) => !n.anulada && n.reembolsado > 0).map((n) => ({ fecha: n.fecha, doc: numeroDoc("NC", n.numero), a: `/ventas/notas-credito/${n.id}`, ncf: n.ncf,
        texto: `Devolución del dinero de la nota de crédito (${n.cuenta_nombre ?? "caja"})`, cargo: Number(n.reembolsado), abono: 0 })),
    ].sort((x, y) => new Date(x.fecha) - new Date(y.fecha) || (y.cargo ? 1 : 0) - (x.cargo ? 1 : 0));
    let saldo = 0;
    return m.map((x) => ({ ...x, saldo: (saldo += x.cargo - x.abono) }));
  }, [d]);

  if (!puede("cobros", "finanzas")) return <Vacio titulo="No tiene permiso para ver estados de cuenta" />;
  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (!d.cliente) return <Vacio titulo="El cliente no existe" />;
  const { cliente: c, cxc } = d;
  const validas = d.facturas.filter((f) => !f.anulada);
  const pendientes = validas.filter((f) => f.saldo > 0);
  const facturasVista = ver === "pendientes" ? pendientes : validas;
  const suma = (l, k) => l.reduce((s, f) => s + Number(f[k]), 0);

  async function aplicar() {
    setError(""); setAviso("");
    try {
      const n = await q(db.rpc("cliente_aplicar_a_favor", { p_cliente: id }));
      setAviso(Number(n) > 0 ? `Se aplicaron ${rd(n)} a sus facturas pendientes.` : "No había nada que aplicar.");
      await cargar();
    } catch (e) { setError(e.message); }
  }

  const Ncf = ({ v }) => v ? <span className="font-mono text-xs">{v}</span> : <span className="text-xs text-zinc-400">—</span>;

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => history.back()}><Icono nombre="volver" />Volver</button>
      </div>
      <div className="mb-4 flex flex-wrap items-end justify-between gap-3">
        <div>
          <div className="rotulo mb-1">Estado de cuenta · {empresa.nombre} · al {dia(new Date())}</div>
          <h1 className="text-2xl font-semibold tracking-tight">{c.nombre} <span className="font-mono text-base font-normal text-suave">{codigoCliente(c.codigo)}</span>
            {c.cerrado && <span className="ml-2 rounded bg-red-600 px-2 py-0.5 align-middle text-xs font-semibold text-white">CERRADO</span>}</h1>
          <div className="text-sm text-suave">{[c.rnc_cedula && `RNC/Cédula ${c.rnc_cedula}`, c.telefono, c.direccion].filter(Boolean).join(" · ")}</div>
        </div>
        <div className="no-imprimir flex flex-wrap gap-2">
          <Enlace a={`/clientes/${id}`} className="btn-secundario"><Icono nombre="usuario" />Ficha del cliente</Enlace>
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
          {puede("cobros") && cxc?.a_favor > 0 && pendientes.length > 0 && <button className="btn-secundario" onClick={aplicar}>Aplicar saldo a favor</button>}
          {puede("cobros") && <Enlace a={`/finanzas/cobros/nuevo?cliente=${id}`} className="btn-primario"><Icono nombre="dinero" />Registrar cobro</Enlace>}
        </div>
      </div>
      <MensajeError>{error}</MensajeError>
      {aviso && <Aviso tono="ok">{aviso}</Aviso>}
      <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Metrica titulo="Debe" valor={rd(cxc?.saldo)} tono={cxc?.saldo > 0 ? "text-error" : ""} detalle={`${cxc?.facturas ?? 0} factura(s) pendiente(s)`} />
        <Metrica titulo="Vencido" valor={rd(cxc?.vencido)} tono={cxc?.vencido > 0 ? "text-error" : ""} detalle={cxc?.dias_max ? `La más atrasada: ${cxc.dias_max} días` : "Nada vencido"} />
        <Metrica titulo="A favor" valor={rd(cxc?.a_favor)} detalle="Adelantos y notas de crédito sin aplicar" />
        <Metrica titulo="Crédito" valor={c.credito_limite > 0 ? rd(c.credito_limite) : "Solo contado"} detalle={c.credito_limite > 0 ? `${c.credito_dias} días · le quedan ${rd(Math.max(c.credito_limite - (cxc?.saldo ?? 0) + (cxc?.a_favor ?? 0), 0))}` : "Sin crédito aprobado"} />
      </div>

      <div className="no-imprimir"><Pildoras valor={ver} onCambiar={setVer} opciones={[["facturas", `Facturas (${validas.length})`], ["pendientes", `Pendientes y vencidas (${pendientes.length})`], ["movimientos", "Movimientos de la cuenta"]]} /></div>

      {ver !== "movimientos" ? (
        <section className="tarjeta overflow-x-auto">
          {facturasVista.length === 0 ? <p className="px-4 py-6 text-sm text-suave">{ver === "pendientes" ? "No debe ninguna factura." : "Sin facturas."}</p> : (
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                {["Fecha", "Documento", "Detalle / NCF", "Vence"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                {["Cargo", "Crédito / abono", "Saldo"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
                <th className="rotulo px-4 py-2.5">Estado</th>
              </tr></thead>
              <tbody>
                {facturasVista.map((f) => (
                  <tr key={f.id} className={`border-b border-borde last:border-0 ${f.estado_pago === "vencida" ? "bg-red-50/40" : ""}`}>
                    <td className="whitespace-nowrap px-4 py-2.5">{dia(f.fecha)}</td>
                    <td className="px-4 py-2.5"><Enlace a={`/facturas/${f.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("F", f.numero)}</Enlace></td>
                    <td className="px-4 py-2.5">{f.condicion === "credito" ? "Crédito" : "Contado"}{Number(f.devuelto) > 0 && <span className="text-suave"> · devuelto {rd(f.devuelto)}</span>}<div><Ncf v={f.ncf} /></div></td>
                    <td className="whitespace-nowrap px-4 py-2.5">{f.condicion === "credito" ? dia(f.vence) : "—"}</td>
                    <td className="num px-4 py-2.5">{rd(f.total)}</td>
                    <td className="num px-4 py-2.5 text-ok">{Number(f.pagado) ? rd(f.pagado) : "—"}</td>
                    <td className={`num px-4 py-2.5 font-semibold ${f.saldo > 0 ? "text-error" : ""}`}>{rd(f.saldo)}</td>
                    <td className="px-4 py-2.5"><EstadoPago estado={f.estado_pago} dias={f.dias_vencida} /></td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr className="border-t-2 border-borde font-semibold">
                <td colSpan={4} className="px-4 py-2.5">{facturasVista.length} factura{facturasVista.length === 1 ? "" : "s"}{cxc?.a_favor > 0 && <span className="font-normal text-ok"> · a favor del cliente {rd(cxc.a_favor)}</span>}</td>
                <td className="num px-4 py-2.5">{rd(suma(facturasVista, "total"))}</td>
                <td className="num px-4 py-2.5">{rd(suma(facturasVista, "pagado"))}</td>
                <td className="num px-4 py-2.5">{rd(suma(facturasVista, "saldo"))}</td><td />
              </tr></tfoot>
            </table>
          )}
        </section>
      ) : (
        <section className="tarjeta overflow-x-auto">
          {movimientos.length === 0 ? <p className="px-4 py-6 text-sm text-suave">Sin facturas ni cobros.</p> : (
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                {["Fecha", "Documento", "Detalle / NCF"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                {["Cargo", "Crédito / abono", "Saldo"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
                <th className="rotulo px-4 py-2.5">Estado</th>
              </tr></thead>
              <tbody>
                {movimientos.map((m, i) => (
                  <tr key={i} className="border-b border-borde last:border-0">
                    <td className="whitespace-nowrap px-4 py-2">{dia(m.fecha)}</td>
                    <td className="px-4 py-2"><Enlace a={m.a} className="font-mono underline underline-offset-4">{m.doc}</Enlace></td>
                    <td className="px-4 py-2">{m.texto}{m.ncf && <div><Ncf v={m.ncf} /></div>}</td>
                    <td className="num px-4 py-2">{m.cargo ? rd(m.cargo) : ""}</td>
                    <td className="num px-4 py-2 text-ok">{m.abono ? rd(m.abono) : ""}</td>
                    <td className={`num px-4 py-2 font-medium ${m.saldo < 0 ? "text-ok" : ""}`}>{m.saldo < 0 ? `${rd(-m.saldo)} a favor` : rd(m.saldo)}</td>
                    <td className="px-4 py-2">{m.factura && <EstadoPago estado={m.factura.estado_pago} dias={m.factura.dias_vencida} />}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
      )}
    </>
  );
}

/** Lista de recibos de cobro. */
export function Cobros() {
  const { puede } = useSesion();
  const [ver, setVer] = useState("validos");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    setFilas(null);
    let c = db.from("vista_pagos").select("*").eq("tipo", "cobro").order("numero", { ascending: false }).limit(500);
    if (ver === "validos" || ver === "favor") c = c.eq("anulado", false);
    if (ver === "anulados") c = c.eq("anulado", true);
    q(c).then(setFilas).catch((e) => setError(e.message));
  }, [ver]);
  if (!puede("cobros", "finanzas")) return <Vacio titulo="No tiene permiso para ver los cobros" />;
  const t = normal(texto.trim());
  const vistas = (filas ?? []).filter((p) => (ver !== "favor" || p.monto - p.aplicado > 0) && (!t || normal(p.cliente_nombre).includes(t) || String(p.numero) === t.replace(/\D/g, "")));

  return (
    <>
      <Titulo antetitulo="Finanzas" acciones={puede("cobros") && <button className="btn-primario" onClick={() => ir("/finanzas/cobros/nuevo")}><Icono nombre="dinero" />Registrar cobro</button>}>Recibos de cobro</Titulo>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <Pildoras valor={ver} onCambiar={setVer} opciones={[["validos", "Vigentes"], ["favor", "Con saldo a favor"], ["anulados", "Anulados"], ["", "Todos"]]} />
        <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Cliente o número de recibo" />
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="recibo" titulo="No hay recibos aquí" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Recibo", "Fecha", "Cliente", "Forma de pago", "Cuenta"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              {["Monto", "Aplicado", "A favor"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
              <th className="rotulo px-4 py-2.5">Registró</th>
            </tr></thead>
            <tbody>
              {vistas.map((p) => (
                <tr key={p.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${p.anulado ? "text-suave line-through" : ""}`}>
                  <td className="px-4 py-2.5"><Enlace a={`/finanzas/cobros/${p.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("R", p.numero)}</Enlace>{p.factura_numero && <div className="text-xs text-suave">Contado {numeroDoc("F", p.factura_numero)}</div>}</td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(p.fecha)}</td>
                  <td className="px-4 py-2.5">{p.cliente_nombre}</td>
                  <td className="px-4 py-2.5">{METODOS[p.metodo]}{p.referencia && <div className="text-xs text-suave">{p.referencia}</div>}</td>
                  <td className="px-4 py-2.5">{p.cuenta_nombre}</td>
                  <td className="num px-4 py-2.5 font-medium">{rd(p.monto)}</td>
                  <td className="num px-4 py-2.5">{rd(p.aplicado)}</td>
                  <td className="num px-4 py-2.5 text-ok">{!p.anulado && p.monto - p.aplicado > 0 ? rd(p.monto - p.aplicado) : "—"}</td>
                  <td className="px-4 py-2.5">{p.creado_nombre}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Registrar cobro: abono a facturas (se reparte de la más vieja a la más nueva, o a mano) o adelanto. */
export function NuevoCobro() {
  const { puede } = useSesion();
  const { params } = useRuta();
  const [cliente, setCliente] = useState(null);
  const [facturas, setFacturas] = useState([]);
  const [cuentas, setCuentas] = useState([]);
  const [monto, setMonto] = useState("");
  const [abonos, setAbonos] = useState({});        // factura_id → texto
  const [aMano, setAMano] = useState(false);
  const [metodo, setMetodo] = useState("efectivo");
  const [cuenta, setCuenta] = useState("");
  const [referencia, setReferencia] = useState("");
  const [notas, setNotas] = useState("");
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);

  useEffect(() => {
    q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("id")).then((c) => {
      setCuentas(c);
      const caja = c.find((x) => x.tipo === "caja") ?? c[0];
      if (caja) setCuenta(String(caja.id));
    }).catch(() => {});
    const id = Number(params.get("cliente"));
    if (id) q(db.from("clientes").select("*").eq("id", id).maybeSingle()).then((c) => c && setCliente(c)).catch(() => {});
  }, []);

  useEffect(() => {
    setFacturas([]); setAbonos({}); setAMano(false);
    if (!cliente) return;
    q(db.from("vista_facturas").select("*").eq("cliente_id", cliente.id).in("estado_pago", ["pendiente", "vencida"]).order("vence").order("numero")).then((fs) => {
      setFacturas(fs);
      const una = Number(params.get("factura"));
      const f = fs.find((x) => x.id === una);
      if (f) { setMonto(String(f.saldo)); setAMano(true); setAbonos({ [f.id]: String(f.saldo) }); }
    }).catch((e) => setError(e.message));
  }, [cliente]);

  // Reparto automático: de la factura más vieja a la más nueva.
  const reparto = useMemo(() => {
    if (aMano) return abonos;
    let resto = Number(monto) || 0;
    const r = {};
    for (const f of facturas) {
      const x = Math.min(resto, Number(f.saldo));
      if (x > 0) { r[f.id] = String(Math.round(x * 100) / 100); resto -= x; }
    }
    return r;
  }, [aMano, abonos, monto, facturas]);
  const aplicado = Object.values(reparto).reduce((s, v) => s + (Number(v) || 0), 0);
  const aFavor = Math.round(((Number(monto) || 0) - aplicado) * 100) / 100;

  if (!puede("cobros")) return <Vacio titulo="No tiene permiso para registrar cobros" />;

  function elegirMetodo(m) {
    setMetodo(m);
    const x = cuentas.find((k) => k.tipo === (m === "efectivo" ? "caja" : "banco"));
    if (x) setCuenta(String(x.id));
  }

  async function registrar() {
    setError("");
    if (!cliente) return setError("Elija el cliente.");
    const m = Number(monto);
    if (!(m > 0)) return setError("Escriba el monto recibido.");
    const mala = facturas.find((f) => Number(reparto[f.id] || 0) < 0 || Number(reparto[f.id] || 0) > Number(f.saldo) + 0.001);
    if (mala) return setError(`El abono a ${numeroDoc("F", mala.numero)} pasa su saldo (${rd(mala.saldo)}).`);
    if (aFavor < 0) return setError("Los abonos suman más que el monto recibido.");
    if (aFavor > 0 && !confirm(`Quedan ${rd(aFavor)} a favor del cliente (adelanto): se aplicarán solos a su próxima factura. ¿Seguir?`)) return;
    setGuardando(true);
    try {
      const aplicar = Object.entries(reparto).filter(([, v]) => Number(v) > 0).map(([k, v]) => ({ factura_id: Number(k), monto: Number(v) }));
      const r = await q(db.rpc("pago_registrar", {
        p_cliente: cliente.id, p_monto: m, p_metodo: metodo, p_cuenta: cuenta ? Number(cuenta) : null,
        p_referencia: referencia || null, p_notas: notas || null, p_aplicar: aplicar.length ? aplicar : null, p_auto: false,
      }));
      ir(`/finanzas/cobros/${r.id}?nuevo=1`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setGuardando(false); }
  }

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => history.back()}><Icono nombre="volver" />Volver</button>
      <h1 className="mb-5 text-2xl font-semibold tracking-tight">Registrar cobro</h1>
      <ElegirCliente cliente={cliente} onElegir={setCliente} />

      {cliente && (
        <>
          <section className="tarjeta mt-4 grid gap-4 p-4 sm:grid-cols-2 lg:grid-cols-4">
            <Campo etiqueta="Monto recibido (RD$)"><input className="campo text-lg font-semibold tabular-nums" value={monto} onChange={(e) => setMonto(e.target.value)} inputMode="decimal" autoFocus /></Campo>
            <Campo etiqueta="Forma de pago">
              <select className="campo" value={metodo} onChange={(e) => elegirMetodo(e.target.value)}>{Object.entries(METODOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select>
            </Campo>
            <Campo etiqueta="Entra a la cuenta">
              <select className="campo" value={cuenta} onChange={(e) => setCuenta(e.target.value)}>
                {cuentas.length === 0 && <option value="">Caja general</option>}
                {cuentas.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
              </select>
            </Campo>
            <Campo etiqueta="Referencia"><input className="campo" value={referencia} onChange={(e) => setReferencia(e.target.value)} placeholder={metodo === "efectivo" ? "Opcional" : "Núm. de transferencia, voucher o cheque"} /></Campo>
            <Campo etiqueta="Notas" className="sm:col-span-2 lg:col-span-4"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Opcional" /></Campo>
          </section>

          <section className="tarjeta mt-4 overflow-x-auto">
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-borde px-4 py-3">
              <h2 className="font-medium">Facturas pendientes de {cliente.nombre}</h2>
              {facturas.length > 0 && (
                <label className="flex items-center gap-2 text-sm">
                  <input type="checkbox" className="size-4 accent-zinc-900" checked={aMano} onChange={(e) => { setAbonos(reparto); setAMano(e.target.checked); }} />
                  Elegir a mano cuánto va a cada factura
                </label>
              )}
            </div>
            {facturas.length === 0 ? <p className="px-4 py-6 text-sm text-suave">No debe facturas: lo que reciba queda como adelanto (saldo a favor) y se aplica solo a su próxima factura.</p> : (
              <table className="w-full text-sm">
                <thead><tr className="bg-zinc-50 text-left">{["Factura", "Fecha", "Vence", "Estado"].map((x) => <th key={x} className="rotulo px-4 py-2">{x}</th>)}<th className="rotulo px-4 py-2 text-right">Saldo</th><th className="rotulo px-4 py-2 text-right">Abono</th></tr></thead>
                <tbody>
                  {facturas.map((f) => (
                    <tr key={f.id} className="border-t border-borde">
                      <td className="px-4 py-2 font-mono">{numeroDoc("F", f.numero)}</td>
                      <td className="px-4 py-2">{dia(f.fecha)}</td><td className="px-4 py-2">{dia(f.vence)}</td>
                      <td className="px-4 py-2"><EstadoPago estado={f.estado_pago} dias={f.dias_vencida} /></td>
                      <td className="num px-4 py-2">{rd(f.saldo)}</td>
                      <td className="px-4 py-2 text-right">
                        {aMano ? <input className="campo ml-auto w-32 text-right tabular-nums" value={abonos[f.id] ?? ""} inputMode="decimal"
                                   onChange={(e) => setAbonos({ ...abonos, [f.id]: e.target.value })} placeholder="0.00" />
                          : <span className="tabular-nums">{reparto[f.id] ? rd(reparto[f.id]) : "—"}</span>}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
            <div className="flex flex-wrap justify-end gap-x-6 gap-y-1 border-t border-borde px-4 py-3 text-sm">
              <span><span className="text-suave">Aplicado a facturas:</span> <b className="tabular-nums">{rd(aplicado)}</b></span>
              <span className={aFavor < 0 ? "text-error" : ""}><span className="text-suave">Queda a favor:</span> <b className="tabular-nums">{rd(aFavor)}</b></span>
            </div>
          </section>
          <div className="mt-4"><MensajeError>{error}</MensajeError></div>
          <div className="mt-4 flex justify-end"><button className="btn-primario" onClick={registrar} disabled={guardando}>{guardando ? "Registrando…" : `Registrar cobro de ${rd(Number(monto) || 0)}`}</button></div>
        </>
      )}
    </>
  );
}

/** Recibo de cobro (imprimible) y anulación con motivo. */
export function Recibo({ id }) {
  const { puede, empresa } = useSesion();
  const { params } = useRuta();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  async function cargar() {
    try {
      const p = await q(db.from("vista_pagos").select("*").eq("id", id).maybeSingle());
      if (!p) return setD({ noExiste: true });
      if (p.tipo === "nota_credito") return ir(`/ventas/notas-credito/${p.nota_credito_id}`, { reemplazar: true });
      const [apl, cxc, cliente] = await Promise.all([
        q(db.from("pago_aplicaciones").select("*").eq("pago_id", id).order("id")),
        q(db.from("vista_cxc").select("*").eq("cliente_id", p.cliente_id).maybeSingle()),
        q(db.from("clientes").select("*").eq("id", p.cliente_id).maybeSingle()),
      ]);
      const facturas = apl.length ? await q(db.from("facturas").select("id, numero").in("id", apl.map((a) => a.factura_id))) : [];
      setD({ p, cxc, cliente, apl: apl.map((a) => ({ ...a, numero: facturas.find((f) => f.id === a.factura_id)?.numero })) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="El recibo no existe" />;
  const { p, cxc, cliente, apl } = d;

  async function anular() {
    const motivo = prompt("Motivo de la anulación (las facturas vuelven a quedar pendientes):");
    if (motivo == null) return;
    setError("");
    try { await q(db.rpc("pago_anular", { p_pago: id, p_motivo: motivo })); await cargar(); }
    catch (e) { setError(e.message); }
  }

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/finanzas/cobros")}><Icono nombre="volver" />Recibos</button>
        {params.get("nuevo") && <Aviso tono="ok" titulo={`Cobro registrado: recibo ${numeroDoc("R", p.numero)}`}>{p.monto - p.aplicado > 0 ? `${rd(p.monto - p.aplicado)} quedaron a favor del cliente.` : "Todo se aplicó a sus facturas."}</Aviso>}
        <div className="mb-4 flex flex-wrap gap-2">
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir recibo</button>
          <Enlace a={`/finanzas/clientes/${p.cliente_id}`} className="btn-secundario">Estado de cuenta</Enlace>
          {!p.anulado && puede("cobros") && <button className="btn-fantasma ml-auto text-error" onClick={anular}>Anular recibo</button>}
        </div>
        <MensajeError>{error}</MensajeError>
      </div>
      <article className="tarjeta mx-auto max-w-2xl p-8 text-sm print:max-w-none print:border-0 print:p-0">
        <header className="flex flex-wrap items-start justify-between gap-4 border-b border-zinc-300 pb-4">
          <div>
            <div className="text-lg font-bold">{empresa.nombre}</div>
            <div className="text-zinc-600">{[empresa.rnc && `RNC: ${empresa.rnc}`, empresa.telefono && `Tel.: ${empresa.telefono}`].filter(Boolean).join(" · ")}</div>
            {empresa.direccion && <div className="text-zinc-600">{empresa.direccion}</div>}
          </div>
          <div className="text-right">
            <div className="text-xl font-bold tracking-wide">RECIBO DE COBRO</div>
            <div className="font-mono text-lg font-semibold">{numeroDoc("R", p.numero)}</div>
            <div className="text-zinc-600">{fecha(p.fecha)}</div>
            {p.anulado && <div className="mt-1 font-bold text-error">ANULADO{p.motivo_anulacion ? `: ${p.motivo_anulacion}` : ""}</div>}
          </div>
        </header>
        <dl className="grid gap-x-6 gap-y-2 border-b border-zinc-300 py-4 sm:grid-cols-[9rem_1fr]">
          <dt className="text-zinc-600">Recibimos de</dt><dd className="font-semibold">{cliente?.nombre} <span className="font-mono font-normal text-zinc-500">{codigoCliente(cliente?.codigo ?? 0)}</span></dd>
          <dt className="text-zinc-600">La suma de</dt><dd className="text-lg font-bold tabular-nums">{rd(p.monto)}</dd>
          <dt className="text-zinc-600">Forma de pago</dt><dd>{METODOS[p.metodo]}{p.referencia ? ` · ${p.referencia}` : ""} <span className="text-zinc-500">({p.cuenta_nombre})</span></dd>
          {p.notas && <><dt className="text-zinc-600">Notas</dt><dd>{p.notas}</dd></>}
        </dl>
        <table className="mt-4 w-full">
          <thead><tr className="border-b border-zinc-800 text-left"><th className="py-1.5">Aplicado a</th><th className="py-1.5 text-right">Monto</th></tr></thead>
          <tbody>
            {apl.map((a) => <tr key={a.id} className="border-b border-zinc-200"><td className="py-1.5">Factura {numeroDoc("F", a.numero)}</td><td className="py-1.5 text-right tabular-nums">{rd(a.monto)}</td></tr>)}
            {p.monto - p.aplicado > 0 && <tr className="border-b border-zinc-200"><td className="py-1.5">Saldo a favor del cliente (adelanto)</td><td className="py-1.5 text-right tabular-nums">{rd(p.monto - p.aplicado)}</td></tr>}
          </tbody>
        </table>
        {!p.anulado && cxc && <p className="mt-4 text-zinc-600">Después de este cobro el cliente debe {rd(cxc.saldo)}{cxc.a_favor > 0 ? ` y tiene ${rd(cxc.a_favor)} a favor` : ""}.</p>}
        <p className="mt-2 text-xs text-zinc-500">Registró: {p.creado_nombre ?? "—"}</p>
        <div className="mt-12 grid grid-cols-2 gap-12">
          <div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Recibido por</div>
          <div className="border-t border-zinc-500 pt-1 text-center text-zinc-700">Entregado por</div>
        </div>
      </article>
    </>
  );
}
