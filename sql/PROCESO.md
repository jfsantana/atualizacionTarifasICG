# Proceso de scripts SQL — explicación de cada archivo

Este archivo explica **qué hace cada script y por qué existe**, en el orden en que se ejecutan. Se actualiza cada vez que se crea o modifica un script.
Autor: Jesus Santana. Última actualización: 2026-12-21 (Fase 4).

**Cómo leerlo:** cada script tiene su ficha con tipo, cuándo se corre, qué crea, qué toca y por qué. Los procedimientos almacenados (SP) llevan además sus parámetros, sus fases y sus códigos de error, y esa misma explicación está dentro del SP.

## Resumen
| # | Archivo | Tipo | Cuándo se corre | Toca tablas del ICG | Estado |
|---|---|---|---|---|---|
| 000 | `000_migracion_renombrar_tablas.sql` | Migración | Solo si la base ya tenía las tablas con el nombre viejo (`GH_TARIFAS_*`) | No | Ejecutado en `GESTION_RECREO` |
| 001 | `001_config.sql` | Tabla + datos iniciales | **Una sola vez** por hotel (se puede repetir sin riesgo) | No | Instalado en `GESTION_RECREO` |
| 002 | `002_mapeo.sql` | Tabla + datos iniciales | **Una sola vez** por hotel | No | Instalado en `GESTION_RECREO` |
| 003 | `003_log.sql` | 4 tablas de log | **Una sola vez** por hotel | No | Instalado en `GESTION_RECREO` |
| 004 | `004_mapeo_habitacion.sql` | Tabla + datos iniciales | **Una sola vez** por hotel | No | Instalado en `GESTION_RECREO` |
| 005 | `005_vista_precios_base.sql` | Vista | Una sola vez (se puede repetir) | Solo lee | Instalado en `GESTION_RECREO` |
| 006 | `006_sp_calcular.sql` | **Procedimiento almacenado** | Se instala una vez; **lo ejecuta el proceso diario** | Solo lee | Instalado en `GESTION_RECREO` |
| 007 | `007_...` | SP principal con escritura transaccional | Se instala una vez; corre **cada día a las 00:01** | **Escribe** | Instalado y probado (Fase 3) |
| 008 | `008_sp_ejecutar_diario.sql` | **SP MAESTRO** + vista de errores | Se instala una vez; **lo ejecuta el job de SQL Server Agent (00:01)** | No directamente (llama a 007) | Instalado y probado (Fase 4) |
| VAL | `VALIDADOR_DE_CORRIDA.sql` | Validador de corrida (solo lectura) | Después de cada corrida, a mano | Solo lee | Probado en `GESTION_RECREO` |
| INST | `INSTALAR_en_sede.sql` | Instalador de todo en una sede | **Una vez por sede** (se puede repetir) | No | Probado en `GESTION_RECREO` |
| EJEC | `EJECUTAR_manual.sql` | Corrida manual con resultado | Cuando se quiera correr el proceso a mano | **Escribe solo si `MODO = REAL`** | Probado en modo PRUEBA |
| CMP | `pruebas/CONSULTAS_comparar_antes_despues.sql` | Consultas de revisión (antes vs después) | Después de una corrida real | Solo lee | Disponible |
| P3 | `pruebas/P3_pruebas_escritura.sql` | Pruebas de escritura con rollback | Cuando se modifique 007 | Escribe y **deshace** | Disponible |
| SIM | `pruebas/SIMULACION_proceso_completo.sql` | Simulación de solo lectura | Cuando se quiera revisar el proceso completo con el negocio o el consultor | Solo lee | Disponible |
| P2 | `pruebas/P2_*.sql` | Consultas de verificación | Cuando se quiera comprobar | Solo leen | Disponibles |


---

