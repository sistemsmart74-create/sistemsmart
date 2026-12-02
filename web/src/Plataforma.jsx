import { useEffect, useState } from "react";
import { db, q } from "./lib/conexion";
import { CAMPOS_BASE } from "./lib/sesion";
import { Campo, Cargando, MensajeError, Titulo } from "./lib/ui";
import Icono from "./lib/Icono";
import { NuevoUsuario } from "./usuarios/Usuarios";

// SUPERUSUARIO de la plataforma (quien vende AlmacenSmart): da de alta empresas y decide,
// para cada una, cómo se llaman los campos y cuáles se usan. No ve los datos de las empresas.
const CAMPOS = [
  ["codigo_alterno", "Código alterno de la referencia"],
  ["marca", "Marca del vehículo / fabricante"],
  ["modelo", "Modelo (con modelos combinados)"],
  ["anio", "Año o rango de años"],
  ["calidad", "Calidad por sufijo (-G, -R, -U)"],
  ["ubicacion", "Ubicación en el almacén"],
];

export default function Plataforma() {
  const [empresas, setEmpresas] = useState(null);
  const [elegida, setElegida] = useState(null);
  const [error, setError] = useState("");

  async function cargar() {
    try { setEmpresas(await q(db.from("empresas").select("*").order("nombre"))); }
    catch (e) { setError(e.message); }
  }
  useEffect(() => { cargar(); }, []);

  if (!empresas) return <><MensajeError>{error}</MensajeError><Cargando /></>;
  const empresa = empresas.find((e) => e.id === elegida) ?? empresas[0];

  return (
    <>
      <Titulo antetitulo="Superusuario">Empresas</Titulo>
      <div className="mb-4"><MensajeError>{error}</MensajeError></div>
      <div className="grid gap-4 md:grid-cols-[18rem_1fr]">
        <section className="tarjeta overflow-hidden">
          <ul className="py-1">
            {empresas.map((e) => (
              <li key={e.id}>
                <button onClick={() => setElegida(e.id)}
                  className={`flex w-full items-center gap-3 px-4 py-2.5 text-left text-sm ${e.id === empresa?.id ? "bg-zinc-100" : "hover:bg-zinc-50"}`}>
                  <Icono nombre="empresa" className="size-4 text-suave" />
                  <span className="flex-1"><span className="block font-medium">{e.nombre}</span><span className="text-xs text-suave">Código de acceso: {e.slug}</span></span>
                </button>
              </li>
            ))}
          </ul>
          <NuevaEmpresa onCreada={(id) => { cargar(); setElegida(id); }} onError={setError} />
        </section>
        {empresa && (
          <div className="space-y-4">
            <AdminEmpresa empresa={empresa} />
            <ConfigCampos key={empresa.id} empresa={empresa} onGuardado={cargar} />
          </div>
        )}
      </div>
    </>
  );
}

function ConfigCampos({ empresa, onGuardado }) {
  const inicial = () => Object.fromEntries(Object.keys(CAMPOS_BASE).map((k) => [k, { ...CAMPOS_BASE[k], ...(empresa.campos?.[k] ?? {}) }]));
  const [c, setC] = useState(inicial);
  const [estado, setEstado] = useState("");
  const [error, setError] = useState("");
  const poner = (k, cambio) => { setC((v) => ({ ...v, [k]: { ...v[k], ...cambio } })); setEstado(""); };

  async function guardar() {
    setError("");
    try {
      await q(db.rpc("plataforma_campos", { p_empresa: empresa.id, p_campos: c }));
      setEstado("Guardado. La empresa lo verá la próxima vez que entre.");
      onGuardado();
    } catch (e) { setError(e.message); }
  }

  return (
    <section className="tarjeta p-5">
      <h2 className="font-semibold">Campos de {empresa.nombre}</h2>
      <p className="mb-5 text-sm text-suave">Cambie el nombre que ve la empresa o apague lo que su negocio no usa. La referencia y el nombre siempre están.</p>

      <div className="mb-5 grid grid-cols-2 gap-4">
        <Campo etiqueta="Cómo llama a lo que vende (singular)">
          <input className="campo" value={c.articulo.singular} onChange={(e) => poner("articulo", { singular: e.target.value })} placeholder="Pieza, Artículo, Producto…" />
        </Campo>
        <Campo etiqueta="Plural">
          <input className="campo" value={c.articulo.plural} onChange={(e) => poner("articulo", { plural: e.target.value })} placeholder="Piezas, Artículos…" />
        </Campo>
      </div>

      <table className="w-full text-sm">
        <thead><tr className="text-left"><th className="rotulo pb-2">Campo</th><th className="rotulo pb-2">Nombre que ve la empresa</th><th className="rotulo pb-2 text-right">Se usa</th></tr></thead>
        <tbody>
          {CAMPOS.map(([k, desc]) => (
            <tr key={k} className="border-t border-borde">
              <td className="py-2.5 pr-4 text-suave">{desc}</td>
              <td className="py-2.5 pr-4"><input className="campo" value={c[k].nombre} onChange={(e) => poner(k, { nombre: e.target.value })} disabled={!c[k].activo} /></td>
              <td className="py-2.5 text-right">
                <input type="checkbox" className="size-4 accent-zinc-900" checked={c[k].activo} onChange={(e) => poner(k, { activo: e.target.checked })} aria-label={`Usar ${desc}`} />
              </td>
            </tr>
          ))}
        </tbody>
      </table>

      <div className="mt-5 flex items-center justify-end gap-3">
        {estado && <span className="text-sm text-ok">{estado}</span>}
        <MensajeError>{error}</MensajeError>
        <button className="btn-primario" onClick={guardar}>Guardar campos</button>
      </div>
    </section>
  );
}

/** El primer administrador de la empresa; después él crea a su equipo en Configuración. */
function AdminEmpresa({ empresa }) {
  const [abierto, setAbierto] = useState(false);
  return (
    <section className="tarjeta flex flex-wrap items-center justify-between gap-3 p-5">
      <div>
        <h2 className="font-semibold">Acceso de {empresa.nombre}</h2>
        <p className="text-sm text-suave">Cree el administrador de la empresa; él crea a su equipo y les da permisos en Configuración.</p>
      </div>
      <button className="btn-primario" onClick={() => setAbierto(true)}><Icono nombre="usuario" />Crear administrador</button>
      {abierto && <NuevoUsuario empresaId={empresa.id} soloAdmin onCerrar={() => setAbierto(false)} />}
    </section>
  );
}

function NuevaEmpresa({ onCreada, onError }) {
  const [f, setF] = useState({ nombre: "", slug: "" });
  const slug = (t) => t.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 30);
  return (
    <form className="space-y-2 border-t border-borde p-3"
      onSubmit={async (e) => {
        e.preventDefault(); onError("");
        try {
          const id = await q(db.rpc("plataforma_crear_empresa", { p_slug: f.slug, p_nombre: f.nombre }));
          setF({ nombre: "", slug: "" }); onCreada(id);
        } catch (err) { onError(err.message); }
      }}>
      <input className="campo" value={f.nombre} placeholder="Nueva empresa" onChange={(e) => setF({ nombre: e.target.value, slug: slug(e.target.value) })} />
      {f.nombre && (
        <div className="flex gap-2">
          <input className="campo font-mono" value={f.slug} onChange={(e) => setF({ ...f, slug: slug(e.target.value) })} aria-label="Código de acceso" />
          <button className="btn-primario shrink-0">Crear</button>
        </div>
      )}
    </form>
  );
}
