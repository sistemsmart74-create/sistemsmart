# Plan · AlmacenSmart (inventario, conduces y facturas)

Nombre: **AlmacenSmart** (genérico: se venderá también a empresas que no son de repuestos).
El primer cliente es un negocio de repuestos.
Se vende a varios negocios: una sola instalación, cada empresa con sus datos separados.

## Decisiones confirmadas (1-dic-2026)
- **Varias empresas:** cada fila lleva `empresa_id` y RLS separa los datos. Quien vende el sistema
  (plataforma) crea empresas pero **no ve** sus datos.
- ~~Sin comprobante fiscal~~ → (3-dic-2026) **lo decide el superusuario por empresa**: sin comprobantes (constancia de entrega),
  NCF tradicional o e-CF; ITBIS sí/no y si el precio ya lo incluye. Ver «Fiscal» abajo.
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

## Compras de importación: cotizar → backorder → orden de compra (dic-2026, por fases)
Guía: fotos del sistema viejo (carpeta local `fotos del sistema viejo/`, no se sube). Idea: mejorar sin complicar.
**Recorrido de una pieza:** A cotizar → Backorder (asignada a un proveedor, la está fabricando) → Ordenada (el
proveedor la despachó: se generó la orden de compra, viene en camino con fecha de llegada) → recibida (esa MISMA orden
de compra se recibe y entra al inventario). Cada pieza muestra cuántas tiene en cada paso (como el resumen del sistema
viejo: Existencia · Vendidas · A cotizar · BackOrder · Ordenadas · Sugerida).
- **Fase 1 ✅ (`0020`): proveedores y cotizaciones.** Proveedor con contacto, correo, dirección, país, origen
  (nacional/importado), moneda (DOP/USD) y días de crédito. **Código del suplidor por pieza** (`piezas_proveedor`):
  el proveedor manda todo con SU código (HY4008718R, SY-CA19-03); con él su Excel cuadra solo.
  **Lista a cotizar** = la cotización abierta (una por empresa, C-00001): en el buscador, botón «Administración»
  (permiso `entradas`) → «Cotizar» en cada pieza → pide la cantidad. La lista muestra existencia, vendidas en 12 meses
  (por mes) y último costo. Por proveedor: Excel con sus códigos y columnas vacías (Precio, Disponible, Notas) +
  WhatsApp con la lista. Su respuesta se carga en el mismo Excel (cruza por referencia o por su código; guarda los
  códigos nuevos; volver a cargar reemplaza) y se ven los precios lado a lado, el mejor en verde (misma moneda).
  Precios de proveedores solo con `costos`. Cerrar la cotización empieza otra lista.
- **Fase 2 ✅ (`0021`): backorder → ordenada.** Elegir el proveedor de cada pieza (8 a uno, 92 a otro) →
  `cotizacion_adjudicar` la manda a su backorder abierto (uno por proveedor, con el precio cotizado; la misma pieza
  se suma), que se sigue llenando (`backorder_agregar` / `_cambiar` / `_quitar`) hasta que avisa que el contenedor está
  listo. Cargar su packing list / factura en **Excel** → `backorder_cruzar` (no escribe): qué viene, qué se queda para
  el próximo contenedor, qué cambió de precio, qué no se reconoce, qué viene de más → `backorder_ordenar` crea la orden
  de compra en estado **ordenada** (en camino, moneda del proveedor, llegada) y suma lo despachado.
  `ordenada_anular` devuelve las cantidades al backorder. La ordenada no toca el inventario ni la contabilidad.
- **Fase 3: recibir la ordenada.** ✅ (`0022`, 7-dic-2026) La orden **ordenada / en camino** (fase 2) se recibe; al recibirla entra al inventario con la **tasa
  del dólar del día de la entrada**. Costo RD$ = USD × tasa. El precio de venta sale del **último margen de cada
  pieza** (así, si el flete o la importación cambian el costo, el margen se mantiene); el admin puede cambiar margen y
  precio. **Aviso** si el margen pasa de 100 % o baja de 80 %. Ficha de la pieza: compras (cuándo, a quién, cuánto),
  backorder y en camino. Filtros del buscador: a cotizar, en backorder, en camino (vendidas / no vendidas: pendiente).
  Lo que no llega vuelve al backorder. Pendiente: flete y gastos de importación prorrateados en el costo.
