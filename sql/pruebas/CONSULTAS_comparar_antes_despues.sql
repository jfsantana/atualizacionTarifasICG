/* =====================================================================
   Archivo     : pruebas/CONSULTAS_comparar_antes_despues.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-22
   Objeto(s)   : Ninguno (solo consultas de lectura)
   Que hace    :
     Consultas para revisar a mano el resultado del proceso. Se cambia @Fecha (dia de la corrida).
       1. Datos de la corrida y de la temporada nueva.
       2. Resumen por tarifa: precios iguales/distintos frente a la temporada que estaba
          vigente el DIA ANTERIOR en el calendario (lo que tenia el ICG antes).
       3. Detalle de las filas distintas (antes vs despues, diferencia y por ciento).
       4. Precios de una tarifa habitacion por habitacion (@Tarifa).
       5. Calendario: dias por temporada de una tarifa alrededor de la fecha.
       6. Cuadre contra el log del proyecto (UPDATE_TARIFA_CALCULO).
   Depende de  : 001-008 y haber corrido el proceso en MODO REAL para @Fecha.
   Efectos     : Solo lee. No modifica nada.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -W -s"|" -f 65001 -i sql\pruebas\CONSULTAS_comparar_antes_despues.sql
   ===================================================================== */
SET NOCOUNT ON;
DECLARE @Fecha  date = '2026-12-22';   -- dia de la corrida
DECLARE @Tarifa int  = 20;             -- tarifa destino para el detalle (consulta 4 y 5)
DECLARE @tNueva int  = (SELECT IDTEMPORADA FROM TEMPORADASHOTEL WHERE DESCRIPCION = CONVERT(char(10), @Fecha, 23));

-- 1. Corrida y temporada nueva
SELECT TOP 1 IDEJECUCION, FECHA_OPERACION, DISPARO, MODO, ESTADO, COTIZACION, FECHA_COTIZACION, ORIGEN_COTIZACION, IDTEMPORADA
FROM UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha AND MODO = 'REAL' ORDER BY IDEJECUCION DESC;

-- Temporada que tenia cada tarifa el dia anterior (= "antes")
SELECT c.CODTARIFA, c.IDTEMPORADA INTO #antes
FROM TARIFASHOTELCALENDARIO c WHERE c.DIA = DATEADD(DAY, -1, @Fecha) AND c.CODCLIENTE = 0
  AND c.CODTARIFA IN (SELECT CODTARIFA_DESTINO FROM UPDATE_TARIFA_MAPEO WHERE ACTIVO = 1);

SELECT n.CODTARIFA, a.IDTEMPORADA AS temp_antes, n.CODARTICULO, n.CODHABITACION, n.TIPO, n.SUBTIPO,
       a.PRECIO AS precio_antes, n.PRECIO AS precio_despues
INTO #cmp
FROM PRECIOSHOTEL n
JOIN #antes t ON t.CODTARIFA = n.CODTARIFA
LEFT JOIN PRECIOSHOTEL a ON a.CODTARIFA = n.CODTARIFA AND a.IDTEMPORADA = t.IDTEMPORADA AND a.CODCLIENTE = n.CODCLIENTE
     AND a.IDRANGO = n.IDRANGO AND a.CODARTICULO = n.CODARTICULO AND a.CODHABITACION = n.CODHABITACION
     AND a.TIPO = n.TIPO AND a.SUBTIPO = n.SUBTIPO
WHERE n.IDTEMPORADA = @tNueva;

-- 2. Resumen por tarifa
SELECT x.CODTARIFA, LEFT(tf.DESCRIPCION, 28) AS tarifa, MAX(x.temp_antes) AS temp_antes, COUNT(*) AS filas,
       SUM(CASE WHEN x.precio_antes IS NULL THEN 1 ELSE 0 END) AS sin_antes,
       SUM(CASE WHEN ABS(x.precio_antes - x.precio_despues) < 0.0001 THEN 1 ELSE 0 END) AS iguales,
       SUM(CASE WHEN x.precio_antes IS NOT NULL AND ABS(x.precio_antes - x.precio_despues) >= 0.0001 THEN 1 ELSE 0 END) AS distintas
FROM #cmp x JOIN TARIFASHOTEL tf ON tf.CODTARIFA = x.CODTARIFA
GROUP BY x.CODTARIFA, tf.DESCRIPCION ORDER BY x.CODTARIFA;

-- 3. Detalle de las distintas
SELECT x.CODTARIFA, x.CODHABITACION AS hab, x.TIPO, x.SUBTIPO, x.precio_antes, x.precio_despues,
       x.precio_despues - x.precio_antes AS diferencia,
       CAST(100.0 * (x.precio_despues - x.precio_antes) / NULLIF(x.precio_antes, 0) AS decimal(9,2)) AS pct
FROM #cmp x WHERE x.precio_antes IS NOT NULL AND ABS(x.precio_antes - x.precio_despues) >= 0.0001
ORDER BY x.CODTARIFA, x.CODHABITACION, x.TIPO, x.SUBTIPO;

-- 4. Una tarifa habitacion por habitacion
SELECT x.CODHABITACION AS hab, LEFT(ar.DESCRIPCION, 30) AS habitacion, x.precio_antes, x.precio_despues
FROM #cmp x LEFT JOIN ARTICULOS ar ON ar.CODARTICULO = x.CODHABITACION
WHERE x.CODTARIFA = @Tarifa AND x.TIPO = 'H' ORDER BY x.CODHABITACION;

-- 5. Calendario de la tarifa: que temporada tiene cada tramo
SELECT IDTEMPORADA, MIN(DIA) AS desde, MAX(DIA) AS hasta, COUNT(*) AS dias
FROM TARIFASHOTELCALENDARIO WHERE CODTARIFA = @Tarifa AND CODCLIENTE = 0 AND DIA >= DATEADD(DAY, -3, @Fecha)
GROUP BY IDTEMPORADA ORDER BY MIN(DIA);

-- 6. Cuadre contra lo calculado en el log (debe dar 0 diferencias)
SELECT COUNT(*) AS filas_calculadas,
       SUM(CASE WHEN p.CODTARIFA IS NULL OR ABS(p.PRECIO - c.PRECIO_BS) >= 0.00005 THEN 1 ELSE 0 END) AS diferencias
FROM UPDATE_TARIFA_CALCULO c
JOIN UPDATE_TARIFA_EJECUCION e ON e.IDEJECUCION = c.IDEJECUCION
LEFT JOIN PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA_DESTINO AND p.IDTEMPORADA = @tNueva AND p.CODARTICULO = c.CODARTICULO
     AND p.CODHABITACION = c.CODHABITACION AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO AND p.CODCLIENTE = 0
WHERE e.IDEJECUCION = (SELECT MAX(IDEJECUCION) FROM UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha AND MODO = 'REAL' AND ESTADO IN ('OK','OK_CON_RESPALDO'));

DROP TABLE #antes, #cmp;
