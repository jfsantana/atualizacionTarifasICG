/* =====================================================================
   Archivo     : EJECUTAR_manual.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-22
   Que hace    :
     Ejecuta el proceso del dia A MANO (disparo MANUAL) y muestra el resultado:
       1. Modo actual y cotizacion mas reciente disponible.
       2. Ejecucion del proceso (GH_SP_TARIFAS_EJECUTAR_DIARIO).
       3. Resultado: estado, fases, y tarifas excluidas si las hay.
       4. Si el modo es REAL: temporada creada y calendario por tarifa.
     Segun UPDATE_TARIFA_CONFIG.MODO:
       PRUEBA : calcula y registra, NO escribe en el ICG.
       REAL   : ESCRIBE en el ICG (temporada, precios y calendario) en una sola transaccion.
     Se puede repetir el mismo dia: reutiliza la temporada del dia y no duplica.
     Para cambiar de modo (no lo hace este archivo):
       UPDATE dbo.UPDATE_TARIFA_CONFIG SET VALOR = 'REAL' WHERE CLAVE = 'MODO';   -- o 'PRUEBA'
   Depende de  : INSTALAR_en_sede.sql (o los scripts 001 a 008).
   Efectos     : En MODO REAL escribe en TEMPORADASHOTEL, TARIFASHOTELTEMPORADAS, PRECIOSHOTEL,
                 TARIFASHOTELCALENDARIO y TARIFASHOTELCALENDARIODEFECTO. Siempre escribe el log UPDATE_TARIFA_*.
   Ejecutar    : sqlcmd -S "<SERVIDOR\INSTANCIA>" -E -C -d <BASE_DEL_ICG> -W -s"|" -f 65001 -i sql\EJECUTAR_manual.sql
                 (o abrirlo en SSMS y ejecutarlo; no necesita modo SQLCMD)
   ===================================================================== */
SET NOCOUNT ON;

-- 1. Modo y cotizacion
SELECT VALOR AS modo_actual FROM dbo.UPDATE_TARIFA_CONFIG WHERE CLAVE = N'MODO';
SELECT TOP 3 FECHA, COTIZACION FROM dbo.COTIZACIONES WHERE CODMONEDA = 2 ORDER BY FECHA DESC;

-- 2. Ejecutar
DECLARE @id int, @rc int;
EXEC @rc = dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO @Disparo = 'MANUAL', @IdEjecucion = @id OUTPUT;
SELECT @rc AS retorno, @id AS idejecucion,
       CASE @rc WHEN 0 THEN 'OK' WHEN 1 THEN 'ERROR' WHEN 2 THEN 'OMITIDA (otra ejecucion en curso)' ELSE 'otro' END AS significado;

-- 3. Resultado
SELECT IDEJECUCION, FECHA_OPERACION, MODO, ESTADO, COTIZACION, FECHA_COTIZACION, ORIGEN_COTIZACION, IDTEMPORADA, MENSAJE
FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id;
SELECT ORDEN, FASE, ESTADO, REGISTROS, DETALLE FROM dbo.UPDATE_TARIFA_FASE WHERE IDEJECUCION = @id ORDER BY ORDEN;
SELECT MOTIVO, CODTARIFA_BASE, CODTARIFA_DESTINO, CODHABITACION FROM dbo.UPDATE_TARIFA_NO_SINCRONIZADA WHERE IDEJECUCION = @id;

-- 4. Solo si escribio en el ICG: temporada y calendario por tarifa
DECLARE @t int = (SELECT IDTEMPORADA FROM dbo.UPDATE_TARIFA_EJECUCION WHERE IDEJECUCION = @id AND MODO = 'REAL' AND ESTADO IN ('OK','OK_CON_RESPALDO'));
IF @t IS NOT NULL
BEGIN
    SELECT IDTEMPORADA, DESCRIPCION FROM dbo.TEMPORADASHOTEL WHERE IDTEMPORADA = @t;
    SELECT (SELECT COUNT(*) FROM dbo.PRECIOSHOTEL WHERE IDTEMPORADA = @t) AS precios,
           (SELECT COUNT(*) FROM dbo.TARIFASHOTELTEMPORADAS WHERE IDTEMPORADA = @t) AS ligas;
    SELECT CODTARIFA, COUNT(*) AS dias, MIN(DIA) AS desde, MAX(DIA) AS hasta
    FROM dbo.TARIFASHOTELCALENDARIO WHERE IDTEMPORADA = @t GROUP BY CODTARIFA ORDER BY CODTARIFA;
END