- **Margen objetivo y precios** ✅ (`0037`, 9-dic-2026). Problema de Expherto: el flete subió (US$ 2,000 → 8,800),
  el precio quedó fijo y el margen bajó sin aviso. Cada pieza tiene su **margen objetivo**; el **margen real** es el precio
  de hoy contra el último costo. Inventario › Precios › **Márgenes y precios**: «Por debajo de su margen» y «Podrían bajar»,
  con precio sugerido; **solo el admin** pone el sugerido (motivo obligatorio, bitácora «Ajustes de precio»). Aviso en el inicio.
  Al recibir: si el costo sube, el precio sube con su margen; si **baja, el precio se queda y avisa** (decisión del usuario).
  Antes de recibir: **Simular costos y precios** en la orden (% de gastos estimado o calculado con el flete; historial del % de
  cada contenedor) y aviso si el contenedor sale ≥ 5 puntos más caro que el anterior. Reparto del flete por volumen: no (el
  proveedor no da medidas ni peso).
- **Fase 4 (después): cuentas por pagar** (factura de compra a crédito, vence, pagos, estado de cuenta, 606).
- Más adelante: varios almacenes.

## Ajustes de inventario ✅ (3-dic-2026, `0009`)
- Documento numerado **A-00001** con **justificación obligatoria** (mín. 10 letras); quién y cuándo. No se borra.
- **Cruce:** sale una pieza y entra otra (estaban cruzadas); salen y entran las mismas unidades.
- **Salida directa** (dañada, pérdida, uso interno, garantía…), **entrada por ajuste** (sobrante) y **conteo físico**
  (deja lo contado; solo registra las que cambian). Nunca baja de lo retenido en conduces.
- Cada línea va al kardex (`movimientos.ajuste_id`, tipos `cruce` y `salida_directa`). Kardex general en Inventario → Movimientos.

## Menú (3-dic-2026)
- Un botón por módulo con **menú desplegable**; cada opción es su propia página (`web/src/lib/menu.js`).
  En el teléfono, un botón «Menú». Finanzas muestra en rojo cuántas facturas están vencidas.

## Finanzas ✅ (3-dic-2026, `0009`)
- **Facturar** desde Finanzas (se busca el conduce por número, cliente o teléfono) o desde el conduce.
  **Contado** = se cobra en el acto (recibo automático a la cuenta elegida: efectivo → caja, lo demás → banco).
  **Crédito** = el cliente necesita **límite de crédito** (permiso `finanzas`) y no pasarlo; vence a sus días.
- **Cobros** (recibos **R-00001**): abono a una o varias facturas (se reparte de la más vieja a la más nueva, o a mano);
  lo que sobra queda **a favor** (adelanto) y paga solo la próxima factura. Anular un recibo deja las facturas pendientes.
  Anular una factura cobrada deja lo cobrado a favor del cliente.
- **Cuentas por cobrar** con antigüedad (al día, 1–30, 31–60, 61–90, +90) y **avisos de facturas vencidas**;
  **estado de cuenta** por cliente (imprimible).
- **Gastos** (G-00001) por categoría y cuenta; se anulan con motivo. **Caja y bancos** con saldo y transferencias.
- **Resumen y reportes:** ventas, cobrado, gastos, utilidad bruta (con `costos`: la factura guarda el costo de lo vendido),
  por cobrar, vencido, ventas por día, mejores clientes y artículos, gastos por categoría, cobros por forma de pago.
- Pendiente de decidir: cuentas por pagar a proveedores (hoy una compra pagada se registra como gasto
  «Compras de mercancía»), notas de crédito, cuadre de caja diario.

## Devoluciones, notas de crédito y clientes ✅ (3-dic-2026, `0010`)
- **Devolución** (D-00001) anclada a la factura: se eligen las piezas DE ESA factura (no más de lo facturado menos lo ya devuelto),
  motivo (defectuosa, equivocada, no compatible, no la necesita, garantía, error de facturación, otro) y qué pasó.
  Por línea: **vuelve al inventario** (kardex `devolucion`) o está dañada (no suma). Sale en el historial de la pieza (por qué devuelven).
  Una factura con devoluciones ya no se anula.
- **Nota de crédito** (NC-00001) anclada a la devolución (una activa por devolución): rebaja primero la factura;
  lo que sobra queda **a favor** o se **reembolsa** (sale de caja/banco). Se guarda en `pagos` (tipo `nota_credito`).
  Consulta y **reporte mensual** (por mes y por motivo).
