import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace } from "../lib/ruta";
import { NOMBRE_COMPROBANTE, TIPOS_ANULACION, dia, hoyRD, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Metrica, Pildoras, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// COMPROBANTES FISCALES (República Dominicana): secuencias autorizadas por la DGII, comprobantes emitidos
// y los formatos de envío 607 (ventas) y 608 (anulados). Se usan si el superusuario activó los comprobantes.

const TIPOS = {
  tradicional: ["B01", "B02", "B04", "B14", "B15"],
  electronico: ["E31", "E32", "E34", "E44", "E45"],
};

function SinComprobantes() {
  return <Vacio icono="escudo" titulo="La empresa no usa comprobantes fiscales">Los activa el administrador de la plataforma cuando la empresa esté registrada en la DGII.</Vacio>;
}

/** Secuencias de NCF / e-CF: cuántos quedan, cuándo vencen; registrar una nueva autorización. */
export function Secuencias() {
  const { puede, opciones } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [nueva, setNueva] = useState(false);
  const cargar = () => q(db.from("vista_ncf_secuencias").select("*").order("tipo").order("desde")).then(setFilas).catch((e) => setError(e.message));
  useEffect(() => { cargar(); }, []);
  if (opciones.comprobantes === "ninguno") return <SinComprobantes />;

  const tipos = TIPOS[opciones.comprobantes];
  const activas = (filas ?? []).filter((s) => s.estado === "activa");
  // Aviso de los comprobantes de uso diario (crédito fiscal, consumo, nota de crédito) cuando quedan pocos o vencen pronto.
  const alertas = tipos.slice(0, 3)
    .map((t) => ({ t, quedan: activas.filter((s) => s.tipo === t).reduce((n, s) => n + Number(s.quedan), 0),
                   vence: activas.filter((s) => s.tipo === t && s.vence).map((s) => s.vence).sort()[0] }))
    .filter((a) => a.quedan < 25 || (a.vence && a.vence <= sumar30()));

  async function desactivar(s) {
    if (!confirm(`¿Desactivar la secuencia ${s.tipo} ${s.desde}–${s.hasta}? No se usarán más números de ella.`)) return;
    try { await q(db.rpc("ncf_secuencia_desactivar", { p_id: s.id })); cargar(); } catch (e) { setError(e.message); }
  }

  return (
    <>
      <Titulo antetitulo="Finanzas · Comprobantes fiscales"
        acciones={puede("fiscal") && <button className="btn-primario" onClick={() => setNueva(true)}><Icono nombre="mas" />Registrar secuencia</button>}>
        Secuencias autorizadas
      </Titulo>
      <p className="-mt-3 mb-4 text-sm text-suave">
        {opciones.comprobantes === "electronico" ? "Comprobantes electrónicos (e-CF, 13 caracteres)." : "NCF tradicional (11 caracteres)."} Registre cada rango tal como lo autorizó la DGII; al facturar se toma el siguiente número solo.
      </p>
      <MensajeError>{error}</MensajeError>
      {alertas.map((a) => (
        <Aviso key={a.t} tono={a.quedan === 0 ? "error" : "aviso"} titulo={`${a.t} · ${NOMBRE_COMPROBANTE[a.t]}`}>
          {a.quedan === 0 ? "No quedan números: no se podrá facturar con este comprobante." : `Quedan ${a.quedan} números.`}
          {a.vence && ` La secuencia vence el ${dia(a.vence)}.`} Solicite una nueva autorización en la Oficina Virtual de la DGII.
        </Aviso>
      ))}
      {!filas ? <Cargando /> : filas.length === 0 ? <div className="tarjeta"><Vacio icono="escudo" titulo="Sin secuencias registradas">Registre las secuencias que autorizó la DGII para poder facturar.</Vacio></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Tipo", "Comprobante", "Rango", "Siguiente", "Vence", "Estado"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Usados</th><th className="rotulo px-4 py-2.5 text-right">Quedan</th><th />
            </tr></thead>
            <tbody>
              {filas.map((s) => (
                <tr key={s.id} className={`border-b border-borde last:border-0 ${s.estado !== "activa" ? "text-suave" : ""}`}>
                  <td className="px-4 py-2.5 font-mono font-medium">{s.tipo}</td>
                  <td className="px-4 py-2.5">{s.nombre}{s.notas && <div className="text-xs text-suave">{s.notas}</div>}</td>
                  <td className="px-4 py-2.5 font-mono text-xs">{ncf(s.tipo, s.desde)} – {ncf(s.tipo, s.hasta)}</td>
                  <td className="px-4 py-2.5 font-mono text-xs">{s.estado === "activa" ? ncf(s.tipo, s.siguiente) : "—"}</td>
                  <td className="px-4 py-2.5">{s.vence ? dia(s.vence) : "—"}</td>
                  <td className="px-4 py-2.5"><Insignia tono={s.estado === "activa" ? "ok" : s.estado === "inactiva" ? "gris" : "error"}>{s.estado}</Insignia></td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{s.usados}</td>
                  <td className="px-4 py-2.5 text-right font-medium tabular-nums">{s.quedan}</td>
                  <td className="px-2 py-2.5 text-right">{s.activa && puede("fiscal") && <button className="btn-fantasma py-1 text-xs" onClick={() => desactivar(s)}>Desactivar</button>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
      {nueva && <NuevaSecuencia tipos={tipos} onCerrar={() => setNueva(false)} onListo={() => { setNueva(false); cargar(); }} />}
    </>
  );
}

const ncf = (tipo, n) => `${tipo}${String(n).padStart(tipo.startsWith("B") ? 8 : 10, "0")}`;
function sumar30() { const d = new Date(`${hoyRD()}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + 30); return d.toISOString().slice(0, 10); }

function NuevaSecuencia({ tipos, onCerrar, onListo }) {
  const [f, setF] = useState({ tipo: tipos[1], desde: "1", hasta: "", vence: "", notas: "" });
  const [error, setError] = useState("");
  const poner = (k) => (e) => setF({ ...f, [k]: e.target.value });
  async function guardar() {
    setError("");
    try {
      await q(db.rpc("ncf_secuencia_registrar", { p_tipo: f.tipo, p_desde: Number(f.desde), p_hasta: Number(f.hasta),
                                                  p_vence: f.vence || null, p_notas: f.notas || null }));
      onListo();
    } catch (e) { setError(e.message); }
  }
  const cantidad = Number(f.hasta) - Number(f.desde) + 1;
  return (
    <Ventana titulo="Registrar secuencia autorizada" onCerrar={onCerrar} ancho="max-w-lg">
      <div className="grid gap-4 sm:grid-cols-2">
        <Campo etiqueta="Tipo de comprobante" className="sm:col-span-2">
          <select className="campo" value={f.tipo} onChange={poner("tipo")}>
            {tipos.map((t) => <option key={t} value={t}>{t} · {NOMBRE_COMPROBANTE[t]}</option>)}
          </select>
        </Campo>
        <Campo etiqueta="Desde (número)"><input className="campo tabular-nums" value={f.desde} onChange={poner("desde")} inputMode="numeric" /></Campo>
        <Campo etiqueta="Hasta (número)"><input className="campo tabular-nums" value={f.hasta} onChange={poner("hasta")} inputMode="numeric" /></Campo>
        <Campo etiqueta="Vence" ayuda="Fecha de vencimiento de la autorización."><input type="date" className="campo" value={f.vence} onChange={poner("vence")} /></Campo>
        <Campo etiqueta="Notas (opcional)"><input className="campo" value={f.notas} onChange={poner("notas")} placeholder="Núm. de solicitud" /></Campo>
        {cantidad > 0 && <p className="text-sm text-suave sm:col-span-2">{cantidad.toLocaleString("es-DO")} comprobantes: {ncf(f.tipo, Number(f.desde) || 0)} a {ncf(f.tipo, Number(f.hasta) || 0)}.</p>}
      </div>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" onClick={guardar}>Registrar</button>
      </div>
    </Ventana>
  );
}

/** Comprobantes emitidos (facturas y notas de crédito con NCF) de un mes. */
export function Comprobantes() {
  const { opciones } = useSesion();
  const [mes, setMes] = useState(hoyRD().slice(0, 7));
  const [tipo, setTipo] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    setFilas(null);
    const [a, m] = mes.split("-").map(Number);
    const fin = new Date(Date.UTC(a, m, 1)).toISOString().slice(0, 10);
    q(db.from("vista_comprobantes").select("*").gte("fecha", `${mes}-01T04:00:00Z`).lt("fecha", `${fin}T04:00:00Z`).order("fecha"))
      .then(setFilas).catch((e) => setError(e.message));
  }, [mes]);
  if (opciones.comprobantes === "ninguno") return <SinComprobantes />;
  const tipos = [...new Set((filas ?? []).map((f) => f.tipo_comprobante))].sort();
  const vistas = (filas ?? []).filter((f) => !tipo || f.tipo_comprobante === tipo);
  const suma = (k) => vistas.filter((f) => !f.anulada).reduce((s, f) => s + (f.documento === "nota_credito" ? -1 : 1) * Number(f[k]), 0);

  return (
    <>
      <Titulo antetitulo="Finanzas · Comprobantes fiscales">Comprobantes emitidos</Titulo>
      <div className="mb-4 flex flex-wrap items-end gap-3">
        <Campo etiqueta="Mes"><input type="month" className="campo" value={mes} onChange={(e) => e.target.value && setMes(e.target.value)} /></Campo>
        <Pildoras valor={tipo} onCambiar={setTipo} opciones={[["", "Todos"], ...tipos.map((t) => [t, t])]} />
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-3">
            <Metrica titulo="Comprobantes" valor={String(vistas.length)} detalle={`${vistas.filter((f) => f.anulada).length} anulados`} />
            <Metrica titulo="Monto sin ITBIS (neto)" valor={rd(suma("base"))} detalle="Facturas menos notas de crédito" />
            <Metrica titulo="ITBIS facturado (neto)" valor={rd(suma("itbis"))} />
          </div>
          {vistas.length === 0 ? <div className="tarjeta"><Vacio icono="escudo" titulo="Sin comprobantes en este mes" /></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  {["NCF", "Fecha", "Documento", "Cliente", "RNC / cédula"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
                  {["Monto", "ITBIS", "Total"].map((x) => <th key={x} className="rotulo px-4 py-2.5 text-right">{x}</th>)}
                </tr></thead>
                <tbody>
                  {vistas.map((f) => (
                    <tr key={`${f.documento}${f.id}`} className={`border-b border-borde last:border-0 ${f.anulada ? "text-suave line-through" : ""}`}>
                      <td className="px-4 py-2.5 font-mono font-medium">{f.ncf}{f.ncf_modificado && <div className="text-xs font-normal text-suave">modifica {f.ncf_modificado}</div>}</td>
                      <td className="px-4 py-2.5">{dia(f.fecha)}</td>
                      <td className="px-4 py-2.5">
                        <Enlace a={f.documento === "factura" ? `/facturas/${f.id}` : `/ventas/notas-credito/${f.id}`} className="font-mono underline underline-offset-4">
                          {numeroDoc(f.documento === "factura" ? "F" : "NC", f.numero)}
                        </Enlace>
                        {f.ecf_estado === "pendiente" && <span className="ml-2 text-xs text-aviso">e-CF por enviar</span>}
                      </td>
                      <td className="px-4 py-2.5">{f.cliente_nombre}</td>
                      <td className="px-4 py-2.5 font-mono text-xs">{f.cliente_rnc ?? "—"}</td>
                      <td className="num px-4 py-2.5">{rd(f.base)}</td>
                      <td className="num px-4 py-2.5">{rd(f.itbis)}</td>
                      <td className="num px-4 py-2.5 font-medium">{rd(f.total)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}
        </>
      )}
    </>
  );
}

// ── Formatos de envío de la DGII ──
const monto = (n) => Number(n ?? 0).toFixed(2);
function descargarTexto(nombre, texto) {
  const url = URL.createObjectURL(new Blob([texto], { type: "text/plain;charset=utf-8" }));
  const a = Object.assign(document.createElement("a"), { href: url, download: nombre });
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/** Formato 607 (ventas) o 608 (anulados) de un período, con su archivo TXT para la Oficina Virtual. */
export function ReporteDgii({ formato }) {
  const { opciones, empresa } = useSesion();
  const [mes, setMes] = useState(() => { const d = new Date(`${hoyRD()}T12:00:00Z`); d.setUTCMonth(d.getUTCMonth() - 1); return d.toISOString().slice(0, 7); });
  const [r, setR] = useState(null);
  const [error, setError] = useState("");
  const periodo = mes.replace("-", "");
  useEffect(() => {
    setR(null); setError("");
    q(db.rpc(`dgii_${formato}`, { p_periodo: periodo })).then(setR).catch((e) => setError(e.message));
  }, [formato, periodo]);
  if (opciones.comprobantes === "ninguno") return <SinComprobantes />;
  const filas = r?.filas ?? [];
  const rnc = r?.rnc || String(empresa.rnc ?? "").replace(/\D/g, "");

  function txt() {
    const lineas = formato === "607"
      ? filas.map((x) => [x.rnc ?? "", x.tipo_id ?? "", x.ncf, x.ncf_modificado ?? "", x.tipo_ingreso, x.fecha, x.fecha_retencion ?? "",
                          monto(x.monto), monto(x.itbis), monto(x.itbis_retenido), monto(x.itbis_percibido), monto(x.isr_retenido),
                          monto(x.isr_percibido), monto(x.selectivo), monto(x.otros_impuestos), monto(x.propina),
                          monto(x.efectivo), monto(x.cheque), monto(x.tarjeta), monto(x.credito), monto(x.bonos), monto(x.permuta), monto(x.otras)].join("|"))
      : filas.map((x) => [x.ncf, x.fecha, x.tipo_anulacion].join("|"));
    descargarTexto(`DGII_F_${formato}_${rnc}_${periodo}.TXT`, [`${formato}|${rnc}|${periodo}|${filas.length}`, ...lineas].join("\r\n"));
  }

  return (
    <>
      <Titulo antetitulo="Finanzas · Comprobantes fiscales"
        acciones={filas.length > 0 && <button className="btn-primario" onClick={txt}><Icono nombre="descargar" />Descargar TXT</button>}>
        {formato === "607" ? "Formato 607 · Ventas" : "Formato 608 · Comprobantes anulados"}
      </Titulo>
      <div className="mb-4 flex flex-wrap items-end gap-4">
        <Campo etiqueta="Período"><input type="month" className="campo" value={mes} onChange={(e) => e.target.value && setMes(e.target.value)} /></Campo>
        <p className="max-w-2xl pb-2 text-xs text-suave">
          Se presenta a más tardar el día 15 del mes siguiente. Antes de enviarlo, el contador debe revisarlo y validarlo con la herramienta de la DGII.
          {!rnc && <b className="text-error"> Falta el RNC de la empresa (Configuración → Datos de la empresa).</b>}
        </p>
      </div>
      {opciones.comprobantes === "electronico" && (
        <Aviso titulo="Facturación electrónica (Ley 32-23)">
          Con e-CF la DGII recibe cada comprobante al emitirlo, y en sus guías indica que quien factura 100 % electrónico no envía el 607 ni el 608.
          Confírmelo con el contador o la DGII antes de dejar de presentarlo. Un e-CF no se anula: se corrige con una nota de crédito (E34),
          y las secuencias sin usar se anulan desde «Facturación electrónica».
        </Aviso>
      )}
      <MensajeError>{error}</MensajeError>
      {!r ? (!error && <Cargando />) : formato === "607" ? (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-4">
            <Metrica titulo="Registros" valor={String(filas.length)} detalle={`${r.facturas} facturas · ${r.notas_credito} notas de crédito`} />
            <Metrica titulo="Monto facturado (neto)" valor={rd(r.monto)} detalle="Sin ITBIS, menos notas de crédito" />
            <Metrica titulo="ITBIS facturado (neto)" valor={rd(r.itbis)} detalle="Va al IT-1 como ITBIS cobrado" />
            <Metrica titulo="Ventas a crédito" valor={rd(filas.reduce((s, x) => s + Number(x.credito), 0))} />
          </div>
          {filas.length === 0 ? <div className="tarjeta"><Vacio icono="escudo" titulo="Sin comprobantes en este período">Si no hubo ventas con NCF, el 607 se presenta «sin movimiento» en la Oficina Virtual.</Vacio></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  {["RNC / cédula", "Tipo", "NCF", "NCF modificado", "Fecha"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-3 py-2.5">{x}</th>)}
                  {["Monto", "ITBIS", "Efectivo", "Cheque / transf.", "Tarjeta", "Crédito", "Otras"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-3 py-2.5 text-right">{x}</th>)}
                </tr></thead>
                <tbody>
                  {filas.map((x) => (
                    <tr key={x.ncf} className="border-b border-borde last:border-0">
                      <td className="px-3 py-2 font-mono text-xs">{x.rnc ?? "—"}<div className="font-sans text-suave">{x.cliente}</div></td>
                      <td className="px-3 py-2">{x.tipo_id === "1" ? "RNC" : x.tipo_id === "2" ? "Cédula" : "—"}</td>
                      <td className="px-3 py-2 font-mono font-medium">{x.ncf}</td>
                      <td className="px-3 py-2 font-mono text-xs">{x.ncf_modificado ?? ""}</td>
                      <td className="px-3 py-2 tabular-nums">{x.fecha.replace(/(\d{4})(\d{2})(\d{2})/, "$3/$2/$1")}</td>
                      {["monto", "itbis", "efectivo", "cheque", "tarjeta", "credito", "otras"].map((k) => (
                        <td key={k} className={`num px-3 py-2 ${Number(x[k]) === 0 ? "text-zinc-300" : ""}`}>{monto(x[k])}</td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}
        </>
      ) : (
        filas.length === 0 ? <div className="tarjeta"><Vacio icono="escudo" titulo="Sin comprobantes anulados en este período" /></div> : (
          <section className="tarjeta overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                {["NCF", "Fecha del comprobante", "Tipo de anulación", "Documento", "Motivo"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              </tr></thead>
              <tbody>
                {filas.map((x) => (
                  <tr key={x.ncf} className="border-b border-borde last:border-0">
                    <td className="px-4 py-2.5 font-mono font-medium">{x.ncf}</td>
                    <td className="px-4 py-2.5 tabular-nums">{x.fecha.replace(/(\d{4})(\d{2})(\d{2})/, "$3/$2/$1")}</td>
                    <td className="px-4 py-2.5">{x.tipo_anulacion} · {TIPOS_ANULACION[x.tipo_anulacion]}</td>
                    <td className="px-4 py-2.5 font-mono">{numeroDoc(x.tipo === "factura" ? "F" : "NC", x.numero)}</td>
                    <td className="px-4 py-2.5">{x.motivo}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        )
      )}
    </>
  );
}

// ── Formato 606 · compras de bienes y servicios ──
export const TIPOS_606 = {
  "01": "Gastos de personal", "02": "Gastos por trabajos, suministros y servicios", "03": "Arrendamientos",
  "04": "Gastos de activos fijos", "05": "Gastos de representación", "06": "Otras deducciones admitidas",
  "07": "Gastos financieros", "08": "Gastos extraordinarios", "09": "Compras y gastos del costo de venta",
  "10": "Adquisiciones de activos", "11": "Gastos de seguros",
};
const FORMAS_606 = { "01": "Efectivo", "02": "Cheque / transferencia", "03": "Tarjeta", "04": "A crédito", "05": "Permuta", "06": "Nota de crédito", "07": "Mixto" };
const fechaTxt = (s) => (s ? s.replace(/(\d{4})(\d{2})(\d{2})/, "$3/$2/$1") : "—");
const isoDeTxt = (s) => (s ? s.replace(/(\d{4})(\d{2})(\d{2})/, "$1-$2-$3") : "");

/** Formato 606: gastos y compras del período; lo que no tiene NCF o RNC sale aparte. El administrador corrige. */
export function Reporte606() {
  const { opciones, empresa, perfil } = useSesion();
  const admin = !!perfil?.es_admin;
  const [mes, setMes] = useState(() => { const d = new Date(`${hoyRD()}T12:00:00Z`); d.setUTCMonth(d.getUTCMonth() - 1); return d.toISOString().slice(0, 7); });
  const [r, setR] = useState(null);
  const [error, setError] = useState("");
  const [editar, setEditar] = useState(null);
  const [recarga, setRecarga] = useState(0);
  const periodo = mes.replace("-", "");
  useEffect(() => {
    setR(null); setError("");
    q(db.rpc("dgii_606", { p_periodo: periodo })).then(setR).catch((e) => setError(e.message));
  }, [periodo, recarga]);
  if (opciones.comprobantes === "ninguno") return <SinComprobantes />;
  const filas = r?.filas ?? [];
  const pendientes = r?.pendientes ?? [];
  const rnc = r?.rnc || String(empresa.rnc ?? "").replace(/\D/g, "");

  function txt() {
    const lineas = filas.map((x) => [x.rnc ?? "", x.tipo_id ?? "", x.tipo, x.ncf, x.ncf_modificado ?? "", x.fecha, x.fecha_pago ?? "",
      monto(x.servicios), monto(x.bienes), monto(x.total), monto(x.itbis), monto(x.itbis_retenido), monto(x.itbis_proporcionalidad),
      monto(x.itbis_costo), monto(x.itbis_adelantar), monto(x.itbis_percibido), x.tipo_retencion ?? "", monto(x.retencion_renta),
      monto(x.isr_percibido), monto(x.selectivo), monto(x.otros_impuestos), monto(x.propina), x.forma_pago].join("|"));
    descargarTexto(`DGII_F_606_${rnc}_${periodo}.TXT`, [`606|${rnc}|${periodo}|${filas.length}`, ...lineas].join("\r\n"));
  }

  const Tabla = ({ lista, conFalta }) => (
    <section className="tarjeta overflow-x-auto">
      <table className="w-full text-sm">
        <thead><tr className="border-b border-borde bg-zinc-50 text-left">
          {["Documento", "Suplidor", "RNC / cédula", "NCF", "Fecha", "Tipo"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-3 py-2.5">{x}</th>)}
          {["Servicios", "Bienes", "ITBIS"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-3 py-2.5 text-right">{x}</th>)}
          <th className="rotulo whitespace-nowrap px-3 py-2.5">Pago</th>
          {conFalta && <th className="rotulo px-3 py-2.5">Falta</th>}
          {admin && <th />}
        </tr></thead>
        <tbody>
          {lista.map((x) => (
            <tr key={`${x.origen}${x.id}`} className="border-b border-borde last:border-0">
              <td className="px-3 py-2">
                <span className="font-mono">{numeroDoc(x.origen === "gasto" ? "G" : "OC", x.numero)}</span>
                <div className="max-w-56 truncate text-xs text-suave" title={x.detalle}>{x.detalle}</div>
              </td>
              <td className="px-3 py-2">{x.nombre ?? "—"}</td>
              <td className="px-3 py-2 font-mono text-xs">{x.rnc ?? "—"}</td>
              <td className="px-3 py-2 font-mono font-medium">{x.ncf ?? "—"}</td>
              <td className="whitespace-nowrap px-3 py-2 tabular-nums">{fechaTxt(x.fecha)}</td>
              <td className="px-3 py-2" title={TIPOS_606[x.tipo]}>{x.tipo}</td>
              {["servicios", "bienes", "itbis"].map((k) => <td key={k} className={`num px-3 py-2 ${Number(x[k]) === 0 ? "text-zinc-300" : ""}`}>{monto(x[k])}</td>)}
              <td className="whitespace-nowrap px-3 py-2 text-xs">{x.forma_pago} · {FORMAS_606[x.forma_pago]}</td>
              {conFalta && <td className="px-3 py-2 text-xs font-medium text-aviso">{x.falta}</td>}
              {admin && <td className="px-2 py-2 text-right"><button className="btn-fantasma py-1" onClick={() => setEditar(x)}><Icono nombre="lapiz" />Editar</button></td>}
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  );

  return (
    <>
      <Titulo antetitulo="Finanzas · Comprobantes fiscales"
        acciones={filas.length > 0 && <button className="btn-primario" onClick={txt}><Icono nombre="descargar" />Descargar TXT</button>}>
        Formato 606 · Compras y gastos
      </Titulo>
      <div className="mb-4 flex flex-wrap items-end gap-4">
        <Campo etiqueta="Período"><input type="month" className="campo" value={mes} onChange={(e) => e.target.value && setMes(e.target.value)} /></Campo>
        <p className="max-w-2xl pb-2 text-xs text-suave">
          Gastos registrados y órdenes de compra recibidas, por fecha del comprobante del suplidor. Se presenta a más tardar el día 15 del mes siguiente;
          el contador debe validarlo con la herramienta de la DGII antes de enviarlo.
          {!rnc && <b className="text-error"> Falta el RNC de la empresa (Configuración → Datos de la empresa).</b>}
        </p>
      </div>
      <MensajeError>{error}</MensajeError>
      {!r ? (!error && <Cargando />) : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-4">
            <Metrica titulo="Registros" valor={String(filas.length)} detalle={`${filas.filter((x) => x.origen === "gasto").length} gastos · ${filas.filter((x) => x.origen === "compra").length} compras`} />
            <Metrica titulo="Monto facturado" valor={rd(r.monto)} detalle="Sin ITBIS" />
            <Metrica titulo="ITBIS facturado" valor={rd(r.itbis)} detalle="Va al IT-1 como ITBIS en compras" />
            <Metrica titulo="Sin completar" valor={String(pendientes.length)} tono={pendientes.length ? "text-aviso" : ""} detalle="No van al archivo" />
          </div>
          {filas.length === 0 ? <div className="tarjeta mb-4"><Vacio icono="escudo" titulo="Sin compras con NCF en este período">Si no hubo compras ni gastos con comprobante, el 606 se presenta «sin movimiento».</Vacio></div>
            : <div className="mb-6"><Tabla lista={filas} /></div>}
          {pendientes.length > 0 && (
            <>
              <h2 className="mb-1 text-lg font-semibold">Sin NCF o sin RNC ({pendientes.length})</h2>
              <p className="mb-3 text-sm text-suave">
                No van al archivo. Los que sí tienen comprobante del suplidor se completan con <b>Editar</b>{admin ? "" : " (solo el administrador)"};
                nómina, impuestos y otros pagos sin NCF se quedan aquí.
              </p>
              <Tabla lista={pendientes} conFalta />
            </>
          )}
        </>
      )}
      {editar && <Editar606 fila={editar} onCerrar={() => setEditar(null)} onListo={() => { setEditar(null); setRecarga((n) => n + 1); }} />}
    </>
  );
}

/** Corrige los datos fiscales de un gasto o compra (rpc fiscal_606_editar; solo el administrador; queda en la bitácora). */
function Editar606({ fila, onCerrar, onListo }) {
  const [f, setF] = useState({ nombre: fila.nombre ?? "", rnc: fila.rnc ?? "", ncf: fila.ncf ?? "", fecha: isoDeTxt(fila.fecha),
    tipo: fila.tipo, itbis: String(fila.itbis ?? 0), motivo: "" });
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);
  const poner = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.value }));
  const gasto = fila.origen === "gasto";

  async function guardar(e) {
    e.preventDefault(); setError("");
    if (!f.motivo.trim()) return setError("Escriba el motivo de la corrección.");
    const datos = { rnc: f.rnc, ncf: f.ncf, fecha: f.fecha || null, tipo: f.tipo, itbis: f.itbis === "" ? 0 : Number(f.itbis) };
    if (gasto) datos.nombre = f.nombre;
    setGuardando(true);
    try {
      await q(db.rpc("fiscal_606_editar", { p_origen: fila.origen, p_id: fila.id, p_datos: datos, p_motivo: f.motivo.trim() }));
      onListo();
    } catch (err) { setError(err.message); }
    finally { setGuardando(false); }
  }

  return (
    <Ventana titulo={`Corregir ${numeroDoc(gasto ? "G" : "OC", fila.numero)} para el 606`} onCerrar={onCerrar}>
      <form onSubmit={guardar} className="grid gap-4 sm:grid-cols-2">
        <p className="text-sm text-suave sm:col-span-2">{fila.detalle} · {rd(Number(fila.total) + Number(fila.itbis))}. El monto no se cambia aquí: si está mal, anule el gasto y regístrelo de nuevo.</p>
        {gasto && <Campo etiqueta="Suplidor" className="sm:col-span-2"><input className="campo" value={f.nombre} onChange={poner("nombre")} /></Campo>}
        <Campo etiqueta="RNC / cédula del suplidor" ayuda={gasto ? null : "Vacío = el RNC del proveedor."}><input className="campo font-mono" value={f.rnc} onChange={poner("rnc")} placeholder="9 u 11 dígitos" /></Campo>
        <Campo etiqueta="NCF"><input className="campo font-mono uppercase" value={f.ncf} onChange={poner("ncf")} placeholder="B0100000001" /></Campo>
        <Campo etiqueta="Fecha del comprobante"><input type="date" className="campo" value={f.fecha} max={hoyRD()} onChange={poner("fecha")} /></Campo>
        <Campo etiqueta="ITBIS facturado (RD$)"><input className="campo tabular-nums" inputMode="decimal" value={f.itbis} onChange={poner("itbis")} /></Campo>
        <Campo etiqueta="Tipo de bienes y servicios" className="sm:col-span-2">
          <select className="campo" value={f.tipo} onChange={poner("tipo")}>{Object.entries(TIPOS_606).map(([k, t]) => <option key={k} value={k}>{k} · {t}</option>)}</select>
        </Campo>
        <Campo etiqueta="Motivo de la corrección" className="sm:col-span-2"><input className="campo" value={f.motivo} onChange={poner("motivo")} placeholder="Ej.: el NCF estaba mal escrito" required /></Campo>
        <div className="sm:col-span-2"><MensajeError>{error}</MensajeError></div>
        <div className="flex justify-end gap-2 sm:col-span-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={guardando}>{guardando ? "Guardando…" : "Guardar corrección"}</button>
        </div>
      </form>
    </Ventana>
  );
}
