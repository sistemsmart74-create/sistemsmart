import { useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { refrescarCatalogo } from "../lib/catalogo";
import { anios } from "../lib/formato";
import { EnPagina, MensajeError, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { leerInventario } from "./excelInventario";
import { celdasDeExcel, descargarPlantilla } from "./exportarInventario";

// Importar el catálogo desde Excel: elegir archivo → vista previa con avisos → importar (todo o nada).
export default function Importar({ onCerrar, onListo, enPagina = false }) {
  const Marco = enPagina ? EnPagina : Ventana;
  const { articulo, perfil, empresa } = useSesion();
  const [cargarCantidades, setCargarCantidades] = useState(true);
  // "Precio 1" del archivo: normalmente es el PRECIO DE COMPRA; el sistema calcula el de venta con el margen.
  const [tipoPrecio, setTipoPrecio] = useState("compra");
  const [margen, setMargen] = useState("");
  const sobrePrecio = empresa?.margen_modo === "precio";
  const venta = (costo, m) => {
    if (!(costo > 0) || m === "" || m == null || isNaN(Number(m))) return null;
    m = Number(m);
    if (sobrePrecio && m >= 100) return null;
    return Math.round((sobrePrecio ? costo / (1 - m / 100) : costo * (1 + m / 100)) * 100) / 100;
  };
  const [archivo, setArchivo] = useState(null);
  const [lectura, setLectura] = useState(null);
  const [estado, setEstado] = useState("elegir");   // elegir | leyendo | vista | importando | listo
  const [resultado, setResultado] = useState(null);
  const [error, setError] = useState("");

  async function elegir(e) {
    const f = e.target.files?.[0];
    if (!f) return;
    setArchivo(f); setError(""); setEstado("leyendo");
    try {
      const r = leerInventario(await celdasDeExcel(await f.arrayBuffer()));
      if (r.errores.length) { setError(r.errores.join(" ")); setEstado("elegir"); return; }
      setLectura(r); setEstado("vista");
      setTipoPrecio(r.resumen?.traeCosto ? "venta" : "compra");
    } catch (err) {
      setError(`No se pudo leer el archivo: ${err.message}`); setEstado("elegir");
    }
  }

  async function importar() {
    setEstado("importando"); setError("");
    try {
      const cargar = perfil.es_admin && lectura.traeCantidades && cargarCantidades;
      const deCompra = cargar && tipoPrecio === "compra";
      if (deCompra && margen !== "" && (isNaN(Number(margen)) || Number(margen) < 0)) {
        throw new Error("El margen debe ser un número de 0 en adelante.");
      }
      if (deCompra && sobrePrecio && Number(margen) >= 100) throw new Error("Con margen sobre el precio, el margen debe ser menor que 100.");
      // Precio del archivo = costo; el precio de venta lo calcula la base con el margen.
      const filas = deCompra
        ? lectura.filas.map((f) => ({ ...f, costo: f.costo ?? f.precio, precio: null, margen: f.margen ?? (margen === "" ? null : Number(margen)) }))
        : lectura.filas;
      setResultado({ ...(await q(db.rpc("piezas_importar", { p_filas: filas, p_cargar_existencia: cargar }))), cargar });
      refrescarCatalogo();
      setEstado("listo");
      onListo?.();
    } catch (err) {
      setError(err.message); setEstado("vista");
    }
  }

  return (
    <Marco titulo={`Importar ${articulo.plural.toLowerCase()} desde Excel`} onCerrar={onCerrar} ancho="max-w-4xl">
      {(estado === "elegir" || estado === "leyendo") && (
        <div className="space-y-4">
          <p className="text-sm text-zinc-700">
            Use el mismo formato del inventario exportado: <b>Referencia · Alterno · Nombre · Marca · Modelo · Año · Ubic.</b>
            {" "}Si la referencia ya existe se actualizan sus datos; una celda vacía no borra lo que había.
            Si trae <b>Exist.</b> y <b>Precio 1</b>, el administrador puede cargarlos también: el precio del archivo se toma como
            <b> precio de compra</b> y, con el margen que usted ponga, el sistema calcula el precio de venta.{" "}
            <button type="button" className="font-medium underline underline-offset-2" onClick={() => descargarPlantilla()}>Descargar plantilla</button>
          </p>
          <label className="flex cursor-pointer flex-col items-center gap-2 rounded-lg border-2 border-dashed border-zinc-300 px-6 py-10 text-center hover:border-zinc-400 hover:bg-zinc-50">
            <Icono nombre="lista" className="size-7 text-zinc-400" />
            <span className="font-medium">{estado === "leyendo" ? `Leyendo ${archivo?.name}…` : "Elegir archivo de Excel (.xlsx)"}</span>
            <input type="file" accept=".xlsx" className="sr-only" onChange={elegir} disabled={estado === "leyendo"} />
          </label>
          <MensajeError>{error}</MensajeError>
        </div>
      )}

      {(estado === "vista" || estado === "importando") && lectura && (
        <div className="space-y-4">
          <div className="flex flex-wrap items-baseline justify-between gap-2">
            <div><span className="text-2xl font-semibold tabular-nums">{lectura.filas.length.toLocaleString("es-DO")}</span> <span className="text-suave">filas leídas de {archivo?.name}</span></div>
            <button className="btn-fantasma" onClick={() => { setLectura(null); setEstado("elegir"); }} disabled={estado === "importando"}>Elegir otro archivo</button>
          </div>
          {lectura.traeCantidades && (
            <label className={`flex items-start gap-3 rounded-md border px-3 py-3 text-sm ${perfil.es_admin ? "cursor-pointer border-zinc-300" : "border-borde opacity-60"}`}>
              <input type="checkbox" className="mt-0.5 size-4 accent-zinc-900" checked={perfil.es_admin && cargarCantidades}
                     onChange={(e) => setCargarCantidades(e.target.checked)} disabled={!perfil.es_admin} />
              <span>
                <b>Cargar también la existencia y los precios del archivo</b>
                <span className="block text-suave">
                  {lectura.resumen.existencia.toLocaleString("es-DO")} unidades en {lectura.resumen.conExistencia.toLocaleString("es-DO")} artículos
                  {" · "}{lectura.resumen.conPrecio.toLocaleString("es-DO")} con precio. La cantidad queda en los movimientos como «Carga inicial».
                  {!perfil.es_admin && " Solo el administrador puede hacerlo."}
                </span>
              </span>
            </label>
          )}
          {perfil.es_admin && cargarCantidades && lectura.resumen.conPrecio > 0 && (
            <div className="space-y-3 rounded-md border border-zinc-300 px-3 py-3 text-sm">
              <div className="flex flex-wrap items-center gap-x-5 gap-y-2">
                <span className="font-medium">El precio del archivo es:</span>
                <label className="inline-flex cursor-pointer items-center gap-2">
                  <input type="radio" name="tipoPrecio" className="accent-zinc-900" checked={tipoPrecio === "compra"} onChange={() => setTipoPrecio("compra")} />
                  Precio de compra (costo)
                </label>
                <label className="inline-flex cursor-pointer items-center gap-2">
                  <input type="radio" name="tipoPrecio" className="accent-zinc-900" checked={tipoPrecio === "venta"} onChange={() => setTipoPrecio("venta")} />
                  Precio de venta
                </label>
              </div>
              {tipoPrecio === "compra" ? (
                <div className="flex flex-wrap items-center gap-3">
                  <label className="inline-flex items-center gap-2">
                    <span className="font-medium">Margen para las filas sin margen propio</span>
                    <input className="campo w-24 text-right tabular-nums" value={margen} onChange={(e) => setMargen(e.target.value)} inputMode="decimal" placeholder="30" autoFocus />
                    <span>%</span>
                  </label>
                  <span className="text-suave">
                    Precio de venta = costo {sobrePrecio ? "÷ (1 − margen)" : "× (1 + margen)"}.
                    {venta(1000, margen) != null && ` Ej.: costo RD$ 1,000 → venta RD$ ${venta(1000, margen).toLocaleString("es-DO", { minimumFractionDigits: 2 })}.`}
                    {" "}Cada pieza guarda su margen: lo ideal es traer la columna «Margen» en el archivo. Si lo deja vacío, las piezas sin margen quedan con su costo y sin precio de venta hasta ponérselo.
                  </span>
                </div>
              ) : (
                <p className="text-suave">Se carga como precio de venta.{lectura.resumen.traeCosto ? " El costo sale de la columna Costo y el margen se calcula solo." : " Sin costo, el margen se pone después (ficha u orden de compra)."}</p>
              )}
            </div>
          )}
          {lectura.avisos.map((a, i) => <Aviso key={i} {...a} />)}
          <div className="overflow-x-auto rounded-md border border-borde">
            <table className="w-full text-sm">
              <thead><tr className="bg-zinc-50 text-left">{["Fila", "Referencia", "Alterno", "Nombre", "Marca", "Modelo", "Años", "Ubic.", ...(lectura.traeCantidades ? ["Exist.", ...(tipoPrecio === "compra" && cargarCantidades ? ["Costo", "Venta"] : ["Precio"])] : [])].map((t) => <th key={t} className="rotulo px-3 py-2">{t}</th>)}</tr></thead>
              <tbody>
                {lectura.filas.slice(0, 8).map((r) => (
                  <tr key={r.fila} className="border-t border-borde">
                    <td className="px-3 py-1.5 text-suave tabular-nums">{r.fila}</td>
                    <td className="px-3 py-1.5 font-mono">{r.referencia}</td>
                    <td className="px-3 py-1.5 font-mono text-suave">{r.alterno ?? ""}</td>
                    <td className="px-3 py-1.5">{r.nombre}</td>
                    <td className="px-3 py-1.5">{r.marca ?? ""}</td>
                    <td className="px-3 py-1.5">{r.modelo ?? ""}</td>
                    <td className="px-3 py-1.5 tabular-nums">{r.anio_desde ? anios(r.anio_desde, r.anio_hasta) : ""}</td>
                    <td className="px-3 py-1.5">{r.ubicacion ?? ""}</td>
                    {lectura.traeCantidades && <td className="px-3 py-1.5 text-right tabular-nums">{r.existencia ?? ""}</td>}
                    {lectura.traeCantidades && <td className="px-3 py-1.5 text-right tabular-nums">{r.precio != null ? r.precio.toLocaleString("es-DO", { minimumFractionDigits: 2 }) : ""}</td>}
                    {lectura.traeCantidades && tipoPrecio === "compra" && cargarCantidades && (
                      <td className="px-3 py-1.5 text-right font-medium tabular-nums">
                        {venta(r.costo ?? r.precio, r.margen ?? margen)?.toLocaleString("es-DO", { minimumFractionDigits: 2 }) ?? <span className="font-normal text-suave">—</span>}
                      </td>
                    )}
                  </tr>
                ))}
              </tbody>
            </table>
            {lectura.filas.length > 8 && <div className="border-t border-borde px-3 py-2 text-xs text-suave">… y {(lectura.filas.length - 8).toLocaleString("es-DO")} filas más</div>}
          </div>
          <MensajeError>{error}</MensajeError>
          <div className="flex justify-end gap-2">
            <button className="btn-secundario" onClick={onCerrar} disabled={estado === "importando"}>Cancelar</button>
            <button className="btn-primario" onClick={importar} disabled={estado === "importando"}>
              {estado === "importando" ? "Importando…" : `Importar ${lectura.filas.length.toLocaleString("es-DO")} filas`}
            </button>
          </div>
        </div>
      )}

      {estado === "listo" && resultado && (
        <div className="space-y-4">
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            {[["Nuevas", resultado.nuevas], ["Actualizadas", resultado.actualizadas], ["Sin cambios", resultado.sin_cambios],
              ["Marcas y modelos nuevos", resultado.marcas_nuevas + resultado.modelos_nuevos],
              ...(resultado.cargar ? [["Existencias cargadas", resultado.existencias], ["Precios de venta", resultado.precios], ["Costos y márgenes", resultado.costos ?? 0]] : [])].map(([t, n]) => (
              <div key={t} className="rounded-md bg-zinc-50 px-4 py-3">
                <div className="text-2xl font-semibold tabular-nums">{Number(n).toLocaleString("es-DO")}</div>
                <div className="text-xs text-suave">{t}</div>
              </div>
            ))}
          </div>
          <p className="text-sm text-suave">{resultado.cargar
            ? "Listo. La existencia quedó en los movimientos como «Carga inicial» y el precio como precio de venta. El costo y el margen se pueden poner en la ficha de cada artículo."
            : "Listo. Los artículos nuevos quedan con existencia 0 y sin precio hasta registrar su entrada con costo y margen."}</p>
          <div className="flex justify-end"><button className="btn-primario" onClick={onCerrar}>Cerrar</button></div>
        </div>
      )}
    </Marco>
  );
}

function Aviso({ tipo, texto, detalle }) {
  const [ver, setVer] = useState(false);
  return (
    <div className={`rounded-md border px-3 py-2 text-sm ${tipo === "aviso" ? "border-amber-200 bg-amber-50" : "border-borde bg-zinc-50"}`}>
      <div className="flex items-start justify-between gap-3">
        <span className="flex items-start gap-2">
          <Icono nombre={tipo === "aviso" ? "aviso" : "lista"} className={`mt-0.5 size-4 shrink-0 ${tipo === "aviso" ? "text-aviso" : "text-suave"}`} />
          {texto}
        </span>
        {detalle?.length > 0 && <button className="shrink-0 text-xs font-medium underline underline-offset-2" onClick={() => setVer(!ver)}>{ver ? "Ocultar" : "Ver cuáles"}</button>}
      </div>
      {ver && <ul className="mt-2 max-h-48 overflow-y-auto pl-6 font-mono text-xs leading-5 text-zinc-700">{detalle.map((d, i) => <li key={i}>{d}</li>)}</ul>}
    </div>
  );
}
