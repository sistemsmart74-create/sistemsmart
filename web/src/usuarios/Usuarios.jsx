import { useEffect, useState } from "react";
import { db, llamarFuncion, q } from "../lib/conexion";
import { useSesion } from "../lib/sesion";
import { PERMISOS, PLANTILLAS, resumenPermisos } from "../lib/permisos";
import { Campo, Cargando, MensajeError, Ventana } from "../lib/ui";
import Icono from "../lib/Icono";

// Usuarios y permisos de la empresa (solo su administrador). Crear el acceso y cambiar la
// contraseña pasan por la Edge Function "usuarios"; nombre, permisos y activo, por usuario_actualizar.
export default function Usuarios() {
  const { perfil, empresa } = useSesion();
  const [filas, setFilas] = useState(null);
  const [error, setError] = useState("");
  const [ventana, setVentana] = useState(null);   // { tipo: "nuevo" | "editar" | "clave", u }

  const cargar = () => q(db.from("usuarios").select("*").order("nombre")).then(setFilas).catch((e) => setError(e.message));
  useEffect(() => { cargar(); }, []);

  async function activar(u, activo) {
    setError("");
    try { await q(db.rpc("usuario_actualizar", { p_user: u.user_id, p_nombre: null, p_es_admin: null, p_permisos: null, p_activo: activo })); await cargar(); }
    catch (e) { setError(e.message); }
  }

  return (
    <section className="tarjeta overflow-hidden">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-borde p-5">
        <div>
          <h2 className="font-semibold">Usuarios y permisos</h2>
          <p className="text-sm text-suave">Para entrar, cada persona escribe la empresa <b className="font-mono text-tinta">{empresa.slug}</b>, su usuario y su contraseña.</p>
        </div>
        <button className="btn-primario" onClick={() => setVentana({ tipo: "nuevo" })}><Icono nombre="mas" />Nuevo usuario</button>
      </div>
      <div className="px-5 pt-3"><MensajeError>{error}</MensajeError></div>
      {!filas ? <Cargando /> : (
        <table className="w-full text-sm">
          <thead><tr className="border-b border-borde bg-zinc-50 text-left">
            {["Nombre", "Usuario", "Permisos", "Estado"].map((t) => <th key={t} className="rotulo px-5 py-2.5">{t}</th>)}<th />
          </tr></thead>
          <tbody>
            {filas.map((u) => (
              <tr key={u.user_id} className={`border-b border-borde last:border-0 ${u.activo ? "" : "text-suave"}`}>
                <td className="px-5 py-3 font-medium">{u.nombre}{u.user_id === perfil.user_id && <span className="ml-2 text-xs font-normal text-suave">(usted)</span>}</td>
                <td className="px-5 py-3 font-mono">{u.usuario}</td>
                <td className="px-5 py-3">{resumenPermisos(u)}</td>
                <td className="px-5 py-3">{u.activo ? <span className="text-ok">Activo</span> : "Desactivado"}</td>
                <td className="whitespace-nowrap px-3 py-2 text-right">
                  <button className="btn-fantasma py-1" onClick={() => setVentana({ tipo: "editar", u })}><Icono nombre="lapiz" />Permisos</button>
                  <button className="btn-fantasma py-1" onClick={() => setVentana({ tipo: "clave", u })}><Icono nombre="candado" />Contraseña</button>
                  {u.user_id !== perfil.user_id && (u.activo
                    ? <button className="btn-fantasma py-1 text-error" onClick={() => activar(u, false)}>Desactivar</button>
                    : <button className="btn-fantasma py-1" onClick={() => activar(u, true)}>Activar</button>)}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {ventana?.tipo === "nuevo" && <NuevoUsuario onCerrar={() => setVentana(null)} onListo={cargar} />}
      {ventana?.tipo === "editar" && <EditarUsuario u={ventana.u} onCerrar={() => setVentana(null)} onListo={cargar} />}
      {ventana?.tipo === "clave" && <CambiarClave u={ventana.u} onCerrar={() => setVentana(null)} />}
    </section>
  );
}

/** Casillas de permisos agrupadas + plantillas que marcan varios de una vez. */
export function PanelPermisos({ esAdmin, setEsAdmin, permisos, setPermisos, bloquearAdmin = false }) {
  const grupos = [...new Set(PERMISOS.map((p) => p.grupo))];
  const alternar = (k, si) => setPermisos(si ? [...new Set([...permisos, k])] : permisos.filter((x) => x !== k));
  return (
    <div className="space-y-4">
      <label className={`flex items-start gap-3 rounded-md border px-3 py-3 ${esAdmin ? "border-zinc-900" : "border-borde"}`}>
        <input type="checkbox" className="mt-0.5 size-4 accent-zinc-900" checked={esAdmin} disabled={bloquearAdmin} onChange={(e) => setEsAdmin(e.target.checked)} />
        <span><b>Administrador</b><span className="block text-sm text-suave">Puede todo: usuarios, configuración, costos y permisos.{bloquearAdmin && " (No puede quitárselo a sí mismo.)"}</span></span>
      </label>
      {!esAdmin && (
        <>
          <div className="flex flex-wrap items-center gap-1.5 text-sm">
            <span className="text-suave">Plantillas:</span>
            {PLANTILLAS.map((p) => (
              <button type="button" key={p.nombre} className="rounded-full px-3 py-1 ring-1 ring-borde hover:bg-zinc-50" onClick={() => setPermisos(p.permisos)}>{p.nombre}</button>
            ))}
          </div>
          <div className="grid gap-4 sm:grid-cols-3">
            {grupos.map((g) => (
              <div key={g}>
                <div className="rotulo mb-1.5">{g}</div>
                {PERMISOS.filter((p) => p.grupo === g).map((p) => (
                  <label key={p.clave} className="flex items-start gap-2 py-1.5 text-sm">
                    <input type="checkbox" className="mt-0.5 size-4 accent-zinc-900" checked={permisos.includes(p.clave)} onChange={(e) => alternar(p.clave, e.target.checked)} />
                    <span>{p.nombre}<span className="block text-xs text-suave">{p.desc}</span></span>
                  </label>
                ))}
              </div>
            ))}
          </div>
        </>
      )}
    </div>
  );
}

const sugerirUsuario = (nombre) => nombre.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").trim().split(/\s+/)[0]?.replace(/[^a-z0-9._-]/g, "") ?? "";
const claveAlAzar = () => {
  const l = "abcdefghjkmnpqrstuvwxyz", n = "23456789";
  const r = (s) => s[Math.floor(Math.random() * s.length)];
  return Array.from({ length: 6 }, () => r(l)).join("") + r(n) + r(n);
};

export function NuevoUsuario({ empresaId = null, soloAdmin = false, onCerrar, onListo }) {
  const { empresa } = useSesion();
  const [f, setF] = useState({ nombre: "", usuario: "", password: claveAlAzar() });
  const [tocadoUsuario, setTocadoUsuario] = useState(false);
  const [esAdmin, setEsAdmin] = useState(soloAdmin);
  const [permisos, setPermisos] = useState(PLANTILLAS[0].permisos);
  const [error, setError] = useState("");
  const [listo, setListo] = useState(null);
  const [enviando, setEnviando] = useState(false);

  async function crear(e) {
    e.preventDefault(); setError(""); setEnviando(true);
    try {
      const r = await llamarFuncion("usuarios", { accion: "crear", empresa_id: empresaId, nombre: f.nombre, usuario: f.usuario,
                                                  password: f.password, es_admin: esAdmin, permisos: esAdmin ? [] : permisos });
      setListo(r); onListo?.();
    } catch (err) { setError(err.message); }
    finally { setEnviando(false); }
  }

  if (listo) {
    const [codigo, usuario] = listo.acceso.split(" / ");
    return (
      <Ventana titulo="Acceso creado" onCerrar={onCerrar} ancho="max-w-md">
        <p className="mb-3 text-sm">Entréguele estos datos a <b>{f.nombre}</b>. La contraseña no se vuelve a mostrar (se puede cambiar después).</p>
        <dl className="space-y-1.5 rounded-md bg-zinc-50 p-4 font-mono text-sm">
          <div className="flex justify-between"><dt className="font-sans text-suave">Empresa</dt><dd>{codigo}</dd></div>
          <div className="flex justify-between"><dt className="font-sans text-suave">Usuario</dt><dd>{usuario}</dd></div>
          <div className="flex justify-between"><dt className="font-sans text-suave">Contraseña</dt><dd>{f.password}</dd></div>
        </dl>
        <div className="mt-4 flex justify-end gap-2">
          <button className="btn-secundario" onClick={() => navigator.clipboard?.writeText(`Empresa: ${codigo}\nUsuario: ${usuario}\nContraseña: ${f.password}`)}>Copiar</button>
          <button className="btn-primario" onClick={onCerrar}>Listo</button>
        </div>
      </Ventana>
    );
  }

  return (
    <Ventana titulo={soloAdmin ? "Crear administrador de la empresa" : "Nuevo usuario"} onCerrar={onCerrar} ancho="max-w-3xl">
      <form onSubmit={crear} className="space-y-5">
        <div className="grid gap-4 sm:grid-cols-3">
          <Campo etiqueta="Nombre de la persona">
            <input className="campo" value={f.nombre} autoFocus required
              onChange={(e) => setF({ ...f, nombre: e.target.value, usuario: tocadoUsuario ? f.usuario : sugerirUsuario(e.target.value) })} />
          </Campo>
          <Campo etiqueta="Usuario" ayuda={empresaId ? null : `Entra con la empresa «${empresa?.slug}».`}>
            <input className="campo font-mono" value={f.usuario} required onChange={(e) => { setTocadoUsuario(true); setF({ ...f, usuario: e.target.value.toLowerCase() }); }} />
          </Campo>
          <Campo etiqueta="Contraseña" ayuda="Mínimo 8 caracteres.">
            <input className="campo font-mono" value={f.password} required minLength={8} onChange={(e) => setF({ ...f, password: e.target.value })} />
          </Campo>
        </div>
        {!soloAdmin && <PanelPermisos esAdmin={esAdmin} setEsAdmin={setEsAdmin} permisos={permisos} setPermisos={setPermisos} />}
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario" disabled={enviando}>{enviando ? "Creando…" : "Crear acceso"}</button>
        </div>
      </form>
    </Ventana>
  );
}

function EditarUsuario({ u, onCerrar, onListo }) {
  const { perfil, refrescar } = useSesion();
  const [nombre, setNombre] = useState(u.nombre);
  const [esAdmin, setEsAdmin] = useState(u.es_admin);
  const [permisos, setPermisos] = useState(u.permisos ?? []);
  const [error, setError] = useState("");
  const yo = u.user_id === perfil.user_id;

  async function guardar(e) {
    e.preventDefault(); setError("");
    try {
      await q(db.rpc("usuario_actualizar", { p_user: u.user_id, p_nombre: nombre, p_es_admin: esAdmin, p_permisos: esAdmin ? [] : permisos, p_activo: null }));
      onListo(); if (yo) refrescar(); onCerrar();
    } catch (err) { setError(err.message); }
  }

  return (
    <Ventana titulo={`Permisos de ${u.nombre}`} onCerrar={onCerrar} ancho="max-w-3xl">
      <form onSubmit={guardar} className="space-y-5">
        <Campo etiqueta="Nombre"><input className="campo max-w-sm" value={nombre} onChange={(e) => setNombre(e.target.value)} required /></Campo>
        <PanelPermisos esAdmin={esAdmin} setEsAdmin={setEsAdmin} permisos={permisos} setPermisos={setPermisos} bloquearAdmin={yo} />
        <p className="text-sm text-suave">Los cambios valen la próxima vez que la persona abra el sistema.</p>
        <MensajeError>{error}</MensajeError>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
          <button className="btn-primario">Guardar</button>
        </div>
      </form>
    </Ventana>
  );
}

function CambiarClave({ u, onCerrar }) {
  const [password, setPassword] = useState(claveAlAzar());
  const [error, setError] = useState("");
  const [listo, setListo] = useState(false);
  async function guardar(e) {
    e.preventDefault(); setError("");
    try { await llamarFuncion("usuarios", { accion: "clave", user_id: u.user_id, password }); setListo(true); }
    catch (err) { setError(err.message); }
  }
  return (
    <Ventana titulo={`Contraseña de ${u.nombre}`} onCerrar={onCerrar} ancho="max-w-md">
      {listo ? (
        <>
          <p className="text-sm">Listo. La nueva contraseña de <b>{u.usuario}</b> es <b className="font-mono">{password}</b>.</p>
          <div className="mt-4 flex justify-end"><button className="btn-primario" onClick={onCerrar}>Cerrar</button></div>
        </>
      ) : (
        <form onSubmit={guardar} className="space-y-4">
          <Campo etiqueta="Nueva contraseña" ayuda="Mínimo 8 caracteres."><input className="campo font-mono" value={password} onChange={(e) => setPassword(e.target.value)} minLength={8} required /></Campo>
          <MensajeError>{error}</MensajeError>
          <div className="flex justify-end gap-2">
            <button type="button" className="btn-secundario" onClick={onCerrar}>Cancelar</button>
            <button className="btn-primario">Cambiar contraseña</button>
          </div>
        </form>
      )}
    </Ventana>
  );
}
