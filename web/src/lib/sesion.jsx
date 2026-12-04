import { createContext, useContext, useEffect, useState } from "react";
import { db, q } from "./conexion";

const Contexto = createContext(null);

// Campos que el superusuario puede renombrar o apagar por empresa (empresas.campos).
export const CAMPOS_BASE = {
  articulo: { singular: "Pieza", plural: "Piezas" },
  codigo_alterno: { nombre: "Código alterno", activo: true },
  marca: { nombre: "Marca", activo: true },
  modelo: { nombre: "Modelo", activo: true },
  anio: { nombre: "Año", activo: true },
  calidad: { nombre: "Calidad", activo: true },
  ubicacion: { nombre: "Ubicación", activo: true },
};

// Opciones fiscales y módulos que el superusuario enciende por empresa (empresas.opciones).
export const OPCIONES_BASE = { itbis: false, itbis_tasa: 18, precio_incluye_itbis: false, comprobantes: "ninguno", proforma: false };

/** Carga la sesión, el usuario (permisos) y su empresa; o si es el superusuario de la plataforma. */
export function ProveedorSesion({ children }) {
  const [estado, setEstado] = useState({ cargando: true, perfil: null, empresa: null, plataforma: false });
  const [sesionActual, setSesionActual] = useState(null);

  async function cargar(sesion) {
    setSesionActual(sesion);
    if (!sesion) return setEstado({ cargando: false, perfil: null, empresa: null, plataforma: false });
    try {
      const perfil = await q(db.from("usuarios").select("*").eq("user_id", sesion.user.id).maybeSingle());
      const empresa = perfil ? await q(db.from("empresas").select("*").eq("id", perfil.empresa_id).maybeSingle()) : null;
      const plataforma = perfil ? false : await q(db.rpc("es_plataforma"));
      setEstado({ cargando: false, perfil, empresa, plataforma: !!plataforma });
    } catch {
      setEstado({ cargando: false, perfil: null, empresa: null, plataforma: false });
    }
  }

  useEffect(() => {
    db.auth.getSession().then(({ data }) => cargar(data.session));
    const { data } = db.auth.onAuthStateChange((_e, s) => cargar(s));
    return () => data.subscription.unsubscribe();
  }, []);

  /** Vuelve a leer usuario y empresa (p. ej. después de guardar la configuración). */
  const refrescar = () => cargar(sesionActual);
  return <Contexto.Provider value={{ ...estado, refrescar }}>{children}</Contexto.Provider>;
}

export function useSesion() {
  const s = useContext(Contexto);
  /** ¿Puede hacer esto? El admin puede todo. */
  const puede = (...permisos) => !!s.perfil && (s.perfil.es_admin || permisos.some((p) => s.perfil.permisos.includes(p)));
  const campos = { ...CAMPOS_BASE, ...(s.empresa?.campos ?? {}) };
  /** Nombre y si se usa un campo: campo("marca") → { nombre: "Marca", activo: true } */
  const campo = (k) => ({ ...CAMPOS_BASE[k], ...(campos[k] ?? {}) });
  const opciones = { ...OPCIONES_BASE, ...(s.empresa?.opciones ?? {}) };
  return { ...s, puede, campo, articulo: campo("articulo"), opciones };
}
