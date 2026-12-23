# Lagunas y preguntas abiertas

Estado al 2026-12-21. Marcar con fecha cuando se resuelva.

## A. Para el consultor de ICG (reunión del 2026-12-22)
| # | Pregunta | Respuesta actual |
|---|---|---|
| A1 | ¿La temporada más reciente en el calendario manda sobre las anteriores, sin reasignar días pasados? | **Confirmado con datos (21/12):** en 2026 cada temporada nueva toma el calendario desde su fecha de inicio hacia adelante y la anterior conserva solo los días previos (p. ej. la 4856 quedó con 18–20/12 porque la 4857 tomó desde el 21/12). **0 inversiones** de orden en todo 2026 y la clave primaria (DIA, CODCLIENTE, CODTARIFA) permite una sola temporada por día. Falta solo el visto bueno del consultor |
| A2 | ¿El ICG toma el precio de la temporada del día de llegada o del de la reserva? | Día de llegada (confirmado por el usuario) |
| A3 | ¿Límite de temporadas o de filas en `PRECIOSHOTEL`? | **Resuelto:** no hay problema (usuario) y además hoy ya se crean ~60 temporadas cada 90 días con ~1.550 filas de precios por temporada; el proceso no aumenta el ritmo |
| A4 | ¿Qué otras tablas se llenan al crear una temporada? | **Casi resuelto con datos:** solo 4 tablas tienen filas de temporadas recientes: `PRECIOSHOTEL`, `TARIFASHOTELTEMPORADAS`, `TARIFASHOTELCALENDARIO` y **`TARIFASHOTELCALENDARIODEFECTO`** (esta última se había omitido). Las demás tablas con `IDTEMPORADA` (`DTOSOCUPACIONTEMPORADA`, `TEMPORADASDIA`, `TEMPORADASLIN`, `PRECIOSHOTELDIA`, `CARGODTOHOTELPRECIOS`, `HOTELESTARIFASEXTRAS`, `ASUNTOSARTICULOS`) tienen 0 filas: no se usan en este hotel. Confirmar con el consultor |
| A5 | ¿Copiar filas de una temporada existente o hay procedimiento de ICG? | **Resuelto (2026-12-22, consultores ICG):** las temporadas **no se crean manualmente nunca más**; las crea únicamente el proceso automático (`GH_SP_TARIFAS_EJECUTAR_DIARIO`). Solo cambian las tarifas destino con su correlativo en el listado de mapeo (`UPDATE_TARIFA_MAPEO`); el resto no se toca |
| A6 | Formato del nombre de la temporada | AAAA-MM-DD (confirmado) |
| A7 | ¿Qué hace `TARIFASHOTELCALENDARIODEFECTO` y debe actualizarse? | **Evidencia:** PK (DIA, IDTEMPORADA); 855 de 857 temporadas desde la 4000 tienen filas allí, con el mismo rango de días que se les asignó en el calendario (p. ej. 4857: 21/12/2026–28/02/2027 en ambas). Ningún objeto de la base la referencia (la usa la aplicación ICG). **Se incluye en el proceso**; confirmar con el consultor. Excepciones: 4854 (base USD, no tiene) y 4849 (temporada duplicada creada a mano) |
| A8 | ¿Qué significan las filas `TIPO='R'`? | **Resuelto en la práctica:** el artículo 1 tiene ~14.900 filas desde la temporada 4800 y **todas valen 0**; el artículo 2660 ("Desayuno Inc") tiene 367 filas, todas en 0 salvo una (30, tarifa 55, hab. 1811, temporada 4854, probablemente un dato suelto). Se copian las del artículo 1 en 0 y se ignora la 2660. No se sabe qué representan; confirmar |
| A9 | ¿Los triggers `*_CHANGE` y la sincronización soportan ~1.500 filas nuevas por día? | **Riesgo bajo:** el trigger de `PRECIOSHOTEL` solo hace `UPDATE TARIFASHOTEL SET DESCRIPCION = DESCRIPCION` por las tarifas insertadas, y el ritmo actual ya es parecido. Para no multiplicar su ejecución, el proceso insertará por lotes (`INSERT ... SELECT`) y no fila por fila. Confirmar con el consultor el efecto en la sincronización con otras sedes |
| A10 | ¿Qué temporada toma una reserva a las 23:50? | **Aclarado por la respuesta A2 (se usa la temporada del día de llegada):** el precio de un día futuro cambia a las 00:01 al reasignar el calendario, por diseño. Confirmar que el negocio lo acepta |
| A11 | ¿Se pueden crear y ejecutar objetos propios (`GH_`) en la base del ICG sin que una actualización los borre? | Hay precedente (`SP_GH_cotizacion`) — confirmar |
| A12 | ¿`IDTEMPORADA = MAX+1` es seguro? ¿Qué colores usar? | **Resuelto con datos:** no es identity (hay 18 huecos y 136 temporadas sin uso), pero el hotel ya crea una por día. Se tomará `MAX+1` con bloqueo (`UPDLOCK, HOLDLOCK`) dentro de la transacción. Los colores son libres (hay decenas de combinaciones); la simulación usa blanco (16777215) y texto negro (0) |
| A13 | ¿El `IDRANGO` es siempre 6 también en 2027? | **Resuelto:** `IDRANGO=6` cubre 2026-01-01 a 2050-12-31, es el único usado en las temporadas desde la 4700 y ya cubre días de 2027 en el calendario. Se deja en configuración |