- **Estado de cuenta:** cada factura una sola vez (fecha, documento, detalle/NCF, vence, cargo, crédito/abono, saldo, estado),
  filtro «pendientes y vencidas» y los movimientos de la cuenta.
- **Bitácora del cliente** (comentario, incidencia, llamada, promesa de pago, cierre, reapertura, cotejo): constancia con quién y cuándo.
- **Cerrar cliente** con justificación (permiso `finanzas`): sin conduces ni facturas hasta reabrirlo.
- **Cotejos** (permiso `autorizar_credito`): «Pasar el límite de crédito» y «Facturar con facturas vencidas», con motivo y fecha límite.
  Sin cotejo, la base NO factura a crédito si pasa el límite o tiene vencidas; al crear el conduce se avisa. De contado sí.
- **Editar conduce** no facturado (permiso `editar_conduces`): cliente, piezas y cantidades; ajusta la retención y queda registro de cambios.
- **Etiqueta de la pieza** (desde la ficha): plantilla del admin (Configuración → Plantillas → Etiqueta: tamaño, empresa, referencia,
  descripción, marca, modelo, año, calidad, ubicación, código alterno, precio, código de barras Code 128); copias y ajustes al imprimir.
- **Menú en cascada:** los módulos tienen grupos que abren su propio submenú (Ventas ▸ Devoluciones ▸ Registrar / Consultar).

## Fiscal (RD) ✅ (3-dic-2026, `0011`)
- **Opciones por empresa** (`empresas.opciones`, solo el superusuario con `plataforma_opciones`): cobra ITBIS, tasa (18),
  precio con ITBIS incluido o no, comprobantes (ninguno · tradicional · electrónico) y proforma.
- **ITBIS:** buscador y ficha muestran precio sin y con ITBIS. La factura guarda base, ITBIS, tasa y si venía incluido;
  total = lo que paga el cliente. Régimen especial (B14/E44) sin ITBIS. Devoluciones y notas de crédito llevan su ITBIS.
- **Comprobantes:** secuencias autorizadas por la DGII (Finanzas → Comprobantes fiscales → Secuencias; permiso `fiscal`).
  Al facturar se elige el tipo (por defecto: el del cliente; si no tiene, RNC de 9 dígitos → crédito fiscal, si no → consumo).
  Crédito fiscal/gubernamental/especial exigen RNC o cédula; consumo de RD$ 250,000 o más también. Sin números disponibles no factura.
  La nota de crédito de una factura con NCF lleva B04/E34 y el NCF que modifica. Anular pide el tipo de anulación (608).
- **e-CF:** se numera (E31…, 13 caracteres) y queda «pendiente de envío». FALTA: firma digital y envío a la DGII por un
  proveedor autorizado o certificación propia (con su código de seguridad y QR en la factura).
- **Reportes DGII:** 607 (ventas y notas de crédito con NCF, forma de pago) y 608 (anulados) por período, con archivo TXT.
  El contador lo valida con la herramienta de la DGII antes de enviarlo. El 606 (compras) va con cuentas por pagar.
- **Resumen:** ventas netas y utilidad bruta SIN ITBIS; el costo resta lo devuelto que volvió al inventario.
- **Proforma** (P-00001, si el superusuario la activa): cotización para cliente de la cartera o de paso, con validez en días;
  no retiene; se cambia mientras esté abierta; «Convertir en conduce» retiene lo disponible y, si sigue vigente, respeta
  los precios cotizados. Se anula con motivo.

## Contabilidad ✅ (3-dic-2026, `0012`)
- **Catálogo de cuentas** por empresa (se crea solo al dar de alta la empresa; 122 cuentas, normas de RD / NIIF para PYMES):
  1 Activos · 2 Pasivos · 3 Patrimonio · 4 Ingresos · 5 Costos · 6 Gastos, código jerárquico (1.1.01.01). Solo las cuentas sin
  subcuentas reciben movimientos. Las del sistema (Clientes, Inventario, Ventas, ITBIS por pagar…) se renombran pero no se dividen
  ni desactivan. Cada caja y banco tiene su subcuenta (1.1.01.01.xx / 1.1.01.02.xx); cada categoría de gasto, su cuenta
  (una categoría nueva crea la suya bajo 6.2). «Compras de mercancía» = pago a proveedores (rebaja cuentas por pagar).
