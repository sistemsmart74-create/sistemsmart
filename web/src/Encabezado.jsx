import { useEffect, useRef, useState } from "react";
import { db, q, MODO_DEMO } from "./lib/conexion";
import { useSesion } from "./lib/sesion";
import { Enlace, useRuta } from "./lib/ruta";
import { modulos, moduloActivo, opcionActiva } from "./lib/menu";
import Icono from "./lib/Icono";

// Encabezado: un botón por módulo con su menú desplegable (cada opción es una página aparte).
// En el teléfono, un solo botón «Menú» con todos los módulos.
export default function Encabezado() {
  const sesion = useSesion();
  const { perfil, empresa, plataforma, puede } = sesion;
  const { camino } = useRuta();
  const [abierto, setAbierto] = useState(null);       // clave del módulo con el desplegable abierto
  const [movil, setMovil] = useState(false);
  const [vencidas, setVencidas] = useState(0);
  const nav = useRef(null);

  const mods = plataforma ? [] : modulos(sesion);
  const activo = moduloActivo(mods, camino);
  const opcion = opcionActiva(mods, camino);

  // Al cambiar de página se cierran los menús; y se revisa si hay facturas vencidas (aviso en Finanzas).
  useEffect(() => {
    setAbierto(null); setMovil(false);
    if (!plataforma && puede("cobros", "finanzas")) {
      q(db.from("vista_facturas").select("id").eq("estado_pago", "vencida")).then((r) => setVencidas(r.length)).catch(() => {});
    }
  }, [camino, plataforma]);

  useEffect(() => {
    if (!abierto) return;
    const fuera = (e) => !nav.current?.contains(e.target) && setAbierto(null);
    const tecla = (e) => e.key === "Escape" && setAbierto(null);
    document.addEventListener("mousedown", fuera);
    document.addEventListener("keydown", tecla);
    return () => { document.removeEventListener("mousedown", fuera); document.removeEventListener("keydown", tecla); };
  }, [abierto]);

  const marca = (m) => m.clave === "finanzas" && vencidas > 0 && (
    <span className="ml-1.5 rounded-full bg-red-600 px-1.5 text-[11px] font-semibold leading-4 text-white" title={`${vencidas} factura(s) vencida(s)`}>{vencidas}</span>
  );

  return (
    <header className="sticky top-0 z-30 bg-zinc-900 text-white">
      {MODO_DEMO && (
        <div className="bg-zinc-700 px-4 py-1 text-center text-xs text-zinc-200">
          Vista previa con datos de ejemplo · los cambios se borran al recargar la página
        </div>
      )}
      <div className="mx-auto flex h-14 max-w-7xl items-center gap-4 px-4 sm:px-6">
        <Enlace a="/" className="flex shrink-0 items-center gap-2.5">
          {empresa?.logo_path
            ? <img src={empresa.logo_path} alt="" className="h-8 w-auto rounded bg-white p-0.5" />
            : <span className="grid size-8 place-items-center rounded bg-white/10"><Icono nombre="caja" /></span>}
          <span className="max-w-40 truncate font-semibold">{plataforma ? "AlmacenSmart" : empresa?.nombre}</span>
        </Enlace>

        {plataforma ? (
          <nav className="flex h-full items-stretch text-sm">
            <span className="flex items-center border-b-2 border-white px-3">Empresas</span>
          </nav>
        ) : (
          <nav ref={nav} className="hidden h-full items-stretch gap-0.5 text-sm lg:flex" aria-label="Menú principal">
            {mods.map((m) => (
              <div key={m.clave} className="relative flex">
                <button
                  className={`flex items-center gap-1 border-b-2 px-3 transition-colors ${activo?.clave === m.clave ? "border-white text-white" : "border-transparent text-zinc-400 hover:text-white"}`}
                  aria-expanded={abierto === m.clave} aria-haspopup="menu"
                  onClick={() => setAbierto(abierto === m.clave ? null : m.clave)}>
                  {m.texto}{marca(m)}<Icono nombre="abajo" className={`size-3.5 transition-transform ${abierto === m.clave ? "rotate-180" : ""}`} />
                </button>
                {abierto === m.clave && (
                  <div role="menu" className="absolute left-0 top-full z-40 mt-1.5 w-64 rounded-xl border border-borde bg-superficie p-1.5 text-tinta shadow-2xl ring-1 ring-black/5">
                    <Desplegable m={m} opcion={opcion} vencidas={vencidas} />
                  </div>
                )}
              </div>
            ))}
          </nav>
        )}

        <div className="ml-auto flex items-center gap-2 text-sm">
          <span className="hidden items-center gap-2 text-zinc-300 xl:flex">
            <Icono nombre="usuario" />{plataforma ? "Superusuario" : perfil?.nombre || "Cargando…"}
          </span>
          {!plataforma && (
            <button className="btn-fantasma text-zinc-200 hover:bg-white/10 hover:text-white lg:hidden" onClick={() => setMovil(!movil)} aria-expanded={movil}>
              <Icono nombre="menu" />Menú{vencidas > 0 && <span className="rounded-full bg-red-600 px-1.5 text-[11px] font-semibold text-white">{vencidas}</span>}
            </button>
          )}
          <button className="btn-fantasma text-zinc-300 hover:bg-white/10 hover:text-white" onClick={() => db.auth.signOut()}>
            <Icono nombre="salir" /><span className="hidden sm:inline">Salir</span>
          </button>
        </div>
      </div>

      {/* Teléfono y tableta: todos los módulos en una lista */}
      {movil && (
        <div className="max-h-[80dvh] overflow-y-auto border-t border-white/10 bg-superficie text-tinta shadow-xl lg:hidden">
          <div className="mx-auto grid max-w-7xl gap-x-6 px-4 py-3 sm:grid-cols-2">
            {mods.map((m) => (
              <div key={m.clave} className="py-2">
                <div className="px-3 pb-1 text-sm font-semibold">{m.texto}</div>
                <OpcionesMovil m={m} opcion={opcion} vencidas={vencidas} />
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Dónde estoy: módulo › opción */}
      {activo && opcion && (
        <div className="border-t border-white/10 bg-zinc-800 text-xs text-zinc-300">
          <div className="mx-auto max-w-7xl px-4 py-1.5 sm:px-6">{activo.texto} <span className="text-zinc-500">›</span> {opcion.grupo && <>{opcion.grupo} <span className="text-zinc-500">›</span> </>}<span className="text-white">{opcion.texto}</span></div>
        </div>
      )}
    </header>
  );
}

/** Desplegable de escritorio: opciones directas y grupos que abren su submenú al lado (al pasar o tocar). */
function Desplegable({ m, opcion, vencidas }) {
  const actual = m.opciones.findIndex((o) => o.hijos?.some((h) => h.a === opcion?.a));
  const [sub, setSub] = useState(null);
  return m.opciones.map((o, i) => o.hijos ? (
    <div key={o.texto} className="relative" onMouseEnter={() => setSub(i)} onMouseLeave={() => setSub(null)}>
      <button type="button" role="menuitem" aria-haspopup="menu" aria-expanded={sub === i}
        onClick={() => setSub(sub === i ? null : i)}
        className={`flex w-full items-center gap-2.5 rounded-lg px-2.5 py-2 text-left text-sm transition-colors ${sub === i ? "bg-zinc-100" : "hover:bg-zinc-100"} ${actual === i ? "font-medium" : ""}`}>
        <Cuadro icono={o.icono} activo={actual === i} />
        <span className="flex-1">{o.texto}</span>
        {o.texto === "Cuentas por cobrar" && vencidas > 0 && <span className="size-2 rounded-full bg-red-600" />}
        <Icono nombre="derecha" className="size-3.5 text-zinc-400" />
      </button>
      {sub === i && (
        <div role="menu" className="absolute left-full top-0 z-50 -mt-1.5 pl-2">
          <div className="w-72 rounded-xl border border-borde bg-superficie p-1.5 shadow-2xl ring-1 ring-black/5">
            <div className="px-2.5 pb-1 pt-1.5 text-[11px] font-semibold uppercase tracking-wider text-suave">{o.texto}</div>
            {o.hijos.map((h) => <Hoja key={h.a} o={h} opcion={opcion} vencidas={vencidas} />)}
          </div>
        </div>
      )}
    </div>
  ) : (
    <div key={o.a} onMouseEnter={() => setSub(null)}><Hoja o={o} opcion={opcion} vencidas={vencidas} conIcono /></div>
  ));
}

function Cuadro({ icono, activo }) {
  return (
    <span className={`grid size-7 shrink-0 place-items-center rounded-md ${activo ? "bg-zinc-900 text-white" : "bg-zinc-100 text-zinc-600"}`}>
      <Icono nombre={icono ?? "lista"} className="size-3.5" />
    </span>
  );
}

function Hoja({ o, opcion, vencidas, conIcono }) {
  const activa = opcion?.a === o.a;
  return (
    <Enlace a={o.a} role="menuitem" aria-current={activa ? "page" : undefined}
      className={`flex items-center gap-2.5 rounded-lg px-2.5 py-2 text-sm transition-colors hover:bg-zinc-100 ${activa ? "bg-zinc-100 font-medium" : ""}`}>
      {conIcono && <Cuadro icono={o.icono} activo={activa} />}
      <span className="min-w-0 flex-1">
        <span className="flex items-center justify-between gap-2">
          {o.texto}
          {o.a === "/finanzas/cobrar" && vencidas > 0 && <span className="rounded bg-red-50 px-1.5 text-xs font-medium text-error">{vencidas} vencida{vencidas === 1 ? "" : "s"}</span>}
        </span>
        {o.desc && <span className="block text-xs font-normal text-suave">{o.desc}</span>}
      </span>
    </Enlace>
  );
}

/** Teléfono y tableta: los grupos se muestran con sus opciones debajo, con sangría. */
function OpcionesMovil({ m, opcion, vencidas }) {
  return m.opciones.map((o) => o.hijos ? (
    <div key={o.texto} className="mt-1">
      <div className="flex items-center gap-2 px-3 pb-0.5 pt-1.5 text-xs font-medium uppercase tracking-wide text-suave"><Icono nombre={o.icono ?? "lista"} className="size-3.5" />{o.texto}</div>
      <div className="ml-4 border-l border-borde pl-1">{o.hijos.map((h) => <Hoja key={h.a} o={h} opcion={opcion} vencidas={vencidas} />)}</div>
    </div>
  ) : <Hoja key={o.a} o={o} opcion={opcion} vencidas={vencidas} conIcono />);
}
