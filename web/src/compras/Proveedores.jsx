import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Campo, Cargando, Insignia, MensajeError, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// Proveedores: datos para cotizar, comprar y pagar. Se escriben directo (permiso «entradas», por columna).

const VACIO = { nombre: "", rnc: "", contacto: "", telefono: "", correo: "", direccion: "", pais: "", origen: "nacional",
                moneda: "DOP", dias_credito: 0, notas: "", activo: true };

export default function Proveedores() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [buscar, setBuscar] = useState("");
  const [inactivos, setInactivos] = useState(false);
  const [editando, setEditando] = useState(null);
  const [error, setError] = useState("");

  const cargar = () => q(db.from("proveedores").select("*").order("nombre")).then(setFilas).catch((e) => setError(e.message));
  useEffect(() => { cargar(); }, []);

  const t = buscar.trim().toLowerCase();
  const vistas = (filas ?? []).filter((p) => (inactivos || p.activo)
    && (!t || [p.nombre, p.rnc, p.contacto, p.telefono, p.pais].some((x) => (x ?? "").toLowerCase().includes(t))));

  return (
    <>
      <Titulo antetitulo="Compras" acciones={puede("entradas") && (
        <button className="btn-primario" onClick={() => setEditando(VACIO)}><Icono nombre="mas" />Nuevo proveedor</button>
      )}>
        Proveedores
      </Titulo>
      <MensajeError>{error}</MensajeError>
      <div className="mb-4 flex flex-wrap items-center gap-3">
        <input className="campo w-full max-w-sm" placeholder="Buscar por nombre, RNC, contacto, teléfono o país" value={buscar} onChange={(e) => setBuscar(e.target.value)} />
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={inactivos} onChange={(e) => setInactivos(e.target.checked)} />Ver inactivos</label>
      </div>
      {!filas ? <Cargando /> : vistas.length === 0 ? (
        <div className="tarjeta"><Vacio icono="empresa" titulo={filas.length ? "Ninguno coincide" : "Todavía no hay proveedores"} /></div>
      ) : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-borde bg-zinc-50 text-left">
                {["Proveedor", "RNC", "Contacto", "País", "Origen", "Moneda", "Crédito", ""].map((h) => <th key={h} className="rotulo px-4 py-2.5">{h}</th>)}
              </tr>
            </thead>
            <tbody>
              {vistas.map((p) => (
                <tr key={p.id} className={`border-b border-borde last:border-0 hover:bg-zinc-50 ${p.activo ? "" : "text-suave"}`}>
                  <td className="px-4 py-2.5 font-medium">{p.nombre}{!p.activo && <> <Insignia>Inactivo</Insignia></>}</td>
                  <td className="px-4 py-2.5 font-mono">{p.rnc || "—"}</td>
                  <td className="px-4 py-2.5">{[p.contacto, p.telefono].filter(Boolean).join(" · ") || "—"}{p.correo && <div className="text-xs text-suave">{p.correo}</div>}</td>
                  <td className="px-4 py-2.5">{p.pais || "—"}</td>
                  <td className="px-4 py-2.5">{p.origen === "importado" ? "Importado" : "Nacional"}</td>
                  <td className="px-4 py-2.5">{p.moneda}</td>
                  <td className="px-4 py-2.5 tabular-nums">{p.dias_credito > 0 ? `${p.dias_credito} días` : "Contado"}</td>
                  <td className="px-4 py-2.5 text-right">{puede("entradas") && <button className="btn-fantasma" onClick={() => setEditando(p)} title="Editar"><Icono nombre="lapiz" /></button>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {editando && <FormProveedor inicial={editando} onCerrar={() => setEditando(null)} onGuardado={() => { setEditando(null); cargar(); }} />}
    </>
  );
}

function FormProveedor({ inicial, onCerrar, onGuardado }) {
  const [d, setD] = useState({ ...VACIO, ...inicial });
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const cambia = (k) => (e) => setD((x) => ({ ...x, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }));

  async function guardar(e) {
    e.preventDefault();
    setError(""); setOcupado(true);
    try {
      if (!d.nombre.trim()) throw new Error("Escriba el nombre del proveedor");
      const dias = Number(d.dias_credito) || 0;
      if (dias < 0) throw new Error("Los días de crédito no pueden ser negativos");
      const limpio = (v) => (String(v ?? "").trim() || null);
      const fila = {
        nombre: d.nombre.trim(), rnc: limpio(d.rnc), contacto: limpio(d.contacto), telefono: limpio(d.telefono), correo: limpio(d.correo),
        direccion: limpio(d.direccion), pais: limpio(d.pais), origen: d.origen, moneda: d.moneda, dias_credito: dias, notas: limpio(d.notas),
      };
      if (inicial.id) await q(db.from("proveedores").update({ ...fila, activo: d.activo }).eq("id", inicial.id));
      else await q(db.from("proveedores").insert(fila));
      onGuardado();
    } catch (err) {
      setError(/duplicate|unique|ya existe/i.test(err.message) ? "Ya hay un proveedor con ese nombre" : err.message);
    } finally { setOcupado(false); }
  }

  return (
    <Ventana titulo={inicial.id ? `Editar ${inicial.nombre}` : "Nuevo proveedor"} onCerrar={onCerrar}>
      <form onSubmit={guardar} className="space-y-4">
        <MensajeError>{error}</MensajeError>
        <div className="grid gap-3 sm:grid-cols-2">
          <Campo etiqueta="Nombre" className="sm:col-span-2"><input className="campo w-full" value={d.nombre} onChange={cambia("nombre")} autoFocus /></Campo>
          <Campo etiqueta="RNC / cédula"><input className="campo w-full" value={d.rnc ?? ""} onChange={cambia("rnc")} /></Campo>
          <Campo etiqueta="Contacto"><input className="campo w-full" value={d.contacto ?? ""} onChange={cambia("contacto")} placeholder="Persona con quien se trata" /></Campo>
          <Campo etiqueta="Teléfono / WhatsApp" ayuda="Con código de país si es del extranjero (86…, 1…)"><input className="campo w-full" value={d.telefono ?? ""} onChange={cambia("telefono")} /></Campo>
          <Campo etiqueta="Correo"><input type="email" className="campo w-full" value={d.correo ?? ""} onChange={cambia("correo")} /></Campo>
          <Campo etiqueta="Dirección" className="sm:col-span-2"><input className="campo w-full" value={d.direccion ?? ""} onChange={cambia("direccion")} /></Campo>
          <Campo etiqueta="País"><input className="campo w-full" value={d.pais ?? ""} onChange={cambia("pais")} placeholder="República Dominicana, China, Taiwán…" /></Campo>
          <Campo etiqueta="Origen">
            <select className="campo w-full" value={d.origen} onChange={(e) => { const o = e.target.value; setD((x) => ({ ...x, origen: o, moneda: o === "importado" ? "USD" : "DOP" })); }}>
              <option value="nacional">Nacional</option>
              <option value="importado">Importado</option>
            </select>
          </Campo>
          <Campo etiqueta="Moneda" ayuda="En la que cotiza y factura. Importado = dólares: cotizaciones, backorder y órdenes van en US$.">
            <select className="campo w-full" value={d.moneda} onChange={cambia("moneda")}>
              <option value="DOP">Pesos (DOP)</option>
              <option value="USD">Dólares (USD)</option>
            </select>
          </Campo>
          <Campo etiqueta="Días de crédito" ayuda="0 = contado"><input type="number" min="0" className="campo w-full" value={d.dias_credito} onChange={cambia("dias_credito")} /></Campo>
          <Campo etiqueta="Notas" className="sm:col-span-2"><textarea className="campo w-full" rows={2} value={d.notas ?? ""} onChange={cambia("notas")} /></Campo>
          {inicial.id && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={d.activo} onChange={cambia("activo")} />Activo</label>}
        </div>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={ocupado}>{ocupado ? "Guardando…" : "Guardar"}</button>
        </div>
      </form>
    </Ventana>
  );
}
