import { useState } from "react";
import { db, q } from "./lib/conexion";
import { useSesion } from "./lib/sesion";
import { Campo, MensajeError, Titulo, Vacio } from "./lib/ui";
import DocumentoConduce, { OPCIONES_PLANTILLA, PLANTILLA_BASE, plantillaDe } from "./conduces/DocumentoConduce";
import { useRuta } from "./lib/ruta";
import Usuarios from "./usuarios/Usuarios";
import { Almacenes } from "./inventario/ConfigAlmacenes";
import { Etiqueta, OPCIONES_ETIQUETA, PLANTILLA_ETIQUETA_BASE, TAMANOS } from "./inventario/Etiqueta";

// Configuración de la empresa (solo su administrador): datos que salen en la factura y en el
// conduce, y la PLANTILLA del conduce (qué columnas y datos se imprimen).
export default function Configuracion() {
  const { perfil, empresa } = useSesion();
  const { camino } = useRuta();
  if (!perfil?.es_admin) return <Vacio titulo="Solo el administrador cambia la configuración" />;
  return (
    <>
      <Titulo antetitulo="Configuración">{camino === "/configuracion/conduce" ? "Plantilla del conduce" : camino === "/configuracion/etiqueta" ? "Plantilla de la etiqueta" : camino === "/configuracion/usuarios" ? "Usuarios y permisos" : camino === "/configuracion/almacenes" ? "Almacenes" : "Datos de la empresa"}</Titulo>
      {camino === "/configuracion/conduce" ? <PlantillaConduce key={`p${empresa.id}`} empresa={empresa} />
        : camino === "/configuracion/etiqueta" ? <PlantillaEtiqueta key={`e${empresa.id}`} empresa={empresa} />
        : camino === "/configuracion/usuarios" ? <Usuarios />
        : camino === "/configuracion/almacenes" ? <Almacenes />
        : <DatosEmpresa key={`d${empresa.id}`} empresa={empresa} />}
    </>
  );
}

function DatosEmpresa({ empresa }) {
  const { refrescar } = useSesion();
  const campos = ["nombre", "rnc", "telefono", "whatsapp", "correo", "direccion", "pie_factura"];
  const [f, setF] = useState(() => ({ ...Object.fromEntries(campos.map((k) => [k, empresa[k] ?? ""])), margen_modo: empresa.margen_modo, dias_retencion: String(empresa.dias_retencion ?? 3) }));
  const [estado, setEstado] = useState("");
  const [error, setError] = useState("");
  const cambiar = (k) => (e) => { setF({ ...f, [k]: e.target.value }); setEstado(""); };

  async function guardar(e) {
    e.preventDefault(); setError("");
    if (!f.nombre.trim()) return setError("El nombre de la empresa es obligatorio.");
    const dias = Number(f.dias_retencion);
    if (!(Number.isInteger(dias) && dias >= 1 && dias <= 60)) return setError("Los días de retención van de 1 a 60.");
    try {
      await q(db.from("empresas").update({ ...Object.fromEntries(campos.map((k) => [k, f[k].trim() || null])), nombre: f.nombre.trim(), margen_modo: f.margen_modo, dias_retencion: dias }).eq("id", empresa.id));
      await refrescar();
      setEstado("Guardado.");
    } catch (err) { setError(err.message); }
  }

  return (
    <form onSubmit={guardar} className="tarjeta p-5">
      <h2 className="font-semibold">Datos de la empresa</h2>
      <p className="mb-4 text-sm text-suave">Salen en la factura, en el conduce y en los Excel. El logo se podrá subir cuando el sistema esté en internet.</p>
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <Campo etiqueta="Nombre" className="sm:col-span-2 lg:col-span-1"><input className="campo" value={f.nombre} onChange={cambiar("nombre")} required /></Campo>
        <Campo etiqueta="RNC"><input className="campo" value={f.rnc} onChange={cambiar("rnc")} /></Campo>
        <Campo etiqueta="Correo"><input className="campo" type="email" value={f.correo} onChange={cambiar("correo")} /></Campo>
        <Campo etiqueta="Teléfono"><input className="campo" value={f.telefono} onChange={cambiar("telefono")} /></Campo>
        <Campo etiqueta="WhatsApp"><input className="campo" value={f.whatsapp} onChange={cambiar("whatsapp")} /></Campo>
        <Campo etiqueta="Dirección"><input className="campo" value={f.direccion} onChange={cambiar("direccion")} /></Campo>
        <Campo etiqueta="Texto al pie de la factura" className="sm:col-span-2" ayuda="Ej.: garantía, condiciones de devolución, cuentas para transferir.">
          <textarea className="campo min-h-16" value={f.pie_factura} onChange={cambiar("pie_factura")} />
        </Campo>
        <Campo etiqueta="Días de retención de un conduce" ayuda="Después de esos días, el conduce avisa que la retención venció.">
          <input className="campo tabular-nums" value={f.dias_retencion} onChange={cambiar("dias_retencion")} inputMode="numeric" />
        </Campo>
        <Campo etiqueta="Cómo se calcula el margen">
          <select className="campo" value={f.margen_modo} onChange={cambiar("margen_modo")}>
            <option value="costo">Sobre el costo (1,000 + 30 % = 1,300)</option>
            <option value="precio">Sobre el precio de venta (1,000 ÷ 0.70 = 1,428.57)</option>
          </select>
        </Campo>
      </div>
      <div className="mt-4 flex items-center justify-end gap-3">
        {estado && <span className="text-sm text-ok">{estado}</span>}
        <MensajeError>{error}</MensajeError>
        <button className="btn-primario">Guardar datos</button>
      </div>
    </form>
  );
}

