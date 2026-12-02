# Plan · AlmacenSmart (inventario, conduces y facturas)

Nombre: **AlmacenSmart** (genérico: se venderá también a empresas que no son de repuestos).
El primer cliente es un negocio de repuestos.
Se vende a varios negocios: una sola instalación, cada empresa con sus datos separados.

## Decisiones confirmadas (1-dic-2026)
- **Varias empresas:** cada fila lleva `empresa_id` y RLS separa los datos. Quien vende el sistema
  (plataforma) crea empresas pero **no ve** sus datos.
- **Sin comprobante fiscal (sin NCF).** La factura es constancia de entrega.
- **Usuarios:** un admin por empresa, que crea los demás y les da **permisos uno por uno**
  (módulo de permisos). "Ventas", "Almacén" y "Consulta" son solo plantillas.
- **Costo, margen y descuento** los decide el admin (o quien tenga el permiso); el sistema hace las cuentas.
  - Margen sobre el costo por defecto: costo 1,000 + 30 % = 1,300. Se puede cambiar por empresa a
    margen sobre el precio (1,000 ÷ 0.70 = 1,428.57).
  - Costo promedio ponderado al entrar mercancía con otro costo.
- **Precio general** por pieza; cada cliente puede tener su **descuento** (%).
- **Inventario:** primero se crea la estructura, luego se importa el Excel del cliente.
- **Formato genérico y neutro** (grises), sin colores de una marca. El logo de cada empresa se carga más adelante.
- **Superusuario de la plataforma** (por encima de los admins): da de alta empresas y decide, para cada
  una, cómo se llaman los campos y cuáles se usan (Pieza → Artículo; Marca, Modelo, Año, Calidad,
  Código alterno y Ubicación se pueden renombrar o apagar). No ve los datos de las empresas.
- **Importar / exportar (1-dic-2026):** mismo formato que el inventario del cliente
  (Referencia · Alterno · Nombre · Marca · Modelo · Año · Ubic. · Exist. · Precio 1).
  Al importar se guardan todos los datos **menos existencia y precio** (la existencia entra con
  entradas; el precio, con costo + margen). Lo exportado se puede editar y volver a subir.

## Inventario
- **Buscador con una barra por dato**, combinables: Nombre · Marca · Modelo · Año ·
  Referencia o código alterno · Calidad, y casillas **Con existencia** / **Sin existencia**.
  - Ignora mayúsculas, acentos, espacios y guiones ("52119 0k010 r" = "52119-0K010-R").
  - **Año por rango:** una pieza 2016–2020 responde a 2017.
  - **Calidad por sufijo** de la referencia: **-G** genuina, **-R** reemplazo, **-U** usada.
    El mismo bumper Hilux 2016 puede estar en varias calidades (una pieza por cada una);
    buscar la referencia sin sufijo las trae todas.
  - **Modelos combinados:** solo si el admin registra la pieza así. El menú de modelo ofrece
    "HILUX" y "HILUX/FORTUNER"; la combinada aparece al buscar Hilux y al buscar Fortuner,
    junto con las piezas registradas solo para Hilux con otras referencias.
- **Resultado (por fuera):** referencia (se toca para abrir la ficha), descripción, marca, modelo,
  años, calidad, **ubicación**, disponible y precio.
- **Ficha (por dentro):** foto, datos, existencia / retenido / disponible, **en qué conduce está
  retenida** (cliente y fecha), **historial de ventas** (cliente, fecha y factura), kardex e
  historial de cambios. Editar según permisos: datos, ubicación y precio son permisos distintos.
  Costo y margen solo con el permiso `costos`.
- **Existencia, retenido y disponible:** nadie los escribe a mano; solo cambian por movimientos
  (kardex). Con 5 en inventario, un conduce de 2 deja 3 disponibles al instante.

## Compras (órdenes de compra) ✅
- Módulo aparte. Se registra el proveedor (o se crea ahí mismo), la factura del proveedor y cada
  artículo con su **cantidad**, **costo** y **margen** (cada pieza el suyo; se propone el que ya tiene);
  el sistema calcula el **precio de venta**.
- Queda en **borrador** (no toca el inventario). **"Enviar al inventario"** suma la existencia,
  deja la pieza con el costo de esa compra, su margen y el precio calculado. Una orden enviada ya no se edita.
- Almacén (sin permiso de costos) puede armar el borrador con cantidades; quien tiene costos lo completa y lo envía.
- Una pieza sin precio no se puede vender.

## Marcas
- Código (TY) **o** nombre (TOYOTA): es una sola marca. Si ya existen las dos, se unen
  (Marcas y modelos → «Unir … con…»). El buscador y la importación aceptan cualquiera.

## Conduces
- Estados: **Retenido** → **Preparado** (ya se buscó) → **Facturado**; o **Anulado** (libera las piezas).
- Cliente de la cartera (o uno nuevo, con código consecutivo), piezas del inventario, solo hasta lo
  disponible. Al crear: retiene al momento.
- Imprimir **orden de búsqueda** ordenada por ubicación.

## Factura (constancia de entrega)
- Logo y datos de la empresa, datos del cliente, **número de factura consecutivo y automático**,
  **número de conduce**, **quién lo registró** y quién facturó, piezas (referencia, descripción,
  calidad, cantidad, precio, importe), subtotal, descuento del cliente, total, texto al pie y
  **espacio para firma y sello de quien recibe** (nombre, cédula, fecha).
