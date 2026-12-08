import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";

// Almacenes de la empresa (0029). El PRINCIPAL siempre existe; los demás los crea el admin.
// Todo lo que no dice almacén (conduces, facturas, compras, devoluciones) trabaja en el principal.

/** Lista de almacenes (principal primero). null mientras carga. */
export function useAlmacenes({ activos = true } = {}) {
  const [lista, setLista] = useState(null);
  useEffect(() => {
    let vivo = true;
    (async () => {
      try {
        let x = db.from("almacenes").select("*").order("principal", { ascending: false }).order("nombre");
        if (activos) x = x.eq("activo", true);
        const r = await q(x);
        if (vivo) setLista(r);
      } catch { if (vivo) setLista([]); }
    })();
    return () => { vivo = false; };
  }, [activos]);
  return lista;
}

/** Bajo el «Disponible» del buscador: cuánto hay en cada almacén, si hay más de uno con mercancía. */
export function PorAlmacen({ almacenes }) {
  const otros = (almacenes ?? []).filter((a) => !a.principal && a.existencia > 0);
  if (!otros.length) return null;
  const todos = (almacenes ?? []).filter((a) => a.principal || a.existencia > 0);
  return (
    <div className="mt-0.5 whitespace-nowrap text-xs text-suave">
      {todos.map((a, i) => (
        <span key={a.id ?? a.almacen}>{i > 0 && " · "}{nombreCorto(a.almacen)} <span className={a.principal ? "font-medium text-zinc-700" : ""}>{a.disponible}</span></span>
      ))}
    </div>
  );
}

/** «PRINCIPAL» → «Principal» para que no grite en la tabla. */
export const nombreCorto = (n) => (n ? n.charAt(0) + n.slice(1).toLowerCase() : "");
