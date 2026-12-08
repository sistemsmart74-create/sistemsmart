import { useState } from "react";
import { db, q } from "../lib/conexion";
import { Enlace } from "../lib/ruta";
import { Aviso, ElegirArchivo, Insignia, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";
import { codigoCliente } from "./Clientes";
import { GRUPOS, cotejar, exportarClientes, exportarDiferencias, leerArchivo } from "./archivoClientes";

const MAX_FILAS = 300;

async function todaLaCartera() {
  const todos = [];
  for (let desde = 0; ; desde += 1000) {
    const p = await q(db.from("clientes").select("id, codigo, nombre, rnc_cedula, tipo_comprobante, telefono, whatsapp, correo, direccion, credito_limite, credito_dias, activo")
      .order("codigo").range(desde, desde + 999));
    todos.push(...p);
    if (p.length < 1000) return todos;
  }
}

/** Exportar la cartera y cotejarla con un archivo (Excel, CSV o el registro de RNC de la DGII). Solo avisa: no cambia nada. */
export default function CotejoClientes() {
  const [archivo, setArchivo] = useState(null);
  const [r, setR] = useState(null);
  const [info, setInfo] = useState(null);
  const [grupo, setGrupo] = useState("");
  const [error, setError] = useState("");
  const [trabajando, setTrabajando] = useState("");

  async function exportar() {
    setError(""); setTrabajando("exportar");
    try { await exportarClientes(await todaLaCartera()); }
    catch (e) { setError(e.message); }
    finally { setTrabajando(""); }
  }

  async function elegir(a) {
    setArchivo(a); setError(""); setR(null); setInfo(null); setTrabajando("cotejar");
    try {
      const [leido, cartera] = await Promise.all([leerArchivo(a), todaLaCartera()]);
      const res = cotejar(cartera, leido.filas);
      setR(res);
      setInfo({ ...leido, clientes: cartera.length, filas: leido.filas.length });
      setGrupo(Object.keys(GRUPOS).find((k) => k !== "coinciden" && res[k].length) ?? "coinciden");
    } catch (e) { setError(e.message); }
    finally { setTrabajando(""); }
  }

  const problemas = r ? Object.entries(r).filter(([k]) => k !== "coinciden").reduce((s, [, l]) => s + l.length, 0) : 0;
  const lista = r?.[grupo] ?? [];

  return (
    <>
      <Titulo antetitulo="Ventas · Clientes" acciones={
        <button className="btn-secundario" onClick={exportar} disabled={!!trabajando}><Icono nombre="descargar" />{trabajando === "exportar" ? "Preparando…" : "Exportar cartera a Excel"}</button>
      }>Exportar y cotejar clientes</Titulo>

      <section className="tarjeta mb-4 space-y-3 p-4">
        <p className="text-sm">
          Suba un archivo para comprobar que los datos de la cartera coinciden con los de los e-CF: el Excel de clientes (de este sistema o de otro),
          un CSV, o el registro de RNC que publica la DGII (TXT). Se cruza por <b>RNC / cédula</b> y, si no hay, por <b>código</b>.
          <b> No se cambia nada:</b> solo se avisan las diferencias; cada cliente se corrige desde su ficha.
        </p>
        <ElegirArchivo archivo={archivo} onElegir={elegir} accept=".xlsx,.csv,.txt" texto="Elija el Excel, CSV o TXT o arrástrelo aquí" disabled={trabajando === "cotejar"} />
        {trabajando === "cotejar" && <p className="text-sm text-suave">Leyendo y comparando…</p>}
      </section>
      <MensajeError>{error}</MensajeError>
      {info?.avisos.map((a) => <Aviso key={a}>{a}</Aviso>)}

      {r && (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="En el archivo" valor={info.filas.toLocaleString("es-DO")} detalle={`${info.formato} · ${archivo.name}`} />
            <Metrica titulo="En la cartera" valor={info.clientes.toLocaleString("es-DO")} />
            <Metrica titulo="Coinciden" valor={r.coinciden.length.toLocaleString("es-DO")} tono="text-ok" />
            <Metrica titulo="Con diferencias" valor={problemas.toLocaleString("es-DO")} tono={problemas ? "text-error" : "text-ok"}
              detalle={problemas ? "Revise cada grupo" : "Todo cuadra"}>
              {problemas > 0 && <button className="btn-fantasma mt-1 px-0 py-0.5 text-xs" onClick={() => exportarDiferencias(r)}><Icono nombre="descargar" />Descargar diferencias</button>}
            </Metrica>
          </div>

          <Pildoras valor={grupo} onCambiar={setGrupo}
            opciones={Object.entries(GRUPOS).map(([k, g]) => [k, `${g.texto} (${r[k].length.toLocaleString("es-DO")})`])} />

          {grupo === "falta_cartera" && info.filas > 5000 && (
            <Aviso>El archivo es grande (parece el registro de la DGII): que muchos RNC no estén en la cartera es normal. Lo importante son los otros grupos.</Aviso>
          )}
          {grupo === "falta_archivo" && (
            <Aviso>Clientes activos de la cartera cuyo RNC/cédula no está en el archivo. Si el archivo es el registro de la DGII, ese RNC puede estar mal escrito o dado de baja.</Aviso>
          )}

          {lista.length === 0 ? <div className="tarjeta"><Vacio icono="ok" titulo="Nada en este grupo" /></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  {["Cliente (cartera)", "RNC / cédula (cartera)", "En el archivo", "Detalle"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                </tr></thead>
                <tbody>
                  {lista.slice(0, MAX_FILAS).map((x, i) => (
                    <tr key={`${x.cliente?.id ?? "a"}-${x.archivo?.linea ?? i}`} className="border-b border-borde last:border-0 align-top">
                      <td className="px-4 py-2.5">
                        {x.cliente ? <Enlace a={`/clientes/${x.cliente.id}`} className="underline decoration-zinc-300 underline-offset-4">
                          <span className="font-mono">{codigoCliente(x.cliente.codigo)}</span> {x.cliente.nombre}</Enlace> : <span className="text-suave">—</span>}
                        {x.cliente && !x.cliente.activo && <> <Insignia>Inactivo</Insignia></>}
                      </td>
                      <td className="px-4 py-2.5 font-mono text-xs">{x.cliente?.rnc_cedula || "—"}</td>
                      <td className="px-4 py-2.5">
                        {x.archivo ? <>{x.archivo.nombre || "—"}<div className="font-mono text-xs text-suave">{x.archivo.rnc || "sin RNC"} · línea {x.archivo.linea}</div></> : <span className="text-suave">—</span>}
                      </td>
                      <td className={`px-4 py-2.5 text-xs ${GRUPOS[grupo].tono === "error" ? "text-error" : GRUPOS[grupo].tono === "aviso" ? "text-aviso" : "text-suave"}`}>{x.detalle || "Coincide"}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
              {lista.length > MAX_FILAS && <p className="border-t border-borde px-4 py-2 text-xs text-suave">Se muestran {MAX_FILAS} de {lista.length.toLocaleString("es-DO")}. «Descargar diferencias» trae todas.</p>}
            </section>
          )}
        </>
      )}
    </>
  );
}
