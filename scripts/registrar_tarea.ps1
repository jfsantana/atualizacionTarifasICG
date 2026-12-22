<#
 Archivo : scripts\registrar_tarea.ps1
 Autor   : Jesus Santana
 Fecha   : 2026-12-21
 Que hace: Registra (o reemplaza) la tarea de Windows "GH_Tarifas_Diario":
             - todos los dias a las 00:01
             - al iniciar el equipo (recuperacion si estaba apagado a las 00:01; el SP no repite si ya hubo OK del dia)
             - StartWhenAvailable: si se pierde la hora, corre en cuanto se pueda
           Corre con el usuario actual (autenticacion Windows contra SQL Server), con o sin sesion abierta (S4U, sin guardar clave).
 Uso     : powershell (como ADMINISTRADOR) -ExecutionPolicy Bypass -File scripts\registrar_tarea.ps1 [-Quitar]
           Sin administrador: agregar -SinAdmin (solo disparo diario, corre unicamente con la sesion abierta;
           StartWhenAvailable recupera la corrida perdida al iniciar sesion). Para desarrollo; en servidores usar administrador.
 Nota    : cada sede ajusta -Servidor / -Base. El modo (PRUEBA/REAL) se controla en UPDATE_TARIFA_CONFIG, no aqui.
#>
param(
    [string]$Servidor = 'localhost\SQL_LOCAL_JSANTA',
    [string]$Base     = 'GESTION_RECREO',
    [string]$Hora     = '00:01',
    [switch]$SinAdmin,
    [switch]$Quitar
)
$nombre = 'GH_Tarifas_Diario'
if ($Quitar) { Unregister-ScheduledTask -TaskName $nombre -Confirm:$false -ErrorAction SilentlyContinue; "Tarea eliminada."; return }
$script = Join-Path $PSScriptRoot 'ejecutar_diario.ps1'
$accion = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$script`" -Servidor `"$Servidor`" -Base `"$Base`""
$disp   = @(New-ScheduledTaskTrigger -Daily -At $Hora)
if (-not $SinAdmin) { $disp += New-ScheduledTaskTrigger -AtStartup }
$conf   = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 1) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$usr    = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$princ  = New-ScheduledTaskPrincipal -UserId $usr -LogonType $(if ($SinAdmin) { 'Interactive' } else { 'S4U' }) -RunLevel Limited
Register-ScheduledTask -TaskName $nombre -Action $accion -Trigger $disp -Settings $conf -Principal $princ -Force | Out-Null
Get-ScheduledTask -TaskName $nombre | Select-Object TaskName, State
