import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { useSesion } from "../lib/sesion";
import { anios, nombreCalidad, rd } from "../lib/formato";
import { Campo, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// Etiqueta de la pieza para pegar en el tramo o en la caja. Qué datos salen lo decide el admin
// (Configuración → Plantillas → Etiqueta, empresas.plantilla_etiqueta); al imprimir se puede ajustar.

export const TAMANOS = {
  "50x25": { ancho: 50, alto: 25, nombre: "Pequeña · 50 × 25 mm" },
  "62x29": { ancho: 62, alto: 29, nombre: "Mediana · 62 × 29 mm (rollo de etiquetadora)" },
  "100x50": { ancho: 100, alto: 50, nombre: "Grande · 100 × 50 mm" },
};

export const PLANTILLA_ETIQUETA_BASE = {
  tamano: "62x29", empresa: true, referencia: true, nombre: true, marca: true, modelo: true, anio: true,
  calidad: true, ubicacion: true, codigo_alterno: false, precio: false, codigo_barras: true,
};

/** [clave, texto, campo del superusuario del que depende] */
export const OPCIONES_ETIQUETA = [
  ["empresa", "Nombre de la empresa"], ["referencia", "Referencia"], ["nombre", "Descripción"],
  ["marca", null, "marca"], ["modelo", null, "modelo"], ["anio", null, "anio"], ["calidad", null, "calidad"],
  ["ubicacion", null, "ubicacion"], ["codigo_alterno", null, "codigo_alterno"], ["precio", "Precio de venta"],
  ["codigo_barras", "Código de barras (referencia)"],
];

/** Plantilla de la empresa, sin lo que el superusuario apagó. */
export function plantillaEtiquetaDe(empresa, campo) {
  const p = { ...PLANTILLA_ETIQUETA_BASE, ...(empresa?.plantilla_etiqueta ?? {}) };
  for (const [k, , dep] of OPCIONES_ETIQUETA) if (dep && !campo(dep).activo) p[k] = false;
  return p;
}

// ── Code 128 (juego B): anchos de barra/espacio de cada símbolo ──
const C128 = ("212222 222122 222221 121223 121322 131222 122213 122312 132212 221213 221312 231212 112232 122132 122231 113222 " +
  "123122 123221 223211 221132 221231 213212 223112 312131 311222 321122 321221 312212 322112 322211 212123 212321 232121 " +
  "111323 131123 131321 112313 132113 132311 211313 231113 231311 112133 112331 132131 113123 113321 133121 313121 211331 " +
  "231131 213113 213311 213131 311123 311321 331121 312113 312311 332111 314111 221411 431111 111224 111422 121124 121421 " +
  "141122 141221 112214 112412 122114 122411 142112 142211 241211 221114 413111 241112 134111 111242 121142 121241 114212 " +
  "124112 124211 411212 421112 421211 212141 214121 412121 111143 111341 131141 114113 114311 411113 411311 113141 114131 " +
  "311141 411131 211412 211214 211232 2331112").split(" ");

/** Anchos (en módulos) del código de barras de un texto; null si tiene caracteres que no caben en el juego B. */
export function code128(texto) {
  const t = String(texto ?? "");
  if (!t || [...t].some((ch) => ch.charCodeAt(0) < 32 || ch.charCodeAt(0) > 126)) return null;
  const valores = [...t].map((ch) => ch.charCodeAt(0) - 32);
  const control = (104 + valores.reduce((s, v, i) => s + v * (i + 1), 0)) % 103;
  return [104, ...valores, control, 106].flatMap((v) => C128[v].split("").map(Number));
}

export function CodigoBarras({ texto, className = "" }) {
  const anchos = code128(texto);
  if (!anchos) return null;
  const total = anchos.reduce((s, n) => s + n, 0) + 20;          // + zona en blanco de 10 módulos a cada lado
  let x = 10;
  const barras = anchos.map((w, i) => { const r = i % 2 === 0 ? <rect key={i} x={x} y="0" width={w} height="40" /> : null; x += w; return r; });
  return <svg viewBox={`0 0 ${total} 40`} preserveAspectRatio="none" className={className} aria-label={`Código de barras ${texto}`}>{barras}</svg>;
}

/** Una etiqueta (medidas reales en milímetros). */
export function Etiqueta({ pieza: p, marca, modelo, plantilla: t, empresa, campo }) {
  const { ancho, alto } = TAMANOS[t.tamano] ?? TAMANOS["62x29"];
  const grande = ancho >= 100;
  const detalle = [t.marca && marca, t.modelo && modelo, t.anio && p.anio_desde && anios(p.anio_desde, p.anio_hasta)].filter(Boolean).join(" · ");
  return (
    <div className="etiqueta flex flex-col overflow-hidden bg-white text-black"
         style={{ width: `${ancho}mm`, height: `${alto}mm`, padding: grande ? "3mm" : "1.6mm", fontFamily: "Inter, Arial, sans-serif", lineHeight: 1.15 }}>
      <div className="flex items-start justify-between gap-1">
        <div className="min-w-0">
          {t.empresa && <div className="truncate font-semibold uppercase" style={{ fontSize: grande ? "8pt" : "5pt", letterSpacing: "0.04em", color: "#555" }}>{empresa?.nombre}</div>}
          {t.referencia && <div className="truncate font-mono font-bold" style={{ fontSize: grande ? "15pt" : ancho >= 62 ? "10pt" : "8.5pt" }}>{p.referencia}</div>}
        </div>
        {t.calidad && p.calidad && <span className="shrink-0 rounded-sm border border-black px-1 font-bold uppercase" style={{ fontSize: grande ? "8pt" : "5.5pt" }}>{nombreCalidad(p.calidad)}</span>}
      </div>
      {t.nombre && <div className="truncate font-semibold" style={{ fontSize: grande ? "11pt" : "7pt" }}>{p.nombre}</div>}
      {detalle && <div className="truncate" style={{ fontSize: grande ? "9pt" : "6pt" }}>{detalle}</div>}
      {(t.codigo_alterno && p.codigo_alterno) || (t.ubicacion && p.ubicacion) ? (
        <div className="flex justify-between gap-1" style={{ fontSize: grande ? "8.5pt" : "5.5pt" }}>
          <span className="truncate font-mono">{t.codigo_alterno && p.codigo_alterno ? `${campo("codigo_alterno").nombre}: ${p.codigo_alterno}` : ""}</span>
          {t.ubicacion && p.ubicacion && <span className="shrink-0 font-bold">{p.ubicacion}</span>}
        </div>
      ) : null}
      <div className="mt-auto flex items-end gap-1.5">
        {t.codigo_barras && <CodigoBarras texto={p.referencia} className="h-full min-h-0 flex-1" />}
        {t.precio && p.precio > 0 && <div className="shrink-0 font-bold tabular-nums" style={{ fontSize: grande ? "13pt" : "8pt" }}>{rd(p.precio)}</div>}
      </div>
    </div>
  );
}

/** Ventana desde la ficha: vista previa, ajustes de esta impresión y cantidad de copias. */
export function VentanaEtiqueta({ pieza, marca, modelo, onCerrar }) {
  const { empresa, campo } = useSesion();
  const [t, setT] = useState(() => plantillaEtiquetaDe(empresa, campo));
  const [copias, setCopias] = useState("1");
  const [imprimir, setImprimir] = useState(false);
  const n = Math.min(Math.max(parseInt(copias, 10) || 1, 1), 200);
  const tam = TAMANOS[t.tamano] ?? TAMANOS["62x29"];

  useEffect(() => {
    if (!imprimir) return;
    const listo = () => setImprimir(false);
    window.addEventListener("afterprint", listo);
    const h = setTimeout(() => window.print(), 50);
    return () => { clearTimeout(h); window.removeEventListener("afterprint", listo); };
  }, [imprimir]);

  return (
    <Ventana titulo="Imprimir etiqueta" onCerrar={onCerrar} ancho="max-w-3xl">
      <div className="grid gap-6 md:grid-cols-[1fr_15rem]">
        <div>
          <div className="rotulo mb-2">Vista previa (tamaño real)</div>
          <div className="grid min-h-40 place-items-center rounded-lg bg-[repeating-linear-gradient(45deg,#f4f4f5,#f4f4f5_8px,#fafafa_8px,#fafafa_16px)] p-6">
            <div className="shadow-lg ring-1 ring-zinc-300"><Etiqueta pieza={pieza} marca={marca} modelo={modelo} plantilla={t} empresa={empresa} campo={campo} /></div>
          </div>
          <p className="mt-2 text-xs text-suave">En la ventana de impresión elija la etiquetadora y el papel de {tam.ancho} × {tam.alto} mm, sin márgenes.</p>
        </div>
        <div className="space-y-3">
          <Campo etiqueta="Tamaño">
            <select className="campo" value={t.tamano} onChange={(e) => setT({ ...t, tamano: e.target.value })}>
              {Object.entries(TAMANOS).map(([k, x]) => <option key={k} value={k}>{x.nombre}</option>)}
            </select>
          </Campo>
          <div>
            <div className="rotulo mb-1">Qué sale</div>
            {OPCIONES_ETIQUETA.filter(([, , dep]) => !dep || campo(dep).activo).map(([k, texto, dep]) => (
              <label key={k} className="flex items-center gap-2 py-0.5 text-sm">
                <input type="checkbox" className="size-4 accent-zinc-900" checked={!!t[k]} onChange={(e) => setT({ ...t, [k]: e.target.checked })} />
                {texto ?? campo(dep).nombre}
              </label>
            ))}
          </div>
          <Campo etiqueta="Copias"><input className="campo tabular-nums" value={copias} onChange={(e) => setCopias(e.target.value)} inputMode="numeric" /></Campo>
          <button className="btn-primario w-full" onClick={() => setImprimir(true)}><Icono nombre="imprimir" />Imprimir {n} etiqueta{n === 1 ? "" : "s"}</button>
          <p className="text-xs text-suave">Estos ajustes son solo para esta impresión. La plantilla fija la cambia el administrador.</p>
        </div>
      </div>
      {imprimir && createPortal(
        <div className="etiquetas-impresion">
          <style>{`@media print { @page { size: ${tam.ancho}mm ${tam.alto}mm; margin: 0; } #root { display: none !important; }
            .etiquetas-impresion { display: block !important; } .etiquetas-impresion .etiqueta { page-break-after: always; break-after: page; } }
            @media screen { .etiquetas-impresion { display: none; } }`}</style>
          {Array.from({ length: n }, (_, i) => <Etiqueta key={i} pieza={pieza} marca={marca} modelo={modelo} plantilla={t} empresa={empresa} campo={campo} />)}
        </div>, document.body)}
    </Ventana>
  );
}