- **Asientos automáticos** al confirmar cada documento: factura (CxC / ventas sin ITBIS / ITBIS por pagar + costo / inventario),
  cobro, nota de crédito (devoluciones en ventas + ITBIS / CxC; reembolso), devolución que reingresa (inventario / costo),
  gasto, transferencia, compra enviada al inventario (inventario / proveedores), ajuste (sobrantes / mermas).
  Anular el documento = asiento de reverso con la fecha de la anulación. Un asiento automático no se toca a mano.
- **Asientos manuales** (permiso `contabilidad`): cuadrados, cuentas sin subcuentas y activas, sin fecha futura; se anulan con reverso.
- **Saldos iniciales y cuadre:** compara cajas/bancos, inventario (existencia × costo) y clientes con la contabilidad; la diferencia
  se lleva con un asiento de apertura contra «Saldos iniciales por distribuir» (después se reparte a capital).
- **Cierre de período** (`empresas.contabilidad_cerrada_hasta`): sin asientos manuales con fecha cerrada; un documento atrasado
  se asienta el primer día abierto. Solo el admin reabre.
- **Reportes:** libro diario, libro mayor (saldo corrido, con subcuentas), balanza de comprobación (saldos deudor/acreedor),
  estado de resultados (bruta, operación, antes de impuestos, neta, % sobre ventas) y balance general (resultado del ejercicio
  y de años anteriores sin cerrar). Imprimibles. FALTA: asiento de cierre anual, ISR, depreciación automática.

## Facturación electrónica (e-CF, certificación propia) ✅ estructura (3-dic-2026, `0013`)
La empresa ya emite e-CF con otro proveedor y se pasará a este sistema. Todo está armado; solo falta **pedir a la empresa**:
1. **Certificado digital para procesos tributarios** (.p12/.pfx) **y su contraseña** (el mismo que usa con el proveedor actual).
2. **Últimos e-NCF usados** por tipo (E31, E32, E34…) y los rangos autorizados → se registran en Secuencias desde el siguiente.
3. **Acceso a la Oficina Virtual de la DGII** (o que la empresa lo haga): registrar las direcciones del receptor, iniciar la
   certificación del sistema como emisor y avisar el cambio de proveedor.
4. Dirección completa de la empresa tal como está en la DGII.
- **Flujo:** factura/nota con E3x → cola `ecf_envios` → Edge Function `ecf` arma el XML (formato DGII v1.0), firma (XMLDSig
  RSA-SHA256), se autentica (semilla firmada → token) y envía: consumo E32 < RD$ 250,000 → resumen RFCE; el resto → recepción
  y consulta por trackId. Código de seguridad (6 caracteres de la firma), fecha de firma y QR en la factura impresa y el PDF.
- **Certificado:** se sube en Finanzas → Comprobantes fiscales → Facturación electrónica; se valida (clave, vigencia, RNC) y se
  guarda CIFRADO (AES-GCM, secreto `ECF_CLAVE_MAESTRA`) en `ecf_certificados`, tabla sin acceso para la web.
- **Ambientes:** prueba (TesteCF) → certificación (CerteCF) → producción (eCF, solo el admin y con certificado vigente).
- **Recibidos:** Edge Function pública `ecf-receptor/<empresa>/fe/...` (semilla, validación, recepción con acuse ARECF firmado,
  aprobación comercial); pantalla para aprobar/rechazar (ACECF). **Anulación de rangos** (ANECF) desde el siguiente número.
