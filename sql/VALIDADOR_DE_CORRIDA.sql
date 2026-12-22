/* =====================================================================
   Archivo     : VALIDADOR_DE_CORRIDA.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-22
   Objeto(s)   : Ninguno (solo consultas de lectura)
   Que hace    :
     VALIDADOR DE CORRIDA. Se ejecuta a mano DESPUES de una corrida (la del job de las 00:01 o una
     manual con EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;) para asegurarse de que todo quedo bien.
     Revisa la corrida de @Fecha (por defecto hoy) y muestra una tabla de verificaciones:
       OK     la verificacion se cumple
       FALLA  hay un problema real: revisar antes de dar la corrida por buena
       AVISO  algo a mirar que no es necesariamente un error (p. ej. cotizacion de respaldo)
       N/A    no aplica (las verificaciones de escritura no aplican en MODO PRUEBA)
     Verificaciones: A) corrida y cotizacion, B) fases, C) tarifas, D) temporada y precios,
     E) calendario, F) reglas del proyecto (nada en 0 por error, dias pasados intactos), G) salud del log.
     Al final: un resumen con el veredicto y, si hay FALLA, que revisar.
   Como usarlo : 1. Cambiar @Fecha si se valida otro dia.  2. Ejecutarlo completo.
                 3. Leer el VEREDICTO de la ultima tabla. Con 0 FALLA la corrida es correcta.
   Depende de  : 001 a 008 y que ya exista una corrida de @Fecha.
   Efectos     : Solo lee. No modifica nada, ni el ICG ni el log.
   Ejecutar    : sqlcmd -S "<SERVIDOR\INSTANCIA>" -E -C -d <BASE_DEL_ICG> -W -s"|" -f 65001 -i sql\VALIDADOR_DE_CORRIDA.sql
                 (o abrirlo en SSMS y ejecutarlo; no necesita modo SQLCMD)
   ===================================================================== */
SET NOCOUNT ON;
DECLARE @Fecha date = CAST(GETDATE() AS date);     -- <<< dia a validar

-- Corrida a validar: la ultima OK del dia, prefiriendo las REALES
DECLARE @id int = (SELECT TOP 1 IDEJECUCION FROM dbo.UPDATE_TARIFA_EJECUCION
                   WHERE FECHA_OPERACION = @Fecha AND ESTADO IN ('OK','OK_CON_RESPALDO')
                   ORDER BY CASE WHEN MODO = 'REAL' THEN 0 ELSE 1 END, IDEJECUCION DESC);
DECLARE @idUlt int = (SELECT MAX(IDEJECUCION) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha);
DECLARE @modo varchar(10), @estado varchar(20), @cot decimal(18,6), @fcot date, @orig varchar(20), @temp int, @disp varchar(15);
SELECT @modo = MODO, @estado = ESTADO, @cot = COTIZACION, @fcot = FECHA_COTIZACION, @orig = ORIGEN_COTIZACION, @temp = IDTEMPORADA, @disp = DISPARO
FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id;
DECLARE @real bit = CASE WHEN @modo = 'REAL' THEN 1 ELSE 0 END;

