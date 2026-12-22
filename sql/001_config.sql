/* =====================================================================
   Archivo     : 001_config.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : UPDATE_TARIFA_CONFIG (tabla)
   Que hace    :
     Crea la tabla de configuracion del proceso de actualizacion diaria de tarifas.
     Guarda los parametros que no deben ir en el codigo: modo (PRUEBA/REAL), moneda de cotizacion,
     temporada base en USD, meses de calendario, decimales, tolerancias y destinatarios del correo.
     Inserta los valores iniciales solo si la clave no existe (no pisa cambios manuales).
   Depende de  : Ninguna
   Efectos     : Solo crea una tabla propia. No toca tablas del ICG.
   Modificado  : 2026-12-21 - se agregan COLOR_FONDO_TEMPORADA y COLOR_TEXTO_TEMPORADA (los usa 007).
   Idempotente : si, se puede ejecutar varias veces sin error.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\001_config.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.UPDATE_TARIFA_CONFIG', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_CONFIG
    (
        CLAVE        nvarchar(50)   NOT NULL,
        VALOR        nvarchar(500)  NULL,
        DESCRIPCION  nvarchar(300)  NULL,
        MODIFICADO   datetime2(0)   NOT NULL CONSTRAINT DF_UPDATE_TARIFA_CONFIG_MOD DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_UPDATE_TARIFA_CONFIG PRIMARY KEY (CLAVE)
    );
END
GO

/* Valores iniciales: solo se insertan si la clave no existe (no pisan cambios manuales). */
INSERT INTO dbo.UPDATE_TARIFA_CONFIG (CLAVE, VALOR, DESCRIPCION)
SELECT v.CLAVE, v.VALOR, v.DESCRIPCION
FROM (VALUES
    (N'MODO',                      N'PRUEBA', N'PRUEBA = calcula y registra sin escribir en el ICG; REAL = escribe en el ICG'),
    (N'CODMONEDA_COTIZACION',      N'2',      N'Moneda de COTIZACIONES que se usa como cotizacion (2 = Dolares)'),
    (N'TEMPORADA_BASE_USD',        N'4854',   N'Temporada fija que contiene los precios base en USD (26 TEMP UNICA USD)'),
    (N'MESES_CALENDARIO',          N'6',      N'Meses hacia adelante que se asignan en el calendario desde la fecha de operacion'),
    (N'DECIMALES_PRECIO',          N'4',      N'Decimales de los precios en bolivares'),
    (N'CODCLIENTE',                N'0',      N'CODCLIENTE usado en las tablas de tarifas del ICG'),
    (N'IDRANGO',                   N'6',      N'IDRANGO del ICG (6 = 2026-2050). A verificar cuando cambie el rango'),
    (N'MAX_DIAS_COTIZACION_VIEJA', N'3',      N'Dias maximos de antiguedad de la cotizacion de respaldo antes de dar ERROR'),
    (N'TOLERANCIA_COTIZACION_PCT', N'15',     N'Variacion maxima (%) de la cotizacion frente a la anterior; mayor = ERROR. Por definir con el negocio'),
    (N'MIN_VOLUMEN_PCT',           N'50',     N'Si las filas a escribir son menos que este % de la ejecucion anterior, se detiene'),
    (N'CORREO_DESTINATARIOS',      N'',       N'Destinatarios del aviso de error, separados por punto y coma. Sin secretos'),
    (N'COLOR_FONDO_TEMPORADA',     N'16777215', N'COLORFONDO de las temporadas diarias que crea el proceso (blanco)'),
    (N'COLOR_TEXTO_TEMPORADA',     N'0',        N'COLORTEXTO de las temporadas diarias que crea el proceso (negro)'),
    (N'HORA_EJECUCION',            N'00:01',  N'Hora programada (informativa; la programacion real la hace el programador del servidor)')
) AS v (CLAVE, VALOR, DESCRIPCION)
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_CONFIG c WHERE c.CLAVE = v.CLAVE);
GO
