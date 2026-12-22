/* =====================================================================
   Archivo     : 003_log.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : UPDATE_TARIFA_EJECUCION, UPDATE_TARIFA_FASE, UPDATE_TARIFA_CALCULO, UPDATE_TARIFA_NO_SINCRONIZADA (tablas)
   Que hace    :
     Crea las tablas de log y auditoria de cada ejecucion del proceso:
       - EJECUCION: una fila por corrida (fecha, disparo, modo, estado, cotizacion, temporada).
       - FASE: una fila por fase con resultado, registros y detalle del error.
       - CALCULO: precio USD, cotizacion y precio Bs de cada tarifa y habitacion (permite reconstruir cualquier dia).
       - NO_SINCRONIZADA: tarifas o habitaciones excluidas y el motivo.
     Incluye un indice unico que impide dos ejecuciones REALES AUTOMATICAS exitosas el mismo dia
     (un reintento MANUAL si esta permitido).
   Depende de  : 002_mapeo.sql (orden)
   Efectos     : Solo crea tablas propias. No toca tablas del ICG.
   Idempotente : si, se puede ejecutar varias veces sin error.
   Modificado  : 2026-12-21 - UPDATE_TARIFA_CALCULO.TIPO usa la misma collation que PRECIOSHOTEL.TIPO del ICG (Latin1_General_CS_AI)
                 para poder unir ambas tablas sin conflicto. Si la tabla existia con otra collation se recrea (solo guarda
                 calculos regenerables).
   Modificado  : 2026-12-21 - el indice unico por dia solo aplica a PROGRAMADO/RECUPERACION; el reintento MANUAL del mismo dia es valido.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\003_log.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

/* Una fila por ejecucion */
IF OBJECT_ID(N'dbo.UPDATE_TARIFA_EJECUCION', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_EJECUCION
    (
        IDEJECUCION        int IDENTITY(1,1) NOT NULL,
        FECHA_OPERACION    date              NOT NULL,                 -- dia al que corresponde la tarifa
        DISPARO            varchar(15)       NOT NULL,                 -- PROGRAMADO / MANUAL / RECUPERACION
        MODO               varchar(10)       NOT NULL,                 -- PRUEBA / REAL
        USUARIO            nvarchar(128)     NOT NULL CONSTRAINT DF_UPDATE_TARIFA_EJEC_USR DEFAULT (SUSER_SNAME()),
        INICIO             datetime2(0)      NOT NULL CONSTRAINT DF_UPDATE_TARIFA_EJEC_INI DEFAULT (SYSDATETIME()),
        FIN                datetime2(0)      NULL,
        ESTADO             varchar(20)       NOT NULL CONSTRAINT DF_UPDATE_TARIFA_EJEC_EST DEFAULT ('EN_CURSO'),
        COTIZACION         decimal(18,6)     NULL,
        FECHA_COTIZACION   date              NULL,                     -- fecha de la cotizacion usada
        ORIGEN_COTIZACION  varchar(15)       NULL,                     -- DIA / RESPALDO
        IDTEMPORADA        int               NULL,                     -- temporada del dia (solo MODO REAL)
        FILAS_ESPERADAS    int               NULL,
        FILAS_ESCRITAS     int               NULL,
        MENSAJE            nvarchar(2000)    NULL,
        CONSTRAINT PK_UPDATE_TARIFA_EJECUCION PRIMARY KEY (IDEJECUCION),
        CONSTRAINT CK_UPDATE_TARIFA_EJEC_DISPARO CHECK (DISPARO IN ('PROGRAMADO','MANUAL','RECUPERACION')),
        CONSTRAINT CK_UPDATE_TARIFA_EJEC_MODO    CHECK (MODO IN ('PRUEBA','REAL')),
        CONSTRAINT CK_UPDATE_TARIFA_EJEC_ESTADO  CHECK (ESTADO IN ('EN_CURSO','OK','OK_CON_RESPALDO','ERROR','OMITIDA'))
    );
END
GO

/* Solo una ejecucion REAL exitosa por dia entre las AUTOMATICAS (PROGRAMADO / RECUPERACION): protege contra
   que el programador la lance dos veces. Un reintento MANUAL el mismo dia si esta permitido (reemplaza los precios del dia). */
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_UPDATE_TARIFA_EJEC_DIA_OK' AND object_id = OBJECT_ID(N'dbo.UPDATE_TARIFA_EJECUCION')
           AND ISNULL(filter_definition, N'') NOT LIKE N'%DISPARO%')
    DROP INDEX UX_UPDATE_TARIFA_EJEC_DIA_OK ON dbo.UPDATE_TARIFA_EJECUCION;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_UPDATE_TARIFA_EJEC_DIA_OK' AND object_id = OBJECT_ID(N'dbo.UPDATE_TARIFA_EJECUCION'))
    CREATE UNIQUE INDEX UX_UPDATE_TARIFA_EJEC_DIA_OK
        ON dbo.UPDATE_TARIFA_EJECUCION (FECHA_OPERACION)
        WHERE MODO = 'REAL' AND ESTADO IN ('OK','OK_CON_RESPALDO') AND DISPARO IN ('PROGRAMADO','RECUPERACION');
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_UPDATE_TARIFA_EJEC_FECHA' AND object_id = OBJECT_ID(N'dbo.UPDATE_TARIFA_EJECUCION'))
    CREATE INDEX IX_UPDATE_TARIFA_EJEC_FECHA ON dbo.UPDATE_TARIFA_EJECUCION (FECHA_OPERACION DESC, IDEJECUCION DESC);
