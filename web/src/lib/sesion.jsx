import { createContext, useContext, useEffect, useState } from "react";
import { db, q } from "./conexion";

const Contexto = createContext(null);

/** Carga la sesión, el usuario (permisos) y su empresa. */
export function ProveedorSesion({ children }) {
  const [estado, setEstado] = useState({ cargando: true, perfil: null, empresa: null });

  async function cargar(sesion) {
    if (!sesion) return setEstado({ cargando: false, perfil: null, empresa: null });
    try {
      const perfil = await q(db.from("usuarios").select("*").eq("user_id", sesion.user.id).maybeSingle());
      const empresa = perfil ? await q(db.from("empresas").select("*").eq("id", perfil.empresa_id).maybeSingle()) : null;
      setEstado({ cargando: false, perfil, empresa });
    } catch {
      setEstado({ cargando: false, perfil: null, empresa: null });
    }
  }

  useEffect(() => {
    db.auth.getSession().then(({ data }) => cargar(data.session));
    const { data } = db.auth.onAuthStateChange((_e, s) => cargar(s));
    return () => data.subscription.unsubscribe();
  }, []);

  return <Contexto.Provider value={estado}>{children}</Contexto.Provider>;
}

export function useSesion() {
  const s = useContext(Contexto);
  /** ¿Puede hacer esto? El admin puede todo. */
  const puede = (...permisos) => !!s.perfil && (s.perfil.es_admin || permisos.some((p) => s.perfil.permisos.includes(p)));
  return { ...s, puede };
}
