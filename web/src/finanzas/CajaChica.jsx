import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { rd, fecha } from "../lib/formato";
import { Cargando, MensajeError, Titulo, Vacio } from "../lib/ui";

/** Caja chica como fondo fijo: apertura (solo admin), egresos y reposición del faltante. */
const CATEGORIAS_PREDEFINIDAS = ["Suministros", "Comida", "Transporte", "Servicios", "Otros"];
const VACIO = { tipo: "", monto: "", categoria: "", categoria_custom: "", descripcion: "", metodo: "efectivo", cuenta: "", referencia: "" };
const ENTRA = { apertura: true, reposicion: true };

export function CajaChica() {
  const { puede, perfil } = useSesion();
  const esAdmin = !!perfil?.es_admin;
  const [cajas, setCajas] = useState(null);
  const [abierta, setAbierta] = useState(null);
  const [movimientos, setMovimientos] = useState([]);
  const [cuentas, setCuentas] = useState([]);
  const [form, setForm] = useState(VACIO);
  const [error, setError] = useState("");
  const [exito, setExito] = useState("");
  const [cargando, setCargando] = useState(false);
  const [corrige, setCorrige] = useState(null); // { id, accion: 'editar' | 'anular', categoria, descripcion, monto, motivo }

  useEffect(() => { cargar(); }, []);

  const suma = (tipo) => movimientos.filter((m) => m.tipo === tipo && !m.anulado).reduce((s, m) => s + Number(m.monto), 0);
  const fondo = abierta ? Number(abierta.monto_inicial) : 0;
  const gastado = suma("egreso");
  const saldo = abierta ? fondo - gastado + suma("reposicion") : 0;
  const faltante = Math.max(0, Math.round((fondo - saldo) * 100) / 100);

  const tipos = [
    esAdmin && { v: "apertura", t: abierta ? "Apertura (cambiar el fondo)" : "Apertura" },
    abierta && puede("gastos") && { v: "egreso", t: "Registrar egreso" },
    abierta && puede("finanzas") && { v: "reponer", t: "Reponer" },
  ].filter(Boolean);

  async function cargar(tipo) {
    try {
      setError("");
      const [lista, ctas] = await Promise.all([
        q(db.from("cajas_chicas").select("*").order("id", { ascending: false })),
        q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("tipo").order("nombre")),
      ]);
      const ab = lista.find((c) => c.estado === "abierta") || null;
      const mov = ab
        ? await q(db.from("cajas_chicas_movimientos").select("*").eq("caja_id", ab.id).order("creado_en", { ascending: false }).order("id", { ascending: false }))
        : await q(db.from("cajas_chicas_movimientos").select("*").order("creado_en", { ascending: false }).order("id", { ascending: false }).limit(20));
      setCajas(lista);
      setAbierta(ab);
      setMovimientos(mov);
      setCuentas(ctas);
      elegirTipo(tipo || (ab ? (puede("gastos") ? "egreso" : "reponer") : "apertura"), ab, mov);
    } catch (e) {
      setError(e.message);
    }
  }

  /** Cambia el tipo y propone el monto: el fondo actual en Apertura, el faltante en Reponer. */
  function elegirTipo(tipo, ab = abierta, mov = movimientos) {
    const s = (t) => mov.filter((m) => m.tipo === t && !m.anulado).reduce((x, m) => x + Number(m.monto), 0);
    const f = ab ? Number(ab.monto_inicial) : 0;
    const falta = ab ? Math.max(0, Math.round((s("egreso") - s("reposicion")) * 100) / 100) : 0;
    const monto = tipo === "apertura" && ab ? String(f) : tipo === "reponer" && falta > 0 ? String(falta) : "";
    setForm({ ...VACIO, tipo, monto });
  }

  const cambia = (k) => (e) => setForm((x) => ({ ...x, [k]: e.target.value }));

  async function guardar() {
    setError("");
    setExito("");
    const monto = Number(form.monto);
    try {
      setCargando(true);
      if (form.tipo === "apertura") {
        if (!(monto > 0)) throw new Error("Ingrese un monto mayor que cero");
        if (abierta) {
          await q(db.rpc("caja_chica_fondo", { p_caja: abierta.id, p_monto: monto }));
          setExito(`Fondo de la caja chica cambiado a ${rd(monto)}`);
        } else {
          const r = await q(db.rpc("caja_chica_abrir", { p_monto_inicial: monto }));
          setExito(`Caja chica CC-${String(r.numero).padStart(5, "0")} abierta con ${rd(monto)}`);
        }
      } else if (form.tipo === "egreso") {
        const categoria = form.categoria === "otra" ? form.categoria_custom.trim() : form.categoria;
        if (!categoria) throw new Error("Seleccione la categoría");
        if (!form.descripcion.trim()) throw new Error("Ingrese la descripción");
        if (!(monto > 0)) throw new Error("Ingrese un monto mayor que cero");
        await q(db.rpc("caja_chica_egreso", { p_caja: abierta.id, p_categoria: categoria, p_descripcion: form.descripcion, p_monto: monto }));
        setExito("Egreso registrado");
      } else if (form.tipo === "reponer") {
        if (!(monto > 0)) throw new Error("El monto de reposición debe ser mayor que cero");
        const r = await q(db.rpc("caja_chica_reponer", {
          p_caja: abierta.id, p_monto: monto, p_metodo: form.metodo,
          p_cuenta: form.cuenta ? Number(form.cuenta) : null, p_referencia: form.referencia || null,
        }));
        setExito(`Reposición de ${rd(r.monto)} registrada. Saldo: ${rd(r.saldo)}`);
      }
      await cargar(form.tipo);
    } catch (e) {
      setError(e.message);
    } finally {
      setCargando(false);
    }
  }

  async function corregir() {
    setError("");
    setExito("");
    try {
      setCargando(true);
      if (!corrige.motivo.trim()) throw new Error("Escriba el motivo de la corrección");
      if (corrige.accion === "editar") {
        await q(db.rpc("caja_chica_movimiento_editar", {
          p_mov: corrige.id, p_categoria: corrige.categoria || null, p_descripcion: corrige.descripcion,
          p_monto: Number(corrige.monto), p_motivo: corrige.motivo,
        }));
        setExito("Movimiento corregido");
      } else {
        await q(db.rpc("caja_chica_movimiento_anular", { p_mov: corrige.id, p_motivo: corrige.motivo }));
        setExito("Movimiento anulado");
      }
      setCorrige(null);
      await cargar(form.tipo);
    } catch (e) {
      setError(e.message);
    } finally {
      setCargando(false);
    }
  }

  const cambiaC = (k) => (e) => setCorrige((x) => ({ ...x, [k]: e.target.value }));
  const corregible = (m) => abierta && puede("finanzas") && !m.anulado && (m.tipo === "egreso" || m.tipo === "reposicion");

  if (!puede("finanzas", "gastos")) return <Vacio titulo="No tiene permiso para gestionar caja chica" />;

  const cuentasMetodo = cuentas.filter((c) => (form.metodo === "efectivo" ? c.tipo === "caja" : c.tipo === "banco"));

  return (
    <>
      <Titulo antetitulo="Finanzas">Caja chica</Titulo>
      <MensajeError>{error}</MensajeError>
      {exito && <div className="mb-4 rounded-lg bg-ok/10 p-3 text-ok">{exito}</div>}

      <div className="mb-6 grid gap-3 sm:grid-cols-4">
        {abierta ? (
          <>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Fondo</div>
              <div className="text-xl font-bold">{rd(fondo)}</div>
            </div>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Gastado</div>
              <div className="text-xl font-bold">{rd(gastado)}</div>
            </div>
            <div className="rounded-lg border border-borde p-4">
              <div className="text-xs text-suave">Faltante por reponer</div>
              <div className={`text-xl font-bold ${faltante > 0 ? "text-error" : ""}`}>{rd(faltante)}</div>
            </div>
            <div className="rounded-lg border border-ok/30 bg-ok/5 p-4">
              <div className="text-xs text-suave">Saldo</div>
              <div className="text-xl font-bold text-ok">{rd(saldo)}</div>
            </div>
          </>
        ) : (
          <div className="text-sm text-suave sm:col-span-4">
            No hay caja chica abierta.{!esAdmin && " El administrador debe hacer la apertura."}
          </div>
        )}
      </div>

      <div className="grid gap-6 lg:grid-cols-2">
        <div className="tarjeta space-y-4">
          <h3 className="font-semibold">Operación</h3>
          {tipos.length === 0 ? (
            <div className="text-sm text-suave">No hay operaciones disponibles para usted.</div>
          ) : (
            <>
              <div>
                <label className="rotulo">Tipo</label>
                <select className="campo w-full" value={form.tipo} onChange={(e) => elegirTipo(e.target.value)}>
                  {!tipos.some((t) => t.v === form.tipo) && <option value="">Seleccione...</option>}
                  {tipos.map((t) => <option key={t.v} value={t.v}>{t.t}</option>)}
                </select>
              </div>

              {form.tipo === "apertura" && (
                <div>
                  <label className="rotulo">{abierta ? "Nuevo monto del fondo" : "Monto del fondo"}</label>
                  <input type="number" className="campo w-full" step="0.01" min="0" value={form.monto} onChange={cambia("monto")} placeholder="20000.00" />
                  <div className="mt-1 text-xs text-suave">
                    {abierta
                      ? `Fondo actual: ${rd(fondo)}. La diferencia se suma (o se resta) al saldo de la caja.`
                      : "Solo el administrador hace la apertura de la caja chica."}
                  </div>
                </div>
              )}

              {form.tipo === "egreso" && (
                <>
                  <div>
                    <label className="rotulo">Categoría</label>
                    <select className="campo w-full" value={form.categoria} onChange={cambia("categoria")}>
                      <option value="">Seleccione...</option>
                      {CATEGORIAS_PREDEFINIDAS.map((cat) => <option key={cat} value={cat}>{cat}</option>)}
                      <option value="otra">Otra (personalizada)</option>
                    </select>
                  </div>
                  {form.categoria === "otra" && (
                    <div>
                      <label className="rotulo">Especificar categoría</label>
                      <input type="text" className="campo w-full" value={form.categoria_custom} onChange={cambia("categoria_custom")} placeholder="Ej: Mantenimiento, Capacitación" />
                    </div>
                  )}
                  <div>
                    <label className="rotulo">Descripción</label>
                    <input type="text" className="campo w-full" value={form.descripcion} onChange={cambia("descripcion")} placeholder="Papel A4, almuerzo del equipo, etc." />
                  </div>
                  <div>
                    <label className="rotulo">Monto</label>
                    <input type="number" className="campo w-full" step="0.01" min="0" value={form.monto} onChange={cambia("monto")} placeholder="50.00" />
                    <div className="mt-1 text-xs text-suave">Saldo disponible: {rd(saldo)}</div>
                  </div>
                </>
              )}

              {form.tipo === "reponer" && (
                faltante <= 0 ? (
                  <div className="text-sm text-suave">La caja está completa: no hay nada que reponer.</div>
                ) : (
                  <>
                    <div>
                      <label className="rotulo">Método de reposición</label>
                      <select className="campo w-full" value={form.metodo} onChange={(e) => setForm((x) => ({ ...x, metodo: e.target.value, cuenta: "" }))}>
                        <option value="efectivo">Efectivo</option>
                        <option value="cheque">Cheque</option>
                        <option value="transferencia">Transferencia</option>
                      </select>
                    </div>
                    <div>
                      <label className="rotulo">Sale de (opcional)</label>
                      <select className="campo w-full" value={form.cuenta} onChange={cambia("cuenta")}>
                        <option value="">Sin indicar (la primera caja)</option>
                        {cuentasMetodo.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                      </select>
                    </div>
                    {form.metodo !== "efectivo" && (
                      <div>
                        <label className="rotulo">Referencia (opcional)</label>
                        <input type="text" className="campo w-full" value={form.referencia} onChange={cambia("referencia")}
                          placeholder={form.metodo === "cheque" ? "Nº de cheque" : "Nº de transferencia"} />
                      </div>
                    )}
                    <div>
                      <label className="rotulo">Monto a reponer</label>
                      <input type="number" className="campo w-full" step="0.01" min="0" max={faltante} value={form.monto} onChange={cambia("monto")} />
                      <div className="mt-1 flex flex-wrap items-center gap-2 text-xs text-suave">
                        <span>Recomendado: el faltante, {rd(faltante)} (así el saldo vuelve a {rd(fondo)}).</span>
                        {Number(form.monto) !== faltante && (
                          <button type="button" className="underline" onClick={() => setForm((x) => ({ ...x, monto: String(faltante) }))}>
                            Usar el faltante
                          </button>
                        )}
                      </div>
                    </div>
                  </>
                )
              )}

              <div className="flex justify-end gap-2 pt-4">
                <button className="btn-primario" onClick={guardar}
                  disabled={cargando || !form.tipo || (form.tipo === "reponer" && faltante <= 0)}>
                  {cargando ? "Procesando…"
                    : form.tipo === "apertura" ? (abierta ? "Cambiar el fondo" : "Abrir la caja")
                    : form.tipo === "egreso" ? "Registrar egreso" : "Reponer"}
                </button>
              </div>
            </>
          )}
        </div>

        <div className="tarjeta space-y-4">
          <h3 className="font-semibold">Movimientos {abierta ? `de la caja CC-${String(abierta.numero).padStart(5, "0")}` : "recientes"}</h3>
          {!cajas ? (
            <Cargando />
          ) : movimientos.length === 0 ? (
            <Vacio icono="lista" titulo="Sin movimientos" />
          ) : (
            <div className="max-h-96 space-y-2 overflow-y-auto text-sm">
              {movimientos.map((m) => (
                <div key={m.id} className="border-b border-borde pb-2 last:border-0">
                  <div className="flex items-center justify-between gap-3">
                    <div className={m.anulado ? "text-suave line-through" : ""}>
                      <div className="font-medium">{m.categoria ? `${m.categoria}: ${m.descripcion}` : m.descripcion}</div>
                      <div className="text-xs text-suave no-underline">
                        {fecha(m.creado_en || m.fecha)}
                        {m.editado && !m.anulado && " · corregido"}
                        {m.anulado && " · anulado"}
                      </div>
                    </div>
                    <div className="flex items-center gap-3">
                      <div className={`font-semibold ${m.anulado ? "text-suave line-through" : ENTRA[m.tipo] ? "text-ok" : "text-error"}`}>
                        {ENTRA[m.tipo] ? "+" : "−"}{rd(m.monto)}
                      </div>
                      {corregible(m) && corrige?.id !== m.id && (
                        <div className="flex gap-2 text-xs">
                          <button type="button" className="underline"
                            onClick={() => setCorrige({ id: m.id, tipo: m.tipo, accion: "editar", categoria: m.categoria || "", descripcion: m.descripcion, monto: String(m.monto), motivo: "" })}>
                            Editar
                          </button>
                          <button type="button" className="text-error underline"
                            onClick={() => setCorrige({ id: m.id, tipo: m.tipo, accion: "anular", motivo: "" })}>
                            Anular
                          </button>
                        </div>
                      )}
                    </div>
                  </div>
                  {corrige?.id === m.id && (
                    <div className="mt-2 space-y-2 rounded-lg border border-borde p-3">
                      {corrige.accion === "editar" && (
                        <>
                          {corrige.tipo === "egreso" && (
                            <div>
                              <label className="rotulo">Categoría</label>
                              <input type="text" className="campo w-full" list="cc-categorias" value={corrige.categoria} onChange={cambiaC("categoria")} />
                            </div>
                          )}
                          <div>
                            <label className="rotulo">Descripción</label>
                            <input type="text" className="campo w-full" value={corrige.descripcion} onChange={cambiaC("descripcion")} />
                          </div>
                          <div>
                            <label className="rotulo">Monto</label>
                            <input type="number" className="campo w-full" step="0.01" min="0" value={corrige.monto} onChange={cambiaC("monto")} />
                          </div>
                        </>
                      )}
                      <div>
                        <label className="rotulo">{corrige.accion === "editar" ? "Motivo de la corrección" : "Motivo de la anulación"}</label>
                        <input type="text" className="campo w-full" value={corrige.motivo} onChange={cambiaC("motivo")} placeholder="Ej: se digitó mal el monto, estaba duplicado" />
                      </div>
                      <div className="flex justify-end gap-2">
                        <button type="button" className="btn-secundario" onClick={() => setCorrige(null)} disabled={cargando}>Cancelar</button>
                        <button type="button" className="btn-primario" onClick={corregir} disabled={cargando}>
                          {cargando ? "Procesando…" : corrige.accion === "editar" ? "Guardar corrección" : "Anular movimiento"}
                        </button>
                      </div>
                    </div>
                  )}
                </div>
              ))}
              <datalist id="cc-categorias">
                {CATEGORIAS_PREDEFINIDAS.map((c) => <option key={c} value={c} />)}
              </datalist>
            </div>
          )}
        </div>
      </div>
    </>
  );
}