GO

/* Una fila por fase de cada ejecucion */
IF OBJECT_ID(N'dbo.UPDATE_TARIFA_FASE', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_FASE
    (
        IDFASE             int IDENTITY(1,1) NOT NULL,
        IDEJECUCION        int               NOT NULL,
        ORDEN              tinyint           NOT NULL,
        FASE               varchar(30)       NOT NULL,   -- COTIZACION, VALIDACION, CALCULO, TEMPORADA, PRECIOS, CALENDARIO, CIERRE
        ESTADO             varchar(15)       NOT NULL,   -- OK, ERROR, NO_EJECUTADA, DESHECHA
        REGISTROS          int               NULL,
        DETALLE            nvarchar(2000)    NULL,       -- mensaje de error o resumen
        REGISTRO_AFECTADO  nvarchar(200)     NULL,       -- tarifa / habitacion / fecha implicada
        INICIO             datetime2(0)      NOT NULL CONSTRAINT DF_UPDATE_TARIFA_FASE_INI DEFAULT (SYSDATETIME()),
        FIN                datetime2(0)      NULL,
        CONSTRAINT PK_UPDATE_TARIFA_FASE PRIMARY KEY (IDFASE),
        CONSTRAINT FK_UPDATE_TARIFA_FASE_EJEC FOREIGN KEY (IDEJECUCION) REFERENCES dbo.UPDATE_TARIFA_EJECUCION (IDEJECUCION),
        CONSTRAINT CK_UPDATE_TARIFA_FASE_ESTADO CHECK (ESTADO IN ('OK','ERROR','NO_EJECUTADA','DESHECHA'))
    );
    CREATE INDEX IX_UPDATE_TARIFA_FASE_EJEC ON dbo.UPDATE_TARIFA_FASE (IDEJECUCION, ORDEN);
END
GO

/* Lo calculado, fila por fila (permite reconstruir cualquier dia y auditar) */
/* TIPO debe tener la misma collation que PRECIOSHOTEL.TIPO (sensible a mayusculas). Si la tabla
   se creo con otra collation, se recrea: solo contiene calculos regenerables. */
IF OBJECT_ID(N'dbo.UPDATE_TARIFA_CALCULO', N'U') IS NOT NULL
   AND ISNULL((SELECT collation_name FROM sys.columns
               WHERE object_id = OBJECT_ID(N'dbo.UPDATE_TARIFA_CALCULO') AND name = N'TIPO'), N'') <> N'Latin1_General_CS_AI'
    DROP TABLE dbo.UPDATE_TARIFA_CALCULO;
GO

IF OBJECT_ID(N'dbo.UPDATE_TARIFA_CALCULO', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_CALCULO
    (
        IDEJECUCION        int            NOT NULL,
        CODTARIFA_BASE     int            NOT NULL,
        CODTARIFA_DESTINO  int            NOT NULL,
        CODHABITACION      int            NOT NULL,
        CODARTICULO        int            NOT NULL,
        TIPO               nvarchar(1) COLLATE Latin1_General_CS_AI NOT NULL,   -- H habitacion, S pax adicional, R
        SUBTIPO            smallint       NOT NULL,
        PRECIO_USD         decimal(18,4)  NOT NULL,
        COTIZACION         decimal(18,6)  NOT NULL,
        PRECIO_BS          decimal(18,4)  NOT NULL,
        CONSTRAINT PK_UPDATE_TARIFA_CALCULO PRIMARY KEY (IDEJECUCION, CODTARIFA_DESTINO, CODHABITACION, CODARTICULO, TIPO, SUBTIPO),
        CONSTRAINT FK_UPDATE_TARIFA_CALC_EJEC FOREIGN KEY (IDEJECUCION) REFERENCES dbo.UPDATE_TARIFA_EJECUCION (IDEJECUCION)
    );
END
GO

/* Tarifas o habitaciones excluidas de una ejecucion y por que */
IF OBJECT_ID(N'dbo.UPDATE_TARIFA_NO_SINCRONIZADA', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_NO_SINCRONIZADA
    (
        IDEJECUCION        int            NOT NULL,
        CODTARIFA_BASE     int            NOT NULL,
        CODTARIFA_DESTINO  int            NULL,
        CODHABITACION      int            NULL,
        MOTIVO             nvarchar(300)  NOT NULL,
        CONSTRAINT FK_UPDATE_TARIFA_NOSINC_EJEC FOREIGN KEY (IDEJECUCION) REFERENCES dbo.UPDATE_TARIFA_EJECUCION (IDEJECUCION)
    );
    CREATE INDEX IX_UPDATE_TARIFA_NOSINC_EJEC ON dbo.UPDATE_TARIFA_NO_SINCRONIZADA (IDEJECUCION);
END
GO
