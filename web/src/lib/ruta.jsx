// Navegación mínima con la dirección del navegador (sin librerías).
import { useEffect, useState } from "react";

const EVENTO = "inv:ruta";

export function ir(destino, { reemplazar = false } = {}) {
  if (destino === location.pathname + location.search) return;
  history[reemplazar ? "replaceState" : "pushState"](null, "", destino);
  window.dispatchEvent(new Event(EVENTO));
  window.scrollTo(0, 0);
}

export function useRuta() {
  const leer = () => ({ camino: location.pathname, params: new URLSearchParams(location.search) });
  const [ruta, setRuta] = useState(leer);
  useEffect(() => {
    const cambiar = () => setRuta(leer());
    window.addEventListener("popstate", cambiar);
    window.addEventListener(EVENTO, cambiar);
    return () => {
      window.removeEventListener("popstate", cambiar);
      window.removeEventListener(EVENTO, cambiar);
    };
  }, []);
  return ruta;
}

/** Enlace que navega sin recargar (y permite abrir en pestaña nueva con Ctrl/clic central). */
export function Enlace({ a, children, className, ...resto }) {
  return (
    <a
      href={a}
      className={className}
      onClick={(e) => {
        if (e.ctrlKey || e.metaKey || e.shiftKey || e.button !== 0) return;
        e.preventDefault();
        ir(a);
      }}
      {...resto}
    >
      {children}
    </a>
  );
}
