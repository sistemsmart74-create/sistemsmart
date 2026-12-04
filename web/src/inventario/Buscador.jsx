import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { anios, nombreCalidad, preciosItbis, rd } from "../lib/formato";
import { Cargando, Disponible, MensajeError, Insignia, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { CAMPOS_FILTRO as CAMPOS, PanelFiltros, filtrosRpc } from "./filtros";

// Una barra por dato; las que se llenan se combinan. Los filtros quedan en la dirección
// (?nombre=…&anio=…), así "Atrás" desde la ficha vuelve a la misma búsqueda.

function leerFiltros(params) {
  const f = Object.fromEntries(CAMPOS.map((c) => [c, params.get(c) ?? ""]));
  f.con = params.get("con") !== "0";
  f.sin = params.get("sin") !== "0";
  return f;
}

export default function Buscador() {
  const { articulo } = useSesion();
  const { params } = useRuta();
  const [f, setF] = useState(() => leerFiltros(params));
  const [res, setRes] = useState(null);
  const [error, setError] = useState("");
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
        const filas = await q(db.rpc("piezas_buscar", { ...filtrosRpc(f), p_limite: 300 }));
        if (mio === turno.current) { setRes(filas); setError(""); }
      } catch (e) {
        if (mio === turno.current) setError(e.message);
      }
    }, 220);
    return () => clearTimeout(t);
  }, [f]);

  return (
    <>
      <Titulo antetitulo="Inventario">
        Buscar {articulo.plural.toLowerCase()}
      </Titulo>

      <section className="tarjeta mb-4 p-4" aria-label="Filtros">
        <PanelFiltros f={f} setF={setF} autoFocus />
      </section>

      <MensajeError>{error}</MensajeError>
      {!res ? <Cargando /> : <Resultados filas={res} />}
    </>
  );
}

function Resultados({ filas }) {
  const { campo, articulo, opciones } = useSesion();
  const conItbis = !!preciosItbis(1, opciones);
  const ver = (k) => campo(k).activo;
  const columnas = [
    ["ref", "Referencia", true],
    ["desc", "Descripción", true],
    ["mm", [ver("marca") && campo("marca").nombre, ver("modelo") && campo("modelo").nombre].filter(Boolean).join(" / "), ver("marca") || ver("modelo")],
    ["anio", campo("anio").nombre, ver("anio")],
    ["cal", campo("calidad").nombre, ver("calidad")],
    ["ubic", campo("ubicacion").nombre, ver("ubicacion")],
  ].filter((c) => c[2]);
  const marcaModelo = (p) => [ver("marca") && p.marca, ver("modelo") && p.modelo].filter(Boolean).join(" · ");
  if (filas.length === 0) {
    return <div className="tarjeta"><Vacio icono="buscar" titulo={`No hay ${articulo.plural.toLowerCase()} con esos filtros`}>Pruebe quitando algún filtro o revise la referencia.</Vacio></div>;
  }
  return (
    <section className="tarjeta overflow-hidden">
      <div className="border-b border-borde px-4 py-2.5 text-sm text-suave">
        {filas.length === 300 ? `Primeras 300 ${articulo.plural.toLowerCase()}: afine la búsqueda`
          : `${filas.length} ${(filas.length === 1 ? articulo.singular : articulo.plural).toLowerCase()}`}
      </div>

      {/* Pantalla ancha: tabla */}
      <table className="hidden w-full text-sm md:table">
        <thead>
          <tr className="border-b border-borde bg-zinc-50 text-left">
            {columnas.map(([k, t]) => <th key={k} className="rotulo px-4 py-2.5">{t}</th>)}
            <th className="rotulo px-4 py-2.5 text-right">Disponible</th>
            {conItbis ? <>
              <th className="rotulo px-4 py-2.5 text-right">Sin ITBIS</th>
              <th className="rotulo px-4 py-2.5 text-right">Con ITBIS</th>
            </> : <th className="rotulo px-4 py-2.5 text-right">Precio</th>}
          </tr>
        </thead>
        <tbody>
          {filas.map((p) => (
            <tr key={p.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
              <td className="px-4 py-2.5">
                <Enlace a={`/inventario/pieza/${p.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4 hover:decoration-zinc-900">
                  {p.referencia}
                </Enlace>
                {ver("codigo_alterno") && p.codigo_alterno && <div className="font-mono text-xs text-suave">{p.codigo_alterno}</div>}
              </td>
              <td className="px-4 py-2.5">{p.nombre}</td>
              {(ver("marca") || ver("modelo")) && <td className="px-4 py-2.5">{marcaModelo(p) || "—"}</td>}
              {ver("anio") && <td className="px-4 py-2.5 tabular-nums">{anios(p.anio_desde, p.anio_hasta)}</td>}
              {ver("calidad") && <td className="px-4 py-2.5">{p.calidad ? <Insignia tono="contorno">{nombreCalidad(p.calidad)}</Insignia> : <span className="text-suave">—</span>}</td>}
              {ver("ubicacion") && <td className="px-4 py-2.5 font-medium">{p.ubicacion ?? "—"}</td>}
              <td className="px-4 py-2.5 text-right"><Disponible n={p.disponible} />{p.retenido > 0 && <div className="mt-0.5 whitespace-nowrap text-xs text-aviso">{p.retenido} retenida{p.retenido === 1 ? "" : "s"}</div>}</td>
              {conItbis ? <>
                <td className="num whitespace-nowrap px-4 py-2.5 text-suave">{p.precio > 0 ? rd(preciosItbis(p.precio, opciones).sin) : "—"}</td>
                <td className="num whitespace-nowrap px-4 py-2.5 font-medium">{p.precio > 0 ? rd(preciosItbis(p.precio, opciones).con) : <span className="text-suave">Sin precio</span>}</td>
              </> : <td className="num px-4 py-2.5 font-medium">{p.precio > 0 ? rd(p.precio) : <span className="text-suave">Sin precio</span>}</td>}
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
                  <div className="text-sm text-suave">{[marcaModelo(p), ver("anio") && anios(p.anio_desde, p.anio_hasta)].filter(Boolean).join(" · ")}</div>
                </div>
                <div className="shrink-0 text-right">
                  <div className="font-medium tabular-nums">{p.precio > 0 ? rd(conItbis ? preciosItbis(p.precio, opciones).con : p.precio) : "Sin precio"}</div>
                  {conItbis && p.precio > 0 && <div className="text-xs text-suave tabular-nums">{rd(preciosItbis(p.precio, opciones).sin)} sin ITBIS</div>}
                  <div className="mt-1"><Disponible n={p.disponible} /></div>
                  {p.retenido > 0 && <div className="text-xs text-aviso">{p.retenido} retenida{p.retenido === 1 ? "" : "s"}</div>}
                </div>
              </div>
              <div className="mt-1.5 flex items-center gap-2 text-sm">
                {ver("calidad") && p.calidad && <Insignia tono="contorno">{nombreCalidad(p.calidad)}</Insignia>}
                {ver("ubicacion") && <span className="inline-flex items-center gap-1 font-medium"><Icono nombre="ubicacion" className="size-3.5 text-suave" />{p.ubicacion ?? "—"}</span>}
              </div>
            </Enlace>
          </li>
        ))}
      </ul>
    </section>
  );
}
