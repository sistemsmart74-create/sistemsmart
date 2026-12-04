import { useEffect, useRef, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { anios, nombreCalidad } from "../lib/formato";
import Icono from "../lib/Icono";
import { PanelFiltros, filtrosRpc, filtrosVacios, hayFiltros } from "./filtros";

/** Busca artículos con las mismas barras del inventario y devuelve el elegido (ajustes de inventario). */
export default function ElegirPieza({ onElegir, elegidas = new Set(), textoBoton = "Elegir", soloConExistencia = false, puedeElegir }) {
  const { articulo, campo } = useSesion();
  const ver = (k) => campo(k).activo;
  const [f, setF] = useState(() => ({ ...filtrosVacios(), sin: !soloConExistencia }));
  const [res, setRes] = useState([]);
  const turno = useRef(0);

  useEffect(() => {
    if (!hayFiltros({ ...f, sin: true, con: true })) return setRes([]);
    const h = setTimeout(async () => {
      const mio = ++turno.current;
      const r = await q(db.rpc("piezas_buscar", { ...filtrosRpc(f), p_limite: 40 }));
      if (mio === turno.current) setRes(r);
    }, 220);
    return () => clearTimeout(h);
  }, [f]);

  return (
    <div className="space-y-3">
      <PanelFiltros f={f} setF={setF} />
      {hayFiltros({ ...f, sin: true, con: true }) && (res.length === 0 ? <p className="text-sm text-suave">No hay {articulo.plural.toLowerCase()} con esos filtros.</p> : (
        <div className="max-h-80 overflow-auto rounded-md border border-borde">
          <table className="w-full text-sm">
            <thead className="sticky top-0 bg-zinc-50"><tr className="text-left">
              <th className="rotulo px-3 py-2">Referencia</th><th className="rotulo px-3 py-2">Descripción</th>
              {ver("calidad") && <th className="rotulo px-3 py-2">{campo("calidad").nombre}</th>}
              {ver("ubicacion") && <th className="rotulo px-3 py-2">{campo("ubicacion").nombre}</th>}
              <th className="rotulo px-3 py-2 text-right">Existencia</th><th className="rotulo px-3 py-2 text-right">Retenido</th><th />
            </tr></thead>
            <tbody>
              {res.map((p) => {
                const motivo = puedeElegir?.(p);
                return (
                  <tr key={p.id} className="border-t border-borde hover:bg-zinc-50">
                    <td className="px-3 py-1.5 font-mono font-medium">{p.referencia}</td>
                    <td className="px-3 py-1.5">{p.nombre}<div className="text-xs text-suave">{[p.marca, p.modelo, p.anio_desde && anios(p.anio_desde, p.anio_hasta)].filter(Boolean).join(" · ")}</div></td>
                    {ver("calidad") && <td className="px-3 py-1.5">{p.calidad ? nombreCalidad(p.calidad) : "—"}</td>}
                    {ver("ubicacion") && <td className="px-3 py-1.5">{p.ubicacion ?? "—"}</td>}
                    <td className="px-3 py-1.5 text-right tabular-nums">{p.existencia}</td>
                    <td className="px-3 py-1.5 text-right tabular-nums">{p.retenido || "—"}</td>
                    <td className="px-3 py-1.5 text-right">
                      {elegidas.has(p.id) ? <span className="text-xs text-suave">Agregada</span>
                        : motivo ? <span className="text-xs text-suave">{motivo}</span>
                        : <button type="button" className="btn-secundario px-2.5 py-1" onClick={() => onElegir(p)}><Icono nombre="mas" />{textoBoton}</button>}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      ))}
    </div>
  );
}
