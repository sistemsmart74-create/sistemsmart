# AlmacenSmart · inventario, conduces y facturas (multiempresa)

El plan completo y las decisiones están en [PLAN.md](PLAN.md). Este archivo resume cómo trabajar en el repo.
Es un proyecto **aparte** del Portal LBC (`C:\Proyectos\metas-lbc`). Carpeta: `C:\Proyectos\inventario-repuestos` (pendiente renombrarla a `almacensmart`): otro repo, otro proyecto de Supabase, otro dominio. Reutiliza sus patrones, nunca sus datos.

## Reglas que no se rompen
- **Varias empresas:** toda tabla de datos lleva `empresa_id` (default `mi_empresa()`) y RLS `empresa_id = mi_empresa()`. La plataforma no ve datos de las empresas.
- **Existencia y retenido solo cambian con `_mover()`** (kardex `movimientos`). Columnas sin permiso de escritura + trigger `piezas_antes`.
- Conduces, entradas, facturas y movimientos **no se escriben directo**: solo con rpc (todo o nada). Facturas no se editan ni se borran; se anulan.
- **Permisos por persona** (`usuarios.permisos`, catálogo en el `check` y en PLAN.md); el admin (`es_admin`) los tiene todos. Las rpc usan `tengo_permiso()`. Un permiso nuevo = valor en el `check` + PLAN.md + pantalla.
- Costo y margen solo con el permiso `costos` (`piezas_costos`, `entradas_costos`).
- **Superusuario** (`plataforma_admins`, `es_plataforma()`): crea empresas y configura `empresas.campos` con `plataforma_campos()` (nombre y si se usa cada campo; el admin no puede cambiarlo). La web lo lee con `campo(k)` / `articulo` de `useSesion()`; todo campo nuevo de pantalla debe respetarlo.
- **El Excel del cliente (`*.xlsx`) no se sube nunca al repo** (está en `.gitignore`).
- **Importar:** catálogo siempre; existencia (kardex `inicial`, "Carga desde Excel"), precio, costo y margen solo si el admin marca la casilla (`piezas_importar(filas, true)`). Por defecto **"Precio 1" del archivo = precio de COMPRA (costo)** y el precio de venta sale del margen de cada fila (columna Margen) o del margen opcional para las filas sin margen. La pantalla convierte precio → costo antes de llamar a la rpc.
- **Compras = órdenes de compra** (`/compras`, tabla `entradas`): borrador (`orden_guardar`: por línea cantidad, costo y margen → precio calculado; no toca el inventario) → «Recibir orden de compra» (`ordenada_recibir`, que llama a `_orden_enviar`: kardex `entrada`, la pieza queda con ese costo, su margen y el precio). `orden_enviar` ya no envía (0027): da error. Almacén sin `costos` arma el borrador con cantidades; quien tiene `entradas` + `costos` pone costo/precio y envía. `entrada_registrar`/`entrada_costear` (0001) quedan para pruebas y datos de ejemplo; la pantalla no los usa.
- **Plantilla del conduce:** la decide cada empresa (su admin) en Configuración; `plantillaDe(empresa, campo)` la combina con los campos del superusuario.
- **Marcas:** `codigo` (TY) + `nombre` (TOYOTA) = UNA marca; el trigger impide crear la otra por separado; buscador e importación aceptan cualquiera de los dos; `marca_unir()` junta duplicadas (modelos y piezas). Exportar usa el código si lo hay.
- La factura guarda copia de empresa, cliente y piezas (jsonb y líneas): no depende de cambios posteriores.
- **Ajustes de inventario** (0009): solo con `ajuste_registrar` (cruce · salida · entrada · conteo), justificación obligatoria, kardex con `ajuste_id`.
- **Finanzas** (0009): facturar con `conduce_facturar(conduce, condicion, metodo, cuenta, referencia, dias)`; contado crea el recibo; crédito exige `clientes.credito_limite` (lo cambia solo quien tiene `finanzas`). Cobros con `pago_registrar` / `pago_anular` (lo no aplicado queda a favor y se aplica solo); gastos con `gasto_registrar` / `gasto_anular`; nada de esto se escribe directo. Saldos y estados salen de las vistas (`vista_facturas`, `vista_cxc`, `vista_cuentas`).
- **Devoluciones y notas de crédito** (0010): `devolucion_registrar` (piezas de esa factura, motivo; reingresa o no) → `nota_credito_registrar` (a favor o reembolso; se guarda en `pagos` tipo `nota_credito`). Se anulan, no se borran. Factura con devoluciones no se anula.
- **Clientes** (0010): bitácora `cliente_nota_agregar`; `cliente_cerrar`/`cliente_reabrir` (finanzas, justificación); cotejos `cliente_cotejo` (`autorizar_credito`). `conduce_facturar` bloquea crédito con límite pasado o vencidas sin cotejo; cerrado bloquea conduces y facturas. `cliente_credito()` alimenta los avisos (`clientes/credito.jsx`).
- **Fiscal** (0011): `empresas.opciones` (ITBIS, tasa, precio con ITBIS incluido, comprobantes ninguno/tradicional/electronico, proforma) SOLO con `plataforma_opciones()`; la web lo lee con `opciones` de `useSesion()`. Totales con `_itbis()` en la base y `totales()`/`totalesVenta()`/`filasTotales()` en `formato.js` (misma cuenta). NCF solo con `_ncf_tomar()` desde secuencias (`ncf_secuencias`, permiso `fiscal`); `conduce_facturar(..., p_comprobante)`; la NC toma B04/E34 en su trigger. Reportes `dgii_607` / `dgii_608`.
- **Contabilidad automática** (0036): la carga de existencia inicial (kardex `inicial`: importar Excel o Expherto) se asienta sola (Dr. inventario / Cr. saldos iniciales, `_contabilizar_inicial`, un asiento por tanda). `contabilidad_cuadre` compara cajas, bancos, cada caja chica, inventario, CxC y CxP contra los libros; `contabilidad_avisos()` señala subcuentas de caja/banco huérfanas y piezas con existencia sin costo; `contabilidad_revisar` completa lo que falte (no duplica).
- **Contabilidad** (0012): catálogo por empresa (`cuentas_contables`, `_catalogo_crear`); asientos SOLO con `_asentar` (cuadrado, cuentas sin subcuentas). Los automáticos salen de `_contabilizar(origen, id)` en triggers DIFERIDOS (al confirmar); en las pruebas se fuerzan con `set constraints all immediate`. Documento nuevo que mueve dinero, inventario o CxC = su rama en `_contabilizar` + su trigger. Anular = `_revertir` (reverso), nunca borrar. Manuales: `asiento_registrar` / `asiento_anular` (permiso `contabilidad`). Cierre: `contabilidad_cerrar`.
- **Caja y bancos** (0016–0017): una cuenta nueva se crea SOLO con `cuenta_crear` (genera el asiento de apertura Dr. banco/caja / Cr. saldos iniciales); insertar directo en `cuentas` deja el saldo fuera de la contabilidad.
- **Caja chica** (0018): fondo fijo. Apertura SOLO el admin (`caja_chica_abrir`; con la caja abierta `caja_chica_fondo` sube o baja el fondo); egresos `caja_chica_egreso` (no pasa del saldo); `caja_chica_reponer` repone el faltante (por defecto todo) y NO cierra la caja. Corregir egresos/reposiciones: `caja_chica_movimiento_editar` / `_anular` (finanzas, motivo; bitácora `cajas_chicas_cambios`; no se borran). Saldo = fondo − egresos + reposiciones (`_caja_chica_saldo`). Asientos (0036): egreso Dr. gasto / Cr. su subcuenta «Caja chica CC-…» (`_cc_caja_chica`); reposición Dr. caja chica / Cr. la cuenta de la que sale (sin cuenta = la primera caja; sin ninguna, error); editar = asiento `caja_chica_cambio` por la diferencia; anular = `_revertir`.
- **Cotizaciones** (0020, compras fase 1; plan de las fases 2–4 en PLAN.md): una cotización `abierta` por empresa = «Lista a cotizar»; solo con `cotizar_agregar` / `cotizar_cambiar` / `cotizar_quitar` / `cotizacion_cerrar` (permiso `entradas`); respuestas del proveedor con `cotizacion_respuesta_cargar` (`entradas` + `costos`; cruza por referencia o por `piezas_proveedor.codigo`). Precios de proveedores solo con `costos`. El Excel va y vuelve con el mismo formato (`compras/excelCotizacion.js`).
- **BackOrder** (0021, compras fase 2): un backorder `abierto` por proveedor; solo con `cotizacion_adjudicar` (desde la cotización) / `backorder_agregar` / `backorder_cambiar` / `backorder_quitar` (`entradas` + `costos`). Packing list: `backorder_cruzar` (vista previa, no escribe) → `backorder_ordenar` = orden de compra (`entradas`) en estado `ordenada` con `moneda`, `costo_moneda` y `llegada`; NO toca inventario ni contabilidad hasta recibirla (fase 3). `ordenada_anular` devuelve lo despachado al backorder. Línea de cotización enviada al backorder ya no se cambia.
- **Recibir la ordenada** (0022, compras fase 3): SOLO con `ordenada_recibir(orden, tasa, [{linea_id, cantidad, margen?, precio?}])`: costo RD$ = `costo_moneda` × tasa del día; margen = el último de la pieza (`piezas_costos`); margen/precio solo los cambia el admin; lo que no llegó vuelve al backorder; entra por `orden_enviar` (kardex, precio, asiento). Avisos de margen > 100 % o < 80 % en `compras/Recibir.jsx`. `pieza_compras` (ficha) y `piezas_buscar(..., p_compras)` con `a_cotizar`, `en_backorder`, `en_camino`.
- **Compras en dólares y correcciones** (0023): la moneda la da el proveedor (importado → USD en el formulario). Orden en USD: `orden_guardar` guarda `costo_moneda` (sin costo en pesos ni precio); entra SOLO con `ordenada_recibir` (tasa del momento; sirve para borrador y ordenada). Cambiar la moneda del proveedor pasa a lo abierto (trigger). Corregir: `cotizacion_respuesta_cambiar`, `ordenada_editar` (ordenada: líneas, factura, llegada; recibida: solo factura y notas). Elegir archivos con `ElegirArchivo` (lib/ui.jsx): botón y arrastrar.
- **Conciliación, 606 y cierre de caja** (0024): la conciliación es un cotejo (ingresos y egresos con casillas; `conciliacion_marcar_varios` marca el grupo; `conciliacion_iniciar` devuelve `saldo_anterior`); las reposiciones de caja chica pagadas desde un banco salen en `vista_cuenta_movimientos` (tipo `caja_chica`). 606: gastos y compras guardan `rnc`, `ncf`, `ncf_fecha`, `tipo_gasto` (01–11) e `itbis` (en el gasto el ITBIS va DENTRO del monto; en la compra, aparte del costo); `dgii_606` separa `filas` (al TXT) de `pendientes` (sin NCF/RNC); SOLO el admin corrige con `fiscal_606_editar` (bitácora `fiscal_606_cambios`; el monto no se edita). Ley 32-23: 607 y 608 siguen en el menú (la exención para quien factura 100 % e-CF no está confirmada con la norma); con e-CF muestran un aviso. Cierre de caja: `caja_cuadre(fecha)` (ventas contado/crédito, cobros, NC; esperado en efectivo · transferencia (+cheque y otro) · tarjeta · notas de crédito) → `caja_cerrar(fecha, contado, notas)` uno por día; `caja_cierre_anular` solo admin. Contabilidad del gasto: `_contabilizar` (0024) separa el ITBIS (Dr. gasto sin ITBIS + Dr. `itbis_compras` / Cr. caja o banco; «Compras de mercancía» no se separa); el resto de documentos sigue en `_contabilizar_0012`. Corregir el ITBIS de un gasto asentado = asiento `gasto_itbis` por la diferencia (uno por cambio de la bitácora); anular el gasto los reversa. El ITBIS de las compras (`entradas.itbis`) aún no se asienta (CxP no lo incluye).
- **Liquidación aduanal e ITBIS de compras** (0025): al recibir (`ordenada_recibir(orden, tasa, lineas, liquidacion)`) se cargan los datos del BL (bl, naviera, contenedores, DUA) y los montos de `entradas_liquidacion` (valor FOB, seguro, flete, otros impuestos = CIF; gravamen, selectivo, ITBIS de aduana, recargo, otros; acarreo, almacenaje, gestión, courier, otros, ITBIS locales). Costo de la pieza = precio × tasa × factor; factor como Expherto (0026, `_liq_gastos_reparto`): 1 + (total gastos − ITBIS de aduana) ÷ valor FOB de la liquidación (sin FOB, ÷ mercancía en RD$); el asiento sigue llevando al inventario todo menos los dos ITBIS, así que la suma de las piezas puede diferir de lo asentado. Lo que se le debe al proveedor es `entradas_costos.costo_proveedor` + `entradas.itbis` (`_monto_entrada`; CxP, pagos y 606 lo usan; NUNCA `costo_unitario`, que ya trae gastos). Compra local: `liquidacion` con `ncf` e `itbis_proveedor`. Asiento de la compra en `_contabilizar` (0025): Dr. inventario + ITBIS pagado / Cr. CxP, «Impuestos aduanales por pagar», «Fletes de importación por pagar», «Gastos de importación por pagar» (`_cc_importacion`, se crean solas). Se pagan con gastos de categoría «Pago de impuestos aduanales / de flete / de gastos de importación» (`_cc_gasto` los lleva al pasivo; `_gasto_paga_deuda`: no separan ITBIS). Corregir el ITBIS de la compra en el 606 = asiento `compra_itbis`. Pago a proveedor: Dr. CxP / Cr. banco (0025 corrigió el de 0014). La liquidación no se cambia después de recibir.
- **Toda compra se recibe** (0027): local o importada, entra SOLO con `ordenada_recibir(..., p_liquidacion)` y los datos de la factura OBLIGATORIOS: `factura`, `fecha_factura`, `dias_credito` (condiciones; 0 = contado), `descuento` (%); la local (DOP y proveedor no importado) además `ncf` de 13 caracteres (E + 12 dígitos, 0028) e `itbis_pct` (18, 16 o 0 = exento; la base calcula `entradas.itbis` = mercancía con descuento × %). Exige proveedor. El descuento baja el costo y lo que se debe (`costo_proveedor`); se guardan `entradas.descuento_pct`, `descuento`, `dias_credito`, `vence`; `vista_cxp` envejece desde `vence`.
- **Margen objetivo y precios** (0037): `piezas_costos.margen` es el margen OBJETIVO; el real = precio contra el último costo. Al recibir, si el costo sube el precio sube con su margen; si BAJA, el precio NO baja solo (queda el de hoy y la pieza sale en «Podrían bajar»), salvo margen/precio escrito por el admin. `margenes_revisar(tolerancia)` (bajo/alto, permiso `costos`), `margenes_resumen()` (aviso del inicio), `precios_ajustar(piezas, motivo)` SOLO admin, bitácora `precios_ajustes`/`_lineas`. `gastos_importacion_historial()` da el % de gastos de cada contenedor; la simulación (`compras/Simular.jsx`) no guarda nada.
- **e-CF** (0013): cola `ecf_envios` (trigger al crear factura/nota con E3x); datos del XML solo con `_ecf_datos`; resultados solo con `_ecf_resultado` (service_role desde la Edge Function `ecf`). XML, firma, cifrado y cliente DGII en `supabase/functions/_shared/ecf/*.ts` (puros; la web y `scripts/probar_ecf.mjs` los importan). `ecf_certificados` NUNCA lleva grants para la web. Los `.p12`/`.pfx` no se suben al repo.
- **Proforma** (0011): `proforma_guardar` / `proforma_convertir` (usa `conduce_crear`) / `proforma_anular`; no retiene.
- **Almacenes** (0029): `almacenes` (uno `principal` por empresa, se crea solo; alta/cambio SOLO con `almacen_guardar`, admin). Existencia por almacén en `existencias(pieza_id, almacen_id)`; `piezas.existencia/retenido` son el TOTAL. `_mover(..., p_almacen, p_pedido, p_traslado)` trabaja en un almacén (sin almacén = el principal); conduces, compras y devoluciones van al principal; `ajuste_registrar(..., p_almacen)`. Ubicación: la del principal es `piezas.ubicacion`, la de los demás `existencias.ubicacion`; se cambia con `ubicacion_cambiar`. `piezas_buscar` devuelve `almacenes` (jsonb).
- **Pedidos (PD) y transferencias** (0029, nombre 0033): el documento de VENTA es el PEDIDO (`pedidos`, PD-00001); «orden de compra» (OC) es SOLO de Compras (`entradas`), nunca usar OC para ventas. Opción `opciones.ordenes` (superusuario): el conduce sale SOLO de un pedido. `pedido_guardar` (borrador) → `pedido_aplicar` (aparta en el principal; lo que falta se aparta en el otro almacén y crea la transferencia `traslados` con el MISMO número, TR-00001; no deja pedir más de lo que hay) → `traslado_impresa` / `traslado_en_camino` (permiso `transferencias`) → `traslado_recibir` (`recibir_transferencias`: pasa la mercancía al principal, sigue apartada) → `pedido_conducir` (todo en el principal; llama a `conduce_crear`). Faltante: `traslado_editar` (solo baja) y luego `pedido_quitar`. `pedido_anular` suelta lo apartado y anula la transferencia no recibida. Bitácora `pedido_cambios`. En SQL la tabla es `traslados` porque `transferencias` es la de bancos.
- **Vendedores y comisiones** (0031): `vendedores` (con `usuario_id` opcional; alta/cambio SOLO con `vendedor_guardar`, admin). Cliente, orden, conduce y factura llevan `vendedor_id`: el del usuario que lo hace; si no es vendedor, el del cliente (triggers; la factura copia el del conduce). Comisión como Expherto: `com_contado`, cobro de crédito por días desde la factura (`com_0_30` … `com_121`), `com_tarjeta`; base sin ITBIS; reporte `comisiones(desde, hasta)` (admin o `finanzas`).
- **Migración desde Expherto** (0031): `codigo_origen` en piezas, clientes, proveedores y vendedores (recargar no duplica). SOLO el superusuario: `migrar_vendedores/_proveedores/_clientes/_piezas(p_empresa, filas)` (piezas con existencia y ubicación POR ALMACÉN; kardex «inicial» «Carga desde Expherto»; devuelven avisos; una fila mala no detiene la tanda) y `plataforma_reiniciar(p_empresa, slug)` (borra todo menos empresa, usuarios, almacenes, catálogo de cuentas y config fiscal). Archivo: `scripts/expherto_exportar.ps1` → `backup/migracion/expherto.json` (NUNCA al repo); ensayo `node scripts/probar_migracion.mjs`. Pantalla: Plataforma › Datos del sistema anterior.
- **Códigos e historial de Expherto** (0034): `piezas.codigo_alterno` = «Alterno» de Expherto (referencia sin sufijo) y `piezas.codigo_corto` = su «Código» (HD10073AR); el buscador encuentra por los dos (campo `codigo_corto` del superusuario). Marcas con la abreviatura de Expherto (`migrar_marcas`; el buscador muestra el código: HD, TY). `migrar_codigos` pone solo los códigos (no toca existencia). El tarjetero de Expherto está en `historial_anterior` (sin grants: SOLO `migrar_historial(p_empresa, filas, p_borrar)` del superusuario, que reemplaza, y `pieza_historial_anterior(pieza)` con saldo por almacén y total; costo y precio de compra solo con `costos`). La ficha lo muestra en pestañas (tarjetero, ventas con factura/precio/descuento/vendedor, compras, transferencias) junto con las transferencias TR/TA de este sistema (`inventario/HistorialFicha.jsx`).
- **Transferencias de abastecimiento** (0030): `traslados.tipo` = `venta` (TR, número de su pedido PD, sigue apartada para el pedido) o `abastecimiento` (TA, contador propio `abastecimiento`; la hace el almacén con `abastecimiento_crear(origen, destino, lineas, notas)`, aparta en el origen y al recibir queda LIBRE en el destino; `traslado_anular` solo para TA; en camino y recibir con cualquiera de los dos permisos). Número a mostrar: `_tr_doc()` / `vista_traslados.documento`. Bitácora de cada transferencia en `traslado_cambios` (`_tr_nota`).
- **Editar conduce** no facturado: solo `conduce_editar` (permiso `editar_conduces`), queda en `conduce_cambios`.
- **Menú:** cada opción de un módulo es su propia página; se declara en `web/src/lib/menu.js` y su ruta en `App.jsx`.
- Numeración consecutiva por empresa y sin huecos con `_siguiente()` (`contadores`).
- **Privilegios:** la migración quita todo a `anon`/`authenticated` y concede por columna. Cada migración nueva repite el patrón (Supabase da todo por defecto).
- Las fases van en orden y **se pregunta al usuario antes de pasar a la siguiente**. Aplicar SQL a producción siempre pide aprobación.

