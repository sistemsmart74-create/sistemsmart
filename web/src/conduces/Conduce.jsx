import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { anios, dia, diasHasta, fecha, filasTotales, isoRD, nombreCalidad, numeroDoc, pct, rd, sumarDias, totalesVenta } from "../lib/formato";
import { Aviso, Cargando, MensajeError, Vacio } from "../lib/ui";
import VentanaFacturar from "../finanzas/VentanaFacturar";
import Icono from "../lib/Icono";
import { EstadoConduce } from "./Conduces";
import DocumentoConduce, { plantillaDe } from "./DocumentoConduce";
import { useCatalogo } from "../lib/catalogo";
import { codigoCliente } from "../clientes/Clientes";

// Detalle del conduce: imprimir la orden de búsqueda (por ubicación), marcar como buscado,
// facturar o anular (libera las piezas). Cada acción revisa el permiso en la base.
export default function Conduce({ id }) {
  const { puede, empresa, articulo, campo, opciones } = useSesion();
  const catalogo = useCatalogo();
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState("");
  const [facturar, setFacturar] = useState(false);
  const { params } = useRuta();

  async function cargar() {
    try {
      const c = await q(db.from("vista_conduces").select("*").eq("id", id).maybeSingle());
      if (!c) return setD({ noExiste: true });
      const [lineas, cliente, cambios, orden, vend] = await Promise.all([
        q(db.from("conduce_lineas").select("*").eq("conduce_id", id).order("id")),
        q(db.from("clientes").select("*").eq("id", c.cliente_id).maybeSingle()),
        q(db.from("vista_conduce_cambios").select("*").eq("conduce_id", id).order("en", { ascending: false })),
        q(db.from("pedidos").select("id, numero").eq("conduce_id", id).maybeSingle()),
        q(db.from("conduces").select("vendedor_id").eq("id", id).maybeSingle())
          .then((x) => (x?.vendedor_id ? q(db.from("vendedores").select("nombre").eq("id", x.vendedor_id).maybeSingle()) : null))
          .then((v) => ({ vendedor: v })),
      ]);
      const piezas = lineas.length ? await q(db.from("piezas").select("id, referencia, nombre, codigo_alterno, marca_id, modelo_id, anio_desde, anio_hasta, ubicacion, calidad").in("id", lineas.map((l) => l.pieza_id))) : [];
      setD({ c, cliente, cambios, orden, vendedor: vend?.vendedor?.nombre, lineas: lineas.map((l) => ({ ...l, ...piezas.find((p) => p.id === l.pieza_id), id: l.id })) });
    } catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, [id]);

  if (error && !d) return <MensajeError>{error}</MensajeError>;
  if (!d || !catalogo) return <Cargando />;
  if (d.noExiste) return <Vacio titulo="El conduce no existe" />;
  const { c, cliente } = d;
  const lineas = d.lineas.map((l) => ({ ...l, marca: catalogo.marca(l.marca_id)?.nombre, modelo: catalogo.modelo(l.modelo_id)?.nombre }));
  const ver = (k) => campo(k).activo;
  const abierto = c.estado === "retenido" || c.estado === "preparado";

  async function accion(tipo) {
    setError("");
    try {
      if (tipo === "preparar") {
        setOcupado(tipo);
        await q(db.rpc("conduce_preparar", { p_conduce: id }));
        await cargar();
      } else if (tipo === "anular") {
        const motivo = prompt("Motivo de la anulación (las piezas vuelven a estar disponibles):");
        if (motivo == null) return;
        setOcupado(tipo);
        await q(db.rpc("conduce_anular", { p_conduce: id, p_motivo: motivo }));
        await cargar();
      }
    } catch (e) { setError(e.message); }
    finally { setOcupado(""); }
  }


  return (
    <>
      <div className="no-imprimir">
        <button className="btn-fantasma -ml-2.5 mb-3" onClick={() => ir("/conduces")}><Icono nombre="volver" />Conduces</button>
        <div className="mb-5 flex flex-wrap items-center gap-3">
          <h1 className="text-2xl font-semibold tracking-tight">Conduce {numeroDoc("C", c.numero)}</h1>
          <EstadoConduce estado={c.estado} />
          <span className="text-sm text-suave">Registró {c.creado_nombre} · {fecha(c.creado_en)}{d.vendedor && ` · Vendedor: ${d.vendedor}`}</span>
          {d.orden && <Enlace a={`/ventas/pedidos/${d.orden.id}`} className="font-mono text-sm underline decoration-zinc-300 underline-offset-4">Pedido {numeroDoc("PD", d.orden.numero)}</Enlace>}
        </div>

        <div className="mb-4 flex flex-wrap gap-2">
          {abierto && <button className="btn-secundario" onClick={() => window.print()}><Icono nombre="imprimir" />Imprimir conduce</button>}
          {c.estado === "retenido" && puede("preparar") && (
            <button className="btn-secundario" onClick={() => accion("preparar")} disabled={!!ocupado}><Icono nombre="caja" />{ocupado === "preparar" ? "Guardando…" : "Marcar como buscado"}</button>
          )}
          {abierto && puede("editar_conduces") && (
            <button className="btn-secundario" onClick={() => ir(`/conduces/${id}/editar`)} disabled={!!ocupado}><Icono nombre="lapiz" />Editar</button>
          )}
          {abierto && puede("facturar") && (
            <button className="btn-primario" onClick={() => setFacturar(true)} disabled={!!ocupado}>Facturar</button>
          )}
          {c.factura_id && <button className="btn-primario" onClick={() => ir(`/facturas/${c.factura_id}`)}>Ver factura {numeroDoc("F", c.factura_numero)}</button>}
          {abierto && puede("conduces") && <button className="btn-fantasma ml-auto text-error" onClick={() => accion("anular")} disabled={!!ocupado}>Anular conduce</button>}
        </div>
        <MensajeError>{error}</MensajeError>
        {params.get("nuevo") && abierto && (
          <Aviso tono="ok" titulo={`Conduce ${numeroDoc("C", c.numero)} creado: las piezas quedaron RETENIDAS`}>
            Se apartaron {c.piezas} unidad{c.piezas === 1 ? "" : "es"} ({c.lineas} artículo{c.lineas === 1 ? "" : "s"}) para {c.cliente_nombre}.
            Ya no se pueden vender en otro conduce hasta que este se facture o se anule.
          </Aviso>
        )}
        {params.get("editado") && <Aviso tono="ok" titulo="Cambios guardados">{d.cambios[0]?.detalle}</Aviso>}
        {cliente?.cerrado && abierto && <Aviso tono="error" icono="bloqueo" titulo="El cliente está CERRADO">{cliente.cerrado_motivo}. No se puede facturar hasta que finanzas lo reabra.</Aviso>}
        {abierto && <AvisoRetencion c={c} dias={empresa.dias_retencion ?? 3} />}
        {c.estado === "anulado" && c.motivo_anulacion && <p className="mb-4 rounded-md bg-zinc-100 px-3 py-2 text-sm">Anulado: {c.motivo_anulacion}</p>}

        <section className="tarjeta mb-4 grid gap-4 p-4 sm:grid-cols-3">
          <div><div className="rotulo mb-0.5">Cliente</div><div className="font-medium">{c.cliente_nombre}</div><div className="text-sm text-suave">{codigoCliente(cliente?.codigo ?? 0)}</div></div>
          <div><div className="rotulo mb-0.5">Contacto</div><div className="text-sm">{[cliente?.telefono, cliente?.whatsapp && `WhatsApp ${cliente.whatsapp}`].filter(Boolean).join(" · ") || "—"}</div><div className="text-sm text-suave">{cliente?.direccion}</div></div>
          <div><div className="rotulo mb-0.5">Notas</div><div className="text-sm">{c.notas ?? "—"}</div></div>
        </section>

        <section className="tarjeta overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="border-b border-borde bg-zinc-50 text-left">
              {["Referencia", "Descripción", "Calidad", "Ubicación"].map((t) => <th key={t} className="rotulo px-4 py-2.5">{t}</th>)}
              <th className="rotulo px-4 py-2.5 text-right">Cant.</th><th className="rotulo px-4 py-2.5 text-right">Precio</th><th className="rotulo px-4 py-2.5 text-right">Importe</th>
            </tr></thead>
            <tbody>
              {lineas.map((l) => (
                <tr key={l.id} className="border-b border-borde last:border-0">
                  <td className="px-4 py-2.5"><Enlace a={`/inventario/pieza/${l.pieza_id}`} className="font-mono font-medium underline decoration-zinc-300 underline-offset-4">{l.referencia}</Enlace></td>
                  <td className="px-4 py-2.5">
                    {l.nombre}
                    <div className="text-xs text-suave">{[ver("marca") && l.marca, ver("modelo") && l.modelo, ver("anio") && l.anio_desde && anios(l.anio_desde, l.anio_hasta)].filter(Boolean).join(" · ")}</div>
                  </td>
                  <td className="px-4 py-2.5">{l.calidad ? nombreCalidad(l.calidad) : "—"}</td>
                  <td className="px-4 py-2.5 font-medium">{l.ubicacion ?? "—"}</td>
                  <td className="px-4 py-2.5 text-right tabular-nums">{l.cantidad}</td>
                  <td className="num px-4 py-2.5">{rd(l.precio)}</td>
                  <td className="num px-4 py-2.5">{rd(l.cantidad * l.precio)}</td>
                </tr>
              ))}
            </tbody>
            <tfoot className="text-sm">
              {filasTotales(totalesVenta(c.subtotal, c.descuento, opciones, d.cliente), c.descuento).map((x, i, a) => (
                <tr key={x.texto} className={`${i === 0 ? "border-t border-borde" : ""} ${x.fuerte ? "font-semibold" : x.nota ? "text-xs text-suave" : ""}`}>
                  <td colSpan={6} className={`px-4 text-right ${x.fuerte ? "" : "text-suave"} ${i === 0 ? "pt-2.5" : ""} ${i === a.length - 1 ? "pb-2.5" : ""}`}>{x.texto}</td>
                  <td className={`num px-4 ${i === 0 ? "pt-2.5" : ""} ${i === a.length - 1 ? "pb-2.5" : ""}`}>{x.valor < 0 ? `− ${rd(-x.valor)}` : rd(x.valor)}</td>
                </tr>
              ))}
            </tfoot>
          </table>
        </section>

        {d.cambios.length > 0 && (
          <section className="tarjeta mt-4">
            <h2 className="border-b border-borde px-4 py-3 font-medium">Cambios del conduce</h2>
            <ul className="divide-y divide-borde text-sm">
              {d.cambios.map((x) => (
                <li key={x.id} className="flex flex-wrap gap-x-4 px-4 py-2.5">
                  <span className="whitespace-nowrap text-suave">{fecha(x.en)} · {x.usuario_nombre ?? "—"}</span>
                  <span className="flex-1">{x.detalle}</span>
                </li>
              ))}
            </ul>
          </section>
        )}
      </div>

      {facturar && <VentanaFacturar c={c} onCerrar={() => setFacturar(false)} onListo={(f) => ir(`/facturas/${f.id}?nuevo=1`)} />}

      {/* Lo que se imprime: el conduce según la plantilla de la empresa (Configuración) */}
      <div className="solo-imprimir">
        <DocumentoConduce c={c} cliente={cliente} lineas={lineas} empresa={empresa} plantilla={plantillaDe(empresa, campo)} campo={campo} articulo={articulo} />
      </div>
    </>
  );
}

/** Cuánto tiempo quedan retenidas las piezas (días de retención de la empresa) y aviso si ya venció. */
export function vencimientoRetencion(c, dias) {
  const vence = sumarDias(isoRD(c.creado_en), dias);
  return { vence, faltan: diasHasta(vence) };
}

function AvisoRetencion({ c, dias }) {
  const { vence, faltan } = vencimientoRetencion(c, dias);
  if (faltan < 0) {
    return (
      <Aviso tono="error" titulo={`La retención venció hace ${-faltan} día${faltan === -1 ? "" : "s"} (${dia(vence)})`}>
        Las {c.piezas} unidades siguen apartadas: facture el conduce o anúlelo para liberarlas.
      </Aviso>
    );
  }
  return (
    <Aviso tono={faltan <= 1 ? "aviso" : "info"} icono="candado" titulo={`${c.piezas} unidad${c.piezas === 1 ? "" : "es"} retenida${c.piezas === 1 ? "" : "s"} para este cliente`}>
      La retención vence el {dia(vence)} ({faltan === 0 ? "hoy" : faltan === 1 ? "mañana" : `en ${faltan} días`}). Mientras tanto no se venden en otro conduce.
    </Aviso>
  );
}
