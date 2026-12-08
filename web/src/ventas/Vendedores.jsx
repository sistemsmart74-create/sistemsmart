import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace } from "../lib/ruta";
import { fecha, numeroDoc, rd } from "../lib/formato";
import { Campo, Cargando, Insignia, MensajeError, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// VENDEDORES (0031): cada uno puede estar enlazado a un usuario (lo que ese usuario vende queda a su
// nombre); si quien vende no es vendedor, el documento lleva el vendedor del cliente.
// Comisiones como en Expherto: contado, cobro de crédito por días desde la factura y tarjeta.

export const TRAMOS = [
  ["com_0_30", "0–30 días"], ["com_31_45", "31–45"], ["com_46_60", "46–60"],
  ["com_61_90", "61–90"], ["com_91_120", "91–120"], ["com_121", "121 o más"],
];
const pct = (n) => `${Number(n ?? 0).toLocaleString("es-DO", { maximumFractionDigits: 2 })} %`;

/** Lista de vendedores activos (para elegir en el cliente). */
export function useVendedores() {
  const [v, setV] = useState(null);
  useEffect(() => { q(db.from("vendedores").select("id, nombre, activo").order("nombre")).then(setV).catch(() => setV([])); }, []);
  return v;
}

export function Vendedores() {
  const { perfil } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [editar, setEditar] = useState(null);   // {} nuevo · fila
  const [n, setN] = useState(0);
  useEffect(() => { q(db.from("vista_vendedores").select("*").order("activo", { ascending: false }).order("nombre")).then(setFilas).catch((e) => setError(e.message)); }, [n]);
  const admin = !!perfil?.es_admin;

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={admin && <button className="btn-primario" onClick={() => setEditar({})}><Icono nombre="mas" />Nuevo vendedor</button>}>Vendedores y comisiones</Titulo>
      <p className="-mt-3 mb-4 text-sm text-suave">La comisión se paga sobre lo cobrado sin ITBIS: la venta de contado al facturar; la de crédito al cobrarla, según los días desde la factura. Con tarjeta, el % de tarjeta.</p>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="usuario" titulo="No hay vendedores" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              <th className="rotulo px-4 py-2.5">Vendedor</th><th className="rotulo px-3 py-2.5">Usuario</th>
              <th className="rotulo px-3 py-2.5 text-right">Contado</th>
              {TRAMOS.map(([k, t]) => <th key={k} className="rotulo px-3 py-2.5 text-right">{t}</th>)}
              <th className="rotulo px-3 py-2.5 text-right">Tarjeta</th><th className="rotulo px-3 py-2.5 text-right">Clientes</th>
            </tr></thead>
            <tbody>
              {filas.map((v) => (
                <tr key={v.id} className={`border-b border-borde last:border-0 ${admin ? "cursor-pointer hover:bg-zinc-50" : ""} ${v.activo ? "" : "text-suave"}`} onClick={() => admin && setEditar(v)}>
                  <td className="px-4 py-2.5 font-medium">{v.nombre} {!v.activo && <Insignia tono="gris">Inactivo</Insignia>}{v.codigo_origen && <span className="ml-1 font-mono text-xs text-suave">#{v.codigo_origen}</span>}</td>
                  <td className="px-3 py-2.5">{v.usuario_nombre ?? <span className="text-suave">—</span>}</td>
                  <td className="px-3 py-2.5 text-right tabular-nums">{pct(v.com_contado)}</td>
                  {TRAMOS.map(([k]) => <td key={k} className="px-3 py-2.5 text-right tabular-nums">{pct(v[k])}</td>)}
                  <td className="px-3 py-2.5 text-right tabular-nums">{pct(v.com_tarjeta)}</td>
                  <td className="px-3 py-2.5 text-right tabular-nums">{v.clientes}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {editar && <EditarVendedor v={editar} onCerrar={() => setEditar(null)} onGuardado={() => { setEditar(null); setN((x) => x + 1); }} />}
    </>
  );
}

function EditarVendedor({ v, onCerrar, onGuardado }) {
  const [f, setF] = useState(() => ({
    nombre: v.nombre ?? "", usuario_id: v.usuario_id ?? "", activo: v.activo ?? true,
    ...Object.fromEntries(["com_contado", "com_tarjeta", ...TRAMOS.map(([k]) => k)].map((k) => [k, String(v[k] ?? 0)])),
  }));
  const [usuarios, setUsuarios] = useState([]);
  const [error, setError] = useState("");
  const [trabajando, setTrabajando] = useState(false);
  useEffect(() => { q(db.from("usuarios").select("user_id, nombre, usuario").order("nombre")).then(setUsuarios).catch(() => {}); }, []);
  const poner = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }));

  async function guardar() {
    setError("");
    const nums = ["com_contado", "com_tarjeta", ...TRAMOS.map(([k]) => k)];
    const malo = nums.find((k) => !(Number(f[k]) >= 0 && Number(f[k]) <= 100));
    if (malo) return setError("Los porcentajes van de 0 a 100.");
    setTrabajando(true);
    try {
      await q(db.rpc("vendedor_guardar", { p_id: v.id ?? null, p_datos: { ...f, usuario_id: f.usuario_id || null, ...Object.fromEntries(nums.map((k) => [k, Number(f[k])])) } }));
      onGuardado();
    } catch (e) { setError(e.message); }
    finally { setTrabajando(false); }
  }

  const caja = (k, t) => <Campo key={k} etiqueta={t}><input className="campo text-right tabular-nums" value={f[k]} onChange={poner(k)} inputMode="decimal" /></Campo>;
  return (
    <Ventana titulo={v.id ? `Vendedor ${v.nombre}` : "Nuevo vendedor"} onCerrar={onCerrar}>
      <div className="grid gap-3 sm:grid-cols-2">
        <Campo etiqueta="Nombre"><input className="campo" value={f.nombre} onChange={poner("nombre")} autoFocus /></Campo>
        <Campo etiqueta="Usuario con el que entra (opcional)">
          <select className="campo" value={f.usuario_id} onChange={poner("usuario_id")}>
            <option value="">— Sin usuario —</option>
            {usuarios.map((u) => <option key={u.user_id} value={u.user_id}>{u.nombre} ({u.usuario})</option>)}
          </select>
        </Campo>
      </div>
      <h3 className="mb-2 mt-5 text-sm font-medium">Comisión (%)</h3>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        {caja("com_contado", "Venta de contado")}
        {caja("com_tarjeta", "Cobro con tarjeta")}
      </div>
      <div className="mt-3 text-xs text-suave">Cobro de crédito, según los días desde la factura:</div>
      <div className="mt-1 grid grid-cols-3 gap-3 sm:grid-cols-6">{TRAMOS.map(([k, t]) => caja(k, t))}</div>
      <label className="mt-4 flex items-center gap-2 text-sm"><input type="checkbox" className="size-4 accent-zinc-900" checked={f.activo} onChange={poner("activo")} />Activo</label>
      <div className="mt-3"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" onClick={guardar} disabled={trabajando}>{trabajando ? "Guardando…" : "Guardar"}</button>
      </div>
    </Ventana>
  );
}

/** Reporte de comisiones del período (admin o finanzas). */
export function Comisiones() {
  const hoy = new Date();
  const ini = new Date(hoy.getFullYear(), hoy.getMonth(), 1);
  const iso = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  const [desde, setDesde] = useState(iso(ini));
  const [hasta, setHasta] = useState(iso(hoy));
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [abierto, setAbierto] = useState(null);
  useEffect(() => {
    setFilas(null); setError("");
    q(db.rpc("comisiones", { p_desde: desde, p_hasta: hasta })).then(setFilas).catch((e) => { setError(e.message); setFilas([]); });
  }, [desde, hasta]);

  const porVendedor = Object.values((filas ?? []).reduce((acc, f) => {
    const v = (acc[f.vendedor_id] ??= { id: f.vendedor_id, nombre: f.vendedor, contado: 0, cobros: 0, base: 0, comision: 0, filas: [] });
    if (f.tipo === "contado") v.contado += Number(f.cobrado); else v.cobros += Number(f.cobrado);
    v.base += Number(f.base); v.comision += Number(f.comision); v.filas.push(f);
    return acc;
  }, {}));
  const total = porVendedor.reduce((s, v) => s + v.comision, 0);

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={<button className="btn-secundario no-imprimir" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>}>Comisiones de vendedores</Titulo>
      <section className="tarjeta no-imprimir mb-4 grid gap-3 p-4 sm:grid-cols-[10rem_10rem_1fr]">
        <Campo etiqueta="Desde"><input type="date" className="campo" value={desde} onChange={(e) => setDesde(e.target.value)} /></Campo>
        <Campo etiqueta="Hasta"><input type="date" className="campo" value={hasta} onChange={(e) => setHasta(e.target.value)} /></Campo>
        <p className="self-end text-sm text-suave">Base: lo cobrado sin ITBIS. Contado al facturar; crédito al cobrar, según los días desde la factura.</p>
      </section>
      <div className="solo-imprimir mb-3">Comisiones del {desde} al {hasta}</div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : porVendedor.length === 0 ? <div className="tarjeta"><Vacio icono="dinero" titulo="Sin ventas ni cobros con vendedor en esas fechas" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              <th className="rotulo px-4 py-2.5">Vendedor</th><th className="rotulo px-3 py-2.5 text-right">Ventas de contado</th>
              <th className="rotulo px-3 py-2.5 text-right">Cobros de crédito</th><th className="rotulo px-3 py-2.5 text-right">Base sin ITBIS</th>
              <th className="rotulo px-3 py-2.5 text-right">Comisión</th>
            </tr></thead>
            <tbody>
              {porVendedor.map((v) => (
                <FilaVendedor key={v.id} v={v} abierto={abierto === v.id} onAbrir={() => setAbierto(abierto === v.id ? null : v.id)} />
              ))}
            </tbody>
            <tfoot><tr className="border-t border-borde font-semibold"><td className="px-4 py-2.5" colSpan={4}>Total</td><td className="px-3 py-2.5 text-right tabular-nums">{rd(total)}</td></tr></tfoot>
          </table>
        </section>
      )}
    </>
  );
}

