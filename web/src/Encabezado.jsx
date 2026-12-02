import { db, MODO_DEMO } from "./lib/conexion";
import { useSesion } from "./lib/sesion";
import { Enlace, useRuta } from "./lib/ruta";
import Icono from "./lib/Icono";

export default function Encabezado() {
  const { perfil, empresa, plataforma, puede } = useSesion();
  const { camino } = useRuta();
  const menu = plataforma ? [{ a: "/", texto: "Empresas", activo: true }] : [
    { a: "/inventario", texto: "Inventario", activo: camino === "/" || camino.startsWith("/inventario") },
    { a: "/conduces", texto: "Conduces", activo: camino.startsWith("/conduces") || camino.startsWith("/facturas") },
    { a: "/clientes", texto: "Clientes", activo: camino === "/clientes" },
    puede("entradas", "costos") && { a: "/compras", texto: "Compras", activo: camino.startsWith("/compras") },
    puede("editar_piezas") && { a: "/catalogo", texto: "Marcas y modelos", activo: camino === "/catalogo" },
    perfil?.es_admin && { a: "/configuracion", texto: "Configuración", activo: camino.startsWith("/configuracion") },
  ].filter(Boolean);

  return (
    <header className="sticky top-0 z-20 bg-zinc-900 text-white">
      {MODO_DEMO && (
        <div className="bg-zinc-700 px-4 py-1 text-center text-xs text-zinc-200">
          Vista previa con datos de ejemplo · los cambios se borran al recargar la página
        </div>
      )}
      <div className="mx-auto flex h-14 max-w-7xl items-center gap-6 px-4 sm:px-6">
        <Enlace a="/inventario" className="flex items-center gap-2.5">
          {empresa?.logo_path
            ? <img src={empresa.logo_path} alt="" className="h-8 w-auto rounded bg-white p-0.5" />
            : <span className="grid size-8 place-items-center rounded bg-white/10"><Icono nombre="caja" /></span>}
          <span className="max-w-48 truncate font-semibold">{plataforma ? "AlmacenSmart" : empresa?.nombre}</span>
        </Enlace>
        <nav className="flex h-full items-stretch gap-1 text-sm">
          {menu.map((m) => (
            <Enlace key={m.a} a={m.a} aria-current={m.activo ? "page" : undefined}
              className={`flex items-center border-b-2 px-3 transition-colors ${m.activo ? "border-white text-white" : "border-transparent text-zinc-400 hover:text-white"}`}>
              {m.texto}
            </Enlace>
          ))}
        </nav>
        <div className="ml-auto flex items-center gap-3 text-sm">
          <span className="hidden items-center gap-2 text-zinc-300 sm:flex">
            <Icono nombre="usuario" />{plataforma ? "Superusuario" : perfil.nombre}
          </span>
          <button className="btn-fantasma text-zinc-300 hover:bg-white/10 hover:text-white" onClick={() => db.auth.signOut()}>
            <Icono nombre="salir" /><span className="hidden sm:inline">Salir</span>
          </button>
        </div>
      </div>
    </header>
  );
}
