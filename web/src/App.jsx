import { useSesion } from "./lib/sesion";
import { useRuta } from "./lib/ruta";
import { Cargando, Vacio } from "./lib/ui";
import Login from "./Login";
import Encabezado from "./Encabezado";
import Buscador from "./inventario/Buscador";
import Ficha from "./inventario/Ficha";
import Catalogo from "./inventario/Catalogo";
import Plataforma from "./Plataforma";

export default function App() {
  const { cargando, perfil, plataforma, puede } = useSesion();
  const { camino } = useRuta();

  if (cargando) return <div className="mx-auto max-w-6xl px-4"><Cargando texto="Preparando el sistema…" /></div>;
  if (!perfil && !plataforma) return <Login />;

  let pagina;
  const ficha = camino.match(/^\/inventario\/pieza\/(\d+)$/);
  if (plataforma) pagina = <Plataforma />;
  else if (ficha) pagina = <Ficha id={Number(ficha[1])} />;
  else if (camino === "/catalogo" && puede("editar_piezas")) pagina = <Catalogo />;
  else if (camino === "/" || camino === "/inventario") pagina = <Buscador />;
  else pagina = <Vacio titulo="Esta página no existe">Use el menú de arriba.</Vacio>;

  return (
    <div className="min-h-dvh">
      <Encabezado />
      <main className="mx-auto max-w-7xl px-4 py-6 sm:px-6">{pagina}</main>
    </div>
  );
}
