# Actualización diaria de tarifas en bolívares — GH Hoteles

Proceso en **T-SQL** que cada día a las **00:01** toma las tarifas base en dólares del ICG, las multiplica por la cotización del dólar del día y deja en el ICG la temporada, los precios y el calendario en bolívares. **No hay portal ni flujo de aprobación** (se descartó el alcance de Fase 0; ver `docs/05-cambios-vs-fase0.md`).

## Estado
Fase 0 en curso (cierre de diseño). **Fase 1 y Fase 2 completadas** (2026-12-21): `sql/001` a `006` instalados en `GESTION_RECREO`. `GH_SP_TARIFAS_CALCULAR` (modo prueba) reproduce el 98,5 % de los precios del ICG (995 de 1.010); las 15 diferencias son dólares distintos en tres bases (laguna B10). Hay una simulación completa de solo lectura en `sql/pruebas/SIMULACION_proceso_completo.sql` para revisar con el consultor. **Fase 3 construida y probada** (`sql/007` `GH_SP_TARIFAS_ACTUALIZAR`, pruebas en `sql/pruebas/P3_pruebas_escritura.sql`, todas OK con rollback; `MODO` sigue en `PRUEBA`). **Fase 4:** el procedimiento maestro es `sql/008` `GH_SP_TARIFAS_EJECUTAR_DIARIO`; el **job de SQL Server Agent** (00:01, un paso: `EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;`) lo crea el usuario a mano en cada servidor (no se usan tareas de Windows). Hay `sql/INSTALAR_en_sede.sql`, `sql/EJECUTAR_manual.sql` y `sql/VALIDADOR_DE_CORRIDA.sql` para revisar una corrida. **QAS (`10.0.0.44\GHINN_LAB`) corre en `MODO=REAL` con job automático desde el 2026-12-23**, tras revisión de los consultores del ICG. **Regla del negocio (2026-12-22): las temporadas no se crean manualmente nunca más (solo las crea el proceso) y solo cambian las tarifas destino del listado de mapeo.** Falta observarlo varias noches en QAS antes de pasar `MODO` a `REAL` en producción. Ejecutar los scripts con `-f 65001` (UTF-8). Cuidado: `THROW` interpreta el carácter porcentaje, y `PRECIOSHOTEL.TIPO` del ICG es sensible a mayúsculas (`Latin1_General_CS_AI`).

| Documento | Contenido |
|---|---|
| `docs/01-alcance.md` | Qué hace y qué no, hoteles, entregables |
| `docs/02-esquema-icg.md` | Tablas reales del ICG verificadas en la base de desarrollo |
| `docs/03-diseno-proceso.md` | Fórmula, fases, transacción, log, errores, despliegue |
| `docs/04-lagunas-pendientes.md` | Preguntas abiertas y quién las responde (**leer antes de implementar**) |
| `docs/05-cambios-vs-fase0.md` | Qué cambió respecto a `fase0-doc/` y por qué |
| `docs/08-manual-del-usuario.docx` | Manual del usuario en Word: instalación, corrida manual, validador, job y código en el repositorio |
| `docs/07-fases.md` | Plan por fases con salida verificable y dependencias |
| `docs/06-reglas-del-proyecto.md` | Reglas propias: seguridad, secretos, datos, despliegue, nombres |

`fase0-doc/` son los documentos de alcance, arquitectura y propuesta originales (.docx). **Están desactualizados**: asumen portal, API de tasa y nombres de tablas que no existen. No los uses como fuente de verdad.

## Reglas que no se negocian
1. **Una sola transacción**: temporada + precios + calendario. Si algo falla, el ICG queda como estaba.
2. **Nunca se modifican filas de temporadas anteriores ni días pasados del calendario.** Solo se escribe desde hoy en adelante.
3. **No se toca la temporada fija 4854 ("26 TEMP UNICA USD")** ni las tarifas base 55–71: son la fuente, solo lectura.
4. **Si una tarifa base no tiene precios (todo 0), no se actualiza su destino**; se registra en el log. Jamás dejar una tarifa destino en 0 por error.
5. **Idempotente**: si corre dos veces el mismo día, reutiliza la temporada del día (no duplica).
6. Los precios en bolívares se calculan como `USD × COTIZACION` con **4 decimales**.
7. Secretos y cadenas de conexión fuera del repositorio.

