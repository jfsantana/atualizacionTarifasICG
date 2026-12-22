# Alcance

## Objetivo
Automatizar la actualización diaria de las tarifas de habitación en bolívares del ICG a partir de tarifas base en dólares y la cotización del día.

## Incluido
- Un procedimiento almacenado de SQL Server que, en una sola transacción, crea la temporada del día, carga los precios en bolívares y asigna el calendario a 6 meses.
- Una tabla de configuración (mapeo tarifa base → tarifa destino, parámetros).
- Una tabla de log con una fila por fase y por ejecución.
- Programación diaria a las **00:01** (una sola ejecución al día) y recuperación si el servidor estaba apagado.
- Correo cuando una ejecución falla.
- Instalación en las 3 sedes mediante scripts idénticos.

## Fuera de alcance
- Portal web, usuarios, roles, solicitudes y aprobación (descartados).
- API de tasa del BCV: se usa la cotización que ya existe en `COTIZACIONES`.
- Tarifas sin base en dólares (BOOKING, GENIUS, EXPEDIA, OTA, OMNIBEES, COMPLEMENTARY, etc.): siguen manuales mientras no exista su base.
- Talk of the Town (Aruba).
- Cualquier pantalla para editar las tarifas base: se editan en el ICG como hoy.

## Hoteles y orden
1. GH Guaparo Inn (piloto) — al menos una semana de corridas en paralelo con la carga manual.
2. GH Guaparo Suites.
3. GH Buenaventura.

## Fuentes de datos
| Qué | Dónde |
|---|---|
| Precio base en USD | `PRECIOSHOTEL` de las tarifas **55 a 71**, temporada 4854 |
| Cotización del dólar | `COTIZACIONES` (`CODMONEDA = 2`), cargada por `SP_GH_cotizacion` |
| Destino | Tarifas del ICG 20–54 según el mapeo (ver `03-diseno-proceso.md`) |

## Criterios de aceptación (piloto)
- Una corrida en la copia de pruebas produce, para cada tarifa destino, exactamente los mismos precios que la carga manual del mismo día con la misma cotización.
- Una falla provocada en cada fase deja el ICG sin cambios y queda en el log.
- Una semana de corridas diarias sin error en GHINN antes de instalar en las otras sedes.
