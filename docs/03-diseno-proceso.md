# Diseño del proceso diario

## Fórmula (verificada con datos reales)
`precio_bs = precio_usd_base × COTIZACION` (dólar, del día), **4 decimales**.

Ejemplo: tarifa 20, STANDARD DOBLE, temporada 4857 = `140 × 947,4028 = 132.636,392`. Tarifa 49 = `71 × 947,4028 = 67.265,5988`.
El pax adicional (`TIPO='S'`) también es USD × cotización (12 × 947,4028).

## Mapeo tarifa base → destino (propuesto; guardarlo en tabla `UPDATE_TARIFA_MAPEO`, no en el código)
| Base | Destino | Base | Destino |
|---|---|---|---|
| 55 RACK | 20 RACK FULL | 64 ALIADOS | 31 ALIADOS |
| 56 BUSINESS | 21 BUSINESS | 65 ALIADOS VIP | 32 ALIADOS VIP |
| 57 FLYERS | 22 FLYERS | 66 SPECIAL | 34 ESPECIAL |
| 58 AGENCIA | 23 AGENCIA | 67 AGENCIA MAYORISTA | 49 AGENCIA MAYORISTA |
| 59 CORPORATIVA | 24 CORPORATIVA | 68 NOCTURNA | 37 NOCTURNA |
| 60 CORP. FREC. | 25 CORPORATIVA FRECUENTE | 69 ESPECIAL VIP | 40 ESPECIAL VIP |
| 61 CLIENTE FREC. | 26 CLIENTE FRECUENTE | 70 AGENCIA MAYORISTA (?) | **pendiente** |
| 62 PROMO | 29 PROMO | 71 PAGINA WEB | 50 PAGINA WEB |
| 63 CONVENIO | 30 CONVENIO | | |

## Cuándo corre
**Una vez al día a las 00:01** mediante un **job de SQL Server Agent** que ejecuta únicamente `EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;` (procedimiento maestro: llama a `GH_SP_TARIFAS_ACTUALIZAR`, que llama a `GH_SP_TARIFAS_CALCULAR`). La cotización del día debe estar cargada antes. Si no hay cotización del día se usa la última anterior y la ejecución queda como `OK_CON_RESPALDO` (a confirmar, ver lagunas).
Si el job corre tarde o se lanza a mano, el procedimiento no repite si ya hay ejecución OK del día. Un reintento manual el mismo día reutiliza la temporada ya creada.

## Fases (cada una deja una fila en el log)
1. **Cotización**: obtener dólar del día (o respaldo). Debe ser > 0.
2. **Validación**: tarifas base con precios > 0; destino existe en `TARIFASHOTEL`; habitación existe en `ARTICULOS`. Las que no pasan se excluyen y se registran (no abortan el proceso, salvo que ninguna pase).
3. **Cálculo** de precios en Bs (en tabla de trabajo `UPDATE_TARIFA_CALCULO`, auditable).
4. **Temporada del día**: crear/reutilizar en `TEMPORADASHOTEL` con `DESCRIPCION = AAAA-MM-DD`. `IDTEMPORADA` = `MAX+1` tomando bloqueo (no hay identity).
5. **Precios**: insertar `TARIFASHOTELTEMPORADAS` y `PRECIOSHOTEL` para cada tarifa destino válida. Estructura copiada de la temporada base (H, S, R, ver `02-esquema-icg.md`).
6. **Calendario**: para cada tarifa destino, desde hoy hasta hoy + 6 meses, `TARIFASHOTELCALENDARIO.IDTEMPORADA` = temporada del día (UPDATE si existe el día, INSERT si no). **No se tocan días anteriores a hoy.**
   - También se insertan los mismos días en `TARIFASHOTELCALENDARIODEFECTO` (DIA, IDTEMPORADA), como hace el ICG al asignar una temporada (ver `04-lagunas-pendientes.md`, A7).
7. **Cierre**: contar filas escritas contra esperadas; si no coinciden, `ROLLBACK`. Guardar estado final.

Las fases 4–6 van **en una sola transacción** (`SET XACT_ABORT ON`). Las fases 1–3 no escriben en el ICG.

## Validaciones extra
- No hay otra ejecución en curso (bloqueo de aplicación `sp_getapplock`).
- Volumen: si las filas a escribir son menos que un % configurable de la ejecución anterior, detener y avisar.
- Tolerancia de variación de cotización (por ejemplo ±15 % frente a la anterior) para detectar un valor mal cargado. Valor por definir.

## Estados de una ejecución
| Estado | Significa | Escribió en ICG | Correo |
|---|---|---|---|
| OK | Todo bien | Sí | No |
| OK_CON_RESPALDO | Usó la última cotización disponible | Sí | No (queda resaltado) |
| ERROR | Una fase falló, rollback | No | Sí, con fase y mensaje |
| OMITIDA | Había otra ejecución en curso | No | No |

## Log
Tablas propias con prefijo `UPDATE_TARIFA_`:
- `UPDATE_TARIFA_EJECUCION`: una fila por ejecución (fecha, disparo PROGRAMADO/MANUAL/RECUPERACION, cotización, origen, temporada, inicio, fin, estado).
- `UPDATE_TARIFA_FASE`: una fila por fase (orden, estado, registros, detalle de error con `ERROR_MESSAGE()`, registro afectado).
- `UPDATE_TARIFA_CALCULO`: precio USD, cotización y precio Bs por tarifa y habitación de cada ejecución (permite reconstruir cualquier día).
- `UPDATE_TARIFA_MAPEO`: configuración de mapeo.
- `UPDATE_TARIFA_CONFIG`: parámetros (días de calendario = 6 meses, % de volumen, etc.).

## Correo
Solo cuando termina en ERROR. Si el job falla, el paso termina en error (queda en el historial del Agent y puede notificar con Database Mail y un operador). El detalle está en `UPDATE_TARIFA_EJECUCION` y en la vista `GH_V_EJECUCION_ERROR`. Destinatarios en `UPDATE_TARIFA_CONFIG`.

## Despliegue por hotel
Scripts `sql/NNN_*.sql` idénticos, ejecutados con `sqlcmd`. Lo propio de cada sede (mapeo, correo, hora) va en tablas de configuración. Antes de instalar, verificar la estructura de las tablas del ICG en cada sede (versiones de ICG pueden diferir). Primera instalación: en **modo de prueba** (calcula y registra, no escribe en el ICG) y luego en paralelo con la carga manual.
