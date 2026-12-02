import { useEffect } from "react";
import Icono from "./Icono";

export function Titulo({ antetitulo, children, acciones }) {
  return (
    <div className="mb-5 flex flex-wrap items-end justify-between gap-3">
      <div>
        {antetitulo && <div className="rotulo mb-1">{antetitulo}</div>}
        <h1 className="text-2xl font-semibold tracking-tight">{children}</h1>
      </div>
      {acciones && <div className="flex flex-wrap gap-2">{acciones}</div>}
    </div>
  );
}

export function Campo({ etiqueta, ayuda, error, children, className = "" }) {
  return (
    <label className={`block ${className}`}>
      <span className="mb-1 block text-sm font-medium text-zinc-700">{etiqueta}</span>
      {children}
      {error ? <span className="mt-1 block text-xs text-error">{error}</span>
             : ayuda ? <span className="mt-1 block text-xs text-suave">{ayuda}</span> : null}
    </label>
  );
}

export function Cargando({ texto = "Cargando…" }) {
  return (
    <div className="flex items-center gap-3 py-10 text-sm text-suave" role="status">
      <span className="size-4 animate-spin rounded-full border-2 border-zinc-300 border-t-zinc-700" />
      {texto}
    </div>
  );
}

export function Vacio({ icono = "caja", titulo, children }) {
  return (
    <div className="flex flex-col items-center px-6 py-14 text-center">
      <Icono nombre={icono} className="mb-3 size-8 text-zinc-300" />
      <div className="font-medium">{titulo}</div>
      {children && <div className="mt-1 max-w-sm text-sm text-suave">{children}</div>}
    </div>
  );
}

export function MensajeError({ children }) {
  if (!children) return null;
  return (
    <div className="flex items-start gap-2 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-sm text-error" role="alert">
      <Icono nombre="aviso" className="mt-0.5 size-4 shrink-0" />
      <span>{children}</span>
    </div>
  );
}

/** Cantidad disponible con color: verde si hay, ámbar si está en el mínimo o debajo, gris si no hay. */
export function Disponible({ n, minimo = 0 }) {
  const color = n <= 0 ? "bg-zinc-100 text-zinc-500" : n <= minimo ? "bg-amber-50 text-aviso" : "bg-green-50 text-ok";
  return <span className={`inline-flex min-w-9 justify-center rounded px-2 py-0.5 text-sm font-medium tabular-nums ${color}`}>{n}</span>;
}

export function Insignia({ children, tono = "gris" }) {
  const tonos = {
    gris: "bg-zinc-100 text-zinc-700",
    oscuro: "bg-zinc-800 text-white",
    contorno: "border border-zinc-300 text-zinc-700",
  };
  return <span className={`inline-flex items-center rounded px-1.5 py-0.5 text-xs font-medium ${tonos[tono]}`}>{children}</span>;
}

export function Ventana({ titulo, onCerrar, children, ancho = "max-w-2xl" }) {
  useEffect(() => {
    const tecla = (e) => e.key === "Escape" && onCerrar();
    window.addEventListener("keydown", tecla);
    return () => window.removeEventListener("keydown", tecla);
  }, [onCerrar]);
  return (
    <div className="fixed inset-0 z-40 flex items-start justify-center overflow-y-auto bg-zinc-900/40 p-4 sm:p-8"
         onMouseDown={(e) => e.target === e.currentTarget && onCerrar()}>
      <div className={`tarjeta w-full ${ancho} shadow-xl`} role="dialog" aria-modal="true" aria-label={titulo}>
        <div className="flex items-center justify-between border-b border-borde px-5 py-3.5">
          <h2 className="font-semibold">{titulo}</h2>
          <button className="btn-fantasma" onClick={onCerrar} aria-label="Cerrar"><Icono nombre="cerrar" /></button>
        </div>
        <div className="p-5">{children}</div>
      </div>
    </div>
  );
}
