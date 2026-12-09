import { useState } from "react";
import { db, q } from "../lib/conexion";
import { Aviso, Campo, ElegirArchivo, MensajeError, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// SUPERUSUARIO: carga los datos del sistema anterior (Expherto) a una empresa y la reinicia.
// El archivo lo hace scripts/expherto_exportar.ps1 (backup/migracion/expherto.json, fuera del repo).
// Se carga por partes y en tandas (migrar_vendedores → _proveedores → _clientes → _piezas, 0031);
// volver a cargar no duplica: enlaza por el código de Expherto (codigo_origen).

// [parte, texto, tanda, de dónde salen las filas (si no es datos[parte]), marcada al abrir]
const PARTES = [
  ["marcas", "Marcas con su abreviatura (HD = HONDA, TY = TOYOTA)", 100],
  ["vendedores", "Vendedores", 100],
  ["proveedores", "Proveedores", 300],
  ["clientes", "Clientes (descuento, crédito y vendedor)", 300],
  ["piezas", "Piezas (precio, costo, existencia y ubicación por almacén)", 250],
  ["codigos", "Solo los códigos alterno y corto de las piezas ya cargadas (no toca existencia ni precio)", 1000,
   (d) => (d.piezas ?? []).map((p) => ({ codigo: p.codigo, codigo_alterno: p.codigo_alterno, codigo_corto: p.codigo_corto })), false],
  ["historial", "Historial (tarjetero): ventas, compras, transferencias y demás movimientos; reemplaza el que ya esté", 3000],
];
const filasDe = (d, [k, , , de]) => (de ? de(d) : d[k] ?? []);

export default function Migracion({ empresa }) {
  const [archivo, setArchivo] = useState(null);
  const [datos, setDatos] = useState(null);
  const [error, setError] = useState("");
  const [elegidas, setElegidas] = useState(() => Object.fromEntries(PARTES.map(([k, , , , marcada = true]) => [k, marcada])));
  const [avance, setAvance] = useState(null);      // {parte, hecho, total}
  const [resultado, setResultado] = useState(null);  // {parte: {nuevos, actualizados, existencias}, avisos: []}
  const [reiniciar, setReiniciar] = useState(false);

  async function elegir(a) {
    setError(""); setArchivo(a); setDatos(null); setResultado(null);
    try {
      const d = JSON.parse(await a.text());
      if (!Array.isArray(d.piezas) || !Array.isArray(d.clientes)) throw new Error("El archivo no es una exportación de Expherto (expherto.json)");
      setDatos(d);
    } catch (e) { setError(e.message); }
  }

  async function cargar() {
    if (!confirm(`¿Cargar los datos de Expherto en ${empresa.nombre}? Lo que ya se cargó antes se actualiza; la existencia de cada almacén queda como en el archivo.`)) return;
    setError(""); setResultado(null);
    const res = { avisos: [] };
    try {
      for (const parte of PARTES) {
        const [k, , tanda] = parte;
        if (!elegidas[k]) continue;
        const filas = filasDe(datos, parte);
        res[k] = { nuevos: 0, actualizados: 0, existencias: 0 };
        for (let i = 0; i < filas.length; i += tanda) {
          setAvance({ parte: k, hecho: i, total: filas.length });
          const r = await q(db.rpc(`migrar_${k}`, { p_empresa: empresa.id, p_filas: filas.slice(i, i + tanda),
                                                         ...(k === "historial" ? { p_borrar: i === 0 } : {}) }));
          res[k].nuevos += r.nuevos; res[k].actualizados += r.actualizados; res[k].existencias += r.existencias ?? 0;
          res.avisos.push(...r.avisos);
        }
      }
    } catch (e) { setError(`${e.message} (lo anterior a esta tanda ya quedó cargado; puede volver a cargar sin duplicar)`); }
    finally { setAvance(null); setResultado(res); }
  }

  const n = (parte) => (datos ? filasDe(datos, parte).length : 0).toLocaleString("es-DO");
  const unidades = (alm) => (datos?.piezas ?? []).reduce((s, p) => s + Math.max(0, Number(p.almacenes?.find((a) => a.almacen === alm)?.existencia ?? 0)), 0);
  const almacenes = [...new Set((datos?.piezas ?? []).flatMap((p) => (p.almacenes ?? []).map((a) => a.almacen)))];

  return (
    <section className="tarjeta p-5">
      <h2 className="font-semibold">Datos del sistema anterior (Expherto) · {empresa.nombre}</h2>
      <p className="mb-4 text-sm text-suave">
        Cargue el archivo <span className="font-mono">expherto.json</span> (lo genera <span className="font-mono">scripts/expherto_exportar.ps1</span> desde el respaldo).
        Volver a cargar no duplica: cada pieza, cliente y proveedor queda enlazado con su código de Expherto.
      </p>
      <ElegirArchivo archivo={archivo} onElegir={elegir} accept=".json" texto="Elija expherto.json o arrástrelo aquí" disabled={!!avance} />
      <div className="mt-3"><MensajeError>{error}</MensajeError></div>

      {datos && (
        <div className="mt-4 space-y-4">
          <div className="text-sm text-suave">Exportado el {String(datos.fecha ?? "").replace("T", " ")}</div>
          <div className="divide-y divide-borde rounded-md border border-borde">
            {PARTES.map((parte) => { const [k, t] = parte; return (
              <label key={k} className="flex items-center gap-3 px-3 py-2 text-sm">
                <input type="checkbox" className="size-4 accent-zinc-900" checked={elegidas[k]} disabled={!!avance}
                       onChange={(e) => setElegidas((x) => ({ ...x, [k]: e.target.checked }))} />
                <span className="flex-1">{t}</span>
                <span className="tabular-nums text-suave">{n(parte)}</span>
              </label>
            ); })}
          </div>
          {almacenes.length > 0 && (
            <p className="text-sm">Existencia en el archivo: {almacenes.map((a) => <span key={a} className="mr-3"><b>{a}</b> {unidades(a).toLocaleString("es-DO")} unidades</span>)}</p>
          )}
          {datos.avisos?.length > 0 && (
            <Aviso tono="aviso" titulo="Datos raros encontrados en Expherto">
              <ul className="list-disc pl-5">{datos.avisos.map((a, i) => <li key={i}>{a}</li>)}</ul>
            </Aviso>
          )}
          <div className="flex flex-wrap items-center justify-end gap-3">
            {avance && <span className="text-sm text-suave">Cargando {avance.parte}: {avance.hecho.toLocaleString("es-DO")} de {avance.total.toLocaleString("es-DO")}…</span>}
            <button className="btn-primario" onClick={cargar} disabled={!!avance || !Object.values(elegidas).some(Boolean)}><Icono nombre="subir" />Cargar en {empresa.nombre}</button>
          </div>
        </div>
      )}

      {resultado && (
        <div className="mt-4 space-y-3">
          <Aviso tono={error ? "aviso" : "ok"} titulo={error ? "Carga incompleta" : "Carga terminada"}>
            <ul>
              {PARTES.filter(([k]) => resultado[k]).map(([k, t]) => (
                <li key={k}>{t}: {resultado[k].nuevos} nuevos, {resultado[k].actualizados} actualizados{k === "piezas" ? `, ${resultado[k].existencias} existencias cambiadas` : ""}</li>
              ))}
            </ul>
          </Aviso>
          {resultado.avisos.length > 0 && (
            <details className="rounded-md border border-borde p-3 text-sm">
              <summary className="cursor-pointer font-medium">{resultado.avisos.length} aviso(s) de la carga</summary>
              <ul className="mt-2 max-h-80 list-disc overflow-auto pl-5 text-suave">{resultado.avisos.map((a, i) => <li key={i}>{a}</li>)}</ul>
            </details>
          )}
        </div>
      )}

      <div className="mt-6 flex flex-wrap items-center justify-between gap-3 border-t border-borde pt-4">
        <p className="text-sm text-suave">Reiniciar borra todos los datos de la empresa (piezas, clientes, documentos, kardex, contabilidad). Quedan los usuarios, los almacenes, el catálogo de cuentas y la configuración fiscal.</p>
        <button className="btn-secundario text-error" onClick={() => setReiniciar(true)} disabled={!!avance}>Reiniciar empresa</button>
      </div>
      {reiniciar && <Reiniciar empresa={empresa} onCerrar={() => setReiniciar(false)} />}
    </section>
  );
}

function Reiniciar({ empresa, onCerrar }) {
  const [texto, setTexto] = useState("");
  const [error, setError] = useState("");
  const [trabajando, setTrabajando] = useState(false);
  const [hecho, setHecho] = useState(null);
  async function hacer() {
    setError(""); setTrabajando(true);
    try { setHecho(await q(db.rpc("plataforma_reiniciar", { p_empresa: empresa.id, p_confirmar: texto.trim() }))); }
    catch (e) { setError(e.message); }
    finally { setTrabajando(false); }
  }
  const borradas = hecho ? Object.entries(hecho).filter(([, n]) => n > 0) : [];
  return (
    <Ventana titulo={`Reiniciar ${empresa.nombre}`} onCerrar={onCerrar}>
      {hecho ? (
        <>
          <Aviso tono="ok" titulo="Empresa reiniciada">Se borraron {borradas.reduce((s, [, n]) => s + n, 0).toLocaleString("es-DO")} registros.</Aviso>
          <p className="mt-3 text-xs text-suave">{borradas.map(([t, n]) => `${t} ${n}`).join(" · ")}</p>
          <div className="mt-4 flex justify-end"><button className="btn-primario" onClick={onCerrar}>Cerrar</button></div>
        </>
      ) : (
        <>
          <Aviso tono="error" titulo="No se puede deshacer">Se borran TODOS los datos de {empresa.nombre}: piezas, clientes, proveedores, conduces, facturas, cobros, compras, kardex y asientos. La numeración vuelve a empezar.</Aviso>
          <div className="mt-4">
            <Campo etiqueta={`Para confirmar escriba el código de la empresa: ${empresa.slug}`}>
              <input className="campo font-mono" value={texto} onChange={(e) => setTexto(e.target.value)} autoFocus />
            </Campo>
          </div>
          <div className="mt-3"><MensajeError>{error}</MensajeError></div>
          <div className="mt-4 flex justify-end gap-2">
            <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
            <button className="btn-primario bg-red-700 hover:bg-red-800" disabled={trabajando || texto.trim() !== empresa.slug} onClick={hacer}>{trabajando ? "Borrando…" : "Borrar todo"}</button>
          </div>
        </>
      )}
    </Ventana>
  );
}
