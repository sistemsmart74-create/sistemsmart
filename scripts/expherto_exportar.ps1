# ════════════════════════════════════════════════════════════════════════════
# Saca de Expherto (SQL Server local, base restaurada del .bak) lo que se carga en AlmacenSmart:
# vendedores, proveedores, clientes y piezas con la existencia y la ubicación de cada almacén.
# Escribe backup/migracion/expherto.json (backup/ NUNCA va al repo: son datos reales).
# Se carga en Plataforma › Migración (superusuario), que llama migrar_* por partes.
#
#   powershell -ExecutionPolicy Bypass -File scripts\expherto_exportar.ps1
# ════════════════════════════════════════════════════════════════════════════
param(
  [string]$Servidor = 'np:\\.\pipe\MSSQL$SQLEXPRESS\sql\query',
  [string]$Base = 'Expherto',
  # Vendedores que pasan al sistema nuevo (código de Expherto): JOEL GERONIMO, MELFIS, KELVIN, EDWARD, LUIS BISONO.
  [string[]]$Vendedores = @('0033', '0017', '0028', '0013', '0027'),
  # Almacenes de Expherto → nombre en AlmacenSmart (01 Principal, 02 Haina = HERRERA).
  [hashtable]$Almacenes = @{ '01' = 'PRINCIPAL'; '02' = 'HERRERA' }
)
$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent $PSScriptRoot
$salida = Join-Path $raiz 'backup\migracion'
New-Item -ItemType Directory -Force $salida | Out-Null

$cn = New-Object System.Data.SqlClient.SqlConnection "Server=$Servidor;Database=$Base;Integrated Security=true;Connection Timeout=30"
$cn.Open()

function Leer-Json([string]$sql) {
  $cmd = $cn.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 600
  $r = $cmd.ExecuteReader(); $sb = New-Object System.Text.StringBuilder
  while ($r.Read()) { [void]$sb.Append($r.GetString(0)) }
  $r.Close()
  if ($sb.Length -eq 0) { return '[]' } else { return $sb.ToString() }
}
function Leer-Filas([string]$sql) {
  $cmd = $cn.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 600
  $t = New-Object System.Data.DataTable; $t.Load($cmd.ExecuteReader()); return ,$t
}

$lista = ($Vendedores | ForEach-Object { "'$_'" }) -join ','
$alm1 = ($Almacenes.Keys | ForEach-Object { "'$_'" }) -join ','
$casos = ($Almacenes.GetEnumerator() | ForEach-Object { "when '$($_.Key)' then '$($_.Value)'" }) -join ' '

Write-Host 'Vendedores…'
$vendedores = Leer-Json @"
select rtrim(vend_codigo) as codigo, rtrim(vend_nombre) as nombre, cast(1 as bit) as activo,
       isnull(vend_porciento_fco, 0) as com_contado, isnull(vend_porc_tarjeta, 0) as com_tarjeta,
       isnull(vend_porc_000_030, 0) as com_0_30, isnull(vend_porc_031_045, 0) as com_31_45,
       isnull(vend_porc_046_060, 0) as com_46_60, isnull(vend_porc_061_090, 0) as com_61_90,
       isnull(vend_porc_091_120, 0) as com_91_120, isnull(vend_porc_121_999, 0) as com_121
  from cc_vendedores where cia_codigo = 1 and vend_codigo in ($lista)
for json path, include_null_values
"@

Write-Host 'Proveedores…'
$proveedores = Leer-Json @"
select rtrim(data_codigo) as codigo, rtrim(data_nombre) as nombre, nullif(rtrim(rnc_codigo), '') as rnc,
       nullif(rtrim(concat_ws(' / ', nullif(rtrim(data_telefonos), ''), nullif(rtrim(data_celular), ''))), '') as telefono,
       nullif(rtrim(data_correo1), '') as correo,
       nullif(rtrim(concat_ws(', ', nullif(rtrim(data_direccion), ''), nullif(rtrim(data_sector), ''), nullif(rtrim(data_ciudad), ''))), '') as direccion,
       nullif(rtrim(data_contacto), '') as contacto, nullif(rtrim(data_pais), '') as pais,
       nullif(rtrim(cast(data_notas as nvarchar(max))), '') as notas, cast(case when data_estatus = 1 then 1 else 0 end as bit) as activo
  from suplidores where cia_codigo = 1
 order by data_codigo
for json path
"@

