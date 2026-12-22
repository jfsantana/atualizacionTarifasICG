# Esquema real del ICG (verificado el 2026-12-21 en GESTION_RECREO)

Los nombres de la especificación original no coinciden con los reales. Usar estos.

## Tablas

| Tabla | Para qué | Notas |
|---|---|---|
| `TEMPORADASHOTEL` | Temporadas | `IDTEMPORADA` int **sin identity** (max 4857 al 21/12), `DESCRIPCION` nvarchar(70), `COLORFONDO`, `COLORTEXTO`. Convención manual actual: "26 SEMANA 51.2". Convención nueva: **AAAA-MM-DD** (confirmado). |
| `TARIFASHOTEL` | Tarifas (catálogo) | PK `CODTARIFA`. 71 filas. Nombres truncados a 30 caracteres en las bases. |
| `TARIFASHOTELTEMPORADAS` | Liga tarifa–temporada | PK `CODTARIFA, IDTEMPORADA, CODCLIENTE, IDRANGO`. `CODCLIENTE=0`, `IDRANGO=6` (2026-2050), `CUPOS=0`, `RELEASE=0`, `DTO=0`, demás en 0. |
| `PRECIOSHOTEL` | **Precios reales** (1,07 M filas) | PK `CODTARIFA, IDTEMPORADA, CODARTICULO, CODCLIENTE, IDRANGO, CODHABITACION, TIPO, SUBTIPO`. Ver filas abajo. |
| `TARIFASHOTELCALENDARIO` | Qué temporada rige cada día **por tarifa** | PK `DIA, CODCLIENTE, CODTARIFA`; columna `IDTEMPORADA`. Una sola temporada por día y tarifa. |
| `TARIFASHOTELCALENDARIODEFECTO` | Calendario por defecto | 771 mil filas, sin `CODTARIFA`. **Pendiente de entender** (ver lagunas). |
| `TARIFASHOTELARTICULOS` | Habitaciones asociadas a cada tarifa | 550 filas; PK `CODTARIFA, CODARTICULO`. |
| `TARIFASHOTELRANGOS` | Rangos de años | `IDRANGO=6` cubre 2026-01-01 a 2050-12-31. |
| `COTIZACIONES` | Cotización | `FECHA, CODMONEDA, COTIZACION`. Dólar = `CODMONEDA 2`. Se repite el valor en fines de semana. |
| `ARTICULOS` / `ARTICULOSHABITACIONES` | Tipos de habitación | `CODARTICULO` = código de habitación (6, 7, 8, 1811…). |
| `_IMPTARIFASHOTEL` | Tabla intermedia del mapping manual | 10 columnas texto `ENDCAMPO1..10`. **El proceso nuevo no la usa.** |

## Filas de `PRECIOSHOTEL` por tarifa y temporada (ejemplo tarifa 55, temp. 4854)
- `TIPO='H', SUBTIPO=0, CODARTICULO = CODHABITACION`: precio de la habitación (una por tipo de habitación; 12–14).
- `TIPO='S', SUBTIPO=1, CODARTICULO=1` y `CODARTICULO=5`: pax adicional (valor 12 USD base). `SUBTIPO=2` = 0.
- `TIPO='R', SUBTIPO=0, CODARTICULO=1` y `2660`: filas en 0 (a verificar para qué sirven).
- Total por tarifa: 84–98 filas. ~1.500 filas por temporada completa.
- `IDRANGO=6` en todas. `CODCLIENTE=0`.

## Tarifas base en USD (fuente)
CODTARIFA 55 a 71, descripción "TARIFA BASE … USD", todas en la temporada **4854** ("26 TEMP UNICA USD"), calendario del 2026-01-01 al 2050-12-31. Solo lectura.

## Procedimientos del ICG relevantes
- `ICGDO_PR_UPDATE_TARIFASHOTEL`: lee `_IMPTARIFASHOTEL` y **solo hace UPDATE** de `PRECIOSHOTEL` ya existentes. No crea temporadas, filas ni calendario. Tiene un posible error: la actualización del pax 04 comprueba `CODARTICULO=1` pero escribe en `CODARTICULO=5`. **No lo reutilizamos.**
- `SP_GH_cotizacion(@FECHA, @DOLAR, @EURO)`: inserta en `COTIZACIONES` (monedas 2 y 3) y en `IT_VALOR_USD_BCV`.

## Triggers
`TARIFASHOTELCALENDARIO_CHANGE` y `TARIFASHOTELTEMPORADAS_CHANGE` hacen `UPDATE TARIFASHOTEL SET DESCRIPCION = DESCRIPCION` (marcan la tarifa como modificada para la sincronización de ICG). Son inocuos pero generan trabajo de réplica: tenerlo en cuenta en cargas masivas. `PRECIOSHOTEL_CHANGE` existe (contenido por revisar).

## Monedas
1 Bolívares Soberanos, 2 Dólares, 3 Euro, 6 Bolívar Digital (principal). 2 decimales en la moneda; los precios de tarifas se guardan con 4 decimales.