## Entorno de desarrollo
- SQL Server 2022 Developer, instancia `localhost\SQL_LOCAL_JSANTA`, base **`GESTION_RECREO`** = réplica de desarrollo de la producción de GH Guaparo Inn, en el equipo del usuario. **Se trabaja directamente en ella** (decisión del usuario: no se crea ninguna copia `_TEST`). Producción real nunca se toca desde aquí.
- Consultar con autenticación Windows:
  `sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -W -s"|" -i archivo.sql`
- **Regla: todo objeto que se cree en la base (procedimiento, tabla, vista, trigger, función) debe existir primero como archivo `.sql` en `sql/` del proyecto**, y se instala ejecutando ese archivo. Nunca se crea ni se modifica un objeto con SQL suelto que no quede en el repositorio. Los cambios se hacen editando el archivo y volviendo a ejecutarlo (scripts idempotentes: `CREATE OR ALTER`, `IF NOT EXISTS`).
- Las tablas del ICG (`PRECIOSHOTEL`, `TARIFASHOTELCALENDARIO`, etc.) no se modifican a mano: solo las modifica el procedimiento, y las pruebas de escritura se documentan en el log del proyecto. Antes de cualquier prueba que escriba en tablas del ICG, anotar qué filas se crearon para poder deshacerlas (la réplica se puede restaurar, pero no se debe llenar de basura).
- **Procedimiento maestro (lo único que ejecuta el job):** `EXEC dbo.GH_SP_TARIFAS_EJECUTAR_DIARIO;` — corre todo el proceso. El job de SQL Server Agent (diario 00:01) lo crea el usuario a mano; **no se usan tareas de Windows**. SQL Server Agent está detenido en esta instancia de desarrollo: aquí se ejecuta a mano (`sql/EJECUTAR_manual.sql`) y se revisa con `sql/VALIDADOR_DE_CORRIDA.sql`.

## Convenciones de código (cuando se implemente)
- **Todas las tablas nuevas empiezan con `UPDATE_TARIFA_<NOMBRE>`** (regla del usuario, para ubicarlas). Vistas y procedimientos propios con prefijo `GH_` (como `SP_GH_cotizacion`, ya existente en el ICG).
- Scripts numerados e idempotentes en `sql/` (`001_...sql`, `002_...sql`; ver `sql/README.md`), ejecutables en cada sede sin editarlos. Todo lo que varía por hotel va en una tabla de configuración, no en el código.
- **Todo archivo `.sql` (consulta, tabla, procedimiento) lleva un encabezado con `Autor: Jesus Santana`, fecha y una documentación breve de lo que hace**, según la plantilla de `sql/README.md`. Si se modifica, se agrega una línea `Modificado:`.
- **`sql/PROCESO.md` explica cada script (qué hace, cuándo se corre, qué toca y por qué) y se actualiza cada vez que se crea o modifica uno.** Los SP se explican en `PROCESO.md` y también dentro del propio SP (parámetros, fases, códigos de error).
- Comentarios y mensajes de log en español.
- Reglas: ver `docs/06-reglas-del-proyecto.md`. Resumen: mínimo privilegio, ningún secreto ni dato real en el repositorio, despliegue manual por sede con respaldo previo, objetos con prefijo `GH_`.
- Este proyecto es de GH Hoteles y **no tiene relación con ILG Logistics**: no usar ni registrar nada en el portal ILG (sprints, soluciones, cambios) ni aplicar sus estándares.

## Contexto de negocio
- 3 hoteles: **GH Guaparo Inn (piloto)**, GH Guaparo Suites, GH Buenaventura. Cada uno con su propio ICG y su propia instalación. Talk of the Town (Aruba) queda fuera.
- El dólar cambia a diario en Venezuela; la tarifa en bolívares debe mantenerse 24 h con la cotización de esa mañana.
- Hoy el cálculo se hace a mano (Excel) y se carga con un mapping de ICG sobre `_IMPTARIFASHOTEL`. El proceso nuevo reemplaza eso; el Excel ya no se usa para crear temporadas (contingencia: volver a correr el proceso con `EJECUTAR_manual.sql`).
