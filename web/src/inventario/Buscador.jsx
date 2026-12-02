import { useEffect, useMemo, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { useCatalogo } from "../lib/catalogo";
import { CALIDADES, anios, nombreCalidad, rd } from "../lib/formato";
import { Cargando, Disponible, Error, Insignia, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import FormPieza from "./FormPieza";

// Una barra por dato; las que se llenan se combinan. Los filtros quedan en la dirección
// (?nombre=…&anio=…), así "Atrás" desde la ficha vuelve a la misma búsqueda.
const CAMPOS = ["nombre", "marca", "modelo", "anio", "referencia", "calidad"];

function leerFiltros(params) {
  const f = Object.fromEntries(CAMPOS.map((c) => [c, params.get(c) ?? ""]));
  f.con = params.get("con") !== "0";
  f.sin = params.get("sin") !== "0";
  return f;
}

export default function Buscador() {
  const { puede } = useSesion();
  const { params } = useRuta();
  const catalogo = useCatalogo();
  const [f, setF] = useState(() => leerFiltros(params));
  const [res, setRes] = useState(null);
  const [error, setError] = useState("");
  const [nueva, setNueva] = useState(false);
  const turno = useRef(0);

  // Buscar al escribir (pausa corta) y guardar los filtros en la dirección.
  useEffect(() => {
    const t = setTimeout(async () => {
      const sp = new URLSearchParams();
      CAMPOS.forEach((c) => f[c] && sp.set(c, f[c]));
      if (!f.con) sp.set("con", "0");
      if (!f.sin) sp.set("sin", "0");
      const qs = sp.toString();
      ir(`/inventario${qs ? `?${qs}` : ""}`, { reemplazar: true });

      const mio = ++turno.current;
      try {
        const anio = /^\d{4}$/.test(f.anio.trim()) ? Number(f.anio.trim()) : null;
        const filas = await q(db.rpc("piezas_buscar", {
          p_nombre: f.nombre || null, p_marca: f.marca || null, p_modelo: f.modelo || null,
          p_anio: anio, p_referencia: f.referencia || null, p_calidad: f.calidad || null,
          p_con_existencia: f.con, p_sin_existencia: f.sin, p_limite: 300,
        }));
        if (mio === turno.current) { setRes(filas); setError(""); }
      } catch (e) {
        if (mio === turno.current) setError(e.message);
      }
    }, 220);
    return () => clearTimeout(t);
  }, [f]);

  const cambiar = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }));
  const hayFiltros = CAMPOS.some((c) => f[c]) || !f.con || !f.sin;
  const limpiar = () => setF({ ...Object.fromEntries(CAMPOS.map((c) => [c, ""])), con: true, sin: true });

  // Sugerencias: modelos de la marca escrita (si hay), o todos.
  const modelosSugeridos = useMemo(() => {
    if (!catalogo) return [];
    const m = catalogo.marcas.find((x) => x.nombre.toLowerCase() === f.marca.trim().toLowerCase());
    return catalogo.modelos.filter((x) => !m || x.marca_id === m.id);
  }, [catalogo, f.marca]);

  return (
    <>
      <Titulo antetitulo="Inventario" acciones={puede("editar_piezas") && (
        <button className="btn-primario" onClick={() => setNueva(true)}><Icono nombre="mas" />Nueva pieza</button>
      )}>
        Buscar piezas
      </Titulo>

      <section className="tarjeta mb-4 p-4" aria-label="Filtros">
        <div className="grid grid-cols-2 gap-3 md:grid-cols-3 lg:grid-cols-6">
          <Filtro etiqueta="Nombre" className="col-span-2 md:col-span-1 lg:col-span-2">
            <input className="campo" value={f.nombre} onChange={cambiar("nombre")} placeholder="Ej.: bumper delantero" autoFocus />
          </Filtro>
          <Filtro etiqueta="Marca">
            <input className="campo" value={f.marca} onChange={cambiar("marca")} placeholder="Ej.: Toyota" list="lista-marcas" />
          </Filtro>
          <Filtro etiqueta="Modelo">
            <input className="campo" value={f.modelo} onChange={cambiar("modelo")} placeholder="Ej.: Hilux" list="lista-modelos" />
          </Filtro>
          <Filtro etiqueta="Año">
            <input className="campo" value={f.anio} onChange={cambiar("anio")} placeholder="Ej.: 2017" inputMode="numeric" maxLength={4} />
          </Filtro>
          <Filtro etiqueta="Calidad">
            <select className="campo" value={f.calidad} onChange={cambiar("calidad")}>
              <option value="">Todas</option>
              {CALIDADES.map((c) => <option key={c.valor} value={c.valor}>{c.nombre} ({c.sufijo})</option>)}
            </select>
          </Filtro>
          <Filtro etiqueta="Referencia o código alterno" className="col-span-2 lg:col-span-2">
            <input className="campo font-mono" value={f.referencia} onChange={cambiar("referencia")} placeholder="Ej.: 52119-0K010" />
          </Filtro>
          <div className="col-span-2 flex flex-wrap items-end gap-x-5 gap-y-2 md:col-span-3 lg:col-span-4">
            <Casilla checked={f.con} onChange={cambiar("con")}>Con existencia</Casilla>
            <Casilla checked={f.sin} onChange={cambiar("sin")}>Sin existencia</Casilla>
            {hayFiltros && <button className="btn-fantasma ml-auto" onClick={limpiar}>Limpiar filtros</button>}
          </div>
        </div>
        <datalist id="lista-marcas">{catalogo?.marcas.map((m) => <option key={m.id} value={m.nombre} />)}</datalist>
        <datalist id="lista-modelos">{modelosSugeridos.map((m) => <option key={m.id} value={m.nombre} />)}</datalist>
      </section>

      <Error>{error}</Error>
      {!res ? <Cargando /> : <Resultados filas={res} />}

      {nueva && <FormPieza onCerrar={() => setNueva(false)} onGuardado={(id) => ir(`/inventario/pieza/${id}`)} />}
    </>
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

function Resultados({ filas }) {
  if (filas.length === 0) {
    return <div className="tarjeta"><Vacio icono="buscar" titulo="No hay piezas con esos filtros">Pruebe quitando algún filtro o revise la referencia.</Vacio></div>;
  }
  return (
    <section className="tarjeta overflow-hidden">
      <div className="border-b border-borde px-4 py-2.5 text-sm text-suave">
        {filas.length === 300 ? "Primeras 300 piezas: afine la búsqueda" : `${filas.length} ${filas.length === 1 ? "pieza" : "piezas"}`}
      </div>

      {/* Pantalla ancha: tabla */}
      <table className="hidden w-full text-sm md:table">
        <thead>
          <tr className="border-b border-borde bg-zinc-50 text-left">
            {["Referencia", "Descripción", "Marca / modelo", "Años", "Calidad", "Ubicación"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
            <th className="rotulo px-4 py-2.5 text-right">Disponible</th>
            <th className="rotulo px-4 py-2.5 text-right">Precio</th>
          </tr>
        </thead>
        <tbody>
          {filas.map((p) => (
            <tr key={p.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
              <td className="px-4 py-2.5">
                <Enlace a={`/inventario/pieza/${p.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">
                  {p.referencia}
                </Enlace>
                {p.codigo_alterno && <div className="font-mono text-xs text-suave">{p.codigo_alterno}</div>}
              </td>
              <td className="px-4 py-2.5">{p.nombre}</td>
              <td className="px-4 py-2.5">{[p.marca, p.modelo].filter(Boolean).join(" · ") || "—"}</td>
              <td className="px-4 py-2.5 tabular-nums">{anios(p.anio_desde, p.anio_hasta)}</td>
              <td className="px-4 py-2.5"><Insignia tono="contorno">{nombreCalidad(p.calidad)}</Insignia></td>
              <td className="px-4 py-2.5 font-medium">{p.ubicacion ?? "—"}</td>
              <td className="px-4 py-2.5 text-right"><Disponible n={p.disponible} /></td>
              <td className="num px-4 py-2.5 font-medium">{p.precio > 0 ? rd(p.precio) : <span className="text-suave">Sin precio</span>}</td>
            </tr>
          ))}
        </tbody>
      </table>

      {/* Teléfono: tarjetas */}
      <ul className="divide-y divide-borde md:hidden">
        {filas.map((p) => (
          <li key={p.id}>
            <Enlace a={`/inventario/pieza/${p.id}`} className="block px-4 py-3 active:bg-zinc-50">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="font-mono text-sm font-medium">{p.referencia}</div>
                  <div className="truncate">{p.nombre}</div>
                  <div className="text-sm text-suave">{[p.marca, p.modelo, anios(p.anio_desde, p.anio_hasta)].filter(Boolean).join(" · ")}</div>
                </div>
                <div className="shrink-0 text-right">
                  <div className="font-medium tabular-nums">{p.precio > 0 ? rd(p.precio) : "Sin precio"}</div>
                  <div className="mt-1"><Disponible n={p.disponible} /></div>
                </div>
              </div>
              <div className="mt-1.5 flex items-center gap-2 text-sm">
                <Insignia tono="contorno">{nombreCalidad(p.calidad)}</Insignia>
                <span className="inline-flex items-center gap-1 font-medium"><Icono nombre="ubicacion" className="size-3.5 text-suave" />{p.ubicacion ?? "—"}</span>
              </div>
            </Enlace>
          </li>
        ))}
      </ul>
    </section>
  );
}