Write-Host 'Clientes…'
$clientes = Leer-Json @"
select rtrim(data_codigo) as codigo, rtrim(data_nombre) as nombre, nullif(rtrim(rnc_codigo), '') as rnc,
       nullif(rtrim(data_telefonos), '') as telefono, nullif(rtrim(data_celular), '') as whatsapp,
       nullif(rtrim(concat_ws(', ', nullif(rtrim(data_direccion), ''), nullif(rtrim(data_sector), ''), nullif(rtrim(data_ciudad), ''))), '') as direccion,
       nullif(rtrim(data_correo1), '') as correo, isnull(data_descuento, 0) as descuento, isnull(data_limite, 0) as limite,
       case when vend_codigo in ($lista) then rtrim(vend_codigo) end as vendedor,
       nullif(rtrim(cast(data_notas as nvarchar(max))), '') as notas, cast(case when data_estatus = 1 then 1 else 0 end as bit) as activo
  from clientes where cia_codigo = 1
 order by data_codigo
for json path
"@

Write-Host 'Piezas…'
# Piezas activas o con existencia en algún almacén. Calidad: 1 genuina, 2 reemplazo, 3 usada.
$piezas = Leer-Json @"
with ex as (
  select merc_codigo, alma_codigo, merc_existencia from if_mercancias_existencias where cia_codigo = 1 and alma_codigo in ($alm1)
)
select rtrim(m.merc_codigo) as codigo, rtrim(m.merc_referencia) as referencia, rtrim(m.merc_nombre) as nombre,
       case when ma.marc_nombre not like '%.%' then rtrim(ma.marc_nombre) end as marca,
       coalesce(nullif(rtrim(mm.mode_nombre), ''), nullif(rtrim(m.merc_referencia_reemplazo), '')) as modelo,
       case when m.merc_ano like '[12][0-9][0-9][0-9]%' then cast(left(m.merc_ano, 4) as int) end as anio_desde,
       case when m.merc_ano like '[12][0-9][0-9][0-9]-[12][0-9][0-9][0-9]%' then cast(substring(m.merc_ano, 6, 4) as int)
            when m.merc_ano like '[12][0-9][0-9][0-9]%' then cast(left(m.merc_ano, 4) as int) end as anio_hasta,
       case rtrim(m.cali_codigo) when '1' then 'genuina' when '2' then 'reemplazo' when '3' then 'usada' end as calidad,
       cast(isnull(m.merc_importe_1, 0) as decimal(12,2)) as precio, cast(nullif(m.merc_costo, 0) as decimal(12,2)) as costo,
       -- «% de beneficio 1» de Expherto = margen objetivo de la pieza (0038); 0 = sin margen propio.
       cast(nullif(m.merc_porc_beneficio_1, 0) as decimal(8,2)) as margen,
       -- Como en la plantilla del inventario de Expherto: «Alterno» = referencia sin sufijo, «Codigo» = código corto (HD10073AR).
       nullif(rtrim(m.merc_ref_codigo), '') as codigo_alterno, nullif(rtrim(m.merc_codigo_barra), '') as codigo_corto,
       cast(case when m.merc_estatus = 1 then 1 else 0 end as bit) as activa,
       (select case e.alma_codigo $casos end as almacen, cast(e.merc_existencia as decimal(12,2)) as existencia,
               case e.alma_codigo when '01' then coalesce(nullif(rtrim(m.merc_ubicacion_01), ''), nullif(rtrim(m.merc_ubicacion), ''))
                                  when '02' then nullif(rtrim(m.merc_ubicacion_02), '') end as ubicacion
          from (select a.alma_codigo, isnull(x.merc_existencia, 0) as merc_existencia
                  from (values $( ($Almacenes.Keys | ForEach-Object { "('$_')" }) -join ',' )) a(alma_codigo)
                  left join ex x on x.merc_codigo = m.merc_codigo and x.alma_codigo = a.alma_codigo) e
         for json path, include_null_values) as almacenes
  from if_mercancias m
  left join if_marcas ma on ma.cia_codigo = m.cia_codigo and ma.marc_codigo = m.marc_codigo
  left join if_marcas_modelos mm on mm.cia_codigo = m.cia_codigo and mm.marc_codigo = m.marc_codigo and mm.mode_tipo = m.mode_tipo
 where m.cia_codigo = 1
   and (m.merc_estatus = 1 or exists (select 1 from ex where ex.merc_codigo = m.merc_codigo and ex.merc_existencia <> 0))
 order by m.merc_codigo