## 000 — `000_migracion_renombrar_tablas.sql` · Renombrar las tablas
- **Tipo:** migración (usa `sp_rename`).
- **Cuándo se corre:** solo en una base que ya tenga las tablas con el nombre viejo `GH_TARIFAS_*`. En una instalación nueva no hace nada. Va **antes** del 001.
- **Qué hace:** aplica la regla de nombres: **todas las tablas de la aplicación empiezan con `UPDATE_TARIFA_`** para ubicarlas fácilmente. Renombra las siete tablas (por ejemplo `GH_TARIFAS_CONFIG` pasa a `UPDATE_TARIFA_CONFIG`) y también sus restricciones e índices, **conservando todos los datos**.
- **Después de correrlo:** volver a ejecutar el 005 y el 006, porque la vista y el procedimiento hacen referencia a las tablas por nombre.

## 001 — `001_config.sql` · Configuración del proceso
- **Tipo:** tabla (`UPDATE_TARIFA_CONFIG`) con datos iniciales.
- **Cuándo se corre:** una sola vez al instalar en un hotel. Si se repite no pisa los valores que ya se hayan cambiado.
- **Qué hace:** crea la tabla donde viven los **parámetros del proceso** para no escribirlos dentro del código: el modo (`PRUEBA` o `REAL`), la moneda de la cotización (dólar = 2), la temporada que guarda los precios base en USD (4854), cuántos meses de calendario se llenan (6), los decimales de los precios (4), tolerancias de seguridad y los destinatarios del correo de error.
- **Por qué existe:** cada hotel puede tener valores distintos y así se cambian con una consulta, sin tocar ningún procedimiento.
- **Qué NO hace:** no guarda las tarifas ni los precios. Las tarifas siguen en las tablas del ICG.
- **Modificado 2026-12-21:** se agregaron `COLOR_FONDO_TEMPORADA`, `COLOR_TEXTO_TEMPORADA` (colores de la temporada nueva) y `HORA_EJECUCION` (00:01; la usa 008 para distinguir PROGRAMADO de RECUPERACION).
- **Importante:** arranca en modo `PRUEBA`, por lo que el proceso no escribirá en el ICG hasta que alguien cambie `MODO` a `REAL`.

## 002 — `002_mapeo.sql` · Mapeo tarifa base → tarifa destino
- **Tipo:** tabla (`UPDATE_TARIFA_MAPEO`) con datos iniciales.
- **Cuándo se corre:** una sola vez por hotel.
- **Qué hace:** relaciona cada **tarifa base en dólares** (códigos 55 a 71) con la **tarifa en bolívares** que se debe actualizar cada día (por ejemplo, la base 55 "RACK" actualiza la tarifa 20 "RACK FULL").
- **Por qué existe:** el ICG no sabe qué base corresponde a cada tarifa; esa regla es del negocio y puede variar por hotel.
- **Reglas que protege:** un destino activo solo puede tener una base; una base activa debe tener destino; una tarifa no puede apuntarse a sí misma.
- **Pendiente:** la base 70 queda inactiva y sin destino hasta resolver la laguna B1.

## 003 — `003_log.sql` · Log y auditoría
- **Tipo:** cuatro tablas.
  - `UPDATE_TARIFA_EJECUCION`: una fila por corrida (fecha, quién la lanzó, modo, estado, cotización, temporada).
  - `UPDATE_TARIFA_FASE`: una fila por fase de cada corrida, con su resultado y el detalle del error.
  - `UPDATE_TARIFA_CALCULO`: precio USD, cotización y precio en bolívares de cada tarifa y habitación. Permite reconstruir cualquier día.
  - `UPDATE_TARIFA_NO_SINCRONIZADA`: tarifas o habitaciones que se dejaron fuera y el motivo.
- **Cuándo se corre:** una sola vez por hotel.
- **Qué hace:** deja lista la estructura donde el proceso **registra todo lo que hace**, para poder revisar qué pasó cada noche y avisar cuando algo falla.
- **Protección clave:** un índice único impide que haya **dos ejecuciones reales exitosas automáticas el mismo día**, aunque el proceso se lance dos veces. **Modificado 2026-12-21:** el índice solo aplica a `MODO = REAL` y disparo `PROGRAMADO`/`RECUPERACION`; un reintento `MANUAL` el mismo día sí se permite (es idempotente). `UPDATE_TARIFA_CALCULO.TIPO` usa la collation del ICG (`Latin1_General_CS_AI`); si la tabla existía con otra se recrea (solo guarda cálculos regenerables).

