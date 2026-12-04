import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { COMPROBANTES, METODOS, codigoComprobante, comprobanteDe, dia, filasTotales, hoyRD, numeroDoc, rd, sumarDias, totales } from "../lib/formato";
import { useSesion } from "../lib/sesion";
import { Campo, Cargando, MensajeError, Ventana } from "../lib/ui";
import { AvisosCredito, estadoCredito, useCredito } from "../clientes/credito";

/** Facturar un conduce: contado (se cobra en el acto, recibo a la cuenta elegida) o crédito
    (el cliente necesita límite aprobado; vence a sus días). Lo que el cliente tenga a favor se aplica primero.
    c = fila de vista_conduces. */
export default function VentanaFacturar({ c, onCerrar, onListo }) {
  const [d, setD] = useState(null);
  const [condicion, setCondicion] = useState("contado");
  const [metodo, setMetodo] = useState("efectivo");
  const [cuenta, setCuenta] = useState("");
  const [referencia, setReferencia] = useState("");
  const [dias, setDias] = useState("");
  const [error, setError] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const [comprobante, setComprobante] = useState("");
  const k = useCredito(c.cliente_id);
  const { opciones } = useSesion();
  const conNcf = opciones.comprobantes !== "ninguno";

  useEffect(() => {
    (async () => {
      try {
        const [cliente, cuentas, cxc] = await Promise.all([
          q(db.from("clientes").select("*").eq("id", c.cliente_id).maybeSingle()),
          q(db.from("cuentas").select("id, nombre, tipo").eq("activa", true).order("id")),
          q(db.from("vista_cxc").select("*").eq("cliente_id", c.cliente_id).maybeSingle()),
        ]);
        setD({ cliente, cuentas, cxc });
        setDias(String(cliente?.credito_dias ?? 30));
        setComprobante(comprobanteDe(cliente));
        const caja = cuentas.find((x) => x.tipo === "caja") ?? cuentas[0];
        if (caja) setCuenta(String(caja.id));
      } catch (e) { setError(e.message); }
    })();
  }, [c.cliente_id]);

  // Al cambiar el método, se propone la cuenta que corresponde (efectivo → caja; lo demás → banco).
  function elegirMetodo(m) {
    setMetodo(m);
    const tipo = m === "efectivo" ? "caja" : "banco";
    const x = d?.cuentas.find((k) => k.tipo === tipo);
    if (x) setCuenta(String(x.id));
  }

  const limite = Number(d?.cliente?.credito_limite ?? 0);
  const debe = Math.max(Number(d?.cxc?.saldo ?? 0) - Number(d?.cxc?.a_favor ?? 0), 0);
  const aFavor = Number(d?.cxc?.a_favor ?? 0);
  const disponibleCredito = limite - debe;
  const conCredito = limite > 0;
  const t = totales(c.subtotal, c.descuento, opciones, { exento: conNcf && comprobante === "14" });
  const total = t.total;
  const identificacion = String(d?.cliente?.rnc_cedula ?? "").replace(/\D/g, "");
  const faltaRnc = conNcf && comprobante && comprobante !== "02" && ![9, 11].includes(identificacion.length);
  const ec = estadoCredito(k, total);

  async function facturar() {
    setError("");
    if (ec.cerrado) return setError("El cliente está CERRADO: no se le puede facturar.");
    if (faltaRnc) return setError("Para este comprobante el cliente necesita RNC o cédula: complete sus datos en la ficha del cliente.");
    if (condicion === "credito") {
      if (!conCredito) return setError("El cliente no tiene crédito aprobado.");
      if (ec.bloqueaVencidas) return setError("Tiene facturas vencidas: hace falta la autorización «Facturar con facturas vencidas».");
      if (ec.bloqueaExceso) return setError(`Pasa el límite de crédito (le quedan ${rd(Math.max(disponibleCredito, 0))}): hace falta la autorización «Pasar el límite de crédito».`);
      if (!(Number(dias) >= 0)) return setError("Revise los días de crédito.");
    }
    setOcupado(true);
    try {
      const f = await q(db.rpc("conduce_facturar", {
        p_conduce: c.id, p_condicion: condicion,
        p_metodo: condicion === "contado" ? metodo : null,
        p_cuenta: condicion === "contado" && cuenta ? Number(cuenta) : null,
        p_referencia: condicion === "contado" ? referencia || null : null,
        p_dias: condicion === "credito" ? Number(dias) : null,
        p_comprobante: conNcf ? comprobante : null,
      }));
      onListo(f);
    } catch (e) { setError(e.message); }
    finally { setOcupado(false); }
  }

  return (
    <Ventana titulo={`Facturar el conduce ${numeroDoc("C", c.numero)}`} onCerrar={onCerrar} ancho="max-w-lg">
      {!d ? (error ? <MensajeError>{error}</MensajeError> : <Cargando />) : (
        <div className="space-y-4">
          <div className="rounded-md bg-zinc-50 p-3 text-sm">
            <div className="flex justify-between"><span className="text-suave">Cliente</span><b>{c.cliente_nombre}</b></div>
            {filasTotales(t, c.descuento).map((x) => (
              <div key={x.texto} className={`flex justify-between ${x.fuerte ? "mt-1 border-t border-borde pt-1" : x.nota ? "text-xs text-suave" : ""}`}>
                <span className={x.fuerte ? "" : "text-suave"}>{x.fuerte ? "Total a facturar" : x.texto}</span>
                {x.fuerte ? <b className="text-base tabular-nums">{rd(x.valor)}</b> : <span className="tabular-nums">{x.valor < 0 ? `− ${rd(-x.valor)}` : rd(x.valor)}</span>}
              </div>
            ))}
            {aFavor > 0 && <div className="mt-1 text-ok">Tiene {rd(aFavor)} a favor (adelantos): se aplica primero a esta factura.</div>}
          </div>

          {conNcf && (
            <Campo etiqueta="Comprobante fiscal" ayuda={faltaRnc ? null : `Saldrá con el siguiente ${codigoComprobante(comprobante, opciones)} disponible.`}
                   error={faltaRnc ? "El cliente no tiene RNC o cédula: elija consumo o complete sus datos." : null}>
              <select className="campo" value={comprobante} onChange={(e) => setComprobante(e.target.value)}>
                {Object.entries(COMPROBANTES).map(([v, n]) => <option key={v} value={v}>{codigoComprobante(v, opciones)} · {n}</option>)}
              </select>
            </Campo>
          )}

          <div className="grid grid-cols-2 gap-2" role="radiogroup" aria-label="Condición">
            {[["contado", "Contado", "Se cobra ahora"], ["credito", "Crédito", !conCredito ? "Sin crédito aprobado" : ec.bloqueaCredito ? "Bloqueado: vea el aviso" : `Le quedan ${rd(Math.max(disponibleCredito, 0))}`]].map(([v, t, sub]) => (
              <button key={v} type="button" role="radio" aria-checked={condicion === v} disabled={v === "credito" && !conCredito}
                onClick={() => setCondicion(v)}
                className={`rounded-md border p-3 text-left text-sm disabled:cursor-not-allowed disabled:opacity-50 ${condicion === v ? "border-zinc-900 ring-1 ring-zinc-900" : "border-borde hover:bg-zinc-50"}`}>
                <div className="font-medium">{t}</div><div className="text-xs text-suave">{sub}</div>
              </button>
            ))}
          </div>

          {(ec.cerrado || condicion === "credito") && <AvisosCredito k={k} total={total} clienteId={c.cliente_id} soloCredito />}

          {condicion === "contado" ? (
            <div className="grid gap-3 sm:grid-cols-2">
              <Campo etiqueta="Cómo pagó">
                <select className="campo" value={metodo} onChange={(e) => elegirMetodo(e.target.value)}>
                  {Object.entries(METODOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
                </select>
              </Campo>
              <Campo etiqueta="Entra a la cuenta" ayuda={d.cuentas.length ? null : "Se creará «Caja general»."}>
                <select className="campo" value={cuenta} onChange={(e) => setCuenta(e.target.value)}>
                  {d.cuentas.length === 0 && <option value="">Caja general</option>}
                  {d.cuentas.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                </select>
              </Campo>
              {metodo !== "efectivo" && (
                <Campo etiqueta="Referencia (opcional)" className="sm:col-span-2"><input className="campo" value={referencia} onChange={(e) => setReferencia(e.target.value)} placeholder="Núm. de transferencia, voucher o cheque" /></Campo>
              )}
            </div>
          ) : (
            <div className="grid gap-3 sm:grid-cols-2">
              <Campo etiqueta="Días de crédito"><input className="campo tabular-nums" value={dias} onChange={(e) => setDias(e.target.value)} inputMode="numeric" /></Campo>
              <div className="text-sm"><div className="rotulo mb-1">Vence</div><div className="py-2 font-medium">{Number(dias) >= 0 ? dia(sumarDias(hoyRD(), Number(dias))) : "—"}</div></div>
              <p className="text-xs text-suave sm:col-span-2">Límite {rd(limite)} · debe {rd(debe)}. La factura queda en Cuentas por cobrar hasta que se pague.</p>
            </div>
          )}

          <MensajeError>{error}</MensajeError>
          <p className="text-xs text-suave">Al facturar, las piezas salen del inventario y el número de factura se pone solo.</p>
          <div className="flex justify-end gap-2">
            <button className="btn-secundario" onClick={onCerrar}>Cancelar</button>
            <button className="btn-primario" onClick={facturar} disabled={ocupado || ec.cerrado || faltaRnc || (condicion === "credito" && ec.bloqueaCredito)}>{ocupado ? "Facturando…" : condicion === "contado" ? `Facturar y cobrar ${rd(total)}` : "Facturar a crédito"}</button>
          </div>
        </div>
      )}
    </Ventana>
  );
}