for json path
"@

Write-Host 'Marcas (abreviatura)…'
# La abreviatura de Expherto (marc_alias: HD = HONDA, TY = TOYOTA) solo si es más corta que el nombre.
$marcas = Leer-Json @"
select rtrim(marc_nombre) as nombre, upper(rtrim(marc_alias)) as codigo
  from if_marcas
 where cia_codigo = 1 and marc_nombre not like '%.%'
   and len(rtrim(marc_alias)) between 1 and 4 and len(rtrim(marc_alias)) < len(rtrim(marc_nombre))
 order by marc_codigo
for json path
"@

Write-Host 'Historial (tarjetero)…'
# Cada movimiento de las piezas que se cargan (las mismas del paso Piezas). Ventas (SIC = conduce) con
# la factura de la misma orden (precio, descuento, NCF); compras (FCN) con la factura del proveedor;
# transferencias (TME entrada / TMS salida) con origen y destino. Claves cortas para que el archivo pese
# menos: p pieza, f fecha, t tipo, d documento, a almacén, e entrada, s salida, pr precio, co costo,
# ds descuento %, x cliente/proveedor/nota, fa factura, ncf, v vendedor, o orden, de/al almacenes.
$historial = Leer-Json @"
with pz as (
  select m.merc_codigo from if_mercancias m
   where m.cia_codigo = 1
     and (m.merc_estatus = 1 or exists (select 1 from if_mercancias_existencias x where x.cia_codigo = 1 and x.merc_codigo = m.merc_codigo
                                          and x.alma_codigo in ($alm1) and x.merc_existencia <> 0))
), alm as (select alma_codigo, case alma_codigo $casos else upper(rtrim(alma_nombre)) end as nombre
             from if_almacenes where cia_codigo = 1)
select cast(i.merc_codigo as varchar(20)) as p, convert(char(10), i.tran_fecha, 23) as f, rtrim(i.tran_tipo) as t,
       rtrim(i.tran_codigo) as d, a.nombre as a,
       nullif(cast(i.merc_ecantidad as decimal(12,2)), 0) as e, nullif(cast(i.merc_scantidad as decimal(12,2)), 0) as s,
       coalesce(nullif(cast(fv.merc_precio as decimal(12,2)), 0), nullif(cast(i.merc_precio as decimal(12,2)), 0)) as pr,
       nullif(cast(i.merc_costo as decimal(12,2)), 0) as co,
       nullif(cast(fv.merc_porc_descuento as decimal(6,2)), 0) as ds,
       nullif(rtrim(coalesce(c.clie_nombre, case when i.tran_detalle not like '%REALIZADA EN FECHA%' and i.tran_detalle not like '...%' then i.tran_detalle end)), '') as x,
       nullif(rtrim(coalesce(fv.fact_codigo, cp.fact_codigo, df.fact_codigo)), '') as fa,
       nullif(rtrim(coalesce(fv.ncf_codigo, cp.ncf_codigo)), '') as ncf,
       nullif(rtrim(v.vend_nombre), '') as v,
       case when c.orig_codigo = 6 then nullif(rtrim(c.orig_numero), '') end as o,
       ao.nombre as de, ad.nombre as al
  from if_mercancias_inventario i
  join pz on pz.merc_codigo = i.merc_codigo
  left join alm a on a.alma_codigo = i.alma_codigo
  left join if_conduces c on i.tran_tipo = 'SIC' and c.cia_codigo = 1 and c.cond_codigo = i.tran_codigo
  left join cc_vendedores v on v.cia_codigo = 1 and v.vend_codigo = c.vend_codigo
  outer apply (select top 1 f.fact_codigo, f.ncf_codigo, fd.merc_precio, fd.merc_porc_descuento
                 from if_facturas f join if_facturas_detalle fd on fd.cia_codigo = f.cia_codigo and fd.fact_codigo = f.fact_codigo
                where c.orig_codigo = 6 and f.cia_codigo = 1 and f.orig_codigo = 6 and f.orig_numero = c.orig_numero
                  and fd.merc_codigo = i.merc_codigo and f.fact_estatus = 1) fv
  left join if_compras cp on i.tran_tipo = 'FCN' and cp.cia_codigo = 1 and cp.comp_codigo = i.tran_codigo
  left join if_devolucion_facturas df on i.tran_tipo = 'DFV' and df.cia_codigo = 1 and df.devo_codigo = i.tran_codigo
  left join if_transferencias tr on i.tran_tipo in ('TME','TMS') and tr.cia_codigo = 1 and tr.tran_codigo = i.tran_codigo
  left join alm ao on ao.alma_codigo = tr.alma_codigo_origen
  left join alm ad on ad.alma_codigo = tr.alma_codigo_destino
 where i.cia_codigo = 1
 order by i.merc_codigo, i.tran_fecha, i.tran_codigo
