/* =====================================================================
   Archivo     : pruebas/P3_pruebas_escritura.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : Pruebas de GH_SP_TARIFAS_ACTUALIZAR (007). No crea objetos.

   QUE HACE
     Prueba la ESCRITURA en el ICG de la replica de desarrollo SIN DEJAR RASTRO:
       Prueba A  Ejecucion REAL exitosa dentro de una transaccion de prueba que se DESHACE al final.
                 Comprueba cuantas filas se escriben en cada tabla, que los precios escritos son los
                 calculados, que el calendario de dias pasados no cambia, que un reintento el mismo dia
                 no duplica nada y que despues del ROLLBACK la base queda igual que al inicio.
       Prueba B  Fallo provocado en cada fase transaccional (4, 5, 6 y 7): comprueba que el ICG queda
                 exactamente igual (nada se escribe), el estado de la ejecucion y el log por fase.
       Prueba C  Modo PRUEBA: no escribe nada en el ICG.
     Para la prueba B cambia TEMPORALMENTE el parametro MODO a REAL y lo RESTAURA siempre al terminar.

   Depende de  : 001-007
   Efectos     : Escribe filas de log en UPDATE_TARIFA_* (las de la prueba A se deshacen).
                 NO deja datos en las tablas del ICG (se verifica en el resultado final).
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -W -s"|" -f 65001 -i sql\pruebas\P3_pruebas_escritura.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;

DECLARE @fecha date = '2026-12-21';
DECLARE @modoOriginal nvarchar(500) = (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO');
DECLARE @id int, @rc int, @id2 int, @rc2 int;

DECLARE @snap TABLE (etiqueta varchar(40), temporadas int, ligas int, precios int, calendario int, cal_suma bigint, cal_pasado bigint, defecto int);  -- variable de tabla: sobrevive al ROLLBACK
CREATE TABLE #res  (prueba nvarchar(90), esperado nvarchar(60), obtenido nvarchar(120), resultado varchar(6));
DECLARE @fases_a TABLE (orden tinyint, fase varchar(30), estado varchar(15), registros int, detalle nvarchar(400));

-- Foto del estado del ICG (solo tablas del ICG que escribe el proceso)
-- (se repite el mismo INSERT en cada foto)
INSERT @snap SELECT 'inicio', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
   (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
   (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO),
   (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO WHERE DIA < @fecha),
   (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);

BEGIN TRY
    ---------------------------------------------------------------------
    -- PRUEBA A: ejecucion REAL exitosa dentro de una transaccion que se deshace
    ---------------------------------------------------------------------
    BEGIN TRAN;
        UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = N'REAL' WHERE CLAVE = N'MODO';

        EXEC @rc = dbo.GH_SP_TARIFAS_ACTUALIZAR @FechaOperacion = @fecha, @Disparo = 'MANUAL', @IdEjecucion = @id OUTPUT;

        INSERT @snap SELECT 'tras 1a ejecucion', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
           (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO WHERE DIA < @fecha),
           (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);

        DECLARE @idTemp int = (SELECT IDTEMPORADA FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id);

        -- Precios escritos = precios calculados
        DECLARE @difPrecios int = (SELECT COUNT(*) FROM dbo.UPDATE_TARIFA_CALCULO c
              LEFT JOIN dbo.PRECIOSHOTEL p ON p.CODTARIFA = c.CODTARIFA_DESTINO AND p.IDTEMPORADA = @idTemp AND p.CODARTICULO = c.CODARTICULO
                    AND p.CODHABITACION = c.CODHABITACION AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO AND p.CODCLIENTE = 0
              WHERE c.IDEJECUCION = @id AND (p.CODTARIFA IS NULL OR ABS(p.PRECIO - c.PRECIO_BS) >= 0.00005));
        DECLARE @filas20 int = (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL WHERE CODTARIFA = 20 AND IDTEMPORADA = @idTemp);
        DECLARE @precio1811 float = (SELECT PRECIO FROM dbo.PRECIOSHOTEL WHERE CODTARIFA = 20 AND IDTEMPORADA = @idTemp AND CODHABITACION = 1811 AND TIPO = 'H');
        DECLARE @tempNombre nvarchar(70) = (SELECT DESCRIPCION FROM dbo.TEMPORADASHOTEL WHERE IDTEMPORADA = @idTemp);
        DECLARE @cal20 int = (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = 20 AND IDTEMPORADA = @idTemp AND DIA BETWEEN @fecha AND DATEADD(MONTH, 6, @fecha));
        DECLARE @calPrevio20 int = (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO WHERE CODTARIFA = 20 AND DIA = DATEADD(DAY, -1, @fecha) AND IDTEMPORADA = 4856);

        INSERT @fases_a SELECT ORDEN, FASE, ESTADO, REGISTROS, LEFT(DETALLE, 400) FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id;

        -- Reintento el mismo dia (idempotencia)
        EXEC @rc2 = dbo.GH_SP_TARIFAS_ACTUALIZAR @FechaOperacion = @fecha, @Disparo = 'MANUAL', @IdEjecucion = @id2 OUTPUT;
        INSERT @snap SELECT 'tras reintento', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
           (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO WHERE DIA < @fecha),
           (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);

        DECLARE @estado1 varchar(20) = (SELECT ESTADO FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id);
        DECLARE @estado2 varchar(20) = (SELECT ESTADO FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id2);
        DECLARE @idTemp2 int = (SELECT IDTEMPORADA FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id2);
    ROLLBACK TRAN;      -- <<< se deshace TODO: ICG, log y el cambio de MODO

    INSERT @snap SELECT 'tras ROLLBACK', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
       (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
       (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO),
       (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO WHERE DIA < @fecha),
       (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);

    DECLARE @i  int = (SELECT temporadas FROM @snap WHERE etiqueta = 'inicio'),            @a  int = (SELECT temporadas FROM @snap WHERE etiqueta = 'tras 1a ejecucion');
    INSERT #res
    SELECT x.prueba, x.esperado, x.obtenido, CASE WHEN x.esperado = x.obtenido THEN 'OK' ELSE 'FALLA' END
    FROM (
      SELECT CAST(N'A1 1a ejecucion REAL: retorno 0 y estado OK' AS nvarchar(90)) prueba, CAST(N'0 / OK' AS nvarchar(60)) esperado, CAST(CONCAT(@rc, N' / ', @estado1) AS nvarchar(120)) obtenido
      UNION ALL SELECT N'A2 Temporadas nuevas en TEMPORADASHOTEL', N'1', CAST((SELECT temporadas FROM @snap WHERE etiqueta='tras 1a ejecucion') - (SELECT temporadas FROM @snap WHERE etiqueta='inicio') AS nvarchar(120))
      UNION ALL SELECT N'A3 Nombre de la temporada', N'2026-12-21', @tempNombre
      UNION ALL SELECT N'A4 Ligas nuevas en TARIFASHOTELTEMPORADAS', N'16', CAST((SELECT ligas FROM @snap WHERE etiqueta='tras 1a ejecucion') - (SELECT ligas FROM @snap WHERE etiqueta='inicio') AS nvarchar(120))
      UNION ALL SELECT N'A5 Precios nuevos en PRECIOSHOTEL', N'1212', CAST((SELECT precios FROM @snap WHERE etiqueta='tras 1a ejecucion') - (SELECT precios FROM @snap WHERE etiqueta='inicio') AS nvarchar(120))
      UNION ALL SELECT N'A6 Dias de calendario insertados (1808 nuevos)', N'1808', CAST((SELECT calendario FROM @snap WHERE etiqueta='tras 1a ejecucion') - (SELECT calendario FROM @snap WHERE etiqueta='inicio') AS nvarchar(120))
      UNION ALL SELECT N'A7 Filas nuevas en calendario por defecto', N'183', CAST((SELECT defecto FROM @snap WHERE etiqueta='tras 1a ejecucion') - (SELECT defecto FROM @snap WHERE etiqueta='inicio') AS nvarchar(120))
      UNION ALL SELECT N'A8 Precios escritos distintos de los calculados', N'0', CAST(@difPrecios AS nvarchar(120))
      UNION ALL SELECT N'A9 Filas de la tarifa 20 en la temporada nueva', N'84', CAST(@filas20 AS nvarchar(120))
      UNION ALL SELECT N'A10 Precio RACK FULL, STANDARD DOBLE (140 x 947.4028)', N'132636.392', CAST(CAST(@precio1811 AS decimal(18,3)) AS nvarchar(120))
      UNION ALL SELECT N'A11 Calendario tarifa 20 asignado a la temporada nueva (183 dias)', N'183', CAST(@cal20 AS nvarchar(120))
      UNION ALL SELECT N'A12 Dias ANTERIORES al calendario no cambian', N'sin cambio', CASE WHEN (SELECT cal_pasado FROM @snap WHERE etiqueta='tras 1a ejecucion') = (SELECT cal_pasado FROM @snap WHERE etiqueta='inicio') THEN N'sin cambio' ELSE N'CAMBIO' END
      UNION ALL SELECT N'A13 Dia anterior sigue en su temporada (4856)', N'1', CAST(@calPrevio20 AS nvarchar(120))
      UNION ALL SELECT N'A14 Reintento mismo dia: retorno 0, misma temporada', N'0 / OK / misma', CAST(CONCAT(@rc2, N' / ', @estado2, N' / ', CASE WHEN @idTemp2 = @idTemp THEN N'misma' ELSE N'DISTINTA' END) AS nvarchar(120))
      UNION ALL SELECT N'A15 Reintento mismo dia: no duplica nada en el ICG', N'sin cambio', CASE WHEN EXISTS (SELECT 1 FROM @snap a1 JOIN @snap a2 ON a1.etiqueta='tras 1a ejecucion' AND a2.etiqueta='tras reintento'
              WHERE a1.temporadas=a2.temporadas AND a1.ligas=a2.ligas AND a1.precios=a2.precios AND a1.calendario=a2.calendario AND a1.cal_suma=a2.cal_suma AND a1.defecto=a2.defecto) THEN N'sin cambio' ELSE N'CAMBIO' END
      UNION ALL SELECT N'A16 Tras el ROLLBACK la base queda como al inicio', N'igual', CASE WHEN EXISTS (SELECT 1 FROM @snap a1 JOIN @snap a2 ON a1.etiqueta='inicio' AND a2.etiqueta='tras ROLLBACK'
              WHERE a1.temporadas=a2.temporadas AND a1.ligas=a2.ligas AND a1.precios=a2.precios AND a1.calendario=a2.calendario AND a1.cal_suma=a2.cal_suma AND a1.defecto=a2.defecto) THEN N'igual' ELSE N'DISTINTA' END
      UNION ALL SELECT N'A17 Modo restaurado tras el ROLLBACK', ISNULL(@modoOriginal, N''), ISNULL((SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO'), N'')
    ) x;

    ---------------------------------------------------------------------
    -- PRUEBA B: fallo provocado en cada fase transaccional (sin transaccion externa)
    ---------------------------------------------------------------------
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = N'REAL' WHERE CLAVE = N'MODO';

    DECLARE @f tinyint = 4, @idb int, @rcb int;
    WHILE @f <= 7
    BEGIN
        DELETE FROM @snap WHERE etiqueta = 'antes fallo';
        INSERT @snap SELECT 'antes fallo', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
           (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO WHERE DIA < @fecha),
           (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);

        EXEC @rcb = dbo.GH_SP_TARIFAS_ACTUALIZAR @FechaOperacion = @fecha, @Disparo = 'MANUAL', @IdEjecucion = @idb OUTPUT, @SimularFalloEnFase = @f;

        DELETE FROM @snap WHERE etiqueta = 'despues fallo';
        INSERT @snap SELECT 'despues fallo', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
           (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO),
           (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO WHERE DIA < @fecha),
           (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);

        INSERT #res
        SELECT CONCAT(N'B', @f - 3, N' Fallo en fase ', @f, N': retorno 1, estado ERROR, ICG sin cambios'),
               N'1 / ERROR / sin cambio',
               CONCAT(@rcb, N' / ', (SELECT ESTADO FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @idb), N' / ',
                      CASE WHEN EXISTS (SELECT 1 FROM @snap a1 JOIN @snap a2 ON a1.etiqueta='antes fallo' AND a2.etiqueta='despues fallo'
                           WHERE a1.temporadas=a2.temporadas AND a1.ligas=a2.ligas AND a1.precios=a2.precios AND a1.calendario=a2.calendario
                             AND a1.cal_suma=a2.cal_suma AND a1.defecto=a2.defecto) THEN N'sin cambio' ELSE N'CAMBIO' END),
               'x';

        -- log por fase de ese fallo: fases 1-3 OK, anteriores a la que fallo DESHECHA, la que fallo ERROR, el resto NO_EJECUTADA
        INSERT #res
        SELECT CONCAT(N'B', @f - 3, N'b Log por fase del fallo en la fase ', @f),
               N'OK,OK,OK,' + (SELECT STRING_AGG(CASE WHEN o < @f THEN N'DESHECHA' WHEN o = @f THEN N'ERROR' ELSE N'NO_EJECUTADA' END, N',') WITHIN GROUP (ORDER BY o) FROM (VALUES (4),(5),(6),(7)) v (o)),
               (SELECT STRING_AGG(CAST(ESTADO AS nvarchar(20)), N',') WITHIN GROUP (ORDER BY ORDEN) FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @idb),
               'x';
        SET @f += 1;
    END
    UPDATE #res SET resultado = CASE WHEN esperado = obtenido THEN 'OK' ELSE 'FALLA' END WHERE resultado = 'x';

    ---------------------------------------------------------------------
    -- PRUEBA C: modo PRUEBA no escribe en el ICG
    ---------------------------------------------------------------------
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = N'PRUEBA' WHERE CLAVE = N'MODO';
    DELETE FROM @snap WHERE etiqueta = 'antes prueba';
    INSERT @snap SELECT 'antes prueba', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
       (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
       (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO), 0, (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);
    EXEC @rcb = dbo.GH_SP_TARIFAS_ACTUALIZAR @FechaOperacion = @fecha, @Disparo = 'MANUAL', @IdEjecucion = @idb OUTPUT;
    INSERT @snap SELECT 'despues prueba', (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS),
       (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL), (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO),
       (SELECT SUM(CAST(IDTEMPORADA AS bigint)) FROM dbo.TARIFASHOTELCALENDARIO), 0, (SELECT COUNT(*) FROM dbo.TARIFASHOTELCALENDARIODEFECTO);
    INSERT #res
    SELECT N'C1 Modo PRUEBA: retorno 0 y ninguna escritura en el ICG', N'0 / PRUEBA / sin cambio',
           CONCAT(@rcb, N' / ', (SELECT MODO FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @idb), N' / ',
                  CASE WHEN EXISTS (SELECT 1 FROM @snap a1 JOIN @snap a2 ON a1.etiqueta='antes prueba' AND a2.etiqueta='despues prueba'
                       WHERE a1.temporadas=a2.temporadas AND a1.ligas=a2.ligas AND a1.precios=a2.precios AND a1.calendario=a2.calendario
                         AND a1.cal_suma=a2.cal_suma AND a1.defecto=a2.defecto) THEN N'sin cambio' ELSE N'CAMBIO' END),
           'x';
    UPDATE #res SET resultado = CASE WHEN esperado = obtenido THEN 'OK' ELSE 'FALLA' END WHERE resultado = 'x';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRAN;
    INSERT #res VALUES (N'PRUEBA INTERRUMPIDA', N'sin errores', LEFT(ERROR_MESSAGE(), 120), 'FALLA');
END CATCH

-- Restaurar siempre el modo original
UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = ISNULL(@modoOriginal, N'PRUEBA') WHERE CLAVE = N'MODO';

-- RESULTADOS
SELECT prueba, esperado, obtenido, resultado FROM #res ORDER BY prueba;
SELECT N'Fases de la ejecucion REAL de la prueba A (antes del rollback)' AS detalle, orden, fase, estado, registros, detalle AS texto FROM @fases_a ORDER BY orden;
SELECT N'Estado final de la base (no debe haber dejado nada)' AS verificacion,
       (SELECT MAX(IDTEMPORADA) FROM dbo.TEMPORADASHOTEL) AS max_temporada,
       (SELECT COUNT(*) FROM dbo.TEMPORADASHOTEL WHERE DESCRIPCION = N'2026-12-21') AS temporadas_2026_12_21,
       (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO') AS modo_actual;
DROP TABLE #res;