## Convenciones
- Calidad (0005): `-G` genuina, `-R` reemplazo, `-U` usada (obligatorio, rechaza contradicciones). Sin guion: termina en G = genuina; todo lo demás = reemplazo, salvo que se elija otra a mano. `calidadSugerida()` en `formato.js` repite la regla.
- Referencia única por empresa, exacta (`piezas_referencia_unica`): "60261-SWA-A00G" y "60261SWA-A00G" son distintas; el buscador trae las dos.
- Modelo combinado = fila de `modelos` con `incluye` (ids de modelos sencillos). `piezas_buscar` lo expande.
- Año: `anio_desde`–`anio_hasta`; sin año = sirve para todos.
- Disponible = existencia − retenido. "Con existencia" en el buscador = disponible > 0.
- Margen POR PIEZA (no hay margen global): `empresas.margen_modo` 'costo' (costo × (1+m)) o 'precio' (costo ÷ (1−m)); `_precio_de` / `_margen_de` (0006). En órdenes de compra la pieza queda con el costo de la última compra, su margen y el precio calculado. `_calculo_costo` (promedio) solo lo usan las rpc antiguas de entradas.
- Textos de error en español, para mostrarlos tal cual en pantalla. El aviso rojo es `MensajeError` (no llamarlo `Error`: tapa el `new Error()` de JavaScript).
- Impresión: clases `no-imprimir` / `solo-imprimir` (index.css). En la vista previa NO recargar la página para refrescar: se borra la base de ejemplo.
- **Formato genérico y neutro** (grises + acento casi negro `--color-acento` en `web/src/index.css`): se vende a cualquier empresa, no solo repuestos. El logo de cada empresa sale de `empresas.logo_path`. Sin emojis en pantalla; íconos de línea en `web/src/lib/Icono.jsx`.
- Acceso: Empresa (código = `empresas.slug`) + usuario + contraseña → en Supabase el correo es `<usuario>@<empresa>.local`.

