/* =====================================================================
   Archivo     : 002_mapeo.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : UPDATE_TARIFA_MAPEO (tabla)
   Que hace    :
     Crea la tabla que relaciona cada tarifa base en dolares (55-71) con la tarifa en bolivares
     que el proceso diario debe actualizar. Lo que varia por hotel va aqui, no en el codigo.
     Carga el mapeo propuesto; la tarifa 70 queda inactiva y sin destino (pendiente, laguna B1).
     Reglas: un destino activo solo puede tener una base; una base activa debe tener destino.
   Depende de  : 001_config.sql (no es obligatoria, pero va en orden)
   Efectos     : Solo crea una tabla propia. No toca tablas del ICG.
   Idempotente : si, se puede ejecutar varias veces sin error.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\002_mapeo.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.UPDATE_TARIFA_MAPEO', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_MAPEO
    (
        CODTARIFA_BASE     int            NOT NULL,   -- tarifa base en USD (55-71)
        CODTARIFA_DESTINO  int            NULL,       -- tarifa en bolivares que se actualiza
        ACTIVO             bit            NOT NULL CONSTRAINT DF_UPDATE_TARIFA_MAPEO_ACT DEFAULT (1),
        NOTAS              nvarchar(300)  NULL,
        MODIFICADO         datetime2(0)   NOT NULL CONSTRAINT DF_UPDATE_TARIFA_MAPEO_MOD DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_UPDATE_TARIFA_MAPEO PRIMARY KEY (CODTARIFA_BASE),
        CONSTRAINT CK_UPDATE_TARIFA_MAPEO_DEST CHECK (ACTIVO = 0 OR CODTARIFA_DESTINO IS NOT NULL),
        CONSTRAINT CK_UPDATE_TARIFA_MAPEO_DIF  CHECK (CODTARIFA_DESTINO IS NULL OR CODTARIFA_DESTINO <> CODTARIFA_BASE)
    );
END
GO

/* Un destino activo solo puede tener una base. */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_UPDATE_TARIFA_MAPEO_DESTINO' AND object_id = OBJECT_ID(N'dbo.UPDATE_TARIFA_MAPEO'))
    CREATE UNIQUE INDEX UX_UPDATE_TARIFA_MAPEO_DESTINO
        ON dbo.UPDATE_TARIFA_MAPEO (CODTARIFA_DESTINO)
        WHERE ACTIVO = 1 AND CODTARIFA_DESTINO IS NOT NULL;
GO

/* Mapeo propuesto (ver docs/03-diseno-proceso.md). Solo inserta lo que falta. */
INSERT INTO dbo.UPDATE_TARIFA_MAPEO (CODTARIFA_BASE, CODTARIFA_DESTINO, ACTIVO, NOTAS)
SELECT v.BASE_, v.DEST_, v.ACTIVO_, v.NOTAS_
FROM (VALUES
    (55, 20,   1, N'RACK -> RACK FULL'),
    (56, 21,   1, N'BUSINESS'),
    (57, 22,   1, N'FLYERS'),
    (58, 23,   1, N'AGENCIA'),
    (59, 24,   1, N'CORPORATIVA'),
    (60, 25,   1, N'CORPORATIVA FRECUENTE'),
    (61, 26,   1, N'CLIENTE FRECUENTE'),
    (62, 29,   1, N'PROMO'),
    (63, 30,   1, N'CONVENIO'),
    (64, 31,   1, N'ALIADOS'),
    (65, 32,   1, N'ALIADOS VIP'),
    (66, 34,   1, N'SPECIAL -> ESPECIAL'),
    (67, 49,   1, N'AGENCIA MAYORISTA'),
    (68, 37,   1, N'NOCTURNA'),
    (69, 40,   1, N'ESPECIAL VIP'),
    (70, NULL, 0, N'PENDIENTE: nombre duplicado con la 67 y precios en 0. Sin destino definido (laguna B1)'),
    (71, 50,   1, N'PAGINA WEB')
) AS v (BASE_, DEST_, ACTIVO_, NOTAS_)
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_MAPEO m WHERE m.CODTARIFA_BASE = v.BASE_);
GO
