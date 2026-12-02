import { useMemo, useState } from "react";
import { db, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { useCatalogo } from "../lib/catalogo";
import { CALIDADES, calidadPorSufijo } from "../lib/formato";
import { Campo, Error, Ventana } from "../lib/ui";

// Crear o editar una pieza. Cada grupo de datos se habilita según el permiso de la persona:
// datos (editar_piezas), ubicación (editar_ubicacion) y precio (editar_precios).
// La base vuelve a revisar todo (trigger piezas_antes): esto es solo para que se entienda.
const vacio = { nombre: "", referencia: "", codigo_alterno: "", marca_id: "", modelo_id: "", anio_desde: "",
                anio_hasta: "", calidad: "", ubicacion: "", precio: "", stock_minimo: "", notas: "" };

const aTexto = (p) => Object.fromEntries(Object.keys(vacio).map((k) => [k, p?.[k] == null ? "" : String(p[k])]));

export default function FormPieza({ pieza, onCerrar, onGuardado }) {
  const { puede } = useSesion();
  const catalogo = useCatalogo();
  const nueva = !pieza;
  const [f, setF] = useState(() => (nueva ? vacio : aTexto(pieza)));
  const [error, setError] = useState("");
  const [guardando, setGuardando] = useState(false);

  const pDatos = puede("editar_piezas");
  const pUbic = puede("editar_ubicacion") || (nueva && pDatos);
  const pPrecio = puede("editar_precios");
  const cambiar = (k) => (e) => setF((v) => ({ ...v, [k]: e.target.value }));

  const sufijo = calidadPorSufijo(f.referencia);
  const calidad = sufijo ?? f.calidad;
  const modelos = useMemo(
    () => (catalogo?.modelos ?? []).filter((m) => String(m.marca_id) === f.marca_id),
    [catalogo, f.marca_id]);

  async function guardar(e) {
    e.preventDefault();
    setError("");
    const num = (v) => (v.trim() === "" ? null : Number(v));
    const txt = (v) => (v.trim() === "" ? null : v.trim());
    const datos = {
      nombre: f.nombre.trim(), referencia: f.referencia.trim(), codigo_alterno: txt(f.codigo_alterno),
      marca_id: num(f.marca_id), modelo_id: num(f.modelo_id), anio_desde: num(f.anio_desde),
      anio_hasta: num(f.anio_hasta), calidad: calidad || null, ubicacion: txt(f.ubicacion),
      precio: num(f.precio) ?? 0, stock_minimo: num(f.stock_minimo) ?? 0, notas: txt(f.notas),
    };
    if (datos.anio_hasta != null && datos.anio_desde == null) return setError("Ponga el año desde.");
    if (datos.anio_hasta != null && datos.anio_hasta < datos.anio_desde) return setError("El año hasta no puede ser menor que el año desde.");
    if (!datos.calidad) return setError("Elija la calidad (o termine la referencia en -G, -R o -U).");

    // Al editar, solo se envía lo que cambió.
    let envio = datos;
    if (!nueva) {
      envio = Object.fromEntries(Object.entries(datos).filter(([k, v]) => (pieza[k] ?? null) !== v));
      if (Object.keys(envio).length === 0) return onCerrar();
    } else if (!pPrecio) {
      delete envio.precio;
    }

    setGuardando(true);
    try {
      const fila = nueva
        ? await q(db.from("piezas").insert(envio).select().single())
        : await q(db.from("piezas").update(envio).eq("id", pieza.id).select().single());
      onGuardado(fila.id);
      onCerrar();
    } catch (err) {
      // 0 filas cambiadas = RLS no lo dejó (demo y Supabase lo dicen distinto)
      setError(/no se encontró|no\) rows|0 rows/i.test(err.message) ? "No tiene permiso para cambiar esta pieza." : err.message);
    } finally {
      setGuardando(false);
    }
  }

  return (
    <Ventana titulo={nueva ? "Nueva pieza" : `Editar ${pieza.referencia}`} onCerrar={onCerrar}>
      <form onSubmit={guardar} className="space-y-5">
        <fieldset disabled={!pDatos} className="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <Campo etiqueta="Descripción" className="sm:col-span-2">
            <input className="campo" value={f.nombre} onChange={cambiar("nombre")} placeholder="Ej.: Bumper delantero" required />
          </Campo>
          <Campo etiqueta="Referencia universal" ayuda="Termine en -G (genuina), -R (reemplazo) o -U (usada) y la calidad se pone sola.">
            <input className="campo font-mono" value={f.referencia} onChange={cambiar("referencia")} placeholder="52119-0K010-G" required />
          </Campo>
          <Campo etiqueta="Código alterno (opcional)">
            <input className="campo font-mono" value={f.codigo_alterno} onChange={cambiar("codigo_alterno")} />
          </Campo>
          <Campo etiqueta="Marca">
            <select className="campo" value={f.marca_id} onChange={(e) => setF((v) => ({ ...v, marca_id: e.target.value, modelo_id: "" }))}>
              <option value="">Sin marca</option>
              {catalogo?.marcas.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
            </select>
          </Campo>
          <Campo etiqueta="Modelo" ayuda={modelos.some((m) => m.incluye.length) ? "Los combinados (p. ej. HILUX/FORTUNER) aparecen al buscar cualquiera de sus modelos." : null}>
            <select className="campo" value={f.modelo_id} onChange={cambiar("modelo_id")} disabled={!f.marca_id}>
              <option value="">{f.marca_id ? "Sin modelo" : "Elija primero la marca"}</option>
              {modelos.filter((m) => !m.incluye.length).map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
              {modelos.some((m) => m.incluye.length) && (
                <optgroup label="Combinados">
                  {modelos.filter((m) => m.incluye.length).map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </optgroup>
              )}
            </select>
          </Campo>
          <div className="grid grid-cols-2 gap-4">
            <Campo etiqueta="Año desde"><input className="campo" value={f.anio_desde} onChange={cambiar("anio_desde")} inputMode="numeric" maxLength={4} placeholder="2016" /></Campo>
            <Campo etiqueta="Año hasta"><input className="campo" value={f.anio_hasta} onChange={cambiar("anio_hasta")} inputMode="numeric" maxLength={4} placeholder="2020" /></Campo>
          </div>
          <Campo etiqueta="Calidad" ayuda={sufijo ? "Sale del sufijo de la referencia." : null}>
            <select className="campo" value={calidad} onChange={cambiar("calidad")} disabled={!!sufijo} required>
              <option value="">Elija…</option>
              {CALIDADES.map((c) => <option key={c.valor} value={c.valor}>{c.nombre} ({c.sufijo})</option>)}
            </select>
          </Campo>
          <Campo etiqueta="Stock mínimo" ayuda="Se marca en ámbar cuando lo disponible llega a este número.">
            <input className="campo" value={f.stock_minimo} onChange={cambiar("stock_minimo")} inputMode="numeric" placeholder="0" />
          </Campo>
          <Campo etiqueta="Notas (opcional)">
            <input className="campo" value={f.notas} onChange={cambiar("notas")} />
          </Campo>
        </fieldset>

        <div className="grid grid-cols-1 gap-4 border-t border-borde pt-5 sm:grid-cols-2">
          <Campo etiqueta="Ubicación" ayuda={!pUbic ? "Necesita el permiso de ubicación." : null}>
            <input className="campo font-medium uppercase" value={f.ubicacion} onChange={cambiar("ubicacion")} placeholder="TRAMO A-01" disabled={!pUbic} />
          </Campo>
          <Campo etiqueta="Precio de venta (RD$)"
                 ayuda={!pPrecio ? "Necesita el permiso de precios. Normalmente lo calcula el sistema al poner costo y margen." : null}>
            <input className="campo tabular-nums" value={f.precio} onChange={cambiar("precio")} inputMode="decimal" placeholder="0.00" disabled={!pPrecio} />
          </Campo>
        </div>

        {nueva && <p className="text-sm text-suave">La pieza se crea con existencia 0. La cantidad entra con una entrada de mercancía.</p>}
        <Error>{error}</Error>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={guardando}>{guardando ? "Guardando…" : nueva ? "Crear pieza" : "Guardar cambios"}</button>
        </div>
      </form>
    </Ventana>
  );
}
