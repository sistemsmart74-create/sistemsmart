import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { fecha, nombreCalidad, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Pildoras, Titulo, Vacio, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";
import { codigoCliente } from "../clientes/Clientes";
import { AgregarPiezas, ElegirCliente } from "../conduces/NuevoConduce";
import { nombreCorto, useAlmacenes } from "../inventario/almacenes";

// PEDIDO (PD, tabla `pedidos`, 0029/0033): el vendedor pone cliente y piezas (borrador) → «Aplicar»
// retiene en el PRINCIPAL lo que hay ahí y pide el resto por transferencia (TR con el mismo número)
// a otro almacén. Recibida la transferencia, «Generar conduce». Con la opción `ordenes`
// (superusuario) todo conduce sale de aquí.

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();
export const ESTADO_TR = { en_proceso: "En proceso", en_camino: "En camino", recibida: "Recibida", anulada: "Anulada" };

/** Qué le toca al pedido ahora (para la lista y el detalle). */
function situacion(p) {
  if (p.estado === "borrador") return { texto: "Borrador", tono: "contorno" };
  if (p.estado === "conducida") return { texto: "Con conduce", tono: "ok" };
  if (p.estado === "anulada") return { texto: "Anulada", tono: "gris" };
  if (p.traslado_estado && p.traslado_estado !== "recibida") return { texto: `Transferencia ${ESTADO_TR[p.traslado_estado].toLowerCase()}`, tono: "aviso" };
  if (p.falta) return { texto: "Quitar faltante", tono: "error" };
  return { texto: "Lista para conduce", tono: "oscuro" };
}

function EstadoPedido({ p }) {
  const s = situacion(p);
  return <Insignia tono={s.tono}>{s.texto}</Insignia>;
}

/** Lista de pedidos. */
export function Pedidos() {
  const { puede } = useSesion();
  const [ver, setVer] = useState("pendientes");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_pedidos").select("*").order("numero", { ascending: false }).limit(500)).then(setFilas).catch((e) => setError(e.message));
  }, []);
  const t = normal(texto.trim()), n = Number(texto.replace(/\D/g, "")) || null;
  const vistas = (filas ?? []).filter((p) =>
    (ver === "" || (ver === "pendientes" ? ["borrador", "aplicada"].includes(p.estado) : p.estado === ver))
    && (!t || p.numero === n || normal(p.cliente_nombre).includes(t)));

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={puede("conduces") && <button className="btn-primario" onClick={() => ir("/ventas/pedidos/nueva")}><Icono nombre="mas" />Nuevo pedido</button>}>Pedidos</Titulo>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <Pildoras valor={ver} onCambiar={setVer} opciones={[["pendientes", "Pendientes"], ["conducida", "Con conduce"], ["anulada", "Anuladas"], ["", "Todas"]]} />
        <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Número o cliente" />
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="lista" titulo="No hay órdenes aquí" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Pedido", "Fecha", "Cliente", "Estado", "Transferencia", "Vendedor"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Unidades</th><th className="rotulo px-4 py-2.5 text-right">Total</th>
            </tr></thead>
            <tbody>
              {vistas.map((p) => (
                <tr key={p.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/ventas/pedidos/${p.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("PD", p.numero)}</Enlace></td>
                  <td className="whitespace-nowrap px-4 py-2.5">{fecha(p.creado_en)}</td>
                  <td className="px-4 py-2.5">{p.cliente_nombre}</td>
                  <td className="px-4 py-2.5"><EstadoPedido p={p} />{p.conduce_numero && <span className="ml-2 font-mono text-xs text-suave">{numeroDoc("C", p.conduce_numero)}</span>}</td>
                  <td className="px-4 py-2.5">{p.traslado_id ? <span className="font-mono text-xs">{numeroDoc("TR", p.numero)} <span className="font-sans text-suave">{ESTADO_TR[p.traslado_estado]?.toLowerCase()}</span></span> : <span className="text-suave">—</span>}</td>
                  <td className="px-4 py-2.5 text-suave">{p.vendedor_nombre ?? p.creado_nombre ?? "—"}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{p.unidades}</td>
                  <td className="num px-4 py-2.5 font-medium">{rd(p.total_neto ?? p.total)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Nuevo pedido o cambiar un borrador. Se puede pedir hasta lo que hay sumando todos los almacenes. */
export function NuevoPedido({ editar = null }) {
  const { puede, articulo } = useSesion();
  const [original, setOriginal] = useState(editar ? null : {});
  const [cliente, setCliente] = useState(null);
  const [lineas, setLineas] = useState([]);
  const [notas, setNotas] = useState("");
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);

  useEffect(() => {
    if (!editar) return;
    (async () => {
      try {
        const p = await q(db.from("vista_pedidos").select("*").eq("id", editar).maybeSingle());
        if (!p) return setOriginal({ error: "El pedido no existe." });
        if (p.estado !== "borrador") return setOriginal({ error: `El pedido ya está ${p.estado}: solo se cambia el borrador.` });
        const [ls, cli] = await Promise.all([
          q(db.from("vista_pedido_lineas").select("*").eq("pedido_id", editar).order("id")),
          q(db.from("clientes").select("*").eq("id", p.cliente_id).maybeSingle()),
        ]);
        const info = await Promise.all(ls.map((l) => q(db.rpc("piezas_buscar", { p_referencia: l.referencia, p_limite: 5 }))));
        setCliente(cli); setNotas(p.notas ?? "");
        setLineas(ls.map((l, i) => {
          const b = info[i].find((x) => x.id === l.pieza_id) ?? {};
          return { ...b, id: l.pieza_id, referencia: l.referencia, nombre: l.nombre, precio: Number(l.precio), cantidad: String(l.cantidad) };
        }));
        setOriginal(p);
      } catch (e) { setOriginal({ error: e.message }); }
    })();
  }, [editar]);

  const poner = (i, v) => setLineas((ls) => ls.map((l, j) => (j === i ? { ...l, cantidad: v } : l)));
  const total = lineas.reduce((s, l) => s + (Number(l.cantidad) || 0) * l.precio, 0);

  async function guardar(aplicar) {
    setError("");
    if (!cliente) return setError("Elija el cliente.");
    if (!lineas.length) return setError(`Agregue al menos un${articulo.singular.toLowerCase().endsWith("a") ? "a" : ""} ${articulo.singular.toLowerCase()}.`);
    const mala = lineas.find((l) => !(Number(l.cantidad) > 0) || !Number.isInteger(Number(l.cantidad)) || Number(l.cantidad) > (l.disponible ?? Infinity));
    if (mala) return setError(`Revise la cantidad de ${mala.referencia}: entre todos los almacenes hay ${mala.disponible} disponible${mala.disponible === 1 ? "" : "s"}.`);
    setGuardando(true);
    try {
      const r = await q(db.rpc("pedido_guardar", {
        p_pedido: editar, p_cliente: cliente.id, p_notas: notas || null,
        p_lineas: lineas.map((l) => ({ pieza_id: l.id, cantidad: Number(l.cantidad) })),
      }));
      if (aplicar) {
        try { await q(db.rpc("pedido_aplicar", { p_pedido: r.id })); }
        catch (e) { return ir(`/ventas/pedidos/${r.id}?error=${encodeURIComponent(e.message)}`, { reemplazar: true }); }
      }
      ir(`/ventas/pedidos/${r.id}`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setGuardando(false); }
  }

  if (!puede("conduces")) return <Vacio titulo="No tiene permiso para crear órdenes" />;
  if (!original) return <Cargando />;
  if (original.error) return <MensajeError>{original.error}</MensajeError>;

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir(editar ? `/ventas/pedidos/${editar}` : "/ventas/pedidos")}><Icono nombre="volver" />{editar ? `Pedido ${numeroDoc("PD", original.numero)}` : "Pedidos"}</button>
      <h1 className="mb-1 text-2xl font-semibold tracking-tight">{editar ? `Cambiar pedido ${numeroDoc("PD", original.numero)}` : "Nuevo pedido"}</h1>
      <p className="mb-5 text-sm text-suave">Al aplicarla se retiene en el almacén principal lo que hay ahí; lo que falte se pide por transferencia al otro almacén con el mismo número.</p>

      <ElegirCliente cliente={cliente} onElegir={setCliente} />
      <section className="tarjeta mt-4 overflow-hidden">
        <AgregarPiezas onAgregar={(p) => { if (!lineas.some((l) => l.id === p.id)) setLineas((ls) => [...ls, { ...p, cantidad: "1" }]); }}
                       enConduce={new Set(lineas.map((l) => l.id))} />
        {lineas.length === 0 ? <Vacio icono="caja" titulo={`Sin ${articulo.plural.toLowerCase()}`}>Búsquelas arriba y toque «Agregar».</Vacio> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-y border-borde bg-zinc-50 text-left">
                <th className="rotulo px-4 py-2.5">Artículo</th><th className="rotulo px-3 py-2.5">Dónde hay</th>
                <th className="rotulo px-3 py-2.5 text-right">Cantidad</th><th className="rotulo px-3 py-2.5 text-right">Precio</th>
                <th className="rotulo px-3 py-2.5 text-right">Importe</th><th />
              </tr></thead>
              <tbody>
                {lineas.map((l, i) => {
                  const n = Number(l.cantidad);
                  const mal = !(n > 0) || !Number.isInteger(n) || n > (l.disponible ?? Infinity);
                  const pri = (l.almacenes ?? []).find((a) => a.principal)?.disponible ?? 0;
                  return (
                    <tr key={l.id} className="border-b border-borde last:border-0">
                      <td className="px-4 py-2"><div className="font-mono font-medium">{l.referencia}</div><div>{l.nombre}</div></td>
                      <td className="px-3 py-2 text-xs">
                        {(l.almacenes ?? []).filter((a) => a.principal || a.disponible > 0).map((a) => (
                          <div key={a.id}>{nombreCorto(a.almacen)} <span className="font-medium tabular-nums">{a.disponible}</span></div>
                        ))}
                        {n > pri && !mal && <div className="mt-0.5 text-aviso">{n - Math.max(pri, 0)} por transferencia</div>}
                      </td>
                      <td className="px-3 py-2 text-right">
                        <input className={`campo w-20 text-right tabular-nums ${mal ? "border-red-400" : ""}`} value={l.cantidad} onChange={(e) => poner(i, e.target.value)} inputMode="numeric" />
                        {mal && <div className="mt-0.5 whitespace-nowrap text-xs text-error">{n > l.disponible ? `Solo hay ${l.disponible}` : "Cantidad no válida"}</div>}
                      </td>
                      <td className="num px-3 py-2">{rd(l.precio)}</td>
                      <td className="num px-3 py-2 font-medium">{rd((n || 0) * l.precio)}</td>
                      <td className="px-2 py-2"><button className="btn-fantasma py-1" aria-label="Quitar" onClick={() => setLineas((ls) => ls.filter((_, j) => j !== i))}><Icono nombre="cerrar" /></button></td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <div className="mt-4 grid gap-4 md:grid-cols-[1fr_16rem]">
        <Campo etiqueta="Notas (opcional)"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Ej.: pasa a buscarlo en la tarde" /></Campo>
        <div className="tarjeta space-y-1 p-4 text-sm">
          {Number(cliente?.descuento) > 0 ? (
            <>
              <div className="flex justify-between"><span className="text-suave">Precio de lista</span><span className="tabular-nums">{rd(total)}</span></div>
              <div className="flex justify-between"><span className="text-suave">Descuento del cliente ({Number(cliente.descuento)} %)</span><span className="tabular-nums">−{rd(total * Number(cliente.descuento) / 100)}</span></div>
              <div className="flex justify-between border-t border-borde pt-1"><span className="font-medium">Total</span><span className="text-base font-semibold tabular-nums">{rd(total * (1 - Number(cliente.descuento) / 100))}</span></div>
            </>
          ) : <div className="flex justify-between"><span className="text-suave">Total</span><span className="text-base font-semibold tabular-nums">{rd(total)}</span></div>}
        </div>
      </div>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex flex-wrap items-center justify-end gap-3">
        <button className="btn-secundario" onClick={() => guardar(false)} disabled={guardando}>Guardar borrador</button>
        <button className="btn-primario" onClick={() => guardar(true)} disabled={guardando}><Icono nombre="candado" />{guardando ? "Guardando…" : "Aplicar pedido"}</button>
      </div>
    </>
  );
}

/** Detalle del pedido: estado, transferencia, acciones y bitácora. */
export function Pedido({ id }) {
  const { puede } = useSesion();
  const { params } = useRuta();
  const almacenes = useAlmacenes();
  const [p, setP] = useState(null);
  const [lineas, setLineas] = useState([]);
  const [cambios, setCambios] = useState([]);
  const [error, setError] = useState(params.get("error") ?? "");
  const [trabajando, setTrabajando] = useState(false);
  const [ventana, setVentana] = useState(null);   // 'anular' | 'quitar' | 'origen'
  const [n, setN] = useState(0);

  useEffect(() => {
    (async () => {
      try {
        const [o, ls, cs] = await Promise.all([
          q(db.from("vista_pedidos").select("*").eq("id", id).maybeSingle()),
          q(db.from("vista_pedido_lineas").select("*").eq("pedido_id", id).order("referencia")),
          q(db.from("pedido_cambios").select("*").eq("pedido_id", id).order("en", { ascending: false })),
        ]);
        setP(o ?? { noExiste: true }); setLineas(ls); setCambios(cs);
      } catch (e) { setError(e.message); setP({ noExiste: true }); }
    })();
  }, [id, n]);

  async function hacer(fn, args, despues) {
    setError(""); setTrabajando(true);
    try { const r = await q(db.rpc(fn, args)); setVentana(null); if (despues) despues(r); else setN((x) => x + 1); }
    catch (e) { setError(e.message); }
    finally { setTrabajando(false); }
  }

  if (!p) return <Cargando />;
  if (p.noExiste) return <><MensajeError>{error}</MensajeError><Vacio titulo="El pedido no existe" /></>;
  const otros = (almacenes ?? []).filter((a) => !a.principal);
  const aplicar = () => (otros.length > 1 ? setVentana("origen") : hacer("pedido_aplicar", { p_pedido: id }));
  const lista = p.estado === "aplicada" && (!p.traslado_estado || p.traslado_estado === "recibida") && !p.falta;

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/ventas/pedidos")}><Icono nombre="volver" />Pedidos</button>
      <Titulo antetitulo={`Pedido · ${fecha(p.creado_en)}`} acciones={<EstadoPedido p={p} />}>{numeroDoc("PD", p.numero)}</Titulo>

      <section className="tarjeta mb-4 flex flex-wrap items-center gap-x-8 gap-y-2 p-4 text-sm">
        <div><div className="rotulo">Cliente</div><Enlace a={`/clientes/${p.cliente_id}`} className="font-medium underline decoration-zinc-300 underline-offset-4">{p.cliente_nombre}</Enlace> <span className="font-mono text-suave">{codigoCliente(p.cliente_codigo)}</span></div>
        <div><div className="rotulo">Vendedor</div>{p.vendedor_nombre ?? "—"}{p.creado_nombre && p.creado_nombre !== p.vendedor_nombre && <span className="text-suave"> · la hizo {p.creado_nombre}</span>}</div>
        {Number(p.descuento) > 0 && <div><div className="rotulo">Descuento del cliente</div>{Number(p.descuento)} % · total {rd(p.total_neto)}</div>}
        {p.traslado_id && <div><div className="rotulo">Transferencia</div><Enlace a={`/inventario/transferencias/${p.traslado_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("TR", p.numero)}</Enlace> <span className="text-suave">desde {nombreCorto(p.origen)} · {ESTADO_TR[p.traslado_estado]?.toLowerCase()}</span></div>}
        {p.conduce_id && <div><div className="rotulo">Conduce</div><Enlace a={`/conduces/${p.conduce_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("C", p.conduce_numero)}</Enlace></div>}
        {p.notas && <div><div className="rotulo">Notas</div>{p.notas}</div>}
      </section>

      {p.estado === "aplicada" && p.traslado_estado && p.traslado_estado !== "recibida" && (
        <Aviso tono="aviso" icono="reloj" titulo={`Esperando la transferencia ${numeroDoc("TR", p.numero)} (${ESTADO_TR[p.traslado_estado].toLowerCase()})`}>
          El conduce se genera cuando el almacén principal dé el recibido. Las piezas ya están apartadas para este cliente.
        </Aviso>
      )}
      {p.estado === "aplicada" && p.falta && (
        <Aviso tono="error" icono="aviso" titulo="Al pedido le falta mercancía">
          Se sacó algo de la transferencia (extravío). Quítelo del pedido con «Quitar piezas» para poder generar el conduce.
        </Aviso>
      )}
      {p.estado === "anulada" && <Aviso tono="info" titulo="Pedido anulado">{p.motivo_anulacion}</Aviso>}
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>

      <section className="tarjeta mt-4 overflow-x-auto">
        <table className="w-full text-sm">
          <thead><tr className="border-b border-borde bg-zinc-50 text-left">
            <th className="rotulo px-4 py-2.5">Artículo</th><th className="rotulo px-3 py-2.5">Calidad</th>
            <th className="rotulo px-3 py-2.5 text-right">Cantidad</th>
            {p.estado === "aplicada" && <><th className="rotulo px-3 py-2.5 text-right">En principal</th><th className="rotulo px-3 py-2.5 text-right">En transferencia</th><th className="rotulo px-3 py-2.5 text-right">Falta</th></>}
            <th className="rotulo px-3 py-2.5 text-right">Precio</th><th className="rotulo px-3 py-2.5 text-right">Importe</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className="border-b border-borde last:border-0">
                <td className="px-4 py-2"><div className="font-mono font-medium">{l.referencia}</div><div>{l.nombre}</div><div className="text-xs text-suave">{[l.marca, l.modelo].filter(Boolean).join(" · ")}</div></td>
                <td className="px-3 py-2">{nombreCalidad(l.calidad)}</td>
                <td className="px-3 py-2 text-right font-medium tabular-nums">{l.cantidad}</td>
                {p.estado === "aplicada" && <>
                  <td className="px-3 py-2 text-right tabular-nums">{l.en_principal}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{l.en_transferencia || "—"}</td>
                  <td className={`px-3 py-2 text-right tabular-nums ${l.falta > 0 ? "font-semibold text-error" : ""}`}>{l.falta || "—"}</td>
                </>}
                <td className="num px-3 py-2">{rd(l.precio)}</td>
                <td className="num px-3 py-2 font-medium">{rd(l.cantidad * l.precio)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {puede("conduces") && ["borrador", "aplicada"].includes(p.estado) && (
        <div className="mt-4 flex flex-wrap justify-end gap-2">
          <button className="btn-fantasma text-error" onClick={() => setVentana("anular")} disabled={trabajando}>Anular pedido</button>
          {p.estado === "borrador" && <>
            <button className="btn-secundario" onClick={() => ir(`/ventas/pedidos/${id}/editar`)}><Icono nombre="lapiz" />Cambiar</button>
            <button className="btn-primario" onClick={aplicar} disabled={trabajando}><Icono nombre="candado" />Aplicar pedido</button>
          </>}
          {p.estado === "aplicada" && <>
            <button className="btn-secundario" onClick={() => setVentana("quitar")} disabled={trabajando}>Quitar piezas</button>
            <button className="btn-primario" disabled={!lista || trabajando}
                    onClick={() => hacer("pedido_conducir", { p_pedido: id }, (c) => ir(`/conduces/${c.id}?nuevo=1`))}>
              <Icono nombre="lista" />Generar conduce
            </button>
          </>}
        </div>
      )}

      {cambios.length > 0 && (
        <section className="mt-6">
          <h2 className="rotulo mb-2">Historial del pedido</h2>
          <ul className="tarjeta divide-y divide-borde text-sm">
            {cambios.map((c) => <li key={c.id} className="flex gap-4 px-4 py-2"><span className="whitespace-nowrap text-suave">{fecha(c.en)}</span><span>{c.detalle}</span></li>)}
          </ul>
        </section>
      )}

      {ventana === "anular" && <PedirMotivo titulo={`Anular ${numeroDoc("PD", p.numero)}`} texto="Las piezas apartadas vuelven a estar disponibles y, si hay transferencia sin recibir, se anula."
                                            boton="Anular pedido" onCerrar={() => setVentana(null)} trabajando={trabajando}
                                            onOk={(m) => hacer("pedido_anular", { p_pedido: id, p_motivo: m })} />}
      {ventana === "origen" && (
        <Ventana titulo="¿De qué almacén se trae lo que falta?" onCerrar={() => setVentana(null)}>
          <div className="grid gap-2">
            {otros.map((a) => <button key={a.id} className="btn-secundario justify-start" disabled={trabajando} onClick={() => hacer("pedido_aplicar", { p_pedido: id, p_origen: a.id })}>{a.nombre}</button>)}
          </div>
        </Ventana>
      )}
      {ventana === "quitar" && <QuitarPiezas lineas={lineas} titulo={`Quitar piezas de ${numeroDoc("PD", p.numero)}`}
        ayuda="Solo baja. Lo que todavía viene en la transferencia se saca primero de la transferencia."
        onCerrar={() => setVentana(null)} trabajando={trabajando}
        onOk={(ls, m) => hacer("pedido_quitar", { p_pedido: id, p_lineas: ls, p_motivo: m })} />}
    </>
  );
}

/** Ventana para escribir un motivo obligatorio. */
export function PedirMotivo({ titulo, texto, boton, onOk, onCerrar, trabajando }) {
  const [m, setM] = useState("");
  return (
    <Ventana titulo={titulo} onCerrar={onCerrar}>
      {texto && <p className="mb-3 text-sm text-suave">{texto}</p>}
      <Campo etiqueta="Motivo"><input className="campo" value={m} onChange={(e) => setM(e.target.value)} autoFocus /></Campo>
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" disabled={!m.trim() || trabajando} onClick={() => onOk(m.trim())}>{boton}</button>
      </div>
    </Ventana>
  );
}

/** Bajar cantidades (pedido aplicado o transferencia): [{pieza_id, cantidad}] = cómo queda, con motivo. */
export function QuitarPiezas({ lineas, titulo, ayuda, onOk, onCerrar, trabajando, campo = "cantidad" }) {
  const [v, setV] = useState(() => Object.fromEntries(lineas.map((l) => [l.pieza_id, String(l[campo])])));
  const [m, setM] = useState("");
  const cambiadas = lineas.filter((l) => String(l[campo]) !== v[l.pieza_id]);
  const mala = cambiadas.find((l) => { const x = Number(v[l.pieza_id]); return !Number.isInteger(x) || x < 0 || x > l[campo]; });
  return (
    <Ventana titulo={titulo} onCerrar={onCerrar}>
      {ayuda && <p className="mb-3 text-sm text-suave">{ayuda}</p>}
      <table className="w-full text-sm">
        <thead><tr className="text-left"><th className="rotulo py-1.5">Artículo</th><th className="rotulo py-1.5 text-right">Ahora</th><th className="rotulo py-1.5 text-right">Queda</th></tr></thead>
        <tbody>
          {lineas.map((l) => (
            <tr key={l.pieza_id} className="border-t border-borde">
              <td className="py-1.5"><span className="font-mono font-medium">{l.referencia}</span> <span className="text-suave">{l.nombre}</span></td>
              <td className="py-1.5 text-right tabular-nums">{l[campo]}</td>
              <td className="py-1.5 text-right"><input className="campo w-20 text-right tabular-nums" inputMode="numeric" value={v[l.pieza_id]} onChange={(e) => setV((x) => ({ ...x, [l.pieza_id]: e.target.value }))} /></td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="mt-3"><Campo etiqueta="Motivo"><input className="campo" value={m} onChange={(e) => setM(e.target.value)} placeholder="Ej.: extraviada en el almacén" /></Campo></div>
      {mala && <p className="mt-2 text-sm text-error">Revise {mala.referencia}: entre 0 y {mala[campo]}.</p>}
      <div className="mt-4 flex justify-end gap-2">
        <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
        <button className="btn-primario" disabled={!cambiadas.length || !!mala || !m.trim() || trabajando}
                onClick={() => onOk(cambiadas.map((l) => ({ pieza_id: l.pieza_id, cantidad: Number(v[l.pieza_id]) })), m.trim())}>Guardar</button>
      </div>
    </Ventana>
  );
}
