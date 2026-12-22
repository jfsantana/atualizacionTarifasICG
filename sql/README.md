# Scripts SQL

Todo objeto creado en la base (procedimiento, tabla, vista, trigger) vive aquí como archivo `.sql`.
Se instala ejecutando el archivo:

    sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\001_xxx.sql

Reglas:
- Numerados (`001_`, `002_`, ...) y en español.
- Idempotentes: `CREATE OR ALTER`, `IF NOT EXISTS`. Ejecutarlos dos veces no rompe nada.
- **Tablas propias: `UPDATE_TARIFA_<NOMBRE>`.** Vistas y procedimientos: prefijo `GH_`.
- Nada de cadenas de conexión ni credenciales en los archivos.
- Lo que varía por hotel va en tablas de configuración, no en el script.

## Encabezado obligatorio
Todo archivo de consulta o procedimiento empieza con este encabezado (autor y documentación de lo que hace):

```sql
/* =====================================================================
   Archivo     : NNN_nombre.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : AAAA-MM-DD
   Objeto(s)   : nombre de los objetos que crea o modifica
   Que hace    :
     Descripcion breve y clara de lo que hace el script o procedimiento.
   Depende de  : scripts u objetos previos
   Efectos     : que tablas lee y cuales escribe (indicar si toca tablas del ICG)
   Idempotente : si/no
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\NNN_nombre.sql
   ===================================================================== */
```

Los procedimientos, además, documentan sus parámetros, sus fases y los códigos de error dentro del propio cuerpo.
Si un archivo se modifica, se agrega una línea `Modificado: AAAA-MM-DD - qué cambió` al encabezado.

## Documentación del proceso
Cada script nuevo o modificado se explica en `sql/PROCESO.md` (qué hace, cuándo se corre, qué toca y por qué). Los procedimientos almacenados además se explican dentro del propio SP.
