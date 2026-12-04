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

    try {
      // Llamada directa a Supabase en lugar de usar db.auth.signInWithPassword
      // porque el cliente de Supabase tiene problemas con la autenticación
      const supabaseUrl = "https://nkfflpbozdtgyhdyeaxt.supabase.co";
      const anonKey = "sb_publishable_1UdSrqBjJ1npySobLM99dA_w6qRxqS9";

      const response = await fetch(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'apikey': anonKey
        },
        body: JSON.stringify({
          email: email,
          password: f.clave
        })
      });

      const json = await response.json();

      console.log("📡 Response status:", response.status);
      console.log("📦 Response body:", json);

      if (!response.ok || !json.access_token) {
        console.error("❌ Auth failed:", json);
        setError("Empresa, usuario o contraseña incorrectos.");
      } else {
        console.log("✅ Auth successful, token obtained");
        console.log("🔑 Token:", json.access_token.substring(0, 30) + "...");
        console.log("👤 User ID:", json.user?.id);

        // Guardar la sesión en localStorage con el formato que Supabase espera
        const expiresAt = Math.floor(Date.now() / 1000) + 3600;
        const sessionData = {
          access_token: json.access_token,
          refresh_token: json.refresh_token,
          expires_in: 3600,
          expires_at: expiresAt,
          token_type: "bearer",
          user: json.user
        };

        // Guardar en localStorage con la clave que el cliente de Supabase espera
        const projectId = supabaseUrl.split("//")[1].split(".")[0]; // Extrae "nkfflpbozdtgyhdyeaxt" de la URL
        const storageKey = `sb-${projectId}-auth-token`;
        localStorage.setItem(storageKey, JSON.stringify({
          currentSession: sessionData,
          expiresAt: expiresAt
        }));

        console.log("✅ Session saved to localStorage with key:", storageKey);

        // ⚠️ CRÍTICO: Restaurar la sesión en el cliente de Supabase INMEDIATAMENTE
        // Si no lo hacemos aquí, el cliente seguirá sin sesión cuando intente hacer queries
        try {
          await db.auth.setSession({
            access_token: json.access_token,
            refresh_token: json.refresh_token
          });
          console.log("✅ Session restored in Supabase client");
        } catch (setSessionError) {
          console.error("❌ Error setting session in client:", setSessionError.message);
        }

        console.log("🔄 Redirecting to dashboard...");
        ir("/dashboard", { reemplazar: true });
      }
    } catch (err) {
      setError(textoError(err.message));
    }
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
    await db.auth.entrarDemo(id);   // establecer la sesión
    ir("/dashboard", { reemplazar: true });   // redirigir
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