## B. Para el usuario / negocio
| # | Pregunta | Estado |
|---|---|---|
| B1 | Tarifa base **70** ("TARIFA BASE AGENCIA MAYORISTA", precios en 0, nombre duplicado con la 67): ¿destino? ¿duplicado? | Abierta. Regla provisional: base sin precios no actualiza destino |
| B2 | Tarifas sin base (27, 28, 33, 35, 36, 38–48, 51–54): ¿siguen manuales o tendrán base? | Abierta |
| B3 | ¿A qué hora llega la cotización del día a `COTIZACIONES`? ¿Siempre antes de las 00:01? | Abierta |
| B4 | Si falta la cotización del día: ¿se usa la última o se detiene y avisa? | Propuesto: usar la última y marcar `OK_CON_RESPALDO` |
| B5 | ¿Tolerancia de variación de cotización para detectar valores erróneos? | Abierta |
| B6 | ¿Qué pasa con temporadas semanales creadas a mano en las tarifas destino? Serán tapadas por la temporada diaria | Abierta |
| B7 | ¿Quién edita las tarifas base y cómo se audita el cambio de precios en USD? | Propuesto: el log guarda USD y cotización de cada día; auditoría de cambios de las bases por trigger (opcional) |
| B8 | ¿Se limpian temporadas viejas (~550 mil filas/año)? ¿Con qué política? | Abierta |
| B9 | Destinatarios del correo de error por hotel | Abierta |
| B10 | **Tres bases con dólares distintos a lo cargado hoy:** FLYERS (base 57 → 22: 85 vs 90 USD en las habitaciones estándar), PROMO (62 → 29: 82 vs 88 en PREMIUM KING/DOBLE) y CORPORATIVA (59 → 24: habitación 5, 255 vs 225). ¿Las bases tienen el precio nuevo y falta aplicarlo, o las bases están mal? | **Abierta (decidir antes del piloto)** |
| B11 | Habitación **1722 (base) ↔ 5 (destino)**: se asumió que son la misma (MASTER PREMIUM / MASTER SUITE) porque los precios coinciden. ¿Se confirma? | Abierta (supuesto en `UPDATE_TARIFA_MAPEO_HAB`) |
| B12 | Fila de desayuno (artículo 2660, 30 USD) solo existe en la base 55 / hab. 1811 y el destino no la tiene. Se ignora. ¿Correcto? | Abierta |

## C. Técnicas / infraestructura (por sede)
| # | Pregunta | Estado |
|---|---|---|
| C1 | Edición de SQL Server en cada sede: confirmar que tenga SQL Server Agent (no Express) para el job; Database Mail solo si se quiere correo | Abierta |
| C2 | ¿Mismas tarifas base (55–71) y mismo esquema en Guaparo Suites y Buenaventura? | Abierta |
| C3 | ¿Versión de ICG igual en las 3 sedes? | Abierta |
| C4 | Zona horaria y reloj del servidor (00:01 en UTC−4) | Supuesto: UTC−4, sin horario de verano |
| C5 | Cuenta de SQL con permisos mínimos para el proceso | Por definir |
| C6 | ¿Base propia o objetos en la base del ICG? | Propuesto: dentro de la base del ICG con prefijo `GH_` |

## C bis. Gobierno del proyecto (ver `06-reglas-del-proyecto.md`)
| # | Pregunta | Estado |
|---|---|---|
| E1 | Repositorio git remoto: ¿dónde se aloja (cuenta/organización) y quién es el dueño? | Abierta |
| E2 | ¿El respaldo habitual del ICG en cada hotel cubre las tablas que escribimos? | Abierta |

## D. Resueltas
- Programación: una sola ejecución diaria a las 00:01.
- Tecnología: SQL (procedimiento almacenado), no Laravel.
- Temporadas: una nueva cada día, nombre AAAA-MM-DD, calendario a 6 meses, la última tapa a las anteriores.
- Fuente de precios: tarifas base 55–71 (`TARIFA BASE … USD`); `ZTarifa` obsoleta.
- Cotización: tabla `COTIZACIONES`, no hay API externa.
- El ICG usa el precio de la temporada del día de llegada.
