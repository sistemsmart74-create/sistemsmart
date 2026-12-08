import { useEffect, useState } from "react";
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
    ok: "bg-green-50 text-ok",
    aviso: "bg-amber-50 text-aviso",
    error: "bg-red-50 text-error",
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

/** Una página que antes era ventana (agregar, importar): mismo contenido, en una tarjeta. */
export function EnPagina({ titulo, children, ancho = "max-w-3xl" }) {
  return (
    <div className={`mx-auto ${ancho}`}>
      <h1 className="mb-4 text-2xl font-semibold tracking-tight">{titulo}</h1>
      <section className="tarjeta p-5">{children}</section>
    </div>
  );
}

/** Botones redondos para filtrar una lista (uno activo). opciones: [[valor, texto], …] */
export function Pildoras({ opciones, valor, onCambiar }) {
  return (
    <div className="mb-4 flex flex-wrap gap-1.5">
      {opciones.map(([v, t]) => (
        <button key={v} onClick={() => onCambiar(v)}
          className={`rounded-full px-3 py-1 text-sm ${valor === v ? "bg-zinc-900 text-white" : "bg-superficie text-zinc-700 ring-1 ring-borde hover:bg-zinc-50"}`}>{t}</button>
      ))}
    </div>
  );
}

/** Cifra grande con su nombre (resúmenes y reportes). */
export function Metrica({ titulo, valor, detalle, tono = "", children }) {
  return (
    <div className="tarjeta p-4">
      <div className="rotulo">{titulo}</div>
      <div className={`mt-1 text-2xl font-semibold tabular-nums ${tono}`}>{valor}</div>
      {detalle && <div className="mt-0.5 text-xs text-suave">{detalle}</div>}
      {children}
    </div>
  );
}

/** Aviso en un recuadro: tono "ok" (verde), "aviso" (ámbar), "error" (rojo) o "info" (gris). */
export function Aviso({ tono = "info", icono, titulo, children, acciones }) {
  const tonos = {
    ok: "border-green-200 bg-green-50 text-green-900",
    aviso: "border-amber-200 bg-amber-50 text-amber-900",
    error: "border-red-200 bg-red-50 text-red-900",
    info: "border-borde bg-zinc-50 text-tinta",
  };
  return (
    <div className={`mb-4 flex flex-wrap items-start gap-3 rounded-md border px-4 py-3 text-sm ${tonos[tono]}`} role={tono === "error" ? "alert" : "status"}>
      <Icono nombre={icono ?? (tono === "ok" ? "ok" : "aviso")} className="mt-0.5 size-4 shrink-0" />
      <div className="min-w-0 flex-1">
        {titulo && <div className="font-semibold">{titulo}</div>}
        {children}
      </div>
      {acciones && <div className="flex flex-wrap gap-2">{acciones}</div>}
    </div>
  );
}

/** Estado de pago de una factura (vista_facturas.estado_pago). */
export const ESTADOS_PAGO = {
  pagada: { texto: "Pagada", clase: "bg-green-50 text-ok" },
  pendiente: { texto: "Pendiente", clase: "bg-amber-50 text-aviso" },
  vencida: { texto: "Vencida", clase: "bg-red-50 text-error" },
  anulada: { texto: "Anulada", clase: "bg-zinc-100 text-zinc-500 line-through" },
};
export function EstadoPago({ estado, dias }) {
  const e = ESTADOS_PAGO[estado];
  return <span className={`whitespace-nowrap rounded px-2 py-0.5 text-xs font-medium ${e?.clase}`}>{e?.texto ?? estado}{estado === "vencida" && dias ? ` · ${dias} d` : ""}</span>;
}

/** Elegir un archivo: botón «Elegir archivo» o arrastrarlo al recuadro. Muestra el nombre del elegido. */
export function ElegirArchivo({ archivo, onElegir, accept = ".xlsx", texto = "Elija el Excel o arrástrelo aquí", disabled = false }) {
  const [encima, setEncima] = useState(false);
  const soltar = (e) => {
    e.preventDefault(); setEncima(false);
    const a = e.dataTransfer.files?.[0];
    if (a && !disabled) onElegir(a);
  };
  return (
    <label onDragOver={(e) => { e.preventDefault(); setEncima(true); }} onDragLeave={() => setEncima(false)} onDrop={soltar}
      className={`flex cursor-pointer flex-wrap items-center gap-3 rounded-md border border-dashed px-3 py-3 text-sm ${encima ? "border-zinc-900 bg-zinc-50" : "border-zinc-300"} ${disabled ? "pointer-events-none opacity-50" : ""}`}>
      <span className="btn-secundario py-1.5"><Icono nombre="subir" />Elegir archivo</span>
      <span className={`min-w-0 flex-1 truncate ${archivo ? "font-medium" : "text-suave"}`}>{archivo ? archivo.name : texto}</span>
      <input type="file" accept={accept} className="sr-only" disabled={disabled}
        onChange={(e) => { const a = e.target.files?.[0]; e.target.value = ""; if (a) onElegir(a); }} />
    </label>
  );
}
