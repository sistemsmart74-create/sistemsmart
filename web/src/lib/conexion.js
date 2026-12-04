// Con VITE_SUPABASE_URL y VITE_SUPABASE_ANON_KEY → Supabase real.
// Sin ellas → MODO DEMO (base de datos dentro del navegador; ver demo.js).
import { createClient } from "@supabase/supabase-js";

let url = import.meta.env.VITE_SUPABASE_URL;
let llave = import.meta.env.VITE_SUPABASE_ANON_KEY;

// MODO_DEMO si no hay credenciales definidas
export const MODO_DEMO = !url || !llave || url === "" || llave === "";

console.log("🔍 Modo:", MODO_DEMO ? "DEMO" : "SUPABASE");
console.log("📡 URL:", url ? url.substring(0, 30) + "..." : "undefined");
console.log("🔑 Key:", llave ? llave.substring(0, 20) + "..." : "undefined");
console.log("📦 Supabase JS version:", "latest");

let dbInstance;
if (MODO_DEMO) {
  console.log("⚠️ USANDO MODO DEMO - Base de datos en navegador");
  const demoModule = await import("./demo.js");
  dbInstance = demoModule.cliente;
  // Inicializar la base de datos (migraciones + datos demo) una sola vez
  console.log("🔄 Inicializando base de datos en navegador...");
  await dbInstance.preparar();
  console.log("✅ Base de datos inicializada");
} else {
  console.log("✅ USANDO SUPABASE REAL");
  try {
    // Crear cliente SIN intentar restaurar sesión aquí
    // (el ProveedorSesion lo maneja correctamente)
    dbInstance = createClient(url, llave, {
      auth: {
        storage: typeof window !== 'undefined' ? window.localStorage : undefined,
        autoRefreshToken: true,
        persistSession: true,
        detectSessionInUrl: false  // No detectar URL, el ProveedorSesion maneja la sesión
      }
    });
    console.log("✅ Cliente de Supabase creado exitosamente");
  } catch (e) {
    console.error("❌ Error al crear cliente:", e.message);
    throw e;
  }
}

export const db = dbInstance;

// Los errores propios de la base ya vienen en español; estos son los de Postgres.
const TRADUCCIONES = [
  [/violates foreign key/i, "No se puede borrar: está en uso."],
  [/duplicate key|unique constraint/i, "Ya existe un registro con ese nombre o código."],
  [/row-level security|permission denied/i, "No tiene permiso para hacer esto."],
  [/violates check constraint/i, "Algún dato no es válido. Revise los campos."],
  [/null value in column/i, "Falta un dato obligatorio."],
];
export const textoError = (m) => TRADUCCIONES.find(([re]) => re.test(m))?.[1] ?? m;

/** Llama una Edge Function (en la vista previa, la imita demo.js) y lanza su error en español. */
export async function llamarFuncion(nombre, body) {
  const { data, error } = await db.functions.invoke(nombre, { body });
  if (error) {
    let texto = error.message;
    try { texto = (await error.context.json()).error ?? texto; } catch { /* sin cuerpo */ }
    throw new Error(textoError(texto));
  }
  return data;
}

/** Devuelve los datos o lanza el error con un texto para mostrar en pantalla. */
export async function q(promesa) {
  const { data, error } = await promesa;
  if (error) throw new Error(textoError(error.message));
  return data;
}
