import { useSesion } from "./lib/sesion";
import { useRuta } from "./lib/ruta";
import { Cargando, Vacio } from "./lib/ui";
import Login from "./Login";
import Encabezado from "./Encabezado";
import Buscador from "./inventario/Buscador";
import Ficha from "./inventario/Ficha";
import Catalogo from "./inventario/Catalogo";
import Plataforma from "./Plataforma";
import Ordenes from "./compras/Ordenes";
import Orden from "./compras/Orden";
import Clientes from "./clientes/Clientes";
import Conduces from "./conduces/Conduces";
import NuevoConduce from "./conduces/NuevoConduce";
import Conduce from "./conduces/Conduce";
import Factura from "./conduces/Factura";
import Configuracion from "./Configuracion";

export default function App() {
  const { cargando, perfil, plataforma, puede } = useSesion();
  const { camino } = useRuta();

  if (cargando) return <div className="mx-auto max-w-6xl px-4"><Cargando texto="Preparando el sistema…" /></div>;
  if (!perfil && !plataforma) return <Login />;

  let pagina;
  const ficha = camino.match(/^\/inventario\/pieza\/(\d+)$/);
  const orden = camino.match(/^\/compras\/(\d+|nueva)$/);
  const compras = puede("entradas", "costos");
  const conduce = camino.match(/^\/conduces\/(\d+)$/);
  const factura = camino.match(/^\/facturas\/(\d+)$/);
  if (plataforma) pagina = <Plataforma />;
  else if (ficha) pagina = <Ficha id={Number(ficha[1])} />;
  else if (camino === "/catalogo" && puede("editar_piezas")) pagina = <Catalogo />;
  else if (camino === "/compras" && compras) pagina = <Ordenes />;
  else if (orden && compras) pagina = <Orden key={orden[1]} id={orden[1] === "nueva" ? null : Number(orden[1])} />;
  else if (camino === "/clientes") pagina = <Clientes />;
  else if (camino.startsWith("/configuracion")) pagina = <Configuracion />;
  else if (camino === "/conduces") pagina = <Conduces />;
  else if (camino === "/conduces/nuevo") pagina = <NuevoConduce />;
  else if (conduce) pagina = <Conduce key={conduce[1]} id={Number(conduce[1])} />;
  else if (factura) pagina = <Factura key={factura[1]} id={Number(factura[1])} />;
  else if (camino === "/" || camino === "/inventario") pagina = <Buscador />;
  else pagina = <Vacio titulo="Esta página no existe">Use el menú de arriba.</Vacio>;

  return (
    <div className="min-h-dvh">
      <div className="no-imprimir"><Encabezado /></div>
      <main className="mx-auto max-w-7xl px-4 py-6 sm:px-6 print:max-w-none print:p-0">{pagina}</main>
    </div>
  );
}
