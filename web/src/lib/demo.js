// MODO DEMO: la base de datos real (las mismas migraciones de supabase/migrations) corre
// dentro del navegador con PGlite, con datos de ejemplo. Expone un objeto parecido al cliente
// de Supabase (auth, from, rpc) con lo que usa la web; cada consulta corre como el usuario
// conectado con rol "authenticated", así que RLS, permisos y triggers funcionan igual.
// Todo vive en memoria: al recargar la página vuelve al estado inicial.
import { PGlite } from "@electric-sql/pglite";
import auth_local from "../../../supabase/tests/_supabase_local.sql?raw";
import semilla from "../../../supabase/seed/demo.sql?raw";

const migraciones = import.meta.glob("../../../supabase/migrations/*.sql", {
  query: "?raw", import: "default", eager: true,
});

/** Usuarios para la pantalla de entrada de la vista previa (también los que se crean en ella). */
export async function usuariosDemo() {
  const pg = await base();
  const { rows } = await pg.query(`
    select u.user_id as id, u.nombre, u.es_admin, u.permisos, u.activo, e.nombre as empresa
      from usuarios u join empresas e on e.id = u.empresa_id
    union all
    select p.user_id, 'Superusuario', false, '{}', true, null from plataforma_admins p
    order by 6 nulls last, 3 desc, 2`);
  return rows;
}

/** Imita la Edge Function "usuarios" (supabase/functions/usuarios/index.ts) con la base del navegador. */
async function funcionUsuarios(body) {
  const pg = await base();
  const fallo = (m) => ({ data: null, error: { message: m, context: { json: async () => ({ error: m }) } } });
  const quien = await correr("select es_admin() as a, mi_empresa() as e, es_plataforma() as p");
  if (quien.error) return fallo(quien.error.message);
  const { a, e, p } = quien.data[0];
  if (!a && !p) return fallo("Solo el administrador puede crear accesos.");
  if (String(body.password ?? "").length < 8) return fallo("La contraseña debe tener al menos 8 caracteres.");
  try {
    if (body.accion === "crear") {
      const empresa = p && body.empresa_id ? Number(body.empresa_id) : Number(e);
      const nombre = String(body.nombre ?? "").trim();
      const usuario = String(body.usuario ?? "").trim().toLowerCase();
      if (!nombre) return fallo("Escriba el nombre de la persona.");
      if (!/^[a-z0-9._-]{3,30}$/.test(usuario)) return fallo("Usuario inválido: de 3 a 30 letras minúsculas, números, punto o guion.");
      const { rows: emp } = await pg.query("select slug from empresas where id = $1", [empresa]);
      if (!emp.length) return fallo("La empresa no existe.");
      const { rows: rep } = await pg.query("select 1 from usuarios where empresa_id = $1 and usuario = $2", [empresa, usuario]);
      if (rep.length) return fallo(`Ya existe el usuario «${usuario}» en esta empresa.`);
      const id = crypto.randomUUID();
      await pg.transaction(async (tx) => {
        await tx.query("insert into auth.users (id, email) values ($1, $2)", [id, `${usuario}@${emp[0].slug}.local`]);
        await tx.query("insert into usuarios (user_id, empresa_id, nombre, usuario, es_admin, permisos) values ($1, $2, $3, $4, $5, $6)",
          [id, empresa, nombre, usuario, body.es_admin === true, [...new Set(body.permisos ?? [])]]);
      });
      return { data: { ok: true, user_id: id, usuario, acceso: `${emp[0].slug} / ${usuario}` }, error: null };
    }
    if (body.accion === "clave") {
      const { rows } = await pg.query("select empresa_id from usuarios where user_id = $1", [body.user_id]);
      if (!rows.length) return fallo("El usuario no existe.");
      if (!p && Number(rows[0].empresa_id) !== Number(e)) return fallo("El usuario no es de su empresa.");
      return { data: { ok: true }, error: null };       // en la vista previa no hay contraseñas
    }
    return fallo("Acción desconocida");
  } catch (err) {
    return fallo(err.message);
  }
}

