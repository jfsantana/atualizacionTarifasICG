/* =====================================================================
   Archivo     : 004_mapeo_habitacion.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : UPDATE_TARIFA_MAPEO_HAB (tabla)
   Que hace    :
     Guarda las EXCEPCIONES de codigo de habitacion entre la tarifa base (USD) y la
     tarifa destino (bolivares). Por defecto la habitacion se llama igual en ambas;
     solo se registran aqui las que cambian de codigo.
     Carga la excepcion detectada al comparar con el ICG: la habitacion 1722
     (MASTER PREMIUM, en la base) corresponde a la 5 (MASTER SUITE, en el destino).
   Depende de  : Ninguna
   Efectos     : Solo crea una tabla propia. No toca tablas del ICG.
   Idempotente : si, se puede ejecutar varias veces sin error.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\004_mapeo_habitacion.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.UPDATE_TARIFA_MAPEO_HAB', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UPDATE_TARIFA_MAPEO_HAB
    (
        CODHAB_BASE     int            NOT NULL,   -- codigo de habitacion en la tarifa base
        CODHAB_DESTINO  int            NOT NULL,   -- codigo de habitacion en la tarifa destino
        ACTIVO          bit            NOT NULL CONSTRAINT DF_UPDATE_TARIFA_MAPEOHAB_ACT DEFAULT (1),
        NOTAS           nvarchar(300)  NULL,
        MODIFICADO      datetime2(0)   NOT NULL CONSTRAINT DF_UPDATE_TARIFA_MAPEOHAB_MOD DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_UPDATE_TARIFA_MAPEO_HAB PRIMARY KEY (CODHAB_BASE),
        CONSTRAINT CK_UPDATE_TARIFA_MAPEOHAB_DIF CHECK (CODHAB_BASE <> CODHAB_DESTINO)
    );
END
GO

INSERT INTO dbo.UPDATE_TARIFA_MAPEO_HAB (CODHAB_BASE, CODHAB_DESTINO, ACTIVO, NOTAS)
SELECT v.B, v.D, 1, v.N
FROM (VALUES
    (1722, 5, N'MASTER PREMIUM (base) -> MASTER SUITE (destino). Detectado por comparacion de precios; PENDIENTE DE CONFIRMAR con el negocio')
) AS v (B, D, N)
WHERE NOT EXISTS (SELECT 1 FROM dbo.UPDATE_TARIFA_MAPEO_HAB m WHERE m.CODHAB_BASE = v.B);
GO
