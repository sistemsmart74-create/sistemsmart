import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { pct } from "../lib/formato";
import { Campo, Cargando, MensajeError, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

export const codigoCliente = (n) => `CL-${String(n).padStart(4, "0")}`;

/** Cartera de clientes: buscar, crear y editar (permiso "clientes"; el descuento, permiso "descuentos"). */
export default function Clientes() {
  const { puede } = useSesion();
  const [texto, setTexto] = useState("");
  const [inactivos, setInactivos] = useState(false);
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [editar, setEditar] = useState(null);     // null | {} (nuevo) | cliente
  const [recarga, setRecarga] = useState(0);
  const turno = useRef(0);

  useEffect(() => {
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      try {
        const r = await q(db.rpc("clientes_buscar", { p_texto: texto || null, p_limite: 300, p_inactivos: inactivos }));
        if (mio === turno.current) setFilas(r);
      } catch (e) { setError(e.message); }
    }, 200);
    return () => clearTimeout(h);
  }, [texto, inactivos, recarga]);

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={puede("clientes") && (
        <button className="btn-primario" onClick={() => setEditar({})}><Icono nombre="mas" />Nuevo cliente</button>
      )}>Clientes</Titulo>
      <section className="tarjeta mb-4 flex flex-wrap items-center gap-4 p-4">
        <div className="relative min-w-64 flex-1">
          <Icono nombre="buscar" className="pointer-events-none absolute left-3 top-1/2 size-4 -translate-y-1/2 text-zinc-400" />
          <input className="campo pl-9" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Nombre, código, teléfono o RNC/cédula" autoFocus />
        </div>
        <label className="inline-flex items-center gap-2 text-sm">
          <input type="checkbox" className="size-4 accent-zinc-900" checked={inactivos} onChange={(e) => setInactivos(e.target.checked)} />
          Ver también los inactivos
        </label>
      </section>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="usuario" titulo="No hay clientes con esa búsqueda" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Código", "Nombre", "RNC / cédula", "Teléfono", "WhatsApp", "Dirección"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Descuento</th><th />
            </tr></thead>
            <tbody>
              {filas.map((c) => (
                <tr key={c.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${c.activo ? "" : "text-suave"}`}>
                  <td className="px-4 py-2.5 font-mono">{codigoCliente(c.codigo)}</td>
                  <td className="px-4 py-2.5 font-medium">{c.nombre}{!c.activo && <span className="ml-2 text-xs font-normal">(inactivo)</span>}</td>
                  <td className="px-4 py-2.5">{c.rnc_cedula ?? "—"}</td>
                  <td className="px-4 py-2.5">{c.telefono ?? "—"}</td>
                  <td className="px-4 py-2.5">{c.whatsapp ?? "—"}</td>
                  <td className="max-w-64 truncate px-4 py-2.5">{c.direccion ?? "—"}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{Number(c.descuento) > 0 ? pct(c.descuento) : "—"}</td>
                  <td className="px-2 py-2.5 text-right">{puede("clientes") && <button className="btn-fantasma py-1" onClick={() => setEditar(c)}><Icono nombre="lapiz" />Editar</button>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {editar && <FormCliente cliente={editar.id ? editar : null} onCerrar={() => setEditar(null)} onGuardado={() => setRecarga((n) => n + 1)} />}
    </>
  );
}

/** Crear o editar un cliente. También se abre desde "Nuevo conduce". */
export function FormCliente({ cliente, nombreInicial = "", onCerrar, onGuardado }) {
  const { puede } = useSesion();
  const nuevo = !cliente;
  const [f, setF] = useState(() => ({
    nombre: cliente?.nombre ?? nombreInicial, rnc_cedula: cliente?.rnc_cedula ?? "", telefono: cliente?.telefono ?? "",
    whatsapp: cliente?.whatsapp ?? "", direccion: cliente?.direccion ?? "", correo: cliente?.correo ?? "",
    descuento: cliente ? String(cliente.descuento ?? 0) : "0", notas: cliente?.notas ?? "", activo: cliente?.activo ?? true,
  }));
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);
  const pDesc = puede("descuentos");
  const cambiar = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }));

  async function guardar(e) {
    e.preventDefault();
    setError("");
    const t = (v) => (v.trim() === "" ? null : v.trim());
    const datos = {
      nombre: f.nombre.trim(), rnc_cedula: t(f.rnc_cedula), telefono: t(f.telefono), whatsapp: t(f.whatsapp),
      direccion: t(f.direccion), correo: t(f.correo), notas: t(f.notas),
    };
    if (pDesc) {
      const d = Number(f.descuento || 0);
      if (!(d >= 0 && d <= 100)) return setError("El descuento va de 0 a 100 %.");
      datos.descuento = d;
    }
    if (!nuevo) datos.activo = f.activo;
    setGuardando(true);
    try {
      const fila = nuevo
        ? await q(db.from("clientes").insert(datos).select().single())
        : await q(db.from("clientes").update(datos).eq("id", cliente.id).select().single());
      onGuardado?.(fila);
      onCerrar();
    } catch (err) { setError(err.message); }
    finally { setGuardando(false); }
  }

  return (
    <Ventana titulo={nuevo ? "Nuevo cliente" : `Editar ${codigoCliente(cliente.codigo)}`} onCerrar={onCerrar}>
      <form onSubmit={guardar} className="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <Campo etiqueta="Nombre o razón social" className="sm:col-span-2"><input className="campo" value={f.nombre} onChange={cambiar("nombre")} required autoFocus /></Campo>
        <Campo etiqueta="RNC o cédula"><input className="campo" value={f.rnc_cedula} onChange={cambiar("rnc_cedula")} /></Campo>
        <Campo etiqueta="Correo"><input className="campo" type="email" value={f.correo} onChange={cambiar("correo")} /></Campo>
        <Campo etiqueta="Teléfono"><input className="campo" value={f.telefono} onChange={cambiar("telefono")} inputMode="tel" /></Campo>
        <Campo etiqueta="WhatsApp" ayuda="Para enviarle la factura."><input className="campo" value={f.whatsapp} onChange={cambiar("whatsapp")} inputMode="tel" placeholder="809-000-0000" /></Campo>
        <Campo etiqueta="Dirección" className="sm:col-span-2"><input className="campo" value={f.direccion} onChange={cambiar("direccion")} /></Campo>
        <Campo etiqueta="Descuento (%)" ayuda={pDesc ? "Se aplica en cada conduce de este cliente." : "Lo pone quien tiene el permiso de descuentos."}>
          <input className="campo tabular-nums" value={f.descuento} onChange={cambiar("descuento")} inputMode="decimal" disabled={!pDesc} />
        </Campo>
        <Campo etiqueta="Notas"><input className="campo" value={f.notas} onChange={cambiar("notas")} /></Campo>
        {!nuevo && (
          <label className="flex items-center gap-2 text-sm sm:col-span-2">
            <input type="checkbox" className="size-4 accent-zinc-900" checked={f.activo} onChange={cambiar("activo")} />
            Cliente activo (los inactivos no aparecen al crear conduces)
          </label>
        )}
        {nuevo && <p className="text-sm text-suave sm:col-span-2">El código del cliente se pone solo (consecutivo).</p>}
        <div className="sm:col-span-2"><MensajeError>{error}</MensajeError></div>
        <div className="flex justify-end gap-2 sm:col-span-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={guardando}>{guardando ? "Guardando…" : nuevo ? "Crear cliente" : "Guardar cambios"}</button>
        </div>
      </form>
    </Ventana>
  );
}
