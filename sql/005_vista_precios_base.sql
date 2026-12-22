/* =====================================================================
   Archivo     : 005_vista_precios_base.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : GH_V_PRECIOS_BASE (vista)
   Que hace    :
     Muestra los precios en DOLARES de las tarifas base activas (las del mapeo),
     leidos de PRECIOSHOTEL en la temporada fija de precios base (parametro
     TEMPORADA_BASE_USD de UPDATE_TARIFA_CONFIG, hoy 4854 "26 TEMP UNICA USD").
     Trae filas de habitacion (TIPO H), de pax adicional (TIPO S) y las filas TIPO R del
     articulo 1 (siempre valen 0; el destino las tiene). El articulo 2660 (desayuno) no se toma:
     el destino no lo tiene.
   Depende de  : 001_config.sql, 002_mapeo.sql
   Efectos     : Solo lee (PRECIOSHOTEL del ICG). No escribe nada.
   Modificado  : 2026-12-21 - se incluyen las filas TIPO R del articulo 1 para reproducir la estructura completa del destino.
   Idempotente : si (CREATE OR ALTER).
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\005_vista_precios_base.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
GO

CREATE OR ALTER VIEW dbo.GH_V_PRECIOS_BASE
AS
SELECT  p.CODTARIFA    AS CODTARIFA_BASE,
        p.CODHABITACION,
        p.CODARTICULO,
        p.TIPO,
        p.SUBTIPO,
        p.PRECIO       AS PRECIO_USD
FROM    dbo.PRECIOSHOTEL AS p
WHERE   p.IDTEMPORADA = (SELECT TRY_CAST(c.VALOR AS int) FROM dbo.UPDATE_TARIFA_CONFIG AS c WHERE c.CLAVE = N'TEMPORADA_BASE_USD')
  AND   (p.TIPO IN (N'H', N'S') OR (p.TIPO = N'R' AND p.CODARTICULO = 1))
  AND   p.CODTARIFA IN (SELECT m.CODTARIFA_BASE FROM dbo.UPDATE_TARIFA_MAPEO AS m WHERE m.ACTIVO = 1);
GO
