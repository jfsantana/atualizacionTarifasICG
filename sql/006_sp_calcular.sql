/* =====================================================================
   Archivo     : 006_sp_calcular.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : GH_SP_TARIFAS_CALCULAR (procedimiento almacenado)

   QUE HACE
     Calcula los precios en BOLIVARES de las tarifas destino a partir de los precios
     base en DOLARES y de la cotizacion del dolar. Es el procedimiento de la FASE 2
     (modo PRUEBA): calcula, valida y registra el resultado en las tablas de log,
     pero NO escribe nada en el ICG (no crea temporadas, ni precios, ni calendario).
     La fase 3 reutilizara esta logica dentro del procedimiento principal.

     Formula:  PRECIO_BS = ROUND( PRECIO_USD * COTIZACION , DECIMALES_PRECIO )  (4 decimales)

   PARAMETROS
     @FechaOperacion date        = NULL        Dia para el que se calcula. NULL = hoy.
     @Disparo        varchar(15) = 'MANUAL'    PROGRAMADO | MANUAL | RECUPERACION
     @IdEjecucion    int OUTPUT                Id de la ejecucion creada en UPDATE_TARIFA_EJECUCION.
     @Modo           varchar(10) = NULL        PRUEBA | REAL. NULL = el parametro MODO de UPDATE_TARIFA_CONFIG.
     @CerrarEjecucion bit        = 1           1 = cierra la ejecucion al terminar (modo prueba).
                                               0 = la deja EN_CURSO y con el bloqueo tomado; la cierra el llamador
                                                   (lo usa GH_SP_TARIFAS_ACTUALIZAR para continuar con las fases 4-7).

   VALOR DE RETORNO (RETURN)
     0 = OK (estado OK u OK_CON_RESPALDO)
     1 = ERROR (una fase fallo; ver UPDATE_TARIFA_FASE)
     2 = OMITIDA (ya habia otra ejecucion en curso)

   FASES (cada una deja una fila en UPDATE_TARIFA_FASE)
     1 COTIZACION  Toma la cotizacion del dolar de la fecha; si no existe usa la ultima
                   anterior (origen RESPALDO) hasta MAX_DIAS_COTIZACION_VIEJA dias.
                   Detiene el proceso si la cotizacion es 0, falta, es muy vieja o varia
                   mas de TOLERANCIA_COTIZACION_PCT % frente a la anterior.
     2 VALIDACION  Revisa cada tarifa del mapeo: el destino debe existir en TARIFASHOTEL,
                   la base debe tener precios > 0, y cada habitacion debe existir en el
                   ICG y estar asociada a la tarifa destino (TARIFASHOTELARTICULOS).
                   Lo que no pasa se EXCLUYE y se registra en UPDATE_TARIFA_NO_SINCRONIZADA
                   (no detiene el proceso, salvo que no quede ninguna tarifa valida).
     3 CALCULO     Multiplica USD x cotizacion y guarda cada fila en UPDATE_TARIFA_CALCULO.
                   Compara el volumen con la ejecucion anterior (MIN_VOLUMEN_PCT).

   CODIGOS DE ERROR (THROW, quedan en DETALLE de la fase)
     50001 Parametro de configuracion faltante o invalido
     50010 No hay cotizacion disponible
     50011 La cotizacion de respaldo es demasiado vieja
     50012 La cotizacion varia mas de lo permitido frente a la anterior
     50020 Ninguna tarifa valida para calcular
     50021 Habitaciones duplicadas en una tarifa destino (conflicto del mapeo de habitaciones)
     50030 El volumen de filas cae por debajo del minimo respecto a la ejecucion anterior

   MODIFICADO  : 2026-12-21 - mensajes de error armados por concatenacion y sin el caracter porcentaje (THROW lo interpreta como formato).
   MODIFICADO  : 2026-12-21 - parametros @Modo y @CerrarEjecucion (reutilizado por el SP principal 007); incluye las filas TIPO R.
   DEPENDE DE  : 001, 002, 003, 004, 005
   EFECTOS     : Lee COTIZACIONES, TARIFASHOTEL, ARTICULOSHABITACIONES, TARIFASHOTELARTICULOS
                 y la vista GH_V_PRECIOS_BASE (ICG). Escribe SOLO en las tablas UPDATE_TARIFA_*.
                 No modifica ninguna tabla del ICG.
   CONCURRENCIA: usa un bloqueo de aplicacion; si ya hay una ejecucion en curso, queda OMITIDA.
   IDEMPOTENTE : si (CREATE OR ALTER). Se puede ejecutar varias veces el mismo dia en modo PRUEBA.
   EJEMPLO     : DECLARE @id int;
                 EXEC dbo.GH_SP_TARIFAS_CALCULAR @FechaOperacion = '2026-12-21', @IdEjecucion = @id OUTPUT;
                 SELECT * FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id ORDER BY ORDEN;
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\006_sp_calcular.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
GO

CREATE OR ALTER PROCEDURE dbo.GH_SP_TARIFAS_CALCULAR
    @FechaOperacion date        = NULL,
    @Disparo        varchar(15) = 'MANUAL',
    @IdEjecucion    int         = NULL OUTPUT,
    @Modo           varchar(10) = NULL,
    @CerrarEjecucion bit        = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @fecha        date = ISNULL(@FechaOperacion, CAST(SYSDATETIME() AS date));
    DECLARE @lock         int;
    DECLARE @fase         varchar(30) = 'COTIZACION';
    DECLARE @orden        tinyint     = 1;
    DECLARE @t0           datetime2(0);
    DECLARE @msg          nvarchar(2000);
    DECLARE @n            int;
    DECLARE @modoEj       varchar(10) = 'PRUEBA';

    -- Parametros de configuracion
    DECLARE @codMoneda int, @tempBase int, @dec int, @maxDias int;
    DECLARE @tolPct decimal(9,4), @minVolPct decimal(9,4);

    -- Cotizacion
    DECLARE @cot decimal(18,6), @cotFecha date, @cotPrev decimal(18,6), @origen varchar(15);

    -- Contadores
    DECLARE @tarifasMapa int, @tarifasValidas int, @filas int, @filasPrev int;

    -- 0. Bloqueo: una sola ejecucion a la vez --------------------------------
    EXEC @lock = sp_getapplock @Resource = N'UPDATE_TARIFA_PROCESO', @LockMode = N'Exclusive',
                               @LockOwner = N'Session', @LockTimeout = 0;
    IF @lock < 0
    BEGIN
        INSERT INTO dbo.UPDATE_TARIFA_EJECUCION (FECHA_OPERACION, DISPARO, MODO, FIN, ESTADO, MENSAJE)
        VALUES (@fecha, @Disparo, 'PRUEBA', SYSDATETIME(), 'OMITIDA', N'Ya habia otra ejecucion en curso.');
        SET @IdEjecucion = SCOPE_IDENTITY();
        RETURN 2;
    END

    INSERT INTO dbo.UPDATE_TARIFA_EJECUCION (FECHA_OPERACION, DISPARO, MODO)
    VALUES (@fecha, @Disparo, 'PRUEBA');
    SET @IdEjecucion = SCOPE_IDENTITY();

    BEGIN TRY
        -----------------------------------------------------------------------
        -- FASE 1: COTIZACION
        -----------------------------------------------------------------------
        SELECT @fase = 'COTIZACION', @orden = 1, @t0 = SYSDATETIME();

        SELECT @codMoneda = TRY_CAST(VALOR AS int)          FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'CODMONEDA_COTIZACION';
        SELECT @tempBase  = TRY_CAST(VALOR AS int)          FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'TEMPORADA_BASE_USD';
        SELECT @dec       = TRY_CAST(VALOR AS int)          FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'DECIMALES_PRECIO';
        SELECT @maxDias   = TRY_CAST(VALOR AS int)          FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MAX_DIAS_COTIZACION_VIEJA';
        SELECT @tolPct    = TRY_CAST(VALOR AS decimal(9,4)) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'TOLERANCIA_COTIZACION_PCT';
        SELECT @minVolPct = TRY_CAST(VALOR AS decimal(9,4)) FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MIN_VOLUMEN_PCT';

        SET @modoEj = UPPER(ISNULL(@Modo, (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO')));
        IF @modoEj IS NULL OR @modoEj NOT IN ('PRUEBA', 'REAL')
            THROW 50001, N'El parametro MODO debe ser PRUEBA o REAL (revisar UPDATE_TARIFA_CONFIG).', 1;
        UPDATE dbo.UPDATE_TARIFA_EJECUCION SET MODO = @modoEj WHERE IDEJECUCION = @IdEjecucion;

        IF @codMoneda IS NULL OR @tempBase IS NULL OR @dec IS NULL OR @maxDias IS NULL OR @tolPct IS NULL OR @minVolPct IS NULL
            THROW 50001, N'Falta un parametro de configuracion o es invalido (revisar UPDATE_TARIFA_CONFIG).', 1;

        SELECT TOP (1) @cotFecha = CAST(FECHA AS date), @cot = CAST(COTIZACION AS decimal(18,6))
        FROM   dbo.COTIZACIONES
        WHERE  CODMONEDA = @codMoneda AND COTIZACION > 0 AND FECHA < DATEADD(DAY, 1, CAST(@fecha AS datetime))
        ORDER BY FECHA DESC;

        IF @cot IS NULL
            THROW 50010, N'No hay cotizacion del dolar disponible en COTIZACIONES.', 1;

        SET @origen = CASE WHEN @cotFecha = @fecha THEN 'DIA' ELSE 'RESPALDO' END;

        IF DATEDIFF(DAY, @cotFecha, @fecha) > @maxDias
            THROW 50011, N'La ultima cotizacion disponible es demasiado vieja.', 1;

        SELECT TOP (1) @cotPrev = CAST(COTIZACION AS decimal(18,6))
        FROM   dbo.COTIZACIONES
        WHERE  CODMONEDA = @codMoneda AND COTIZACION > 0 AND FECHA < CAST(@cotFecha AS datetime)
        ORDER BY FECHA DESC;

        IF @cotPrev IS NOT NULL AND ABS(@cot - @cotPrev) / @cotPrev * 100 > @tolPct
        BEGIN
            SET @msg = N'La cotizacion ' + CONVERT(nvarchar(30), @cot) + N' varia mas de ' + CONVERT(nvarchar(30), @tolPct)
                     + N' por ciento frente a la anterior (' + CONVERT(nvarchar(30), @cotPrev) + N').';
            THROW 50012, @msg, 1;
        END

        UPDATE dbo.UPDATE_TARIFA_EJECUCION
           SET COTIZACION = @cot, FECHA_COTIZACION = @cotFecha, ORIGEN_COTIZACION = @origen
         WHERE IDEJECUCION = @IdEjecucion;

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        VALUES (@IdEjecucion, @orden, @fase, 'OK', 1,
                N'Cotizacion ' + CONVERT(nvarchar(30), @cot) + N' del ' + CONVERT(nvarchar(10), @cotFecha, 23) + N' (origen ' + @origen + N')',
                @t0, SYSDATETIME());

        -----------------------------------------------------------------------
        -- FASE 2: VALIDACION
        -----------------------------------------------------------------------
        SELECT @fase = 'VALIDACION', @orden = 2, @t0 = SYSDATETIME();

        CREATE TABLE #mapa (CODTARIFA_BASE int NOT NULL PRIMARY KEY, CODTARIFA_DESTINO int NOT NULL);
        CREATE TABLE #hab  (CODTARIFA_BASE int NOT NULL, CODTARIFA_DESTINO int NOT NULL,
                            HAB_BASE int NOT NULL, HAB_DESTINO int NOT NULL);

        INSERT INTO #mapa (CODTARIFA_BASE, CODTARIFA_DESTINO)
        SELECT CODTARIFA_BASE, CODTARIFA_DESTINO
        FROM   dbo.UPDATE_TARIFA_MAPEO
        WHERE  ACTIVO = 1 AND CODTARIFA_DESTINO IS NOT NULL;
        SET @tarifasMapa = @@ROWCOUNT;

        -- Destino que no existe en el ICG
        INSERT INTO dbo.UPDATE_TARIFA_NO_SINCRONIZADA (IDEJECUCION, CODTARIFA_BASE, CODTARIFA_DESTINO, MOTIVO)
        SELECT @IdEjecucion, m.CODTARIFA_BASE, m.CODTARIFA_DESTINO, N'La tarifa destino no existe en TARIFASHOTEL'
        FROM   #mapa m
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTEL t WHERE t.CODTARIFA = m.CODTARIFA_DESTINO);
        DELETE m FROM #mapa m
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTEL t WHERE t.CODTARIFA = m.CODTARIFA_DESTINO);

        -- Base sin precios de habitacion mayores que cero
        INSERT INTO dbo.UPDATE_TARIFA_NO_SINCRONIZADA (IDEJECUCION, CODTARIFA_BASE, CODTARIFA_DESTINO, MOTIVO)
        SELECT @IdEjecucion, m.CODTARIFA_BASE, m.CODTARIFA_DESTINO, N'La tarifa base no tiene precios de habitacion mayores que cero'
        FROM   #mapa m
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b
                           WHERE b.CODTARIFA_BASE = m.CODTARIFA_BASE AND b.TIPO = N'H' AND b.PRECIO_USD > 0);
        DELETE m FROM #mapa m
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b
                           WHERE b.CODTARIFA_BASE = m.CODTARIFA_BASE AND b.TIPO = N'H' AND b.PRECIO_USD > 0);

        -- Habitaciones de cada tarifa base (con el codigo de destino segun UPDATE_TARIFA_MAPEO_HAB)
        INSERT INTO #hab (CODTARIFA_BASE, CODTARIFA_DESTINO, HAB_BASE, HAB_DESTINO)
        SELECT DISTINCT m.CODTARIFA_BASE, m.CODTARIFA_DESTINO, b.CODHABITACION,
               ISNULL(h.CODHAB_DESTINO, b.CODHABITACION)
        FROM   #mapa m
        JOIN   dbo.GH_V_PRECIOS_BASE b ON b.CODTARIFA_BASE = m.CODTARIFA_BASE AND b.TIPO = N'H'
        LEFT JOIN dbo.UPDATE_TARIFA_MAPEO_HAB h ON h.CODHAB_BASE = b.CODHABITACION AND h.ACTIVO = 1;

        -- Habitacion con precio 0 en la base
        INSERT INTO dbo.UPDATE_TARIFA_NO_SINCRONIZADA (IDEJECUCION, CODTARIFA_BASE, CODTARIFA_DESTINO, CODHABITACION, MOTIVO)
        SELECT @IdEjecucion, x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_BASE, N'Habitacion con precio 0 en la tarifa base'
        FROM   #hab x
        WHERE  EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b
                       WHERE b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE
                         AND b.TIPO = N'H' AND b.PRECIO_USD <= 0);
        DELETE x FROM #hab x
        WHERE  EXISTS (SELECT 1 FROM dbo.GH_V_PRECIOS_BASE b
                       WHERE b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE
                         AND b.TIPO = N'H' AND b.PRECIO_USD <= 0);

        -- Habitacion que no existe en el ICG
        INSERT INTO dbo.UPDATE_TARIFA_NO_SINCRONIZADA (IDEJECUCION, CODTARIFA_BASE, CODTARIFA_DESTINO, CODHABITACION, MOTIVO)
        SELECT @IdEjecucion, x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_DESTINO, N'La habitacion no existe en ARTICULOSHABITACIONES'
        FROM   #hab x
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.ARTICULOSHABITACIONES a WHERE a.CODARTICULO = x.HAB_DESTINO);
        DELETE x FROM #hab x
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.ARTICULOSHABITACIONES a WHERE a.CODARTICULO = x.HAB_DESTINO);

        -- Habitacion no asociada a la tarifa destino
        INSERT INTO dbo.UPDATE_TARIFA_NO_SINCRONIZADA (IDEJECUCION, CODTARIFA_BASE, CODTARIFA_DESTINO, CODHABITACION, MOTIVO)
        SELECT @IdEjecucion, x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_DESTINO, N'La habitacion no esta asociada a la tarifa destino (TARIFASHOTELARTICULOS)'
        FROM   #hab x
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELARTICULOS ta
                           WHERE ta.CODTARIFA = x.CODTARIFA_DESTINO AND ta.CODARTICULO = x.HAB_DESTINO AND ta.TIPO = N'H');
        DELETE x FROM #hab x
        WHERE  NOT EXISTS (SELECT 1 FROM dbo.TARIFASHOTELARTICULOS ta
                           WHERE ta.CODTARIFA = x.CODTARIFA_DESTINO AND ta.CODARTICULO = x.HAB_DESTINO AND ta.TIPO = N'H');

        -- Conflicto: dos habitaciones base que terminan en el mismo codigo destino
        IF EXISTS (SELECT 1 FROM #hab GROUP BY CODTARIFA_DESTINO, HAB_DESTINO HAVING COUNT(*) > 1)
            THROW 50021, N'Hay habitaciones duplicadas en una tarifa destino (revisar UPDATE_TARIFA_MAPEO_HAB).', 1;

        SELECT @tarifasValidas = COUNT(DISTINCT CODTARIFA_BASE) FROM #hab;
        IF @tarifasValidas = 0
            THROW 50020, N'Ninguna tarifa valida para calcular.', 1;

        SELECT @n = COUNT(*) FROM dbo.UPDATE_TARIFA_NO_SINCRONIZADA WHERE IDEJECUCION = @IdEjecucion;

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        VALUES (@IdEjecucion, @orden, @fase, 'OK', @tarifasValidas,
                N'Tarifas validas: ' + CONVERT(nvarchar(10), @tarifasValidas) + N' de ' + CONVERT(nvarchar(10), @tarifasMapa)
                + N'. Exclusiones registradas: ' + CONVERT(nvarchar(10), @n) + N'.',
                @t0, SYSDATETIME());

        -----------------------------------------------------------------------
        -- FASE 3: CALCULO
        -----------------------------------------------------------------------
        SELECT @fase = 'CALCULO', @orden = 3, @t0 = SYSDATETIME();

        INSERT INTO dbo.UPDATE_TARIFA_CALCULO
               (IDEJECUCION, CODTARIFA_BASE, CODTARIFA_DESTINO, CODHABITACION, CODARTICULO, TIPO, SUBTIPO,
                PRECIO_USD, COTIZACION, PRECIO_BS)
        SELECT @IdEjecucion, x.CODTARIFA_BASE, x.CODTARIFA_DESTINO, x.HAB_DESTINO,
               CASE WHEN b.TIPO = N'H' THEN x.HAB_DESTINO ELSE b.CODARTICULO END,
               b.TIPO, b.SUBTIPO,
               CAST(b.PRECIO_USD AS decimal(18,4)),
               @cot,
               CASE WHEN b.TIPO = N'R' THEN CAST(b.PRECIO_USD AS decimal(18,4))
                    ELSE ROUND(CAST(b.PRECIO_USD AS decimal(18,6)) * @cot, @dec) END
        FROM   #hab x
        JOIN   dbo.GH_V_PRECIOS_BASE b
               ON b.CODTARIFA_BASE = x.CODTARIFA_BASE AND b.CODHABITACION = x.HAB_BASE;
        SET @filas = @@ROWCOUNT;

        -- Control de volumen frente a la ultima ejecucion exitosa
        SELECT TOP (1) @filasPrev = FILAS_ESPERADAS
        FROM   dbo.UPDATE_TARIFA_EJECUCION
        WHERE  IDEJECUCION <> @IdEjecucion AND ESTADO IN ('OK', 'OK_CON_RESPALDO') AND FILAS_ESPERADAS > 0
        ORDER BY IDEJECUCION DESC;

        IF @filasPrev IS NOT NULL AND @filas < @filasPrev * @minVolPct / 100.0
        BEGIN
            SET @msg = N'El volumen cae a ' + CONVERT(nvarchar(10), @filas) + N' filas frente a ' + CONVERT(nvarchar(10), @filasPrev)
                     + N' de la ejecucion anterior (minimo ' + CONVERT(nvarchar(30), @minVolPct) + N' por ciento).';
            THROW 50030, @msg, 1;
        END

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        VALUES (@IdEjecucion, @orden, @fase, 'OK', @filas,
                N'Filas calculadas: ' + CONVERT(nvarchar(10), @filas), @t0, SYSDATETIME());

        -----------------------------------------------------------------------
        -- CIERRE
        -----------------------------------------------------------------------
        IF @CerrarEjecucion = 1
        BEGIN
            UPDATE dbo.UPDATE_TARIFA_EJECUCION
               SET ESTADO          = CASE WHEN @origen = 'RESPALDO' THEN 'OK_CON_RESPALDO' ELSE 'OK' END,
                   FIN             = SYSDATETIME(),
                   FILAS_ESPERADAS = @filas,
                   MENSAJE         = CASE WHEN @modoEj = 'PRUEBA' THEN N'Modo PRUEBA: no se escribio en el ICG. ' ELSE N'' END
                                     + N'Tarifas validas: ' + CONVERT(nvarchar(10), @tarifasValidas)
                                     + N' de ' + CONVERT(nvarchar(10), @tarifasMapa) + N'.'
             WHERE IDEJECUCION = @IdEjecucion;

            EXEC sp_releaseapplock @Resource = N'UPDATE_TARIFA_PROCESO', @LockOwner = N'Session';
        END
        ELSE
        BEGIN
            -- Queda EN_CURSO y con el bloqueo tomado: continua el llamador (fases 4 a 7).
            UPDATE dbo.UPDATE_TARIFA_EJECUCION SET FILAS_ESPERADAS = @filas WHERE IDEJECUCION = @IdEjecucion;
        END
        RETURN 0;
    END TRY
    BEGIN CATCH
        SET @msg = LEFT(ERROR_MESSAGE(), 2000);

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        VALUES (@IdEjecucion, @orden, @fase, 'ERROR', 0,
                N'[' + CONVERT(nvarchar(10), ERROR_NUMBER()) + N'] ' + @msg, ISNULL(@t0, SYSDATETIME()), SYSDATETIME());

        INSERT INTO dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN, FASE, ESTADO, REGISTROS, DETALLE, INICIO, FIN)
        SELECT @IdEjecucion, f.ORDEN, f.FASE, 'NO_EJECUTADA', 0, N'No se ejecuto por el error de una fase anterior.', SYSDATETIME(), SYSDATETIME()
        FROM (VALUES (1, 'COTIZACION'), (2, 'VALIDACION'), (3, 'CALCULO'), (4, 'TEMPORADA'), (5, 'PRECIOS'), (6, 'CALENDARIO'), (7, 'CIERRE')) AS f (ORDEN, FASE)
        WHERE f.ORDEN > @orden AND (f.ORDEN <= 3 OR @modoEj = 'REAL');

        UPDATE dbo.UPDATE_TARIFA_EJECUCION
           SET ESTADO = 'ERROR', FIN = SYSDATETIME(), MENSAJE = @msg
         WHERE IDEJECUCION = @IdEjecucion;

        EXEC sp_releaseapplock @Resource = N'UPDATE_TARIFA_PROCESO', @LockOwner = N'Session';
        RETURN 1;
    END CATCH
END
GO
