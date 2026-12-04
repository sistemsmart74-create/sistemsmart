import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { ir, useRuta } from "../lib/ruta";
import { METODOS, rd } from "../lib/formato";
import { Campo, Cargando, MensajeError, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

/** Formulario para registrar un pago a un proveedor. */
export function PagoProveedor() {
  const { puede } = useSesion();
  const { params } = useRuta();
  const [d, setD] = useState({ proveedores: [], cuentas: [], entradas: [] });
  const [f, setF] = useState({ proveedor: params.proveedor || "", monto: "", metodo: "efectivo", cuenta: "", referencia: "", notas: "" });
  const [aplicar, setAplicar] = useState([]);
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [cargando, setCargando] = useState(false);

  useEffect(() => {
    Promise.all([
      q(db.from("proveedores").select("id, nombre").eq("activo", true).order("nombre")),
      q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("tipo, nombre")),
    ]).then(([proveedores, cuentas]) => {
      setD({ ...d, proveedores, cuentas });
      if (cuentas.length > 0) setF((x) => ({ ...x, cuenta: String(cuentas[0].id) }));
    }).catch((e) => setError(e.message));
  }, []);

  useEffect(() => {
    if (!f.proveedor) return;
    q(db.from("vista_cxp").select("id: proveedor_id, entradas: entradas, saldo").eq("proveedor_id", Number(f.proveedor)))
      .then((resultado) => {
        if (resultado.length > 0) {
          q(db.from("entradas").select("id, numero, total:(select coalesce(sum(l.cantidad * c.costo_unitario), 0) from entradas_lineas l join entradas_costos c on c.linea_id = l.id where l.entrada_id = id), estado")
            .eq("proveedor_id", Number(f.proveedor))
            .eq("estado", "costeada")
            .order("numero"))
            .then((entradas) => setD((x) => ({ ...x, entradas })))
            .catch((e) => setError(e.message));
        }
      }).catch((e) => setError(e.message));
  }, [f.proveedor]);

  function elegirMetodo(m) {
    setF((x) => ({ ...x, metodo: m }));
    const c = d.cuentas.find((k) => k.tipo === (m === "efectivo" ? "caja" : "banco"));
    if (c) setF((x) => ({ ...x, cuenta: String(c.id) }));
  }

  async function guardar() {
    try {
      setError("");
      setCargando(true);
      if (!f.proveedor) throw new Error("Elija un proveedor");
      if (!f.monto || Number(f.monto) <= 0) throw new Error("El monto debe ser mayor que cero");
      if (!f.metodo) throw new Error("Elija cómo paga (efectivo, transferencia, tarjeta, cheque u otro)");

      const resultado = await db.rpc("pago_proveedor_registrar", {
        p_proveedor: Number(f.proveedor),
        p_monto: Number(f.monto),
        p_metodo: f.metodo,
        p_cuenta: f.cuenta ? Number(f.cuenta) : null,
        p_referencia: f.referencia || null,
        p_notas: f.notas || null,
        p_lineas: aplicar.length > 0 ? aplicar : null,
      });

      setExito(`Pago P-${String(resultado.numero).padStart(5, "0")} registrado. ${resultado.aplicado > 0 ? `Aplicado: ${rd(resultado.aplicado)}, ` : ""}A favor: ${rd(resultado.a_favor)}`);
      setTimeout(() => ir("/finanzas/cuentas-por-pagar"), 2000);
    } catch (e) {
      setError(e.message);
    } finally {
      setCargando(false);
    }
  }

  if (!puede("finanzas", "entradas")) return <Vacio titulo="No tiene permiso para registrar pagos" />;

  return (
    <>
      <Titulo antetitulo="Finanzas" volver="/finanzas/cuentas-por-pagar">Registrar pago a proveedor</Titulo>
      <MensajeError>{error}</MensajeError>
      {exito && <div className="mb-4 rounded-lg bg-ok/10 p-3 text-ok">{exito}</div>}
      <div className="tarjeta max-w-2xl space-y-4">
        <div>
          <label className="rotulo">Proveedor</label>
          <select className="campo w-full" value={f.proveedor} onChange={(e) => setF((x) => ({ ...x, proveedor: e.target.value }))}>
            <option value="">— Elegir —</option>
            {d.proveedores.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <div>
            <label className="rotulo">Monto</label>
            <input type="number" className="campo w-full" step="0.01" value={f.monto} onChange={(e) => setF((x) => ({ ...x, monto: e.target.value }))} />
          </div>
          <div>
            <label className="rotulo">Forma de pago</label>
            <div className="mt-1 flex gap-1">
              {Object.entries(METODOS).map(([k, v]) => (
                <button key={k} onClick={() => elegirMetodo(k)} className={`px-2 py-1 rounded text-xs font-medium transition ${f.metodo === k ? "bg-acento text-white" : "bg-zinc-100 text-zinc-700 hover:bg-zinc-200"}`}>
                  {v}
                </button>
              ))}
            </div>
          </div>
        </div>

        <div>
          <label className="rotulo">Cuenta destino</label>
          <select className="campo w-full" value={f.cuenta} onChange={(e) => setF((x) => ({ ...x, cuenta: e.target.value }))}>
            {d.cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre} ({c.tipo})</option>)}
          </select>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <div>
            <label className="rotulo">Referencia (opcional)</label>
            <input type="text" className="campo w-full" placeholder="Cheque, transf, voucher…" value={f.referencia} onChange={(e) => setF((x) => ({ ...x, referencia: e.target.value }))} />
          </div>
          <div>
            <label className="rotulo">Notas (opcional)</label>
            <input type="text" className="campo w-full" value={f.notas} onChange={(e) => setF((x) => ({ ...x, notas: e.target.value }))} />
          </div>
        </div>

        {f.proveedor && d.entradas.length > 0 && (
          <div>
            <label className="rotulo mb-2 block">Aplicar a entradas (opcional)</label>
            <div className="max-h-60 space-y-2 overflow-y-auto rounded border border-borde p-3">
              {d.entradas.map((e) => {
                const pendiente = e.total - (aplicar.find((a) => a.entrada_id === e.id)?.monto || 0);
                return (
                  <label key={e.id} className="flex items-center gap-2">
                    <input type="checkbox" checked={aplicar.some((a) => a.entrada_id === e.id)} onChange={(evt) => {
                      if (evt.target.checked) {
                        setAplicar((x) => [...x, { entrada_id: e.id, monto: Math.min(pendiente, Number(f.monto) || 0) }]);
                      } else {
                        setAplicar((x) => x.filter((a) => a.entrada_id !== e.id));
                      }
                    }} />
                    <span className="text-sm">O-{String(e.numero).padStart(5, "0")} (pendiente: {rd(pendiente)})</span>
                  </label>
                );
              })}
            </div>
          </div>
        )}

        <div className="flex justify-end gap-2 pt-4">
          <button className="btn-secundario" onClick={() => ir("/finanzas/cuentas-por-pagar")}>Cancelar</button>
          <button className="btn-primario" onClick={guardar} disabled={cargando || !f.proveedor || !f.monto}>
            {cargando ? "Guardando…" : "Registrar pago"}
          </button>
        </div>
      </div>
    </>
  );
}
