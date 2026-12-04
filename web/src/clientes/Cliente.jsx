import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir } from "../lib/ruta";
import { TIPOS_NOTA_CLIENTE, dia, fecha, hoyRD, pct, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Metrica, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { FormCliente, codigoCliente } from "./Clientes";

const COTEJOS = [
  { clave: "exceder_limite", campo: "permite_exceder", titulo: "Pasar el límite de crédito", desc: "Permite facturarle a crédito aunque la factura pase su límite." },
  { clave: "vencidas", campo: "permite_vencidas", titulo: "Facturar con facturas vencidas", desc: "Permite facturarle a crédito aunque tenga facturas vencidas." },
];

/** Ficha del cliente: crédito, cotejos (autorizaciones), cierre y bitácora de comentarios e incidencias. */
export default function Cliente({ id }) {
  const { puede } = useSesion();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [editar, setEditar] = useState(false);
  const [cierre, setCierre] = useState(false);
  const [cotejo, setCotejo] = useState(null);

  async function cargar() {
    try {
      const c = await q(db.from("clientes").select("*").eq("id", id).maybeSingle());
      if (!c) return setD({ noExiste: true });
      const [credito, notas] = await Promise.all([
        q(db.rpc("cliente_credito", { p_cliente: id })),
        q(db.from("vista_cliente_notas").select("*").eq("cliente_id", id).order("creado_en", { ascending: false }).order("id", { ascending: false })),
      ]);
      setD({ c, credito, notas });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="El cliente no existe" />;
  const { c, credito: k, notas } = d;
  const conCredito = Number(k.limite) > 0;

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/clientes")}><Icono nombre="volver" />Clientes</button>
      <div className="mb-5 flex flex-wrap items-start justify-between gap-4">
        <div className="flex items-start gap-4">
          <span className={`grid size-14 place-items-center rounded-2xl text-lg font-semibold ${c.cerrado ? "bg-red-50 text-error" : "bg-zinc-900 text-white"}`}>
            {c.nombre.split(" ").slice(0, 2).map((p) => p[0]).join("")}
          </span>
          <div>
            <div className="flex flex-wrap items-center gap-2">
              <h1 className="text-2xl font-semibold tracking-tight">{c.nombre}</h1>
              <span className="font-mono text-sm text-suave">{codigoCliente(c.codigo)}</span>
              {c.cerrado && <span className="rounded-full bg-red-600 px-2.5 py-0.5 text-xs font-semibold text-white">CERRADO</span>}
              {!c.activo && <span className="rounded-full bg-zinc-200 px-2.5 py-0.5 text-xs font-medium">Inactivo</span>}
            </div>
            <div className="mt-0.5 text-sm text-suave">{[c.rnc_cedula && `RNC/Cédula ${c.rnc_cedula}`, c.telefono, c.whatsapp && `WhatsApp ${c.whatsapp}`, c.correo].filter(Boolean).join(" · ") || "Sin datos de contacto"}</div>
            {c.direccion && <div className="text-sm text-suave">{c.direccion}</div>}
          </div>
        </div>
        <div className="flex flex-wrap gap-2">
          {puede("cobros", "finanzas") && <Enlace a={`/finanzas/clientes/${id}`} className="btn-secundario"><Icono nombre="recibo" />Estado de cuenta</Enlace>}
          {puede("clientes") && <button className="btn-secundario" onClick={() => setEditar(true)}><Icono nombre="lapiz" />Editar</button>}
          {puede("finanzas") && (c.cerrado
            ? <button className="btn-primario" onClick={() => setCierre(true)}>Reabrir cliente</button>
            : <button className="btn-secundario text-error" onClick={() => setCierre(true)}><Icono nombre="bloqueo" />Cerrar cliente</button>)}
        </div>
      </div>
      <MensajeError>{error}</MensajeError>

      {c.cerrado && (
        <Aviso tono="error" icono="bloqueo" titulo={`Cliente cerrado el ${dia(c.cerrado_en)}`}>
          {c.cerrado_motivo}. No se le pueden hacer conduces ni facturas hasta reabrirlo.
        </Aviso>
      )}
      {!c.cerrado && k.vencidas > 0 && (
        <Aviso tono="error" titulo={`${k.vencidas} factura${k.vencidas === 1 ? "" : "s"} vencida${k.vencidas === 1 ? "" : "s"}: ${rd(k.vencido)}`}>
          La más atrasada tiene {k.dias_max} días. {k.permite_vencidas ? "Tiene autorización para seguir comprando a crédito." : "No se le factura a crédito sin autorización."}
        </Aviso>
      )}

      <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Metrica titulo="Debe" valor={rd(k.debe)} tono={k.debe > 0 ? "text-error" : ""} detalle={k.a_favor > 0 ? `Tiene ${rd(k.a_favor)} a favor` : null} />
        <Metrica titulo="Límite de crédito" valor={conCredito ? rd(k.limite) : "Solo contado"} detalle={conCredito ? `${k.dias} días` : "Sin crédito aprobado"} />
        <Metrica titulo="Crédito disponible" valor={conCredito ? rd(Math.max(k.disponible, 0)) : "—"} tono={conCredito && k.disponible <= 0 ? "text-error" : "text-ok"}
          detalle={conCredito && k.disponible < 0 ? `Pasado por ${rd(-k.disponible)}` : null}>
          {conCredito && <div className="mt-2 h-1.5 rounded-full bg-zinc-100"><div className={`h-1.5 rounded-full ${k.disponible <= 0 ? "bg-red-600" : "bg-zinc-800"}`} style={{ width: `${Math.min(100, (k.debe / k.limite) * 100)}%` }} /></div>}
        </Metrica>
        <Metrica titulo="Descuento" valor={Number(c.descuento) > 0 ? pct(c.descuento) : "—"} detalle="Se aplica en cada conduce" />
      </div>

      <div className="grid gap-4 lg:grid-cols-[22rem_1fr]">
        <section className="tarjeta h-fit p-4">
          <h2 className="flex items-center gap-2 font-medium"><Icono nombre="escudo" />Cotejos de crédito</h2>
          <p className="mb-3 text-xs text-suave">Autorizaciones para facturar a crédito fuera de la regla. Las habilita quien tiene el permiso «Autorizar crédito»; cada cambio queda escrito.</p>
          <ul className="space-y-3">
            {COTEJOS.map((x) => {
              const activo = k[x.campo];
              const hasta = k[`${x.campo}_hasta`];
              return (
                <li key={x.clave} className={`rounded-lg border p-3 ${activo ? "border-zinc-900 bg-zinc-50" : "border-borde"}`}>
                  <div className="flex items-start gap-3">
                    <button type="button" role="switch" aria-checked={activo} aria-label={x.titulo} disabled={!puede("autorizar_credito")}
                      onClick={() => setCotejo({ ...x, activar: !activo })}
                      className={`relative mt-0.5 h-5 w-9 shrink-0 rounded-full transition-colors disabled:cursor-not-allowed disabled:opacity-60 ${activo ? "bg-zinc-900" : "bg-zinc-300"}`}>
                      <span className={`absolute top-0.5 size-4 rounded-full bg-white shadow transition-all ${activo ? "left-[1.125rem]" : "left-0.5"}`} />
                    </button>
                    <div className="text-sm">
                      <div className="font-medium">{x.titulo}</div>
                      <div className="text-xs text-suave">{x.desc}</div>
                      <div className={`mt-1 text-xs font-medium ${activo ? "text-ok" : "text-suave"}`}>{activo ? `Habilitado${hasta ? ` hasta el ${dia(hasta)}` : " sin fecha límite"}` : "Deshabilitado"}</div>
                    </div>
                  </div>
                </li>
              );
            })}
          </ul>
        </section>

        <Bitacora id={id} notas={notas} onNueva={cargar} />
      </div>

      {editar && <FormCliente cliente={c} onCerrar={() => setEditar(false)} onGuardado={cargar} />}
      {cierre && <VentanaCierre c={c} onCerrar={() => setCierre(false)} onListo={() => { setCierre(false); cargar(); }} />}
      {cotejo && <VentanaCotejo c={c} cotejo={cotejo} onCerrar={() => setCotejo(null)} onListo={() => { setCotejo(null); cargar(); }} />}
    </>
  );
}

const TONO_NOTA = {
  incidencia: "bg-amber-100 text-amber-800", cierre: "bg-red-100 text-red-800", reapertura: "bg-green-100 text-green-800",
  cotejo: "bg-zinc-900 text-white", promesa_pago: "bg-blue-50 text-blue-800", llamada: "bg-zinc-100 text-zinc-700", comentario: "bg-zinc-100 text-zinc-700",
};

/** Comentarios e incidencias del cliente (constancia: no se editan ni se borran). */
function Bitacora({ id, notas, onNueva }) {
  const { puede } = useSesion();
  const [tipo, setTipo] = useState("comentario");
  const [texto, setTexto] = useState("");
  const [ver, setVer] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const puedeEscribir = puede("clientes", "cobros", "finanzas");

  async function agregar(e) {
    e.preventDefault(); setError("");
    setOcupado(true);
    try { await q(db.rpc("cliente_nota_agregar", { p_cliente: id, p_tipo: tipo, p_texto: texto })); setTexto(""); await onNueva(); }
    catch (err) { setError(err.message); }
    finally { setOcupado(false); }
  }
  const vistas = notas.filter((n) => !ver || n.tipo === ver);

  return (
    <section className="tarjeta">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-borde px-4 py-3">
        <h2 className="flex items-center gap-2 font-medium"><Icono nombre="comentario" />Comentarios e incidencias</h2>
        <select className="campo w-48 py-1.5" value={ver} onChange={(e) => setVer(e.target.value)} aria-label="Filtrar">
          <option value="">Todo ({notas.length})</option>
          {Object.entries(TIPOS_NOTA_CLIENTE).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
        </select>
      </div>
      {puedeEscribir && (
        <form onSubmit={agregar} className="space-y-2 border-b border-borde p-4">
          <div className="flex flex-wrap gap-1.5">
            {["comentario", "incidencia", "llamada", "promesa_pago"].map((t) => (
              <button key={t} type="button" onClick={() => setTipo(t)}
                className={`rounded-full px-3 py-1 text-xs font-medium ${tipo === t ? "bg-zinc-900 text-white" : "bg-zinc-100 text-zinc-700 hover:bg-zinc-200"}`}>{TIPOS_NOTA_CLIENTE[t]}</button>
            ))}
          </div>
          <textarea className="campo min-h-16" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Ej.: llamó para reclamar la entrega; promete pagar el viernes 12…" />
          <MensajeError>{error}</MensajeError>
          <div className="flex justify-end"><button className="btn-primario" disabled={ocupado || texto.trim().length < 3}>{ocupado ? "Guardando…" : "Agregar a la bitácora"}</button></div>
        </form>
      )}
      {vistas.length === 0 ? <Vacio icono="comentario" titulo="Sin anotaciones">Lo que se escriba aquí queda como constancia.</Vacio> : (
        <ol className="relative space-y-4 p-4 before:absolute before:bottom-4 before:left-[1.6rem] before:top-4 before:w-px before:bg-borde">
          {vistas.map((n) => (
            <li key={n.id} className="relative flex gap-3">
              <span className="relative z-10 mt-1 grid size-5 shrink-0 place-items-center rounded-full bg-white ring-4 ring-white">
                <span className={`size-2.5 rounded-full ${n.tipo === "cierre" ? "bg-red-600" : n.tipo === "incidencia" ? "bg-amber-500" : n.tipo === "reapertura" ? "bg-green-600" : "bg-zinc-400"}`} />
              </span>
              <div className="min-w-0 flex-1 text-sm">
                <div className="flex flex-wrap items-center gap-2">
                  <span className={`rounded px-1.5 py-0.5 text-[11px] font-semibold ${TONO_NOTA[n.tipo]}`}>{TIPOS_NOTA_CLIENTE[n.tipo]}</span>
                  <span className="text-xs text-suave">{fecha(n.creado_en)} · {n.creado_nombre ?? "Sistema"}</span>
                </div>
                <p className="mt-1 whitespace-pre-line">{n.texto}</p>
              </div>
            </li>
          ))}
        </ol>
      )}
    </section>
  );
}

function VentanaCierre({ c, onCerrar, onListo }) {
  const [motivo, setMotivo] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const reabrir = c.cerrado;
  async function guardar(e) {
    e.preventDefault(); setError(""); setOcupado(true);
    try { await q(db.rpc(reabrir ? "cliente_reabrir" : "cliente_cerrar", { p_cliente: c.id, p_motivo: motivo })); onListo(); }
    catch (err) { setError(err.message); }
    finally { setOcupado(false); }
  }
  return (
    <Ventana titulo={reabrir ? `Reabrir ${c.nombre}` : `Cerrar ${c.nombre}`} onCerrar={onCerrar} ancho="max-w-lg">
      <form onSubmit={guardar} className="space-y-4">
        {!reabrir && <Aviso tono="aviso">Mientras esté cerrado no se le hacen conduces ni facturas (ni de contado). Sus deudas y cobros siguen igual.</Aviso>}
        <Campo etiqueta={reabrir ? "¿Por qué se reabre?" : "¿Por qué se cierra?"} ayuda="Queda en la bitácora del cliente. Al menos 10 letras.">
          <textarea className="campo min-h-24" value={motivo} onChange={(e) => setMotivo(e.target.value)} autoFocus
            placeholder={reabrir ? "Ej.: saldó todas las facturas vencidas" : "Ej.: falta de pago; tres facturas con más de 90 días"} />
        </Campo>
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className={reabrir ? "btn-primario" : "btn bg-red-600 text-white hover:bg-red-700"} disabled={ocupado}>{ocupado ? "Guardando…" : reabrir ? "Reabrir cliente" : "Cerrar cliente"}</button>
        </div>
      </form>
    </Ventana>
  );
}

function VentanaCotejo({ c, cotejo, onCerrar, onListo }) {
  const [motivo, setMotivo] = useState("");
  const [hasta, setHasta] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  async function guardar(e) {
    e.preventDefault(); setError(""); setOcupado(true);
    try {
      await q(db.rpc("cliente_cotejo", { p_cliente: c.id, p_cotejo: cotejo.clave, p_activo: cotejo.activar, p_motivo: motivo, p_hasta: cotejo.activar && hasta ? hasta : null }));
      onListo();
    } catch (err) { setError(err.message); }
    finally { setOcupado(false); }
  }
  return (
    <Ventana titulo={`${cotejo.activar ? "Habilitar" : "Deshabilitar"}: ${cotejo.titulo}`} onCerrar={onCerrar} ancho="max-w-lg">
      <form onSubmit={guardar} className="space-y-4">
        <p className="text-sm text-suave">{c.nombre} · {cotejo.desc}</p>
        <Campo etiqueta="Motivo" ayuda="Queda escrito con su nombre en la bitácora del cliente.">
          <input className="campo" value={motivo} onChange={(e) => setMotivo(e.target.value)} autoFocus placeholder={cotejo.activar ? "Ej.: cliente de años, pagará el viernes" : "Ej.: no cumplió el acuerdo"} />
        </Campo>
        {cotejo.activar && (
          <Campo etiqueta="Válido hasta (opcional)" ayuda="Después de esa fecha se deshabilita solo. Vacío = hasta que alguien lo deshabilite.">
            <input type="date" className="campo" value={hasta} min={hoyRD()} onChange={(e) => setHasta(e.target.value)} />
          </Campo>
        )}
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={ocupado}>{ocupado ? "Guardando…" : cotejo.activar ? "Habilitar" : "Deshabilitar"}</button>
        </div>
      </form>
    </Ventana>
  );
}