---

## 004 — `004_mapeo_habitacion.sql` · Excepciones de código de habitación
- **Tipo:** tabla (`UPDATE_TARIFA_MAPEO_HAB`) con datos iniciales.
- **Cuándo se corre:** una sola vez por hotel.
- **Qué hace:** guarda solo las habitaciones que **cambian de código** entre la tarifa base y la tarifa destino. Por defecto una habitación se llama igual en ambas; aquí se anotan las excepciones.
- **Por qué existe:** al comparar con el ICG apareció una diferencia: en la base la habitación es la **1722 (MASTER PREMIUM)** y en el destino es la **5 (MASTER SUITE)**. Los precios coinciden (465 USD en la tarifa RACK), así que son la misma habitación. Sin esta tabla esa habitación se perdería.
- **Pendiente:** confirmar con el negocio que 1722 → 5 es correcto (queda anotado en la fila).

## 005 — `005_vista_precios_base.sql` · Precios base en dólares
- **Tipo:** vista (`GH_V_PRECIOS_BASE`).
- **Qué hace:** muestra los precios en USD de las tarifas base activas (las del mapeo), leyéndolos de `PRECIOSHOTEL` en la temporada fija de precios base (parámetro `TEMPORADA_BASE_USD`, hoy 4854).
- **Qué trae y qué no:** habitaciones (`TIPO H`) y pax adicional (`TIPO S`). **Modificado 2026-12-21:** también trae las filas `TIPO R` del artículo 1 (siempre 0 en el ICG), para que cada tarifa destino quede con sus 84 filas. El artículo 2660 (desayuno) se ignora.
- **Por qué existe:** es la única puerta de entrada a los precios base; el procedimiento no lee `PRECIOSHOTEL` directamente para esta parte.

## 006 — `006_sp_calcular.sql` · **SP** `GH_SP_TARIFAS_CALCULAR` (Fase 2, modo prueba)
- **Qué hace:** calcula los precios en bolívares de las tarifas destino: `PRECIO_BS = ROUND(PRECIO_USD × cotización, 4)`. **No escribe en el ICG**: solo deja el resultado y el log en las tablas `UPDATE_TARIFA_*`.
- **Parámetros:** `@FechaOperacion` (por defecto hoy), `@Disparo` (`PROGRAMADO`/`MANUAL`/`RECUPERACION`), `@IdEjecucion` (salida). **Agregados 2026-12-21:** `@Modo` (fuerza `PRUEBA`/`REAL`; por defecto lee `MODO`) y `@CerrarEjecucion` (0 = la deja `EN_CURSO` reteniendo el bloqueo para que 007 siga con la escritura).
- **Retorno:** `0` OK · `1` ERROR · `2` OMITIDA (ya había otra ejecución).
- **Fases:**
  1. **COTIZACIÓN:** toma la del día; si falta usa la última anterior (`RESPALDO`) hasta 3 días. Error si es 0, no existe, es muy vieja o varía más del 15 % frente a la anterior.
  2. **VALIDACIÓN:** revisa cada tarifa: el destino existe, la base tiene precios, la habitación existe y está asociada al destino. Lo que no pasa se **excluye** y se registra en `UPDATE_TARIFA_NO_SINCRONIZADA` (no detiene el proceso, salvo que no quede ninguna tarifa válida).
  3. **CÁLCULO:** multiplica y guarda cada fila en `UPDATE_TARIFA_CALCULO`. Compara el volumen con la ejecución anterior.
- **Errores:** 50001 parámetro inválido · 50010 sin cotización · 50011 cotización muy vieja · 50012 variación excesiva · 50020 ninguna tarifa válida · 50021 habitaciones duplicadas · 50030 volumen bajo.
- **Seguridad de ejecución:** usa un bloqueo; si ya hay una ejecución en curso, la nueva queda `OMITIDA`.
- **Resultado verificado (21/12/2026):** 16 tarifas válidas, 1.212 filas (1.010 de habitación/pax + 202 filas R), cotización 947,4028.

