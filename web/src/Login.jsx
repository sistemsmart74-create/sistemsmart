import { useEffect, useState } from "react";
import { db, MODO_DEMO, textoError } from "./lib/conexion";
import { ir } from "./lib/ruta";
import { Campo, MensajeError } from "./lib/ui";
import Icono from "./lib/Icono";

// Acceso: Empresa (código) + usuario + contraseña. En Supabase el correo es
// <usuario>@<empresa>.local (no hay registro público: los accesos los crea el admin).
export default function Login() {
  return (
    <div className="grid min-h-dvh place-items-center px-4 py-10">
      <div className="w-full max-w-sm">
        <div className="mb-8 flex items-center gap-3">
          <span className="grid size-10 place-items-center rounded-md bg-zinc-900 text-white"><Icono nombre="caja" className="size-5" /></span>
          <div>
            <div className="text-lg font-semibold leading-tight">AlmacenSmart</div>
            <div className="text-sm text-suave">Inventario, conduces y facturación</div>
          </div>
        </div>
        {MODO_DEMO ? <EntrarDemo /> : <EntrarReal />}
      </div>
    </div>
  );
}

function EntrarReal() {
  const [f, setF] = useState({ empresa: "", usuario: "", clave: "" });
  const [error, setError] = useState("");
  const [enviando, setEnviando] = useState(false);
  const cambiar = (k) => (e) => setF({ ...f, [k]: e.target.value });

  async function entrar(e) {
    e.preventDefault();
    setEnviando(true); setError("");
    const email = `${f.usuario.trim().toLowerCase()}@${f.empresa.trim().toLowerCase()}.local`;
    const { error } = await db.auth.signInWithPassword({ email, password: f.clave });
    if (error) setError(/invalid/i.test(error.message) ? "Empresa, usuario o contraseña incorrectos." : textoError(error.message));
    else ir("/inventario", { reemplazar: true });
    setEnviando(false);
  }

  return (
    <form onSubmit={entrar} className="tarjeta space-y-4 p-6">
      <Campo etiqueta="Empresa"><input className="campo" value={f.empresa} onChange={cambiar("empresa")} autoComplete="organization" required /></Campo>
      <Campo etiqueta="Usuario"><input className="campo" value={f.usuario} onChange={cambiar("usuario")} autoComplete="username" required /></Campo>
      <Campo etiqueta="Contraseña"><input className="campo" type="password" value={f.clave} onChange={cambiar("clave")} autoComplete="current-password" required /></Campo>
      <MensajeError>{error}</MensajeError>
      <button className="btn-primario w-full" disabled={enviando}>{enviando ? "Entrando…" : "Entrar"}</button>
    </form>
  );
}

function EntrarDemo() {
  const [usuarios, setUsuarios] = useState(null);
  const [entrando, setEntrando] = useState(null);
  useEffect(() => {
    import("./lib/demo.js").then(async (m) => {
      const { resumenPermisos } = await import("./lib/permisos.js");
      setUsuarios((await m.usuariosDemo()).filter((u) => u.activo).map((u) => ({
        id: u.id, nombre: u.nombre,
        detalle: u.empresa ? `${u.empresa} · ${resumenPermisos(u)}` : "Plataforma: empresas y campos (no ve sus datos)",
      })));
    });
  }, []);

  async function entrar(id) {
    setEntrando(id);
    await db.preparar();            // carga la base de ejemplo la primera vez (unos segundos)
    ir("/inventario", { reemplazar: true });   // cada quien empieza en Inventario
    await db.auth.entrarDemo(id);
  }

  return (
    <div className="tarjeta p-2">
      <div className="px-3 pb-2 pt-3 text-sm text-suave">
        Vista previa con datos de ejemplo. Elija con quién entrar para ver lo que puede hacer cada permiso.
      </div>
      {!usuarios && <div className="px-3 py-4 text-sm text-suave">Preparando la base de ejemplo…</div>}
      {(usuarios ?? []).map((u) => (
        <button key={u.id} onClick={() => entrar(u.id)} disabled={!!entrando}
          className="flex w-full items-center gap-3 rounded-md px-3 py-3 text-left transition-colors hover:bg-zinc-50 disabled:opacity-60">
          <span className="grid size-9 place-items-center rounded-full bg-zinc-100 text-zinc-600"><Icono nombre="usuario" /></span>
          <span className="flex-1">
            <span className="block text-sm font-medium">{u.nombre}</span>
            <span className="block text-xs text-suave">{u.detalle}</span>
          </span>
          {entrando === u.id && <span className="size-4 animate-spin rounded-full border-2 border-zinc-300 border-t-zinc-700" />}
        </button>
      ))}
    </div>
  );
}
