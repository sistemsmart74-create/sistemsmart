import { useEffect, useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { Enlace, ir, useRuta } from "../lib/ruta";
import { dia, fecha, numeroDoc, rd } from "../lib/formato";
import { Aviso, Campo, Cargando, MensajeError, Metrica, Pildoras, Titulo, Vacio } from "../lib/ui";
import Icono from "../lib/Icono";

const normal = (t) => (t ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase();

/** Cuentas por pagar: lista de proveedores con deuda. */
export function CuentasPorPagar() {
  const { puede } = useSesion();
  const [filas, setFilas] = useState(null);
  const [ver, setVer] = useState("deben");
  const [texto, setTexto] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    q(db.from("vista_cxp").select("*").order("saldo", { ascending: false }))
      .then(setFilas).catch((e) => setError(e.message));
  }, []);

  if (!puede("finanzas")) return <Vacio titulo="No tiene permiso para ver cuentas por pagar" />;

  const t = normal(texto.trim());
  const vistas = (filas ?? []).filter((p) =>
    (ver === "deben" ? p.saldo > 0 : ver === "favor" ? p.a_favor > 0 : p.saldo > 0 || p.a_favor > 0) &&
    (!t || normal(p.nombre).includes(t))
  );

  const deben = (filas ?? []).filter((p) => p.saldo > 0);
  const total = (k, l = deben) => l.reduce((s, p) => s + Number(p[k]), 0);
  const vencidos = deben.filter((p) => p.dias_max > 90);

  return (
    <>
      <Titulo antetitulo="Finanzas" acciones={puede("entradas") && <button className="btn-primario" onClick={() => ir("/finanzas/pagos-proveedores/nuevo")}><Icono nombre="dinero" />Registrar pago</button>}>Cuentas por pagar</Titulo>
      <MensajeError>{error}</MensajeError>
      {!filas ? <Cargando /> : (
        <>
          {vencidos.length > 0 && (
            <Aviso tono="advertencia" titulo={`${vencidos.length} proveedor${vencidos.length === 1 ? "" : "es"} con pagos vencidos (más de 90 días): ${rd(total("d90"))}`}>
              {vencidos.slice(0, 3).map((p) => `${p.nombre} (${p.entradas} · ${p.dias_max} días)`).join(" · ")}{vencidos.length > 3 && " …"}
            </Aviso>
          )}
          <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Metrica titulo="Total por pagar" valor={rd(total("saldo"))} detalle={`${deben.length} proveedor${deben.length === 1 ? "" : "es"} · ${total("entradas")} entrada${total("entradas") === 1 ? "" : "s"}`} />
            <Metrica titulo="Al día" valor={rd(total("corriente"))} />
            <Metrica titulo="Vencido (>90 d)" valor={rd(total("d90"))} tono={total("d90") > 0 ? "text-error" : ""} />
            <Metrica titulo="Saldos a favor (anticipos)" valor={rd(total("a_favor", filas))} detalle="Se aplican solos al pagar" />
          </div>
          <div className="flex flex-wrap items-start justify-between gap-3">
            <Pildoras valor={ver} onCambiar={setVer} opciones={[["deben", "Deben"], ["favor", "Con saldo a favor"], ["todos", "Todos"]]} />
            <input className="campo mb-4 max-w-xs" value={texto} onChange={(e) => setTexto(e.target.value)} placeholder="Buscar proveedor" />
          </div>
          {vistas.length === 0 ? <div className="tarjeta"><Vacio icono="dinero" titulo="Nadie en esta lista" /></div> : (
            <section className="tarjeta overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-borde bg-zinc-50 text-left">
                  <th className="rotulo px-4 py-2.5">Proveedor</th>
                  {["Saldo", "Al día", "1–30 d", "31–60 d", "61–90 d", "+90 d", "A favor"].map((x) => <th key={x} className="rotulo whitespace-nowrap px-3 py-2.5 text-right">{x}</th>)}
                  <th />
                </tr></thead>
                <tbody>
                  {vistas.map((p) => (
                    <tr key={p.proveedor_id} className="border-b border-borde last:border-0 hover:bg-zinc-50">
                      <td className="px-4 py-2.5">
                        <Enlace a={`/finanzas/proveedores/${p.proveedor_id}`} className="font-medium underline decoration-zinc-300 underline-offset-4">{p.nombre}</Enlace>
                        <div className="text-xs text-suave">{p.entradas} entrada{p.entradas === 1 ? "" : "s"}{p.dias_max > 0 ? ` · ${p.dias_max} días` : ""}</div>
                      </td>
                      <td className="num px-3 py-2.5 font-semibold">{rd(p.saldo)}</td>
                      <td className="num px-3 py-2.5">{p.corriente > 0 ? rd(p.corriente) : "—"}</td>
                      {["d1_30", "d31_60", "d61_90", "d90"].map((k) => <td key={k} className={`num px-3 py-2.5 ${p[k] > 0 ? "font-medium text-error" : "text-suave"}`}>{p[k] > 0 ? rd(p[k]) : "—"}</td>)}
                      <td className="num px-3 py-2.5 text-ok">{p.a_favor > 0 ? rd(p.a_favor) : "—"}</td>
                      <td className="px-3 py-2.5 text-right">{puede("entradas") && p.saldo > 0 && <Enlace a={`/finanzas/pagos-proveedores/nuevo?proveedor=${p.proveedor_id}`} className="btn-secundario py-1">Pagar</Enlace>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}
        </>
      )}
    </>
  );
}