## 007 — `007_sp_actualizar.sql` · **SP** `GH_SP_TARIFAS_ACTUALIZAR` (Fase 3)

**Qué hace.** Es el procedimiento principal del día. Lee `MODO`; llama a `GH_SP_TARIFAS_CALCULAR` (fases 1–3) y, solo en modo `REAL`, escribe en el ICG en **una sola transacción** (fases 4–7):

| Fase | Qué hace |
|---|---|
| 4 TEMPORADA | Busca la temporada con `DESCRIPCION = AAAA-MM-DD`; si no existe crea `MAX(IDTEMPORADA)+1` (idempotente). |
| 5 PRECIOS | Inserta la liga tarifa-temporada y los precios (`PRECIOSHOTEL`); actualiza los que cambiaron. |
| 6 CALENDARIO | Asigna la temporada del día a cada tarifa **desde hoy hasta hoy + 6 meses** (UPDATE de días existentes, INSERT de los que faltan) y llena `TARIFASHOTELCALENDARIODEFECTO`. Nunca toca días pasados. |
| 7 CIERRE | Verifica conteos (errores 50040/50041/50042). |

**Parámetros:** `@FechaOperacion` (por defecto hoy), `@Disparo` (`PROGRAMADO`, `MANUAL`, `RECUPERACION`), `@IdEjecucion` (salida), `@SimularFalloEnFase` (solo pruebas, 4–7; errores 59904–59907).
**Retorno:** 0 OK, 1 ERROR, 2 OMITIDA (otra ejecución en curso).
**Si algo falla:** `ROLLBACK`; el ICG queda como estaba. El log por fase queda en `UPDATE_TARIFA_FASE` (fases anteriores `DESHECHA`, la que falló `ERROR`, el resto `NO_EJECUTADA`), guardado fuera de la transacción mediante una variable de tabla.
**Toca:** `TEMPORADASHOTEL`, `TARIFASHOTELTEMPORADAS`, `PRECIOSHOTEL`, `TARIFASHOTELCALENDARIO`, `TARIFASHOTELCALENDARIODEFECTO` (solo en `REAL`) y las tablas `UPDATE_TARIFA_*`.

**Pruebas — `pruebas/P3_pruebas_escritura.sql`** (resultado 2026-12-21, todo OK): ejecución REAL dentro de una transacción que se deshace (1 temporada, 16 ligas, 1212 precios, 1808 días nuevos + 1120 actualizados, 183 filas por defecto; precios escritos = calculados; días pasados sin cambio; reintento el mismo día no duplica; tras `ROLLBACK` la base queda igual); fallo provocado en las fases 4, 5, 6 y 7 (ICG sin cambios y log correcto); modo `PRUEBA` no escribe nada. El script restaura `MODO` al terminar.

## 008 — `008_sp_ejecutar_diario.sql` · **SP** `GH_SP_TARIFAS_EJECUTAR_DIARIO` y vista `GH_V_EJECUCION_ERROR` (Fase 4)
- **Qué hace:** es el **PROCEDIMIENTO MAESTRO: corre todo el proceso y es el único que hay que programar.** El job de SQL Server Agent de las 00:01 ejecuta solamente `EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;`. Decide el tipo de disparo, evita repetir el trabajo y llama a 007 (que llama a 006). Cadena completa: `EJECUTAR_DIARIO` (008) → `ACTUALIZAR` (007, fases 4–7) → `CALCULAR` (006, fases 1–3).
- **Parámetros:** `@Disparo` (`NULL` = automático, o `PROGRAMADO`/`RECUPERACION`/`MANUAL`), `@IdEjecucion` (salida).
- **Lógica:**
  1. Disparo automático: `PROGRAMADO` si la hora actual es menor a `HORA_EJECUCION` + 30 min (la corrida de las 00:01); si es más tarde es `RECUPERACION` (el job corrió tarde o se lanzó a mano sin indicar disparo).
  2. Si ya hay una ejecución `OK`/`OK_CON_RESPALDO` del día (mismo modo, `PROGRAMADO` o `RECUPERACION`) no hace nada y devuelve 3. Un `MANUAL` siempre ejecuta.
  3. Llama a `GH_SP_TARIFAS_ACTUALIZAR`, que solo escribe en el ICG si `MODO = REAL`.