for json path
"@

# ── Datos raros (para revisar antes de cargar) ───────────────────────────────
Write-Host 'Revisando datos raros…'
$raros = New-Object System.Collections.ArrayList
$t = Leer-Filas "select rtrim(merc_referencia) ref, count(*) n, string_agg(rtrim(merc_codigo), ', ') codigos from if_mercancias where cia_codigo = 1 and (merc_estatus = 1 or merc_existencia <> 0) group by rtrim(merc_referencia) having count(*) > 1"
foreach ($f in $t.Rows) { [void]$raros.Add("Referencia repetida $($f.ref) ($($f.n) piezas: códigos $($f.codigos)); la segunda se carga con « #código»") }
$t = Leer-Filas "select count(*) n from if_mercancias_existencias where cia_codigo = 1 and alma_codigo in ($alm1) and merc_existencia < 0"
if ($t.Rows[0].n -gt 0) { [void]$raros.Add("$($t.Rows[0].n) existencia(s) negativa(s): se cargan en 0") }
$t = Leer-Filas "select count(*) n from if_mercancias where cia_codigo = 1 and merc_estatus = 1 and merc_costo > merc_importe_1 and merc_importe_1 > 0"
if ($t.Rows[0].n -gt 0) { [void]$raros.Add("$($t.Rows[0].n) pieza(s) activa(s) con el costo mayor que el precio") }
$t = Leer-Filas "select count(*) n from if_mercancias where cia_codigo = 1 and merc_estatus = 1 and isnull(merc_importe_1, 0) = 0"
if ($t.Rows[0].n -gt 0) { [void]$raros.Add("$($t.Rows[0].n) pieza(s) activa(s) sin precio") }
$t = Leer-Filas "select count(*) n, min(data_fecha) desde, max(data_fecha) hasta from recibos_cc where cia_codigo = 1 and (data_fecha > getdate() or data_fecha < '2000-01-01')"
if ($t.Rows[0].n -gt 0) { [void]$raros.Add("$($t.Rows[0].n) recibo(s) con fecha imposible ($(([datetime]$t.Rows[0].desde).ToString('yyyy-MM-dd')) a $(([datetime]$t.Rows[0].hasta).ToString('yyyy-MM-dd'))): se revisan al traer el historial") }
$t = Leer-Filas "select count(*) n from clientes where cia_codigo = 1 and data_descuento > 50"
if ($t.Rows[0].n -gt 0) { [void]$raros.Add("$($t.Rows[0].n) cliente(s) con descuento mayor de 50 %") }

$cn.Close()

$fecha = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
$avisos = ($raros | ForEach-Object { ConvertTo-Json ([string]$_) }) -join ','
$json = "{`"origen`":`"Expherto`",`"fecha`":`"$fecha`",`"avisos`":[$avisos],`"marcas`":$marcas,`"vendedores`":$vendedores,`"proveedores`":$proveedores,`"clientes`":$clientes,`"piezas`":$piezas,`"historial`":$historial}"
$archivo = Join-Path $salida 'expherto.json'
[IO.File]::WriteAllText($archivo, $json, (New-Object Text.UTF8Encoding $false))

# El resumen se saca sin el historial (son cientos de miles de filas).
$d = ($json.Substring(0, $json.IndexOf(',"historial":')) + '}') | ConvertFrom-Json
$nHist = ([regex]::Matches($historial, '"p":')).Count
Write-Host ("Listo: {0}" -f $archivo)
Write-Host ("  marcas {5} · vendedores {0} · proveedores {1} · clientes {2} ({3} con descuento) · piezas {4} · historial {6}" -f `
  $d.vendedores.Count, $d.proveedores.Count, $d.clientes.Count, ($d.clientes | Where-Object { $_.descuento -gt 0 }).Count, $d.piezas.Count, $d.marcas.Count, $nHist)
Write-Host '  Datos raros:'; $raros | ForEach-Object { Write-Host "   · $_" }
