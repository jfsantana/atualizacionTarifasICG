/* =====================================================================
   Archivo     : pruebas/P2_pruebas_de_error.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : Pruebas de los casos de error de GH_SP_TARIFAS_CALCULAR (no crea objetos)
   Que hace    :
     Provoca cada error del procedimiento y comprueba el codigo de retorno, el estado de la
     ejecucion y la fase que fallo. Para provocarlos cambia TEMPORALMENTE un parametro de
     UPDATE_TARIFA_CONFIG y lo restaura siempre al terminar (aunque falle una prueba).
     Casos: cotizacion demasiado vieja (50011), variacion excesiva (50012), volumen bajo
     (50030) y parametro invalido (50001).
   Depende de  : 001, 003, 006 y al menos una ejecucion OK previa (para la prueba de volumen).
   Efectos     : Escribe filas de prueba en UPDATE_TARIFA_EJECUCION/FASE (log). Modifica y restaura
                 UPDATE_TARIFA_CONFIG. No toca tablas del ICG.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -W -s"|" -f 65001 -i sql\pruebas\P2_pruebas_de_error.sql
   ===================================================================== */
SET NOCOUNT ON;

DECLARE @resultados TABLE (prueba nvarchar(60), esperado nvarchar(30), retorno int, estado varchar(20), fase_error varchar(30), detalle nvarchar(300), resultado varchar(6));
DECLARE @id int, @rc int;
DECLARE @tol nvarchar(500) = (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'TOLERANCIA_COTIZACION_PCT');
DECLARE @vol nvarchar(500) = (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MIN_VOLUMEN_PCT');
DECLARE @dec nvarchar(500) = (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'DECIMALES_PRECIO');

BEGIN TRY
    -- 1. Cotizacion demasiado vieja: fecha 10 dias despues de la ultima cotizacion
    EXEC @rc = dbo.GH_SP_TARIFAS_CALCULAR @FechaOperacion = '2026-12-31', @IdEjecucion = @id OUTPUT;
    INSERT @resultados SELECT N'Cotizacion demasiado vieja', N'ERROR / COTIZACION', @rc, e.ESTADO,
        (SELECT TOP 1 FASE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        (SELECT TOP 1 DETALLE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        CASE WHEN @rc = 1 AND e.ESTADO = 'ERROR' THEN 'OK' ELSE 'FALLA' END
    FROM dbo.UPDATE_TARIFA_EJECUCION e WHERE e.IDEJECUCION = @id;

    -- 2. Variacion excesiva de la cotizacion
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = N'0.0001' WHERE CLAVE = N'TOLERANCIA_COTIZACION_PCT';
    EXEC @rc = dbo.GH_SP_TARIFAS_CALCULAR @FechaOperacion = '2026-12-21', @IdEjecucion = @id OUTPUT;
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = @tol WHERE CLAVE = N'TOLERANCIA_COTIZACION_PCT';
    INSERT @resultados SELECT N'Variacion excesiva de cotizacion', N'ERROR / COTIZACION', @rc, e.ESTADO,
        (SELECT TOP 1 FASE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        (SELECT TOP 1 DETALLE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        CASE WHEN @rc = 1 AND e.ESTADO = 'ERROR' THEN 'OK' ELSE 'FALLA' END
    FROM dbo.UPDATE_TARIFA_EJECUCION e WHERE e.IDEJECUCION = @id;

    -- 3. Volumen por debajo del minimo (se exige 101 % de la ejecucion anterior)
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = N'101' WHERE CLAVE = N'MIN_VOLUMEN_PCT';
    EXEC @rc = dbo.GH_SP_TARIFAS_CALCULAR @FechaOperacion = '2026-12-21', @IdEjecucion = @id OUTPUT;
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = @vol WHERE CLAVE = N'MIN_VOLUMEN_PCT';
    INSERT @resultados SELECT N'Volumen bajo', N'ERROR / CALCULO', @rc, e.ESTADO,
        (SELECT TOP 1 FASE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        (SELECT TOP 1 DETALLE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        CASE WHEN @rc = 1 AND e.ESTADO = 'ERROR' THEN 'OK' ELSE 'FALLA' END
    FROM dbo.UPDATE_TARIFA_EJECUCION e WHERE e.IDEJECUCION = @id;

    -- 4. Parametro de configuracion invalido
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = N'abc' WHERE CLAVE = N'DECIMALES_PRECIO';
    EXEC @rc = dbo.GH_SP_TARIFAS_CALCULAR @FechaOperacion = '2026-12-21', @IdEjecucion = @id OUTPUT;
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = @dec WHERE CLAVE = N'DECIMALES_PRECIO';
    INSERT @resultados SELECT N'Parametro invalido', N'ERROR / COTIZACION', @rc, e.ESTADO,
        (SELECT TOP 1 FASE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        (SELECT TOP 1 DETALLE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id AND ESTADO = 'ERROR'),
        CASE WHEN @rc = 1 AND e.ESTADO = 'ERROR' THEN 'OK' ELSE 'FALLA' END
    FROM dbo.UPDATE_TARIFA_EJECUCION e WHERE e.IDEJECUCION = @id;
END TRY
BEGIN CATCH
    -- Siempre restaurar la configuracion
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = @tol WHERE CLAVE = N'TOLERANCIA_COTIZACION_PCT';
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = @vol WHERE CLAVE = N'MIN_VOLUMEN_PCT';
    UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = @dec WHERE CLAVE = N'DECIMALES_PRECIO';
    PRINT N'Prueba interrumpida: ' + ERROR_MESSAGE();
END CATCH

SELECT * FROM @resultados;
SELECT CLAVE, VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE IN (N'TOLERANCIA_COTIZACION_PCT', N'MIN_VOLUMEN_PCT', N'DECIMALES_PRECIO');