- **Retorno:** `0` OK · `1` ERROR · `2` OMITIDA (otra corrida en curso) · `3` YA_EJECUTADA.
- **Vista `GH_V_EJECUCION_ERROR`:** por cada ejecución en ERROR, la fase que falló y el motivo.
- **Qué NO hace:** no envía correo ni crea el job: el job lo crea el usuario **a mano** en cada servidor.

## El job de SQL Server Agent (se crea a mano en cada servidor, Fase 4)
- **Regla del negocio (2026-12-22, consultores ICG):** las temporadas **no se crean manualmente nunca más**: solo las crea este proceso. Solo cambian las tarifas destino que tienen su correlativo en `UPDATE_TARIFA_MAPEO`; las demás no se tocan. **QAS (`10.0.0.44\GHINN_LAB`) corre en `MODO = REAL` con el job automático desde el 2026-12-23.**
- **Decisión (2026-12-22):** la programación es un **job de SQL Server Agent**; **no se usan tareas de Windows ni scripts de PowerShell** (se eliminaron `scripts/ejecutar_diario.ps1` y `scripts/registrar_tarea.ps1`). El job lo crea el usuario manualmente; no hay script que lo cree.
- **Datos del job:** nombre sugerido `GH_Tarifas_Diario`; programación diaria a las **00:01**; un paso de tipo T-SQL, en la base del ICG, con este texto (el `THROW` hace que el job quede en rojo si el proceso termina en ERROR):
```sql
DECLARE @id int, @rc int;
EXEC @rc = dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO @IdEjecucion = @id OUTPUT;
IF @rc = 1 THROW 52000, N'GH Tarifas: la actualizacion diaria termino en ERROR. Ver UPDATE_TARIFA_EJECUCION y GH_V_EJECUCION_ERROR.', 1;
```
  Equivale a `EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;` más el aviso de fallo. El job **no cambia `MODO`**: solo escribe en el ICG si `MODO = REAL`.
- **Revisar una corrida:** `VALIDADOR_DE_CORRIDA.sql` (abajo). Ver errores: `SELECT * FROM dbo.GH_V_EJECUCION_ERROR ORDER BY IDEJECUCION DESC;`.
- **Pendiente:** observar varias noches en la réplica y en la sede; aviso por correo opcional (Database Mail + operador); confirmar que cada sede tenga SQL Server Agent (C1).

## `VALIDADOR_DE_CORRIDA.sql` — Validador de corrida
- **Qué hace:** se ejecuta **a mano después de una corrida** (la del job o una manual) y muestra una tabla de verificaciones con `OK`, `FALLA`, `AVISO`, `INFO` o `N/A`, y un **veredicto** final. Solo lee; no modifica nada. Por defecto valida el día de hoy (se cambia `@Fecha`).
- **Qué revisa:** (A) que haya corrida OK, el modo y la cotización (del día o de respaldo); (B) las 7 fases en OK (3 en modo PRUEBA); (C) tarifas calculadas = activas del mapeo, sin exclusiones, filas vs la corrida anterior; (D) temporada del día única, ligas, precios iguales a lo calculado; (E) calendario completo de cada tarifa de hoy a +6 meses y calendario por defecto; (F) reglas del proyecto: ningún precio en 0 donde la base tiene valor, ningún día pasado tocado, una sola temporada del día; (G) sin corridas en ERROR ni colgadas, y a lo sumo una corrida real automática exitosa.
- **Cómo leerlo:** `0 FALLA` = corrida correcta. `AVISO` = mirar (por ejemplo, cotización de respaldo). `FALLA` = revisar antes de dar la corrida por buena; la última tabla trae el motivo del error si lo hubo. En modo PRUEBA las verificaciones de escritura salen `N/A`.
- **Probado el 2026-12-22** sobre la corrida real 45: 1 AVISO (cotización de respaldo), 0 FALLA.

