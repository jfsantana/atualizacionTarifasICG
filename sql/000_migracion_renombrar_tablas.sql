/* =====================================================================
   Archivo     : 000_migracion_renombrar_tablas.sql
   Proyecto    : Actualizacion diaria de tarifas en bolivares (GH Hoteles)
   Autor       : Jesus Santana
   Fecha       : 2026-12-21
   Objeto(s)   : Renombra las tablas GH_TARIFAS_* a UPDATE_TARIFA_* (migracion)
   Que hace    :
     Regla del proyecto: todas las tablas propias de la aplicacion empiezan con
     UPDATE_TARIFA_ para ubicarlas facilmente. Las primeras versiones de los scripts
     crearon las tablas como GH_TARIFAS_*. Este script las renombra CONSERVANDO sus
     datos, y renombra tambien sus restricciones (PK, FK, DF, CK) e indices.
     Si no existe ninguna tabla GH_TARIFAS_* (instalacion nueva) no hace nada.
   Depende de  : Ninguna. Debe ejecutarse ANTES de 001 en una base que ya tenia las tablas viejas.
   Efectos     : Solo renombra objetos propios (sp_rename). No toca tablas del ICG.
                 Despues hay que volver a ejecutar 005 y 006 (la vista y el SP referencian las tablas).
   Idempotente : si. Si ya se renombraron, no encuentra nada que cambiar.
   Ejecutar    : sqlcmd -S "localhost\SQL_LOCAL_JSANTA" -E -C -d GESTION_RECREO -f 65001 -b -i sql\000_migracion_renombrar_tablas.sql
   ===================================================================== */
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @viejo sysname, @nuevo sysname, @obj sysname, @padre sysname, @sql nvarchar(400);

-- 1. Tablas
DECLARE c CURSOR LOCAL FAST_FORWARD FOR
    SELECT name FROM sys.tables WHERE name LIKE N'GH[_]TARIFAS[_]%' AND schema_id = SCHEMA_ID(N'dbo');
OPEN c; FETCH NEXT FROM c INTO @viejo;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @nuevo = REPLACE(@viejo, N'GH_TARIFAS_', N'UPDATE_TARIFA_');
    IF OBJECT_ID(N'dbo.' + @nuevo, N'U') IS NULL
        EXEC sp_rename @objname = @viejo, @newname = @nuevo, @objtype = N'OBJECT';
    FETCH NEXT FROM c INTO @viejo;
END
CLOSE c; DEALLOCATE c;

-- 2. Restricciones (PK, FK, DF, CK) de las tablas UPDATE_TARIFA_*
DECLARE c2 CURSOR LOCAL FAST_FORWARD FOR
    SELECT o.name, p.name
    FROM   sys.objects o
    JOIN   sys.objects p ON p.object_id = o.parent_object_id
    WHERE  o.type IN ('PK','F','D','C','UQ') AND o.name LIKE N'%GH[_]TARIFAS[_]%' AND p.name LIKE N'UPDATE[_]TARIFA[_]%';
OPEN c2; FETCH NEXT FROM c2 INTO @obj, @padre;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @nuevo = REPLACE(@obj, N'GH_TARIFAS_', N'UPDATE_TARIFA_');
    SET @sql = N'dbo.' + QUOTENAME(@obj);
    EXEC sp_rename @objname = @sql, @newname = @nuevo, @objtype = N'OBJECT';
    FETCH NEXT FROM c2 INTO @obj, @padre;
END
CLOSE c2; DEALLOCATE c2;

-- 3. Indices
DECLARE c3 CURSOR LOCAL FAST_FORWARD FOR
    SELECT i.name, t.name
    FROM   sys.indexes i
    JOIN   sys.tables t ON t.object_id = i.object_id
    WHERE  i.name LIKE N'%GH[_]TARIFAS[_]%' AND t.name LIKE N'UPDATE[_]TARIFA[_]%';
OPEN c3; FETCH NEXT FROM c3 INTO @obj, @padre;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @nuevo = REPLACE(@obj, N'GH_TARIFAS_', N'UPDATE_TARIFA_');
    SET @sql = N'dbo.' + QUOTENAME(@padre) + N'.' + QUOTENAME(@obj);
    EXEC sp_rename @objname = @sql, @newname = @nuevo, @objtype = N'INDEX';
    FETCH NEXT FROM c3 INTO @obj, @padre;
END
CLOSE c3; DEALLOCATE c3;
GO
