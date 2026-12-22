/* =====================================================================
   Archivo     : 008_sp_ejecutar_diario.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : GH_SP_TARIFAS_EJECUTAR_DIARIO (procedimiento), GH_V_EJECUCION_ERROR (vista)
   Que hace    :
     PROCEDIMIENTO MAESTRO: es el unico que hay que programar. El job de SQL Server Agent de las 00:01
     ejecuta solamente:   EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;   (el job se crea a mano en cada servidor).
     Este SP llama a GH_SP_TARIFAS_ACTUALIZAR, que a su vez llama a GH_SP_TARIFAS_CALCULAR: corre TODO el proceso.
     Decide el tipo de disparo y evita repetir el trabajo:
       - @Disparo NULL: PROGRAMADO si la hora actual es menor a HORA_EJECUCION + 30 minutos
         (la corrida de las 00:01); si es mas tarde es RECUPERACION (el job se
         ejecuto tarde o se lanzo a mano mas tarde sin indicar disparo).
       - Si ya existe una ejecucion OK u OK_CON_RESPALDO del dia (mismo modo, disparo
         PROGRAMADO o RECUPERACION), no hace nada y devuelve 3 (YA_EJECUTADA).
         Un disparo MANUAL siempre ejecuta (reintento permitido, idempotente).
       - Llama a GH_SP_TARIFAS_ACTUALIZAR, que escribe solo si MODO = REAL.
     Codigos de retorno: 0 OK | 1 ERROR | 2 OMITIDA (otra ejecucion en curso) | 3 YA_EJECUTADA.
     La vista GH_V_EJECUCION_ERROR da, por cada ejecucion en ERROR, la fase que fallo y el
     motivo; sirve para revisar un fallo (y para el aviso del job, si se configura).
   Depende de  : 001, 003, 006, 007
   Efectos     : no escribe en el ICG directamente (lo hace 007 solo en MODO REAL). Log en UPDATE_TARIFA_*.
   Idempotente : si (CREATE OR ALTER).
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\008_sp_ejecutar_diario.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
GO

CREATE OR ALTER VIEW dbo.GH_V_EJECUCION_ERROR
AS
    SELECT e.IDEJECUCION, e.FECHA_OPERACION, e.DISPARO, e.MODO, e.USUARIO, e.INICIO, e.FIN, e.MENSAJE,
           f.ORDEN AS FASE_ORDEN, f.FASE, f.DETALLE AS FASE_DETALLE
    FROM dbo.UPDATE_TARIFA_EJECUCION e
    LEFT JOIN dbo.UPDATE_TARIFA_FASE f ON f.IDEJECUCION = e.IDEJECUCION AND f.ESTADO = 'ERROR'
    WHERE e.ESTADO = 'ERROR';
GO

CREATE OR ALTER PROCEDURE dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO
    @Disparo      varchar(15) = NULL,   -- NULL = automatico | PROGRAMADO | RECUPERACION | MANUAL
    @IdEjecucion  int         = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @hoy date = CAST(SYSDATETIME() AS date);
    DECLARE @modoEj varchar(10) = (SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO');
    DECLARE @hora time = ISNULL(TRY_CAST((SELECT VALOR FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'HORA_EJECUCION') AS time), '00:01');
    DECLARE @rc int;

    IF @Disparo IS NOT NULL AND @Disparo NOT IN ('PROGRAMADO','RECUPERACION','MANUAL')
    BEGIN
        RAISERROR('Disparo invalido: use PROGRAMADO, RECUPERACION, MANUAL o NULL.', 16, 1);
        RETURN 1;
    END

    IF @Disparo IS NULL
        SET @Disparo = CASE WHEN CAST(SYSDATETIME() AS time) < DATEADD(MINUTE, 30, @hora) THEN 'PROGRAMADO' ELSE 'RECUPERACION' END;

    IF @Disparo <> 'MANUAL'
    BEGIN
        SELECT TOP (1) @IdEjecucion = IDEJECUCION
        FROM dbo.UPDATE_TARIFA_EJECUCION
        WHERE FECHA_OPERACION = @hoy AND MODO = @modoEj AND ESTADO IN ('OK','OK_CON_RESPALDO')
          AND DISPARO IN ('PROGRAMADO','RECUPERACION')
        ORDER BY IDEJECUCION DESC;
        IF @IdEjecucion IS NOT NULL RETURN 3;
    END

    EXEC @rc = dbo.GH_SP_TARIFAS_ACTUALIZAR @FechaOperacion = @hoy, @Disparo = @Disparo, @IdEjecucion = @IdEjecucion OUTPUT;
    RETURN @rc;
END
GO
