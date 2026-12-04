// Conduce impreso según la PLANTILLA de la empresa (empresas.plantilla_conduce): cada empresa
// decide qué columnas y qué datos salen. Se usa al imprimir y en la vista previa de Configuración.
import { anios, fecha, filasTotales, nombreCalidad, numeroDoc, rd, totalesVenta } from "../lib/formato";
import { OPCIONES_BASE } from "../lib/sesion";

export const PLANTILLA_BASE = {
  codigo_alterno: false, marca: true, modelo: true, anio: true, calidad: true, ubicacion: true,
  precios: false, casilla_encontrada: true, notas: true, registro: true, buscado_por: true,
  recibido_por: false, ordenar_por_ubicacion: true,
};

/** Opciones que ve el admin: [clave, texto, campo del superusuario del que depende (o null)]. */
export const OPCIONES_PLANTILLA = {
  columnas: [
    ["codigo_alterno", null, "codigo_alterno"],
    ["marca", null, "marca"],
    ["modelo", null, "modelo"],
    ["anio", null, "anio"],
    ["calidad", null, "calidad"],
    ["ubicacion", null, "ubicacion"],
    ["precios", "Precio, importe y total", null],
    ["casilla_encontrada", "Casilla «Encontrada» para marcar al buscar", null],
  ],
  datos: [
    ["notas", "Notas del conduce", null],
    ["registro", "Quién registró el conduce", null],
    ["ordenar_por_ubicacion", "Ordenar por ubicación (para recorrer el almacén una sola vez)", "ubicacion"],
    ["buscado_por", "Línea «Buscado por» y hora", null],
    ["recibido_por", "Recuadro «Recibido por» con firma", null],
  ],
};

export function plantillaDe(empresa, campo) {
  const p = { ...PLANTILLA_BASE, ...(empresa?.plantilla_conduce ?? {}) };
  // Lo que el superusuario apagó para esta empresa no sale aunque la plantilla lo tenga marcado.
  for (const k of ["codigo_alterno", "marca", "modelo", "anio", "calidad", "ubicacion"]) if (!campo(k).activo) p[k] = false;
  if (!p.ubicacion) p.ordenar_por_ubicacion = false;
  return p;
}

/**
 * c: { numero, creado_en, cliente_nombre, creado_nombre, notas, subtotal, total, descuento }
 * lineas: [{ referencia, nombre, codigo_alterno, marca, modelo, anio_desde, anio_hasta, calidad, ubicacion, cantidad, precio }]
 */
export default function DocumentoConduce({ c, cliente, lineas, empresa, plantilla: p, campo, articulo }) {
  const filas = p.ordenar_por_ubicacion
    ? [...lineas].sort((a, b) => (a.ubicacion ?? "~").localeCompare(b.ubicacion ?? "~", "es", { numeric: true }))
    : lineas;
  const cols = [
    p.ubicacion && ["ubicacion", campo("ubicacion").nombre, (l) => <b className="text-[13px]">{l.ubicacion ?? "—"}</b>],
    ["referencia", "Referencia", (l) => <span className="font-mono">{l.referencia}</span>],
    p.codigo_alterno && ["alterno", campo("codigo_alterno").nombre, (l) => <span className="font-mono">{l.codigo_alterno ?? ""}</span>],
    ["descripcion", "Descripción", (l) => l.nombre],
    p.marca && ["marca", campo("marca").nombre, (l) => l.marca ?? ""],
    p.modelo && ["modelo", campo("modelo").nombre, (l) => l.modelo ?? ""],
    p.anio && ["anio", campo("anio").nombre, (l) => (l.anio_desde ? anios(l.anio_desde, l.anio_hasta) : "")],
    p.calidad && ["calidad", campo("calidad").nombre, (l) => (l.calidad ? nombreCalidad(l.calidad) : "")],
    ["cantidad", "Cant.", (l) => <b className="text-[13px]">{l.cantidad}</b>, true],
    p.precios && ["precio", "Precio", (l) => rd(l.precio), true],
    p.precios && ["importe", "Importe", (l) => rd(l.cantidad * l.precio), true],
    p.casilla_encontrada && ["ok", "Encontrada", () => "☐", "centro"],
  ].filter(Boolean);

  return (
    <div className="text-[11.5px] leading-snug text-black">
      <div className="mb-3 flex items-start justify-between gap-4 border-b-2 border-black pb-2">
        <div className="flex items-start gap-3">
          {empresa?.logo_path && <img src={empresa.logo_path} alt="" className="h-12 w-auto" />}
          <div>
            <div className="text-[15px] font-bold">{empresa?.nombre}</div>
            <div>{[empresa?.telefono && `Tel.: ${empresa.telefono}`, empresa?.direccion].filter(Boolean).join(" · ")}</div>
          </div>
        </div>
        <div className="text-right">
          <div className="text-[15px] font-bold">CONDUCE {c.numero == null ? "(vista previa)" : numeroDoc("C", c.numero)}</div>
          <div>{fecha(c.creado_en)}</div>
        </div>
      </div>
      <div className="mb-3 flex flex-wrap gap-x-6 gap-y-0.5">
        <span>Cliente: <b>{c.cliente_nombre}</b>{cliente?.telefono ? ` · Tel.: ${cliente.telefono}` : ""}</span>
        {p.registro && <span>Registró: {c.creado_nombre}</span>}
        {p.notas && c.notas && <span>Nota: {c.notas}</span>}
      </div>
      <table className="w-full border-collapse">
        <thead>
          <tr className="border-b border-black text-left">
            {cols.map(([k, t, , der]) => <th key={k} className={`py-1 pr-2 ${der === true ? "text-right" : der === "centro" ? "text-center" : ""}`}>{t}</th>)}
          </tr>
        </thead>
        <tbody>
          {filas.map((l, i) => (
            <tr key={i} className="border-b border-zinc-400 align-top">
              {cols.map(([k, , celda, der]) => <td key={k} className={`py-1.5 pr-2 ${der === true ? "text-right tabular-nums" : der === "centro" ? "text-center" : ""}`}>{celda(l)}</td>)}
            </tr>
          ))}
        </tbody>
      </table>
      {p.precios && (
        <div className="mt-2 ml-auto w-60 space-y-0.5">
          {filasTotales(totalesVenta(c.subtotal, c.descuento, { ...OPCIONES_BASE, ...(empresa?.opciones ?? {}) }, cliente), c.descuento).map((x) => (
            <div key={x.texto} className={`flex justify-between ${x.fuerte ? "border-t border-black font-bold" : x.nota ? "text-[10px]" : ""}`}>
              <span>{x.texto}</span><span className="tabular-nums">{x.valor < 0 ? `− ${rd(-x.valor)}` : rd(x.valor)}</span>
            </div>
          ))}
        </div>
      )}
      <div className="mt-2 text-[10px]">{lineas.length} {articulo.plural.toLowerCase()} · {lineas.reduce((s, l) => s + Number(l.cantidad), 0)} unidades</div>
      {p.buscado_por && <div className="mt-6 flex gap-10"><div>Buscado por: ______________________</div><div>Hora: __________</div></div>}
      {p.recibido_por && (
        <div className="mt-6 grid grid-cols-2 gap-8 rounded border border-zinc-500 p-3">
          <div className="space-y-4"><div>Recibido por: ______________________</div><div>Cédula: ________________</div></div>
          <div className="flex items-end"><div className="w-full border-t border-zinc-500 pt-1 text-center">Firma</div></div>
        </div>
      )}
    </div>
  );
}
