import { useEffect, useState } from "react";
import { db, q } from "../lib/conexion";
import { Enlace } from "../lib/ruta";
import { dia, rd } from "../lib/formato";
import { Aviso } from "../lib/ui";

/** Crédito del cliente (rpc cliente_credito): límite, deuda, vencidas, cierre y cotejos. */
export function useCredito(clienteId) {
  const [k, setK] = useState(null);
  useEffect(() => {
    setK(null);
    if (!clienteId) return;
    q(db.rpc("cliente_credito", { p_cliente: clienteId })).then(setK).catch(() => setK(null));
  }, [clienteId]);
  return k;
}

/** Qué bloquea la venta a crédito con este total (la base revisa lo mismo al facturar). */
export function estadoCredito(k, total) {
  if (!k) return { listo: false };
  const limite = Number(k.limite), debe = Number(k.debe);
  const excede = limite > 0 && debe + Number(total || 0) > limite;
  return {
    listo: true, cerrado: !!k.cerrado, sinCredito: limite <= 0,
    vencidas: k.vencidas > 0, bloqueaVencidas: k.vencidas > 0 && !k.permite_vencidas,
    excede, bloqueaExceso: excede && !k.permite_exceder,
    get bloqueaCredito() { return this.cerrado || this.sinCredito || this.bloqueaVencidas || this.bloqueaExceso; },
  };
}

/** Avisos al elegir el cliente (conduce) o al facturar a crédito. */
export function AvisosCredito({ k, total, clienteId, soloCredito = false }) {
  const e = estadoCredito(k, total);
  if (!e.listo) return null;
  const limite = Number(k.limite), debe = Number(k.debe);
  const ficha = clienteId && <Enlace a={`/clientes/${clienteId}`} className="font-medium underline underline-offset-4">Ver ficha del cliente</Enlace>;
  return (
    <>
      {e.cerrado && (
        <Aviso tono="error" icono="bloqueo" titulo="Cliente CERRADO">
          {k.cerrado_motivo}. No se le pueden hacer conduces ni facturas hasta que finanzas lo reabra. {ficha}
        </Aviso>
      )}
      {!e.cerrado && e.vencidas && (
        <Aviso tono={e.bloqueaVencidas ? "error" : "aviso"} titulo={`Tiene ${k.vencidas} factura${k.vencidas === 1 ? "" : "s"} vencida${k.vencidas === 1 ? "" : "s"} por ${rd(k.vencido)} (la más vieja: ${k.dias_max} días)`}>
          {e.bloqueaVencidas
            ? <>No se le factura a crédito sin la autorización «Facturar con facturas vencidas».{!soloCredito && " De contado sí."} </>
            : <>Autorizado (cotejo) para facturar a crédito{k.permite_vencidas_hasta ? ` hasta el ${dia(k.permite_vencidas_hasta)}` : ""}. </>}
          {ficha}
        </Aviso>
      )}
      {!e.cerrado && e.excede && (
        <Aviso tono={e.bloqueaExceso ? "error" : "aviso"} titulo="Pasa el límite de crédito">
          Debe {rd(debe)} + este {soloCredito ? "documento" : "conduce"} {rd(total)} = {rd(debe + Number(total))}; su límite es {rd(limite)}.{" "}
          {e.bloqueaExceso ? "Para facturarlo a crédito hace falta la autorización «Pasar el límite de crédito». " : `Autorizado (cotejo)${k.permite_exceder_hasta ? ` hasta el ${dia(k.permite_exceder_hasta)}` : ""}. `}
          {ficha}
        </Aviso>
      )}
    </>
  );
}
