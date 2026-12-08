// Filtros del inventario: una barra por dato (se combinan). Los usan el Buscador y la orden de
// compra, para que buscar un artículo funcione igual en todas partes.
import { useId, useMemo } from "react";
import { useSesion } from "../lib/sesion";
import { useCatalogo } from "../lib/catalogo";
import { CALIDADES } from "../lib/formato";

export const CAMPOS_FILTRO = ["nombre", "marca", "modelo", "anio", "referencia", "calidad"];

export const filtrosVacios = () => ({ ...Object.fromEntries(CAMPOS_FILTRO.map((c) => [c, ""])), con: true, sin: true, compras: "" });

export const hayFiltros = (f) => CAMPOS_FILTRO.some((c) => f[c]) || !f.con || !f.sin;

/** Filtros de pantalla → parámetros de piezas_buscar. */
export function filtrosRpc(f) {
  const anio = /^\d{4}$/.test(f.anio.trim()) ? Number(f.anio.trim()) : null;
  return {
    p_nombre: f.nombre || null, p_marca: f.marca || null, p_modelo: f.modelo || null,
    p_anio: anio, p_referencia: f.referencia || null, p_calidad: f.calidad || null,
    p_con_existencia: f.con, p_sin_existencia: f.sin,
  };
}

export function PanelFiltros({ f, setF, autoFocus = false, extra = null }) {
  const { campo } = useSesion();
  const catalogo = useCatalogo();
  const id = useId();
  const cambiar = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }));

  // Sugerencias: modelos de la marca escrita (por nombre o código), o todos.
  const modelosSugeridos = useMemo(() => {
    if (!catalogo) return [];
    const t = f.marca.trim().toLowerCase();
    const m = catalogo.marcas.find((x) => x.nombre.toLowerCase() === t || (x.codigo ?? "").toLowerCase() === t);
    return catalogo.modelos.filter((x) => !m || x.marca_id === m.id);
  }, [catalogo, f.marca]);

  // Mismo orden que el buscador de Expherto (ya es costumbre): Referencia · Nombre · Marca · Modelo · Año · Calidad.
  return (
    <div className="grid grid-cols-2 gap-3 md:grid-cols-6 lg:grid-cols-12">
      <Filtro etiqueta={campo("codigo_alterno").activo ? `Referencia o ${campo("codigo_alterno").nombre.toLowerCase()}` : "Referencia"} className="col-span-2 lg:col-span-2">
        <input className="campo font-mono" value={f.referencia} onChange={cambiar("referencia")} placeholder="Ej.: 52119-0K010" autoFocus={autoFocus} />
      </Filtro>
      <Filtro etiqueta="Nombre" className="col-span-2 md:col-span-4 lg:col-span-4">
        <input className="campo" value={f.nombre} onChange={cambiar("nombre")} placeholder="Ej.: bumper delantero" />
      </Filtro>
      {campo("marca").activo && <Filtro etiqueta={campo("marca").nombre} className="md:col-span-2 lg:col-span-2">
        <input className="campo" value={f.marca} onChange={cambiar("marca")} placeholder="Ej.: Toyota" list={`${id}-marcas`} />
      </Filtro>}
      {campo("modelo").activo && <Filtro etiqueta={campo("modelo").nombre} className="md:col-span-2 lg:col-span-2">
        <input className="campo" value={f.modelo} onChange={cambiar("modelo")} placeholder="Ej.: Hilux" list={`${id}-modelos`} />
      </Filtro>}
      {campo("anio").activo && <Filtro etiqueta={campo("anio").nombre} className="lg:col-span-1">
        <input className="campo" value={f.anio} onChange={cambiar("anio")} placeholder="2017" inputMode="numeric" maxLength={4} />
      </Filtro>}
      {campo("calidad").activo && <Filtro etiqueta={campo("calidad").nombre} className="lg:col-span-1">
        <select className="campo" value={f.calidad} onChange={cambiar("calidad")}>
          <option value="">Todas</option>
          {CALIDADES.map((c) => <option key={c.valor} value={c.valor}>{c.nombre} ({c.sufijo})</option>)}
        </select>
      </Filtro>}
      {extra && <div className="col-span-2 md:col-span-6 lg:col-span-6">{extra}</div>}
      <div className={`col-span-2 flex flex-wrap items-end gap-x-5 gap-y-2 md:col-span-6 ${extra ? "lg:col-span-6" : "lg:col-span-12"}`}>
        <Casilla checked={f.con} onChange={cambiar("con")}>Con existencia</Casilla>
        <Casilla checked={f.sin} onChange={cambiar("sin")}>Sin existencia</Casilla>
        {hayFiltros(f) && <button type="button" className="btn-fantasma ml-auto" onClick={() => setF(filtrosVacios())}>Limpiar filtros</button>}
      </div>
      <datalist id={`${id}-marcas`}>
        {catalogo?.marcas.flatMap((m) => [<option key={m.id} value={m.nombre} />, m.codigo && <option key={`c${m.id}`} value={m.codigo} />])}
      </datalist>
      <datalist id={`${id}-modelos`}>{modelosSugeridos.map((m) => <option key={m.id} value={m.nombre} />)}</datalist>
    </div>
  );
}

function Filtro({ etiqueta, className = "", children }) {
  return (
    <label className={`block ${className}`}>
      <span className="mb-1 block text-xs font-medium text-suave">{etiqueta}</span>
      {children}
    </label>
  );
}

function Casilla({ children, ...resto }) {
  return (
    <label className="inline-flex cursor-pointer select-none items-center gap-2 text-sm">
      <input type="checkbox" className="size-4 accent-zinc-900" {...resto} />
      {children}
    </label>
  );
}
