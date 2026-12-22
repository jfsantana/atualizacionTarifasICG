# Reglas del proyecto: seguridad, secretos, datos y despliegue

Reglas propias de este proyecto (proceso T-SQL dentro del servidor de cada hotel). No dependen de ningún estándar externo.

## 1. Seguridad y acceso
- **Mínimo privilegio:** el proceso corre con una cuenta propia, no `sa` ni la cuenta del ICG. Solo puede ejecutar el procedimiento principal; el procedimiento accede a las tablas del ICG (`EXECUTE AS OWNER` o firma de módulo), sin dar `INSERT` directo a la cuenta.
- **Autenticación de Windows** para el proceso siempre que sea posible, en lugar de usuario y contraseña SQL.
- **Sin SQL armado con texto externo:** el procedimiento no recibe texto libre. Si hay SQL dinámico, solo con `sp_executesql` y parámetros.
- **Toda falla es visible:** log por fase y correo en ERROR. También es falla que no haya ejecución OK del día.
- **Trazabilidad de precios:** el log guarda USD base, cotización y precio en Bs de cada día. Las tarifas base las edita una persona en el ICG.

## 2. Secretos
- Ningún secreto en `sql/`, en el repositorio, en logs ni en mensajes. Incluye la contraseña del correo y de cualquier cuenta SQL.
- Los secretos viven en el servidor del hotel (cuenta de servicio del SQL Server Agent, o archivo de configuración con permisos solo para la cuenta de servicio), **fuera** de la carpeta del repositorio.
- Si un secreto se expone: rotarlo de inmediato.

## 3. Datos
- El repositorio **no contiene datos reales**: ni exportaciones de la base, ni el Excel de tarifas, ni respaldos, ni listados completos de precios. Los ejemplos en los documentos son ilustrativos.
- Los logs guardan solo datos operativos (tarifa, habitación, USD, cotización, precio Bs). Sin datos de huéspedes ni clientes ni secretos.
- Los correos de error van solo a la lista definida en `UPDATE_TARIFA_CONFIG`.

## 4. Código y despliegue
- **Repositorio git** para el proyecto, con copia remota; nada solo en una máquina. `sql/` es la fuente de verdad de los objetos de base de datos.
- **Despliegue manual:** la instalación en cada hotel la ejecuta una persona con `sqlcmd` y los scripts numerados. Ningún proceso automático modifica la base de producción sin esa ejecución.
- **Antes de instalar en una sede:** respaldo de la base del ICG (o confirmación del respaldo vigente) y verificación del esquema de esa sede.
- **Primero modo de prueba y paralelo:** la primera instalación calcula y registra sin escribir en el ICG; luego una semana en paralelo con la carga manual.
- **Respaldo:** confirmar con quien administra el ICG de cada hotel que su respaldo habitual cubre las tablas que el proceso escribe.
- **Bitácora:** al cerrar cada sesión de trabajo, dejar anotado qué se hizo, decisiones y pendientes (en la memoria del proyecto y/o `docs/`).

## 5. Nombres
- **Tablas propias de la aplicación: prefijo `UPDATE_TARIFA_`** seguido del nombre que corresponda (`UPDATE_TARIFA_CONFIG`, `UPDATE_TARIFA_MAPEO`, `UPDATE_TARIFA_EJECUCION`...), en mayúsculas como el resto del ICG, para ubicarlas fácilmente. Sus restricciones e índices usan el mismo texto (`PK_UPDATE_TARIFA_...`).
- Vistas y procedimientos propios: prefijo `GH_` (`GH_V_PRECIOS_BASE`, `GH_SP_TARIFAS_CALCULAR`).
- Archivos: `sql/NNN_descripcion.sql`, numerados, en español, sin tildes ni espacios.

## 6. Trabajo con el asistente de IA
- Se trabaja directamente en la réplica de desarrollo `GESTION_RECREO`; producción real no se toca.
- Todo objeto creado queda primero como archivo `.sql` en `sql/`.
- Nunca se escriben secretos en chats ni en documentos.
