# Qué cambió respecto a los documentos de Fase 0

Los .docx de `fase0-doc/` (alcance, arquitectura técnica, propuesta económica, 11/12/2026) parten de supuestos que se contradijeron al revisar el ICG real y al cambiar el enfoque.

## Enfoque
| Fase 0 | Ahora |
|---|---|
| Portal web en PHP con usuarios, roles y aprobación | Sin portal. Procedimiento almacenado SQL + job de SQL Server Agent |
| Catálogo de tarifas en USD en base propia | Tarifas base 55–71 ya existen en el ICG |
| API de tasa del BCV | Tabla `COTIZACIONES` del ICG |
| Base propia `gh_tarifas` | Objetos `GH_` en la base del ICG (a confirmar) |
| 7 módulos, ~118 horas, 1.770 USD | Alcance mucho menor; **la propuesta económica debe rehacerse** |

## Nombres de tablas
| Fase 0 | Real |
|---|---|
| `hotelCalendario` | `TARIFASHOTELCALENDARIO` (es por tarifa, PK `DIA, CODCLIENTE, CODTARIFA`) |
| `tarifaHotel` | `TARIFASHOTEL` |
| `temporadaHotel` | `TEMPORADASHOTEL` |
| `limportTarifaHotel` | `_IMPTARIFASHOTEL` (10 columnas texto; ya no se usa) |
| Precios no mencionados | `PRECIOSHOTEL` es la tabla real de precios |

## Otros supuestos corregidos
- "Una temporada por día para todo el hotel": el calendario es **por tarifa**; la temporada diaria aplica a las tarifas destino mapeadas.
- "Borrar y rehacer el calendario": se reemplazan solo los días desde hoy, sin tocar el pasado.
- "La tabla intermedia se vacía y se llena": ya no se usa; el procedimiento de ICG (`ICGDO_PR_UPDATE_TARIFASHOTEL`) solo actualiza filas existentes y no sirve.
- La "temporada del día" no era manual-semanal en el diseño anterior; hoy el hotel usa temporadas semanales a mano ("26 SEMANA 51.2") y el sistema las reemplazará con una diaria por tarifa automática.

## Reutilizable de Fase 0
- Fases del proceso, estados de ejecución, manejo de errores, log por fase y correo solo en error.
- Orden de instalación (GHINN piloto, luego Suites y Buenaventura) y corridas en paralelo.
- Criterios de riesgo: actualizaciones del ICG que cambien tablas; modo de prueba tras cada actualización.