function FilaVendedor({ v, abierto, onAbrir }) {
  return (
    <>
      <tr className="cursor-pointer border-b border-borde hover:bg-zinc-50" onClick={onAbrir}>
        <td className="px-4 py-2.5 font-medium"><Icono nombre={abierto ? "abajo" : "derecha"} className="mr-1 inline size-3.5 text-suave" />{v.nombre}</td>
        <td className="px-3 py-2.5 text-right tabular-nums">{rd(v.contado)}</td>
        <td className="px-3 py-2.5 text-right tabular-nums">{rd(v.cobros)}</td>
        <td className="px-3 py-2.5 text-right tabular-nums">{rd(v.base)}</td>
        <td className="px-3 py-2.5 text-right font-semibold tabular-nums">{rd(v.comision)}</td>
      </tr>
      {abierto && (
        <tr className="border-b border-borde bg-zinc-50/50"><td colSpan={5} className="px-4 py-2">
          <table className="w-full text-xs">
            <thead><tr className="text-left text-suave"><th className="py-1">Fecha</th><th>Tipo</th><th>Factura</th><th>Recibo</th><th>Cliente</th><th className="text-right">Días</th><th className="text-right">Cobrado</th><th className="text-right">Base</th><th className="text-right">%</th><th className="text-right">Comisión</th></tr></thead>
            <tbody>
              {v.filas.map((f, i) => (
                <tr key={i} className="border-t border-borde">
                  <td className="py-1">{fecha(f.fecha)}</td>
                  <td>{f.tipo === "contado" ? "Contado" : "Cobro"}</td>
                  <td><Enlace a={`/facturas/${f.factura_id}`} className="font-mono underline underline-offset-2">{numeroDoc("F", f.factura_numero)}</Enlace></td>
                  <td className="font-mono">{f.recibo_numero ? numeroDoc("R", f.recibo_numero) : "—"}</td>
                  <td>{f.cliente}</td>
                  <td className="text-right tabular-nums">{f.tipo === "contado" ? "—" : f.dias}</td>
                  <td className="text-right tabular-nums">{rd(f.cobrado)}</td>
                  <td className="text-right tabular-nums">{rd(f.base)}</td>
                  <td className="text-right tabular-nums">{pct(f.porcentaje)}</td>
                  <td className="text-right tabular-nums">{rd(f.comision)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </td></tr>
      )}
    </>
  );
}

