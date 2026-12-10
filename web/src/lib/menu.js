// Menú principal: un botón por módulo; su desplegable tiene opciones directas o GRUPOS que abren
// otro desplegable al lado (submenú), para no tener todo junto. Cada opción es su propia página.
// Cada opción se muestra solo a quien tiene el permiso; la base vuelve a revisarlo en cada rpc.
// Una opción nueva = una línea aquí + su ruta en App.jsx.
//   opción directa: { a, texto, desc? }
//   grupo:          { texto, icono, hijos: [opción directa, …] }

/** Módulos con sus opciones. */
export function modulos({ puede, perfil, articulo, opciones = {} }) {
  const art = articulo.singular.toLowerCase();
  const arts = articulo.plural.toLowerCase();
  const admin = !!perfil?.es_admin;
  return [
    {
      clave: "inventario", texto: "Inventario", prefijos: ["/inventario", "/catalogo"],
      opciones: [
        { texto: articulo.plural, icono: "caja", hijos: [
          { a: "/inventario", texto: `Buscar ${arts}`, desc: "Existencia, ubicación y precio" },
          puede("editar_piezas") && { a: "/inventario/nueva", texto: `Agregar ${art}` },
          puede("editar_piezas") && { a: "/inventario/importar", texto: "Importar desde Excel" },
          { a: "/inventario/exportar", texto: "Exportar a Excel" },
        ] },
        { texto: "Ajustes", icono: "cruce", hijos: [
          puede("ajustar_inventario") && { a: "/inventario/ajustes/nuevo", texto: "Nuevo ajuste", desc: "Cruce, salida directa, entrada o conteo" },
          { a: "/inventario/ajustes", texto: "Ajustes registrados" },
          { a: "/inventario/movimientos", texto: "Movimientos (kardex)" },
        ] },
        (opciones.ordenes || puede("transferencias", "recibir_transferencias")) && { texto: "Transferencias", icono: "enviar", hijos: [
          { a: "/inventario/transferencias", texto: "De pedidos (TR)", desc: "Las pide el vendedor con el pedido; mismo número" },
          puede("transferencias", "recibir_transferencias") && { a: "/inventario/abastecimiento/nueva", texto: "Nueva de abastecimiento", desc: "El almacén surte a otro almacén" },
          { a: "/inventario/abastecimiento", texto: "De abastecimiento (TA)", desc: "Numeración propia: TA-00001…" },
        ] },
        puede("costos") && { texto: "Precios", icono: "dinero", hijos: [
          { a: "/inventario/margenes", texto: "Márgenes y precios", desc: "Por debajo de su margen y las que podrían bajar" },
          { a: "/inventario/margenes/ajustes", texto: "Ajustes de precio", desc: "Quién cambió precios, cuándo y por qué" },
        ] },
        puede("editar_piezas") && { a: "/inventario/catalogo", texto: "Marcas y modelos", icono: "catalogo" },
      ],
    },
    {
      clave: "ventas", texto: "Ventas",
      // La facturación vive en Ventas aunque sus direcciones sigan en /finanzas (no se rompen enlaces guardados).
      prefijos: ["/conduces", "/clientes", "/ventas", "/facturas", "/finanzas/facturar", "/finanzas/facturas", "/finanzas/caja-diaria", "/finanzas/cierres-caja"],
      opciones: [
        opciones.ordenes && { texto: "Pedidos", icono: "nota", hijos: [
          puede("conduces") && { a: "/ventas/pedidos/nuevo", texto: "Nuevo pedido", desc: "Cliente y piezas; si falta en el principal, pide transferencia" },
          { a: "/ventas/pedidos", texto: "Consultar pedidos", desc: "Esperando transferencia, listos para conduce" },
        ] },
        { texto: "Conduces", icono: "lista", hijos: [
          puede("conduces") && !opciones.ordenes && { a: "/conduces/nuevo", texto: "Nuevo conduce", desc: "Retiene las cantidades al crearlo" },
          { a: "/conduces", texto: "Consultar conduces", desc: "Por buscar, por facturar, facturados" },
        ] },
        { texto: "Facturación", icono: "recibo", hijos: [
          puede("facturar") && { a: "/finanzas/facturar", texto: "Facturar conduce", desc: "Busque el conduce y facture" },
          { a: "/finanzas/facturas", texto: "Consultar facturas" },
          puede("facturar", "cobros", "finanzas") && { a: "/finanzas/caja-diaria", texto: "Cuadre y cierre de caja", desc: "Contado, crédito y cada forma de pago del día" },
          puede("facturar", "cobros", "finanzas") && { a: "/finanzas/cierres-caja", texto: "Cierres de caja" },
        ] },
        opciones.proforma && { texto: "Proformas", icono: "nota", hijos: [
          puede("conduces") && { a: "/ventas/proformas/nueva", texto: "Nueva proforma", desc: "Cotización; no retiene" },
          { a: "/ventas/proformas", texto: "Consultar proformas", desc: "Abiertas, convertidas en conduce" },
        ] },
        { texto: "Clientes", icono: "usuario", hijos: [
          { a: "/clientes", texto: "Cartera de clientes", desc: "Incidencias, crédito y cierre" },
          { a: "/clientes/cotejo", texto: "Exportar y cotejar", desc: "Excel de la cartera; comparar con otro archivo o la DGII" },
        ] },
        { texto: "Vendedores", icono: "usuario", hijos: [
          { a: "/ventas/vendedores", texto: "Vendedores", desc: "Usuario de cada uno y % de comisión" },
          puede("finanzas") && { a: "/ventas/comisiones", texto: "Comisiones", desc: "Por vendedor: contado y cobros por días" },
        ] },
        { texto: "Devoluciones", icono: "devolucion", hijos: [
          puede("devoluciones") && { a: "/ventas/devoluciones/nueva", texto: "Registrar devolución", desc: "Desde el número de factura" },
          { a: "/ventas/devoluciones", texto: "Consultar devoluciones" },
        ] },
        { texto: "Notas de crédito", icono: "nota", hijos: [
          puede("devoluciones") && { a: "/ventas/notas-credito/nueva", texto: "Nueva nota de crédito", desc: "Desde una devolución" },
          { a: "/ventas/notas-credito", texto: "Consultar notas de crédito" },
          { a: "/ventas/notas-credito/reporte", texto: "Reporte mensual" },
        ] },
      ],
    },
    (puede("entradas", "costos")) && {
      clave: "compras", texto: "Compras", prefijos: ["/compras"],
      opciones: [
        { texto: "Órdenes de compra", icono: "caja", hijos: [
          { a: "/compras/nueva", texto: "Nueva orden de compra" },
          { a: "/compras", texto: "Consultar órdenes" },
        ] },
        { texto: "Cotizaciones", icono: "lista", hijos: [
          { a: "/compras/cotizar", texto: "Lista a cotizar", desc: "Las piezas que se van a pedir a los proveedores" },
          { a: "/compras/cotizaciones", texto: "Consultar cotizaciones" },
        ] },
        { a: "/compras/backorders", texto: "BackOrders", icono: "reloj", desc: "Lo que cada proveedor tiene pendiente de enviar" },
        { a: "/compras/proveedores", texto: "Proveedores", icono: "empresa" },
      ],
    },
    {
      clave: "finanzas", texto: "Finanzas", prefijos: ["/finanzas"],
      opciones: [
        puede("finanzas") && { a: "/finanzas", texto: "Resumen", icono: "grafico", desc: "Métricas y avisos del mes" },
        puede("cobros", "finanzas") && { texto: "Cuentas por cobrar", icono: "dinero", hijos: [
          { a: "/finanzas/cobrar", texto: "Cuentas por cobrar", desc: "Quién debe y facturas vencidas" },
          puede("cobros") && { a: "/finanzas/cobros/nuevo", texto: "Registrar cobro", desc: "Abono, pago o adelanto" },
          { a: "/finanzas/cobros", texto: "Recibos de cobro" },
        ] },
        puede("gastos", "finanzas") && { texto: "Gastos", icono: "recibo", hijos: [
          puede("gastos") && { a: "/finanzas/gastos/nuevo", texto: "Registrar gasto" },
          { a: "/finanzas/gastos", texto: "Consultar gastos" },
        ] },
        puede("entradas", "finanzas") && { texto: "Cuentas por pagar", icono: "dinero", hijos: [
          { a: "/finanzas/cuentas-por-pagar", texto: "Proveedores", desc: "Qué debemos y vencimientos" },
          puede("entradas") && { a: "/finanzas/pagos-proveedores/nuevo", texto: "Registrar pago", desc: "Pago a proveedor" },
          { a: "/finanzas/pagos-proveedores", texto: "Pagos registrados" },
        ] },
        puede("finanzas", "gastos") && { a: "/finanzas/caja-chica", texto: "Caja chica", icono: "billetera" },
        puede("finanzas") && { a: "/finanzas/conciliacion", texto: "Conciliación bancaria", icono: "banco" },
        opciones.comprobantes && opciones.comprobantes !== "ninguno" && puede("fiscal", "finanzas") && { texto: "Comprobantes fiscales", icono: "escudo", hijos: [
          { a: "/finanzas/fiscal/secuencias", texto: "Secuencias (NCF)", desc: "Autorizadas por la DGII; cuántos quedan" },
          { a: "/finanzas/fiscal/comprobantes", texto: "Comprobantes emitidos" },
          { a: "/finanzas/fiscal/606", texto: "Formato 606 · Compras y gastos", desc: "Archivo TXT para la DGII" },
          { a: "/finanzas/fiscal/607", texto: "Formato 607 · Ventas", desc: "Archivo TXT para la DGII" },
          { a: "/finanzas/fiscal/608", texto: "Formato 608 · Anulados" },
          opciones.comprobantes === "electronico" && { a: "/finanzas/fiscal/ecf", texto: "Facturación electrónica", desc: "Certificado, ambiente y lo que falta" },
          opciones.comprobantes === "electronico" && { a: "/finanzas/fiscal/ecf/envios", texto: "Envíos a la DGII", desc: "Estado de cada e-CF" },
          opciones.comprobantes === "electronico" && { a: "/finanzas/fiscal/ecf/recibidos", texto: "e-CF recibidos", desc: "De proveedores: aprobar o rechazar" },
        ] },
        puede("finanzas") && { a: "/finanzas/cuentas", texto: "Caja y bancos", icono: "banco" },
        puede("finanzas") && { a: "/finanzas/reportes", texto: "Reportes", icono: "grafico" },
      ],
    },
    puede("contabilidad") && {
      clave: "contabilidad", texto: "Contabilidad", prefijos: ["/contabilidad"],
      opciones: [
        { texto: "Libros", icono: "lista", hijos: [
          { a: "/contabilidad/diario", texto: "Libro diario", desc: "Asientos automáticos y manuales" },
          { a: "/contabilidad/diario/nuevo", texto: "Nuevo asiento", desc: "Asiento manual (cuadrado)" },
          { a: "/contabilidad/mayor", texto: "Libro mayor", desc: "Movimientos de una cuenta" },
        ] },
        { texto: "Estados financieros", icono: "grafico", hijos: [
          { a: "/contabilidad/balanza", texto: "Balanza de comprobación" },
          { a: "/contabilidad/resultados", texto: "Estado de resultados", desc: "Ingresos, costos y gastos del período" },
          { a: "/contabilidad/balance", texto: "Balance general", desc: "Activos, pasivos y patrimonio" },
        ] },
        { a: "/contabilidad/catalogo", texto: "Catálogo de cuentas", icono: "catalogo" },
        { texto: "Saldos y cierre", icono: "candado", hijos: [
          { a: "/contabilidad/apertura", texto: "Saldos iniciales y cuadre", desc: "Lo que dicen los módulos contra la contabilidad" },
          { a: "/contabilidad/cierre", texto: "Cierre de período" },
        ] },
      ],
    },
    admin && {
      clave: "configuracion", texto: "Configuración", prefijos: ["/configuracion"],
      opciones: [
        { a: "/configuracion", texto: "Datos de la empresa", icono: "empresa" },
        { texto: "Plantillas", icono: "imprimir", hijos: [
          { a: "/configuracion/conduce", texto: "Conduce impreso" },
          { a: "/configuracion/etiqueta", texto: "Etiqueta de la pieza" },
        ] },
        { a: "/configuracion/almacenes", texto: "Almacenes", icono: "caja" },
        { a: "/configuracion/usuarios", texto: "Usuarios y permisos", icono: "candado" },
      ],
    },
  ].filter(Boolean).map((m) => ({ ...m, opciones: limpiar(m.opciones) })).filter((m) => m.opciones.length);
}

// Quita lo que no aplica y los grupos que quedaron sin opciones.
function limpiar(opciones) {
  return opciones.filter(Boolean)
    .map((o) => (o.hijos ? { ...o, hijos: o.hijos.filter(Boolean) } : o))
    .filter((o) => !o.hijos || o.hijos.length);
}

/** Todas las opciones con dirección, con el grupo al que pertenecen. */
const hojas = (m) => m.opciones.flatMap((o) => (o.hijos ? o.hijos.map((h) => ({ ...h, grupo: o.texto })) : [o]));

/** La opción que corresponde a la dirección actual (la más larga que coincide). */
export function opcionActiva(mods, camino) {
  let mejor = null;
  for (const m of mods) for (const o of hojas(m)) {
    if ((camino === o.a || camino.startsWith(`${o.a}/`)) && (!mejor || o.a.length > mejor.a.length)) mejor = o;
  }
  return mejor;
}

export const moduloActivo = (mods, camino) =>
  mods.find((m) => m.prefijos.some((p) => camino === p || camino.startsWith(`${p}/`))) ?? (camino === "/" ? mods[0] : null);