- **Al publicar:** `supabase functions deploy ecf` y `ecf-receptor --no-verify-jwt`; secretos `ECF_CLAVE_MAESTRA`
  (`openssl rand -base64 32`) y `ECF_TOKEN_SECRETO`. Revisar las direcciones y campos con la documentación vigente de la DGII
  al iniciar la certificación (todas en `supabase/functions/_shared/ecf/formato.ts`). Probado sin la DGII: XML, firma y su
  verificación, cifrado, QR y el cliente contra un servidor simulado (`scripts/probar_ecf.mjs`).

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
| `cobros` | cobros, abonos y adelantos; ver cuentas por cobrar |
| `gastos` | registrar y anular gastos |
| `finanzas` | resumen, reportes, caja y bancos, transferencias, crédito de clientes, cerrar/reabrir clientes |
| `editar_conduces` | editar un conduce no facturado (cliente, piezas, cantidades) |
| `devoluciones` | registrar y anular devoluciones y notas de crédito |
| `autorizar_credito` | cotejos: pasar el límite de crédito o facturar con facturas vencidas |
| `fiscal` | secuencias de comprobantes (NCF / e-CF) y reportes 607 y 608 |
| `contabilidad` | catálogo de cuentas, libro diario, asientos manuales, estados financieros, saldos iniciales y cierre |
| `transferencias` | almacén de origen (HERRERA): ver e imprimir las transferencias pendientes, despacharlas («en camino») y sacar lo extraviado |
| `recibir_transferencias` | almacén principal: cotejo de recibido de la transferencia (la mercancía pasa sola al principal) |

Plantillas sugeridas: **Ventas** = clientes, conduces, facturar · **Almacén** = entradas, preparar,
editar_ubicacion · **Caja** = facturar, cobros, gastos · **Contabilidad** = cobros, gastos, finanzas, fiscal, contabilidad · **Consulta** = ninguno (solo mira).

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

## Implementación LBC con datos de Expherto (8-dic-2026)
- **Hecho:** almacenes PRINCIPAL y HERRERA (antes «Haina»), órdenes de venta OC + transferencias TR (`0029`); transferencias de
  abastecimiento TA con numeración propia (`0030`); vendedores, comisiones, código de Expherto, carga y reinicio (`0031`).
- **Vendedores que pasan:** JOEL (GERONIMO, 0033), MELFIS (0017), KELVIN (0028), EDWARD (NOESI, 0013; en Expherto sin % de comisión),
  LUIS BISONO (0027). Otras personas del equipo (usuarios, no vendedores): almacén ODALIS, OTONIEL, TONY, FELIX; caja SAMUEL.
- **Comisiones como en Expherto** (`cc_vendedores`, tabla `comisiones`): contado % (vend_porciento_fco), cobro de crédito por días
  desde la factura (0-30 … 121+), tarjeta; base = cobrado sin ITBIS (data_calculable).
- **Descuento fijo por cliente:** 783 clientes; el conduce lo aplica solo (`conduces.descuento` = el del cliente). Solo un nivel
  de precio (precio 1 = `merc_importe_1`, sin ITBIS); las listas de precio de Expherto no se traen.
- **Carga:** `scripts/expherto_exportar.ps1` → `backup/migracion/expherto.json` (fuera del repo) → Plataforma › Datos del sistema
  anterior (superusuario). Ensayo local `node scripts/probar_migracion.mjs`: 10,207 piezas, PRINCIPAL 23,840 u. / HERRERA 15,299 u.
  (cuadra con Expherto), 5,169 clientes, 889 proveedores, ~20 s. Reinicio: Plataforma › Reiniciar empresa (escribir el código).
- **Falta de la migración:** saldos de CxC por factura pendiente y de CxP (cómo representarlos sin romper la numeración de facturas),
  historial de consulta (ventas, compras, devoluciones de 5–10 años; compras desde 2023 se perdieron por el hackeo), reemplazos y
  código de barras.
- **Día de la implantación (pasos, 9-dic-2026).** Todo lo que se prueba ahora en la empresa de producción se repite igual desde la carga;
  no hace falta ningún SQL a mano (el margen de Expherto ya entra con la carga, `0038`).
  1. Expherto deja de facturar; se saca un **.bak del día** y se restaura en el SQL Server local (comprobar la fecha con
     `msdb.dbo.backupset`: la copia del 8-dic era del 10-feb-2025).
  2. `scripts/expherto_exportar.ps1` → `expherto.json` (trae existencia por almacén, costo, precio y «% de beneficio 1» = margen objetivo).
     Ensayo antes: `node scripts/probar_migracion.mjs` (cuadra unidades por almacén y muestra la revisión de márgenes).
  3. Plataforma › Reiniciar empresa (escribir el código) → Plataforma › Datos del sistema anterior: cargar todo.
  4. Crear Caja general, Banco Popular y Banco BHD con esos nombres (reusan su subcuenta) y activar pedidos/transferencias si se usan.
  5. **Corregir a partir de lo cargado** (todo con avisos en pantalla, nada se cambia solo):
     - Inventario › Precios › **Márgenes y precios**: piezas por debajo de su margen (ensayo: ~2,640; 3,630 tienen 95 %, valor por
       defecto de Expherto: revisar por grupos) y las que podrían bajar (~1,230). El admin ajusta con motivo; queda en «Ajustes de precio».
     - Avisos de la carga: costo mayor que el precio (~312), sin precio (~525), existencias negativas cargadas en 0 (24), referencias
       repetidas con « #código», piezas sin referencia que no se cargan.
     - Contabilidad › Saldos iniciales y cuadre: `contabilidad_avisos` (piezas con existencia sin costo, subcuentas huérfanas).
  6. Desde ahí cada contenedor: «Simular costos y precios» antes de llegar y «Recibir» (el precio sube con el margen; si baja, avisa).