// Ejemplo para la vista previa (no se guarda).
const EJEMPLO = {
  c: { numero: 15, creado_en: new Date().toISOString(), cliente_nombre: "TALLER EL PRIMO", creado_nombre: "María Ventas",
       notas: "Pasa a buscarlo en la tarde", subtotal: 12744, total: 11469.6, descuento: 10 },
  cliente: { telefono: "809-555-0101" },
  lineas: [
    { referencia: "90915-YZZD1-G", codigo_alterno: "FO-TOY-01", nombre: "FILTRO DE ACEITE", marca: "TOYOTA", modelo: null, anio_desde: null, calidad: "genuina", ubicacion: "TRAMO D-01", cantidad: 4, precio: 351 },
    { referencia: "52119-0K010-R", codigo_alterno: "TY-BUM-16R", nombre: "BUMPER DELANTERO", marca: "TOYOTA", modelo: "HILUX/FORTUNER", anio_desde: 2016, anio_hasta: 2020, calidad: "reemplazo", ubicacion: "TRAMO A-02", cantidad: 2, precio: 5670 },
  ],
};

function PlantillaConduce({ empresa }) {
  const { campo, articulo, refrescar } = useSesion();
  const [p, setP] = useState(() => ({ ...PLANTILLA_BASE, ...(empresa.plantilla_conduce ?? {}) }));
  const [estado, setEstado] = useState("");
  const [error, setError] = useState("");
  const poner = (k, v) => { setP({ ...p, [k]: v }); setEstado(""); };

  async function guardar() {
    setError("");
    try {
      await q(db.from("empresas").update({ plantilla_conduce: p }).eq("id", empresa.id));
      await refrescar();
      setEstado("Guardada. Los conduces se imprimen así desde ahora.");
    } catch (err) { setError(err.message); }
  }

  const Opcion = ([k, texto, depende]) => {
    if (depende && !campo(depende).activo) return null;
    return (
      <label key={k} className="flex items-center gap-2.5 py-1 text-sm">
        <input type="checkbox" className="size-4 accent-zinc-900" checked={!!p[k]} onChange={(e) => poner(k, e.target.checked)} />
        {texto ?? campo(depende).nombre}
      </label>
    );
  };

  return (
    <section className="tarjeta p-5">
      <h2 className="font-semibold">Plantilla del conduce</h2>
      <p className="mb-4 text-sm text-suave">Elija qué sale en el conduce impreso. La referencia, la descripción y la cantidad siempre salen.</p>
      <div className="grid gap-6 lg:grid-cols-[18rem_1fr]">
        <div>
          <div className="rotulo mb-1">Columnas</div>
          {OPCIONES_PLANTILLA.columnas.map(Opcion)}
          <div className="rotulo mb-1 mt-4">Otros datos</div>
          {OPCIONES_PLANTILLA.datos.map(Opcion)}
          <div className="mt-4 space-y-2">
            <MensajeError>{error}</MensajeError>
            {estado && <p className="text-sm text-ok">{estado}</p>}
            <button className="btn-primario w-full" onClick={guardar}>Guardar plantilla</button>
          </div>
        </div>
        <div>
          <div className="rotulo mb-1">Vista previa (ejemplo)</div>
          <div className="overflow-x-auto rounded-md border border-borde bg-white p-6 shadow-sm">
            <DocumentoConduce {...EJEMPLO} empresa={empresa} plantilla={plantillaDe({ plantilla_conduce: p }, campo)} campo={campo} articulo={articulo} />
          </div>
        </div>
      </div>
    </section>
  );
}

