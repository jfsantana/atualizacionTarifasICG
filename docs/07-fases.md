# Fases del proyecto

Cada fase termina con una **salida verificable**. No se pasa a la siguiente sin cumplirla. Las lagunas citadas (A, B, C, E) están en `04-lagunas-pendientes.md`.

```
F0 Cierre de diseño → F1 Fundaciones → F2 Cálculo (sin escribir) → F3 Escritura transaccional
   → F4 Automatización → F5 Piloto GHINN → F6 Réplica a Suites y Buenaventura → F7 Cierre
```

## Fase 0. Cierre de diseño
**Objetivo:** resolver lo que bloquea el diseño del procedimiento.
- Reunión con el consultor del ICG (22/12): A1, A4, A7–A11.
- Respuestas de negocio: B1 (tarifa base 70), B2 (tarifas sin base), B3 (hora de la cotización), B4 (cotización faltante), B6.
- Decidir dónde viven los objetos (en la base del ICG con prefijo `GH_`, propuesto) y el repositorio remoto (E1).
- Rehacer la propuesta económica con el alcance nuevo (la de Fase 0 ya no aplica).

**Salida:** `04-lagunas-pendientes.md` sin abiertas de grupos A y B que bloqueen, y `03-diseno-proceso.md` actualizado.
**Bloquea:** F3 (A4, A5), F2 (B1, B2).

## Fase 1. Fundaciones (réplica `GESTION_RECREO`)
**Objetivo:** estructura propia, sin tocar datos del ICG.
- `sql/001`: `UPDATE_TARIFA_CONFIG` (parámetros, destinatarios, días de calendario).
- `sql/002`: `UPDATE_TARIFA_MAPEO` (base → destino), cargada con el mapeo propuesto.
- `sql/003`: tablas de log: `UPDATE_TARIFA_EJECUCION`, `UPDATE_TARIFA_FASE`, `UPDATE_TARIFA_CALCULO`.
- Repositorio git inicializado y `sql/README.md` vigente.

**Salida:** los scripts se ejecutan dos veces sin error (idempotentes) y las tablas existen vacías. No depende del consultor.

## Fase 2. Cálculo en modo prueba (sin escribir en el ICG)
**Objetivo:** demostrar que el cálculo reproduce lo que hoy se hace a mano.
- Obtención de cotización del día (con respaldo de la última) y validaciones de fase 1–2 de `03-diseno-proceso.md`.
- Cálculo de precios en Bs en `UPDATE_TARIFA_CALCULO` desde las bases 55–71.
- Reglas: base sin precios no actualiza destino; destino y habitación deben existir.
- Procedimiento en **modo de prueba**: calcula y registra, no escribe en el ICG.
- Comparación contra el ICG: el resultado debe coincidir con `PRECIOSHOTEL` de una temporada manual existente con la misma cotización (por ejemplo tarifa 20 en la temporada 4857 con la cotización del 21/12).

**Salida:** diferencia cero (a 4 decimales) en todas las tarifas destino mapeadas, y los casos de error (cotización 0 o ausente, base en 0) registrados en el log. Depende de B1 y B2.

## Fase 3. Escritura transaccional
**Objetivo:** crear temporada, precios y calendario en una sola transacción.
- Temporada del día `AAAA-MM-DD` con `IDTEMPORADA = MAX+1` con bloqueo; reutiliza si ya existe.
- `TARIFASHOTELTEMPORADAS` y `PRECIOSHOTEL` con la estructura confirmada por el consultor (A4, A5, A8).
- Calendario por 6 meses desde hoy, sin tocar días pasados.
- Comprobación de filas escritas contra esperadas, con `ROLLBACK` si no coinciden.
- Bloqueo de ejecución simultánea y control de volumen.
- Cada prueba de escritura anota qué filas se crearon para poder deshacerlas en la réplica.

**Salida:** ejecución real en la réplica con resultado idéntico a una carga manual; reejecución el mismo día sin duplicados; falla provocada en cada fase deja el ICG sin cambios. Depende de F0 (A4, A5).

## Fase 4. Automatización y avisos
**Objetivo:** que corra solo y avise cuando falle.
- Programación diaria a las 00:01 con un **job de SQL Server Agent** creado a mano en cada servidor; su único paso es `EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;` (procedimiento maestro). No se usan tareas de Windows.
- No repite si ya hay ejecución OK del día (el SP lo controla).
- Aviso en estado ERROR: el paso del job falla y queda en el historial del Agent; correo opcional con Database Mail.
- Disparo manual con registro del usuario.
- Revisión de seguridad y de código del procedimiento principal.

**Salida:** tres noches seguidas sin intervención en la réplica; un fallo provocado genera el correo; `sql/VALIDADOR_DE_CORRIDA.sql` da 0 FALLA después de cada corrida.

## Fase 5. Piloto en GH Guaparo Inn (producción)
**Objetivo:** validar contra la operación real.
- Levantamiento del esquema real de la sede y de la edición de SQL Server.
- Respaldo previo, instalación con scripts numerados y cuenta de mínimo privilegio.
- Primero **modo de prueba** y luego **al menos una semana en paralelo** con la carga manual; ambas deben dar el mismo resultado.
- Cutover: se desactiva la carga manual; el Excel queda como contingencia.

**Salida:** una semana de corridas diarias sin error y sin diferencias con la carga manual. Depende de C1, C3, C5, E2.

## Fase 6. Réplica a Guaparo Suites y Buenaventura
**Objetivo:** repetir la instalación sin cambiar el código.
- Verificar tarifas base (55–71) y esquema de cada sede (C2, C3); ajustar solo el mapeo y la configuración.
- Modo de prueba, paralelo y cutover en cada una.

**Salida:** una semana de corridas sin error en cada sede.

## Fase 7. Cierre
- Manual técnico por hotel (instalación, recuperación, cómo revisar el log, cómo cambiar el mapeo).
- Procedimiento de contingencia para volver a la carga manual.
- Política de limpieza de temporadas antiguas (B8).
- Entrega y registro de pendientes menores.

## Resumen
| Fase | Escribe en el ICG | Depende de | Entregable |
|---|---|---|---|
| F0 | No | Consultor, negocio | Diseño cerrado |
| F1 | No (tablas propias) | — | Tablas de configuración y log |
| F2 | No | B1, B2 | Cálculo validado |
| F3 | Réplica | A4, A5 | Procedimiento transaccional |
| F4 | Réplica | C1 | Proceso automático con avisos |
| F5 | Producción (GHINN) | C1, C3, C5, E2 | Piloto verificado |
| F6 | Producción (2 sedes) | C2, C3 | Tres hoteles en producción |
| F7 | No | — | Manuales y cierre |

Se puede avanzar F1 y buena parte de F2 mientras llegan las respuestas de F0.
