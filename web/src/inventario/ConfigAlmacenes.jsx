import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { Cargando, Insignia, MensajeError } from "../lib/ui";
import Icono from "../lib/Icono";

// Configuración → Almacenes (solo el admin, 0029). El PRINCIPAL siempre existe y no se desactiva;
// los demás (p. ej. HERRERA) surten las transferencias de las órdenes. Desactivar exige que esté vacío.
export function Almacenes() {
  const [lista, setLista] = useState(null);
  const [nuevo, setNuevo] = useState("");
  const [editando, setEditando] = useState(null);   // { id, nombre }
  const [error, setError] = useState("");
  const [n, setN] = useState(0);

  useEffect(() => {
    (async () => {
      try {
        setLista(await q(db.from("vista_almacenes").select("*").order("principal", { ascending: false }).order("nombre")));
      } catch (e) { setError(e.message); setLista([]); }
    })();
  }, [n]);

  async function guardar(id, nombre, activo) {
    setError("");
    try { await q(db.rpc("almacen_guardar", { p_id: id, p_nombre: nombre, p_activo: activo })); setNuevo(""); setEditando(null); setN((x) => x + 1); }
    catch (e) { setError(e.message); }
  }

  if (!lista) return <Cargando />;
  return (
    <section className="tarjeta p-5">
      <p className="mb-4 text-sm text-suave">
        Las ventas, compras y devoluciones trabajan en el almacén principal. Los demás almacenes surten las órdenes por
        transferencia, y cada uno lleva su propia existencia y su propia ubicación de cada pieza.
      </p>
      <ul className="divide-y divide-borde rounded-md border border-borde">
        {lista.map((a) => (
          <li key={a.id} className="flex flex-wrap items-center gap-3 px-4 py-3 text-sm">
            {editando?.id === a.id ? (
              <>
                <input className="campo max-w-xs" value={editando.nombre} onChange={(e) => setEditando({ ...editando, nombre: e.target.value })} autoFocus />
                <button className="btn-primario" onClick={() => guardar(a.id, editando.nombre, a.activo)}>Guardar</button>
                <button className="btn-secundario" onClick={() => setEditando(null)}>Cancelar</button>
              </>
            ) : (
              <>
                <span className="font-medium">{a.nombre}</span>
                {a.principal && <Insignia tono="oscuro">Principal</Insignia>}
                {!a.activo && <Insignia tono="gris">Inactivo</Insignia>}
                <span className="text-suave">{a.piezas} pieza{a.piezas === 1 ? "" : "s"} con existencia · {a.unidades} unidades</span>
                <span className="ml-auto flex gap-2">
                  <button className="btn-fantasma" onClick={() => setEditando({ id: a.id, nombre: a.nombre })}><Icono nombre="lapiz" />Nombre</button>
                  {!a.principal && <button className="btn-fantasma" onClick={() => guardar(a.id, a.nombre, !a.activo)}>{a.activo ? "Desactivar" : "Activar"}</button>}
                </span>
              </>
            )}
          </li>
        ))}
      </ul>
      <div className="mt-4 flex flex-wrap gap-2">
        <input className="campo max-w-xs" value={nuevo} onChange={(e) => setNuevo(e.target.value)} placeholder="Nombre del almacén nuevo (ej.: HERRERA)" />
        <button className="btn-primario" disabled={!nuevo.trim()} onClick={() => guardar(null, nuevo, true)}><Icono nombre="mas" />Agregar almacén</button>
      </div>
      <div className="mt-3"><MensajeError>{error}</MensajeError></div>
    </section>
  );
}
