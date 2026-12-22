/* =====================================================================
   Archivo     : INSTALAR_en_sede.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-22
   Que hace    :
     Instala TODO el proceso en una base de ICG con un solo comando, en este orden:
       0. Verificaciones previas: que la base sea un ICG con tarifas (si falta algo, se detiene
          y no instala nada).
       1. Scripts 001 a 008 (tablas propias, vista, procedimientos). No incluye 000 (migracion
          de nombres viejos, solo para la base de desarrollo).
       2. Verificacion final: objetos creados, MODO, y un calculo de PRUEBA (no escribe en el ICG)
          que debe dar 16 de 16 tarifas validas.
     Deja el proceso en MODO = PRUEBA (si ya estaba en REAL, no lo cambia).
   Antes de correrlo : hacer RESPALDO de la base de la sede.
   Efectos     : Crea objetos UPDATE_TARIFA_* y GH_*. No modifica tablas del ICG.
   Idempotente : si. Se puede volver a ejecutar; no pisa configuracion ni log existentes.
   Ejecutar    : desde la RAIZ del proyecto (las rutas :r son relativas a la carpeta actual):
       sqlcmd -S "<SERVIDOR\INSTANCIA>" -E -C -d <BASE_DEL_ICG> -f 65001 -b -i sql\INSTALAR_en_sede.sql
     Cambiar solo -S y -d. Tambien sirve en SSMS con "Modo SQLCMD" activado y la carpeta actual en la raiz.
   ===================================================================== */
:on error exit
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
GO

PRINT N'=== 0. Verificaciones previas en la base: ' + DB_NAME() + N' (servidor ' + @@SERVERNAME + N') ===';
DECLARE @faltan nvarchar(max) = N'';
SELECT @faltan += N' ' + t.n FROM (VALUES (N'TEMPORADASHOTEL'), (N'TARIFASHOTEL'), (N'TARIFASHOTELTEMPORADAS'), (N'PRECIOSHOTEL'),
       (N'TARIFASHOTELCALENDARIO'), (N'TARIFASHOTELCALENDARIODEFECTO'), (N'COTIZACIONES'), (N'ARTICULOSHABITACIONES')) t(n)
WHERE OBJECT_ID(N'dbo.' + t.n, N'U') IS NULL;
IF @faltan <> N'' PRINT N'Tablas del ICG que faltan:' + @faltan;
IF @faltan <> N'' THROW 51000, N'No parece una base de ICG con tarifas (ver tablas faltantes arriba). No se instalo nada.', 1;
GO
-- tarifas base 55 a 71 y temporada de precios base 4854
DECLARE @bases int = (SELECT COUNT(*) FROM dbo.TARIFASHOTEL WHERE CODTARIFA BETWEEN 55 AND 71);
DECLARE @precios int = (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL WHERE IDTEMPORADA = 4854 AND CODTARIFA BETWEEN 55 AND 71 AND PRECIO > 0);
DECLARE @cot int = (SELECT COUNT(*) FROM dbo.COTIZACIONES WHERE CODMONEDA = 2 AND FECHA >= DATEADD(DAY, -7, CAST(GETDATE() AS date)));
PRINT N'Tarifas 55 a 71 encontradas: ' + CAST(@bases AS nvarchar(10)) + N' (se esperan 17)';
PRINT N'Precios base en USD con valor, temporada 4854: ' + CAST(@precios AS nvarchar(10));
PRINT N'Cotizaciones del dolar en los ultimos 7 dias: ' + CAST(@cot AS nvarchar(10));
IF @bases = 0 OR @precios = 0 THROW 51001, N'No existen las tarifas base 55 a 71 con precios en la temporada 4854. Esta sede no tiene las bases creadas.', 1;
IF @cot = 0 PRINT N'AVISO: no hay cotizacion del dolar reciente; el calculo de prueba final puede fallar hasta que se cargue.';
IF @bases <> 17 PRINT N'AVISO: se esperaban 17 tarifas base; revisar el mapeo (002) de esta sede.';
GO

PRINT N'=== 1. Instalando scripts ===';
:r sql\001_config.sql
:r sql\002_mapeo.sql
:r sql\003_log.sql
:r sql\004_mapeo_habitacion.sql
:r sql\005_vista_precios_base.sql
:r sql\006_sp_calcular.sql
:r sql\007_sp_actualizar.sql
:r sql\008_sp_ejecutar_diario.sql
GO

PRINT N'=== 2. Verificacion final ===';
SET NOCOUNT ON;
SELECT x.n AS objeto, CASE WHEN OBJECT_ID(N'dbo.' + x.n) IS NULL THEN N'FALTA' ELSE N'OK' END AS estado
FROM (VALUES (N'UPDATE_TARIFA_CONFIG'), (N'UPDATE_TARIFA_MAPEO'), (N'UPDATE_TARIFA_MAPEO_HAB'), (N'UPDATE_TARIFA_EJECUCION'),
      (N'UPDATE_TARIFA_FASE'), (N'UPDATE_TARIFA_CALCULO'), (N'UPDATE_TARIFA_NO_SINCRONIZADA'), (N'GH_V_PRECIOS_BASE'),
      (N'GH_V_EJECUCION_ERROR'), (N'GH_SP_TARIFAS_CALCULAR'), (N'GH_SP_TARIFAS_ACTUALIZAR'), (N'GH_SP_TARIFAS_EJECUTAR_DIARIO')) x(n);
SELECT VALOR AS modo_actual FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO';
GO

PRINT N'--- Calculo de prueba (NO escribe en el ICG) ---';
DECLARE @id int, @rc int;
EXEC @rc = dbo.GH_SP_TARIFAS_CALCULAR @Disparo = 'MANUAL', @IdEjecucion = @id OUTPUT, @Modo = 'PRUEBA';
SELECT @rc AS retorno, @id AS idejecucion;
SELECT ORDEN, FASE, ESTADO, REGISTROS, DETALLE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id ORDER BY ORDEN;
SELECT TOP 20 MOTIVO, CODTARIFA_BASE, CODTARIFA_DESTINO, CODHABITACION FROM dbo.UPDATE_TARIFA_NO_SINCRONIZADA WHERE IDEJECUCION = @id;
PRINT N'Esperado: retorno 0 y "Tarifas validas: 16 de 16". Si hay exclusiones, revisar el mapeo de esta sede.';
GO
