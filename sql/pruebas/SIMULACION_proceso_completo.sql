/* =====================================================================
   Archivo     : pruebas/SIMULACION_proceso_completo.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : Simulacion de solo lectura del proceso completo (no crea ni modifica objetos)

   QUE HACE
     Muestra, paso a paso y SIN ESCRIBIR NADA, lo que haria el proceso diario si se
     ejecutara hoy en modo REAL. Sirve para revisar los datos con el negocio y con el
     consultor del ICG ANTES de construir el procedimiento que escribe.
     Cada SECCION es un SELECT (o varios) que se puede discutir por separado.
     Fecha de simulacion: 2026-12-21 (la replica no se actualiza; se usa ese dia de ejemplo).

   SECCIONES
     0  Parametros y supuestos
     1  Cotizacion del dia
     2  Tarifas base en USD x cotizacion = precio en bolivares (por tarifa y habitacion)
     3  Validacion del mapeo (que tarifas entran y cuales se excluyen, y por que)
     4  Comparacion con lo que hoy tiene cargado el ICG
     5  INSERT 1: la temporada del dia (TEMPORADASHOTEL)
     6  INSERT 2: liga tarifa-temporada (TARIFASHOTELTEMPORADAS)
     7  INSERT 3: precios (PRECIOSHOTEL), estructura completa
     8  Calendario (TARIFASHOTELCALENDARIO): dias que se actualizan y dias que se insertan
     8e Calendario por defecto (TARIFASHOTELCALENDARIODEFECTO): se llena al asignar una temporada
     9  Verificaciones de integridad y resumen de lo que se escribiria
     10 Lo que NO se toca

   PREGUNTAS PARA EL CONSULTOR DEL ICG (ver cada seccion)
     A1  Seccion 8: la temporada nueva reemplaza en el calendario a las anteriores desde hoy
         (hoy hay dias hasta 2027-02-28 asignados a la temporada manual 4857). Es correcto?
     A4  Secciones 5-8e: son estas las unicas tablas que hay que llenar al crear una temporada?
         (se desconoce el uso de TARIFASHOTELCALENDARIODEFECTO y de las filas TIPO R)
     A8  Seccion 7: que significa TIPO='R' (articulo 1) y debe copiarse con valor 0?
     A9  Seccion 9: ~1.500 filas nuevas por dia en PRECIOSHOTEL son un problema para los
         triggers *_CHANGE o la sincronizacion?
     A10 Que temporada toma una reserva a las 23:50 (el proceso corre a las 00:01)?
     A12 Seccion 5: IDTEMPORADA = MAX+1 es seguro (no hay identity)? Colores de la temporada?
     A13 Seccion 8: IDRANGO 6 cubre hasta 2050; se asigna siempre ese rango?

   Depende de  : 001-005 (configuracion, mapeo, vista de precios base)
   Efectos     : SOLO LEE. Usa tablas temporales; no escribe en el ICG ni en las tablas UPDATE_TARIFA_*.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -W -s"|" -f 65001 -i sql\pruebas\SIMULACION_proceso_completo.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;

DECLARE @Fecha date = '2026-12-21';          -- <<< dia que se simula

---------------------------------------------------------------------------
-- 0. PARAMETROS Y SUPUESTOS
---------------------------------------------------------------------------
DECLARE @codMoneda int  = (SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'CODMONEDA_COTIZACION');
DECLARE @tempBase  int  = (SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'TEMPORADA_BASE_USD');
DECLARE @meses     int  = (SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MESES_CALENDARIO');
DECLARE @dec       int  = (SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'DECIMALES_PRECIO');
DECLARE @codCliente int = (SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'CODCLIENTE');
DECLARE @idRango   int  = (SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'IDRANGO');
DECLARE @fechaFin  date = DATEADD(MONTH, @meses, @Fecha);
DECLARE @desc      nvarchar(70) = CONVERT(nvarchar(10), @Fecha, 23);   -- AAAA-MM-DD

SELECT N'0. PARAMETROS' AS seccion, @Fecha AS fecha_simulada, @codMoneda AS moneda_cotizacion, @tempBase AS temporada_base_usd,
       @meses AS meses_calendario, @fechaFin AS calendario_hasta, @dec AS decimales, @codCliente AS codcliente, @idRango AS idrango,
       @desc AS nombre_temporada;

---------------------------------------------------------------------------
-- 1. COTIZACION DEL DIA
---------------------------------------------------------------------------
DECLARE @cot decimal(18,6), @cotFecha date, @cotPrev decimal(18,6);
SELECT TOP (1) @cotFecha = CAST(FECHA AS date), @cot = CAST(COTIZACION AS decimal(18,6))
FROM   dbo.COTIZACIONES WHERE CODMONEDA = @codMoneda AND COTIZACION > 0 AND FECHA < DATEADD(DAY, 1, CAST(@Fecha AS datetime))
ORDER BY FECHA DESC;
SELECT TOP (1) @cotPrev = CAST(COTIZACION AS decimal(18,6))
FROM   dbo.COTIZACIONES WHERE CODMONEDA = @codMoneda AND COTIZACION > 0 AND FECHA < CAST(@cotFecha AS datetime)
ORDER BY FECHA DESC;

SELECT N'1. COTIZACION' AS seccion, @cot AS cotizacion_usada, @cotFecha AS fecha_cotizacion,
       CASE WHEN @cotFecha = @Fecha THEN 'DIA' ELSE 'RESPALDO' END AS origen,
       @cotPrev AS cotizacion_anterior,
       CAST(ABS(@cot - @cotPrev) / @cotPrev * 100 AS decimal(9,4)) AS variacion_pct;

SELECT N'1b. ULTIMAS COTIZACIONES' AS seccion, CAST(FECHA AS date) AS fecha, COTIZACION
FROM   dbo.COTIZACIONES WHERE CODMONEDA = @codMoneda AND FECHA <= CAST(@Fecha AS datetime) AND FECHA >= DATEADD(DAY, -7, CAST(@Fecha AS datetime))
ORDER BY FECHA DESC;

---------------------------------------------------------------------------
-- Preparacion (tablas temporales, no persistentes): mapeo valido y habitaciones
---------------------------------------------------------------------------
CREATE TABLE #motivo (CODTARIFA_BASE int, CODTARIFA_DESTINO int NULL, CODHABITACION int NULL, MOTIVO nvarchar(300));
CREATE TABLE #mapa   (CODTARIFA_BASE int PRIMARY KEY, CODTARIFA_DESTINO int NOT NULL);
CREATE TABLE #hab    (CODTARIFA_BASE int, CODTARIFA_DESTINO int, HAB_BASE int, HAB_DESTINO int);

INSERT #mapa SELECT CODTARIFA_BASE, CODTARIFA_DESTINO FROM dbo.UPDATE_TARIFA_MAPEO WHERE ACTIVO = 1 AND CODTARIFA_DESTINO IS NOT NULL;

INSERT #motivo SELECT m.CODTARIFA_BASE, m.CODTARIFA_DESTINO, NULL, N'La tarifa destino no existe en TARIFASHOTEL'
FROM #mapa m WHERE NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTEL t WHERE t.CODTARIFA = m.CODTARIFA_DESTINO);
DELETE m FROM #mapa m WHERE NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTEL t WHERE t.CODTARIFA = m.CODTARIFA_DESTINO);

INSERT #motivo SELECT m.CODTARIFA_BASE, m.CODTARIFA_DESTINO, NULL, N'La tarifa base no tiene precios de habitacion mayores que cero'
FROM #mapa m WHERE NOT EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b WHERE b.CODTARIFA_BASE = m.CODTARIFA_BASE AND b.TIPO = N'H' AND b.PRECIO_USD > 0);
DELETE m FROM #mapa m WHERE NOT EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b WHERE b.CODTARIFA_BASE = m.CODTARIFA_BASE AND b.TIPO = N'H' AND b.PRECIO_USD > 0);

INSERT #hab SELECT DISTINCT m.CODTARIFA_BASE, m.CODTARIFA_DESTINO, b.CODHABITACION, ISNULL(h.CODHAB_DESTINO, b.CODHABITACION)
FROM #mapa m JOIN dbo.GH_V_PRECIOS_BASE b ON b.CODTARIFA_BASE = m.CODTARIFA_BASE AND b.TIPO = N'H'
LEFT JOIN dbo.UPDATE_TARIFA_MAPEO_HAB h ON h.CODHAB_BASE = b.CODHABITACION AND h.ACTIVO = 1;

INSERT #motivo SELECT x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_BASE, N'Habitacion con precio 0 en la tarifa base'
FROM #hab x WHERE EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b WHERE b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE AND b.TIPO = N'H' AND b.PRECIO_USD <= 0);
DELETE x FROM #hab x WHERE EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b WHERE b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE AND b.TIPO = N'H' AND b.PRECIO_USD <= 0);

INSERT #motivo SELECT x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_DESTINO, N'La habitacion no existe en ARTICULOSHABITACIONES'
FROM #hab x WHERE NOT EXISTS (SELECT 1 FROM dbo.ARTICULOSHABITACIONES a WHERE a.CODARTICULO = x.HAB_DESTINO);
DELETE x FROM #hab x WHERE NOT EXISTS (SELECT 1 FROM dbo.ARTICULOSHABITACIONES a WHERE a.CODARTICULO = x.HAB_DESTINO);

INSERT #motivo SELECT x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_DESTINO, N'La habitacion no esta asociada a la tarifa destino (TARIFASHOTELARTICULOS)'
FROM #hab x WHERE NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELARTICULOS ta WHERE ta.CODTARIFA = x.CODTARIFA_DESTINO AND ta.CODARTICULO = x.HAB_DESTINO AND ta.TIPO = N'H');
DELETE x FROM #hab x WHERE NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELARTICULOS ta WHERE ta.CODTARIFA = x.CODTARIFA_DESTINO AND ta.CODARTICULO = x.HAB_DESTINO AND ta.TIPO = N'H');

---------------------------------------------------------------------------
-- 2. TARIFAS BASE (USD) x COTIZACION = PRECIO EN BOLIVARES
--    Solo precio de habitacion (TIPO H). El pax adicional va en la seccion 7.
---------------------------------------------------------------------------
SELECT N'2. BASE x COTIZACION (habitaciones)' AS seccion,
       x.CODTARIFA_BASE AS base, tb.DESCRIPCION AS nombre_base,
       x.CODTARIFA_DESTINO AS destino, td.DESCRIPCION AS nombre_destino,
       x.HAB_BASE AS hab_base, x.HAB_DESTINO AS hab_destino, a.DESCRIPCION AS habitacion,
       CAST(b.PRECIO_USD AS decimal(18,4)) AS precio_usd, @cot AS cotizacion,
       ROUND(CAST(b.PRECIO_USD AS decimal(18,6)) * @cot, @dec) AS precio_bs
FROM   #hab x
JOIN   dbo.GH_V_PRECIOS_BASE b ON b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE AND b.TIPO = N'H'
JOIN   dbo.TARIFASHOTEL tb ON tb.CODTARIFA = x.CODTARIFA_BASE
JOIN   dbo.TARIFASHOTEL td ON td.CODTARIFA = x.CODTARIFA_DESTINO
JOIN   dbo.ARTICULOS a ON a.CODARTICULO = x.HAB_DESTINO
ORDER BY x.CODTARIFA_DESTINO, x.HAB_DESTINO;

SELECT N'2b. PAX ADICIONAL (igual en todas las tarifas)' AS seccion, b.TIPO, b.SUBTIPO, b.CODARTICULO,
       MIN(b.PRECIO_USD) AS usd_min, MAX(b.PRECIO_USD) AS usd_max,
       ROUND(CAST(MAX(b.PRECIO_USD) AS decimal(18,6)) * @cot, @dec) AS bs_max, COUNT(*) AS filas
FROM   #hab x JOIN dbo.GH_V_PRECIOS_BASE b ON b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE AND b.TIPO = N'S'
GROUP BY b.TIPO, b.SUBTIPO, b.CODARTICULO ORDER BY b.SUBTIPO, b.CODARTICULO;

---------------------------------------------------------------------------
-- 3. VALIDACION DEL MAPEO
---------------------------------------------------------------------------
SELECT N'3. MAPEO Y VALIDACION' AS seccion, m.CODTARIFA_BASE AS base, tb.DESCRIPCION AS nombre_base,
       m.CODTARIFA_DESTINO AS destino, td.DESCRIPCION AS nombre_destino, m.ACTIVO,
       CASE WHEN m.ACTIVO = 0 THEN 'EXCLUIDA'
            WHEN EXISTS (SELECT 1 FROM #motivo q WHERE q.CODTARIFA_BASE = m.CODTARIFA_BASE AND q.CODHABITACION IS NULL) THEN 'EXCLUIDA'
            ELSE 'VALIDA' END AS estado,
       COALESCE((SELECT TOP 1 q.MOTIVO FROM #motivo q WHERE q.CODTARIFA_BASE = m.CODTARIFA_BASE AND q.CODHABITACION IS NULL), m.NOTAS) AS motivo_o_nota,
       (SELECT COUNT(*) FROM #hab h WHERE h.CODTARIFA_BASE = m.CODTARIFA_BASE) AS habitaciones
FROM   dbo.UPDATE_TARIFA_MAPEO m
JOIN   dbo.TARIFASHOTEL tb ON tb.CODTARIFA = m.CODTARIFA_BASE
LEFT JOIN dbo.TARIFASHOTEL td ON td.CODTARIFA = m.CODTARIFA_DESTINO
ORDER BY m.CODTARIFA_BASE;

SELECT N'3b. HABITACIONES EXCLUIDAS' AS seccion, * FROM #motivo WHERE CODHABITACION IS NOT NULL;
SELECT N'3c. TARIFAS DESTINO SIN BASE (siguen manuales)' AS seccion, t.CODTARIFA, t.DESCRIPCION
FROM   dbo.TARIFASHOTEL t
WHERE  t.CODTARIFA BETWEEN 20 AND 54
  AND  NOT EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_MAPEO m WHERE m.CODTARIFA_DESTINO = t.CODTARIFA AND m.ACTIVO = 1)
ORDER BY t.CODTARIFA;

---------------------------------------------------------------------------
-- Filas planeadas de PRECIOSHOTEL (estructura completa) para las secciones 4, 7 y 9
--   H (habitacion) y S (pax adicional): USD x cotizacion.  R: se copia de la base (valor 0).
---------------------------------------------------------------------------
DECLARE @idNueva int = ISNULL((SELECT TOP 1 IDTEMPORADA FROM dbo.TEMPORADASHOTEL WHERE LTRIM(RTRIM(DESCRIPCION)) = @desc ORDER BY IDTEMPORADA),
                               (SELECT MAX(IDTEMPORADA) FROM dbo.TEMPORADASHOTEL) + 1);
DECLARE @temporadaExiste bit = CASE WHEN EXISTS (SELECT 1 FROM dbo.TEMPORADASHOTEL WHERE LTRIM(RTRIM(DESCRIPCION)) = @desc) THEN 1 ELSE 0 END;

CREATE TABLE #fila (CODTARIFA int, IDTEMPORADA int, CODARTICULO int, CODCLIENTE int, IDRANGO int, PRECIO decimal(18,4),
                    CODHABITACION int, TIPO nvarchar(1) COLLATE Latin1_General_CS_AI, SUBTIPO smallint,
                    CODTARIFA_BASE int, PRECIO_USD decimal(18,4));

INSERT #fila (CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, PRECIO, CODHABITACION, TIPO, SUBTIPO, CODTARIFA_BASE, PRECIO_USD)
SELECT x.CODTARIFA_DESTINO, @idNueva,
       CASE WHEN p.TIPO = N'H' THEN x.HAB_DESTINO ELSE p.CODARTICULO END,
       @codCliente, @idRango,
       CASE WHEN p.TIPO = N'R' THEN CAST(p.PRECIO AS decimal(18,4)) ELSE ROUND(CAST(p.PRECIO AS decimal(18,6)) * @cot, @dec) END,
       x.HAB_DESTINO, p.TIPO, p.SUBTIPO, x.CODTARIFA_BASE, CAST(p.PRECIO AS decimal(18,4))
FROM   #hab x
JOIN   dbo.PRECIOSHOTEL p ON p.CODTARIFA = x.CODTARIFA_BASE AND p.IDTEMPORADA = @tempBase AND p.CODHABITACION = x.HAB_BASE
WHERE  p.TIPO IN (N'H', N'S') OR (p.TIPO = N'R' AND p.CODARTICULO = 1);     -- R: solo el articulo 1 (el 2660 'Desayuno Inc' no existe en el destino)

---------------------------------------------------------------------------
-- 4. COMPARACION CON LO QUE HOY TIENE CARGADO EL ICG (temporada vigente ese dia en el calendario)
---------------------------------------------------------------------------
;WITH icg AS (
    SELECT c.CODTARIFA, c.IDTEMPORADA, p.CODHABITACION, p.CODARTICULO, p.TIPO, p.SUBTIPO, p.PRECIO
    FROM   dbo.TARIFASHOTELCALENDARIO c
    JOIN   dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA AND p.IDTEMPORADA = c.IDTEMPORADA
    WHERE  c.DIA = @Fecha AND c.CODCLIENTE = @codCliente AND p.TIPO IN (N'H', N'S')
      AND  c.CODTARIFA IN (SELECT CODTARIFA_DESTINO FROM #mapa)
)
SELECT N'4. COMPARACION CON EL ICG (precio vigente hoy)' AS seccion, f.CODTARIFA AS destino, MAX(i.IDTEMPORADA) AS temporada_vigente_hoy,
       SUM(CASE WHEN ABS(f.PRECIO - i.PRECIO) < 0.01 THEN 1 ELSE 0 END) AS iguales,
       SUM(CASE WHEN ABS(f.PRECIO - i.PRECIO) >= 0.01 THEN 1 ELSE 0 END) AS distintos
FROM   #fila f
JOIN   icg i ON i.CODTARIFA = f.CODTARIFA AND i.CODHABITACION = f.CODHABITACION AND i.CODARTICULO = f.CODARTICULO AND i.TIPO = f.TIPO AND i.SUBTIPO = f.SUBTIPO
WHERE  f.TIPO IN (N'H', N'S')
GROUP BY f.CODTARIFA ORDER BY f.CODTARIFA;

;WITH icg AS (
    SELECT c.CODTARIFA, p.CODHABITACION, p.CODARTICULO, p.TIPO, p.SUBTIPO, p.PRECIO
    FROM   dbo.TARIFASHOTELCALENDARIO c
    JOIN   dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA AND p.IDTEMPORADA = c.IDTEMPORADA
    WHERE  c.DIA = @Fecha AND c.CODCLIENTE = @codCliente AND p.TIPO IN (N'H', N'S')
)
SELECT N'4b. FILAS DISTINTAS (decidir cual precio en USD es el correcto)' AS seccion, f.CODTARIFA_BASE AS base, f.CODTARIFA AS destino, f.CODHABITACION AS hab, f.TIPO, f.SUBTIPO,
       f.PRECIO_USD AS usd_en_base, ROUND(i.PRECIO / NULLIF(@cot, 0), 4) AS usd_implicito_en_icg, f.PRECIO AS bs_calculado, i.PRECIO AS bs_cargado_hoy
FROM   #fila f
JOIN   icg i ON i.CODTARIFA = f.CODTARIFA AND i.CODHABITACION = f.CODHABITACION AND i.CODARTICULO = f.CODARTICULO AND i.TIPO = f.TIPO AND i.SUBTIPO = f.SUBTIPO
WHERE  f.TIPO IN (N'H', N'S') AND ABS(f.PRECIO - i.PRECIO) >= 0.01
ORDER BY f.CODTARIFA, f.CODHABITACION;

---------------------------------------------------------------------------
-- 5. INSERT 1: LA TEMPORADA DEL DIA  (TEMPORADASHOTEL)
---------------------------------------------------------------------------
SELECT N'5. TEMPORADA DEL DIA' AS seccion, @idNueva AS idtemporada_nuevo, @desc AS descripcion,
       16777215 AS colorfondo, 0 AS colortexto,
       CASE WHEN @temporadaExiste = 1 THEN 'YA EXISTE: se reutiliza (no se inserta)' ELSE 'SE INSERTA' END AS accion,
       (SELECT MAX(IDTEMPORADA) FROM dbo.TEMPORADASHOTEL) AS max_idtemporada_actual;

SELECT N'5b. SENTENCIA' AS seccion,
       CONCAT(N'INSERT INTO TEMPORADASHOTEL (IDTEMPORADA, DESCRIPCION, COLORFONDO, COLORTEXTO) VALUES (', @idNueva, N', ''', @desc, N''', 16777215, 0);') AS sentencia;

SELECT N'5c. ULTIMAS TEMPORADAS (para comparar el estilo)' AS seccion, IDTEMPORADA, DESCRIPCION, COLORFONDO, COLORTEXTO
FROM   dbo.TEMPORADASHOTEL WHERE IDTEMPORADA >= (SELECT MAX(IDTEMPORADA) - 5 FROM dbo.TEMPORADASHOTEL) ORDER BY IDTEMPORADA;

---------------------------------------------------------------------------
-- 6. INSERT 2: LIGA TARIFA-TEMPORADA  (TARIFASHOTELTEMPORADAS), una fila por tarifa destino
---------------------------------------------------------------------------
SELECT N'6. TARIFASHOTELTEMPORADAS' AS seccion, m.CODTARIFA_DESTINO AS CODTARIFA, @idNueva AS IDTEMPORADA, @codCliente AS CODCLIENTE,
       0 AS CUPOS, 0 AS [RELEASE], 0.0 AS DTO, @idRango AS IDRANGO, 0.0 AS COMISION, 0.0 AS PRODDESAYUNO, 0.0 AS PRODALMUERZO, 0.0 AS PRODCENA,
       CASE WHEN EXISTS (SELECT 1 FROM dbo.TARIFASHOTELTEMPORADAS t WHERE t.CODTARIFA = m.CODTARIFA_DESTINO AND t.IDTEMPORADA = @idNueva
                         AND t.CODCLIENTE = @codCliente AND t.IDRANGO = @idRango) THEN 'YA EXISTE' ELSE 'SE INSERTA' END AS accion
FROM   (SELECT DISTINCT CODTARIFA_DESTINO FROM #hab) m
ORDER BY m.CODTARIFA_DESTINO;

SELECT N'6b. COMO ESTA HOY LA TARIFA 20 EN SU TEMPORADA VIGENTE (referencia)' AS seccion, t.*
FROM   dbo.TARIFASHOTELTEMPORADAS t WHERE t.CODTARIFA = 20 AND t.IDTEMPORADA = (SELECT IDTEMPORADA FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = 20 AND DIA = @Fecha AND CODCLIENTE = @codCliente);

---------------------------------------------------------------------------
-- 7. INSERT 3: PRECIOS  (PRECIOSHOTEL)
---------------------------------------------------------------------------
SELECT N'7. PRECIOSHOTEL: filas por tarifa destino y tipo' AS seccion, f.CODTARIFA AS destino,
       SUM(CASE WHEN f.TIPO = N'H' THEN 1 ELSE 0 END) AS H_habitacion,
       SUM(CASE WHEN f.TIPO = N'S' AND f.SUBTIPO = 1 THEN 1 ELSE 0 END) AS S1_pax,
       SUM(CASE WHEN f.TIPO = N'S' AND f.SUBTIPO = 2 THEN 1 ELSE 0 END) AS S2_pax_cero,
       SUM(CASE WHEN f.TIPO = N'R' THEN 1 ELSE 0 END) AS R_cero,
       COUNT(*) AS total,
       (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL p WHERE p.CODTARIFA = f.CODTARIFA AND p.IDTEMPORADA = (SELECT IDTEMPORADA FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = f.CODTARIFA AND DIA = @Fecha AND CODCLIENTE = @codCliente)) AS filas_que_tiene_hoy_la_temporada_vigente
FROM   #fila f GROUP BY f.CODTARIFA ORDER BY f.CODTARIFA;

SELECT N'7b. EJEMPLO: las 6 filas de UNA habitacion (tarifa 20 RACK FULL, hab 1811 STANDARD DOBLE)' AS seccion,
       f.CODTARIFA, f.IDTEMPORADA, f.CODARTICULO, f.CODCLIENTE, f.IDRANGO, f.PRECIO, f.CODHABITACION, f.TIPO, f.SUBTIPO,
       CAST(NULL AS nvarchar(10)) AS DTOTEXTOSLE, 0.0 AS PRODUCCION, 0.0 AS PRODUCCIONEXTRAS, 0.0 AS PRODUCCIONSERVICIOS
FROM   #fila f WHERE f.CODTARIFA = 20 AND f.CODHABITACION = 1811 ORDER BY f.TIPO DESC, f.SUBTIPO, f.CODARTICULO;

SELECT N'7c. LO MISMO EN LA TEMPORADA VIGENTE HOY (debe tener la misma estructura)' AS seccion,
       p.CODTARIFA, p.IDTEMPORADA, p.CODARTICULO, p.CODCLIENTE, p.IDRANGO, p.PRECIO, p.CODHABITACION, p.TIPO, p.SUBTIPO, p.DTOTEXTOSLE, p.PRODUCCION, p.PRODUCCIONEXTRAS, p.PRODUCCIONSERVICIOS
FROM   dbo.PRECIOSHOTEL p
WHERE  p.CODTARIFA = 20 AND p.CODHABITACION = 1811
  AND  p.IDTEMPORADA = (SELECT IDTEMPORADA FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = 20 AND DIA = @Fecha AND CODCLIENTE = @codCliente)
ORDER BY p.TIPO DESC, p.SUBTIPO, p.CODARTICULO;

SELECT TOP (3) N'7d. SENTENCIAS DE EJEMPLO' AS seccion,
       CONCAT(N'INSERT INTO PRECIOSHOTEL (CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, PRECIO, CODHABITACION, TIPO, SUBTIPO) VALUES (',
              f.CODTARIFA, N', ', f.IDTEMPORADA, N', ', f.CODARTICULO, N', ', f.CODCLIENTE, N', ', f.IDRANGO, N', ',
              CONVERT(nvarchar(40), f.PRECIO), N', ', f.CODHABITACION, N', ''', f.TIPO, N''', ', f.SUBTIPO, N');') AS sentencia
FROM   #fila f WHERE f.CODTARIFA = 20 AND f.CODHABITACION = 1811 ORDER BY f.TIPO DESC, f.SUBTIPO, f.CODARTICULO;

---------------------------------------------------------------------------
-- 8. CALENDARIO  (TARIFASHOTELCALENDARIO): desde @Fecha hasta @Fecha + meses
--    Existe la fila del dia  -> UPDATE IDTEMPORADA   (reemplaza la temporada anterior)
--    No existe la fila       -> INSERT
--    Los dias ANTERIORES a @Fecha no se tocan.
---------------------------------------------------------------------------
CREATE TABLE #dias (DIA date PRIMARY KEY);
INSERT #dias SELECT DATEADD(DAY, n - 1, @Fecha)
FROM  (SELECT TOP (DATEDIFF(DAY, @Fecha, @fechaFin) + 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n FROM sys.all_columns) t;

SELECT N'8. CALENDARIO POR TARIFA' AS seccion, d.CODTARIFA_DESTINO AS destino,
       MIN(dd.DIA) AS desde, MAX(dd.DIA) AS hasta, COUNT(*) AS dias_totales,
       SUM(CASE WHEN c.CODTARIFA IS NOT NULL THEN 1 ELSE 0 END) AS dias_UPDATE,
       SUM(CASE WHEN c.CODTARIFA IS NULL THEN 1 ELSE 0 END) AS dias_INSERT,
       COUNT(DISTINCT c.IDTEMPORADA) AS temporadas_que_se_reemplazan,
       (SELECT MAX(DIA) FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = d.CODTARIFA_DESTINO AND CODCLIENTE = @codCliente) AS ultimo_dia_hoy_en_icg
FROM   (SELECT DISTINCT CODTARIFA_DESTINO FROM #hab) d
CROSS JOIN #dias dd
LEFT JOIN dbo.TARIFASHOTELCALENDARIO c ON c.CODTARIFA = d.CODTARIFA_DESTINO AND c.CODCLIENTE = @codCliente AND c.DIA = dd.DIA
GROUP BY d.CODTARIFA_DESTINO ORDER BY d.CODTARIFA_DESTINO;

SELECT N'8b. TEMPORADAS QUE SERIAN REEMPLAZADAS EN EL CALENDARIO (tarifa 20)' AS seccion, c.IDTEMPORADA, th.DESCRIPCION,
       MIN(c.DIA) AS desde, MAX(c.DIA) AS hasta, COUNT(*) AS dias
FROM   dbo.TARIFASHOTELCALENDARIO c
JOIN   dbo.TEMPORADASHOTEL th ON th.IDTEMPORADA = c.IDTEMPORADA
WHERE  c.CODTARIFA = 20 AND c.CODCLIENTE = @codCliente AND c.DIA BETWEEN @Fecha AND @fechaFin
GROUP BY c.IDTEMPORADA, th.DESCRIPCION ORDER BY MIN(c.DIA);

SELECT N'8c. DIAS ANTERIORES (no se tocan), tarifa 20' AS seccion, COUNT(*) AS dias_anteriores_a_la_fecha, MIN(DIA) AS desde, MAX(DIA) AS hasta
FROM   dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = 20 AND CODCLIENTE = @codCliente AND DIA < @Fecha;

SELECT N'8d. SENTENCIAS DE EJEMPLO' AS seccion, x.sentencia
FROM (VALUES
  (1, CONCAT(N'UPDATE TARIFASHOTELCALENDARIO SET IDTEMPORADA = ', @idNueva, N' WHERE CODTARIFA = 20 AND CODCLIENTE = ', @codCliente, N' AND DIA BETWEEN ''', @Fecha, N''' AND ''', @fechaFin, N''' ;   -- dias que ya existen')),
  (2, CONCAT(N'INSERT INTO TARIFASHOTELCALENDARIO (DIA, CODCLIENTE, CODTARIFA, IDTEMPORADA) VALUES (''2027-03-01'', ', @codCliente, N', 20, ', @idNueva, N');   -- dia que no existe todavia'))
) AS x (n, sentencia) ORDER BY x.n;

---------------------------------------------------------------------------
-- 8e. CALENDARIO POR DEFECTO  (TARIFASHOTELCALENDARIODEFECTO): PK (DIA, IDTEMPORADA), sin tarifa
--     Evidencia en la base: 855 de 857 temporadas desde la 4000 tienen filas aqui, con el MISMO
--     rango de dias que se les asigno en el calendario de las tarifas. Todo indica que el ICG la
--     llena al asignar una temporada, por lo que el proceso tambien debe hacerlo (confirmar, A7).
---------------------------------------------------------------------------
SELECT N'8e. CALENDARIO POR DEFECTO' AS seccion, @idNueva AS idtemporada, MIN(d.DIA) AS desde, MAX(d.DIA) AS hasta, COUNT(*) AS dias,
       COUNT(x.DIA) AS ya_existen, N'INSERT (dia, temporada)' AS accion
FROM   #dias d
LEFT JOIN dbo.TARIFASHOTELCALENDARIODEFECTO x ON x.DIA = d.DIA AND x.IDTEMPORADA = @idNueva;

SELECT N'8f. REFERENCIA: como esta hoy la temporada vigente (4857) en el calendario por defecto' AS seccion,
       IDTEMPORADA, MIN(DIA) AS desde, MAX(DIA) AS hasta, COUNT(*) AS dias
FROM   dbo.TARIFASHOTELCALENDARIODEFECTO
WHERE  IDTEMPORADA = (SELECT IDTEMPORADA FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = 20 AND DIA = @Fecha AND CODCLIENTE = @codCliente)
GROUP BY IDTEMPORADA;

SELECT N'8g. SENTENCIA DE EJEMPLO' AS seccion,
       CONCAT(N'INSERT INTO TARIFASHOTELCALENDARIODEFECTO (DIA, IDTEMPORADA) VALUES (''', @Fecha, N''', ', @idNueva, N');   -- uno por cada dia del rango') AS sentencia;

---------------------------------------------------------------------------
-- 9. VERIFICACIONES DE INTEGRIDAD Y RESUMEN
---------------------------------------------------------------------------
SELECT N'9. VERIFICACIONES' AS seccion, v.verificacion, v.resultado, CASE WHEN v.ok = 1 THEN 'OK' ELSE 'REVISAR' END AS estado
FROM (VALUES
  (N'Claves duplicadas en las filas de PRECIOSHOTEL que se insertarian (debe ser 0)',
     CAST((SELECT COUNT(*) FROM (SELECT CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, CODHABITACION, TIPO, SUBTIPO FROM #fila
                                 GROUP BY CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, CODHABITACION, TIPO, SUBTIPO HAVING COUNT(*) > 1) q) AS nvarchar(20)),
     CASE WHEN NOT EXISTS (SELECT 1 FROM #fila GROUP BY CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, CODHABITACION, TIPO, SUBTIPO HAVING COUNT(*) > 1) THEN 1 ELSE 0 END),
  (N'Filas que ya existen en PRECIOSHOTEL para la temporada nueva (debe ser 0 si la temporada no existe)',
     CAST((SELECT COUNT(*) FROM dbo.PRECIOSHOTEL p WHERE p.IDTEMPORADA = @idNueva) AS nvarchar(20)),
     CASE WHEN @temporadaExiste = 1 OR NOT EXISTS (SELECT 1 FROM dbo.PRECIOSHOTEL p WHERE p.IDTEMPORADA = @idNueva) THEN 1 ELSE 0 END),
  (N'Precios en bolivares menores o iguales a cero en filas H (debe ser 0)',
     CAST((SELECT COUNT(*) FROM #fila WHERE TIPO = N'H' AND PRECIO <= 0) AS nvarchar(20)),
     CASE WHEN NOT EXISTS (SELECT 1 FROM #fila WHERE TIPO = N'H' AND PRECIO <= 0) THEN 1 ELSE 0 END),
  (N'Habitaciones por tarifa destino iguales a las de su temporada vigente hoy (diferencias)',
     CAST((SELECT COUNT(*) FROM (SELECT DISTINCT f.CODTARIFA, f.CODHABITACION FROM #fila f WHERE f.TIPO = N'H') a
           FULL JOIN (SELECT DISTINCT c.CODTARIFA, p.CODHABITACION FROM dbo.TARIFASHOTELCALENDARIO c JOIN dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA AND p.IDTEMPORADA = c.IDTEMPORADA
                      WHERE c.DIA = @Fecha AND c.CODCLIENTE = @codCliente AND p.TIPO = N'H' AND c.CODTARIFA IN (SELECT CODTARIFA_DESTINO FROM #mapa)) b
                  ON a.CODTARIFA = b.CODTARIFA AND a.CODHABITACION = b.CODHABITACION WHERE a.CODTARIFA IS NULL OR b.CODTARIFA IS NULL) AS nvarchar(20)),
     CASE WHEN NOT EXISTS (SELECT 1 FROM (SELECT DISTINCT f.CODTARIFA, f.CODHABITACION FROM #fila f WHERE f.TIPO = N'H') a
           FULL JOIN (SELECT DISTINCT c.CODTARIFA, p.CODHABITACION FROM dbo.TARIFASHOTELCALENDARIO c JOIN dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA AND p.IDTEMPORADA = c.IDTEMPORADA
                      WHERE c.DIA = @Fecha AND c.CODCLIENTE = @codCliente AND p.TIPO = N'H' AND c.CODTARIFA IN (SELECT CODTARIFA_DESTINO FROM #mapa)) b
                  ON a.CODTARIFA = b.CODTARIFA AND a.CODHABITACION = b.CODHABITACION WHERE a.CODTARIFA IS NULL OR b.CODTARIFA IS NULL) THEN 1 ELSE 0 END)
) AS v (verificacion, resultado, ok);

SELECT N'9b. RESUMEN DE LO QUE SE ESCRIBIRIA' AS seccion, r.tabla, r.accion, r.filas
FROM (VALUES
  (1, N'TEMPORADASHOTEL',          N'INSERT', CAST(CASE WHEN @temporadaExiste = 1 THEN 0 ELSE 1 END AS int)),
  (2, N'TARIFASHOTELTEMPORADAS',   N'INSERT', (SELECT COUNT(DISTINCT CODTARIFA) FROM #fila)),
  (3, N'PRECIOSHOTEL',             N'INSERT', (SELECT COUNT(*) FROM #fila)),
  (4, N'TARIFASHOTELCALENDARIO',   N'UPDATE (dias existentes)', (SELECT COUNT(*) FROM (SELECT DISTINCT CODTARIFA_DESTINO FROM #hab) d CROSS JOIN #dias dd
                                   WHERE EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIO c WHERE c.CODTARIFA = d.CODTARIFA_DESTINO AND c.CODCLIENTE = @codCliente AND c.DIA = dd.DIA))),
  (5, N'TARIFASHOTELCALENDARIO',   N'INSERT (dias nuevos)',     (SELECT COUNT(*) FROM (SELECT DISTINCT CODTARIFA_DESTINO FROM #hab) d CROSS JOIN #dias dd
                                   WHERE NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIO c WHERE c.CODTARIFA = d.CODTARIFA_DESTINO AND c.CODCLIENTE = @codCliente AND c.DIA = dd.DIA))),
  (6, N'TARIFASHOTELCALENDARIODEFECTO', N'INSERT (dias)', (SELECT COUNT(*) FROM #dias dd WHERE NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIODEFECTO x WHERE x.DIA = dd.DIA AND x.IDTEMPORADA = @idNueva)))
) AS r (n, tabla, accion, filas) ORDER BY r.n;

---------------------------------------------------------------------------
-- 10. LO QUE NO SE TOCA
---------------------------------------------------------------------------
SELECT N'10. NO SE TOCA' AS seccion, x.elemento
FROM (VALUES
  (N'Las temporadas anteriores (TEMPORADASHOTEL, TARIFASHOTELTEMPORADAS y PRECIOSHOTEL de otros dias quedan intactos)'),
  (N'Los dias del calendario anteriores a la fecha de operacion'),
  (N'La temporada fija de precios base en USD (4854) y las tarifas base 55-71'),
  (N'Las tarifas sin base en USD (BOOKING, GENIUS, EXPEDIA, OTA, OMNIBEES, etc.)'),
  (N'_IMPTARIFASHOTEL y el procedimiento ICGDO_PR_UPDATE_TARIFASHOTEL (ya no se usan)'),
  (N'TARIFASHOTELCALENDARIODEFECTO (pendiente de entender, pregunta A4)')
) AS x (elemento);

DROP TABLE #motivo, #mapa, #hab, #fila, #dias;