- Guarda una copia de los datos: si mañana cambia un precio o el cliente, la factura no cambia.
- PDF: imprimir o enviar por WhatsApp (compartir del teléfono; en la PC, descarga + mensaje).
- Anular: con el permiso `anular_facturas` y motivo; las piezas vuelven y el número queda usado.

## Permisos (`usuarios.permisos`; el admin los tiene todos)
| Permiso | Qué permite |
|---|---|
| `editar_piezas` | crear piezas y cambiar sus datos (nombre, referencia, marca, modelo, años, foto), marcas y modelos |
| `editar_ubicacion` | cambiar la ubicación |
| `editar_precios` | cambiar el precio de venta a mano |
| `costos` | ver y poner costo y margen |
| `entradas` | registrar entradas y proveedores |
| `ajustar_inventario` | ajustes por conteo y anular entradas |
| `clientes` | crear y editar clientes |
| `descuentos` | poner o cambiar el descuento de un cliente |
| `conduces` | crear y anular conduces |
| `preparar` | marcar un conduce como buscado |
| `facturar` | facturar conduces |
| `anular_facturas` | anular facturas |

Plantillas sugeridas: **Ventas** = clientes, conduces, facturar · **Almacén** = entradas, preparar,
editar_ubicacion · **Consulta** = ninguno (solo mira).

## Fases (una a la vez, con aprobación antes de pasar a la siguiente)
1. **Base de datos** ✅ (`0001_esquema.sql`, 99 comprobaciones en local).
2. **Pantallas de inventario** ✅ (vista previa local): inicio de sesión, buscador, ficha, alta y
   edición de piezas, costo y margen, marcas y modelos. Formato neutro.
3. **Importar y exportar** ✅ (`0002`): vista previa con avisos (repetidas, casi iguales, años mal
   escritos, sin calidad), todo o nada, actualiza sin duplicar. Probado con el archivo real del cliente
   (20,161 filas: lectura 1.3 s e importación 2.3 s en el navegador). Campos del superusuario.
4. **Clientes y conduces** ✅: cartera, conduce con retención, conduce impreso con PLANTILLA que decide cada empresa (marca, modelo, año, calidad, ubicación, precios, casilla, firmas…), buscado, anular.
5. **Factura** ✅: número consecutivo, conduce, quién registró y facturó, descuento del cliente, firma y sello; imprimir, PDF y WhatsApp.
6. **Compras** ✅ (órdenes de compra con costo y margen por pieza, importar Excel). Falta: ajustes de
   inventario en pantalla y **reportes** (más vendidas, sin movimiento, valor del inventario, ventas por día).
7. **Usuarios y permisos** ✅: Configuración → Usuarios y permisos (crear acceso, permisos con plantillas,
   contraseña, activar/desactivar); el superusuario crea el primer admin de cada empresa. Edge Function
   `usuarios` escrita (se publica al crear el proyecto de Supabase). Falta: subir el logo (storage).
8. **Publicación** ⏭ SIGUIENTE: proyecto de Supabase (plan Pro recomendado), dominio, Cloudflare; aplicar migraciones
   0001–0008 con aprobación; correr las pruebas contra Supabase (falta `scripts/verificar.py`); piloto.
9. **Extras:** plantilla también para la factura (ofrecida, sin respuesta), etiquetas QR, conteo físico,
   devoluciones, alertas de retención vencida y stock mínimo.

## Estado al 2-dic-2026 (para continuar)
- Todo está en commits locales (sin GitHub todavía). `npm run probar` → 172 comprobaciones bien.
- (2-dic, tarde) Usuarios y permisos hechos. Lo siguiente es publicar: crear el proyecto de Supabase, aplicar migraciones con aprobación, publicar la función `usuarios`, crear el superusuario, GitHub + Cloudflare + dominio.
- Vista previa: `cd web && npx vite --port 5190` → http://localhost:5190 (modo demo: la base corre en el
  navegador; recargar la página la reinicia). Usuarios de ejemplo: Administrador, María Ventas, Pedro
  Almacén, Luisa Consulta y Superusuario.
- La carpeta sigue como `C:\Proyectos\inventario-repuestos`: falta renombrarla a `almacensmart`
  (estaba bloqueada por procesos de vite; cerrar VS Code o reiniciar y renombrar).
- El Excel real del cliente está en la carpeta (no se sube: `.gitignore`).
- Pendiente de respuesta: ¿quitar el «margen para las filas sin margen propio» al importar y exigir la
  columna Margen? ¿Plantilla para la factura?

## Lo que trae el inventario real del cliente (para revisar con él)
- Marcas en código (TY, HD, NS, HY, FD, IZ, CV, MZ, MB…): se guardan tal cual; se pueden renombrar.
- 8 referencias repetidas exactas y 49 grupos casi iguales (`60261-SWA-A00G` / `60261SWA-A00G`).
- 21 años mal escritos ("2020-202", "1998-1997"…): se importan sin año.
- 1,290 referencias terminan en G/R/U **sin guion**. Regla confirmada: termina en G = genuina; lo demás sin guion = reemplazo.
- 77 modelos combinados (HILUX/FORTUNER, TAHOE/AVALANCHE/SUBURBAN…) se crean solos.

## Pendientes por confirmar
- (Confirmado) Al arrancar, la empresa carga el Excel con cantidades y precio; puede traer Costo y Margen.
- Nombre del sistema y dominio.
- ¿Una pieza sin año (universal) debe salir al buscar cualquier año? Hoy sí.
- Precio con o sin ITBIS (hoy el precio es final, sin desglose).