export const USUARIOS_DEMO = [
  { id: "00000000-0000-0000-0000-0000000000a1", nombre: "Administrador", detalle: "Todos los permisos" },
  { id: "00000000-0000-0000-0000-0000000000a2", nombre: "María Ventas", detalle: "Clientes, conduces y facturar" },
  { id: "00000000-0000-0000-0000-0000000000a3", nombre: "Pedro Almacén", detalle: "Entradas, preparar y ubicaciones" },
  { id: "00000000-0000-0000-0000-0000000000a4", nombre: "Luisa Consulta", detalle: "Solo mira" },
  { id: "00000000-0000-0000-0000-0000000000f1", nombre: "Superusuario", detalle: "Plataforma: empresas y campos (no ve sus datos)" },
];

let db;
async function base() {
  if (!db) {
    db = (async () => {
      const pg = new PGlite();
      await pg.exec(auth_local);
      for (const f of Object.keys(migraciones).sort()) await pg.exec(migraciones[f]);
      await pg.exec(semilla);
      return pg;
    })();
  }
  return db;
}

let usuario = sessionStorage.getItem("demo_usuario") || null;
const oyentes = new Set();
const sesion = () => (usuario ? { user: { id: usuario } } : null);

/** Corre la consulta como el usuario conectado (rol authenticated + su id). */
async function correr(sql, params = []) {
  const pg = await base();
  try {
    const r = await pg.transaction(async (tx) => {
      await tx.query("select set_config('request.jwt.claim.sub', $1, true)", [usuario ?? ""]);
      await tx.exec("set local role authenticated");
      return tx.query(sql, params);
    });
    // Como Supabase: bigint y numeric llegan como número.
    const numericas = (r.fields ?? []).filter((f) => f.dataTypeID === 20 || f.dataTypeID === 1700).map((f) => f.name);
    for (const fila of r.rows) for (const c of numericas) if (fila[c] != null) fila[c] = Number(fila[c]);
    // Como Supabase: una columna date llega como "AAAA-MM-DD" (no como fecha con hora).
    const fechas = (r.fields ?? []).filter((f) => f.dataTypeID === 1082).map((f) => f.name);
    for (const fila of r.rows) for (const c of fechas) if (fila[c] instanceof Date) fila[c] = fila[c].toISOString().slice(0, 10);
    return { data: r.rows, error: null };
  } catch (e) {
    return { data: null, error: { message: e.message } };
  }
}

const id_ = (n) => `"${String(n).replace(/"/g, "")}"`;

class Consulta {
  constructor(tabla) {
    this.tabla = tabla;
    this.accion = "select";
    this.cols = "*";
    this.filtros = [];
    this.orden = [];
  }
  select(cols = "*") { if (this.accion === "select") this.cols = cols; else this.devolver = true; return this; }
  insert(fila) { this.accion = "insert"; this.fila = fila; return this; }
  update(fila) { this.accion = "update"; this.fila = fila; return this; }
  delete() { this.accion = "delete"; return this; }
  eq(c, v) { this.filtros.push([c, "=", v]); return this; }
  in(c, v) { this.filtros.push([c, "in", v]); return this; }
  neq(c, v) { this.filtros.push([c, "<>", v]); return this; }
  gt(c, v) { this.filtros.push([c, ">", v]); return this; }
  gte(c, v) { this.filtros.push([c, ">=", v]); return this; }
  lt(c, v) { this.filtros.push([c, "<", v]); return this; }
  lte(c, v) { this.filtros.push([c, "<=", v]); return this; }
  is(c, v) { this.filtros.push([c, "=", v]); return this; }            // .is("col", null) → col is null
  ilike(c, v) { this.filtros.push([c, "ilike", v]); return this; }
  order(c, { ascending = true } = {}) { this.orden.push(`${id_(c)} ${ascending ? "asc" : "desc"}`); return this; }
  limit(n) { this.lim = n; return this; }
  range(desde, hasta) { this.desde = desde; this.lim = hasta - desde + 1; return this; }
  single() { this.uno = "single"; return this; }
  maybeSingle() { this.uno = "maybe"; return this; }

