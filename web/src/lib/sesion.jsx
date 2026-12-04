import { createContext, useContext, useEffect, useState } from "react";
import { db, q, MODO_DEMO } from "./conexion";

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
      console.log("👤 Cargando perfil para usuario:", sesion.user.id);
      const perfil = await q(db.from("usuarios").select("*").eq("user_id", sesion.user.id).maybeSingle());
      console.log("✅ Perfil cargado:", perfil);

      // En MODO_DEMO: si no encontró el usuario pero hay sesión, es un usuario "fantasma" de una sesión anterior
      // Limpiar localStorage y volver al Login
      if (!perfil && MODO_DEMO) {
        console.warn("⚠️ Usuario no encontrado en MODO_DEMO, limpiando sesión anterior");
        localStorage.clear();
        return setEstado({ cargando: false, perfil: null, empresa: null, plataforma: false });
      }

      const empresa = perfil ? await q(db.from("empresas").select("*").eq("id", perfil.empresa_id).maybeSingle()) : null;
      const plataforma = perfil ? false : await q(db.rpc("es_plataforma"));
      setEstado({ cargando: false, perfil, empresa, plataforma: !!plataforma });
    } catch (e) {
      console.error("❌ Error al cargar sesión:", e.message);
      setEstado({ cargando: false, perfil: null, empresa: null, plataforma: false });
    }
  }

  useEffect(() => {
    async function restaurarSesion() {
      // Primero, intentar leer desde localStorage (donde Login.jsx la guardó)
      const savedSession = localStorage.getItem('supabase.auth.token');
      if (savedSession) {
        try {
          const sessionData = JSON.parse(savedSession);
          if (sessionData.currentSession?.user) {
            console.log("📋 Sesión restaurada desde localStorage");
            // Restaurar la sesión en el cliente de Supabase para que use el token
            await db.auth.setSession(sessionData.currentSession);
            cargar(sessionData.currentSession);
            return; // No hacer nada más si se restauró desde localStorage
          }
        } catch (e) {
          console.warn("⚠️ No se pudo parsear sesión de localStorage:", e.message);
        }
      }

      // Si no hay sesión guardada, intentar obtener desde Supabase
      try {
        const { data } = await db.auth.getSession();
        if (data.session) {
          console.log("📋 Sesión obtenida desde Supabase");
          cargar(data.session);
        } else {
          console.log("⚠️ No hay sesión ni en localStorage ni en Supabase");
          cargar(null);
        }
      } catch (e) {
        console.warn("⚠️ Error al obtener sesión de Supabase:", e.message);
        cargar(null);
      }
    }

    restaurarSesion();

    // Escuchar cambios de autenticación (p.ej. logout, cambios de token)
    const { data } = db.auth.onAuthStateChange((_e, s) => {
      console.log("🔄 Cambio de estado de autenticación detectado");
      cargar(s);
    });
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
