// Con VITE_SUPABASE_URL y VITE_SUPABASE_ANON_KEY → Supabase real.
// Sin ellas → MODO DEMO (base de datos dentro del navegador; ver demo.js).
import { createClient } from "@supabase/supabase-js";

const url = import.meta.env.VITE_SUPABASE_URL;
const llave = import.meta.env.VITE_SUPABASE_ANON_KEY;

export const MODO_DEMO = !url || !llave;

export const db = MODO_DEMO ? (await import("./demo.js")).cliente : createClient(url, llave);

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