  armar() {
    const p = [];
    const val = (v) => { p.push(v === undefined ? null : typeof v === "object" && v !== null && !Array.isArray(v) ? JSON.stringify(v) : v); return `$${p.length}`; };
    // Se arma en el orden en que aparece en el SQL: los números de parámetro deben coincidir.
    const where = () => this.filtros.length
      ? " where " + this.filtros.map(([c, op, v]) =>
          op === "in" ? `${id_(c)} = any(${val(v)})` : v === null ? `${id_(c)} is ${op === "<>" ? "not " : ""}null` : `${id_(c)} ${op} ${val(v)}`).join(" and ")
      : "";
    const ret = this.devolver ? " returning *" : "";
    if (this.accion === "select") {
      const cols = this.cols === "*" ? "*" : this.cols.split(",").map((c) => id_(c.trim())).join(", ");
      return [`select ${cols} from ${id_(this.tabla)}${where()}${this.orden.length ? " order by " + this.orden.join(", ") : ""}${this.lim ? ` limit ${Number(this.lim)}` : ""}${this.desde ? ` offset ${Number(this.desde)}` : ""}`, p];
    }
    if (this.accion === "insert") {
      const k = Object.keys(this.fila);
      return [`insert into ${id_(this.tabla)} (${k.map(id_).join(", ")}) values (${k.map((c) => val(this.fila[c])).join(", ")})${ret}`, p];
    }
    if (this.accion === "update") {
      const set = Object.keys(this.fila).map((c) => `${id_(c)} = ${val(this.fila[c])}`).join(", ");
      return [`update ${id_(this.tabla)} set ${set}${where()}${ret}`, p];
    }
    return [`delete from ${id_(this.tabla)}${where()}`, p];
  }

  then(ok, mal) {
    const [sql, params] = this.armar();
    return correr(sql, params).then((r) => {
      if (r.error || !this.uno) return r;
      if (r.data.length === 0) return this.uno === "maybe" ? { data: null, error: null } : { data: null, error: { message: "No se encontró el registro" } };
      return { data: r.data[0], error: null };
    }).then(ok, mal);
  }
}

export const cliente = {
  demo: true,
  auth: {
    async getSession() { return { data: { session: sesion() } }; },
    onAuthStateChange(fn) { oyentes.add(fn); return { data: { subscription: { unsubscribe: () => oyentes.delete(fn) } } }; },
    async entrarDemo(id) {
      usuario = id; sessionStorage.setItem("demo_usuario", id);
      oyentes.forEach((fn) => fn("SIGNED_IN", sesion()));
      return { error: null };
    },
    async signOut() {
      usuario = null; sessionStorage.removeItem("demo_usuario");
      oyentes.forEach((fn) => fn("SIGNED_OUT", null));
      return { error: null };
    },
  },
  from: (tabla) => new Consulta(tabla),
  functions: {
    async invoke(nombre, { body } = {}) {
      if (nombre === "usuarios") return funcionUsuarios(body ?? {});
      return { data: null, error: { message: `La función ${nombre} no existe en la vista previa` } };
    },
  },
  async rpc(nombre, args = {}) {
    const k = Object.keys(args).filter((a) => args[a] !== undefined);
    // Lista de textos/números → arreglo de Postgres; objetos o listas de objetos → jsonb.
    const simple = (v) => Array.isArray(v) && v.every((x) => x === null || typeof x !== "object");
    const p = k.map((a) => (args[a] !== null && typeof args[a] === "object" && !simple(args[a]) ? JSON.stringify(args[a]) : args[a]));
    const r = await correr(`select * from ${id_(nombre)}(${k.map((a, i) => `${id_(a)} => $${i + 1}`).join(", ")})`, p);
    if (r.error) return r;
    // Función que devuelve un solo valor (jsonb, número…): como Supabase, se entrega el valor.
    if (r.data.length === 1 && Object.keys(r.data[0]).length === 1 && Object.keys(r.data[0])[0] === nombre) {
      return { data: r.data[0][nombre], error: null };
    }
    return r;
  },
  preparar: base,
};







