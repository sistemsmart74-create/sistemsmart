import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { anios, dia, filasTotales, nombreCalidad, numeroDoc, rd, totalesVenta } from "../lib/formato";
import { Aviso, Campo, Cargando, Insignia, MensajeError, Pildoras, Titulo, Vacio, Ventana } from "../lib/ui";
import { useCatalogo } from "../lib/catalogo";
import Icono from "../lib/Icono";
import { codigoCliente } from "../clientes/Clientes";
import { AgregarPiezas, ElegirCliente } from "../conduces/NuevoConduce";

// PROFORMA (cotización): precios para un cliente (de la cartera o de paso), con validez en días.
// No retiene piezas. Se convierte en conduce (retiene lo disponible; si sigue vigente, con los precios cotizados).
// La enciende el superusuario por empresa (empresas.opciones.proforma).

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();

function EstadoProforma({ p }) {
  if (p.estado === "convertida") return <Insignia tono="ok">Convertida</Insignia>;
  if (p.estado === "anulada") return <Insignia tono="gris">Anulada</Insignia>;
  if (p.vencida) return <Insignia tono="aviso">Vencida</Insignia>;
  return <Insignia tono="contorno">Abierta</Insignia>;
}

function SinProforma() {
  return <Vacio titulo="La proforma no está activada">La activa el administrador de la plataforma para su empresa.</Vacio>;
}

