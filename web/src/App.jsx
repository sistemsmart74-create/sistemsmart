import { useSesion } from "./lib/sesion";
import { useRuta } from "./lib/ruta";
import { Cargando, Vacio } from "./lib/ui";
import Login from "./Login";
import Encabezado from "./Encabezado";
import Dashboard from "./Dashboard";
import Buscador from "./inventario/Buscador";
import Ficha from "./inventario/Ficha";
import Catalogo from "./inventario/Catalogo";
import { AgregarPieza, Exportar, ImportarPagina } from "./inventario/PaginasInventario";
import { Ajuste, Ajustes, Movimientos, NuevoAjuste } from "./inventario/Ajustes";
import Plataforma from "./Plataforma";
import Ordenes from "./compras/Ordenes";
import Orden from "./compras/Orden";
import { Cotizacion, Cotizaciones } from "./compras/Cotizacion";
import Proveedores from "./compras/Proveedores";
import { Backorder, Backorders } from "./compras/Backorders";
import Clientes from "./clientes/Clientes";
import Cliente from "./clientes/Cliente";
import CotejoClientes from "./clientes/CotejoClientes";
import { Devolucion, Devoluciones, NuevaDevolucion } from "./ventas/Devoluciones";
import { NotaCredito, NotasCredito, NuevaNotaCredito, ReporteNotasCredito } from "./ventas/NotasCredito";
import { NuevaProforma, Proforma, Proformas } from "./ventas/Proformas";
import { NuevoPedido, Pedido, Pedidos } from "./ventas/Pedidos";
import { NuevoAbastecimiento, Transferencia, Transferencias } from "./inventario/Transferencias";
import { AjustesPrecio, Margenes } from "./inventario/Margenes";
import { Comisiones, Vendedores } from "./ventas/Vendedores";
import { Comprobantes, Reporte606, ReporteDgii, Secuencias } from "./finanzas/Fiscal";
import { CierresCaja, CuadreCaja } from "./finanzas/CierreCaja";
import { EcfEnvios, EcfPreparacion, EcfRecibidos } from "./finanzas/Ecf";
import Conduces from "./conduces/Conduces";
import NuevoConduce from "./conduces/NuevoConduce";
import Conduce from "./conduces/Conduce";
import Factura from "./conduces/Factura";
import Configuracion from "./Configuracion";
import { Reportes, Resumen } from "./finanzas/Resumen";
import { Facturar, Facturas } from "./finanzas/Facturacion";
import { Cobros, CuentasCobrar, EstadoCuenta, NuevoCobro, Recibo } from "./finanzas/Cobros";
import { Cuenta, Cuentas, Gastos, NuevoGasto } from "./finanzas/Gastos";
import { CuentasPorPagar } from "./finanzas/CuentasPorPagar";
import { PagoProveedor } from "./finanzas/PagoProveedor";
import { CajaChica } from "./finanzas/CajaChica";
import { Conciliacion } from "./finanzas/Conciliacion";
import { Apertura, Balanza, BalanceGeneral, CatalogoCuentas, Cierre, Diario, EstadoResultados, Mayor, NuevoAsiento } from "./contabilidad/Contabilidad";

