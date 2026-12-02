import { useState } from "react";
import { db, q } from "../lib/conexion";
import { refrescarCatalogo, useCatalogo } from "../lib/catalogo";
import { Cargando, Error, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

// Marcas y modelos (permiso editar_piezas). Un modelo COMBINADO (HILUX/FORTUNER) se arma
// eligiendo dos o más modelos sencillos: la pieza registrada con él aparece al buscar cualquiera.
export default function Catalogo() {
  const catalogo = useCatalogo();
  const [marcaId, setMarcaId] = useState(null);
  const [error, setError] = useState("");

  if (!catalogo) return <Cargando />;
  const marca = catalogo.marcas.find((m) => m.id === marcaId) ?? catalogo.marcas[0];
  const modelos = catalogo.modelos.filter((m) => m.marca_id === marca?.id);

  async function hacer(accion) {
    setError("");
    try { await accion(); refrescarCatalogo(); return true; } catch (e) { setError(e.message); return false; }
  }

  return (
    <>
      <Titulo antetitulo="Inventario">Marcas y modelos</Titulo>
      <div className="mb-4"><Error>{error}</Error></div>
      <div className="grid gap-4 md:grid-cols-[18rem_1fr]">
        <section className="tarjeta overflow-hidden">
          <h2 className="border-b border-borde px-4 py-3 font-medium">Marcas</h2>
          <ul className="max-h-[60vh] overflow-y-auto py-1">
            {catalogo.marcas.map((m) => (
              <li key={m.id}>
                <button onClick={() => setMarcaId(m.id)}
                  className={`flex w-full items-center justify-between px-4 py-2 text-left text-sm ${m.id === marca?.id ? "bg-zinc-100 font-medium" : "hover:bg-zinc-50"}`}>
                  {m.nombre}
                  <span className="text-xs text-suave">{catalogo.modelos.filter((x) => x.marca_id === m.id).length}</span>
                </button>
              </li>
            ))}
          </ul>
          <Agregar texto="Nueva marca" onAgregar={(nombre) => hacer(async () => {
            const fila = await q(db.from("marcas").insert({ nombre }).select().single());
            setMarcaId(fila.id);
          })} />
        </section>

        {marca ? (
          <section className="tarjeta overflow-hidden">
            <div className="flex items-center justify-between border-b border-borde px-4 py-3">
              <h2 className="font-medium">Modelos de {marca.nombre}</h2>
              {modelos.length === 0 && (
                <button className="btn-fantasma text-error" onClick={() => hacer(() => q(db.from("marcas").delete().eq("id", marca.id)))}>
                  Borrar marca
                </button>
              )}
            </div>
            {modelos.length === 0 ? <Vacio titulo="Sin modelos">Agregue el primero abajo.</Vacio> : (
              <ul className="divide-y divide-borde">
                {modelos.map((m) => (
                  <li key={m.id} className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm">
                    <div>
                      <span className="font-medium">{m.nombre}</span>
                      {m.incluye.length > 0 && (
                        <span className="ml-2 text-suave">combinado: aparece al buscar {m.incluye.map((i) => catalogo.modelo(i)?.nombre).join(" o ")}</span>
                      )}
                    </div>
                    <button className="btn-fantasma py-1 text-xs" onClick={() => hacer(() => q(db.from("modelos").delete().eq("id", m.id)))}>Borrar</button>
                  </li>
                ))}
              </ul>
            )}
            <Agregar texto="Nuevo modelo" onAgregar={(nombre) => hacer(() => q(db.from("modelos").insert({ marca_id: marca.id, nombre })))} />
            <Combinado sencillos={catalogo.modelos.filter((m) => !m.incluye.length)} marcas={catalogo.marcas} marca={marca}
              onCrear={(nombre, incluye) => hacer(() => q(db.from("modelos").insert({ marca_id: marca.id, nombre, incluye })))} />
          </section>
        ) : <div className="tarjeta"><Vacio titulo="Agregue la primera marca" /></div>}
      </div>
    </>
  );
}

function Agregar({ texto, onAgregar }) {
  const [v, setV] = useState("");
  return (
    <form className="flex gap-2 border-t border-borde p-3"
      onSubmit={async (e) => { e.preventDefault(); if (v.trim() && (await onAgregar(v.trim()))) setV(""); }}>
      <input className="campo" value={v} onChange={(e) => setV(e.target.value)} placeholder={texto} />
      <button className="btn-secundario shrink-0" aria-label={texto}><Icono nombre="mas" /></button>
    </form>
  );
}

function Combinado({ sencillos, marcas, marca, onCrear }) {
  const [abierto, setAbierto] = useState(false);
  const [elegidos, setElegidos] = useState([]);
  const nombre = elegidos.map((id) => sencillos.find((m) => m.id === id)?.nombre).join("/");
  const marcaDe = (m) => marcas.find((x) => x.id === m.marca_id)?.nombre;

  if (!abierto) {
    return (
      <div className="border-t border-borde p-3">
        <button className="btn-fantasma" onClick={() => setAbierto(true)}><Icono nombre="mas" />Modelo combinado (p. ej. HILUX/FORTUNER)</button>
      </div>
    );
  }
  // Primero los modelos de esta marca; también se pueden combinar con otras marcas.
  const lista = [...sencillos].sort((a, b) => (b.marca_id === marca.id) - (a.marca_id === marca.id) || a.nombre.localeCompare(b.nombre));
  return (
    <div className="space-y-3 border-t border-borde p-4">
      <div className="text-sm font-medium">Elija los modelos que comparten la pieza</div>
      <div className="grid max-h-56 grid-cols-2 gap-1 overflow-y-auto sm:grid-cols-3">
        {lista.map((m) => (
          <label key={m.id} className="flex items-center gap-2 rounded px-2 py-1 text-sm hover:bg-zinc-50">
            <input type="checkbox" className="size-4 accent-zinc-900" checked={elegidos.includes(m.id)}
              onChange={(e) => setElegidos((v) => (e.target.checked ? [...v, m.id] : v.filter((x) => x !== m.id)))} />
            {m.nombre}{m.marca_id !== marca.id && <span className="text-xs text-suave">({marcaDe(m)})</span>}
          </label>
        ))}
      </div>
      <div className="flex flex-wrap items-center gap-3">
        <span className="text-sm text-suave">Se llamará: <b className="text-tinta">{nombre || "—"}</b></span>
        <div className="ml-auto flex gap-2">
          <button className="btn-secundario" onClick={() => { setAbierto(false); setElegidos([]); }}>Cancelar</button>
          <button className="btn-primario" disabled={elegidos.length < 2}
            onClick={async () => { if (await onCrear(nombre, elegidos)) { setAbierto(false); setElegidos([]); } }}>
            Crear combinado
          </button>
        </div>
      </div>
    </div>
  );
}