/** Lista de proformas: abiertas, convertidas, anuladas; búsqueda por número o cliente. */
export function Proformas() {
  const { puede, opciones } = useSesion();
  const [ver, setVer] = useState("abierta");
  const [texto, setTexto] = useState("");
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    q(db.from("vista_proformas").select("*").order("numero", { ascending: false }).limit(500)).then(setFilas).catch((e) => setError(e.message));
  }, []);
  if (!opciones.proforma) return <SinProforma />;
  const t = normal(texto.trim()), n = Number(texto.replace(/\D/g, "")) || null;
  const vistas = (filas ?? []).filter((p) => (ver === "" || p.estado === ver) && (!t || p.numero === n || normal(p.cliente).includes(t)));

  return (
    <>
      <Titulo antetitulo="Ventas" acciones={puede("conduces") && <button className="btn-primario" onClick={() => ir("/ventas/proformas/nueva")}><Icono nombre="mas" />Nueva proforma</button>}>Proformas</Titulo>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <Pildoras valor={ver} onCambiar={setVer} opciones={[["abierta", "Abiertas"], ["convertida", "Convertidas en conduce"], ["anulada", "Anuladas"], ["", "Todas"]]} />
        <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Número o cliente" />
      </div>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : vistas.length === 0 ? <div className="tarjeta"><Vacio icono="nota" titulo="No hay proformas aquí" /></div> : (
        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Proforma", "Fecha", "Cliente", "Vence", "Estado"].map((x) => <th key={x} className="rotulo px-4 py-2.5">{x}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Unidades</th><th className="rotulo px-4 py-2.5 text-right">Subtotal</th>
            </tr></thead>
            <tbody>
              {vistas.map((p) => (
                <tr key={p.id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                  <td className="px-4 py-2.5"><Enlace a={`/ventas/proformas/${p.id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{numeroDoc("P", p.numero)}</Enlace></td>
                  <td className="px-4 py-2.5">{dia(p.fecha)}</td>
                  <td className="px-4 py-2.5">{p.cliente}{!p.cliente_id && <span className="ml-2 text-xs text-suave">de paso</span>}</td>
                  <td className="px-4 py-2.5">{dia(p.vence)}</td>
                  <td className="px-4 py-2.5"><EstadoProforma p={p} />{p.conduce_numero && <span className="ml-2 font-mono text-xs text-suave">{numeroDoc("C", p.conduce_numero)}</span>}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{p.unidades}</td>
                  <td className="num px-4 py-2.5 font-medium">{rd(p.subtotal)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

/** Crear o cambiar una proforma abierta. */
export function NuevaProforma({ editar = null }) {
  const { puede, opciones, articulo } = useSesion();
  const catalogo = useCatalogo();
  const [cargado, setCargado] = useState(!editar);
  const [numero, setNumero] = useState(null);
  const [cliente, setCliente] = useState(null);
  const [dePaso, setDePaso] = useState(false);
  const [nombre, setNombre] = useState("");
  const [lineas, setLineas] = useState([]);
  const [notas, setNotas] = useState("");
  const [validez, setValidez] = useState("15");
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);

  useEffect(() => {
    if (!editar || !catalogo) return;
    (async () => {
      try {
        const p = await q(db.from("proformas").select("*").eq("id", editar).maybeSingle());
        if (!p || p.estado !== "abierta") { setError("Solo se cambia una proforma abierta."); return setCargado(true); }
        const ls = await q(db.from("proforma_lineas").select("*").eq("proforma_id", editar).order("id"));
        const ps = ls.length ? await q(db.from("piezas").select("*").in("id", ls.map((l) => l.pieza_id))) : [];
        const cli = p.cliente_id ? await q(db.from("clientes").select("*").eq("id", p.cliente_id).maybeSingle()) : null;
        setNumero(p.numero); setCliente(cli); setDePaso(!p.cliente_id); setNombre(p.cliente_nombre ?? "");
        setNotas(p.notas ?? ""); setValidez(String(p.validez_dias));
        setLineas(ls.map((l) => {
          const x = ps.find((y) => y.id === l.pieza_id);
          return { ...x, marca: catalogo.marca(x.marca_id)?.nombre, modelo: catalogo.modelo(x.modelo_id)?.nombre,
                   disponible: x.existencia - x.retenido, cantidad: String(l.cantidad) };
        }));
        setCargado(true);
      } catch (e) { setError(e.message); setCargado(true); }
    })();
  }, [editar, catalogo]);

  if (!opciones.proforma) return <SinProforma />;
  if (!puede("conduces")) return <Vacio titulo="No tiene permiso para hacer proformas" />;
  if (!cargado) return <Cargando />;

  const subtotal = lineas.reduce((s, l) => s + (Number(l.cantidad) || 0) * Number(l.precio), 0);
  const t = totalesVenta(subtotal, cliente?.descuento, opciones, cliente);

  async function guardar() {
    setError("");
    if (!dePaso && !cliente) return setError("Elija el cliente o márquelo como cliente de paso.");
    if (dePaso && !nombre.trim()) return setError("Escriba a nombre de quién va la proforma.");
    if (!lineas.length) return setError(`Agregue al menos un artículo.`);
    const mala = lineas.find((l) => !(Number(l.cantidad) > 0) || !Number.isInteger(Number(l.cantidad)));
    if (mala) return setError(`Revise la cantidad de ${mala.referencia}.`);
    setGuardando(true);
    try {
      const r = await q(db.rpc("proforma_guardar", {
        p_proforma: editar, p_cliente: dePaso ? null : cliente.id, p_cliente_nombre: dePaso ? nombre : null,
        p_lineas: lineas.map((l) => ({ pieza_id: l.id, cantidad: Number(l.cantidad) })), p_notas: notas || null, p_validez: Number(validez) || 15,
      }));
      ir(`/ventas/proformas/${r.id}${editar ? "" : "?nueva=1"}`, { reemplazar: true });
    } catch (e) { setError(e.message); }
    finally { setGuardando(false); }
  }

  return (
    <>
      <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir(editar ? `/ventas/proformas/${editar}` : "/ventas/proformas")}><Icono nombre="volver" />{editar ? `Proforma ${numeroDoc("P", numero)}` : "Proformas"}</button>
      <h1 className="mb-1 text-2xl font-semibold tracking-tight">{editar ? `Cambiar proforma ${numeroDoc("P", numero)}` : "Nueva proforma"}</h1>
      <p className="mb-5 text-sm text-suave">Cotización con los precios de hoy. No retiene: las piezas se apartan al convertirla en conduce.</p>

      <div className="mb-3 flex gap-2" role="radiogroup" aria-label="Cliente">
        {[[false, "Cliente de la cartera"], [true, "Cliente de paso"]].map(([v, txt]) => (
          <button key={String(v)} role="radio" aria-checked={dePaso === v} onClick={() => setDePaso(v)}
            className={`rounded-full px-3 py-1 text-sm ${dePaso === v ? "bg-zinc-900 text-white" : "bg-superficie ring-1 ring-borde hover:bg-zinc-50"}`}>{txt}</button>
        ))}
      </div>
      {dePaso ? (
        <section className="tarjeta p-4">
          <Campo etiqueta="A nombre de" ayuda="Para convertirla en conduce habrá que elegir o crear el cliente.">
            <input className="campo" value={nombre} onChange={(e) => setNombre(e.target.value)} placeholder="Nombre de la persona o empresa" autoFocus />
          </Campo>
        </section>
      ) : <ElegirCliente cliente={cliente} onElegir={setCliente} />}

      <section className="tarjeta mt-4 overflow-hidden">
        <AgregarPiezas cotizar onAgregar={(p) => !lineas.some((l) => l.id === p.id) && setLineas((ls) => [...ls, { ...p, cantidad: "1" }])}
                       enConduce={new Set(lineas.map((l) => l.id))} />
        {lineas.length === 0 ? <Vacio icono="caja" titulo={`Sin ${articulo.plural.toLowerCase()}`}>Búsquelas arriba y toque «Agregar».</Vacio> : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="border-y border-borde bg-zinc-50 text-left">
                <th className="rotulo px-4 py-2.5">Artículo</th><th className="rotulo px-3 py-2.5 text-right">Disponible hoy</th>
                <th className="rotulo px-3 py-2.5 text-right">Cantidad</th><th className="rotulo px-3 py-2.5 text-right">Precio</th>
                <th className="rotulo px-3 py-2.5 text-right">Importe</th><th />
              </tr></thead>
              <tbody>
                {lineas.map((l, i) => (
                  <tr key={l.id} className="border-b border-borde last:border-0">
                    <td className="px-4 py-2"><div className="font-mono font-medium">{l.referencia}</div><div>{l.nombre}</div></td>
                    <td className={`px-3 py-2 text-right tabular-nums ${l.disponible < Number(l.cantidad) ? "text-aviso" : ""}`}>{l.disponible}</td>
                    <td className="px-3 py-2 text-right">
                      <input className="campo w-20 text-right tabular-nums" value={l.cantidad} inputMode="numeric"
                             onChange={(e) => setLineas((ls) => ls.map((x, j) => (j === i ? { ...x, cantidad: e.target.value } : x)))} />
                    </td>
                    <td className="num px-3 py-2">{rd(l.precio)}</td>
                    <td className="num px-3 py-2 font-medium">{rd((Number(l.cantidad) || 0) * l.precio)}</td>
                    <td className="px-2 py-2"><button className="btn-fantasma py-1" aria-label="Quitar" onClick={() => setLineas((ls) => ls.filter((_, j) => j !== i))}><Icono nombre="cerrar" /></button></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <div className="mt-4 grid gap-4 md:grid-cols-[1fr_10rem_20rem]">
        <Campo etiqueta="Notas (opcional)"><input className="campo" value={notas} onChange={(e) => setNotas(e.target.value)} placeholder="Ej.: entrega en 3 días" /></Campo>
        <Campo etiqueta="Válida por (días)"><input className="campo tabular-nums" value={validez} onChange={(e) => setValidez(e.target.value)} inputMode="numeric" /></Campo>
        <Totales t={t} pct={cliente?.descuento} />
      </div>
      <div className="mt-4"><MensajeError>{error}</MensajeError></div>
      <div className="mt-4 flex justify-end">
        <button className="btn-primario" onClick={guardar} disabled={guardando}>{guardando ? "Guardando…" : editar ? "Guardar cambios" : "Crear proforma"}</button>
      </div>
    </>
  );
}

function Totales({ t, pct, impreso = false }) {
  return (
    <div className={impreso ? "w-72 space-y-1" : "tarjeta space-y-1.5 p-4 text-sm"}>
      {filasTotales(t, pct).map((x) => (
        <div key={x.texto} className={`flex justify-between ${x.fuerte ? `border-t ${impreso ? "border-zinc-800 pt-1" : "border-borde pt-1.5"} text-base font-semibold` : x.nota ? "text-xs text-suave" : ""}`}>
          <span className={x.fuerte || x.nota ? "" : "text-suave"}>{x.texto}</span>
          <span className="tabular-nums">{x.valor < 0 ? `− ${rd(-x.valor)}` : rd(x.valor)}</span>
        </div>
      ))}
    </div>
  );
}

/** La proforma: documento imprimible, convertir en conduce, cambiar o anular. */
export function Proforma({ id }) {
  const { puede, empresa, opciones, campo } = useSesion();
  const { params } = useRuta();
  const catalogo = useCatalogo();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [convertir, setConvertir] = useState(false);
  const [anular, setAnular] = useState(false);

  async function cargar() {
    try {
      const p = await q(db.from("vista_proformas").select("*").eq("id", id).maybeSingle());
      if (!p) return setD({ noExiste: true });
      const ls = await q(db.from("proforma_lineas").select("*").eq("proforma_id", id).order("id"));
      const [ps, cliente] = await Promise.all([
        ls.length ? q(db.from("piezas").select("*").in("id", ls.map((l) => l.pieza_id))) : [],
        p.cliente_id ? q(db.from("clientes").select("*").eq("id", p.cliente_id).maybeSingle()) : null,
      ]);
      setD({ p, cliente, lineas: ls.map((l) => ({ ...ps.find((x) => x.id === l.pieza_id), ...l, disponible: (() => { const x = ps.find((y) => y.id === l.pieza_id); return x ? x.existencia - x.retenido : 0; })() })) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  if (!opciones.proforma) return <SinProforma />;
  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d || !catalogo) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="La proforma no existe" />;
  const { p, cliente, lineas } = d;
  const t = totalesVenta(p.subtotal, p.descuento, opciones, cliente);
  const abierta = p.estado === "abierta";
  const faltan = lineas.filter((l) => l.disponible < l.cantidad);
  const ver = (k) => campo(k).activo;

  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/ventas/proformas")}><Icono nombre="volver" />Proformas</button>
        <div className="mb-4 flex flex-wrap items-center gap-2">
          {abierta && puede("conduces") && <button className="btn-primario" onClick={() => setConvertir(true)}><Icono nombre="lista" />Convertir en conduce</button>}
          <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir</button>
          {abierta && puede("conduces") && <Enlace a={`/ventas/proformas/${p.id}/editar`} className="btn-secundario"><Icono nombre="lapiz" />Cambiar</Enlace>}
          {abierta && puede("conduces") && <button className="btn-fantasma ml-auto text-error" onClick={() => setAnular(true)}>Anular proforma</button>}
        </div>
        <MensajeError>{error}</MensajeError>
        {params.get("nueva") && <Aviso tono="ok" titulo={`Proforma ${numeroDoc("P", p.numero)} creada`}>Imprímala o conviértala en conduce cuando el cliente confirme. No retiene piezas.</Aviso>}
        {p.estado === "convertida" && <Aviso tono="ok" titulo="Convertida en conduce">
          <Enlace a={`/conduces/${p.conduce_id}`} className="font-medium underline underline-offset-4">Ver el conduce {numeroDoc("C", p.conduce_numero)}</Enlace>
        </Aviso>}
        {p.estado === "anulada" && <Aviso tono="info" titulo="Proforma anulada">{p.motivo_anulacion}</Aviso>}
        {abierta && p.vencida && <Aviso tono="aviso" titulo={`Venció el ${dia(p.vence)}`}>Si la convierte, el conduce toma los precios de hoy.</Aviso>}
        {abierta && faltan.length > 0 && <Aviso tono="aviso" titulo="No hay existencia suficiente de todo">
          {faltan.map((l) => `${l.referencia}: pide ${l.cantidad}, hay ${Math.max(l.disponible, 0)}`).join(" · ")}. Para convertirla, cambie las cantidades.
        </Aviso>}
      </div>

      <article className="tarjeta mx-auto max-w-4xl p-8 text-sm print:max-w-none print:border-0 print:p-0">
        <header className="flex flex-wrap items-start justify-between gap-6 border-b border-zinc-300 pb-5">
          <div className="flex items-start gap-4">
            {empresa.logo_path && <img src={empresa.logo_path} alt="" className="h-16 w-auto" />}
            <div>
              <div className="text-lg font-bold">{empresa.nombre}</div>
              <div className="text-zinc-600">
                {empresa.rnc && <div>RNC: {empresa.rnc}</div>}
                {empresa.direccion && <div>{empresa.direccion}</div>}
                <div>{[empresa.telefono && `Tel.: ${empresa.telefono}`, empresa.whatsapp && `WhatsApp: ${empresa.whatsapp}`].filter(Boolean).join(" · ")}</div>
              </div>
            </div>
          </div>
          <div className="text-right">
            <div className="text-xl font-bold tracking-wide">PROFORMA</div>
            <div className="font-mono text-lg font-semibold">{numeroDoc("P", p.numero)}</div>
            <div className="text-zinc-600">Fecha: {dia(p.fecha)}</div>
            <div className="text-zinc-600">Válida hasta: {dia(p.vence)}</div>
            {p.estado === "anulada" && <div className="mt-1 font-bold text-error">ANULADA</div>}
          </div>
        </header>
        <section className="grid gap-1 border-b border-zinc-300 py-4 sm:grid-cols-[6rem_1fr]">
          <div className="rotulo pt-0.5">Cliente</div>
          <div>
            <div className="font-semibold">{p.cliente} {cliente && <span className="font-mono font-normal text-zinc-500">{codigoCliente(cliente.codigo)}</span>}</div>
            {cliente && <div className="text-zinc-600">{[cliente.rnc_cedula && `RNC/Cédula: ${cliente.rnc_cedula}`, cliente.telefono && `Tel.: ${cliente.telefono}`].filter(Boolean).join(" · ")}</div>}
          </div>
        </section>
        <table className="mt-4 w-full">
          <thead><tr className="border-b-2 border-zinc-800 text-left">
            <th className="py-2 pr-3">Referencia</th><th className="py-2 pr-3">Descripción</th>
            <th className="py-2 pr-3 text-right">Cant.</th><th className="py-2 pr-3 text-right">Precio</th><th className="py-2 text-right">Importe</th>
          </tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id} className="border-b border-zinc-200">
                <td className="py-2 pr-3 font-mono">{l.referencia}</td>
                <td className="py-2 pr-3">{l.nombre}
                  <div className="text-xs text-zinc-500">{[ver("marca") && catalogo.marca(l.marca_id)?.nombre, ver("modelo") && catalogo.modelo(l.modelo_id)?.nombre,
                    ver("anio") && l.anio_desde && anios(l.anio_desde, l.anio_hasta), ver("calidad") && l.calidad && nombreCalidad(l.calidad)].filter(Boolean).join(" · ")}</div>
                </td>
                <td className="py-2 pr-3 text-right tabular-nums">{l.cantidad}</td>
                <td className="py-2 pr-3 text-right tabular-nums">{rd(l.precio)}</td>
                <td className="py-2 text-right tabular-nums">{rd(l.cantidad * l.precio)}</td>
              </tr>
            ))}
          </tbody>
        </table>
        <div className="mt-4 flex justify-end"><Totales t={t} pct={p.descuento} impreso /></div>
        {p.notas && <p className="mt-4"><span className="text-zinc-600">Notas:</span> {p.notas}</p>}
        <p className="mt-4 text-xs text-zinc-600">Preparó: {p.creado_nombre ?? "—"} · Precios válidos hasta el {dia(p.vence)}, sujetos a existencia.</p>
        <p className="mt-4 text-center text-[11px] text-zinc-500">Esta proforma no es una factura ni un comprobante fiscal.</p>
      </article>

      {convertir && <VentanaConvertir p={p} onCerrar={() => setConvertir(false)} />}
      {anular && <VentanaAnularProforma p={p} onCerrar={() => setAnular(false)} onListo={() => { setAnular(false); cargar(); }} />}
    </>
  );
}

function VentanaConvertir({ p, onCerrar }) {
  const [cliente, setCliente] = useState(null);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  async function convertir() {
    setError(""); setOcupado(true);
    try {
      const c = await q(db.rpc("proforma_convertir", { p_proforma: p.id, p_cliente: p.cliente_id ? null : cliente?.id ?? null }));
      ir(`/conduces/${c.id}?nuevo=1`);
    } catch (e) { setError(e.message); }
    finally { setOcupado(false); }
  }
  return (
    <Ventana titulo={`Convertir ${numeroDoc("P", p.numero)} en conduce`} onCerrar={onCerrar} ancho="max-w-2xl">
      <div className="space-y-4">
        <p className="text-sm text-suave">Se crea el conduce con estas piezas y se retienen en el acto.{!p.vencida && " Como la proforma sigue vigente, se respetan los precios cotizados."}</p>
        {!p.cliente_id && (
          <div>
            <p className="mb-2 text-sm">La proforma es de <b>{p.cliente}</b> (de paso). Elija o cree el cliente en la cartera:</p>
            <ElegirCliente cliente={cliente} onElegir={setCliente} />
          </div>
        )}
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" onClick={convertir} disabled={ocupado || (!p.cliente_id && !cliente)}>{ocupado ? "Creando…" : "Crear conduce"}</button>
        </div>
      </div>
    </Ventana>
  );
}

function VentanaAnularProforma({ p, onCerrar, onListo }) {
  const [motivo, setMotivo] = useState("");
  const [error, setError] = useState("");
  async function anular() {
    setError("");
    try { await q(db.rpc("proforma_anular", { p_proforma: p.id, p_motivo: motivo })); onListo(); }
    catch (e) { setError(e.message); }
  }
  return (
    <Ventana titulo={`Anular ${numeroDoc("P", p.numero)}`} onCerrar={onCerrar} ancho="max-w-md">
      <div className="space-y-4">
        <Campo etiqueta="Motivo"><input className="campo" value={motivo} onChange={(e) => setMotivo(e.target.value)} placeholder="Ej.: el cliente compró en otro lado" autoFocus /></Campo>
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn bg-red-700 text-white hover:bg-red-800" onClick={anular} disabled={!motivo.trim()}>Anular</button>
        </div>
      </div>
    </Ventana>
  );
}