DECLARE @tarifasActivas int = (SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_MAPEO WHERE ACTIVO = 1);
DECLARE @dias int = DATEDIFF(DAY, @Fecha, DATEADD(MONTH, ISNULL((SELECT TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MESES_CALENDARIO'), 6), @Fecha)) + 1;
DECLARE @tarifasCalc int = (SELECT COUNT(DISTINCT CODTARIFA_DESTINO) FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = @id);
DECLARE @filasCalc int = (SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = @id);

CREATE TABLE #v (n int IDENTITY(1,1), grupo char(1), verificacion nvarchar(95), esperado nvarchar(50), obtenido nvarchar(70), resultado varchar(6));
DECLARE @na nvarchar(50) = N'solo en MODO REAL';

-- A) Corrida y cotizacion
INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
 ('A', N'Existe una corrida OK del dia', N'1 o mas', CONCAT(CASE WHEN @id IS NULL THEN 0 ELSE 1 END, N' (ultima ejecucion del dia: ', ISNULL(CAST(@idUlt AS nvarchar(10)), N'ninguna'), N')'), CASE WHEN @id IS NULL THEN 'FALLA' ELSE 'OK' END);
IF @id IS NULL
BEGIN
    INSERT #v (grupo, verificacion, esperado, obtenido, resultado)
    SELECT 'A', N'Estado de la ultima corrida del dia', N'OK / OK_CON_RESPALDO', ISNULL(ESTADO, N'sin corrida') + ISNULL(N': ' + LEFT(MENSAJE, 40), N''), 'FALLA'
    FROM (SELECT 1 x) d LEFT JOIN dbo.UPDATE_TARIFA_EJECUCION e ON e.IDEJECUCION = @idUlt;
END
ELSE
BEGIN
    INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
     ('A', N'Modo de la corrida validada', N'REAL en produccion', CONCAT(@modo, N' (ejecucion ', @id, N', disparo ', @disp, N')'), CASE WHEN @real = 1 THEN 'OK' ELSE 'AVISO' END),
     ('A', N'Cotizacion mayor que 0', N'> 0', CAST(@cot AS nvarchar(30)), CASE WHEN @cot > 0 THEN 'OK' ELSE 'FALLA' END),
     ('A', N'Cotizacion del dia (no de respaldo)', N'origen DIA', CONCAT(@orig, N' (cotizacion del ', @fcot, N')'), CASE WHEN @orig = 'DIA' THEN 'OK' ELSE 'AVISO' END),
     ('A', N'Cotizacion usada = la de COTIZACIONES para esa fecha', N'igual', CONCAT(CAST(@cot AS nvarchar(30)), N' vs ', ISNULL(CAST((SELECT TOP 1 COTIZACION FROM dbo.COTIZACIONES WHERE CODMONEDA = 2 AND FECHA = @fcot) AS nvarchar(30)), N'no existe')),
        CASE WHEN ABS(@cot - ISNULL((SELECT TOP 1 COTIZACION FROM dbo.COTIZACIONES WHERE CODMONEDA = 2 AND FECHA = @fcot), -1)) < 0.00005 THEN 'OK' ELSE 'FALLA' END);

    -- B) Fases
    INSERT #v (grupo, verificacion, esperado, obtenido, resultado)
    SELECT 'B', CONCAT(N'Fase ', f.ORDEN, N' ', f.FASE), N'OK', CONCAT(f.ESTADO, N' (', f.REGISTROS, N' registros)'), CASE WHEN f.ESTADO = 'OK' THEN 'OK' ELSE 'FALLA' END
    FROM dbo.UPDATE_TARIFA_FASE f WHERE f.IDEJECUCION = @id ORDER BY f.ORDEN;
    INSERT #v (grupo, verificacion, esperado, obtenido, resultado)
    SELECT 'B', N'Numero de fases registradas', CASE WHEN @real = 1 THEN N'7' ELSE N'3 (modo PRUEBA)' END, CAST(COUNT(*) AS nvarchar(10)),
           CASE WHEN COUNT(*) = CASE WHEN @real = 1 THEN 7 ELSE 3 END THEN 'OK' ELSE 'FALLA' END
    FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id;

    -- C) Tarifas
    INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
     ('C', N'Tarifas calculadas = tarifas activas del mapeo', CAST(@tarifasActivas AS nvarchar(50)), CAST(@tarifasCalc AS nvarchar(70)), CASE WHEN @tarifasCalc = @tarifasActivas THEN 'OK' ELSE 'FALLA' END),
     ('C', N'Tarifas / habitaciones excluidas (NO_SINCRONIZADA)', N'0', CAST((SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_NO_SINCRONIZADA WHERE IDEJECUCION = @id) AS nvarchar(70)),
        CASE WHEN EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_NO_SINCRONIZADA WHERE IDEJECUCION = @id) THEN 'AVISO' ELSE 'OK' END),
     ('C', N'Filas calculadas', N'mayor que 0', CAST(@filasCalc AS nvarchar(70)), CASE WHEN @filasCalc > 0 THEN 'OK' ELSE 'FALLA' END),
     ('C', N'Filas calculadas vs la corrida anterior', N'variacion menor a 10 por ciento',
        CONCAT(@filasCalc, N' vs ', ISNULL((SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = (SELECT MAX(IDEJECUCION) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION < @id AND ESTADO IN ('OK','OK_CON_RESPALDO'))), 0)),
        CASE WHEN ISNULL((SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = (SELECT MAX(IDEJECUCION) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION < @id AND ESTADO IN ('OK','OK_CON_RESPALDO'))), 0) = 0 THEN 'AVISO'
             WHEN ABS(@filasCalc - (SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = (SELECT MAX(IDEJECUCION) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION < @id AND ESTADO IN ('OK','OK_CON_RESPALDO')))) * 10.0 <= @filasCalc THEN 'OK' ELSE 'AVISO' END);

    -- D) Temporada y precios (solo REAL)
    IF @real = 1
    BEGIN
        DECLARE @nTemp int = (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL WHERE DESCRIPCION = CONVERT(char(10), @Fecha, 23));
        DECLARE @ligas int = (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS WHERE IDTEMPORADA = @temp);
        DECLARE @precios int = (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL WHERE IDTEMPORADA = @temp);
        DECLARE @dif int = (SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_CALCULO c
              LEFT JOIN dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA_DESTINO AND p.IDTEMPORADA = @temp AND p.CODARTICULO = c.CODARTICULO
                   AND p.CODHABITACION = c.CODHABITACION AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO AND p.CODCLIENTE = 0
              WHERE c.IDEJECUCION = @id AND (p.CODTARIFA IS NULL OR ABS(p.PRECIO - c.PRECIO_BS) >= 0.00005));
        INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
         ('D', N'Temporada del dia en TEMPORADASHOTEL (nombre AAAA-MM-DD)', N'exactamente 1', CONCAT(@nTemp, N' (id ', ISNULL(CAST(@temp AS nvarchar(10)), N'?'), N')'), CASE WHEN @nTemp = 1 AND @temp IS NOT NULL THEN 'OK' ELSE 'FALLA' END),
         ('D', N'La temporada de la corrida es la del dia', N'igual', CASE WHEN @temp = (SELECT MAX(IDTEMPORADA) FROM dbo.TEMPORADASHOTEL WHERE DESCRIPCION = CONVERT(char(10), @Fecha, 23)) THEN N'igual' ELSE N'distinta' END,
            CASE WHEN @temp = (SELECT MAX(IDTEMPORADA) FROM dbo.TEMPORADASHOTEL WHERE DESCRIPCION = CONVERT(char(10), @Fecha, 23)) THEN 'OK' ELSE 'FALLA' END),
         ('D', N'Ligas tarifa-temporada = tarifas calculadas', CAST(@tarifasCalc AS nvarchar(50)), CAST(@ligas AS nvarchar(70)), CASE WHEN @ligas = @tarifasCalc THEN 'OK' ELSE 'FALLA' END),
         ('D', N'Precios escritos en PRECIOSHOTEL = filas calculadas', CAST(@filasCalc AS nvarchar(50)), CAST(@precios AS nvarchar(70)), CASE WHEN @precios = @filasCalc THEN 'OK' ELSE 'FALLA' END),
         ('D', N'Precios escritos distintos de los calculados', N'0', CAST(@dif AS nvarchar(70)), CASE WHEN @dif = 0 THEN 'OK' ELSE 'FALLA' END),
         ('D', N'Colores y nombre de la temporada', N'informativo', ISNULL((SELECT CONCAT(DESCRIPCION, N' / fondo ', COLORFONDO, N' / texto ', COLORTEXTO) FROM dbo.TEMPORADASHOTEL WHERE IDTEMPORADA = @temp), N'no existe'), 'INFO');

        -- E) Calendario
        DECLARE @tarCal int = (SELECT COUNT(*) FROM (SELECT CODTARIFA FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @temp AND CODCLIENTE = 0 AND DIA BETWEEN @Fecha AND DATEADD(DAY, @dias - 1, @Fecha)
                                                      GROUP BY CODTARIFA HAVING COUNT(*) = @dias) q);
        DECLARE @fueraRango int = (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @temp AND (DIA < @Fecha OR DIA > DATEADD(DAY, @dias - 1, @Fecha)));
        DECLARE @defecto int = (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO WHERE IDTEMPORADA = @temp);
        INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
         ('E', N'Tarifas con el calendario completo (todos los dias) en la temporada', CAST(@tarifasCalc AS nvarchar(50)), CONCAT(@tarCal, N' (', @dias, N' dias cada una)'), CASE WHEN @tarCal = @tarifasCalc THEN 'OK' ELSE 'FALLA' END),
         ('E', N'Dias de la temporada fuera del rango hoy hasta hoy + meses', N'0', CAST(@fueraRango AS nvarchar(70)), CASE WHEN @fueraRango = 0 THEN 'OK' ELSE 'FALLA' END),
         ('E', N'Calendario por defecto (TARIFASHOTELCALENDARIODEFECTO)', CAST(@dias AS nvarchar(50)), CAST(@defecto AS nvarchar(70)), CASE WHEN @defecto = @dias THEN 'OK' ELSE 'FALLA' END),
         ('E', N'Rango del calendario de una tarifa de ejemplo', CONCAT(@Fecha, N' a ', DATEADD(DAY, @dias - 1, @Fecha)),
            ISNULL((SELECT TOP 1 CONCAT(CONVERT(char(10), MIN(DIA), 23), N' a ', CONVERT(char(10), MAX(DIA), 23)) FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @temp GROUP BY CODTARIFA ORDER BY CODTARIFA), N'sin datos'),
            CASE WHEN EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @temp GROUP BY CODTARIFA HAVING MIN(DIA) = @Fecha AND MAX(DIA) = DATEADD(DAY, @dias - 1, @Fecha)) THEN 'OK' ELSE 'FALLA' END);

        -- F) Reglas del proyecto
        INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
         ('F', N'Regla 4: precio en 0 donde la base tiene valor', N'0',
            CAST((SELECT COUNT(*) FROM dbo.PRECIOSHOTEL p JOIN dbo.UPDATE_TARIFA_CALCULO c ON c.IDEJECUCION = @id AND p.CODTARIFA = c.CODTARIFA_DESTINO AND p.CODARTICULO = c.CODARTICULO
                    AND p.CODHABITACION = c.CODHABITACION AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO AND p.CODCLIENTE = 0
                  WHERE p.IDTEMPORADA = @temp AND p.PRECIO = 0 AND c.PRECIO_USD > 0) AS nvarchar(70)),
            CASE WHEN EXISTS (SELECT 1 FROM dbo.PRECIOSHOTEL p JOIN dbo.UPDATE_TARIFA_CALCULO c ON c.IDEJECUCION = @id AND p.CODTARIFA = c.CODTARIFA_DESTINO AND p.CODARTICULO = c.CODARTICULO
                    AND p.CODHABITACION = c.CODHABITACION AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO AND p.CODCLIENTE = 0
                  WHERE p.IDTEMPORADA = @temp AND p.PRECIO = 0 AND c.PRECIO_USD > 0) THEN 'FALLA' ELSE 'OK' END),
         ('F', N'Regla 2: dias anteriores a hoy asignados a la temporada nueva', N'0', CAST((SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @temp AND DIA < @Fecha) AS nvarchar(70)),
            CASE WHEN EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @temp AND DIA < @Fecha) THEN 'FALLA' ELSE 'OK' END),
         ('F', N'Regla 5: temporadas con el mismo nombre del dia', N'1', CAST(@nTemp AS nvarchar(70)), CASE WHEN @nTemp = 1 THEN 'OK' ELSE 'FALLA' END),
         ('F', N'Variacion de precio promedio vs la temporada de ayer (tarifas calculadas)', N'parecida a la variacion del dolar',
            ISNULL(CONCAT(CAST((SELECT AVG(p.PRECIO / NULLIF(a.PRECIO, 0)) FROM dbo.PRECIOSHOTEL p
                  JOIN dbo.TARIFASHOTELCALENDARIO cal ON cal.CODTARIFA = p.CODTARIFA AND cal.DIA = DATEADD(DAY, -1, @Fecha) AND cal.CODCLIENTE = 0
                  JOIN dbo.PRECIOSHOTEL a ON a.CODTARIFA = p.CODTARIFA AND a.IDTEMPORADA = cal.IDTEMPORADA AND a.CODARTICULO = p.CODARTICULO AND a.CODHABITACION = p.CODHABITACION
                       AND a.TIPO = p.TIPO AND a.SUBTIPO = p.SUBTIPO AND a.CODCLIENTE = p.CODCLIENTE AND a.IDRANGO = p.IDRANGO
                  WHERE p.IDTEMPORADA = @temp AND p.TIPO = 'H' AND a.PRECIO > 0) AS decimal(12,4)), N' (1 = sin cambio)'), N'sin datos de ayer'), 'INFO');
    END
    ELSE
        INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
         ('D', N'Temporada, precios, calendario y reglas en el ICG', @na, N'MODO PRUEBA: no se escribio en el ICG', 'N/A');