// Rutas: [patrón, página]. Cada opción del menú (lib/menu.js) es una de estas páginas.
// Los permisos los revisa cada página (y otra vez la base en cada rpc).
const RUTAS = [
  [/^\/$/, () => <Dashboard />],
  [/^\/dashboard$/, () => <Dashboard />],
  [/^\/inventario$/, () => <Buscador />],
  [/^\/inventario\/pieza\/(\d+)$/, (m) => <Ficha id={Number(m[1])} />],
  [/^\/inventario\/nueva$/, () => <AgregarPieza />],
  [/^\/inventario\/importar$/, () => <ImportarPagina />],
  [/^\/inventario\/exportar$/, () => <Exportar />],
  [/^\/inventario\/ajustes$/, () => <Ajustes />],
  [/^\/inventario\/ajustes\/nuevo$/, () => <NuevoAjuste />],
  [/^\/inventario\/ajustes\/(\d+)$/, (m) => <Ajuste key={m[1]} id={Number(m[1])} />],
  [/^\/inventario\/movimientos$/, () => <Movimientos />],
  [/^\/inventario\/margenes$/, (m, puede) => (puede("costos") ? <Margenes /> : <SinPermiso />)],
  [/^\/inventario\/margenes\/ajustes$/, (m, puede) => (puede("costos") ? <AjustesPrecio /> : <SinPermiso />)],
  [/^\/ventas\/vendedores$/, () => <Vendedores />],
  [/^\/ventas\/comisiones$/, () => <Comisiones />],
  [/^\/inventario\/transferencias$/, () => <Transferencias key="venta" tipo="venta" />],
  [/^\/inventario\/abastecimiento$/, () => <Transferencias key="abastecimiento" tipo="abastecimiento" />],
  [/^\/inventario\/abastecimiento\/nueva$/, () => <NuevoAbastecimiento />],
  [/^\/inventario\/transferencias\/(\d+)$/, (m) => <Transferencia key={m[1]} id={Number(m[1])} />],
  [/^\/(inventario\/)?catalogo$/, (m, puede) => (puede("editar_piezas") ? <Catalogo /> : <SinPermiso />)],
  [/^\/compras$/, (m, puede) => (puede("entradas", "costos") ? <Ordenes /> : <SinPermiso />)],
  [/^\/compras\/cotizar$/, (m, puede) => (puede("entradas", "costos") ? <Cotizacion key="abierta" /> : <SinPermiso />)],
  [/^\/compras\/cotizaciones$/, (m, puede) => (puede("entradas", "costos") ? <Cotizaciones /> : <SinPermiso />)],
  [/^\/compras\/cotizaciones\/(\d+)$/, (m, puede) => (puede("entradas", "costos") ? <Cotizacion key={m[1]} id={Number(m[1])} /> : <SinPermiso />)],
  [/^\/compras\/backorders$/, (m, puede) => (puede("entradas", "costos") ? <Backorders /> : <SinPermiso />)],
  [/^\/compras\/backorders\/(\d+)$/, (m, puede) => (puede("entradas", "costos") ? <Backorder key={m[1]} id={Number(m[1])} /> : <SinPermiso />)],
  [/^\/compras\/proveedores$/, (m, puede) => (puede("entradas", "costos") ? <Proveedores /> : <SinPermiso />)],
  [/^\/compras\/(\d+|nueva)$/, (m, puede) => (puede("entradas", "costos") ? <Orden key={m[1]} id={m[1] === "nueva" ? null : Number(m[1])} /> : <SinPermiso />)],
  [/^\/clientes$/, () => <Clientes />],
  [/^\/clientes\/cotejo$/, () => <CotejoClientes />],
  [/^\/clientes\/(\d+)$/, (m) => <Cliente key={m[1]} id={Number(m[1])} />],
  [/^\/conduces$/, () => <Conduces />],
  [/^\/conduces\/nuevo$/, () => <NuevoConduce />],
  [/^\/conduces\/(\d+)$/, (m) => <Conduce key={m[1]} id={Number(m[1])} />],
  [/^\/conduces\/(\d+)\/editar$/, (m) => <NuevoConduce key={`e${m[1]}`} editar={Number(m[1])} />],
  [/^\/ventas\/devoluciones$/, () => <Devoluciones />],
  [/^\/ventas\/devoluciones\/nueva$/, () => <NuevaDevolucion />],
  [/^\/ventas\/devoluciones\/(\d+)$/, (m) => <Devolucion key={m[1]} id={Number(m[1])} />],
  [/^\/ventas\/notas-credito$/, () => <NotasCredito />],
  [/^\/ventas\/notas-credito\/nueva$/, () => <NuevaNotaCredito />],
  [/^\/ventas\/notas-credito\/reporte$/, () => <ReporteNotasCredito />],
  [/^\/ventas\/notas-credito\/(\d+)$/, (m) => <NotaCredito key={m[1]} id={Number(m[1])} />],
  [/^\/ventas\/pedidos$/, () => <Pedidos />],
  [/^\/ventas\/pedidos\/nuevo$/, () => <NuevoPedido />],
  [/^\/ventas\/pedidos\/(\d+)$/, (m) => <Pedido key={m[1]} id={Number(m[1])} />],
  [/^\/ventas\/pedidos\/(\d+)\/editar$/, (m) => <NuevoPedido key={`e${m[1]}`} editar={Number(m[1])} />],
  [/^\/ventas\/proformas$/, () => <Proformas />],
  [/^\/ventas\/proformas\/nueva$/, () => <NuevaProforma />],
  [/^\/ventas\/proformas\/(\d+)$/, (m) => <Proforma key={m[1]} id={Number(m[1])} />],
  [/^\/ventas\/proformas\/(\d+)\/editar$/, (m) => <NuevaProforma key={`e${m[1]}`} editar={Number(m[1])} />],
  [/^\/facturas\/(\d+)$/, (m) => <Factura key={m[1]} id={Number(m[1])} />],
  [/^\/finanzas$/, () => <Resumen />],
  [/^\/finanzas\/facturar$/, () => <Facturar />],
  [/^\/finanzas\/facturas$/, () => <Facturas />],
  [/^\/finanzas\/caja-diaria$/, () => <CuadreCaja />],
  [/^\/finanzas\/cierres-caja$/, () => <CierresCaja />],
  [/^\/finanzas\/cobrar$/, () => <CuentasCobrar />],
  [/^\/finanzas\/clientes\/(\d+)$/, (m) => <EstadoCuenta key={m[1]} id={Number(m[1])} />],
  [/^\/finanzas\/cobros$/, () => <Cobros />],
  [/^\/finanzas\/cobros\/nuevo$/, () => <NuevoCobro />],
  [/^\/finanzas\/cobros\/(\d+)$/, (m) => <Recibo key={m[1]} id={Number(m[1])} />],
  [/^\/finanzas\/gastos$/, () => <Gastos />],
  [/^\/finanzas\/gastos\/nuevo$/, () => <NuevoGasto />],
  [/^\/finanzas\/cuentas$/, () => <Cuentas />],
  [/^\/finanzas\/cuentas\/(\d+)$/, (m) => <Cuenta key={m[1]} id={Number(m[1])} />],
  [/^\/finanzas\/cuentas-por-pagar$/, () => <CuentasPorPagar />],
  [/^\/finanzas\/pagos-proveedores\/nuevo$/, () => <PagoProveedor />],
  [/^\/finanzas\/caja-chica$/, () => <CajaChica />],
  [/^\/finanzas\/conciliacion$/, () => <Conciliacion />],
  [/^\/finanzas\/reportes$/, () => <Reportes />],
  ...[
    [/^\/contabilidad(\/diario)?$/, () => <Diario />],
    [/^\/contabilidad\/diario\/nuevo$/, () => <NuevoAsiento />],
    [/^\/contabilidad\/mayor$/, () => <Mayor />],
    [/^\/contabilidad\/balanza$/, () => <Balanza />],
    [/^\/contabilidad\/resultados$/, () => <EstadoResultados />],
    [/^\/contabilidad\/balance$/, () => <BalanceGeneral />],
    [/^\/contabilidad\/catalogo$/, () => <CatalogoCuentas />],
    [/^\/contabilidad\/apertura$/, () => <Apertura />],
    [/^\/contabilidad\/cierre$/, () => <Cierre />],
  ].map(([re, pag]) => [re, (m, puede) => (puede("contabilidad") ? pag(m) : <SinPermiso />)]),
  [/^\/finanzas\/fiscal\/secuencias$/, (m, puede) => (puede("fiscal", "finanzas") ? <Secuencias /> : <SinPermiso />)],
  [/^\/finanzas\/fiscal\/comprobantes$/, (m, puede) => (puede("fiscal", "finanzas") ? <Comprobantes /> : <SinPermiso />)],
  [/^\/finanzas\/fiscal\/ecf$/, (m, puede) => (puede("fiscal", "finanzas") ? <EcfPreparacion /> : <SinPermiso />)],
  [/^\/finanzas\/fiscal\/ecf\/envios$/, (m, puede) => (puede("fiscal", "finanzas", "facturar") ? <EcfEnvios /> : <SinPermiso />)],
  [/^\/finanzas\/fiscal\/ecf\/recibidos$/, (m, puede) => (puede("fiscal", "finanzas") ? <EcfRecibidos /> : <SinPermiso />)],
  [/^\/finanzas\/fiscal\/606$/, (m, puede) => (puede("fiscal", "finanzas") ? <Reporte606 /> : <SinPermiso />)],
  [/^\/finanzas\/fiscal\/(607|608)$/, (m, puede) => (puede("fiscal", "finanzas") ? <ReporteDgii key={m[1]} formato={m[1]} /> : <SinPermiso />)],
  [/^\/configuracion(\/conduce|\/etiqueta|\/usuarios|\/almacenes)?$/, () => <Configuracion />],
];

const SinPermiso = () => <Vacio titulo="No tiene permiso para esta página">Pida el permiso al administrador.</Vacio>;

export default function App() {
  const { cargando, perfil, plataforma, puede } = useSesion();
  const { camino } = useRuta();

  if (cargando) return <div className="mx-auto max-w-6xl px-4"><Cargando texto="Preparando el sistema…" /></div>;

  // Permitir acceso si hay perfil/plataforma O si hay un token en localStorage (aún cargando perfil)
  const tieneToken = localStorage.getItem('supabase.auth.token') !== null;
  if (!perfil && !plataforma && !tieneToken) return <Login />;

  let pagina = <Vacio titulo="Esta página no existe">Use el menú de arriba.</Vacio>;
  if (plataforma) pagina = <Plataforma />;
  else {
    for (const [re, hacer] of RUTAS) {
      const m = camino.match(re);
      if (m) { pagina = hacer(m, puede); break; }
    }
  }

  return (
    <div className="min-h-dvh">
      <div className="no-imprimir"><Encabezado /></div>
      <main className={`mx-auto ${camino === "/inventario" ? "max-w-none" : "max-w-7xl"} px-4 py-6 sm:px-6 print:max-w-none print:p-0`}>{pagina}</main>
    </div>
  );
}
