import { useEffect, useState } from "react";
import { db, q } from "./lib/conexion";
import { useSesion } from "./lib/sesion";
import { Enlace } from "./lib/ruta";
import { rd, pct, hoyRD, sumarDias } from "./lib/formato";
import { Cargando, MensajeError, Metrica, Titulo, Vacio } from "./lib/ui";
import Icono from "./lib/Icono";
import { AvisoMargenes } from "./inventario/Margenes";

function Dashboard() {
  const { puede, perfil, articulo } = useSesion();
  const [metricas, setMetricas] = useState(null);
  const [topProductos, setTopProductos] = useState(null);
  const [ventasPorDia, setVentasPorDia] = useState(null);
  const [topClientes, setTopClientes] = useState(null);
  const [error, setError] = useState("");

  // No renderizar hasta que perfil esté disponible
  if (!perfil) return <Cargando />;

  useEffect(() => {
   const hoy = hoyRD();
    const [a, m] = hoy.split("-").map(Number);
    const primero = `${a}-${String(m).padStart(2, "0")}-01`;

    // Cargar métricas del mes
    q(db.rpc("finanzas_resumen", { p_desde: primero, p_hasta: hoy }))
      .then(setMetricas)
      .catch((e) => setError(e.message));

    // Cargar top productos
    q(db.from("vista_conduces_lineas").select("pieza_referencia, pieza_nombre, cantidad").order("cantidad", { ascending: false }).limit(5))
      .then((datos) => {
        const agrupado = {};
        datos.forEach((d) => {
          const key = d.pieza_referencia;
          agrupado[key] = (agrupado[key] || 0) + Number(d.cantidad);
        });
        setTopProductos(Object.entries(agrupado).map(([nombre, cantidad]) => ({ nombre, cantidad: Number(cantidad) })));
      })
      .catch(() => setTopProductos([]));

    // Cargar top clientes
    q(db.from("vista_facturas").select("cliente_nombre, total").eq("empresa_id", perfil?.empresa_id).order("total", { ascending: false }).limit(5))
      .then((datos) => {
        const agrupado = {};
        datos.forEach((d) => {
          agrupado[d.cliente_nombre] = (agrupado[d.cliente_nombre] || 0) + Number(d.total);
        });
        setTopClientes(Object.entries(agrupado).map(([nombre, total]) => ({ nombre, total: Number(total) })));
      })
      .catch(() => setTopClientes([]));

    // Cargar ventas por día (últimos 7 días)
    q(db.from("vista_conduces").select("fecha, total").order("fecha", { ascending: true }).limit(1000))
      .then((datos) => {
        const agrupado = {};
        datos.forEach((d) => {
          const fecha = d.fecha;
          agrupado[fecha] = (agrupado[fecha] || 0) + Number(d.total);
        });
        const ultimos7 = Object.entries(agrupado)
          .slice(-7)
          .map(([fecha, total]) => ({ fecha, total: Number(total) }));
        setVentasPorDia(ultimos7);
      })
      .catch(() => setVentasPorDia([]));
  }, [perfil?.empresa_id]);


  return (
    <>
      <div className="relative mb-8 overflow-hidden rounded-lg bg-gradient-to-r from-blue-600 to-blue-700 px-6 py-12 text-white">
        <div className="relative z-10">
          <h1 className="text-4xl font-bold">¡Bienvenido, {perfil?.nombre}!</h1>
          <p className="mt-2 text-blue-100">Control integral de inventario, finanzas y operaciones</p>
        </div>
        <div className="absolute -right-20 top-0 opacity-10">
          <Icono name="caja" size={200} />
        </div>
      </div>

      <MensajeError>{error}</MensajeError>
      <AvisoMargenes />

      {!metricas ? (
        <Cargando />
      ) : (
        <>
          {/* Métricas principales */}
          <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-4">
            <MetricaTarjeta
              titulo="Ventas del Mes"
              valor={rd(metricas.ventas)}
              icono="dinero"
              color="blue"
              detalle={`${metricas.facturas} factura${metricas.facturas === 1 ? "" : "s"}`}
            />
            <MetricaTarjeta
              titulo="Cobrado"
              valor={rd(metricas.cobrado)}
              icono="cheque"
              color="green"
              detalle={metricas.ventas > 0 ? `${pct((metricas.cobrado / metricas.ventas) * 100)} del mes` : "Sin ventas este mes"}
            />
            <MetricaTarjeta
              titulo="Por Cobrar"
              valor={rd(metricas.por_cobrar)}
              icono="usuario"
              color="orange"
              detalle={`Vencido: ${rd(metricas.vencido)}`}
            />
            <MetricaTarjeta
              titulo="Gastos"
              valor={rd(metricas.gastos)}
              icono="recibo"
              color="red"
              detalle={`Utilidad: ${rd(metricas.utilidad_bruta || metricas.cobrado - metricas.gastos)}`}
            />
          </div>

          {/* Gráficos */}
          <div className="mt-8 grid gap-6 lg:grid-cols-2">
            {/* Top productos */}
            {topProductos && topProductos.length > 0 && (
              <div className="tarjeta overflow-hidden p-6">
                <h2 className="mb-6 text-lg font-semibold">Top 5 {articulo.plural}</h2>
                <div className="space-y-4">
                  {topProductos.map((item, idx) => {
                    const maxCantidad = Math.max(...topProductos.map(p => p.cantidad));
                    const pct = (item.cantidad / maxCantidad) * 100;
                    return (
                      <div key={idx}>
                        <div className="mb-2 flex items-center justify-between text-sm">
                          <span className="font-medium">{item.nombre}</span>
                          <span className="text-suave">{item.cantidad} un.</span>
                        </div>
                        <div className="h-2 overflow-hidden rounded-full bg-gris">
                          <div className="h-full bg-purple-500" style={{ width: `${pct}%` }} />
                        </div>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}

            {/* Top clientes */}
            {topClientes && topClientes.length > 0 && (
              <div className="tarjeta overflow-hidden p-6">
                <h2 className="mb-4 text-lg font-semibold">Top 5 Clientes</h2>
                <div className="space-y-3">
                  {topClientes.map((cliente, idx) => (
                    <div key={idx} className="flex items-center justify-between border-b border-borde pb-3 last:border-0">
                      <span className="text-sm font-medium text-suave">{cliente.nombre}</span>
                      <span className="font-semibold">{rd(cliente.total)}</span>
                    </div>
                  ))}
                </div>
              </div>
            )}

            {/* Ventas por día (gráfico de barras simple) */}
            {ventasPorDia && ventasPorDia.length > 0 && (
              <div className="tarjeta overflow-hidden p-6">
                <h2 className="mb-6 text-lg font-semibold">Ventas (últimos 7 días)</h2>
                <div className="space-y-3">
                  {ventasPorDia.map((item, idx) => {
                    const maxVenta = Math.max(...ventasPorDia.map(v => v.total));
                    const altura = maxVenta > 0 ? (item.total / maxVenta) * 100 : 0;
                    return (
                      <div key={idx}>
                        <div className="mb-2 flex items-end justify-between text-sm">
                          <span className="text-suave">{item.fecha}</span>
                          <span className="font-semibold">{rd(item.total)}</span>
                        </div>
                        <div className="flex h-6 items-end gap-1 rounded-sm bg-gris p-1">
                          <div className="flex-1 rounded-sm bg-blue-500" style={{ height: `${Math.max(altura, 10)}%` }} />
                        </div>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}

            {/* Distribución (simple) */}
            {topClientes && topClientes.length > 0 && (
              <div className="tarjeta overflow-hidden p-6">
                <h2 className="mb-6 text-lg font-semibold">Distribución de Ventas</h2>
                <div className="space-y-3">
                  {topClientes.map((item, idx) => {
                    const total = topClientes.reduce((sum, c) => sum + c.total, 0);
                    const pct = (item.total / total) * 100;
                    const colores = ["bg-blue-500", "bg-purple-500", "bg-pink-500", "bg-orange-500", "bg-yellow-500"];
                    return (
                      <div key={idx}>
                        <div className="mb-2 flex items-center justify-between text-sm">
                          <span className="font-medium">{item.nombre}</span>
                          <span className="text-suave">{pct.toFixed(1)}%</span>
                        </div>
                        <div className="h-3 overflow-hidden rounded-full bg-gris">
                          <div className={`h-full ${colores[idx % colores.length]}`} style={{ width: `${pct}%` }} />
                        </div>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}
          </div>

          {/* Acciones rápidas */}
          <div className="mt-8">
            <h2 className="mb-4 text-lg font-semibold">Accesos rápidos</h2>
            <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
              {puede("conduces") && (
                <Enlace a="/conduces/nuevo" className="tarjeta flex flex-col items-center justify-center gap-3 p-6 hover:bg-blue-50">
                  <Icono name="lista" size={32} />
                  <span className="text-center text-sm font-medium">Nuevo Conduce</span>
                </Enlace>
              )}
              {puede("facturar") && (
                <Enlace a="/finanzas/facturar" className="tarjeta flex flex-col items-center justify-center gap-3 p-6 hover:bg-green-50">
                  <Icono name="recibo" size={32} />
                  <span className="text-center text-sm font-medium">Facturar</span>
                </Enlace>
              )}
              {puede("cobros", "finanzas") && (
                <Enlace a="/finanzas/cobrar" className="tarjeta flex flex-col items-center justify-center gap-3 p-6 hover:bg-orange-50">
                  <Icono name="dinero" size={32} />
                  <span className="text-center text-sm font-medium">Cuentas por Cobrar</span>
                </Enlace>
              )}
              <Enlace a="/inventario" className="tarjeta flex flex-col items-center justify-center gap-3 p-6 hover:bg-purple-50">
                <Icono name="caja" size={32} />
                <span className="text-center text-sm font-medium">Inventario</span>
              </Enlace>
            </div>
          </div>
        </>
      )}
    </>
  );
}

function MetricaTarjeta({ titulo, valor, icono, color, detalle }) {
  const colorClases = {
    blue: "bg-blue-50 text-blue-700 border-blue-200",
    green: "bg-green-50 text-green-700 border-green-200",
    orange: "bg-orange-50 text-orange-700 border-orange-200",
    red: "bg-red-50 text-red-700 border-red-200",
  };

  return (
    <div className={`tarjeta border-l-4 p-6 ${colorClases[color]}`}>
      <div className="flex items-start justify-between">
        <div className="flex-1">
          <p className="text-sm font-medium opacity-75">{titulo}</p>
          <p className="mt-2 text-3xl font-bold">{valor}</p>
          {detalle && <p className="mt-1 text-xs opacity-75">{detalle}</p>}
        </div>
        <Icono name={icono} size={32} className="opacity-30" />
      </div>
    </div>
  );
}

export default Dashboard;