END

-- G) Salud del log (del dia)
INSERT #v (grupo, verificacion, esperado, obtenido, resultado) VALUES
 ('G', N'Corridas del dia en ERROR', N'0', CAST((SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha AND ESTADO = 'ERROR') AS nvarchar(70)),
    CASE WHEN EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha AND ESTADO = 'ERROR') THEN 'AVISO' ELSE 'OK' END),
 ('G', N'Corridas EN_CURSO (colgadas)', N'0', CAST((SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE ESTADO = 'EN_CURSO') AS nvarchar(70)),
    CASE WHEN EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_EJECUCION WHERE ESTADO = 'EN_CURSO') THEN 'FALLA' ELSE 'OK' END),
 ('G', N'Corridas REALES exitosas automaticas del dia (job)', N'1 como maximo', CAST((SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha AND MODO = 'REAL' AND DISPARO IN ('PROGRAMADO','RECUPERACION') AND ESTADO IN ('OK','OK_CON_RESPALDO')) AS nvarchar(70)),
    CASE WHEN (SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_EJECUCION WHERE FECHA_OPERACION = @Fecha AND MODO = 'REAL' AND DISPARO IN ('PROGRAMADO','RECUPERACION') AND ESTADO IN ('OK','OK_CON_RESPALDO')) <= 1 THEN 'OK' ELSE 'FALLA' END);

