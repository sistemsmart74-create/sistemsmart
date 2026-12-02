// Catálogo de permisos (el mismo que el check de usuarios.permisos y la Edge Function "usuarios").
// Un permiso nuevo = valor en el check (migración) + aquí + en la función.
export const PERMISOS = [
  { clave: "conduces", grupo: "Ventas", nombre: "Crear y anular conduces", desc: "Retiene las piezas para un cliente." },
  { clave: "facturar", grupo: "Ventas", nombre: "Facturar", desc: "Convierte el conduce en factura; las piezas salen del inventario." },
  { clave: "clientes", grupo: "Ventas", nombre: "Crear y editar clientes", desc: "Cartera de clientes." },
  { clave: "descuentos", grupo: "Ventas", nombre: "Poner descuentos a clientes", desc: "El % que se aplica en sus conduces." },
  { clave: "anular_facturas", grupo: "Ventas", nombre: "Anular facturas", desc: "Las piezas vuelven al inventario." },
  { clave: "preparar", grupo: "Almacén", nombre: "Marcar conduces como buscados", desc: "Confirma que las piezas se encontraron." },
  { clave: "entradas", grupo: "Almacén", nombre: "Órdenes de compra y proveedores", desc: "Arma las órdenes (sin ver costos si no tiene ese permiso)." },
  { clave: "editar_ubicacion", grupo: "Almacén", nombre: "Cambiar la ubicación", desc: "Dónde está guardada cada pieza." },
  { clave: "ajustar_inventario", grupo: "Almacén", nombre: "Ajustar el inventario", desc: "Corregir cantidades por conteo, con motivo." },
  { clave: "editar_piezas", grupo: "Inventario", nombre: "Crear y editar piezas", desc: "Datos de la pieza, marcas, modelos e importar Excel." },
  { clave: "editar_precios", grupo: "Inventario", nombre: "Cambiar precios a mano", desc: "Precio de venta sin pasar por costo y margen." },
  { clave: "costos", grupo: "Inventario", nombre: "Ver y poner costo y margen", desc: "También enviar órdenes de compra al inventario." },
];

/** Plantillas: marcan varios permisos de una vez (después se puede ajustar uno por uno). */
export const PLANTILLAS = [
  { nombre: "Ventas", permisos: ["conduces", "facturar", "clientes"] },
  { nombre: "Almacén", permisos: ["preparar", "entradas", "editar_ubicacion"] },
  { nombre: "Ventas y almacén", permisos: ["conduces", "facturar", "clientes", "preparar", "entradas", "editar_ubicacion"] },
  { nombre: "Solo consulta", permisos: [] },
];

export const resumenPermisos = (u) =>
  u.es_admin ? "Administrador: todos los permisos"
    : !u.permisos?.length ? "Solo consulta"
    : PLANTILLAS.find((p) => p.permisos.length === u.permisos.length && p.permisos.every((x) => u.permisos.includes(x)))?.nombre
      ?? `${u.permisos.length} permisos`;
