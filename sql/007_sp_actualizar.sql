/* =====================================================================
   Archivo     : 007_sp_actualizar.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : GH_SP_TARIFAS_ACTUALIZAR (procedimiento almacenado PRINCIPAL)

   QUE HACE
     Lo llama GH_SP_TARIFAS_EJECUTAR_DIARIO (el procedimiento maestro que ejecuta el job de las 00:01).
     1) Calcula los precios en bolivares (fases 1-3, las hace GH_SP_TARIFAS_CALCULAR).
     2) Si el parametro MODO de UPDATE_TARIFA_CONFIG es REAL, ESCRIBE EN EL ICG, en UNA SOLA
        TRANSACCION, la temporada del dia, sus precios y el calendario (fases 4-7).
        Si algo falla, se deshace TODO y el ICG queda exactamente como estaba.
     Si MODO es PRUEBA, solo calcula y registra (no escribe en el ICG).

   PARAMETROS
     @FechaOperacion      date        = NULL        Dia de la tarifa. NULL = hoy.
     @Disparo             varchar(15) = 'PROGRAMADO' PROGRAMADO | MANUAL | RECUPERACION
     @IdEjecucion         int OUTPUT                Id de la ejecucion en UPDATE_TARIFA_EJECUCION.
     @SimularFalloEnFase  tinyint     = NULL        SOLO PARA PRUEBAS: provoca un error en la fase 4, 5, 6 o 7
                                                   para comprobar que la transaccion se deshace. En produccion siempre NULL.

   VALOR DE RETORNO (RETURN)
     0 = OK   1 = ERROR (el ICG no se modifico)   2 = OMITIDA (ya habia otra ejecucion en curso)

   FASES (cada una deja una fila en UPDATE_TARIFA_FASE)
     1 COTIZACION  \
     2 VALIDACION   > las hace GH_SP_TARIFAS_CALCULAR (ver 006)
     3 CALCULO     /
     4 TEMPORADA   Busca la temporada del dia por nombre (AAAA-MM-DD); si no existe la crea en
                   TEMPORADASHOTEL con IDTEMPORADA = MAX+1 (con bloqueo). Si ya existe (reintento) la reutiliza.
     5 PRECIOS     Inserta la liga en TARIFASHOTELTEMPORADAS y los precios en PRECIOSHOTEL (H, S y R).
                   Si es un reintento del mismo dia, actualiza los precios que cambiaron.
     6 CALENDARIO  Asigna la temporada a cada tarifa destino desde la fecha hasta +MESES_CALENDARIO:
                   UPDATE de los dias que ya existen e INSERT de los que faltan, en TARIFASHOTELCALENDARIO,
                   y los mismos dias en TARIFASHOTELCALENDARIODEFECTO. NO toca dias anteriores a la fecha.
     7 CIERRE      Verifica que lo escrito coincide con lo esperado (precios, ligas y dias de calendario).
                   Si no coincide, ERROR y se deshace todo.
     Las fases 4-6-7 ocurren DENTRO de la transaccion. El log de esas fases se guarda DESPUES (fuera de la
     transaccion) para que sobreviva a un ROLLBACK: en un error, las fases ya hechas quedan como DESHECHA,
     la que fallo como ERROR y las siguientes como NO_EJECUTADA.

   CODIGOS DE ERROR (ademas de los de 006)
     50040 La cantidad de precios escritos no coincide con la esperada
     50041 La cantidad de ligas tarifa-temporada no coincide
     50042 Los dias de calendario asignados no coinciden
     59904..59907 Fallo simulado en la fase 4..7 (solo pruebas)

   DEPENDE DE  : 001 a 006
   EFECTOS     : MODO REAL: ESCRIBE en TEMPORADASHOTEL, TARIFASHOTELTEMPORADAS, PRECIOSHOTEL,
                 TARIFASHOTELCALENDARIO y TARIFASHOTELCALENDARIODEFECTO (todas del ICG), y en las tablas UPDATE_TARIFA_*.
                 MODO PRUEBA: solo escribe en las tablas UPDATE_TARIFA_*.
   NO TOCA     : temporadas y precios anteriores, dias de calendario anteriores a la fecha,
                 temporada base 4854 ni tarifas base 55-71, _IMPTARIFASHOTEL.
   IDEMPOTENTE : si (CREATE OR ALTER). Ejecutarlo dos veces el mismo dia deja el ICG igual que una sola vez.
   EJEMPLO     : DECLARE @id int;
                 EXEC dbo.GH_SP_TARIFAS_ACTUALIZAR @FechaOperacion = '2026-12-21', @Disparo = 'MANUAL', @IdEjecucion = @id OUTPUT;
                 SELECT * FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id ORDER BY ORDEN;
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\007_sp_actualizar.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
GO

CREATE OR ALTER PROCEDURE dbo.GH_SP_TARIFAS_ACTUALIZAR
    @FechaOperacion     date        = NULL,
    @Disparo            varchar(15) = 'PROGRAMADO',
    @IdEjecucion        int         = NULL OUTPUT,
    @SimularFalloEnFase tinyint     = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @fecha     date = ISNULL(@FechaOperacion, CAST(SYSDATETIME() AS date));
    DECLARE @modo      varchar(10) = UPPER(ISNULL((SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO'), N'PRUEBA'));
    DECLARE @rc        int;
    DECLARE @cerrar    bit = CASE WHEN @modo = 'PRUEBA' THEN 1 ELSE 0 END;

    IF @modo NOT IN ('PRUEBA', 'REAL') SET @modo = 'PRUEBA';     -- ante la duda, nunca escribir
    SET @cerrar = CASE WHEN @modo = 'PRUEBA' THEN 1 ELSE 0 END;

    -- Fases 1 a 3 (en modo REAL la ejecucion queda abierta para continuar)
    EXEC @rc = dbo.GH_SP_TARIFAS_CALCULAR
         @FechaOperacion = @fecha, @Disparo = @Disparo, @IdEjecucion = @IdEjecucion OUTPUT,
         @Modo = @modo, @CerrarEjecucion = @cerrar;

    IF @rc <> 0 OR @modo = 'PRUEBA' RETURN @rc;

    -----------------------------------------------------------------------
    -- MODO REAL: fases 4 a 7
    -----------------------------------------------------------------------
    DECLARE @meses int, @codCliente int, @idRango int, @colorFondo int, @colorTexto int;
    DECLARE @desc nvarchar(70) = CONVERT(nvarchar(10), @fecha, 23);       -- AAAA-MM-DD
    DECLARE @fechaFin date;
    DECLARE @idTemp int, @temporadaNueva bit = 0;
    DECLARE @cot decimal(18,6), @origen varchar(15), @filasEsp int;
    DECLARE @nTarifas int, @nDias int, @n int, @nUpd int, @nIns int, @nCal int, @nDef int;
    DECLARE @fase varchar(30), @orden tinyint, @t0 datetime2(0), @msg nvarchar(2000);
    DECLARE @propia bit = 0, @conPunto bit = 0;

    -- El log de las fases transaccionales se acumula aqui (sobrevive al ROLLBACK) y se guarda al final
    DECLARE @fases TABLE (ORDEN tinyint, FASE varchar(30), ESTADO varchar(15), REGISTROS int, DETALLE nvarchar(2000), INICIO datetime2(0), FIN datetime2(0));

    SELECT @cot = COTIZACION, @origen = ORIGEN_COTIZACION, @filasEsp = FILAS_ESPERADAS
    FROM   dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @IdEjecucion;

    SELECT @meses      = TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MESES_CALENDARIO';
    SELECT @codCliente = TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'CODCLIENTE';
    SELECT @idRango    = TRY_CAST(VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'IDRANGO';
    SELECT @colorFondo = ISNULL(TRY_CAST(VALOR AS int), 16777215) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'COLOR_FONDO_TEMPORADA';
    SELECT @colorTexto = ISNULL(TRY_CAST(VALOR AS int), 0)        FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'COLOR_TEXTO_TEMPORADA';

    CREATE TABLE #tarifas (CODTARIFA int PRIMARY KEY);
    CREATE TABLE #dias    (DIA date PRIMARY KEY);

    BEGIN TRY
        IF @meses IS NULL OR @codCliente IS NULL OR @idRango IS NULL
            THROW 50001, N'Falta un parametro de configuracion o es invalido (MESES_CALENDARIO, CODCLIENTE, IDRANGO).', 1;

        SET @fechaFin = DATEADD(MONTH, @meses, @fecha);

        INSERT #tarifas SELECT DISTINCT CODTARIFA_DESTINO FROM dbo.UPDATE_TARIFA_CALCULO WHERE IDEJECUCION = @IdEjecucion;
        SET @nTarifas = @@ROWCOUNT;

        INSERT #dias
        SELECT DATEADD(DAY, n - 1, @fecha)
        FROM  (SELECT TOP (DATEDIFF(DAY, @fecha, @fechaFin) + 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n FROM sys.all_columns) t;
        SET @nDias = @@ROWCOUNT;

        -- Transaccion propia, o punto de guardado si quien llama ya abrio una
        IF @@TRANCOUNT = 0 BEGIN BEGIN TRAN; SET @propia = 1; END
        ELSE BEGIN SAVE TRAN sp_tarifas_actualizar; SET @conPunto = 1; END

        -------------------------------------------------------------------
        -- FASE 4: TEMPORADA
        -------------------------------------------------------------------
        SELECT @fase = 'TEMPORADA', @orden = 4, @t0 = SYSDATETIME();
        IF @SimularFalloEnFase = 4 THROW 59904, N'Fallo simulado en la fase 4 (solo pruebas).', 1;

        SELECT @idTemp = MIN(IDTEMPORADA)
        FROM   dbo.TEMPORADASHOTEL WITH (UPDLOCK, HOLDLOCK)
        WHERE  LTRIM(RTRIM(DESCRIPCION)) = @desc;

        IF @idTemp IS NULL
        BEGIN
            SELECT @idTemp = ISNULL(MAX(IDTEMPORADA), 0) + 1 FROM dbo.TEMPORADASHOTEL WITH (UPDLOCK, HOLDLOCK);
            INSERT INTO dbo.TEMPORADASHOTEL (IDTEMPORADA, DESCRIPCION, COLORFONDO, COLORTEXTO)
            VALUES (@idTemp, @desc, @colorFondo, @colorTexto);
            SET @temporadaNueva = 1;
        END

        INSERT @fases VALUES (@orden, @fase, 'OK', 1,
               CASE WHEN @temporadaNueva = 1 THEN N'Temporada creada: ' ELSE N'Temporada existente reutilizada: ' END
               + CONVERT(nvarchar(10), @idTemp) + N' "' + @desc + N'"', @t0, SYSDATETIME());

        -------------------------------------------------------------------
        -- FASE 5: PRECIOS
        -------------------------------------------------------------------
        SELECT @fase = 'PRECIOS', @orden = 5, @t0 = SYSDATETIME();
        IF @SimularFalloEnFase = 5 THROW 59905, N'Fallo simulado en la fase 5 (solo pruebas).', 1;

        INSERT INTO dbo.TARIFASHOTELTEMPORADAS
               (CODTARIFA, IDTEMPORADA, CODCLIENTE, CUPOS, [RELEASE], DTO, IDRANGO, COMISION, PRODDESAYUNO, PRODALMUERZO, PRODCENA)
        SELECT t.CODTARIFA, @idTemp, @codCliente, 0, 0, 0, @idRango, 0, 0, 0, 0
        FROM   #tarifas t
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELTEMPORADAS x
                           WHERE x.CODTARIFA = t.CODTARIFA AND x.IDTEMPORADA = @idTemp AND x.CODCLIENTE = @codCliente AND x.IDRANGO = @idRango);
        SET @n = @@ROWCOUNT;

        -- Reintento del mismo dia: corrige los precios que cambiaron
        UPDATE p SET PRECIO = c.PRECIO_BS
        FROM   dbo.PRECIOSHOTEL p
        JOIN   dbo.UPDATE_TARIFA_CALCULO c
               ON  c.IDEJECUCION = @IdEjecucion AND p.CODTARIFA = c.CODTARIFA_DESTINO AND p.IDTEMPORADA = @idTemp
               AND p.CODARTICULO = c.CODARTICULO AND p.CODCLIENTE = @codCliente AND p.IDRANGO = @idRango
               AND p.CODHABITACION = c.CODHABITACION AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO
        WHERE  ABS(p.PRECIO - c.PRECIO_BS) >= 0.00005;
        SET @nUpd = @@ROWCOUNT;

        INSERT INTO dbo.PRECIOSHOTEL
               (CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, PRECIO, CODHABITACION, TIPO, SUBTIPO,
                DTOTEXTOSLE, PRODUCCION, PRODUCCIONEXTRAS, PRODUCCIONSERVICIOS)
        SELECT c.CODTARIFA_DESTINO, @idTemp, c.CODARTICULO, @codCliente, @idRango, c.PRECIO_BS, c.CODHABITACION, c.TIPO, c.SUBTIPO,
               NULL, 0, 0, 0
        FROM   dbo.UPDATE_TARIFA_CALCULO c
        WHERE  c.IDEJECUCION = @IdEjecucion
          AND  NOT EXISTS (SELECT 1 FROM dbo.PRECIOSHOTEL p
                           WHERE p.CODTARIFA = c.CODTARIFA_DESTINO AND p.IDTEMPORADA = @idTemp AND p.CODARTICULO = c.CODARTICULO
                             AND p.CODCLIENTE = @codCliente AND p.IDRANGO = @idRango AND p.CODHABITACION = c.CODHABITACION
                             AND p.TIPO = c.TIPO AND p.SUBTIPO = c.SUBTIPO);
        SET @nIns = @@ROWCOUNT;

        INSERT @fases VALUES (@orden, @fase, 'OK', @nIns + @nUpd,
               N'Ligas tarifa-temporada nuevas: ' + CONVERT(nvarchar(10), @n) + N'. Precios insertados: ' + CONVERT(nvarchar(10), @nIns)
               + N'; actualizados: ' + CONVERT(nvarchar(10), @nUpd) + N'.', @t0, SYSDATETIME());

        -------------------------------------------------------------------
        -- FASE 6: CALENDARIO
        -------------------------------------------------------------------
        SELECT @fase = 'CALENDARIO', @orden = 6, @t0 = SYSDATETIME();
        IF @SimularFalloEnFase = 6 THROW 59906, N'Fallo simulado en la fase 6 (solo pruebas).', 1;

        UPDATE c SET IDTEMPORADA = @idTemp
        FROM   dbo.TARIFASHOTELCALENDARIO c
        JOIN   #tarifas t ON t.CODTARIFA = c.CODTARIFA
        JOIN   #dias d    ON d.DIA = c.DIA
        WHERE  c.CODCLIENTE = @codCliente AND c.IDTEMPORADA <> @idTemp;
        SET @nUpd = @@ROWCOUNT;

        INSERT INTO dbo.TARIFASHOTELCALENDARIO (DIA, CODCLIENTE, CODTARIFA, IDTEMPORADA)
        SELECT d.DIA, @codCliente, t.CODTARIFA, @idTemp
        FROM   #tarifas t CROSS JOIN #dias d
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIO c
                           WHERE c.DIA = d.DIA AND c.CODCLIENTE = @codCliente AND c.CODTARIFA = t.CODTARIFA);
        SET @nIns = @@ROWCOUNT;

        INSERT INTO dbo.TARIFASHOTELCALENDARIODEFECTO (DIA, IDTEMPORADA)
        SELECT d.DIA, @idTemp
        FROM   #dias d
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELCALENDARIODEFECTO x WHERE x.DIA = d.DIA AND x.IDTEMPORADA = @idTemp);
        SET @nDef = @@ROWCOUNT;

        INSERT @fases VALUES (@orden, @fase, 'OK', @nUpd + @nIns,
               N'Calendario: ' + CONVERT(nvarchar(10), @nUpd) + N' dias actualizados y ' + CONVERT(nvarchar(10), @nIns)
               + N' insertados (' + CONVERT(nvarchar(10), @nTarifas) + N' tarifas, del ' + CONVERT(nvarchar(10), @fecha, 23)
               + N' al ' + CONVERT(nvarchar(10), @fechaFin, 23) + N'). Calendario por defecto: ' + CONVERT(nvarchar(10), @nDef) + N' dias.',
               @t0, SYSDATETIME());

        -------------------------------------------------------------------
        -- FASE 7: CIERRE (verificacion de lo escrito)
        -------------------------------------------------------------------
        SELECT @fase = 'CIERRE', @orden = 7, @t0 = SYSDATETIME();
        IF @SimularFalloEnFase = 7 THROW 59907, N'Fallo simulado en la fase 7 (solo pruebas).', 1;

        SELECT @n = COUNT(*) FROM dbo.PRECIOSHOTEL p JOIN #tarifas t ON t.CODTARIFA = p.CODTARIFA
        WHERE  p.IDTEMPORADA = @idTemp AND p.CODCLIENTE = @codCliente AND p.IDRANGO = @idRango;
        IF @n <> @filasEsp
        BEGIN
            SET @msg = N'Precios escritos: ' + CONVERT(nvarchar(10), @n) + N'; esperados: ' + CONVERT(nvarchar(10), @filasEsp) + N'.';
            THROW 50040, @msg, 1;
        END

        SELECT @n = COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS x JOIN #tarifas t ON t.CODTARIFA = x.CODTARIFA
        WHERE  x.IDTEMPORADA = @idTemp AND x.CODCLIENTE = @codCliente AND x.IDRANGO = @idRango;
        IF @n <> @nTarifas
        BEGIN
            SET @msg = N'Ligas tarifa-temporada: ' + CONVERT(nvarchar(10), @n) + N'; esperadas: ' + CONVERT(nvarchar(10), @nTarifas) + N'.';
            THROW 50041, @msg, 1;
        END

        SELECT @nCal = COUNT(*) FROM dbo.TARIFASHOTELCALENDARIO c JOIN #tarifas t ON t.CODTARIFA = c.CODTARIFA JOIN #dias d ON d.DIA = c.DIA
        WHERE  c.CODCLIENTE = @codCliente AND c.IDTEMPORADA = @idTemp;
        IF @nCal <> @nTarifas * @nDias
        BEGIN
            SET @msg = N'Dias de calendario asignados: ' + CONVERT(nvarchar(10), @nCal) + N'; esperados: ' + CONVERT(nvarchar(10), @nTarifas * @nDias) + N'.';
            THROW 50042, @msg, 1;
        END

        INSERT @fases VALUES (@orden, @fase, 'OK', @filasEsp,
               N'Verificado: ' + CONVERT(nvarchar(10), @filasEsp) + N' precios, ' + CONVERT(nvarchar(10), @nTarifas) + N' ligas y '
               + CONVERT(nvarchar(10), @nCal) + N' dias de calendario.', @t0, SYSDATETIME());

        -- Todo bien: confirmar
        IF @propia = 1 COMMIT TRAN;

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        SELECT @IdEjecucion, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN FROM @fases;

        UPDATE dbo.UPDATE_TARIFA_EJECUCION
           SET ESTADO         = CASE WHEN @origen = 'RESPALDO' THEN 'OK_CON_RESPALDO' ELSE 'OK' END,
               FIN            = SYSDATETIME(),
               IDTEMPORADA    = @idTemp,
               FILAS_ESCRITAS = @filasEsp,
               MENSAJE        = N'Temporada ' + CONVERT(nvarchar(10), @idTemp) + N' "' + @desc + N'" ' + CASE WHEN @temporadaNueva = 1 THEN N'creada' ELSE N'reutilizada' END
                                + N'. Precios: ' + CONVERT(nvarchar(10), @filasEsp) + N'. Tarifas: ' + CONVERT(nvarchar(10), @nTarifas) + N'.'
         WHERE IDEJECUCION = @IdEjecucion;

        EXEC sp_releaseapplock @Resource = N'UPDATE_TARIFA_PROCESO', @LockOwner = N'Session';
        RETURN 0;
    END TRY
    BEGIN CATCH
        SET @msg = LEFT(ERROR_MESSAGE(), 2000);

        -- 1) Deshacer TODO lo escrito en el ICG
        IF @propia = 1
        BEGIN
            IF @@TRANCOUNT > 0 ROLLBACK TRAN;
        END
        ELSE IF @conPunto = 1
        BEGIN
            IF XACT_STATE() = 1 ROLLBACK TRAN sp_tarifas_actualizar;
            ELSE IF XACT_STATE() = -1 ROLLBACK TRAN;      -- transaccion condenada: no admite punto de guardado
        END

        -- 2) Guardar el log (ya fuera de la transaccion): lo hecho pasa a DESHECHA, la fase que fallo a ERROR, el resto NO_EJECUTADA
        UPDATE @fases SET ESTADO = 'DESHECHA', DETALLE = DETALLE + N' [DESHECHA: ' + N'se hizo rollback]';

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        SELECT @IdEjecucion, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN FROM @fases;

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        VALUES (@IdEjecucion, ISNULL(@orden, 4), ISNULL(@fase, 'TEMPORADA'), 'ERROR', 0,
                N'[' + CONVERT(nvarchar(10), ERROR_NUMBER()) + N'] ' + @msg, ISNULL(@t0, SYSDATETIME()), SYSDATETIME());

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        SELECT @IdEjecucion, f.ORDEN, f.FASE, 'NO_EJECUTADA', 0, N'No se ejecuto por el error de una fase anterior.', SYSDATETIME(), SYSDATETIME()
        FROM (VALUES (4, 'TEMPORADA'), (5, 'PRECIOS'), (6, 'CALENDARIO'), (7, 'CIERRE')) AS f (ORDEN, FASE)
        WHERE f.ORDEN > ISNULL(@orden, 4);

        UPDATE dbo.UPDATE_TARIFA_EJECUCION
           SET ESTADO = 'ERROR', FIN = SYSDATETIME(), MENSAJE = @msg
         WHERE IDEJECUCION = @IdEjecucion;

        EXEC sp_releaseapplock @Resource = N'UPDATE_TARIFA_PROCESO', @LockOwner = N'Session';
        RETURN 1;
    END CATCH
END
GO
