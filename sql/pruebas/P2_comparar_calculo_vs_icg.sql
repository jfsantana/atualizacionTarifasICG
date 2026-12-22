/* =====================================================================
   Archivo     : pruebas/P2_comparar_calculo_vs_icg.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : Consulta de verificacion (no crea objetos)
   Que hace    :
     Compara lo que calculo GH_SP_TARIFAS_CALCULAR (tabla UPDATE_TARIFA_CALCULO) contra
     los precios que hoy tiene cargados el ICG para las tarifas destino, en la
     temporada que el calendario asigna a la fecha de la ejecucion.
     Es la prueba de aceptacion de la Fase 2: la diferencia debe ser cero.
     Solo es valida si el ICG fue cargado con la MISMA cotizacion que uso la ejecucion.
     Resultado 1: resumen por tarifa (iguales / distintos / solo en calculo / solo en ICG).
     Resultado 2: detalle de las filas distintas.
   Parametro   : @IdEjecucion (por defecto, la ultima ejecucion OK).
   Depende de  : 003_log.sql, 006_sp_calcular.sql (haber ejecutado el calculo)
   Efectos     : Solo lee. No escribe nada.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -W -s"|" -f 65001 -i sql\pruebas\P2_comparar_calculo_vs_icg.sql
   ===================================================================== */
SET NOCOUNT ON;

DECLARE @IdEjecucion int = (SELECT MAX(IDEJECUCION) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE ESTADO IN ('OK','OK_CON_RESPALDO'));
DECLARE @fecha date      = (SELECT FECHA_OPERACION FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @IdEjecucion);

SELECT @IdEjecucion AS ejecucion, @fecha AS fecha_operacion,
       (SELECT COTIZACION FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @IdEjecucion) AS cotizacion;

;WITH icg AS (
    SELECT c.CODTARIFA AS dest, p.CODHABITACION, p.CODARTICULO, p.TIPO, p.SUBTIPO, p.PRECIO
    FROM   dbo.TARIFASHOTELCALENDARIO c
    JOIN   dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA AND p.IDTEMPORADA = c.IDTEMPORADA
    WHERE  c.DIA = @fecha AND c.CODCLIENTE = 0 AND p.TIPO IN ('H','S')
      AND  c.CODTARIFA IN (SELECT CODTARIFA_DESTINO FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = @IdEjecucion)
), calc AS (
    SELECT CODTARIFA_DESTINO AS dest, CODHABITACION, CODARTICULO, TIPO, SUBTIPO, PRECIO_BS
    FROM   dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = @IdEjecucion
), cmp AS (
    SELECT COALESCE(c.dest, i.dest) AS dest, COALESCE(c.CODHABITACION, i.CODHABITACION) AS hab,
           COALESCE(c.CODARTICULO, i.CODARTICULO) AS art, COALESCE(c.TIPO, i.TIPO) AS tipo,
           COALESCE(c.SUBTIPO, i.SUBTIPO) AS subtipo, c.PRECIO_BS AS bs_calculado, i.PRECIO AS bs_icg
    FROM calc c FULL JOIN icg i ON i.dest = c.dest AND i.CODHABITACION = c.CODHABITACION
         AND i.CODARTICULO = c.CODARTICULO AND i.TIPO = c.TIPO AND i.SUBTIPO = c.SUBTIPO
)
SELECT dest AS tarifa_destino,
       SUM(CASE WHEN bs_calculado IS NOT NULL AND bs_icg IS NOT NULL AND ABS(bs_calculado - bs_icg) < 0.01 THEN 1 ELSE 0 END) AS iguales,
       SUM(CASE WHEN bs_calculado IS NOT NULL AND bs_icg IS NOT NULL AND ABS(bs_calculado - bs_icg) >= 0.01 THEN 1 ELSE 0 END) AS distintos,
       SUM(CASE WHEN bs_calculado IS NOT NULL AND bs_icg IS NULL THEN 1 ELSE 0 END) AS solo_calculo,
       SUM(CASE WHEN bs_calculado IS NULL AND bs_icg IS NOT NULL THEN 1 ELSE 0 END) AS solo_icg
INTO   #resumen
FROM   cmp GROUP BY dest;

SELECT * FROM #resumen ORDER BY tarifa_destino;
SELECT SUM(iguales) AS iguales, SUM(distintos) AS distintos, SUM(solo_calculo) AS solo_calculo, SUM(solo_icg) AS solo_icg FROM #resumen;

-- Detalle de las filas distintas
;WITH icg AS (
    SELECT c.CODTARIFA AS dest, p.CODHABITACION, p.CODARTICULO, p.TIPO, p.SUBTIPO, p.PRECIO
    FROM   dbo.TARIFASHOTELCALENDARIO c
    JOIN   dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA AND p.IDTEMPORADA = c.IDTEMPORADA
    WHERE  c.DIA = @fecha AND c.CODCLIENTE = 0 AND p.TIPO IN ('H','S')
)
SELECT k.CODTARIFA_BASE AS base, k.CODTARIFA_DESTINO AS destino, k.CODHABITACION AS hab, k.TIPO, k.SUBTIPO,
       k.PRECIO_USD AS usd_base, k.PRECIO_BS AS bs_calculado, i.PRECIO AS bs_icg,
       ROUND(i.PRECIO / NULLIF(k.COTIZACION, 0), 4) AS usd_implicito_en_icg
FROM   dbo.UPDATE_TARIFA_CALCULO k
JOIN   icg i ON i.dest = k.CODTARIFA_DESTINO AND i.CODHABITACION = k.CODHABITACION AND i.CODARTICULO = k.CODARTICULO
           AND i.TIPO = k.TIPO AND i.SUBTIPO = k.SUBTIPO
WHERE  k.IDEJECUCION = @IdEjecucion AND ABS(k.PRECIO_BS - i.PRECIO) >= 0.01
ORDER BY k.CODTARIFA_DESTINO, k.CODHABITACION, k.TIPO, k.SUBTIPO;
