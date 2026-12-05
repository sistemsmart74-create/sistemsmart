import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { ir } from "../lib/ruta";
import { rd, fecha } from "../lib/formato";
import { Campo, Cargando, MensajeError, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

/** Gestión de caja chica. */
const CATEGORIAS_PREDEFINIDAS = [
  "Suministros",
  "Comida",
  "Transporte",
  "Servicios",
  "Otros"
];

export function CajaChica() {
  const { puede } = useSesion();
  const [cajas, setCajas] = useState(null);
  const [abierta, setAbierta] = useState(null);
  const [movimientos, setMovimientos] = useState([]);
  const [cuentas, setCuentas] = useState([]);
  const [form, setForm] = useState({ tipo: "abrir", monto: "", categoria: "", descripcion: "", metodo: "efectivo", cuenta: "", referencia: "" });
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [cargando, setCargando] = useState(false);

  useEffect(() => {
    cargar();
  }, []);

  async function cargar() {
    try {
      setError("");
      const [cajas, mov, ctas] = await Promise.all([
        q(db.from("cajas_chicas").select("*").order("id", { ascending: false })),
        q(db.from("cajas_chicas_movimientos").select("*").order("fecha", { ascending: false }).order("id", { ascending: false }).limit(50)),
        q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("tipo").order("nombre")),
      ]);
      setCajas(cajas);
      setMovimientos(mov);
      setCuentas(ctas);
      const abiertaNow = cajas.find((c) => c.estado === "abierta");
      setAbierta(abiertaNow);
      // Si hay caja abierta, cambiar a "egreso" por defecto; si no, a "abrir"
      setForm((x) => ({
        ...x,
        tipo: abiertaNow ? "egreso" : "abrir",
        cuenta: ctas.length > 0 ? String(ctas[0].id) : ""
      }));
    } catch (e) {
      setError(e.message);
    }
  }

  async function guardar() {
    try {
      setError("");
      setExito("");
      setCargando(true);

      if (form.tipo === "abrir") {
        if (!form.monto || Number(form.monto) <= 0) throw new Error("Ingrese un monto mayor que cero");
        const result = await db.rpc("caja_chica_abrir", { p_monto_inicial: Number(form.monto) });
        setExito(`Caja chica CC-${String(result.numero).padStart(5, "0")} abierta con ${rd(form.monto)}`);
        setForm({ tipo: "abrir", monto: "", categoria: "", descripcion: "" });
        await cargar();
      } else if (form.tipo === "egreso") {
        if (!abierta) throw new Error("No hay caja chica abierta");
        if (!form.categoria) throw new Error("Seleccione la categoría");
        if (form.categoria === "otra" && !form.categoria_custom) throw new Error("Especifique la categoría personalizada");
        if (!form.descripcion) throw new Error("Ingrese la descripción");
        if (!form.monto || Number(form.monto) <= 0) throw new Error("Ingrese un monto mayor que cero");

        const categoriaFinal = form.categoria === "otra" ? form.categoria_custom : form.categoria;

        await db.rpc("caja_chica_egreso", {
          p_caja: abierta.id,
          p_categoria: categoriaFinal,
          p_descripcion: form.descripcion,
          p_monto: Number(form.monto),
        });
        setExito("Egreso registrado");
        setForm({ tipo: "abrir", monto: "", categoria: "", descripcion: "", categoria_custom: "" });
        await cargar();
      } else if (form.tipo === "reponer") {
        if (!abierta) throw new Error("No hay caja chica abierta");
        if (!form.metodo) throw new Error("Seleccione el método de reposición");
        if (form.metodo !== "efectivo" && !form.cuenta) throw new Error("Seleccione la cuenta bancaria");

        const monto_gastado = movimientos.filter((m) => m.tipo === "egreso" && m.caja_id === abierta.id).reduce((s, m) => s + Number(m.monto), 0);
        const saldo_restante = abierta.monto_inicial - monto_gastado;
        const monto_reposicion = Number(form.monto) || 0;

        if (monto_reposicion <= 0) throw new Error("El monto de reposición debe ser mayor que cero");
        if (monto_reposicion + saldo_restante > abierta.monto_inicial) {
          throw new Error(`La reposición (${rd(monto_reposicion)}) + saldo restante (${rd(saldo_restante)}) no puede exceder el monto inicial (${rd(abierta.monto_inicial)})`);
        }

        const result = await db.rpc("caja_chica_reponer", { p_caja: abierta.id });
        setExito(`Caja chica cerrada. Gastado: ${rd(result.gastado)}, Saldo: ${rd(result.saldo)}`);
        setForm({ tipo: "abrir", monto: "", categoria: "", descripcion: "", categoria_custom: "", metodo: "efectivo", cuenta: "", referencia: "" });
        await cargar();
      }
    } catch (e) {
      setError(e.message);
    } finally {
      setCargando(false);
    }
  }

  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para gestionar caja chica" />;

  const monto_gastado = movimientos.filter((m) => m.tipo === "egreso" && m.caja_id === abierta?.id).reduce((s, m) => s + Number(m.monto), 0);
  const saldo = abierta ? abierta.monto_inicial - monto_gastado : 0;

  return (
    <>
      <Titulo antetitulo="Finanzas">Caja chica</Titulo>
      <MensajeError>{error}</MensajeError>
      {exito && <div className="mb-4 rounded-lg bg-ok/10 p-3 text-ok">{exito}</div>}

      <div className="mb-6 grid gap-3 sm:grid-cols-3">
        {abierta ? (
          <>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Monto inicial</div>
              <div className="text-xl font-bold">{rd(abierta.monto_inicial)}</div>
            </div>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Gastado</div>
              <div className="text-xl font-bold">{rd(monto_gastado)}</div>
            </div>
            <div className="rounded-lg border border-ok/30 bg-ok/5 p-4">
              <div className="text-xs text-suave">Saldo</div>
              <div className="text-xl font-bold text-ok">{rd(saldo)}</div>
            </div>
          </>
        ) : (
          <div className="text-sm text-suave">No hay caja chica abierta</div>
        )}
      </div>

      <div className="grid gap-6 lg:grid-cols-2">
        <div className="tarjeta space-y-4">
          <h3 className="font-semibold">Operación</h3>
          <div>
            <label className="rotulo">Tipo</label>
            <select className="campo w-full" value={form.tipo} onChange={(e) => setForm((x) => ({ ...x, tipo: e.target.value }))}>
              {!abierta && <option value="abrir">Abrir caja chica</option>}
              {abierta && <option value="egreso">Registrar egreso</option>}
              {abierta && <option value="reponer">Reponer (cerrar)</option>}
            </select>
          </div>

          {form.tipo === "abrir" && (
            <div>
              <label className="rotulo">Monto inicial</label>
              <input type="number" className="campo w-full" step="0.01" value={form.monto} onChange={(e) => setForm((x) => ({ ...x, monto: e.target.value }))} placeholder="1000.00" />
            </div>
          )}

          {form.tipo === "reponer" && (
            <>
              <div>
                <label className="rotulo">Método de reposición</label>
                <select className="campo w-full" value={form.metodo} onChange={(e) => setForm((x) => ({ ...x, metodo: e.target.value }))}>
                  <option value="">Seleccione...</option>
                  <option value="efectivo">Efectivo</option>
                  <option value="cheque">Cheque</option>
                  <option value="transferencia">Transferencia</option>
                </select>
              </div>
              {form.metodo !== "efectivo" && (
                <div>
                  <label className="rotulo">Cuenta bancaria destino</label>
                  <select className="campo w-full" value={form.cuenta} onChange={(e) => setForm((x) => ({ ...x, cuenta: e.target.value }))}>
                    <option value="">Seleccione...</option>
                    {cuentas.filter((c) => c.tipo === "banco").map((c) => (
                      <option key={c.id} value={c.id}>{c.nombre}</option>
                    ))}
                  </select>
                </div>
              )}
              <div>
                <label className="rotulo">Monto a reponer</label>
                <input type="number" className="campo w-full" step="0.01" value={form.monto} onChange={(e) => setForm((x) => ({ ...x, monto: e.target.value }))} placeholder="0.00" />
                <div className="mt-1 text-xs text-suave">
                  Gastado: {rd(movimientos.filter((m) => m.tipo === "egreso" && m.caja_id === abierta?.id).reduce((s, m) => s + Number(m.monto), 0))} ·
                  Restante: {rd(abierta ? abierta.monto_inicial - movimientos.filter((m) => m.tipo === "egreso" && m.caja_id === abierta.id).reduce((s, m) => s + Number(m.monto), 0) : 0)}
                </div>
              </div>
              {form.metodo === "cheque" && (
                <div>
                  <label className="rotulo">Referencia cheque (opcional)</label>
                  <input type="text" className="campo w-full" value={form.referencia} onChange={(e) => setForm((x) => ({ ...x, referencia: e.target.value }))} placeholder="Nº de cheque" />
                </div>
              )}
            </>
          )}

          {form.tipo === "egreso" && (
            <>
              <div>
                <label className="rotulo">Categoría</label>
                <select className="campo w-full" value={form.categoria} onChange={(e) => setForm((x) => ({ ...x, categoria: e.target.value }))}>
                  <option value="">Seleccione...</option>
                  {CATEGORIAS_PREDEFINIDAS.map((cat) => (
                    <option key={cat} value={cat}>{cat}</option>
                  ))}
                  <option value="otra">Otra (personalizada)</option>
                </select>
              </div>
              {form.categoria === "otra" && (
                <div>
                  <label className="rotulo">Especificar categoría</label>
                  <input type="text" className="campo w-full" value={form.categoria_custom || ""} onChange={(e) => setForm((x) => ({ ...x, categoria_custom: e.target.value }))} placeholder="Ej: Mantenimiento, Capacitación" />
                </div>
              )}
              <div>
                <label className="rotulo">Descripción</label>
                <input type="text" className="campo w-full" value={form.descripcion} onChange={(e) => setForm((x) => ({ ...x, descripcion: e.target.value }))} placeholder="Papel A4, almuerzo del equipo, etc." />
              </div>
              <div>
                <label className="rotulo">Monto</label>
                <input type="number" className="campo w-full" step="0.01" value={form.monto} onChange={(e) => setForm((x) => ({ ...x, monto: e.target.value }))} placeholder="50.00" />
              </div>
            </>
          )}

          <div className="flex justify-end gap-2 pt-4">
            <button className="btn-primario" onClick={guardar} disabled={cargando}>
              {cargando ? "Procesando…" : form.tipo === "abrir" ? "Abrir" : form.tipo === "egreso" ? "Registrar egreso" : "Reponer"}
            </button>
          </div>
        </div>

        <div className="tarjeta space-y-4">
          <h3 className="font-semibold">Movimientos {abierta ? "de esta caja" : "recientes"}</h3>
          {!cajas ? (
            <Cargando />
          ) : (
            (() => {
              const movsFiltrados = abierta
                ? movimientos.filter(m => m.caja_id === abierta.id)
                : movimientos;
              return movsFiltrados.length === 0 ? (
                <Vacio icono="lista" titulo="Sin movimientos" />
              ) : (
                <div className="max-h-96 space-y-2 overflow-y-auto text-sm">
                  {movsFiltrados.slice(0, 20).map((m) => (
                    <div key={m.id} className="flex items-center justify-between border-b border-borde pb-2 last:border-0">
                      <div>
                        <div className="font-medium">{m.categoria || "Reposición"}: {m.descripcion}</div>
                        <div className="text-xs text-suave">{fecha(m.fecha)}</div>
                      </div>
                      <div className={`font-semibold ${m.tipo === "egreso" ? "text-error" : "text-ok"}`}>
                        {m.tipo === "egreso" ? "−" : "+"}{rd(m.monto)}
                      </div>
                    </div>
                  ))}
                </div>
              );
            })()
          )}
        </div>
      </div>
    </>
  );
}