const PIEZA_EJEMPLO = { referencia: "52119-0K010-G", nombre: "BUMPER DELANTERO", codigo_alterno: "TY-BUM-16G", anio_desde: 2016, anio_hasta: 2020,
  calidad: "genuina", ubicacion: "TRAMO A-02", precio: 8505 };

function PlantillaEtiqueta({ empresa }) {
  const { campo, refrescar } = useSesion();
  const [p, setP] = useState(() => ({ ...PLANTILLA_ETIQUETA_BASE, ...(empresa.plantilla_etiqueta ?? {}) }));
  const [estado, setEstado] = useState("");
  const [error, setError] = useState("");
  const poner = (k, v) => { setP({ ...p, [k]: v }); setEstado(""); };
  async function guardar() {
    setError("");
    try {
      await q(db.from("empresas").update({ plantilla_etiqueta: p }).eq("id", empresa.id));
      await refrescar();
      setEstado("Guardada. Las etiquetas salen así desde ahora.");
    } catch (err) { setError(err.message); }
  }
  const visible = { ...p };
  for (const [k, , dep] of OPCIONES_ETIQUETA) if (dep && !campo(dep).activo) visible[k] = false;
  return (
    <section className="tarjeta p-5">
      <h2 className="font-semibold">Plantilla de la etiqueta</h2>
      <p className="mb-4 text-sm text-suave">Qué datos salen en la etiqueta que se imprime desde la ficha de cada pieza (para pegar en el tramo o en la caja).</p>
      <div className="grid gap-6 lg:grid-cols-[18rem_1fr]">
        <div>
          <Campo etiqueta="Tamaño">
            <select className="campo" value={p.tamano} onChange={(e) => poner("tamano", e.target.value)}>
              {Object.entries(TAMANOS).map(([k, x]) => <option key={k} value={k}>{x.nombre}</option>)}
            </select>
          </Campo>
          <div className="rotulo mb-1 mt-4">Datos</div>
          {OPCIONES_ETIQUETA.filter(([, , dep]) => !dep || campo(dep).activo).map(([k, texto, dep]) => (
            <label key={k} className="flex items-center gap-2.5 py-1 text-sm">
              <input type="checkbox" className="size-4 accent-zinc-900" checked={!!p[k]} onChange={(e) => poner(k, e.target.checked)} />
              {texto ?? campo(dep).nombre}
            </label>
          ))}
          <div className="mt-4 space-y-2">
            <MensajeError>{error}</MensajeError>
            {estado && <p className="text-sm text-ok">{estado}</p>}
            <button className="btn-primario w-full" onClick={guardar}>Guardar plantilla</button>
          </div>
        </div>
        <div>
          <div className="rotulo mb-1">Vista previa (tamaño real)</div>
          <div className="grid min-h-48 place-items-center rounded-lg bg-[repeating-linear-gradient(45deg,#f4f4f5,#f4f4f5_8px,#fafafa_8px,#fafafa_16px)] p-8">
            <div className="shadow-lg ring-1 ring-zinc-300"><Etiqueta pieza={PIEZA_EJEMPLO} marca="TOYOTA" modelo="HILUX/FORTUNER" plantilla={visible} empresa={empresa} campo={campo} /></div>
          </div>
        </div>
      </div>
    </section>
  );
}
