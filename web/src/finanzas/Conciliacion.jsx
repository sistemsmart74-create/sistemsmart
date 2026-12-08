import { useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { hoyRD, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

/** Fecha sin hora (aaaa-mm-dd → dd/mm/aaaa), sin pasar por la zona horaria. */
const diaDe = (s) => (s ? String(s).slice(0, 10).split("-").reverse().join("/") : "—");

const TIPOS = { cobro: "Cobro", gasto: "Gasto", transferencia: "Transferencia", reembolso: "Reembolso", pago_proveedor: "Pago a proveedor", caja_chica: "Caja chica" };
const ESTADOS = { pendiente: "Pendiente", aclarado: "Aclarado", en_transito: "En tránsito" };
const TONO_ESTADO = { pendiente: "bg-amber-50 text-aviso", aclarado: "bg-green-50 text-ok", en_transito: "bg-zinc-100 text-zinc-700" };

/**
 * Conciliación bancaria tipo cotejo: todos los movimientos de la cuenta en el período, ingresos y egresos,
 * con casillas para marcar uno o un grupo (aclarado, en tránsito o pendiente).
 */
export function Conciliacion() {
  const { puede } = useSesion();
  const [cuentas, setCuentas] = useState([]);
  const [form, setForm] = useState({ cuenta_id: "", saldo_banco: "", fecha_desde: `${hoyRD().slice(0, 8)}01`, fecha_hasta: hoyRD() });
  const [conciliacion, setConciliacion] = useState(null);
  const [items, setItems] = useState([]);
  const [marcados, setMarcados] = useState(() => new Set());
  const [filtro, setFiltro] = useState("");
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [cargando, setCargando] = useState(false);
  const poner = (k) => (e) => setForm((x) => ({ ...x, [k]: e.target.value }));

  useEffect(() => {
    q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("nombre")).then(setCuentas).catch((e) => setError(e.message));
  }, []);

  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para conciliaciones" />;

  async function cargarItems(id) {
    const its = await q(db.from("conciliaciones_items").select("*").eq("conciliacion_id", id)
      .order("fecha", { ascending: true }).order("id", { ascending: true }));
    setItems(its);
    setMarcados(new Set());
  }

  async function iniciar(e) {
    e?.preventDefault();
    setError(""); setExito("");
    if (!form.cuenta_id) return setError("Seleccione una cuenta.");
    if (form.saldo_banco === "" || isNaN(Number(form.saldo_banco))) return setError("Escriba el saldo según el banco.");
    if (!form.fecha_desde || !form.fecha_hasta) return setError("Elija el período.");
    setCargando(true);
    try {
      const r = await q(db.rpc("conciliacion_iniciar", {
        p_cuenta: Number(form.cuenta_id), p_desde: form.fecha_desde, p_hasta: form.fecha_hasta, p_saldo_banco: Number(form.saldo_banco),
      }));
      setConciliacion(r);
      await cargarItems(r.id);
    } catch (err) { setError(err.message); }
    finally { setCargando(false); }
  }

  async function marcar(ids, estado) {
    if (!ids.length) return;
    setError(""); setExito("");
    try {
      const n = await q(db.rpc("conciliacion_marcar_varios", { p_items: ids, p_estado: estado }));
      const set = new Set(ids);
      setItems((its) => its.map((i) => (set.has(i.id) ? { ...i, estado } : i)));
      setMarcados(new Set());
      setExito(`${n} movimiento${n === 1 ? "" : "s"} ${estado === "aclarado" ? "aclarado" : estado === "en_transito" ? "en tránsito" : "pendiente"}${n === 1 ? "" : "s"}.`);
    } catch (err) { setError(err.message); }
  }

  const vistos = items.filter((i) => !filtro || i.estado === filtro);
  const ingresos = vistos.filter((i) => Number(i.monto) >= 0);
  const egresos = vistos.filter((i) => Number(i.monto) < 0);
  const suma = (l) => l.reduce((s, i) => s + Number(i.monto), 0);
  const saldoBanco = Number(conciliacion?.saldo_banco ?? 0);
  const saldoSistema = Number(conciliacion?.saldo_sistema ?? 0);
  const diferencia = saldoBanco - saldoSistema;
  const sinAclarar = items.filter((i) => i.estado !== "aclarado");
  const elegidos = [...marcados];
  const montoElegido = items.filter((i) => marcados.has(i.id)).reduce((s, i) => s + Number(i.monto), 0);
  const cuenta = cuentas.find((c) => String(c.id) === String(form.cuenta_id));

  function alternar(id) {
    setMarcados((m) => { const n = new Set(m); n.has(id) ? n.delete(id) : n.add(id); return n; });
  }
  function alternarGrupo(lista, todos) {
    setMarcados((m) => { const n = new Set(m); lista.forEach((i) => (todos ? n.delete(i.id) : n.add(i.id))); return n; });
  }

  return (
    <>
      <Titulo antetitulo="Finanzas">Conciliación bancaria</Titulo>
      <MensajeError>{error}</MensajeError>
      {exito && <Aviso tono="ok">{exito}</Aviso>}

      <form onSubmit={iniciar} className="tarjeta mb-4 grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-[1fr_10rem_10rem_12rem_auto]">
        <Campo etiqueta="Cuenta">
          <select className="campo" value={form.cuenta_id} onChange={poner("cuenta_id")}>
            <option value="">Seleccione…</option>
            {cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
          </select>
        </Campo>
        <Campo etiqueta="Desde"><input type="date" className="campo" value={form.fecha_desde} onChange={poner("fecha_desde")} /></Campo>
        <Campo etiqueta="Hasta"><input type="date" className="campo" value={form.fecha_hasta} onChange={poner("fecha_hasta")} /></Campo>
        <Campo etiqueta="Saldo según el banco">
          <input className="campo tabular-nums" inputMode="decimal" value={form.saldo_banco} onChange={poner("saldo_banco")} placeholder="0.00" />
        </Campo>
        <div className="flex items-end"><button className="btn-primario w-full" disabled={cargando}>{cargando ? "Procesando…" : conciliacion ? "Actualizar" : "Iniciar"}</button></div>
      </form>

      {!conciliacion ? (
        <div className="tarjeta"><Vacio icono="banco" titulo="Elija la cuenta y el período">Escriba el saldo que dice el estado del banco y pulse Iniciar: salen todos los movimientos de la cuenta para cotejarlos.</Vacio></div>
      ) : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Saldo según sistema" valor={rd(saldoSistema)}
              detalle={`Al ${diaDe(form.fecha_hasta)} · empezó en ${rd(conciliacion.saldo_anterior)}`} />
            <Metrica titulo="Saldo según banco" valor={rd(saldoBanco)} detalle={cuenta?.nombre} />
            <Metrica titulo="Diferencia" valor={rd(Math.abs(diferencia))} tono={Math.abs(diferencia) < 0.005 ? "text-ok" : "text-error"}
              detalle={Math.abs(diferencia) < 0.005 ? "Cuadra" : diferencia > 0 ? "El banco tiene más que el sistema" : "El banco tiene menos que el sistema"} />
            <Metrica titulo="Por aclarar" valor={rd(suma(sinAclarar))} detalle={`${sinAclarar.length} de ${items.length} movimientos`} />
          </div>

          <section className="tarjeta mb-4 p-4 text-sm">
            <div className="grid gap-1 sm:grid-cols-4">
              <div><span className="text-suave">Saldo al empezar el período</span><div className="font-semibold tabular-nums">{rd(conciliacion.saldo_anterior)}</div></div>
              <div><span className="text-suave">+ Ingresos ({items.filter((i) => Number(i.monto) >= 0).length})</span><div className="font-semibold tabular-nums text-ok">{rd(suma(items.filter((i) => Number(i.monto) >= 0)))}</div></div>
              <div><span className="text-suave">− Egresos ({items.filter((i) => Number(i.monto) < 0).length})</span><div className="font-semibold tabular-nums text-error">{rd(Math.abs(suma(items.filter((i) => Number(i.monto) < 0))))}</div></div>
              <div><span className="text-suave">= Saldo según sistema</span><div className="font-semibold tabular-nums">{rd(saldoSistema)}</div></div>
            </div>
          </section>

          <div className="flex flex-wrap items-center justify-between gap-3">
            <Pildoras valor={filtro} onCambiar={(v) => { setFiltro(v); setMarcados(new Set()); }}
              opciones={[["", `Todos (${items.length})`], ...Object.entries(ESTADOS).map(([k, t]) => [k, `${t} (${items.filter((i) => i.estado === k).length})`])]} />
          </div>

          {elegidos.length > 0 && (
            <div className="sticky top-2 z-10 mb-4 flex flex-wrap items-center gap-3 rounded-md border border-zinc-900 bg-superficie px-4 py-3 text-sm shadow-sm">
              <span className="font-medium">{elegidos.length} seleccionado{elegidos.length === 1 ? "" : "s"} · <span className="tabular-nums">{rd(montoElegido)}</span></span>
              <div className="ml-auto flex flex-wrap gap-2">
                <button className="btn-primario py-1.5" onClick={() => marcar(elegidos, "aclarado")}><Icono nombre="ok" />Aclarar</button>
                <button className="btn-secundario py-1.5" onClick={() => marcar(elegidos, "en_transito")}>En tránsito</button>
                <button className="btn-secundario py-1.5" onClick={() => marcar(elegidos, "pendiente")}>Pendiente</button>
                <button className="btn-fantasma py-1.5" onClick={() => setMarcados(new Set())}>Quitar selección</button>
              </div>
            </div>
          )}

          {items.length === 0 ? (
            <div className="tarjeta"><Vacio icono="lista" titulo="Sin movimientos en el período">Esta cuenta no tiene cobros, gastos, transferencias, pagos ni reposiciones de caja chica entre esas fechas.</Vacio></div>
          ) : (
            <div className="grid gap-4 xl:grid-cols-2">
              <Grupo titulo="Ingresos" tono="text-ok" lista={ingresos} marcados={marcados} alternar={alternar} alternarGrupo={alternarGrupo} marcar={marcar} />
              <Grupo titulo="Egresos" tono="text-error" lista={egresos} marcados={marcados} alternar={alternar} alternarGrupo={alternarGrupo} marcar={marcar} />
            </div>
          )}
        </>
      )}
    </>
  );
}

function Grupo({ titulo, tono, lista, marcados, alternar, alternarGrupo, marcar }) {
  const todos = lista.length > 0 && lista.every((i) => marcados.has(i.id));
  const total = lista.reduce((s, i) => s + Number(i.monto), 0);
  return (
    <section className="tarjeta overflow-hidden">
      <header className="flex items-center gap-3 border-b border-borde bg-zinc-50 px-4 py-2.5">
        <input type="checkbox" className="size-4 accent-zinc-900" checked={todos} disabled={!lista.length}
          onChange={() => alternarGrupo(lista, todos)} aria-label={`Seleccionar todos los ${titulo.toLowerCase()}`} />
        <h3 className="font-semibold">{titulo}</h3>
        <span className="text-xs text-suave">{lista.length} movimiento{lista.length === 1 ? "" : "s"}</span>
        <span className={`ml-auto font-semibold tabular-nums ${tono}`}>{rd(Math.abs(total))}</span>
      </header>
      {lista.length === 0 ? <p className="px-4 py-6 text-center text-sm text-suave">Sin {titulo.toLowerCase()} con este filtro.</p> : (
        <table className="w-full text-sm">
          <tbody>
            {lista.map((i) => (
              <tr key={i.id} className={`border-b border-borde last:border-0 ${marcados.has(i.id) ? "bg-zinc-50" : ""}`}>
                <td className="w-10 px-4 py-2.5 align-top">
                  <input type="checkbox" className="size-4 accent-zinc-900" checked={marcados.has(i.id)} onChange={() => alternar(i.id)} aria-label={`Seleccionar ${i.documento_numero}`} />
                </td>
                <td className="py-2.5 pr-3 align-top">
                  <div className="font-medium">{i.descripcion || TIPOS[i.documento_tipo]}</div>
                  <div className="text-xs text-suave">{TIPOS[i.documento_tipo] ?? i.documento_tipo} <span className="font-mono">{i.documento_numero}</span> · {diaDe(i.fecha)}</div>
                </td>
                <td className={`whitespace-nowrap py-2.5 pr-3 text-right align-top font-semibold tabular-nums ${Number(i.monto) < 0 ? "text-error" : "text-ok"}`}>
                  {Number(i.monto) < 0 ? "−" : "+"}{rd(Math.abs(Number(i.monto)))}
                </td>
                <td className="py-2.5 pr-4 text-right align-top">
                  <button className={`whitespace-nowrap rounded px-2 py-0.5 text-xs font-medium ${TONO_ESTADO[i.estado]}`}
                    title="Clic: aclarar / volver a pendiente"
                    onClick={() => marcar([i.id], i.estado === "aclarado" ? "pendiente" : "aclarado")}>{ESTADOS[i.estado] ?? i.estado}</button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  );
}
