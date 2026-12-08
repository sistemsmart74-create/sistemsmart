// Edge Function "usuarios" (AlmacenSmart) · crea accesos y restablece contraseñas.
// - El ADMIN de una empresa crea usuarios de SU empresa (con los permisos que marque).
// - El SUPERUSUARIO de la plataforma crea el primer administrador de una empresa (empresa_id).
// Se verifica quién llama con su propia sesión ANTES de usar la service role.
// Usuario "maria" de la empresa con código "repuestos-x" → maria@repuestos-x.local
// Deploy: Supabase → Edge Functions → usuarios → pegar este archivo → Deploy.
// Prueba: un POST sin sesión debe responder 403.
import { createClient } from "jsr:@supabase/supabase-js@2";

const VERSION = 1;
const USUARIO_VALIDO = /^[a-z0-9._-]{3,30}$/;
const PERMISOS = ["editar_piezas", "editar_ubicacion", "editar_precios", "costos", "entradas", "ajustar_inventario",
                  "clientes", "descuentos", "conduces", "preparar", "facturar", "anular_facturas",
                  "cobros", "gastos", "finanzas",
                  "devoluciones", "editar_conduces", "autorizar_credito", "fiscal", "contabilidad",
                  "transferencias", "recibir_transferencias"];

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method === "GET") return json({ funcion: "usuarios", version: VERSION });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

  // 1) ¿Quién llama? Admin de una empresa o superusuario de la plataforma.
  const llamante = createClient(url, anon, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const [{ data: esAdmin }, { data: miEmpresa }, { data: esPlataforma }] = await Promise.all([
    llamante.rpc("es_admin"), llamante.rpc("mi_empresa"), llamante.rpc("es_plataforma"),
  ]);
  if (esAdmin !== true && esPlataforma !== true) {
    return json({ error: "Solo el administrador puede crear accesos." }, 403);
  }

  const srv = createClient(url, service, { auth: { persistSession: false } });
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Cuerpo inválido" }, 400); }

  const password = String(body.password ?? "");
  if (password.length < 8) return json({ error: "La contraseña debe tener al menos 8 caracteres." }, 400);

  if (body.accion === "crear") {
    // El superusuario elige la empresa; el admin solo crea en la suya.
    const empresaId = esPlataforma === true && body.empresa_id ? Number(body.empresa_id) : Number(miEmpresa);
    if (!empresaId) return json({ error: "Falta la empresa." }, 400);
    const nombre = String(body.nombre ?? "").trim();
    const usuario = String(body.usuario ?? "").trim().toLowerCase();
    if (!nombre) return json({ error: "Escriba el nombre de la persona." }, 400);
    if (!USUARIO_VALIDO.test(usuario)) return json({ error: "Usuario inválido: de 3 a 30 letras minúsculas, números, punto o guion." }, 400);
    const permisos = Array.isArray(body.permisos) ? [...new Set(body.permisos.map(String))] : [];
    if (permisos.some((p) => !PERMISOS.includes(p))) return json({ error: "Hay un permiso que no existe." }, 400);
    const esAdminNuevo = body.es_admin === true;

    const { data: emp } = await srv.from("empresas").select("id, slug, activa").eq("id", empresaId).single();
    if (!emp) return json({ error: "La empresa no existe." }, 404);
    const { data: repetido } = await srv.from("usuarios").select("user_id").eq("empresa_id", empresaId).eq("usuario", usuario).maybeSingle();
    if (repetido) return json({ error: `Ya existe el usuario «${usuario}» en esta empresa.` }, 409);

    const { data: creado, error } = await srv.auth.admin.createUser({
      email: `${usuario}@${emp.slug}.local`, password, email_confirm: true,
      user_metadata: { usuario, empresa: emp.slug },
    });
    if (error) return json({ error: error.message }, 400);

    const { error: errUsu } = await srv.from("usuarios").insert({
      user_id: creado.user.id, empresa_id: empresaId, nombre, usuario, es_admin: esAdminNuevo, permisos,
    });
    if (errUsu) {
      await srv.auth.admin.deleteUser(creado.user.id);
      return json({ error: errUsu.message }, 400);
    }
    return json({ ok: true, user_id: creado.user.id, usuario, acceso: `${emp.slug} / ${usuario}` });
  }

  if (body.accion === "clave") {
    const userId = String(body.user_id ?? "");
    const { data: u } = await srv.from("usuarios").select("empresa_id").eq("user_id", userId).maybeSingle();
    if (!u) return json({ error: "El usuario no existe." }, 404);
    if (esPlataforma !== true && u.empresa_id !== Number(miEmpresa)) return json({ error: "El usuario no es de su empresa." }, 403);
    const { error } = await srv.auth.admin.updateUserById(userId, { password });
    if (error) return json({ error: error.message }, 400);
    return json({ ok: true });
  }

  return json({ error: "Acción desconocida" }, 400);
});
