import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { rd, fecha } from "../lib/formato";
import { Cargando, MensajeError, Titulo, Vacio } from "../lib/ui";

export function Conciliacion() {
  const { puede } = useSesion();
  const [cuentas, setCuentas] = useState([]);
  const [conciliacion, setConciliacion] = useState(null);
  const [items, setItems] = useState([]);
  const [form, setForm] = useState({ cuenta_id: "", saldo_banco: "", periodo: "" });
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [cargando, setCargando] = useState(false);

  useEffect(() => {
    cargarCuentas();
    inicializarPeriodo();
  }, []);

  function inicializarPeriodo() {
    const hoy = new Date();
    const ano = hoy.getFullYear();
    const mes = String(hoy.getMonth() + 1).padStart(2, "0");
    setForm((x) => ({ ...x, periodo: `${ano}-${mes}` }));
  }

  async function cargarCuentas() {
    try {
      const ctas = await q(db.from("cuentas").select("*").order("nombre"));
      setCuentas(ctas);
    } catch (e) {
      setError(e.message);
    }
  }

  async function iniciarConciliacion() {
    try {
      setError("");
      setExito("");
      setCargando(true);

      if (!form.cuenta_id) throw new Error("Seleccione una cuenta");
      if (!form.saldo_banco || Number(form.saldo_banco) < 0) throw new Error("Ingrese el saldo según el banco");
      if (!form.periodo) throw new Error("Ingrese el período");

      const result = await db.rpc("conciliacion_iniciar", {
        p_cuenta: Number(form.cuenta_id),
        p_saldo_banco: Number(form.saldo_banco),
        p_periodo: form.periodo,
      });

      setConciliacion(result);
      setExito(`Conciliación iniciada. Diferencia: ${rd(result.diferencia || 0)}`);

      // Cargar items
      const its = await q(
        db.from("conciliacion_items")
          .select("*")
          .eq("conciliacion_id", result.id)
          .order("fecha desc")
      );
      setItems(its);
    } catch (e) {
      setError(e.message);
    } finally {
      setCargando(false);
    }
  }

  async function marcarItem(itemId, nuevoEstado) {
    try {
      setError("");
      await db.rpc("conciliacion_marcar", { p_item: itemId, p_estado: nuevoEstado });
      setItems((its) => its.map((i) => (i.id === itemId ? { ...i, estado: nuevoEstado } : i)));
      setExito("Item actualizado");
    } catch (e) {
      setError(e.message);
    }
  }

  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para conciliaciones" />;

  const diferencia = conciliacion ? (conciliacion.saldo_banco || 0) - conciliacion.saldo_sistema : 0;
  const itemsPendientes = items.filter((i) => i.estado !== "aclarado");
  const montoPendiente = itemsPendientes.reduce((s, i) => s + Number(i.monto), 0);

  return (
    <>
      <Titulo antetitulo="Finanzas">Conciliación bancaria</Titulo>
      <MensajeError>{error}</MensajeError>
      {exito && <div className="mb-4 rounded-lg bg-ok/10 p-3 text-ok">{exito}</div>}

      <div className="mb-6 grid gap-3 sm:grid-cols-4">
        {conciliacion && (
          <>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Saldo según sistema</div>
              <div className="text-xl font-bold">{rd(conciliacion.saldo_sistema || 0)}</div>
            </div>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Saldo según banco</div>
              <div className="text-xl font-bold">{rd(conciliacion.saldo_banco || 0)}</div>
            </div>
            <div className={`rounded-lg border p-4 ${diferencia === 0 ? "border-ok bg-ok/5" : "border-error bg-error/5"}`}>
              <div className="text-xs text-suave">Diferencia</div>
              <div className={`text-xl font-bold ${diferencia === 0 ? "text-ok" : "text-error"}`}>
                {rd(Math.abs(diferencia))} {diferencia > 0 ? "(Falta)" : diferencia < 0 ? "(Sobra)" : ""}
              </div>
            </div>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Por aclarar</div>
              <div className="text-xl font-bold">{rd(montoPendiente)}</div>
            </div>
          </>
        )}
      </div>

      <div className="grid gap-6 lg:grid-cols-3">
        <div className="tarjeta space-y-4 lg:col-span-1">
          <h3 className="font-semibold">Nueva conciliación</h3>
          <div>
            <label className="rotulo">Cuenta</label>
            <select
              className="campo w-full"
              value={form.cuenta_id}
              onChange={(e) => setForm((x) => ({ ...x, cuenta_id: e.target.value }))}
            >
              <option value="">Seleccione...</option>
              {cuentas.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.nombre}
                </option>
              ))}
            </select>
          </div>

          <div>
            <label className="rotulo">Período</label>
            <input
              type="month"
              className="campo w-full"
              value={form.periodo}
              onChange={(e) => setForm((x) => ({ ...x, periodo: e.target.value }))}
            />
          </div>

          <div>
            <label className="rotulo">Saldo según el banco</label>
            <input
              type="number"
              className="campo w-full"
              step="0.01"
              value={form.saldo_banco}
              onChange={(e) => setForm((x) => ({ ...x, saldo_banco: e.target.value }))}
              placeholder="0.00"
            />
          </div>

          <button className="btn-primario w-full" onClick={iniciarConciliacion} disabled={cargando}>
            {cargando ? "Procesando…" : "Iniciar"}
          </button>
        </div>

        <div className="tarjeta space-y-4 lg:col-span-2">
          <h3 className="font-semibold">Items de movimientos</h3>
          {!conciliacion ? (
            <Vacio icono="lista" titulo="Seleccione una cuenta" desc="Inicie una conciliación para ver los movimientos" />
          ) : items.length === 0 ? (
            <Vacio icono="lista" titulo="Sin movimientos" />
          ) : (
            <div className="max-h-96 space-y-2 overflow-y-auto">
              {items.map((item) => (
                <div
                  key={item.id}
                  className={`flex items-center justify-between gap-3 rounded-lg border p-3 ${
                    item.estado === "aclarado" ? "border-ok bg-ok/5" : "border-borde"
                  }`}
                >
                  <div className="flex-1 text-sm">
                    <div className="font-medium">{item.documento_id || item.tipo}</div>
                    <div className="text-xs text-suave">{fecha(item.fecha)}</div>
                  </div>
                  <div className="font-semibold">{rd(item.monto)}</div>
                  <select
                    className="campo text-xs"
                    value={item.estado}
                    onChange={(e) => marcarItem(item.id, e.target.value)}
                  >
                    <option value="pendiente">Pendiente</option>
                    <option value="aclarado">Aclarado</option>
                    <option value="en_transito">En tránsito</option>
                  </select>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </>
  );
}
