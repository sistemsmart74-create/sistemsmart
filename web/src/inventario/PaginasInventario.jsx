import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { ir } from "../lib/ruta";
import { MensajeError, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import FormPieza from "./FormPieza";
import Importar from "./Importar";
import { exportarInventario } from "./exportarInventario";
import { PanelFiltros, filtrosRpc, filtrosVacios } from "./filtros";

// Opciones del menú Inventario que antes eran botones del buscador: cada una es su propia página.

export function AgregarPieza() {
  const { puede } = useSesion();
  if (!puede("editar_piezas")) return <Vacio titulo="No tiene permiso para crear artículos" />;
  return <FormPieza enPagina onCerrar={() => ir("/inventario")} onGuardado={(id) => ir(`/inventario/pieza/${id}`)} />;
}

export function ImportarPagina() {
  const { puede } = useSesion();
  if (!puede("editar_piezas")) return <Vacio titulo="No tiene permiso para importar" />;
  return <Importar enPagina onCerrar={() => ir("/inventario")} onListo={() => {}} />;
}

/** Exportar a Excel con el mismo formato de importación; los filtros eligen qué sale (vacíos = todo). */
export function Exportar() {
  const { puede, empresa, articulo } = useSesion();
  const [f, setF] = useState(filtrosVacios);
  const [cuantas, setCuantas] = useState(null);
  const [ocupado, setOcupado] = useState(false);
  const [error, setError] = useState("");
  const turno = useRef(0);

  useEffect(() => {
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      try {
        const r = await q(db.rpc("piezas_buscar", { ...filtrosRpc(f), p_limite: 1000 }));
        if (mio === turno.current) setCuantas(r.length);
      } catch (e) { setError(e.message); }
    }, 250);
    return () => clearTimeout(h);
  }, [f]);

  async function exportar() {
    setOcupado(true); setError("");
    try { await exportarInventario({ filtros: filtrosRpc(f), empresa, conCostos: puede("costos") }); }
    catch (e) { setError(`No se pudo exportar: ${e.message}`); }
    finally { setOcupado(false); }
  }

  return (
    <>
      <Titulo antetitulo="Inventario">Exportar a Excel</Titulo>
      <section className="tarjeta mb-4 p-4">
        <p className="mb-3 text-sm text-suave">Sale con el mismo formato que se importa: se puede editar y volver a subir. Sin filtros, sale todo el inventario.{puede("costos") && " Incluye costo y margen."}</p>
        <PanelFiltros f={f} setF={setF} />
      </section>
      <MensajeError>{error}</MensajeError>
      <div className="flex items-center justify-end gap-3">
        <span className="text-sm text-suave">{cuantas == null ? "Contando…" : cuantas >= 1000 ? `Más de 1,000 ${articulo.plural.toLowerCase()}` : `${cuantas} ${articulo.plural.toLowerCase()}`}</span>
        <button className="btn-primario" onClick={exportar} disabled={ocupado}><Icono nombre="descargar" />{ocupado ? "Exportando…" : "Descargar Excel"}</button>
      </div>
    </>
  );
}
