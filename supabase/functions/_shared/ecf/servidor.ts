// e-CF · solo para las Edge Functions (Deno): certificado de la empresa desde la base, descifrado.
import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";
import forge from "npm:node-forge@1.3.1";
import { descifrar, leerP12, texto, type Certificado } from "./firma.ts";

export async function cargarCertificado(srv: SupabaseClient, empresa: number): Promise<Certificado> {
  const { data, error } = await srv.from("ecf_certificados").select("p12_cifrado, clave_cifrada").eq("empresa_id", empresa).maybeSingle();
  if (error) throw new Error(error.message);
  if (!data) throw new Error("La empresa no tiene certificado digital cargado");
  const maestra = Deno.env.get("ECF_CLAVE_MAESTRA");
  if (!maestra) throw new Error("Falta configurar ECF_CLAVE_MAESTRA en el servidor");
  const p12 = await descifrar(data.p12_cifrado, maestra);
  const clave = texto.de(await descifrar(data.clave_cifrada, maestra));
  const c = leerP12(p12, clave, forge);
  if (c.vence < new Date().toISOString().slice(0, 10)) throw new Error(`El certificado digital venció el ${c.vence}`);
  return c;
}