- **PRÓXIMO TRABAJO (pedido 9-dic-2026, en este orden salvo que el usuario diga otro):**
  1. **Elegir el almacén al recibir un contenedor:** hoy `ordenada_recibir` → `_orden_enviar` entra todo al principal; que «Recibir»
     deje escoger el almacén de destino (PRINCIPAL, HERRERA…) y el kardex, la existencia por almacén y la ubicación salgan de ahí.
  2. **Detalle de ventas por vendedor:** sección con lo vendido por cada vendedor (facturas, piezas, costo, beneficio y margen) por
     período, junto al total del inventario en pesos (costo y precio de venta) y su beneficio posible.
  3. **Rentabilidad de cada contenedor:** al recibir una orden, guardar qué se esperaba ganar (costo con gastos, precio, margen) y
     luego un análisis de cuánto se ha vendido de ese contenedor, a qué costo y con qué beneficio real (contra el % de gastos y el
     contenedor anterior).

- **LO ÚLTIMO POR HACER — Seguridad y respaldos** (ya perdieron información por un hackeo): un respaldo diario propio descargado
  fuera de Supabase (además de los del plan), y verificación en dos pasos para el admin y el superusuario.

## Estado al 3-dic-2026 (para continuar)
- (3-dic, tarde) Devoluciones, notas de crédito, bitácora/cierre/cotejos de clientes, editar conduce, etiquetas y menú en cascada
  (`0010`, 273 comprobaciones bien). Al publicar se aplican 0001–0010.
- (3-dic, noche) **Fase B, paso 1 hecho** (aprobado por el usuario): ITBIS, NCF/e-CF, 607/608, proforma (`0011`, 329 comprobaciones bien).
  Respuestas: ITBIS y comprobantes los decide el superusuario por empresa (unas no registradas, otras sí); armar NCF y e-CF
  (el superusuario elige); proforma = cotización que se convierte en conduce. A futuro: **dos almacenes** y stock por almacén.
  Siguen: paso 2 contabilidad (catálogo de cuentas, asientos, estados) y paso 3 cuentas por pagar (606), caja chica, conciliación.
- (3-dic, noche) **Paso 2 contabilidad hecho** (`0012`, 396 comprobaciones bien). El usuario pidió: «pasa primero a contabilidad y luego
  arma toda la estructura para la facturación electrónica, para solo vaciar la información cuando todo esté listo y que solo dependa
  de pedir los documentos a la empresa» (la empresa ya factura e-CF con otro proveedor y se pasará a este).
- (3-dic, noche) **Estructura e-CF hecha** (`0013` + Edge Functions `ecf` y `ecf-receptor` + `_shared/ecf`; 434 comprobaciones SQL
  y 41 de firma/XML bien). Falta solo lo que entrega la empresa (ver «Facturación electrónica»). SIGUE (preguntar antes): paso 3
  cuentas por pagar (606), caja chica, conciliación bancaria.
- **Fase B propuesta (original):** finanzas bajo la ley de RD — NCF (B01/B02/B04…), ITBIS, reportes DGII 606/607/608,
  catálogo de cuentas jerárquico, asientos automáticos, estado de resultados y balance general, cuentas por pagar (proveedores,
  facturas de compra, pagos), caja chica con reposición, conciliación bancaria, proforma/cotización (la activa el superusuario).
  Cambia la decisión «Sin comprobante fiscal».
- Pedido del 3-dic: retención con aviso en el conduce, menú desplegable, módulo de Finanzas y ajustes de inventario.
  Hecho en local (`0009`, 220 comprobaciones bien). Al publicar se aplican 0001–0009.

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