## Estructura
```
supabase/migrations/0001_esquema.sql   empresas, usuarios y permisos, catálogo, piezas, kardex, entradas, conduces, facturas, historial, buscador, RLS
supabase/tests/_supabase_local.sql     imita roles y auth de Supabase para probar en local (NO se aplica en Supabase)
supabase/tests/verificar_fase1.sql     98 comprobaciones (permisos, retención, facturas, buscador, aislamiento entre empresas)
scripts/probar_local.mjs               corre migraciones + pruebas en PGlite (Postgres dentro de Node), todo en ROLLBACK
scripts/probar_semilla.mjs             comprueba que los datos de ejemplo de la vista previa cargan
supabase/seed/demo.sql                 datos de ejemplo SOLO para la vista previa (empresa ficticia, 4 usuarios, 24 piezas)
web/                                   React + Vite + Tailwind. Sin VITE_SUPABASE_URL corre en MODO DEMO
web/src/lib/demo.js                    MODO DEMO: las migraciones + demo.sql corren en el navegador (PGlite) con un cliente parecido al de Supabase (auth, from, rpc); RLS y permisos funcionan igual
web/src/lib/conexion.js                elige Supabase o demo; q() lanza errores ya traducidos al español
web/src/lib/sesion.jsx                 perfil, empresa y puede(...permisos)
web/src/lib/catalogo.js                marcas, modelos y nombres de usuarios en caché (refrescarCatalogo())
web/src/inventario/Buscador.jsx        una barra por dato, casillas de existencia, filtros en la dirección (?nombre=…)
web/src/inventario/Ficha.jsx           ficha: cantidades, retenida en conduces, ventas, kardex, costo y margen, historial
web/src/inventario/FormPieza.jsx       crear/editar: cada grupo según su permiso (datos, ubicación, precio)
web/src/inventario/Catalogo.jsx        marcas, modelos y modelos combinados
supabase/migrations/0002_…sql          calidad opcional, referencia única, empresas.campos + plataforma_campos, piezas_buscar con p_desde, piezas_importar
supabase/tests/verificar_fase3.sql     importar, campos del superusuario, calidad opcional, referencia única (20)
web/src/inventario/excelInventario.js  lector puro del Excel (encabezado en cualquier fila, columnas por nombre, años "2016-2020", avisos)
web/src/inventario/exportarInventario.js  leer celdas (exceljs) y exportar con el mismo formato de importación
web/src/inventario/Importar.jsx        archivo → vista previa con avisos → piezas_importar → resultado
web/src/Plataforma.jsx                 superusuario: empresas (alta) y campos por empresa
scripts/probar_importar.mjs            importa un archivo real (celdas en JSON) en un Postgres local y mide tiempos
supabase/migrations/0003_…sql          importar existencia y precio (admin)
supabase/migrations/0004_…sql          marcas con código + marca_unir; órdenes de compra (orden_guardar/enviar/descartar, vista_ordenes)
supabase/migrations/0005_…sql          calidad sin guion; costo y margen en la importación
supabase/migrations/0006_…sql          margen por pieza en la orden de compra (_precio_de); la pieza queda con el costo de la última compra
supabase/tests/verificar_compras.sql   marcas con código, unir, órdenes de compra (28)
web/src/compras/Ordenes.jsx · Orden.jsx  lista de órdenes y la orden (mismas barras de búsqueda que el inventario, Importar Excel: Referencia · Cantidad · Costo · Margen %, costo + margen → precio, enviar)
web/src/inventario/filtros.jsx         PanelFiltros + filtrosRpc: la búsqueda por barras ÚNICA; todo buscador de artículos nuevo debe usarla
supabase/migrations/0007_…sql          clientes_buscar (nombre, código, teléfono, RNC)
supabase/tests/verificar_ventas.sql    buscar clientes (7)
web/src/clientes/Clientes.jsx          cartera (buscar, crear, editar; FormCliente también se abre desde el conduce)
web/src/conduces/Conduces.jsx          lista por estado (por buscar, por facturar, facturados, anulados)
web/src/conduces/NuevoConduce.jsx      cliente de la cartera o nuevo + piezas con PanelFiltros (por defecto solo con existencia); conduce_crear retiene
web/src/conduces/Conduce.jsx           detalle: imprimir conduce, marcar buscado, facturar, anular
web/src/conduces/DocumentoConduce.jsx  conduce impreso según `empresas.plantilla_conduce` (0008): columnas y datos que elige el ADMIN de la empresa; lo apagado por el superusuario no sale
web/src/Configuracion.jsx              (admin) pestañas: Empresa (datos, cómo se calcula el margen) · Plantilla del conduce · Usuarios y permisos
web/src/usuarios/Usuarios.jsx          crear acceso (usuario sugerido, contraseña al azar, plantillas de permisos), editar permisos, contraseña, activar/desactivar
web/src/lib/permisos.js                catálogo PERMISOS (nombre, grupo, descripción) y PLANTILLAS (Ventas, Almacén…)
supabase/functions/usuarios/index.ts   Edge Function: crear (admin → su empresa; superusuario → empresa_id, primer admin) y clave. En la vista previa la imita demo.js (funcionUsuarios)
web/src/conduces/Factura.jsx · pdfFactura.js  factura desde la COPIA guardada: imprimir, PDF (jsPDF) y WhatsApp (teléfono: compartir el PDF; PC: descarga + wa.me con el mensaje)
supabase/migrations/0009_…sql          ajustes de inventario; finanzas: contado/crédito, cobros y adelantos, gastos, cuentas, transferencias, finanzas_resumen; permisos cobros/gastos/finanzas
supabase/tests/verificar_finanzas.sql  ajustes, crédito, cobros, vencidas, gastos, cuentas, resumen, aislamiento (48)
web/src/lib/menu.js                    módulos, grupos (submenú en cascada) y opciones del menú (con permisos)
web/src/inventario/PaginasInventario.jsx  agregar, importar y exportar como páginas
web/src/inventario/Ajustes.jsx · ElegirPieza.jsx  ajustes (lista, nuevo, detalle) y kardex general
supabase/migrations/0010_…sql          devoluciones, notas de crédito, bitácora/cierre/cotejos de clientes, editar conduce, plantilla de etiqueta, facturas.ncf
supabase/tests/verificar_devoluciones.sql  (53)
web/src/ventas/Devoluciones.jsx · NotasCredito.jsx  registrar/consultar devoluciones; notas de crédito y reporte mensual
web/src/clientes/Cliente.jsx · credito.jsx  ficha del cliente (cotejos, cierre, bitácora) y avisos de crédito
web/src/inventario/Etiqueta.jsx        etiqueta de la pieza (plantilla, Code 128, impresión por tamaño)
supabase/migrations/0011_fiscal.sql    opciones fiscales del superusuario, ITBIS, secuencias NCF/e-CF, 607/608, proformas, resumen sin ITBIS
supabase/tests/verificar_fiscal.sql    (56)
web/src/finanzas/Fiscal.jsx            secuencias, comprobantes emitidos, formatos 607 y 608 (TXT)
web/src/ventas/Proformas.jsx           proformas: lista, crear/cambiar, documento, convertir en conduce
supabase/migrations/0012_contabilidad.sql  catálogo de cuentas RD, asientos automáticos y manuales, cierre, balanza, mayor, cuadre
supabase/tests/verificar_contabilidad.sql  (71)
supabase/migrations/0016–0017          asientos de apertura (bancos con saldo inicial, caja chica) y cuenta_crear
supabase/migrations/0018_caja_chica_fondo.sql  caja chica como fondo fijo (apertura admin, cambiar fondo, reponer faltante); tests/verificar_caja_chica.sql (31)
supabase/migrations/0019_conciliacion_movimientos.sql  conciliación con vista_cuenta_movimientos (saldo al cierre, reutiliza la abierta); + pagos a proveedores en el saldo; tests/verificar_conciliacion.sql (9)
supabase/migrations/0020_cotizaciones.sql  proveedores completos, código del suplidor (piezas_proveedor), cotizaciones y respuestas; tests/verificar_cotizaciones.sql (25)
web/src/compras/Cotizacion.jsx · Proveedores.jsx · excelCotizacion.js  lista a cotizar, cotizaciones (Excel/WhatsApp, cargar respuesta, precios lado a lado), proveedores; botón «Administración» en Buscador.jsx
supabase/migrations/0021_backorder.sql  backorders por proveedor, adjudicar desde la cotización, cruce del packing list, orden ordenada; tests/verificar_backorder.sql (34)
supabase/migrations/0022_recibir_ordenada.sql  recibir la ordenada (tasa, último margen), compras de la pieza, buscador con a cotizar/backorder/en camino; tests/verificar_recibir.sql (24)
supabase/migrations/0023_compras_dolares_editar.sql  orden en dólares con tasa al dar entrada, corregir ordenada y precios de cotización, moneda del proveedor
web/src/compras/Recibir.jsx            recibir la ordenada (desde Orden.jsx) con liquidación aduanal (o NCF/ITBIS si es local) y LiquidacionVer; sección Compras en Ficha.jsx; filtro Compras en Buscador.jsx
supabase/migrations/0024_conciliacion_606_cierre_caja.sql  conciliación por lote (+ caja chica en el banco), datos y formato 606 con corrección del admin, cuadre y cierre de caja; tests/verificar_cierre_606.sql (43)
supabase/migrations/0025_liquidacion_importacion.sql  liquidación aduanal, costo con gastos, asiento de compra con ITBIS y pasivos de importación, CxP con lo del proveedor, pago a proveedor; tests/verificar_importacion.sql (21)
supabase/migrations/0026_gastos_como_expherto.sql  % de gastos de importación igual que Expherto (÷ valor FOB, con el ITBIS de gastos locales)
supabase/migrations/0027_recibir_toda_compra.sql  toda compra pasa por «Recibir orden de compra» con factura, condiciones, NCF, ITBIS y descuento
supabase/migrations/0028_ncf_itbis_compra.sql  compra local: NCF de 13 caracteres e ITBIS por porcentaje (18, 16, exento)
web/src/finanzas/CierreCaja.jsx        cuadre y cierre de caja del día (Ventas › Facturación) y cierres anteriores
web/src/clientes/CotejoClientes.jsx · archivoClientes.js  exportar la cartera y cotejarla con Excel/CSV/TXT de la DGII (solo avisa)
web/src/compras/Backorders.jsx         lista y detalle del backorder (pendiente/despachado, Excel del pendiente, cargar packing list → ordenada); «Enviar al backorder» en Cotizacion.jsx
supabase/migrations/0029_almacenes_ordenes_transferencias.sql  almacenes, existencia por almacén, pedidos de venta (PD) y transferencias (TR); tests/verificar_almacenes.sql (51, con 0030)
supabase/migrations/0030_transferencias_abastecimiento.sql  transferencias de abastecimiento (TA, numeración propia) y bitácora por transferencia
supabase/migrations/0031_vendedores_migracion.sql  vendedores y comisiones, código de Expherto, carga migrar_* y reinicio de empresa; tests/verificar_vendedores.sql (28)
supabase/migrations/0032_reiniciar_tablas_hijas.sql  el reinicio también vacía las tablas hijas sin empresa_id (conciliaciones_items)
supabase/migrations/0033_pedidos_venta.sql  el documento de venta es el PEDIDO (PD-00001): prefijo y textos de las funciones de 0029/0030
supabase/migrations/0034_codigos_historial_expherto.sql  código corto, marcas con abreviatura, historial (tarjetero) de Expherto; pruebas en verificar_vendedores.sql (38)
supabase/migrations/0035_cuenta_reusa_subcuenta.sql  caja o banco creado otra vez (p. ej. tras el reinicio) reutiliza su subcuenta del catálogo
supabase/migrations/0036_contabilidad_automatica.sql  asiento del inventario inicial, asientos de caja chica, cuadre con caja chica y CxP, avisos; pruebas en verificar_contabilidad.sql (82)
supabase/migrations/0038_margen_expherto.sql  migrar_piezas toma el «% de beneficio 1» de Expherto (campo margen) como margen objetivo; sin él, el del precio
supabase/migrations/0037_margen_objetivo_precios.sql  margen objetivo vs real, ajuste de precios con bitácora, el precio no baja solo al recibir, % de gastos por contenedor; tests/verificar_margenes.sql (25)
web/src/inventario/Margenes.jsx       Inventario › Precios: márgenes (por debajo / podrían bajar, ajustar), ajustes de precio, AvisoMargenes del inicio
web/src/compras/Simular.jsx            simular costos y precios de una orden antes de recibirla (% de gastos estimado, historial de contenedores)
web/src/inventario/HistorialFicha.jsx  ficha: transferencias de la pieza (TR/TA) e historial de Expherto en pestañas
web/src/ventas/Vendedores.jsx          vendedores (% de comisión, usuario) y reporte de comisiones
web/src/plataforma/Migracion.jsx       superusuario: cargar expherto.json por tandas (con avisos) y reiniciar la empresa
scripts/expherto_exportar.ps1 · probar_migracion.mjs  sacar los datos de Expherto (SQL Server local) y ensayar la carga en PGlite
web/src/ventas/Pedidos.jsx             pedidos (PD, /ventas/pedidos): lista, nueva/editar, detalle (aplicar, quitar piezas, generar conduce, anular, bitácora)
web/src/inventario/Transferencias.jsx  listas TR (/inventario/transferencias) y TA (/inventario/abastecimiento), nueva TA, detalle: imprimir con la ubicación del origen, sacar piezas, en camino, recibido, bitácora
web/src/inventario/ConfigAlmacenes.jsx · almacenes.jsx  Configuración › Almacenes; useAlmacenes y PorAlmacen (disponible por almacén)
supabase/migrations/0013_ecf.sql        e-CF: configuración, certificado cifrado, cola de envíos, datos del XML, recibidos, anulación de rangos
supabase/tests/verificar_ecf.sql       (38)
supabase/functions/_shared/ecf/        formato (URLs DGII, fechas, QR) · xml (ECF, RFCE, ARECF, ACECF, ANECF) · firma (XMLDSig, .p12, AES-GCM) · dgii (cliente) · servidor
supabase/functions/ecf/ · ecf-receptor/  Edge Functions: certificado, enviar, consultar, anular, aprobación · receptor público
scripts/probar_ecf.mjs                 XML, firma y verificación, cifrado, QR y cliente DGII simulado (41; corre con npm run probar)
web/src/finanzas/Ecf.jsx · timbre.js   preparación (lo que falta), envíos a la DGII (XML), recibidos; QR en factura y PDF
web/src/contabilidad/Contabilidad.jsx  diario, nuevo asiento, mayor, balanza, estado de resultados, balance general, catálogo, saldos iniciales, cierre
web/src/finanzas/                      Resumen/Reportes · Facturacion (facturar conduce, consultar facturas; en el menú va en Ventas, rutas /finanzas/…) · Cobros (cuentas por cobrar, estado de cuenta, cobros, recibo) · Gastos (gastos, caja y bancos) · VentanaFacturar
```

## Cómo probar
```
npm install          # una vez
npm run probar       # aplica las migraciones en un Postgres local y corre supabase/tests/verificar_*.sql
```
Después de cualquier cambio en la base: `npm run probar` (todas deben salir ok).

Vista previa de la web (sin Supabase, datos de ejemplo; se borran al recargar):
```
cd web && npm install && npx vite --port 5190
```
En la pantalla de entrada se elige con quién entrar (Administrador, Ventas, Almacén, Consulta).