-- RESULTADOS
SELECT n AS [#], grupo AS grp, verificacion, esperado, obtenido, resultado FROM #v ORDER BY n;

SELECT @Fecha AS fecha_validada, @id AS ejecucion_validada, @modo AS modo,
       SUM(CASE WHEN resultado = 'OK' THEN 1 ELSE 0 END) AS ok,
       SUM(CASE WHEN resultado = 'AVISO' THEN 1 ELSE 0 END) AS avisos,
       SUM(CASE WHEN resultado = 'FALLA' THEN 1 ELSE 0 END) AS fallas,
       CASE WHEN SUM(CASE WHEN resultado = 'FALLA' THEN 1 ELSE 0 END) > 0 THEN 'CORRIDA CON FALLAS: revisar las filas FALLA'
            WHEN SUM(CASE WHEN resultado = 'AVISO' THEN 1 ELSE 0 END) > 0 THEN 'CORRIDA CORRECTA CON AVISOS: leer las filas AVISO'
            ELSE 'CORRIDA CORRECTA' END AS veredicto
FROM #v;

-- Ayuda: si hay FALLA, el motivo del error de la ultima corrida fallida del dia
SELECT TOP 3 IDEJECUCION, DISPARO, MODO, FASE, LEFT(MENSAJE, 120) AS mensaje, LEFT(FASE_DETALLE, 120) AS detalle_fase
FROM dbo.GH_V_EJECUCION_ERROR WHERE FECHA_OPERACION = @Fecha ORDER BY IDEJECUCION DESC;
DROP TABLE #v;