## `INSTALAR_en_sede.sql` y `EJECUTAR_manual.sql` — instalar y correr en una sede
- **`INSTALAR_en_sede.sql`:** instala todo con un solo comando (`sqlcmd ... -b -i sql\INSTALAR_en_sede.sql`, **desde la raíz del proyecto**; solo se cambian `-S` y `-d`). Primero **verifica** que la base sea un ICG con tarifas (tablas del ICG, tarifas 55 a 71 con precios en la temporada 4854, cotizaciones recientes) y, si falta algo, **se detiene sin instalar nada**. Luego incluye 001 a 008 (no incluye 000, que es solo de la base de desarrollo) y termina con una verificación de los 12 objetos y un **cálculo de prueba** (no escribe en el ICG) que debe dar `16 de 16` tarifas válidas. Deja `MODO = PRUEBA`; si ya estaba en `REAL` no lo cambia. Antes de correrlo en una sede: **respaldo**.
- **`EJECUTAR_manual.sql`:** corre el proceso del día con disparo `MANUAL` y muestra modo, cotización, resultado, fases y tarifas excluidas; si el modo es `REAL`, también la temporada creada y el calendario por tarifa. No cambia el modo (el cambio se hace con el `UPDATE` indicado en su encabezado). Se puede repetir el mismo día sin duplicar.
- **Probado el 2026-12-22 en `GESTION_RECREO`:** reinstalación sin errores, 12 objetos OK, 16 de 16 tarifas válidas; en una base sin tablas del ICG (`master`) se detiene con error y no crea nada.

## Pruebas de la Fase 2 (`sql/pruebas/`)
- **`P2_comparar_calculo_vs_icg.sql`:** compara lo calculado contra lo que hoy tiene cargado el ICG. **Resultado: 995 filas iguales de 1.010.** Las 15 distintas son de tres tarifas y todas son diferencias de **dólares** en la base, no de la fórmula (ver `docs/04-lagunas-pendientes.md`, B10).
- **`P2_pruebas_de_error.sql`:** provoca cada error (cotización vieja, variación excesiva, volumen bajo, parámetro inválido), comprueba el retorno y la fase, y restaura la configuración. Además se probó a mano el bloqueo: una segunda ejecución simultánea queda `OMITIDA`.

## Simulación del proceso completo — `pruebas/SIMULACION_proceso_completo.sql`
- **Tipo:** consulta de **solo lectura** (usa tablas temporales; no escribe nada, ni en el ICG ni en las tablas propias).
- **Para qué sirve:** mostrar, antes de construir el procedimiento que escribe, **exactamente qué haría el proceso** un día cualquiera (por defecto 21/12/2026, porque la réplica no se actualiza). Está pensada para discutirla con el negocio y con el consultor del ICG.
- **Secciones (cada una es un SELECT que se puede revisar por separado):** 0 parámetros · 1 cotización · 2 tarifas base × cotización · 3 validación del mapeo · 4 comparación con lo cargado hoy en el ICG · 5 INSERT de la temporada · 6 INSERT de `TARIFASHOTELTEMPORADAS` · 7 INSERT de `PRECIOSHOTEL` (estructura completa y sentencias de ejemplo) · 8 calendario (qué días se actualizan y cuáles se insertan) · 8e calendario por defecto · 9 verificaciones de integridad y resumen · 10 lo que no se toca.
- **Para cambiar el día simulado:** editar `@Fecha` al inicio del archivo.
- **Resultado del 21/12/2026:** temporada nueva `4858` llamada `2026-12-21`; 16 filas en `TARIFASHOTELTEMPORADAS`; **1.212 filas en `PRECIOSHOTEL`** (84 por tarifa con 14 habitaciones); calendario de 183 días por tarifa del 21/12/2026 al 21/06/2027 (**70 días se actualizan** y **113 se insertan** por tarifa) y **183 filas** en `TARIFASHOTELCALENDARIODEFECTO`. Las cuatro verificaciones de integridad dan OK.

---

## Próximos scripts (se documentan aquí cuando se creen)
Cada ficha nueva incluye: qué hace, cuándo se corre, qué lee y qué escribe, parámetros (si es SP), fases y errores, y cómo probarlo.

